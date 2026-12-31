import Foundation

/// Android ConstellationTagNormalizer and ConstellationTasteRepository (50b5d8c70).
struct TagStar: Hashable, Identifiable, Sendable {
    var tag: String
    var translation: String?
    var aliases: [String] = []
    var works = 0
    var co = 0
    var score = 0.0
    var preview: URL?
    var explored = false
    var soul = false

    var id: String { Self.key(tag) }
    var title: String { translation.flatMap { $0.isEmpty ? nil : $0 } ?? tag }
    var keys: Set<String> { Set(([tag, translation ?? ""] + aliases).map(Self.key)).subtracting([""]) }

    static func key(_ name: String?) -> String {
        name?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() ?? ""
    }

    private static let noise: Set<String> = [
        "女の子","オリジナル","創作","漫画","イラスト","落書き","背景","少女","美少女","男の子","腐向け",
        "aiイラスト","ai生成","ai-generated","novelai","stablediffusion","pixiv","illust","manga",
        "novel","illustration","art","artwork","drawing","original","girl","girls","users入り",
        "r18","r-18","r18g","r-18g","nsfw","閲覧注意"
    ]

    static func isNoise(_ name: String) -> Bool {
        let s = key(name)
        return s.isEmpty || s.utf16.count > 64 || noise.contains(s)
            || s.range(of: #"[0-9]+users入り$"#, options: .regularExpression) != nil
    }

    @MainActor static func allowed(_ name: String) -> Bool {
        VaultQuery.validText(name, limit: 128) && !VaultPolicy.withheld(name) && !MuteStore.shared.isTagNameMuted(name)
    }

    static func count(_ n: Int) -> String {
        guard n >= 1_000 else { return n > 0 ? String(n) : "" }
        return String(format: n >= 10_000 ? "%.1f万" : "%.1fk", locale: Locale(identifier: "en_US_POSIX"),
                      Double(n) / (n >= 10_000 ? 10_000 : 1_000))
    }
}

struct StarChart: Equatable, Sendable {
    struct Edge: Equatable, Sendable {
        let a, b: Int
        let weight: Double
    }
    var nodes: [TagStar] // index 0 is the core
    var edges: [Edge]
    let local: Bool
    var core: TagStar { nodes[0] }
    var lit: Int { nodes.dropFirst().filter(\.explored).count }
    var fog: Int { nodes.count - 1 - lit }

    init(core: TagStar, related: [TagStar], taste: StarTaste, local: Bool = false) {
        var center = core
        center.explored = true
        center.soul = taste.souls.contains { $0.id == core.id }
        center.preview = center.preview ?? taste.stars[center.id]?.preview
        var names = Set([core.id]), titles = Set([TagStar.key(core.title)])
        var accepted: [TagStar] = []
        for var node in related {
            guard !node.id.isEmpty, names.insert(node.id).inserted, titles.insert(TagStar.key(node.title)).inserted else { continue }
            node.explored = !node.keys.isDisjoint(with: taste.explored)
            node.soul = taste.souls.contains { $0.id == node.id }
            node.preview = node.preview ?? taste.stars[node.id]?.preview
            accepted.append(node)
            if accepted.count == 16 { break }
        }
        center.preview = center.preview ?? accepted.first?.preview
        let maxScore = max(0.0001, accepted.map(\.score).max() ?? 1)
        nodes = [center] + accepted
        edges = accepted.enumerated().map { i, star in
            Edge(a: 0, b: i + 1, weight: min(1, max(local ? 0.25 : 0.18, star.score / maxScore)))
        }
        self.local = local
    }

    mutating func connect(_ neighbors: [String: [TagStar]]) {
        let ids = Dictionary(uniqueKeysWithValues: nodes.indices.map { (nodes[$0].id, $0) })
        var seen = Set<Int>()
        for i in nodes.indices.dropFirst().prefix(3) {
            for other in neighbors[nodes[i].id] ?? [] {
                guard let j = ids[other.id], j > 0, i != j,
                      seen.insert(min(i, j) * nodes.count + max(i, j)).inserted else { continue }
                edges.append(Edge(a: i, b: j, weight: min(0.72, max(0.15, other.score / 8))))
            }
        }
    }
}

struct StarTaste: Sendable {
    var stars: [String: TagStar] = [:]
    var explored = Set<String>()
    private var pairs: [String: [String: Int]] = [:]
    var souls: [TagStar] {
        Array(stars.values.sorted { $0.score == $1.score ? $0.id < $1.id : $0.score > $1.score }.prefix(12))
    }

    private mutating func add(_ star: TagStar, hits: Int, weight: Double) {
        explored.formUnion(star.keys)
        var value = stars[star.id] ?? TagStar(tag: star.tag)
        value.translation = value.translation ?? star.translation
        value.preview = value.preview ?? star.preview
        value.works += hits
        value.score += weight
        stars[star.id] = value
    }

    mutating func visit(_ tags: [TagStar], ageDays: Double) {
        let weight = (1.6 - min(30, max(0, ageDays)) / 30 * 0.85) * 2.2
        var keys: [String] = []
        for star in tags.prefix(16) where !TagStar.isNoise(star.tag) && !keys.contains(star.id) {
            add(star, hits: 1, weight: weight)
            keys.append(star.id)
        }
        for a in keys.prefix(8) {
            for b in keys.prefix(8) where a != b { pairs[a, default: [:]][b, default: 0] += 1 }
        }
    }

    mutating func bookmark(_ star: TagStar, count: Int) {
        if !TagStar.isNoise(star.tag) { add(star, hits: count, weight: log1p(Double(count)) * 2.6) }
    }

    func fallback(_ target: TagStar) -> StarChart? {
        guard let nearby = pairs[target.id], !nearby.isEmpty else { return nil }
        let related = nearby.sorted { $0.value == $1.value ? $0.key < $1.key : $0.value > $1.value }
            .prefix(12).compactMap { key, count -> TagStar? in
                guard var other = stars[key] else { return nil }
                other.co = count
                other.score = Double(count)
                return other
            }
        return StarChart(core: stars[target.id] ?? target, related: related, taste: self, local: true)
    }

    static func bookmarkQuery(uid: Int64, r18: Int, excludeAI: Bool) -> SQLQuery {
        let shelves = [MirrorRestrict.public, .private].map {
            SQLValue.text(BookmarkShelf(ownerUid: uid, contentType: .illust, restrict: $0).key)
        }
        return SQLQuery(sql: """
            SELECT t.tagName, MAX(t.displayName), MAX(NULLIF(t.translatedName,'')), COUNT(DISTINCT t.targetId) AS cnt
            FROM bookmark_mirror_tag_table t JOIN bookmark_mirror_table b
            ON t.shelfKey = b.shelfKey AND t.targetId = b.targetId
            WHERE t.shelfKey IN (?, ?) AND b.xRestrict <= ? AND (? = 0 OR b.aiType != 2)
            GROUP BY t.tagName ORDER BY cnt DESC, t.tagName LIMIT 140
            """, args: shelves + [.int(Int64(r18)), .int(excludeAI ? 1 : 0)])
    }

    @MainActor static func load(uid: Int64, r18: Int, excludeAI: Bool) async -> Self {
        let history = HistoryStore.shared
        let now = Date.now
        let entries = history.owner == uid ? Array(history.entries.lazy.filter {
            $0.kind == .illust && now.timeIntervalSince($0.viewedAt) <= 30 * 86400
        }.prefix(120)) : []
        async let facets = BookmarkMirrorDatabase.shared.rawTagFacets(bookmarkQuery(uid: uid, r18: r18, excludeAI: excludeAI))
        let recent = await decodeHistory(entries)
        var taste = StarTaste()
        let mute = MuteStore.shared
        for (entry, work) in recent {
            guard (work.xRestrict ?? 0) <= r18, !mute.isIllustMuted(work.id),
                  !mute.filter([work], hideAI: excludeAI).isEmpty else { continue }
            let stars = (work.tags ?? []).compactMap { tag -> TagStar? in
                guard let name = tag.name, TagStar.allowed(name) else { return nil }
                return TagStar(tag: name, translation: tag.translatedName, preview: VaultPreview.url(entry.imageURL))
            }
            taste.visit(stars, ageDays: now.timeIntervalSince(entry.viewedAt) / 86400)
        }
        for facet in (try? await facets) ?? [] where TagStar.allowed(facet.displayName) {
            taste.bookmark(TagStar(tag: facet.displayName, translation: facet.translatedName.isEmpty ? nil : facet.translatedName),
                           count: facet.hitCount)
        }
        for (i, tag) in VaultChannelStore.suggestions.enumerated() where !TagStar.isNoise(tag) {
            taste.add(TagStar(tag: tag), hits: 0, weight: max(0.6, 3.2 - Double(i) * 0.18))
        }
        return taste
    }

    private static func decodeHistory(_ entries: [HistoryStore.Entry]) async -> [(HistoryStore.Entry, Illust)] {
        let decoder = JSONDecoder()
        return entries.compactMap { entry in
            guard let json = entry.sourceJSON, let work = try? decoder.decode(Illust.self, from: Data(json.utf8)) else { return nil }
            return (entry, work)
        }
    }
}

/// Account-local fog progress. Ordered eviction retains the most recent discoveries.
struct StarDiscoveries {
    let uid: Int64
    var defaults: UserDefaults = .standard
    private var key: String { "tag_constellation_explorer_v1.discovered_tags_u_\(uid)" }
    var keys: [String] { defaults.stringArray(forKey: key) ?? [] }

    func save(_ node: TagStar) {
        let translation = TagStar.key(node.translation)
        let ids = translation.isEmpty || translation == node.id ? [node.id] : [node.id, translation]
        let updated = keys.filter { !ids.contains($0) } + ids
        defaults.set(Array(updated.suffix(600)), forKey: key)
    }
}
