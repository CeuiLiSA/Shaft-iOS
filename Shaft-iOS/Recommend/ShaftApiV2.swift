import Foundation
import CryptoKit

// MARK: - Config & anonymous identity

/// Configuration + anonymous identity for the self-hosted **shaft-api-v2**
/// backend (当前最热 / 站长推荐·本月收藏 / 操作记录 + anonymous event reporting).
/// 1:1 with Android `BuildConfig.SHAFT_EVENTS_BASE_URL` / `SHAFT_EVENTS_HMAC`
/// and `EventReporter`'s anonymous `client_id`.
///
/// This backend is NOT pixiv — its own base URL, no pixiv token, no direct-conn.
enum ShaftEventsConfig {
    /// shaft-api-v2 base. Upstream default is a plaintext-HTTP IP; the matching
    /// ATS exception lives in `Info.plist`. Read endpoints need no auth.
    static let baseURL = URL(string: "http://36.138.103.18:30009")!

    /// HMAC-SHA256 secret for the WRITE path (events/batch, uid-bindings) — the
    /// same value as the server's `/etc/shaft-api-v2/events-hmac-secret` and the
    /// Android build's `SHAFT_EVENTS_HMAC`. The key is the secret's ASCII bytes
    /// verbatim (NOT hex-decoded), matching Node's `crypto.createHmac('sha256', secret)`.
    /// Empty here would disable reporting (fork-build behavior). Kept in-source
    /// because this is a PRIVATE repo; move to a gitignored xcconfig if it ever
    /// goes public.
    static let hmacSecret = "f193c37033335db2c05dc03e10d38f6fe780b8f70391b6114181e46770f1dfc4"

    static var hmacEnabled: Bool { !hmacSecret.isEmpty }

    static let platform = "ios"
    static let channel = "github"
    static var appVersion: String {
        (Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String) ?? "1.0"
    }

    private static let clientIdKey = "shaft_events_client_id_v1"
    /// Guards the check-generate-store sequence below: the reporter actor and the
    /// main-thread `EventHistoryVM`/`bindUid` can first-access `clientId`
    /// concurrently, and without this lock they could each mint a different id and
    /// clobber each other — the reporter would then write under one fingerprint
    /// while 操作记录 queries another, showing an empty history forever.
    private static let clientIdLock = NSLock()

    /// sha256(randomUUID | randomUUID) — a stable 64-hex anonymous fingerprint,
    /// generated once and reused forever. Never the pixiv uid (that link lives
    /// only server-side in the uid-bindings table). Matches upstream `EventReporter`.
    static var clientId: String {
        clientIdLock.lock()
        defer { clientIdLock.unlock() }
        if let existing = UserDefaults.standard.string(forKey: clientIdKey),
           existing.count == 64 {
            return existing
        }
        let seed = UUID().uuidString + "|" + UUID().uuidString
        let hex = SHA256.hash(data: Data(seed.utf8)).map { String(format: "%02x", $0) }.joined()
        UserDefaults.standard.set(hex, forKey: clientIdKey)
        return hex
    }
}

enum ShaftApiError: Error { case http(Int), badURL, decode }

// MARK: - Read client (no auth)

/// Read-only client for shaft-api-v2's public endpoints. Each response `item`
/// embeds the full IllustsBean/NovelBean/UserBean JSON (`bean`/`meta`), which we
/// decode with the existing `Illust`/`Novel`/`PixivUser` decoders — no second
/// Pixiv call. Decoding is done by hand (JSONSerialization) so we can clear the
/// reporter's stale `is_bookmarked` and lift the trending score onto the model.
actor ShaftApiV2Client {
    static let shared = ShaftApiV2Client()

    let base = ShaftEventsConfig.baseURL
    /// Corpus shelves are served by the public pixshaft-api origin rather than
    /// the legacy shaft-api-v2 process that owns the recommendation feeds.
    private let corpusBase = URL(string: "https://pixshaft.com")!
    private let session: URLSession

    init() {
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 15
        cfg.waitsForConnectivity = false
        session = URLSession(configuration: cfg)
    }

    // 当前最热 — window nil = live recency feed; day/week/month = live 日/周/月榜.
    func recentWorks(type: String, window: String?, limit: Int = 60, offset: Int = 0) async throws -> WorksPage {
        var q = [URLQueryItem(name: "type", value: type),
                 URLQueryItem(name: "limit", value: String(limit)),
                 URLQueryItem(name: "offset", value: String(offset))]
        if let window { q.append(URLQueryItem(name: "window", value: window)) }
        let data = try await getData(path: "/api/v1/recent/works", query: q)
        return decodeWorks(data, type: type, scoreFromBookmark: true)
    }

    // 站长推荐 / 本月收藏 — upstream hard-codes window=week, sort=bookmark, include_meta=1.
    func trendingWorks(type: String, window: String = "week", sort: String = "bookmark",
                       limit: Int = 60, offset: Int = 0) async throws -> WorksPage {
        let q = [URLQueryItem(name: "type", value: type),
                 URLQueryItem(name: "window", value: window),
                 URLQueryItem(name: "limit", value: String(limit)),
                 URLQueryItem(name: "sort", value: sort),
                 URLQueryItem(name: "include_meta", value: "1"),
                 URLQueryItem(name: "offset", value: String(offset))]
        let data = try await getData(path: "/api/v1/trending/works", query: q)
        // trending uses the weighted `score`; recent uses raw bookmark_count.
        return decodeWorks(data, type: type, scoreFromBookmark: false)
    }

    /// 发现页首屏聚合 — one `/api/v1/discover` call fills both shaft-api-v2
    /// shelves (本月收藏 `site` / 当前最热 `recent`), 1:1 with upstream
    /// `DiscoverViewModel.loadDiscover`: `site` scores by weighted `score`,
    /// `recent` by raw `bookmark_count`; reporter bookmark state cleared;
    /// beans without a `user` dropped; each shelf truncated to `limit`.
    func discover(limit: Int = 12) async throws -> DiscoverShelves {
        // No query → build the URL directly (an empty queryItems array would leave a dangling "?").
        let data = try await getData(url: base.appendingPathComponent("/api/v1/discover"))
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ShaftApiError.decode
        }
        func shelf(_ key: String, scoreFromBookmark: Bool) -> [Illust] {
            let items = (obj[key] as? [String: Any])?["items"] as? [[String: Any]] ?? []
            return Array(decodeIllusts(items, scoreFromBookmark: scoreFromBookmark)
                .filter { $0.user != nil }
                .prefix(limit))
        }
        return DiscoverShelves(site: shelf("site", scoreFromBookmark: false),
                               recent: shelf("recent", scoreFromBookmark: true))
    }

    /// Account-aware daily recommendations. The Android Center signs the
    /// exact JSON body with the shared Shaft HMAC key before posting it; keep
    /// the same contract here so iOS can render the personalized feed.
    func dailyRecommendations(uid: Int64, cursor: String? = nil) async throws -> DailyRecommendationsPage {
        guard uid > 0, ShaftEventsConfig.hmacEnabled else { throw ShaftApiError.http(401) }
        var body: [String: Any] = [
            "uid": uid,
            "client_id": ShaftEventsConfig.clientId,
            "ts": Int64(Date().timeIntervalSince1970 * 1000),
            "type": "illust",
        ]
        if let cursor { body["cursor"] = cursor }
        let bodyData = try JSONSerialization.data(withJSONObject: body)
        var request = URLRequest(url: base.appendingPathComponent("/api/v1/recommendations/daily"))
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue(Self.signHex(bodyData, secret: ShaftEventsConfig.hmacSecret), forHTTPHeaderField: "X-Shaft-Sign")
        request.httpBody = bodyData
        let (data, response) = try await session.data(for: request)
        guard let http = response as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ShaftApiError.http((response as? HTTPURLResponse)?.statusCode ?? -1)
        }
        guard let object = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ShaftApiError.decode
        }
        let rawItems = object["items"] as? [[String: Any]] ?? []
        let decoder = JSONDecoder()
        let illusts = rawItems.compactMap { item -> Illust? in
            var candidate = (item["bean"] as? [String: Any]) ?? item
            // The stored bean belongs to its reporter, not the current reader.
            // Keep local InteractionStore overrides, but never inherit that heart.
            candidate["is_bookmarked"] = false
            guard let json = try? JSONSerialization.data(withJSONObject: candidate) else { return nil }
            return try? decoder.decode(Illust.self, from: json)
        }
        return DailyRecommendationsPage(
            illusts: illusts,
            nextCursor: object["next_cursor"] as? String,
            date: object["date"] as? String,
            refreshAt: Self.int64(object["refresh_at"]),
            mode: object["mode"] as? String
        )
    }

    // 操作记录 — reads this client's own event log by client_id (public, no auth).
    func eventsHistory(clientId: String, limit: Int = 50, before: Int64? = nil) async throws -> EventHistoryPage {
        var q = [URLQueryItem(name: "client_id", value: clientId),
                 URLQueryItem(name: "limit", value: String(limit))]
        if let before { q.append(URLQueryItem(name: "before", value: String(before))) }
        let data = try await getData(path: "/api/v1/events/history", query: q)
        return decodeHistory(data)
    }

    // "热门搜索" is the server-backed corpus shelf used by FragmentCenter.
    // The Android response is intentionally kept loose (preview entries are
    // just image URLs), so decode it defensively and let the page show whatever
    // the current server version provides.
    func corpusTags(limit: Int = 200, minWorks: Int = 30, r18: Int = 0) async throws -> [CorpusTagSummary] {
        let data = try await getCorpusData(path: "/v1/corpus/tags", query: [
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "min_works", value: String(minWorks)),
            URLQueryItem(name: "r18", value: String(r18)),
        ])
        return try Self.decodeCorpusTags(data).tags
    }

    func tagRank(r18: Int, cursor: String? = nil) async throws -> CorpusTagPage {
        var query = [URLQueryItem(name: "r18", value: String(r18))]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        let data = try await getCorpusData(path: "/v1/discover/tag-rank", query: query)
        return try Self.decodeCorpusTags(data)
    }

    static func decodeCorpusTags(_ data: Data) throws -> CorpusTagPage {
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let raw = obj["tags"] as? [[String: Any]] else { throw ShaftApiError.decode }
        let tags = raw.compactMap { item -> CorpusTagSummary? in
            guard let name = item["name"] as? String, !name.isEmpty else { return nil }
            let count = Self.int64(item["count"]) ?? Self.int64(item["work_count"]) ?? 0
            let preview = (item["preview"] as? [Any])?.compactMap { value -> String? in
                if let s = value as? String { return s }
                if let image = value as? [String: Any] {
                    return (image["url"] as? String) ?? (image["medium"] as? String)
                }
                return nil
            } ?? []
            return CorpusTagSummary(name: name, count: count, previewURLs: preview)
        }
        return CorpusTagPage(tags: tags, nextCursor: obj["next_cursor"] as? String)
    }

    func corpusWorks(tag: String, cursor: String? = nil, limit: Int = 30, r18: Int = 0,
                     byKeyword: Bool = false, sort: String? = nil, excludeAI: Bool = false,
                     secondTag: String? = nil) async throws -> CorpusWorksPage {
        var query = [
            URLQueryItem(name: byKeyword ? "keyword" : "tag", value: tag),
            URLQueryItem(name: "limit", value: String(limit)),
            URLQueryItem(name: "r18", value: String(r18)),
        ]
        if let cursor { query.append(URLQueryItem(name: "cursor", value: cursor)) }
        if let secondTag {
            query.append(.init(name: "tag2", value: secondTag))
            query.append(.init(name: "kind", value: "illust"))
        }
        if let sort { query.append(.init(name: "sort", value: sort)) }
        if excludeAI { query.append(.init(name: "ai", value: "exclude")) }
        let data = try await getCorpusData(path: "/v1/corpus/works", query: query, timeout: secondTag == nil ? 15 : 4.5)
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            throw ShaftApiError.decode
        }
        let raws = (obj["illusts"] as? [[String: Any]])
            ?? (obj["items"] as? [[String: Any]])
            ?? []
        let decoder = JSONDecoder()
        let illusts = raws.compactMap { item -> Illust? in
            let candidate = (item["bean"] as? [String: Any]) ?? item
            guard let json = try? JSONSerialization.data(withJSONObject: candidate) else { return nil }
            return try? decoder.decode(Illust.self, from: json)
        }
        return CorpusWorksPage(
            illusts: illusts,
            nextCursor: (obj["next_cursor"] as? String) ?? (obj["nextCursor"] as? String)
        )
    }

    func corpusTopicAuthors(tag: String, r18: Int) async throws -> CorpusTopicAuthors {
        let data = try await getCorpusData(path: "/v1/corpus/topic-authors", query: [
            URLQueryItem(name: "tag", value: tag), URLQueryItem(name: "r18", value: String(r18)),
        ])
        return try JSONDecoder().decode(CorpusTopicAuthors.self, from: data)
    }

    func corpusTopicUpdates(tags: [String], r18: Int, excludeAI: Bool = false, seed: Int? = nil,
                            limit: Int = 60) async throws -> CorpusTopicUpdates {
        let url = corpusBase.appendingPathComponent("/v1/corpus/topic-updates")
        var request = URLRequest(url: url)
        request.timeoutInterval = 15
        request.httpMethod = "POST"
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = try JSONEncoder().encode(CorpusTopicUpdatesQuery(tags: tags, r18: r18, limit: limit, excludeAi: excludeAI ? true : nil, seed: seed))
        let data = try await rankData(request, required: .max)
        return try JSONDecoder().decode(CorpusTopicUpdates.self, from: data)
    }

    /// Follow a server-supplied absolute `next_url` verbatim (trending/recent paging).
    func worksByUrl(_ url: String, type: String, scoreFromBookmark: Bool) async throws -> WorksPage {
        guard let u = URL(string: url) else { throw ShaftApiError.badURL }
        let data = try await getData(url: u)
        return decodeWorks(data, type: type, scoreFromBookmark: scoreFromBookmark)
    }

    // MARK: transport

    func getData(path: String, query: [URLQueryItem]) async throws -> Data {
        var comps = URLComponents(url: base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        comps.queryItems = query
        guard let url = comps.url else { throw ShaftApiError.badURL }
        return try await getData(url: url)
    }
    func getData(url: URL, timeout: TimeInterval = 15) async throws -> Data {
        var req = URLRequest(url: url)
        req.timeoutInterval = timeout
        if let required = Self.requiredRankTier(url) { return try await rankData(req, required: required) }
        let (data, resp) = try await session.data(for: req)
        guard let http = resp as? HTTPURLResponse, (200..<300).contains(http.statusCode) else {
            throw ShaftApiError.http((resp as? HTTPURLResponse)?.statusCode ?? -1)
        }
        return data
    }

    static func requiresRankTicket(_ url: URL) -> Bool {
        requiredRankTier(url) != nil
    }

    static func requiredRankTier(_ url: URL) -> RankMembership? {
        guard url.user == nil, url.password == nil else { return nil }
        if url.scheme == "https", url.host == "pixshaft.com", (url.port ?? 443) == 443 {
            if url.path == "/v1/tags/suggest" { return .pro }
            let paths = ["/v1/tags/related", "/v1/artists/directory", "/v1/artists/search",
                         "/v1/corpus/tags", "/v1/corpus/works", "/v1/corpus/topic-authors", "/v1/corpus/topic-updates",
                         "/v1/discover/tag-rank", "/v1/discover/consistent-artists", "/v1/discover/conversion-works",
                         "/v1/discover/ugoira-works", "/v1/discover/series-works", "/v1/discover/novel-works",
                         "/v1/discover/rising-works",
                         "/v1/discover/single-works", "/v1/discover/gallery-works"]
            return paths.contains(url.path) ? .max : nil
        }
        let base = ShaftEventsConfig.baseURL
        guard url.scheme == base.scheme, url.host == base.host, url.port == base.port else { return nil }
        let params = URLComponents(url: url, resolvingAgainstBaseURL: false)?.queryItems ?? []
        switch url.path {
        case "/api/v1/discover/artists":
            return params.contains(.init(name: "sort", value: "avg")) ? .max : nil
        case "/api/v1/discover/most-bookmarked":
            if params.contains(where: { $0.name == "year" && $0.value?.isEmpty == false }) { return .max }
            if params.contains(where: { ["month", "tag", "length"].contains($0.name) && $0.value?.isEmpty == false }) { return .pro }
            return nil
        case "/api/v1/discover/series", "/api/v1/discover/wallpapers", "/api/v1/trending/users":
            return .pro
        default:
            return nil
        }
    }

    private func rankData(_ original: URLRequest, required: RankMembership) async throws -> Data {
        let uid = BookmarkMirrorService.loggedInUid()
        let entitled = await MainActor.run {
            RankEntitlements.shared.owner == uid && RankEntitlements.shared.effectiveTier() >= required
        }
        var ticket = entitled ? await RankTicketStore.shared.value(uid: uid) : nil
        for attempt in 0...1 {
            try Task.checkCancellation()
            guard uid == BookmarkMirrorService.loggedInUid() else { throw CancellationError() }
            var request = original
            request.cachePolicy = .reloadIgnoringLocalCacheData
            request.setValue(ticket, forHTTPHeaderField: "X-Shaft-Entitlement")
            let (data, response) = try await session.data(for: request, delegate: RankRedirectPolicy())
            guard uid == BookmarkMirrorService.loggedInUid() else { throw CancellationError() }
            guard let http = response as? HTTPURLResponse else { throw ShaftApiError.decode }
            if attempt == 0, let old = ticket,
               http.statusCode == 403 || http.value(forHTTPHeaderField: "X-Shaft-Rank-Preview") == "1",
               let renewed = await RankTicketStore.shared.value(uid: uid, rejecting: old), renewed != old {
                ticket = renewed
                continue
            }
            guard (200..<300).contains(http.statusCode) else { throw ShaftApiError.http(http.statusCode) }
            return data
        }
        throw ShaftApiError.decode
    }

    func getCorpusData(path: String, query: [URLQueryItem], timeout: TimeInterval = 15) async throws -> Data {
        var comps = URLComponents(url: corpusBase.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        comps.queryItems = query
        guard let url = comps.url else { throw ShaftApiError.badURL }
        return try await getData(url: url, timeout: timeout)
    }

    private static func signHex(_ data: Data, secret: String) -> String {
        let key = SymmetricKey(data: Data(secret.utf8))
        let mac = HMAC<SHA256>.authenticationCode(for: data, using: key)
        return mac.map { String(format: "%02x", $0) }.joined()
    }

    // MARK: decode

    /// JSON numbers usually arrive as `NSNumber`, but a backend may serialize a
    /// 64-bit id as a string to preserve precision — accept both so ids/scores
    /// are never silently dropped.
    static func int64(_ v: Any?) -> Int64? {
        if let n = v as? NSNumber { return n.int64Value }
        if let s = v as? String { return Int64(s) }
        return nil
    }
    static func double(_ v: Any?) -> Double? {
        if let n = v as? NSNumber { return n.doubleValue }
        if let s = v as? String { return Double(s) }
        return nil
    }

    /// Illust-only variant of `decodeWorks` over an already-parsed `items` array
    /// (the `/discover` aggregate nests two of them).
    private func decodeIllusts(_ rawItems: [[String: Any]], scoreFromBookmark: Bool) -> [Illust] {
        let dec = JSONDecoder()
        var illusts: [Illust] = []
        for it in rawItems {
            guard var bean = it["bean"] as? [String: Any] else { continue }
            bean["is_bookmarked"] = false
            let score = scoreFromBookmark
                ? Double(Self.int64(it["bookmark_count"]) ?? 0)
                : (Self.double(it["score"]) ?? 0)
            guard let beanData = try? JSONSerialization.data(withJSONObject: bean),
                  var il = try? dec.decode(Illust.self, from: beanData) else { continue }
            il.trendingScore = score
            illusts.append(il)
        }
        return illusts
    }

    private func decodeWorks(_ data: Data, type: String, scoreFromBookmark: Bool) -> WorksPage {
        let dec = JSONDecoder()
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return WorksPage(illusts: [], novels: [], nextUrl: nil)
        }
        let nextUrl = obj["next_url"] as? String
        let rawItems = obj["items"] as? [[String: Any]] ?? []
        var illusts: [Illust] = []
        var novels: [Novel] = []
        for it in rawItems {
            guard var bean = it["bean"] as? [String: Any] else { continue }
            // Clear the reporter's bookmark snapshot — the current user bookmarks
            // under their own name (display resolves via InteractionStore anyway).
            bean["is_bookmarked"] = false
            let score = scoreFromBookmark
                ? Double(Self.int64(it["bookmark_count"]) ?? 0)
                : (Self.double(it["score"]) ?? 0)
            guard let beanData = try? JSONSerialization.data(withJSONObject: bean) else { continue }
            if type == "novel" {
                if var n = try? dec.decode(Novel.self, from: beanData) {
                    n.trendingScore = score
                    novels.append(n)
                }
            } else {
                if var il = try? dec.decode(Illust.self, from: beanData) {
                    il.trendingScore = score
                    illusts.append(il)
                }
            }
        }
        return WorksPage(illusts: illusts, novels: novels, nextUrl: nextUrl)
    }

    private func decodeHistory(_ data: Data) -> EventHistoryPage {
        let dec = JSONDecoder()
        guard let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return EventHistoryPage(entries: [], nextBefore: nil)
        }
        let nextBefore = Self.int64(obj["next_before"])
        let rawItems = obj["items"] as? [[String: Any]] ?? []
        var entries: [EventHistoryEntry] = []
        for it in rawItems {
            guard let id = Self.int64(it["id"]),
                  let eventType = it["event_type"] as? String,
                  let targetType = it["target_type"] as? String,
                  let targetId = Self.int64(it["target_id"]) else { continue }
            let ts = Self.int64(it["ts"]) ?? 0
            var illust: Illust?; var novel: Novel?; var user: PixivUser?
            if var meta = it["meta"] as? [String: Any] {
                meta["is_bookmarked"] = false
                if let metaData = try? JSONSerialization.data(withJSONObject: meta) {
                    switch targetType {
                    case "user": user = try? dec.decode(PixivUser.self, from: metaData)
                    case "novel": novel = try? dec.decode(Novel.self, from: metaData)
                    default: illust = try? dec.decode(Illust.self, from: metaData)
                    }
                }
            }
            entries.append(EventHistoryEntry(id: id, ts: ts, eventType: eventType,
                                             targetType: targetType, targetId: targetId,
                                             illust: illust, novel: novel, user: user))
        }
        return EventHistoryPage(entries: entries, nextBefore: nextBefore)
    }
}

// MARK: - Result types

struct WorksPage {
    var illusts: [Illust]
    var novels: [Novel]
    var nextUrl: String?
}

struct CorpusTagSummary: Identifiable, Sendable {
    let name: String
    let count: Int64
    let previewURLs: [String]
    var id: String { name }
}

struct CorpusTagPage: Sendable {
    let tags: [CorpusTagSummary]
    let nextCursor: String?
}

struct CorpusWorksPage: Sendable {
    let illusts: [Illust]
    let nextCursor: String?
}

struct CorpusTopicAuthor: Decodable, Sendable, Identifiable {
    let user: PixivUser
    let illusts: [Illust]
    var id: Int64 { user.id }
}

struct CorpusTopicAuthors: Decodable, Sendable {
    let authors: [CorpusTopicAuthor]
    let pending: Bool
    let incomplete: Bool
}

private struct CorpusTopicUpdatesQuery: Encodable {
    let tags: [String]
    let r18: Int
    let limit: Int
    let excludeAi: Bool?
    let seed: Int?
}

struct CorpusTopicUpdates: Decodable, Sendable {
    let illusts: [Illust]
    let pending: Bool
    let incomplete: Bool
}

struct DailyRecommendationsPage: Sendable {
    let illusts: [Illust]
    let nextCursor: String?
    let date: String?
    let refreshAt: Int64?
    let mode: String?
}

/// `/api/v1/discover` result — the two Discover-tab shelves.
struct DiscoverShelves {
    var site: [Illust]
    var recent: [Illust]
}

struct EventHistoryPage {
    var entries: [EventHistoryEntry]
    var nextBefore: Int64?
}

struct EventHistoryEntry: Identifiable {
    let id: Int64
    let ts: Int64
    let eventType: String
    let targetType: String
    let targetId: Int64
    let illust: Illust?
    let novel: Novel?
    let user: PixivUser?
}

// MARK: - Trending score pill format (upstream TrendingScoreFormat)

enum TrendingScore {
    /// "▲ N" with k/M compaction; nil (hidden) for score ≤ 0 / NaN.
    static func label(_ score: Double?) -> String? {
        // `s` arrives from the backend over plaintext HTTP — NEVER Int()-convert an
        // unbounded Double (that traps on out-of-range values like 1e300). Compare
        // in Double space; only the safe [1, 1000) range is narrowed to Int.
        guard let s = score, s.isFinite, s >= 1 else { return nil }
        if s >= 1_000_000 { return "▲ " + String(format: "%.1fM", s / 1_000_000) }
        if s >= 1_000 { return "▲ " + String(format: "%.1fk", s / 1_000) }
        return "▲ \(Int(s))"
    }
}
