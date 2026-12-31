import Foundation
import Observation

struct StarResponse: Decodable, Sendable {
    struct Item: Decodable, Sendable {
        var name, translated_name: String?
        var aliases, preview: [String]?
        var co_count, work_count: Int?
        var score: Double?

        var star: TagStar? {
            guard let tag = name?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty else { return nil }
            return TagStar(tag: tag, translation: translated_name?.trimmingCharacters(in: .whitespacesAndNewlines),
                           aliases: aliases ?? [], works: work_count ?? 0, co: co_count ?? 0, score: score ?? 0,
                           preview: preview?.lazy.compactMap(VaultPreview.url).first)
        }
    }
    let ok: Bool
    var r18: Int?
    var resolved_tag, translated_name: String?
    var work_count: Int?
    var related, items: [Item]?
}

/// Scoped to a single account and content setting. Never reuse an adult
/// thumbnail or an entitlement-bearing response across those boundaries.
actor StarCatalog {
    let r18: Int
    // Secondary edges ask for 14 neighbors. The primary chart asks for 18.
    private struct Key: Hashable {
        let tag: String
        let limit: Int
    }
    private var cache: [Key: StarResponse] = [:]
    private var recency: [Key] = []
    private let api = ShaftApiV2Client.shared

    init(r18: Int) { self.r18 = r18 }

    func seed() async -> TagStar? {
        let popular = try? await api.corpusTags(limit: 20, minWorks: 50, r18: r18)
        for tag in popular ?? [] where !TagStar.isNoise(tag.name) {
            if await TagStar.allowed(tag.name) {
                return TagStar(tag: tag.name, works: Int(tag.count), preview: tag.previewURLs.lazy.compactMap(VaultPreview.url).first)
            }
        }
        return nil
    }

    func fetch(_ tag: String, suggest: Bool = false, limit: Int = 18) async throws -> StarResponse {
        let key = Key(tag: TagStar.key(tag), limit: limit)
        if !suggest, let existing = cache[key] {
            touch(key)
            return existing
        }
        let data = try await api.getCorpusData(path: suggest ? "/v1/tags/suggest" : "/v1/tags/related",
            query: [.init(name: suggest ? "q" : "tag", value: tag),
                    .init(name: "limit", value: String(limit)), .init(name: "r18", value: String(r18))],
            timeout: suggest ? (limit == 3 ? 1.6 : 2.2) : (limit == 14 ? 2.4 : 15))
        try Task.checkCancellation()
        let result = try JSONDecoder().decode(StarResponse.self, from: data)
        guard result.ok, result.r18 == nil || result.r18 == r18 else { throw ShaftApiError.decode }
        if !suggest {
            let resolved = TagStar.key(result.resolved_tag)
            guard !resolved.isEmpty else { throw ShaftApiError.decode }
            for id in Set([key, Key(tag: resolved, limit: limit)]) {
                cache[id] = result
                touch(id)
            }
        }
        return result
    }

    private func touch(_ key: Key) {
        recency.removeAll { $0 == key }
        recency.append(key)
        if recency.count > 56 { cache.removeValue(forKey: recency.removeFirst()) }
    }

    func connections(for chart: StarChart) async -> [String: [TagStar]] {
        await withTaskGroup(of: (String, [TagStar]).self) { group in
            for star in chart.nodes.dropFirst().prefix(3) {
                group.addTask {
                    let page = try? await self.fetch(star.tag, limit: 14)
                    return (star.id, page?.related?.compactMap(\.star) ?? [])
                }
            }
            var result: [String: [TagStar]] = [:]
            for await (id, stars) in group { result[id] = stars }
            return result
        }
    }
}

@MainActor @Observable
final class ConstellationStore {
    struct Scope: Hashable {
        let uid: Int64
        let r18: Int
        let excludeAI: Bool
    }
    struct Request: Equatable {
        let star: TagStar
        var reveal = false
        var id = UUID()
    }
    struct Reveal: Equatable {
        let star: TagStar
        let count: Int
    }
    let scope: Scope
    let catalog: StarCatalog
    private(set) var chart: StarChart?
    private(set) var request: Request?
    private(set) var trail: [TagStar] = []
    private(set) var souls: [TagStar] = []
    private(set) var reveal: Reveal?
    private(set) var loading = true
    private(set) var gated = false
    private(set) var failed = false
    private(set) var focused: TagStar?
    var sonar = false
    var fusion: StarFusion?
    @ObservationIgnored private var taste = StarTaste()
    @ObservationIgnored private var discovered = Set<String>()
    @ObservationIgnored private var initialized = false

    init(scope: Scope, chart: StarChart? = nil) {
        self.scope = scope
        catalog = StarCatalog(r18: scope.r18)
        if let chart {
            self.chart = chart
            trail = [chart.core]
            initialized = true
            loading = false
        }
    }

    func start(tag: String?) async {
        guard !initialized else { return }
        let local = await StarTaste.load(uid: scope.uid, r18: scope.r18, excludeAI: scope.excludeAI)
        guard !Task.isCancelled else { return }
        taste = local
        taste.explored.formUnion(StarDiscoveries(uid: scope.uid).keys)
        souls = taste.souls
        var seed = souls.first
        if let tag, !TagStar.key(tag).isEmpty { seed = local.stars[TagStar.key(tag)] ?? TagStar(tag: tag) }
        if seed == nil { seed = await catalog.seed() }
        guard !Task.isCancelled else { return }
        initialized = true
        if request == nil { warp(seed ?? TagStar(tag: "初音ミク")) }
    }

    func select(_ star: TagStar?) {
        guard !loading else { return }
        focused = star
    }

    func warp(_ target: TagStar) {
        let current = chart?.nodes.first { $0.id == target.id }
        let fog = current?.explored == false
        if let current, fog { discover(current) }
        focused = nil
        loading = true
        gated = false
        failed = false
        request = Request(star: current ?? target, reveal: fog)
    }

    func retry() {
        if let target = request?.star { warp(target) }
    }

    private func discover(_ star: TagStar) {
        guard !star.explored, discovered.insert(star.id).inserted else { return }
        StarDiscoveries(uid: scope.uid).save(star)
        taste.explored.formUnion(star.keys)
        if let i = chart?.nodes.firstIndex(where: { $0.id == star.id }) {
            chart?.nodes[i].explored = true
        }
        reveal = Reveal(star: star, count: discovered.count)
    }

    func fuse(_ a: TagStar, _ b: TagStar) {
        guard !loading, a.id != b.id, TagStar.allowed(a.tag), TagStar.allowed(b.tag) else { return }
        discover(a)
        discover(b)
        focused = nil
        fusion = StarFusion(pair: StarPair(a: a, b: b), scope: scope)
    }

    static func nextTrail(_ trail: [TagStar], _ core: TagStar) -> [TagStar] {
        let index = trail.firstIndex { $0.id == core.id } ?? trail.endIndex
        return Array((trail[..<index] + [core]).suffix(8))
    }

    func suggestions(_ query: String) async -> [TagStar] {
        guard TagStar.allowed(query) else { return [] }
        let page = try? await catalog.fetch(query, suggest: true, limit: 14)
        var seen = Set<String>()
        return (page?.items?.compactMap(\.star) ?? []).filter { TagStar.allowed($0.tag) && seen.insert($0.id).inserted }
    }

    private func resolve(_ target: TagStar) async throws -> StarChart {
        guard TagStar.allowed(target.tag) else { throw ShaftApiError.badURL }
        let page: StarResponse
        do {
            page = try await catalog.fetch(target.tag)
        } catch ShaftApiError.http(let status) where status == 403 || status == 426 {
            throw ShaftApiError.http(status)
        } catch {
            try Task.checkCancellation()
            guard let local = taste.fallback(target) else { throw error }
            return local
        }
        guard let tag = page.resolved_tag?.trimmingCharacters(in: .whitespacesAndNewlines),
              TagStar.allowed(tag) else { throw ShaftApiError.decode }
        var core = TagStar(tag: tag, translation: page.translated_name ?? target.translation,
                           aliases: target.aliases, works: page.work_count ?? 0, preview: target.preview)
        if core.preview == nil {
            let matches = try? await catalog.fetch(tag, suggest: true, limit: 3)
            core.preview = matches?.items?.compactMap(\.star).first { $0.id == core.id }?.preview
        }
        let satellites = (page.related ?? []).compactMap(\.star).filter { TagStar.allowed($0.tag) }
        return StarChart(core: core, related: satellites, taste: taste)
    }

    /// SwiftUI owns cancellation via .task(id:). Only commit a successful hop
    /// after the 480 ms fog beat, and never replace the current chart on error.
    func load(_ job: Request) async {
        guard loading, job == request else { return }
        let start = ContinuousClock.now
        do {
            let result = try await resolve(job.star)
            if job.reveal { try await Task.sleep(until: start + .milliseconds(480), clock: .continuous) }
            try Task.checkCancellation()
            guard request == job else { return }
            chart = result
            trail = Self.nextTrail(trail, result.core)
            loading = false
            guard !result.local, result.nodes.count >= 4 else { return }
            try await Task.sleep(for: .milliseconds(420))
            let neighbors = await catalog.connections(for: result)
            guard !Task.isCancelled, request == job else { return }
            chart?.connect(neighbors)
        } catch {
            guard !Task.isCancelled, request == job else { return }
            if case ShaftApiError.http(let status) = error { gated = status == 403 || status == 426 }
            failed = true
            loading = false
        }
    }
}
