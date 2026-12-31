import Foundation
import CryptoKit

struct VaultCopy {
    let tag: String
    fileprivate static let values: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "discovery-v3", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [String: String]].self, from: data)) ?? [:]
    }()

    func callAsFunction(_ key: String, _ args: String...) -> String {
        let table = Self.values
        let text = table[tag]?[key] ?? table["en"]?[key] ?? table["zh-Hans"]?[key] ?? PlazaCopy(tag: tag).text(key)
        return args.enumerated().reduce(text) { result, arg in
            result.replacingOccurrences(of: "%\(arg.offset + 1)$s", with: arg.element)
                .replacingOccurrences(of: "%\(arg.offset + 1)$d", with: arg.element)
        }.replacingOccurrences(of: "%%", with: "%")
    }
}

enum DiscoveryRank: String, Codable, Sendable, Hashable, CaseIterable {
    case conversion = "conversion_works", single = "single_works", gallery = "gallery_works", consistent = "consistent_artists"
    case rising = "rising_works", ugoira = "ugoira_works", series = "series_works", novel = "novel_works"

    var supportsSort: Bool { self == .series || self == .novel }
    var hasHero: Bool { supportsSort || self == .rising || self == .ugoira }

    var options: [String] {
        switch self {
        case .rising: ["30d", "90d"]
        case .ugoira: ["all", "recent"]
        case .series: ["manga", "novel"]
        case .novel: ["all", "short", "medium", "long"]
        case .conversion: ["all", "gem"]
        case .single: ["all", "original", "recent"]
        case .gallery: ["8p", "15p", "story"]
        case .consistent: ["p50", "hit_rate", "p25"]
        }
    }
}

/// Positive 31-bit seed generator strictly distinct from the previous value
/// (`FirstPartyApiSupport.nextRoamSeed` parity, commit `e2d794f25`).
enum VaultRoamSeed {
    static func next(previous: Int? = nil) -> Int {
        var candidate = Int.random(in: 1..<Int(Int32.max))
        if let previous, candidate == previous {
            candidate = candidate >= Int(Int32.max) - 1 ? 1 : candidate + 1
        }
        return candidate
    }
}

struct VaultFilters: Hashable {
    var kind = "illust"
    var sort = "popular"
    var minimum = 0
    var excludeAI = false
    static let thresholds = [0, 1000, 5000, 10000, 30000]

    static func defaultSort(for selector: VaultSelector) -> String {
        selector == .all ? "roam" : "popular"
    }

    static func defaultFilters(for selector: VaultSelector) -> Self {
        Self(sort: defaultSort(for: selector))
    }

    func effectiveSort(for selector: VaultSelector) -> String {
        if sort == "roam" && selector != .all { return "popular" }
        if sort == "shelf" {
            if case .keyword = selector { return "shelf" }
            return "popular"
        }
        return sort
    }

    func previewable(for selector: VaultSelector) -> Bool {
        let resolved = effectiveSort(for: selector)
        let allowedSort = resolved == "popular" || (resolved == "roam" && selector == .all)
        return kind == "illust" && allowedSort && minimum == 0 && !excludeAI
    }

    var previewable: Bool { previewable(for: .all) }
}

struct VaultSearchFilters: Hashable {
    var kind = "illust"
    var rating = ""
    var ai = ""
    var length = ""
    var tag = ""
    var time = ""
    var year = Calendar.current.component(.year, from: Date())
    var month = Calendar.current.component(.month, from: Date())

    var required: RankMembership {
        if time == "year" { return .max }
        return time == "month" || !tag.isEmpty || (kind == "novel" && !length.isEmpty) ? .pro : .free
    }
    var parameters: [String: String] {
        var params = ["type": kind, "restrict": rating, "tag": tag]
        if kind == "novel" { params["length"] = length } else { params["ai"] = ai }
        if time == "month" { params["month"] = String(format: "%04d-%02d", year, month) }
        if time == "year" { params["year"] = String(year) }
        return params.filter { !$0.value.isEmpty }
    }
}

enum VaultSelector: Hashable {
    case all, tag(String), keyword(String), artist(Int64)
}

enum VaultQuery: Hashable {
    case corpus(VaultSelector, VaultFilters)
    case works(String, VaultSearchFilters)
    case artists(String, average: Bool)
    case rank(DiscoveryRank, String, sort: String = "popular")

    var path: String {
        switch self {
        case .corpus: "/v1/corpus/works"
        case .works: "/api/v1/discover/most-bookmarked"
        case .artists: "/api/v1/discover/artists"
        case .rank(let rank, _, _): "/v1/discover/" + rank.rawValue.replacingOccurrences(of: "_", with: "-")
        }
    }

    func parameters(r18: Int, cursor: String?, seed: Int? = nil) -> [String: String] {
        var params = ["limit": "30", "r18": String(r18)]
        if let cursor { params["cursor"] = cursor }
        switch self {
        case let .corpus(selector, filter):
            switch selector {
            case .all: break
            case .artist(let id): params["artist"] = String(id)
            case .tag(let tag): params["tag"] = tag
            case .keyword(let keyword): params["keyword"] = keyword
            }
            let resolvedSort = filter.effectiveSort(for: selector)
            params["kind"] = filter.kind
            params["sort"] = resolvedSort
            if cursor == nil, resolvedSort == "roam", let seed, seed > 0 {
                params["seed"] = String(seed)
            }
            if filter.minimum > 0 { params["min_bookmarks"] = String(filter.minimum) }
            if filter.excludeAI { params["ai"] = "exclude" }
        case let .works(q, filter):
            params = filter.parameters
            params["q"] = q
            params["limit"] = "30"
            if r18 == 0 { params["restrict"] = "sfw" }
        case let .artists(q, average):
            params = ["q": q, "sort": average ? "avg" : "total", "limit": "30"]
        case let .rank(board, option, sort):
            switch board {
            case .rising: params["window"] = option
            case .series: params["kind"] = option; params["sort"] = sort
            case .novel: params["length"] = option; params["sort"] = sort
            case .consistent:
                params["sort"] = option
                params["kind"] = "illust"
                params["min_works"] = "20"
            case .gallery: params["tier"] = option
            default: params["scope"] = option
            }
        }
        return params
    }

    func validNext(_ raw: String?, base: URL = ShaftEventsConfig.baseURL) -> String? {
        guard let raw, let url = URLComponents(string: raw),
              url.scheme == base.scheme, url.host == base.host, url.port == base.port,
              url.user == nil, url.password == nil, url.fragment == nil,
              url.percentEncodedPath == base.path + path else { return nil }
        let offsets = url.queryItems?.filter { $0.name == "offset" } ?? []
        guard offsets.count == 1, let value = Int(offsets[0].value ?? ""), (1...10000).contains(value) else { return nil }
        return raw
    }

    static func validText(_ text: String, limit: Int) -> Bool {
        !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && text.utf16.count <= limit &&
        !text.unicodeScalars.contains { $0.value < 32 || $0.value == 127 }
    }
}

enum VaultPreview {
    static func url(_ text: String?) -> URL? {
        guard let text, let url = URL(string: text), url.scheme == "https", url.host != nil,
              url.user == nil, url.password == nil, !text.contains("limit_") else { return nil }
        return url
    }
}

struct HarvestSeries: Identifiable, HasMuteAttributes {
    let item: SeriesRankItem
    let novel: Bool
    let workID: Int64?
    let muteTags: Set<String>?
    let muteXRestrict: Int?
    let muteAIType: Int?
    var muteUserID: Int64? { item.userId }
    var id: Int64 { item.id }
}

struct VaultPage {
    var series: [HarvestSeries] = []
    var total: Int64?
    var illusts: [Illust] = []
    var novels: [Novel] = []
    var artists: [ArtistRankItem] = []
    var badges: [Int64: String] = [:]
    var next: String?
    var incomplete = false
    var preview = false
    var count: Int { illusts.count + novels.count + artists.count + series.count }

    mutating func append(_ page: Self) {
        var works = Set(illusts.map(\.id)), books = Set(novels.map(\.id)), users = Set(artists.map(\.id))
        illusts += page.illusts.filter { $0.id > 0 && works.insert($0.id).inserted }
        novels += page.novels.filter { $0.id > 0 && books.insert($0.id).inserted }
        artists += page.artists.filter { $0.id > 0 && users.insert($0.id).inserted }
        var ids = Set(series.map(\.id))
        series += page.series.filter { ids.insert($0.id).inserted }
        if let total = page.total, total > 0 { self.total = total }
        badges.merge(page.badges) { _, new in new }
        next = page.next
        incomplete = incomplete || page.incomplete
        preview = page.preview
    }
}

struct VaultStats: Decodable {
    struct Window: Decodable {
        let total_events: Int64?
        let active_clients: Int64?
    }
    let windows: [String: Window]
    let last_aggregate_at: Int64?
}

extension ShaftApiV2Client {
    func vaultStats() async throws -> VaultStats {
        let data = try await getData(path: "/api/v1/trending/stats", query: [])
        return try JSONDecoder().decode(VaultStats.self, from: data)
    }

    func vault(_ query: VaultQuery, r18: Int, cursor: String?, seed: Int? = nil) async throws -> VaultPage {
        let params = query.parameters(r18: r18, cursor: cursor, seed: seed).map { URLQueryItem(name: $0.key, value: $0.value) }
        let data: Data
        switch query {
        case .artists, .works:
            if let cursor {
                guard let valid = query.validNext(cursor), let url = URL(string: valid) else { throw ShaftApiError.badURL }
                data = try await getData(url: url)
            } else {
                data = try await getData(path: query.path, query: params)
            }
        default: data = try await getCorpusData(path: query.path, query: params)
        }
        return try Self.decodeVault(data, query: query)
    }

    static func decodeVault(_ data: Data, query: VaultQuery) throws -> VaultPage {
        let root = try jsonObject(data)
        var page = VaultPage(total: int64(root["total"]), next: nonEmptyString(root["next_cursor"]), incomplete: !complete(root),
                             preview: root["preview"] as? Bool == true)
        let decoder = JSONDecoder()
        switch query {
        case .rank(.novel, _, _):
            for row in objects(root["items"]) {
                guard let novel = decodeBean(row["bean"], as: Novel.self, dec: decoder), novel.id > 0 else { continue }
                page.novels.append(novel)
            }
        case .rank(.series, let kind, _):
            for (index, row) in objects(root["items"]).enumerated() {
                guard let id = int64(row["series_id"]), id > 0 else { continue }
                let bean = row["bean"] as? [String: Any] ?? [:]
                let urls = bean["image_urls"] as? [String: Any] ?? [:]
                let user = row["user"] as? [String: Any] ?? [:]
                let avatars = user["profile_image_urls"] as? [String: Any]
                let cover = ["medium", "large", "square_medium"].compactMap { nonEmptyString(urls[$0]) }.first
                let rank = Int(int64(row["position"]) ?? 0)
                let item = SeriesRankItem(
                    seriesId: id, title: nonEmptyString(row["title"]) ?? "",
                    workCount: Int(int64(row["work_count"]) ?? 0), totalBookmarks: Int(int64(row["total_bookmarks"]) ?? 0),
                    userId: int64(user["id"]) ?? 0, userName: nonEmptyString(user["name"]) ?? "",
                    userAvatarUrl: nonEmptyString(avatars?["medium"]), coverUrl: cover, rank: rank > 0 ? rank : index + 1)
                let tags = Set(objects(bean["tags"]).compactMap { tag -> String? in
                    guard let name = nonEmptyString(tag["name"])?.trimmingCharacters(in: .whitespacesAndNewlines) else { return nil }
                    switch name.uppercased() {
                    case "R-18", "R-18G": return name.uppercased()
                    default: return name
                    }
                })
                // Only a numeric zero may qualify a cover for the hero. A rating
                // received as text can still disqualify a row in all-ages mode.
                let rating: Int?
                if let number = bean["x_restrict"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() {
                    rating = Int(exactly: number.doubleValue)
                } else if let value = bean["x_restrict"] as? String, let parsed = Int(value), parsed > 0 {
                    rating = parsed
                } else {
                    rating = nil
                }
                page.series.append(HarvestSeries(item: item, novel: (nonEmptyString(row["kind"]) ?? kind) == "novel",
                    workID: int64(bean["id"] ?? row["cover_work_id"]), muteTags: tags,
                    muteXRestrict: rating,
                    muteAIType: int64(bean["illust_ai_type"] ?? bean["novel_ai_type"]).map(Int.init)))
            }
        case .artists, .rank(.consistent, _, _):
            let artists = try decodeArtists(data)
            page.artists = artists.items
            if case .artists = query { page.next = query.validNext(artists.nextUrl) }
            for row in objects(root["user_previews"]) {
                if let user = row["user"] as? [String: Any], let id = int64(user["id"]) {
                    page.badges[id] = nonEmptyString(row["badge_text"])
                }
            }
        case .works(_, let filter):
            let works = decodeRankWorks(data, type: filter.kind, scoreKey: .bookmarkCount)
            page.illusts = works.illusts
            page.novels = works.novels
            page.next = query.validNext(works.nextUrl)
        default:
            for row in objects(root["illusts"] ?? root["items"]) {
                guard let work = decodeBean(row["bean"] ?? row, as: Illust.self, dec: decoder) else { continue }
                page.illusts.append(work)
                page.badges[work.id] = nonEmptyString(row["badge_text"])
            }
            page.novels = objects(root["novels"]).compactMap { decodeBean($0, as: Novel.self, dec: decoder) }
        }
        if case .corpus(.artist(let id), _) = query {
            page.illusts.removeAll { $0.user?.id != id }
            page.novels.removeAll { $0.user?.id != id }
        }
        return page
    }
}

// Keep ticket requests and authenticated reads bound to the account that started them.
actor RankTicketStore {
    static let shared = RankTicketStore()
    struct Ticket: Decodable {
        let ticket: String?
        let ttlSec: Int?
    }
    private var cached: (uid: Int64, value: String, until: Date)?
    private var pending: [Int64: (id: UUID, task: Task<Ticket, Error>)] = [:]

    func value(uid: Int64, rejecting: String? = nil) async -> String? {
        guard uid > 0 else { return nil }
        if let rejecting, cached?.uid == uid, cached?.value == rejecting { cached = nil }
        if let cached, cached.uid == uid, cached.until > Date(), cached.value != rejecting { return cached.value }
        let entry: (id: UUID, task: Task<Ticket, Error>)
        if let existing = pending[uid], rejecting == nil {
            entry = existing
        } else {
            let fresh = (UUID(), Task<Ticket, Error> {
                try await ArtlistAPI().request("v1/entitlement/rank-ticket", uid: uid)
            })
            pending[uid] = fresh
            entry = fresh
        }
        defer { if pending[uid]?.id == entry.id { pending[uid] = nil } }
        guard let result = try? await entry.task.value, let value = result.ticket, !value.isEmpty else { return nil }
        if value != rejecting {
            let ttl = max(0, Double(result.ttlSec ?? 0) - 30)
            cached = (uid, value, Date().addingTimeInterval(ttl))
        }
        return value
    }
}

final class RankRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

enum VaultPolicy {
    private static func normalized(_ text: String) -> String {
        let value = text.precomposedStringWithCompatibilityMapping.lowercased()
        return String(value.unicodeScalars.filter {
            !$0.properties.isWhitespace && $0.properties.generalCategory != .format &&
            !CharacterSet.punctuationCharacters.contains($0)
        })
    }

    static let terms: [String] = {
        func bytes(_ text: String) -> [UInt8] {
            stride(from: 0, to: text.count, by: 2).compactMap { UInt8(text.dropFirst($0).prefix(2), radix: 16) }
        }
        guard let data = VaultCopy.values["policy"], let a = data["a"], let b = data["b"],
              let payload = Data(base64Encoded: data["payload"] ?? ""),
              let box = try? AES.GCM.SealedBox(combined: payload),
              let clear = try? AES.GCM.open(box, using: SymmetricKey(data: Data(zip(bytes(a), bytes(b)).map(^)))) else { return [] }
        return String(decoding: clear, as: UTF8.self).split(whereSeparator: \.isNewline)
            .map { normalized(String($0)) }.filter { !$0.isEmpty }
    }()

    static func withheld(_ text: String) -> Bool {
        let value = normalized(text)
        return !value.isEmpty && (terms.isEmpty || terms.contains { value.contains($0) })
    }
}
