import Foundation
import Observation

struct StarPair: Hashable, Sendable {
    let a, b: TagStar
    var query: String { a.tag + " " + b.tag }
    var title: String { a.title + " × " + b.title }
    var drive: (TagStar, TagStar) {
        a.works <= 0 || (b.works > 0 && a.works <= b.works) ? (a, b) : (b, a)
    }

    func matches(_ work: Illust) -> Bool {
        let keys = Set((work.tags ?? []).flatMap { [TagStar.key($0.name), TagStar.key($0.translatedName)] })
        return !keys.isDisjoint(with: a.keys) && !keys.isDisjoint(with: b.keys)
    }
}

protocol FusionSource: Sendable {
    func corpus(cursor: String?, excludeAI: Bool) async throws -> CorpusWorksPage
    func pixiv(next: String?, partial: Bool) async throws -> IllustResponse
    func supplement() async throws -> [Illust]
}

private struct LiveFusionSource: FusionSource {
    let pair: StarPair
    let scope: ConstellationStore.Scope
    let api: PixivAPI

    init(pair: StarPair, scope: ConstellationStore.Scope) {
        self.pair = pair
        self.scope = scope
        api = PixivAPI.forAccount(scope.uid)
    }

    func corpus(cursor: String?, excludeAI: Bool) async throws -> CorpusWorksPage {
        try await ShaftApiV2Client.shared.corpusWorks(tag: pair.drive.0.tag, cursor: cursor, r18: scope.r18,
            sort: "popular", excludeAI: excludeAI, secondTag: pair.drive.1.tag)
    }

    func pixiv(next: String?, partial: Bool) async throws -> IllustResponse {
        if let next { return try await api.nextPage(next) }
        var filter = SearchFilter()
        filter.sort = "date_desc"
        filter.target = partial ? .partialTags : .exactTags
        filter.ai = scope.excludeAI ? .excludeAI : .all
        return try await api.searchIllust(word: pair.query, filter: filter)
    }

    func supplement() async throws -> [Illust] {
        try await ShaftApiV2Client.shared.corpusTopicUpdates(tags: [pair.a.tag, pair.b.tag],
            r18: scope.r18, excludeAI: scope.excludeAI, limit: 30).illusts
    }
}

/// Each reveal owns its cursors, so dismissing a card and fusing the same
/// pair again cannot append an old response to the new stream.
@MainActor @Observable
final class StarFusion: Identifiable {
    private struct Cursor: Hashable {
        var corpus: String?
        var skipAI = false
        var exact: String?
        var partial: String?
        var partialStarted = false
        var hasMore: Bool { corpus != nil || exact != nil || partial != nil || !partialStarted }
    }

    let pair: StarPair
    private let scope: ConstellationStore.Scope
    private let source: any FusionSource
    private var cursor: Cursor?
    private var visited = Set<Cursor>()
    private(set) var works: [Illust] = []
    private var exactIDs = Set<Int64>()
    var exactCount: Int { exactIDs.count }
    private(set) var busy = false
    private enum Request { case refresh, page }
    private var failedRequest: Request?
    var failed: Bool { failedRequest != nil }
    private(set) var loaded = false
    private(set) var page = 0
    var hasMore: Bool { cursor?.hasMore == true }
    var savedName: String?
    var saveFailed = false

    init(pair: StarPair, scope: ConstellationStore.Scope, source: (any FusionSource)? = nil) {
        self.pair = pair
        self.scope = scope
        self.source = source ?? LiveFusionSource(pair: pair, scope: scope)
    }

    func save(to store: VaultChannelStore) {
        let channel = VaultChannel(name: String(pair.title.prefix(32)), tags: [pair.a.tag, pair.b.tag], excludeAI: scope.excludeAI)
        guard store.owner == scope.uid, savedName == nil, VaultChannelStore.clean(channel.tags).count == 2,
              store.save(channel) else {
            saveFailed = true
            return
        }
        saveFailed = false
        savedName = channel.name
    }

    private func visible(_ items: [Illust]) -> [Illust] {
        let mute = MuteStore.shared
        return mute.filter(items, hideAI: scope.excludeAI).filter {
            $0.id > 0 && $0.visible != false && $0.isMuted != true && !mute.isIllustMuted($0.id)
                && ($0.xRestrict ?? 0) <= scope.r18 && !(scope.excludeAI && $0.illustAIType == 2)
        }
    }

    static func validNext(_ raw: String?) -> String? {
        guard let raw, let url = URL(string: raw), url.scheme == "https", url.host == "app-api.pixiv.net",
              (url.port ?? 443) == 443, url.user == nil, url.password == nil,
              url.path == "/v1/search/illust" else { return nil }
        return raw
    }

    private func corpus(_ previous: Cursor?) async -> (Cursor, [Illust], Bool) {
        var next = previous ?? Cursor()
        var batch: [Illust] = []
        var success = false
        guard previous == nil || next.corpus != nil else { return (next, batch, false) }
        for _ in 0..<(previous == nil ? 2 : 1) {
            do {
                let response: CorpusWorksPage
                do {
                    response = try await source.corpus(cursor: next.corpus, excludeAI: scope.excludeAI && !next.skipAI)
                } catch ShaftApiError.http(let status) where scope.excludeAI && !next.skipAI && [403, 426].contains(status) {
                    next.skipAI = true
                    response = try await source.corpus(cursor: next.corpus, excludeAI: false)
                }
                success = true
                batch += visible(response.illusts).filter(pair.matches)
                let token = response.nextCursor?.trimmingCharacters(in: .whitespacesAndNewlines)
                next.corpus = token == next.corpus || token?.isEmpty == true ? nil : token
                if next.corpus == nil || batch.count >= 18 || Task.isCancelled { break }
            } catch { break }
        }
        return (next, batch, success)
    }

    private struct PixivBatch {
        var next: Cursor
        var works: [Illust] = []
        var exactIDs = Set<Int64>()
        var success = false
    }

    private func pixiv(_ previous: Cursor?) async -> PixivBatch {
        var batch = PixivBatch(next: previous ?? Cursor())
        guard scope.uid > 0 else {
            batch.next.partialStarted = true
            return batch
        }
        do {
            if previous == nil || batch.next.exact != nil {
                let exact = try await source.pixiv(next: batch.next.exact, partial: false)
                batch.success = true
                batch.works = visible(exact.illusts)
                batch.exactIDs = Set(batch.works.map(\.id))
                batch.next.exact = exact.nextUrl == batch.next.exact ? nil : Self.validNext(exact.nextUrl)
                if previous != nil || batch.works.count >= 15 { return batch }
            }
            if !Task.isCancelled && (!batch.next.partialStarted || batch.next.partial != nil) {
                let partial = try await source.pixiv(next: batch.next.partial, partial: true)
                let matches = visible(partial.illusts)
                batch.success = true
                batch.exactIDs.formUnion(matches.filter(pair.matches).map(\.id))
                batch.works += matches
                batch.next.partial = partial.nextUrl == batch.next.partial ? nil : Self.validNext(partial.nextUrl)
                batch.next.partialStarted = true
            }
        } catch {
            if previous == nil && !batch.success { batch.next.partialStarted = true }
        }
        return batch
    }

    func load(reset: Bool = false) async {
        let reset = reset || failedRequest == .refresh
        guard !busy, reset || !loaded || hasMore else { return }
        busy = true
        defer { busy = false }
        var active = reset ? nil : cursor
        var tokens = reset ? Set<Cursor>() : visited
        var seen = reset ? Set<Int64>() : Set(works.map(\.id))
        var added: [Illust] = []
        var exact = Set<Int64>()
        var accountWorks: [Int64: Illust] = [:]
        var success = false
        // Skip sparse/duplicate pages, with bounded work per scroll event.
        for _ in 0..<2 {
            let start = active
            async let corpusResult = corpus(start)
            async let pixivResult = pixiv(start)
            let (c, p) = await (corpusResult, pixivResult)
            guard !Task.isCancelled else { return }
            var next = c.0
            next.exact = p.next.exact
            next.partial = p.next.partial
            next.partialStarted = p.next.partialStarted
            guard c.2 || p.success else { break }
            success = true
            exact.formUnion(c.1.map(\.id))
            exact.formUnion(p.exactIDs)
            for work in p.works where work.isBookmarked != nil { accountWorks[work.id] = work }
            added += (p.works + c.1).filter { seen.insert($0.id).inserted }
                .sorted { ($0.totalBookmarks ?? 0) > ($1.totalBookmarks ?? 0) }
            active = next.hasMore && tokens.insert(next).inserted ? next : nil
            if active == nil || added.count >= (start == nil ? 1 : 10) { break }
        }
        if (reset || !loaded), added.count < 12, active == nil, !Task.isCancelled,
           let supplement = try? await source.supplement() {
            success = true
            let items = visible(supplement)
            exact.formUnion(items.filter(pair.matches).map(\.id))
            added += items.filter { seen.insert($0.id).inserted }
        }
        guard !Task.isCancelled else { return }
        guard success else { failedRequest = reset ? .refresh : .page; return }
        failedRequest = nil
        if reset { works = []; exactIDs = [] }
        // The same ID may first appear in an anonymous snapshot and only later
        // arrive from the signed-in Pixiv search. Keep its original grid position.
        if !accountWorks.isEmpty {
            for index in works.indices {
                if let work = accountWorks[works[index].id] { works[index] = work }
            }
        }
        works += added.map { accountWorks[$0.id] ?? $0 }
        exactIDs.formUnion(exact)
        cursor = active
        visited = tokens
        loaded = true
        page += 1
    }
}
