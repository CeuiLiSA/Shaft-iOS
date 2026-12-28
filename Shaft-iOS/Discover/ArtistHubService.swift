import Foundation
import Observation

// MARK: - Artist Hub Enums & Query Spec (1:1 Pixiv-Shaft ArtistHubModels.kt)

enum ArtistHubTab: String, CaseIterable, Identifiable, Hashable, Codable, Sendable {
    case explore
    case request
    case tags
    case archive

    var id: String { rawValue }

    static func fromArg(_ raw: String?) -> Self {
        raw.flatMap(Self.init(rawValue:)) ?? .explore
    }
}

enum ArtistHubKind: String, CaseIterable, Identifiable, Hashable, Sendable {
    case all
    case illust
    case manga
    case novel

    var id: String { rawValue }

    static func fromApi(_ raw: String?) -> Self {
        raw.flatMap(Self.init(rawValue:)) ?? .all
    }
}

enum ArtistHubSort: String, CaseIterable, Identifiable, Hashable, Sendable {
    case popular
    case p50
    case recent
    case prolific

    var id: String { rawValue }

    static func fromApi(_ raw: String?) -> Self {
        raw.flatMap(Self.init(rawValue:)) ?? .popular
    }
}

enum ArtistHubArchiveLens: Hashable, Sendable {
    case prolific
    case series
    case tool(String)
}

/// Immutable directory query spec for `GET /v1/artists/directory`.
struct ArtistHubQuery: Hashable, Sendable {
    var apiTab: String = "all"
    var kind: ArtistHubKind = .all
    var sort: ArtistHubSort = .popular
    var tag: String? = nil
    var tool: String? = nil
    var acceptRequest: Bool = false
    var hasProfile: Bool = false
    var excludeAI: Bool = false

    var hasActiveExploreFilters: Bool {
        acceptRequest || hasProfile || excludeAI
    }

    /// Free users may preview page 1 of default Explore (`tab=all&kind=all&sort=popular`
    /// with no tag, tool, or advanced filters) when `rankGateEnabled` is active.
    var allowsFirstPagePreview: Bool {
        apiTab == "all" &&
        kind == .all &&
        sort == .popular &&
        (tag?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) &&
        (tool?.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ?? true) &&
        !acceptRequest &&
        !hasProfile &&
        !excludeAI
    }

    func mountKey(uid: Int64, r18: Int) -> String {
        "\(uid):\(r18):\(apiTab):\(kind.rawValue):\(sort.rawValue):\(tag ?? ""):\(tool ?? ""):\(acceptRequest):\(hasProfile):\(excludeAI)"
    }

    func queryItems(r18: Int, limit: Int = ArtistHubRules.pageLimit, cursor: String? = nil) -> [URLQueryItem] {
        var items = [
            URLQueryItem(name: "tab", value: apiTab),
            URLQueryItem(name: "kind", value: kind.rawValue),
            URLQueryItem(name: "sort", value: sort.rawValue),
            URLQueryItem(name: "r18", value: String(r18)),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        if let tag = tag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty {
            items.append(URLQueryItem(name: "tag", value: tag))
        }
        if let tool = tool?.trimmingCharacters(in: .whitespacesAndNewlines), !tool.isEmpty {
            items.append(URLQueryItem(name: "tool", value: tool))
        }
        if acceptRequest {
            items.append(URLQueryItem(name: "accept_request", value: "1"))
        }
        if hasProfile {
            items.append(URLQueryItem(name: "has_profile", value: "1"))
        }
        if excludeAI {
            items.append(URLQueryItem(name: "ai", value: "exclude"))
        }
        if let cursor, !cursor.isEmpty {
            items.append(URLQueryItem(name: "cursor", value: cursor))
        }
        return items
    }
}

// MARK: - DTOs (1:1 PixshaftApi.kt)

struct ArtistHubToolBucket: Decodable, Hashable, Identifiable, Sendable {
    let key: String
    let label: String
    let count: Int
    var id: String { key }

    init(key: String, label: String, count: Int) {
        self.key = key
        self.label = label
        self.count = count
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        key = (try? c.decode(String.self, forKey: .key)) ?? ""
        label = (try? c.decode(String.self, forKey: .label)) ?? key
        count = Self.decodeInt(c, forKey: .count)
    }

    private enum CodingKeys: String, CodingKey { case key, label, count }

    private static func decodeInt(_ c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> Int {
        if let v = try? c.decode(Int.self, forKey: key) { return v }
        if let s = try? c.decode(String.self, forKey: key), let v = Int(s) { return v }
        return 0
    }
}

struct ArtistHubHotTag: Decodable, Hashable, Identifiable, Sendable {
    let name: String
    let artistCount: Int
    let requestCount: Int
    var id: String { name }

    init(name: String, artistCount: Int, requestCount: Int) {
        self.name = name
        self.artistCount = artistCount
        self.requestCount = requestCount
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        name = (try? c.decode(String.self, forKey: .name)) ?? ""
        artistCount = Self.decodeInt(c, forKey: .artistCount)
        requestCount = Self.decodeInt(c, forKey: .requestCount)
    }

    private enum CodingKeys: String, CodingKey {
        case name
        case artistCount = "artist_count"
        case requestCount = "request_count"
    }

    private static func decodeInt(_ c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> Int {
        if let v = try? c.decode(Int.self, forKey: key) { return v }
        if let s = try? c.decode(String.self, forKey: key), let v = Int(s) { return v }
        return 0
    }
}

struct ArtistHubStatsResponse: Decodable, Hashable, Sendable {
    let ok: Bool
    let builtAt: Int64
    let totalArtists: Int
    let corpusTotalArtists: Int
    let profiledArtists: Int
    let acceptRequestArtists: Int
    let seriesArtists: Int
    let prolificArtists: Int
    let heroBanners: [String]
    let toolBuckets: [ArtistHubToolBucket]
    let hotTags: [ArtistHubHotTag]

    init(
        ok: Bool = false,
        builtAt: Int64 = 0,
        totalArtists: Int = 0,
        corpusTotalArtists: Int = 0,
        profiledArtists: Int = 0,
        acceptRequestArtists: Int = 0,
        seriesArtists: Int = 0,
        prolificArtists: Int = 0,
        heroBanners: [String] = [],
        toolBuckets: [ArtistHubToolBucket] = [],
        hotTags: [ArtistHubHotTag] = []
    ) {
        self.ok = ok
        self.builtAt = builtAt
        self.totalArtists = totalArtists
        self.corpusTotalArtists = corpusTotalArtists
        self.profiledArtists = profiledArtists
        self.acceptRequestArtists = acceptRequestArtists
        self.seriesArtists = seriesArtists
        self.prolificArtists = prolificArtists
        self.heroBanners = heroBanners
        self.toolBuckets = toolBuckets
        self.hotTags = hotTags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = (try? c.decode(Bool.self, forKey: .ok)) ?? false
        builtAt = (try? c.decode(PixivNumericID.self, forKey: .builtAt).value) ?? 0
        totalArtists = Self.decodeInt(c, forKey: .totalArtists)
        corpusTotalArtists = Self.decodeInt(c, forKey: .corpusTotalArtists)
        profiledArtists = Self.decodeInt(c, forKey: .profiledArtists)
        acceptRequestArtists = Self.decodeInt(c, forKey: .acceptRequestArtists)
        seriesArtists = Self.decodeInt(c, forKey: .seriesArtists)
        prolificArtists = Self.decodeInt(c, forKey: .prolificArtists)
        heroBanners = ((try? c.decode([String?].self, forKey: .heroBanners)) ?? []).compactMap { $0 }.filter { !$0.isEmpty }
        toolBuckets = ((try? c.decode([ArtistHubToolBucket].self, forKey: .toolBuckets)) ?? []).filter { !$0.key.isEmpty }
        hotTags = ((try? c.decode([ArtistHubHotTag].self, forKey: .hotTags)) ?? []).filter { !$0.name.isEmpty }
    }

    private enum CodingKeys: String, CodingKey {
        case ok
        case builtAt = "built_at"
        case totalArtists = "total_artists"
        case corpusTotalArtists = "corpus_total_artists"
        case profiledArtists = "profiled_artists"
        case acceptRequestArtists = "accept_request_artists"
        case seriesArtists = "series_artists"
        case prolificArtists = "prolific_artists"
        case heroBanners = "hero_banners"
        case toolBuckets = "tool_buckets"
        case hotTags = "hot_tags"
    }

    private static func decodeInt(_ c: KeyedDecodingContainer<CodingKeys>, forKey key: CodingKeys) -> Int {
        if let v = try? c.decode(Int.self, forKey: key) { return v }
        if let s = try? c.decode(String.self, forKey: key), let v = Int(s) { return v }
        return 0
    }
}

struct ArtistHubProfile: Hashable, Sendable {
    let hasProfile: Bool
    let isAcceptRequest: Bool
    let isPremium: Bool
    let backgroundImageUrl: String?
    let commentSnippet: String?
    let twitterUrl: String?
    let webpage: String?
    let tool: String?
    let toolGroup: String?
    let tablet: String?
    let totalIllusts: Int
    let totalManga: Int
    let totalNovels: Int
    let totalFollowUsers: Int
    let illustSeries: Int
    let novelSeries: Int
}

struct ArtistHubArtistStats: Hashable, Sendable {
    let corpusWorks: Int
    let corpusIllusts: Int
    let corpusNovels: Int
    let totalBookmarks: Int64
    let p50Bookmarks: Int
    let maxBookmarks: Int
    let latestWorkAt: Int64?
}

struct ArtistHubItem: Identifiable, Hashable, Sendable {
    let user: PixivUser
    let illusts: [Illust]
    let novels: [Novel]
    let profile: ArtistHubProfile?
    let stats: ArtistHubArtistStats?
    let topTags: [String]
    let badgeText: String?

    var id: Int64 { user.id }

    var isAcceptingRequest: Bool {
        profile?.isAcceptRequest == true || user.isAcceptRequest == true
    }

    /// Shared helper ensuring preview binding and tile clicks index the exact same novel list.
    func displayablePreviewNovels() -> [Novel] {
        illusts.count >= 3 ? [] : novels.filter { $0.realCoverURL != nil }
    }

    func heroFallbackURL() -> URL? {
        if let bg = profile?.backgroundImageUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
           bg.hasPrefix("https://"), let url = URL(string: bg) {
            return url
        }
        return illusts.first { ($0.xRestrict ?? 0) == 0 }
            .flatMap { ($0.imageUrls?.large ?? $0.imageUrls?.medium).flatMap(URL.init(string:)) }
    }
}

struct ArtistHubDirectoryPage: Sendable {
    let total: Int
    let nextCursor: String?
    let preview: Bool
    let artists: [ArtistHubItem]
}

// MARK: - Business Rules & Formatters

enum ArtistHubRules {
    static let pageLimit = 30
    static let searchMaxLength = 64
    static let searchDebounceNanoseconds: UInt64 = 320_000_000
    static let resumeCursor = "shaft-rank-preview:resume"

    /// Narrowing content rating (e.g. R-18 -> SFW) drops tag selections so R-18 tags never stick in SFW mode.
    static func shouldResetTagsOnRatingChange(previousR18: Int, nextR18: Int) -> Bool {
        nextR18 < previousR18
    }

    /// Exact port of `FirstPartyApiSupport.formatCompactBookmark`.
    static func formatCompactBookmark(_ value: Double) -> String {
        guard value.isFinite, value >= 0 else { return "—" }
        let locale = Locale(identifier: "en_US_POSIX")
        if value >= 1_000_000 {
            return String(format: "%.1fM", locale: locale, value / 1_000_000)
        }
        if value >= 1_000 {
            return String(format: "%.1fK", locale: locale, value / 1_000)
        }
        return String(Int64(value))
    }

    /// Exact port of `formatArtistHubMetricsSummary`.
    static func formatMetricsSummary(item: ArtistHubItem, copy: VaultCopy) -> String? {
        guard let stats = item.stats else {
            let trimmed = item.badgeText?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            return trimmed.isEmpty ? nil : trimmed
        }
        let profile = item.profile
        var parts: [String] = []
        parts.reserveCapacity(3)
        if stats.p50Bookmarks >= 500 {
            parts.append(copy("artist_hub_metric_p50", formatCompactBookmark(Double(stats.p50Bookmarks))))
        }
        let siteTotal = (profile?.totalIllusts ?? 0) + (profile?.totalManga ?? 0) + (profile?.totalNovels ?? 0)
        if profile?.hasProfile == true, siteTotal > 0 {
            parts.append(copy("artist_hub_metric_archive_ratio", String(stats.corpusWorks), String(siteTotal)))
        } else if stats.corpusWorks > 0 {
            parts.append(copy("artist_hub_metric_archive_only", String(stats.corpusWorks)))
        }
        if (profile?.illustSeries ?? 0) > 0 || (profile?.novelSeries ?? 0) > 0 {
            parts.append(copy("artist_hub_metric_series"))
        }
        return parts.isEmpty ? nil : parts.joined(separator: " · ")
    }

    /// `RankPreviewPaging.nextCursor` parity for seamless free-preview -> MAX upgrade continuation.
    static func nextCursor(
        serverNext: String?,
        preview: Bool,
        itemCount: Int,
        previewLimit: Int = pageLimit,
        resumed: Bool
    ) -> String? {
        let clean = serverNext?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let clean, !clean.isEmpty { return clean }
        if preview, itemCount >= previewLimit, !resumed {
            return resumeCursor
        }
        return nil
    }
}

// MARK: - ShaftApiV2Client Artist Hub Endpoints

extension ShaftApiV2Client {
    func artistHubStats(r18: Int) async throws -> ArtistHubStatsResponse {
        let data = try await getCorpusData(
            path: "/v1/artists/stats",
            query: [URLQueryItem(name: "r18", value: String(r18))]
        )
        return try JSONDecoder().decode(ArtistHubStatsResponse.self, from: data)
    }

    func artistHubDirectory(
        _ query: ArtistHubQuery,
        r18: Int,
        limit: Int = ArtistHubRules.pageLimit,
        cursor: String? = nil
    ) async throws -> ArtistHubDirectoryPage {
        let data = try await getCorpusData(
            path: "/v1/artists/directory",
            query: query.queryItems(r18: r18, limit: limit, cursor: cursor)
        )
        return try Self.decodeArtistHubPage(data)
    }

    func artistHubSearch(
        query: String,
        acceptRequest: Bool,
        r18: Int,
        excludeAI: Bool,
        limit: Int = ArtistHubRules.pageLimit,
        cursor: String? = nil
    ) async throws -> ArtistHubDirectoryPage {
        var params = [
            URLQueryItem(name: "q", value: query),
            URLQueryItem(name: "r18", value: String(r18)),
            URLQueryItem(name: "limit", value: String(limit)),
        ]
        if acceptRequest { params.append(URLQueryItem(name: "accept_request", value: "1")) }
        if excludeAI { params.append(URLQueryItem(name: "ai", value: "exclude")) }
        if let cursor, !cursor.isEmpty { params.append(URLQueryItem(name: "cursor", value: cursor)) }
        let data = try await getCorpusData(path: "/v1/artists/search", query: params)
        return try Self.decodeArtistHubPage(data)
    }

    static func decodeArtistHubPage(_ data: Data) throws -> ArtistHubDirectoryPage {
        guard let root = try JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ShaftApiError.decode
        }
        let decoder = JSONDecoder()
        let rawArtists = root["artists"] as? [[String: Any]] ?? []
        let artists: [ArtistHubItem] = rawArtists.compactMap { row in
            guard let userDict = row["user"] as? [String: Any],
                  let userData = try? JSONSerialization.data(withJSONObject: userDict),
                  let user = try? decoder.decode(PixivUser.self, from: userData),
                  user.id > 0 else { return nil }

            let rawIllusts = row["illusts"] as? [[String: Any]] ?? []
            let illusts: [Illust] = rawIllusts.compactMap { raw in
                var sanitized = raw
                // Never inherit a reporter's bookmark state from the corpus index.
                sanitized["is_bookmarked"] = false
                guard let encoded = try? JSONSerialization.data(withJSONObject: sanitized) else { return nil }
                return try? decoder.decode(Illust.self, from: encoded)
            }

            let rawNovels = row["novels"] as? [[String: Any]] ?? []
            let novels: [Novel] = rawNovels.compactMap { raw in
                var sanitized = raw
                sanitized["is_bookmarked"] = false
                guard let encoded = try? JSONSerialization.data(withJSONObject: sanitized) else { return nil }
                return try? decoder.decode(Novel.self, from: encoded)
            }

            let profile: ArtistHubProfile? = (row["profile"] as? [String: Any]).map { p in
                ArtistHubProfile(
                    hasProfile: Self.boolValue(p["has_profile"]),
                    isAcceptRequest: Self.boolValue(p["is_accept_request"]),
                    isPremium: Self.boolValue(p["is_premium"]),
                    backgroundImageUrl: Self.trimmedString(p["background_image_url"]),
                    commentSnippet: Self.trimmedString(p["comment_snippet"]),
                    twitterUrl: Self.trimmedString(p["twitter_url"]),
                    webpage: Self.trimmedString(p["webpage"]),
                    tool: Self.trimmedString(p["tool"]),
                    toolGroup: Self.trimmedString(p["tool_group"]),
                    tablet: Self.trimmedString(p["tablet"]),
                    totalIllusts: Int(Self.int64(p["total_illusts"]) ?? 0),
                    totalManga: Int(Self.int64(p["total_manga"]) ?? 0),
                    totalNovels: Int(Self.int64(p["total_novels"]) ?? 0),
                    totalFollowUsers: Int(Self.int64(p["total_follow_users"]) ?? 0),
                    illustSeries: Int(Self.int64(p["illust_series"]) ?? 0),
                    novelSeries: Int(Self.int64(p["novel_series"]) ?? 0)
                )
            }

            let stats: ArtistHubArtistStats? = (row["stats"] as? [String: Any]).map { s in
                ArtistHubArtistStats(
                    corpusWorks: Int(Self.int64(s["corpus_works"]) ?? 0),
                    corpusIllusts: Int(Self.int64(s["corpus_illusts"]) ?? 0),
                    corpusNovels: Int(Self.int64(s["corpus_novels"]) ?? 0),
                    totalBookmarks: Self.int64(s["total_bookmarks"]) ?? 0,
                    p50Bookmarks: Int(Self.int64(s["p50_bookmarks"]) ?? 0),
                    maxBookmarks: Int(Self.int64(s["max_bookmarks"]) ?? 0),
                    latestWorkAt: Self.int64(s["latest_work_at"])
                )
            }

            let topTags = (row["top_tags"] as? [Any])?
                .compactMap { ($0 as? String)?.trimmingCharacters(in: .whitespacesAndNewlines) }
                .filter { !$0.isEmpty } ?? []

            return ArtistHubItem(
                user: user,
                illusts: illusts,
                novels: novels,
                profile: profile,
                stats: stats,
                topTags: topTags,
                badgeText: Self.trimmedString(row["badge_text"])
            )
        }

        return ArtistHubDirectoryPage(
            total: Int(Self.int64(root["total"]) ?? 0),
            nextCursor: Self.trimmedString(root["next_cursor"]),
            preview: Self.boolValue(root["preview"]),
            artists: artists
        )
    }

    private static func trimmedString(_ raw: Any?) -> String? {
        guard let value = raw as? String else { return nil }
        let trimmed = value.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? nil : trimmed
    }

    private static func boolValue(_ raw: Any?) -> Bool {
        if let b = raw as? Bool { return b }
        if let n = raw as? NSNumber { return n.intValue != 0 }
        if let s = raw as? String { return s == "true" || s == "1" }
        return false
    }
}

// MARK: - Paginated Feed State (Directory & Search)

@MainActor
@Observable
final class ArtistHubFeedModel {
    enum Source: Hashable, Sendable {
        case directory(ArtistHubQuery)
        case search(query: String, acceptRequest: Bool, excludeAI: Bool)
    }

    struct Request: Hashable, Sendable {
        let source: Source
        let r18: Int
        let gated: Bool
        let uid: Int64
    }

    private(set) var active: Request?
    var items: [ArtistHubItem] = []
    var nextCursor: String?
    var preview = false
    var busy = false
    var paging = false
    var error: String?
    var mirroredFollowed: Set<Int64> = []
    var mirroredOwner: Int64 = 0

    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var visitedCursors = Set<String>()
    @ObservationIgnored private var resumedFromPreview = false

    func matches(_ request: Request) -> Bool { active == request }

    func start(_ request: Request) async {
        guard active != request || (!busy && items.isEmpty && error == nil) else { return }
        active = request
        await refresh()
    }

    func refresh() async {
        guard let active else { return }
        await load(active, reset: true)
    }

    func loadMore() async {
        guard let active, !busy, !paging, nextCursor != nil else { return }
        await load(active, reset: false)
    }

    private func load(_ request: Request, reset: Bool) async {
        if reset {
            generation += 1
            items = []
            nextCursor = nil
            preview = false
            visitedCursors.removeAll()
            resumedFromPreview = false
            busy = true
            paging = false
        } else {
            guard nextCursor != nil else { return }
            paging = true
        }
        let currentGen = generation
        let rawCursor = reset ? nil : nextCursor
        let isResuming = rawCursor == ArtistHubRules.resumeCursor
        let effectiveCursor = isResuming ? nil : rawCursor
        error = nil
        defer {
            if generation == currentGen {
                busy = false
                paging = false
            }
        }
        do {
            let page: ArtistHubDirectoryPage
            switch request.source {
            case .directory(let query):
                page = try await ShaftApiV2Client.shared.artistHubDirectory(
                    query,
                    r18: request.r18,
                    limit: ArtistHubRules.pageLimit,
                    cursor: effectiveCursor
                )
            case .search(let q, let acceptRequest, let excludeAI):
                page = try await ShaftApiV2Client.shared.artistHubSearch(
                    query: q,
                    acceptRequest: acceptRequest,
                    r18: request.r18,
                    excludeAI: excludeAI,
                    limit: ArtistHubRules.pageLimit,
                    cursor: effectiveCursor
                )
            }
            guard generation == currentGen, !Task.isCancelled else { return }
            if isResuming { resumedFromPreview = true }

            var seen = Set(items.map(\.id))
            let added = page.artists.filter { $0.id > 0 && seen.insert($0.id).inserted }
            items.append(contentsOf: added)
            preview = page.preview

            let candidateNext: String?
            switch request.source {
            case .directory:
                candidateNext = ArtistHubRules.nextCursor(
                    serverNext: page.nextCursor,
                    preview: page.preview,
                    itemCount: page.artists.count,
                    resumed: resumedFromPreview
                )
            case .search:
                candidateNext = page.nextCursor
            }
            if let candidateNext, candidateNext == ArtistHubRules.resumeCursor || visitedCursors.insert(candidateNext).inserted {
                nextCursor = candidateNext
            } else {
                nextCursor = nil
            }
            await refreshMirroredFollows(for: items.map(\.id))
        } catch {
            if generation == currentGen, !isCancellation(error) {
                self.error = error.localizedDescription
            }
        }
    }

    func refreshMirroredFollows(for ids: [Int64]) async {
        let owner = InteractionStore.shared.ownerUid
        guard owner > 0, !ids.isEmpty else {
            mirroredFollowed = []
            mirroredOwner = owner
            return
        }
        let followed = await BookmarkMirrorService.shared.bookmarkedAmong(contentType: .user, targetIds: ids)
        guard !Task.isCancelled, owner == InteractionStore.shared.ownerUid else { return }
        mirroredFollowed = followed
        mirroredOwner = owner
    }
}
