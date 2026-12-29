import Foundation

// MARK: - Wire DTOs (1:1 with Android `UserFolderApi.kt`)

struct FolderItemDTO: Codable, Hashable, Sendable {
    var itemKey: String = ""
    var itemType: String = ""
    var targetId: String = ""
    var title: String = ""
    var subtitle: String = ""
    var avatarUrl: String = ""
    var previewImageUrl: String = ""
    var metaJson: String = "{}"
    var addedAt: Int64 = 0

    init(
        itemKey: String = "",
        itemType: String = "",
        targetId: String = "",
        title: String = "",
        subtitle: String = "",
        avatarUrl: String = "",
        previewImageUrl: String = "",
        metaJson: String = "{}",
        addedAt: Int64 = 0
    ) {
        self.itemKey = itemKey
        self.itemType = itemType
        self.targetId = targetId
        self.title = title
        self.subtitle = subtitle
        self.avatarUrl = avatarUrl
        self.previewImageUrl = previewImageUrl
        self.metaJson = metaJson
        self.addedAt = addedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemKey = try c.decodeIfPresent(String.self, forKey: .itemKey) ?? ""
        itemType = try c.decodeIfPresent(String.self, forKey: .itemType) ?? ""
        targetId = try c.decodeIfPresent(String.self, forKey: .targetId) ?? ""
        title = try c.decodeIfPresent(String.self, forKey: .title) ?? ""
        subtitle = try c.decodeIfPresent(String.self, forKey: .subtitle) ?? ""
        avatarUrl = try c.decodeIfPresent(String.self, forKey: .avatarUrl) ?? ""
        previewImageUrl = try c.decodeIfPresent(String.self, forKey: .previewImageUrl) ?? ""
        metaJson = try c.decodeIfPresent(String.self, forKey: .metaJson) ?? "{}"
        addedAt = try c.decodeIfPresent(Int64.self, forKey: .addedAt) ?? 0
    }

    func toEntity(folderId: Int64, ownerUid: Int64) -> UserFolderItemEntity {
        UserFolderItemEntity(
            folderId: folderId,
            ownerUid: ownerUid,
            itemKey: itemKey,
            itemType: itemType,
            targetId: targetId,
            title: title,
            subtitle: subtitle,
            avatarUrl: avatarUrl,
            previewImageUrl: previewImageUrl,
            metaJson: metaJson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? "{}" : metaJson,
            addedAt: addedAt
        )
    }
}

struct FolderDTO: Codable, Hashable, Sendable {
    var id: Int64 = 0
    var uid: Int64 = 0
    var name: String = ""
    var description: String = ""
    var colorHex: String = ""
    var material: Int = 0
    var sortOrder: Int = 0
    var itemCount: Int = 0
    var artistCount: Int = 0
    var artlistCount: Int = 0
    var bookmarkTagCount: Int = 0
    var previewCards: [FolderItemDTO] = []
    var items: [FolderItemDTO]? = nil
    var createdAt: Int64 = 0
    var updatedAt: Int64 = 0

    init(
        id: Int64 = 0,
        uid: Int64 = 0,
        name: String = "",
        description: String = "",
        colorHex: String = "",
        material: Int = 0,
        sortOrder: Int = 0,
        itemCount: Int = 0,
        artistCount: Int = 0,
        artlistCount: Int = 0,
        bookmarkTagCount: Int = 0,
        previewCards: [FolderItemDTO] = [],
        items: [FolderItemDTO]? = nil,
        createdAt: Int64 = 0,
        updatedAt: Int64 = 0
    ) {
        self.id = id
        self.uid = uid
        self.name = name
        self.description = description
        self.colorHex = colorHex
        self.material = material
        self.sortOrder = sortOrder
        self.itemCount = itemCount
        self.artistCount = artistCount
        self.artlistCount = artlistCount
        self.bookmarkTagCount = bookmarkTagCount
        self.previewCards = previewCards
        self.items = items
        self.createdAt = createdAt
        self.updatedAt = updatedAt
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        id = try c.decodeIfPresent(Int64.self, forKey: .id) ?? 0
        uid = try c.decodeIfPresent(Int64.self, forKey: .uid) ?? 0
        name = try c.decodeIfPresent(String.self, forKey: .name) ?? ""
        description = try c.decodeIfPresent(String.self, forKey: .description) ?? ""
        colorHex = try c.decodeIfPresent(String.self, forKey: .colorHex) ?? ""
        material = try c.decodeIfPresent(Int.self, forKey: .material) ?? 0
        sortOrder = try c.decodeIfPresent(Int.self, forKey: .sortOrder) ?? 0
        itemCount = try c.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
        artistCount = try c.decodeIfPresent(Int.self, forKey: .artistCount) ?? 0
        artlistCount = try c.decodeIfPresent(Int.self, forKey: .artlistCount) ?? 0
        bookmarkTagCount = try c.decodeIfPresent(Int.self, forKey: .bookmarkTagCount) ?? 0
        previewCards = try c.decodeIfPresent([FolderItemDTO].self, forKey: .previewCards) ?? []
        items = try c.decodeIfPresent([FolderItemDTO].self, forKey: .items)
        createdAt = try c.decodeIfPresent(Int64.self, forKey: .createdAt) ?? 0
        updatedAt = try c.decodeIfPresent(Int64.self, forKey: .updatedAt) ?? 0
    }

    func toEntity(ownerUid: Int64) -> UserFolderEntity {
        UserFolderEntity(
            id: id,
            ownerUid: uid > 0 ? uid : ownerUid,
            name: name,
            description: description,
            colorHex: colorHex,
            material: material,
            sortOrder: sortOrder,
            createdAt: createdAt,
            updatedAt: updatedAt
        )
    }
}

struct FolderListResponse: Codable, Sendable {
    var folders: [FolderDTO] = []
    var totalItems: Int = 0
    var totalArtists: Int = 0
    var totalArtlists: Int = 0
    var totalBookmarkTags: Int = 0

    init(
        folders: [FolderDTO] = [],
        totalItems: Int = 0,
        totalArtists: Int = 0,
        totalArtlists: Int = 0,
        totalBookmarkTags: Int = 0
    ) {
        self.folders = folders
        self.totalItems = totalItems
        self.totalArtists = totalArtists
        self.totalArtlists = totalArtlists
        self.totalBookmarkTags = totalBookmarkTags
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folders = try c.decodeIfPresent([FolderDTO].self, forKey: .folders) ?? []
        totalItems = try c.decodeIfPresent(Int.self, forKey: .totalItems) ?? 0
        totalArtists = try c.decodeIfPresent(Int.self, forKey: .totalArtists) ?? 0
        totalArtlists = try c.decodeIfPresent(Int.self, forKey: .totalArtlists) ?? 0
        totalBookmarkTags = try c.decodeIfPresent(Int.self, forKey: .totalBookmarkTags) ?? 0
    }
}

struct FolderDetailResponse: Codable, Sendable {
    let folder: FolderDTO
    let items: [FolderItemDTO]

    init(folder: FolderDTO, items: [FolderItemDTO] = []) {
        self.folder = folder
        self.items = items
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        folder = try c.decode(FolderDTO.self, forKey: .folder)
        items = try c.decodeIfPresent([FolderItemDTO].self, forKey: .items) ?? []
    }
}

struct FolderCreateRequest: Encodable, Sendable {
    let name: String
    let description: String
    let colorHex: String
    let material: Int
    let requestId: String
}

struct FolderUpdateRequest: Encodable, Sendable {
    let name: String?
    let description: String?
    let colorHex: String?
    let material: Int?
    let sortOrder: Int?
}

struct FolderReorderRequest: Encodable, Sendable {
    let folderIds: [Int64]
}

struct FolderReorderResponse: Codable, Sendable {
    var ok: Bool = true
    var folders: [FolderDTO] = []
    var totalItems: Int = 0

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true
        folders = try c.decodeIfPresent([FolderDTO].self, forKey: .folders) ?? []
        totalItems = try c.decodeIfPresent(Int.self, forKey: .totalItems) ?? 0
    }
}

struct FolderItemPayload: Codable, Hashable, Sendable {
    let itemKey: String?
    let itemType: String
    let targetId: String
    let title: String
    let subtitle: String
    let avatarUrl: String
    let previewImageUrl: String
    let metaJson: String
}

struct FolderUpdateItemsRequest: Encodable, Sendable {
    let add: [FolderItemPayload]
    let removeKeys: [String]
}

struct FolderRemoveItemResponse: Codable, Sendable {
    var ok: Bool = true
    var itemCount: Int = 0
    var artistCount: Int = 0
    var artlistCount: Int = 0
    var bookmarkTagCount: Int = 0

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true
        itemCount = try c.decodeIfPresent(Int.self, forKey: .itemCount) ?? 0
        artistCount = try c.decodeIfPresent(Int.self, forKey: .artistCount) ?? 0
        artlistCount = try c.decodeIfPresent(Int.self, forKey: .artlistCount) ?? 0
        bookmarkTagCount = try c.decodeIfPresent(Int.self, forKey: .bookmarkTagCount) ?? 0
    }
}

struct FolderItemMembershipsRequest: Encodable, Sendable {
    let item: FolderItemPayload?
    let itemKey: String?
    let folderIds: [Int64]
}

struct FolderItemMembershipsResponse: Codable, Sendable {
    var itemKey: String = ""
    var itemType: String = ""
    var targetId: String = ""
    var folderIds: [Int64] = []

    init(itemKey: String = "", itemType: String = "", targetId: String = "", folderIds: [Int64] = []) {
        self.itemKey = itemKey
        self.itemType = itemType
        self.targetId = targetId
        self.folderIds = folderIds
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        itemKey = try c.decodeIfPresent(String.self, forKey: .itemKey) ?? ""
        itemType = try c.decodeIfPresent(String.self, forKey: .itemType) ?? ""
        targetId = try c.decodeIfPresent(String.self, forKey: .targetId) ?? ""
        folderIds = try c.decodeIfPresent([Int64].self, forKey: .folderIds) ?? []
    }
}

struct FolderOkResponse: Codable, Sendable {
    var ok: Bool = true

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        ok = try c.decodeIfPresent(Bool.self, forKey: .ok) ?? true
    }
}

// MARK: - Error Mapping

struct FolderAPIError: LocalizedError, Sendable {
    let code: String
    let httpStatus: Int
    let message: String

    var errorDescription: String? { message }

    static func mapped(code: String, status: Int, copy: FolderCopy = .current) -> FolderAPIError {
        let msg: String = switch code {
        case "folder_limit": copy("folders_err_folder_limit")
        case "folder_item_limit": copy("folders_err_item_limit")
        case "folder_not_found": copy("folders_err_not_found")
        case "folder_forbidden", "uid_forbidden": copy("folders_err_forbidden")
        case "domain_frozen": copy("folders_err_domain_frozen")
        case "rate_limited": copy("folders_err_rate_limited")
        case "auth_required": copy("folders_err_auth_required")
        case "account_switched": copy("folders_err_account_switched")
        default: copy.format("folders_err_sync_http", String(status))
        }
        return FolderAPIError(code: code, httpStatus: status, message: msg)
    }
}

// MARK: - HTTP Client (9 REST endpoints on `https://pixshaft.com/v1/folders*`)

protocol UserFolderAPIProtocol: Sendable {
    func list(uid: Int64, includeItems: Int) async throws -> FolderListResponse
    func create(uid: Int64, body: FolderCreateRequest) async throws -> FolderDTO
    func get(folderId: Int64, uid: Int64) async throws -> FolderDetailResponse
    func update(folderId: Int64, uid: Int64, body: FolderUpdateRequest) async throws -> FolderDTO
    func delete(folderId: Int64, uid: Int64) async throws -> FolderOkResponse
    func reorder(uid: Int64, body: FolderReorderRequest) async throws -> FolderReorderResponse
    func updateItems(folderId: Int64, uid: Int64, body: FolderUpdateItemsRequest) async throws -> FolderDetailResponse
    func removeItem(folderId: Int64, uid: Int64, itemKey: String) async throws -> FolderRemoveItemResponse
    func setItemMemberships(uid: Int64, body: FolderItemMembershipsRequest) async throws -> FolderItemMembershipsResponse
}

struct UserFolderAPI: UserFolderAPIProtocol, Sendable {
    private static let defaultBaseURL = URL(string: "https://pixshaft.com")!
    private static let defaultSession = URLSession(configuration: .ephemeral)

    private let baseURL: URL
    private let send: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let tokenProvider: @Sendable (Int64, String?) async throws -> String
    private let currentUidProvider: @Sendable () -> Int64

    init(
        baseURL: URL = UserFolderAPI.defaultBaseURL,
        send: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
            try await UserFolderAPI.defaultSession.data(for: $0)
        },
        tokenProvider: @escaping @Sendable (Int64, String?) async throws -> String = { uid, rejected in
            try await ReferralSession.shared.token(uid: uid, rejected: rejected)
        },
        currentUidProvider: @escaping @Sendable () -> Int64 = {
            KeychainTokenStore.shared.load()?.user?.id ?? 0
        }
    ) {
        self.baseURL = baseURL
        self.send = send
        self.tokenProvider = tokenProvider
        self.currentUidProvider = currentUidProvider
    }

    func list(uid: Int64, includeItems: Int = 1) async throws -> FolderListResponse {
        try await request(
            path: "v1/folders",
            method: "GET",
            uid: uid,
            query: [URLQueryItem(name: "includeItems", value: String(includeItems))]
        )
    }

    func create(uid: Int64, body: FolderCreateRequest) async throws -> FolderDTO {
        try await request(path: "v1/folders", method: "POST", uid: uid, body: try JSONEncoder().encode(body))
    }

    func get(folderId: Int64, uid: Int64) async throws -> FolderDetailResponse {
        try await request(path: "v1/folders/\(folderId)", method: "GET", uid: uid)
    }

    func update(folderId: Int64, uid: Int64, body: FolderUpdateRequest) async throws -> FolderDTO {
        try await request(path: "v1/folders/\(folderId)", method: "PATCH", uid: uid, body: try JSONEncoder().encode(body))
    }

    func delete(folderId: Int64, uid: Int64) async throws -> FolderOkResponse {
        try await request(path: "v1/folders/\(folderId)", method: "DELETE", uid: uid)
    }

    func reorder(uid: Int64, body: FolderReorderRequest) async throws -> FolderReorderResponse {
        try await request(path: "v1/folders/reorder", method: "PUT", uid: uid, body: try JSONEncoder().encode(body))
    }

    func updateItems(folderId: Int64, uid: Int64, body: FolderUpdateItemsRequest) async throws -> FolderDetailResponse {
        try await request(path: "v1/folders/\(folderId)/items", method: "PUT", uid: uid, body: try JSONEncoder().encode(body))
    }

    func removeItem(folderId: Int64, uid: Int64, itemKey: String) async throws -> FolderRemoveItemResponse {
        try await request(
            path: "v1/folders/\(folderId)/items",
            method: "DELETE",
            uid: uid,
            query: [URLQueryItem(name: "itemKey", value: itemKey)]
        )
    }

    func setItemMemberships(uid: Int64, body: FolderItemMembershipsRequest) async throws -> FolderItemMembershipsResponse {
        try await request(path: "v1/folders/item-memberships", method: "PUT", uid: uid, body: try JSONEncoder().encode(body))
    }

    // MARK: - Authenticated Transport (Auth V2 Bearer + 401 refresh retry + uid isolation)

    private func request<T: Decodable>(
        path: String,
        method: String,
        uid: Int64,
        query: [URLQueryItem] = [],
        body: Data? = nil
    ) async throws -> T {
        let copy = FolderCopy.current
        guard uid > 0 else {
            throw FolderAPIError(code: "auth_required", httpStatus: 401, message: copy("folders_err_auth_required"))
        }
        guard currentUidProvider() == uid else {
            throw FolderAPIError(code: "uid_forbidden", httpStatus: 403, message: copy("folders_err_account_switched"))
        }

        guard var components = URLComponents(url: baseURL.appendingPathComponent(path), resolvingAgainstBaseURL: false) else {
            throw FolderAPIError(code: "bad_url", httpStatus: 0, message: copy("folders_err_action_failed"))
        }
        components.queryItems = [URLQueryItem(name: "uid", value: String(uid))] + query
        guard let url = components.url else {
            throw FolderAPIError(code: "bad_url", httpStatus: 0, message: copy("folders_err_action_failed"))
        }

        var rejectedToken: String?
        for attempt in 0..<2 {
            let bearer: String
            do {
                bearer = try await tokenProvider(uid, rejectedToken)
            } catch {
                throw FolderAPIError(code: "auth_required", httpStatus: 401, message: copy("folders_err_auth_required"))
            }
            guard currentUidProvider() == uid else {
                throw FolderAPIError(code: "uid_forbidden", httpStatus: 403, message: copy("folders_err_account_switched"))
            }

            var req = URLRequest(url: url)
            req.httpMethod = method
            req.timeoutInterval = 20
            req.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            req.setValue("application/json", forHTTPHeaderField: "Accept")
            if let body {
                req.httpBody = body
                req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            }

            let (data, response) = try await send(req)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, attempt == 0 {
                rejectedToken = bearer
                continue
            }
            guard (200..<300).contains(status) else {
                let code = Self.parseErrorCode(data: data, status: status)
                throw FolderAPIError.mapped(code: code, status: status, copy: copy)
            }
            guard !data.isEmpty else {
                throw FolderAPIError(code: "empty_body", httpStatus: status, message: copy("folders_err_empty_body"))
            }
            return try JSONDecoder().decode(T.self, from: data)
        }
        throw FolderAPIError.mapped(code: "http_401", status: 401, copy: copy)
    }

    private static func parseErrorCode(data: Data, status: Int) -> String {
        if let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
           let err = obj["error"] as? String,
           !err.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            return err
        }
        return "http_\(status)"
    }
}
