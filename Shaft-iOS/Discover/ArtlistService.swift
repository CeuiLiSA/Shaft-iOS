import Foundation
import Observation

struct Artlist: Decodable, Identifiable, Sendable {
    let id: Int64
    let uid: Int64
    let name: String
    let description: String
    let ownerName: String
    let workCount: Int
    var saveCount: Int
    var saved: Bool
    let cover: Illust?
    let containsWork: Bool?
    var overlapCount: Int? = nil
    var createdAt: Double? = nil
    var updatedAt: Double? = nil
    var commentCount: Int? = nil
    var coverMediaId: String? = nil
    var coverImage: CoverImage? = nil
    var ownerAvatarUrl: String? = nil
    var insights: Insights? = nil
    var distinctArtistCount: Int? = nil
    var highlightReason: String? = nil

    struct CoverImage: Decodable, Sendable {
        let url: String
        let resourceList: [Resource]?

        struct Resource: Decodable, Sendable {
            let type: String
            let url: String
        }

        var preview: URL? {
            [resourceList?.first { $0.type == "medium" && !$0.url.isEmpty }?.url, url]
                .compactMap { $0.flatMap(URL.init(string:)) }
                .first { $0.scheme == "https" && $0.host != nil }
        }
    }

    struct Insights: Decodable, Sendable {
        let totalWorks: Int
        let illustCount: Int
        let mangaCount: Int
        let ugoiraCount: Int
        let distinctArtistCount: Int
        let totalPages: Int
        let totalBookmarks: Int64
        let artists: [Artist]
        let topTags: [Tag]

        struct Artist: Decodable, Identifiable, Sendable {
            let uid: Int64
            let name: String
            let avatarUrl: String?
            let workCount: Int
            let totalBookmarks: Int64
            let previewUrls: [String]
            var id: Int64 { uid }
        }

        struct Tag: Decodable, Identifiable, Sendable {
            let name: String
            let translatedName: String?
            let count: Int
            var id: String { name }
        }
    }

    var shareURL: URL { URL(string: "https://pixshaft.com/artlists/\(id)")! }
}

struct ArtlistShowcase: Decodable, Sendable {
    struct Stats: Decodable, Sendable {
        let totalArtlists: Int
        let totalWorks: Int
    }
    let stats: Stats
    let featured: [Artlist]
    let recommended: [Artlist]
    let fresh: [Artlist]
}

struct ArtlistWorkFilter: Hashable, Sendable {
    enum Kind: String, CaseIterable {
        case all, illust, manga, ugoira
    }
    var kind: Kind = .all
    var artist: Int64?
    var tag: String?

    var query: [URLQueryItem] {
        [("artist", artist.map(String.init)), ("type", kind == .all ? nil : kind.rawValue), ("tag", tag)]
            .compactMap { key, value in value.map { URLQueryItem(name: key, value: $0) } }
    }

    var isActive: Bool { kind != .all || artist != nil || tag != nil }
}

enum ArtlistScope: String, CaseIterable, Codable, Sendable {
    case all, recommended, mine, saved

    var title: LocalizedKey {
        switch self {
        case .all, .recommended: .artlistExplore
        case .mine: .artlistCreated
        case .saved: .artlistSaved
        }
    }
}

struct ArtlistPage: Decodable, Sendable {
    let items: [Artlist]
    let nextBefore: Int64?
}

struct ArtlistFailure: Error {
    let message: LocalizedKey
}

struct ArtlistAPI: Sendable {
    private static let base = URL(string: "https://pixshaft.com")!
    private static let session = URLSession(configuration: .ephemeral, delegate: ArtlistRedirectPolicy(), delegateQueue: nil)
    private static let addGate = ArtlistAddGate()
    private static let pixiv = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)

    func lists(uid: Int64, scope: ArtlistScope, before: Int64?, work: Int64?, restriction: Int, author: Int64? = nil) async throws -> ArtlistPage {
        var items = [URLQueryItem(name: "scope", value: scope.rawValue)]
        if let before { items.append(.init(name: "before", value: String(before))) }
        if let author { items.append(.init(name: "author", value: String(author))) }
        if let work { items.append(.init(name: "contains", value: String(work))) }
        return try await request("v1/artlists", uid: uid, restriction: restriction, items: items)
    }

    func discover(uid: Int64, restriction: Int) async throws -> ArtlistShowcase {
        try await request("v1/artlists/discover", uid: uid, restriction: restriction, items: [.init(name: "limit", value: "8")])
    }

    func related(uid: Int64, id: Int64, restriction: Int) async throws -> [Artlist] {
        struct Page: Decodable { let items: [Artlist] }
        let page: Page = try await request("v1/artlists/\(id)/related", uid: uid, restriction: restriction,
                                          items: [.init(name: "limit", value: "6")])
        return page.items
    }

    func workCommunity(uid: Int64, id: Int64, type: String, restriction: Int) async throws -> WorkCommunity {
        try await request("v1/works/\(id)/community", uid: uid, restriction: restriction, items: [
            .init(name: "objectType", value: type), .init(name: "artlistLimit", value: "6"),
            .init(name: "plazaLimit", value: "3")
        ])
    }

    func detail(uid: Int64, id: Int64, restriction: Int) async throws -> Artlist {
        try await request("v1/artlists/\(id)", uid: uid, restriction: restriction)
    }

    func works(uid: Int64, id: Int64, restriction: Int, cursor: String?, filter: ArtlistWorkFilter = .init()) async throws -> IllustResponse {
        let items: [URLQueryItem]
        if let cursor {
            guard let query = Self.worksQuery(cursor, id: id) else { throw ArtlistFailure(message: .artlistNetworkError) }
            items = query + filter.query
        } else {
            items = filter.query
        }
        return try await request("v1/artlists/\(id)/works", uid: uid, restriction: restriction, items: items)
    }

    static func worksQuery(_ value: String, id: Int64) -> [URLQueryItem]? {
        guard let url = URLComponents(string: value), url.scheme == "https", url.host == base.host,
              url.port == nil || url.port == 443, url.user == nil, url.password == nil, url.fragment == nil,
              url.percentEncodedPath == "/v1/artlists/\(id)/works", id > 0 else { return nil }
        return (url.queryItems ?? []).filter { $0.name == "after" || $0.name == "limit" }
    }

    func create(uid: Int64, name: String, description: String, owner: String, requestID: UUID, coverMediaID: String? = nil) async throws -> Artlist {
        struct Body: Encodable {
            let name: String
            let description: String
            let ownerName: String
            let requestId: String
            let coverMediaId: String?
        }
        let body = Body(name: name, description: description, ownerName: owner, requestId: requestID.uuidString.lowercased(), coverMediaId: coverMediaID)
        return try await request("v1/artlists", uid: uid, method: "POST", body: JSONEncoder().encode(body))
    }

    func edit(uid: Int64, id: Int64, restriction: Int, name: String? = nil, description: String? = nil, coverID: Int64? = nil, coverMediaID: String? = nil, clearCover: Bool? = nil) async throws -> Artlist {
        struct Body: Encodable {
            let name: String?
            let description: String?
            let coverId: Int64?
            let coverMediaId: String?
            let clearCoverImage: Bool?
        }
        return try await request("v1/artlists/\(id)", uid: uid, restriction: restriction, method: "PATCH",
                                 body: JSONEncoder().encode(Body(name: name, description: description, coverId: coverID, coverMediaId: coverMediaID, clearCoverImage: clearCover)))
    }

    func delete(uid: Int64, id: Int64) async throws {
        let _: EmptyResponse = try await request("v1/artlists/\(id)", uid: uid, method: "DELETE")
    }

    func setSaved(_ saved: Bool, uid: Int64, id: Int64, restriction: Int) async throws -> Artlist {
        struct Actor: Encodable { let actorName: String?; let actorAvatarUrl: String? }
        let metadata = saved ? await CommunityActorMetadata.load(owner: uid) : nil
        return try await request("v1/artlists/\(id)/save", uid: uid, restriction: restriction, method: saved ? "PUT" : "DELETE",
                                 body: try metadata.map { try JSONEncoder().encode(Actor(actorName: $0.displayName, actorAvatarUrl: $0.avatarUrl)) })
    }

    func remove(_ workID: Int64, uid: Int64, id: Int64, restriction: Int) async throws -> Artlist {
        try await request("v1/artlists/\(id)/works/\(workID)", uid: uid, restriction: restriction, method: "DELETE")
    }

    func add(_ workID: Int64, uid: Int64, id: Int64, restriction: Int) async throws -> Artlist {
        try check(uid, mutation: true)
        let illust: Illust
        do {
            illust = try await Self.pixiv.illustDetail(workID).illust
        } catch PixivAPI.APIError.http(let code, _) where [400, 403, 404].contains(code) {
            throw ArtlistFailure(message: .artlistWorkUnavailable)
        }
        guard illust.id == workID, illust.visible != false, illust.restrict == 0, illust.isMypixivOnly != true,
              (illust.pageCount ?? 1) <= 1 || illust.metaPages?.count == illust.pageCount else {
            throw ArtlistFailure(message: .artlistWorkUnavailable)
        }
        try await Self.addGate.wait()
        struct Body: Encodable { let illust: Illust }
        return try await request("v1/artlists/\(id)/works", uid: uid, restriction: restriction, method: "POST",
                                 body: JSONEncoder().encode(Body(illust: illust)))
    }

    func request<T: Decodable>(_ path: String, uid: Int64, restriction: Int? = nil,
                                       items: [URLQueryItem] = [], method: String = "GET", body: Data? = nil,
                                       appendMutationUID: Bool = true, timeout: TimeInterval = 20) async throws -> T {
        let mutation = method != "GET"
        try check(uid, mutation: mutation)
        var query = items
        if let restriction { query.append(.init(name: "r18", value: String(restriction))) }
        if mutation && appendMutationUID { query.append(.init(name: "uid", value: String(uid))) }
        var parts = URLComponents(url: Self.base.appendingPathComponent(path), resolvingAgainstBaseURL: false)!
        if !query.isEmpty { parts.queryItems = query }
        var request = URLRequest(url: parts.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: timeout)
        request.httpMethod = method
        request.httpBody = body
        request.setValue("ios", forHTTPHeaderField: "X-Shaft-Flavor")
        if body != nil { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        var token = uid > 0 ? try await bearer(uid: uid) : nil
        for attempt in 0...1 {
            try Task.checkCancellation()
            try check(uid, mutation: mutation)
            request.setValue(token.map { "Bearer \($0)" }, forHTTPHeaderField: "Authorization")
            let (data, response) = try await Self.session.data(for: request)
            try Task.checkCancellation()
            try check(uid, mutation: mutation)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, attempt == 0, uid > 0, let rejected = token {
                token = try await bearer(uid: uid, rejected: rejected)
                continue
            }
            guard (200..<300).contains(status) else { throw Self.failure(status, data: data) }
            if data.isEmpty, let empty = EmptyResponse() as? T { return empty }
            return try JSONDecoder().decode(T.self, from: data)
        }
        throw ArtlistFailure(message: .artlistLoginRequired)
    }

    private func check(_ uid: Int64, mutation: Bool = false) throws {
        guard uid == BookmarkMirrorService.loggedInUid() else { throw ArtlistFailure(message: .artlistAccountChanged) }
        if mutation, uid <= 0 { throw ArtlistFailure(message: .artlistLoginRequired) }
    }

    private func bearer(uid: Int64, rejected: String? = nil) async throws -> String {
        do { return try await ReferralSession.shared.token(uid: uid, rejected: rejected) }
        catch let failure as ReferralFailure {
            try check(uid)
            let message: LocalizedKey = switch failure.code {
            case "rate_limited": .artlistBusyError
            case "unauthorized", "login_required": .artlistLoginRequired
            default: .artlistNetworkError
            }
            throw ArtlistFailure(message: message)
        }
    }

    private static func failure(_ status: Int, data: Data) -> ArtlistFailure {
        let code = (try? JSONSerialization.jsonObject(with: data) as? [String: String])?["error"]
        let message: LocalizedKey = switch (status, code) {
        case (_, "uid_forbidden"): .artlistAccountChanged
        case (_, "artlist_limit"), (_, "artlist_work_limit"): .artlistLimitError
        case (_, "artlist_work_unavailable"): .artlistWorkUnavailable
        case (400, _): .artlistInvalidError
        case (401, _): .artlistLoginRequired
        case (403, _): .artlistForbidden
        case (404, _): .artlistNotFound
        case (429, _): .artlistBusyError
        default: .artlistNetworkError
        }
        return ArtlistFailure(message: message)
    }
}

private final class ArtlistRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

private actor ArtlistAddGate {
    private let clock = ContinuousClock()
    private var next: ContinuousClock.Instant?

    func wait() async throws {
        while let next, next > clock.now { try await clock.sleep(until: next) }
        try Task.checkCancellation()
        next = clock.now.advanced(by: .milliseconds(1050))
    }
}

@MainActor
@Observable
final class ArtlistChanges {
    static let shared = ArtlistChanges()
    var revision = 0
    var viewerUID = BookmarkMirrorService.loggedInUid() {
        didSet {
            if oldValue != viewerUID {
                saves.removeAll()
                saving.removeAll()
            }
        }
    }
    private var saves: [Int64: Artlist] = [:]
    private(set) var saving: Set<Int64> = []

    func applyingSave(to list: Artlist) -> Artlist {
        guard let saved = saves[list.id], saved.saved != list.saved else { return list }
        var result = list
        result.saved = saved.saved
        result.saveCount = saved.saveCount
        return result
    }

    func toggleSave(_ list: Artlist, restriction: Int) async throws {
        let uid = viewerUID
        guard uid != list.uid, saving.insert(list.id).inserted else { return }
        defer { if viewerUID == uid { saving.remove(list.id) } }
        let updated = try await ArtlistAPI().setSaved(!applyingSave(to: list).saved, uid: uid, id: list.id, restriction: restriction)
        if viewerUID == uid { saves[list.id] = updated }
    }
    var pendingLink: Int64?

    static func linkID(_ url: URL) -> Int64? {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false),
              parts.scheme?.lowercased() == "shaftintent", parts.host == "artlist",
              parts.path.isEmpty, parts.user == nil, parts.password == nil, parts.port == nil, parts.fragment == nil,
              let ids = parts.queryItems?.filter({ $0.name == "id" }), ids.count == 1,
              let id = ids.first?.value.flatMap(Int64.init), id > 0 else { return nil }
        return id
    }
}
