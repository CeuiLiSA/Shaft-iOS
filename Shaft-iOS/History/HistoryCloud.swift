import CryptoKit
import Security
import SwiftUI
import UniformTypeIdentifiers

struct HistoryCloudCapabilities: Decodable, Sendable {
    let historyV2Enabled: Bool?
    let historyDeviceEnrollmentEnabled: Bool?
    let historyFirstDeviceEnrollmentEnabled: Bool?
    let historyRecoveryEnabled: Bool?
    let historyRecoveryEmailEnabled: Bool?
}

struct HistoryCloudWindow: Decodable {
    let generation: String
    let items: [Row]
    let status: String
    let nextCursor: String?

    struct Row: Decodable {
        let targetType: String
        let targetId: String
        let viewedAt: String?
        let title: String?
        let name: String?
        let thumbUrl: String?

        enum CodingKeys: String, CodingKey {
            case targetType = "target_type", targetId = "target_id", viewedAt = "viewed_at"
            case title, name, thumbUrl = "thumb_url"
        }

        var entry: HistoryStore.Entry? {
            guard let id = Int64(targetId), id > 0,
                  let timestamp = viewedAt.flatMap(Int64.init), timestamp > 0,
                  let kind = HistoryStore.Kind(rawValue: targetType == "manga" ? "illust" : targetType) else { return nil }
            return .init(kind: kind, id: id, title: title ?? "", subtitle: name ?? "",
                         imageURL: nil, viewedAt: Date(timeIntervalSince1970: Double(timestamp) / 1000),
                         cloudType: targetType)
        }
    }
}

struct HistoryCloudFailure: LocalizedError {
    let status: Int
    let code: String
    let retryAfterSeconds: Int?
    var errorDescription: String? { code }

    init(status: Int, code: String, retryAfterSeconds: Int? = nil) {
        self.status = status
        self.code = code
        self.retryAfterSeconds = retryAfterSeconds
    }

    static func requiresAuthorization(_ error: Error) -> Bool {
        if let error = error as? URLError { return error.code == .userAuthenticationRequired }
        guard let error = error as? Self else { return false }
        return error.status == 401 || [
            "history_verification_required", "invalid_grant", "token_reuse_detected", "session_revoked",
            "history_device_trust_expired"
        ].contains(error.code)
    }
}

actor HistoryCloudAPI {
    static let shared = HistoryCloudAPI()

    struct Pair: Decodable {
        let code: String
        let expires_at: Int64
    }

    struct Recovery: Decodable {
        let recovery_code: String
    }

    struct Session: Codable {
        let scope: String
        let uid: Int64
        let generation: Int64
        let token_type: String
        let session_id: String
        let access_token: String
        let refresh_token: String
        let access_expires_at: Int64
        let refresh_expires_at: Int64

        func valid(owner: Int64) -> Bool {
            scope == "history:sync" && token_type == "Bearer" && uid == owner && generation > 0 &&
                !session_id.isEmpty && access_token.hasPrefix("ps_history_at_") && refresh_token.hasPrefix("ps_history_rt_")
        }
    }

    private struct Stored: Codable {
        var session: Session
        var attempt: String?
        var receipt: String?
    }

    private struct Challenge: Decodable {
        let nonce: String
        let message: String
        let expires_at: Int64
    }

    private struct Receipt: Decodable { let receipt: String }
    private struct Reply: Decodable { let error: String? }
    private struct FeedChanges: Decodable { let base: String }
    struct MutationReply: Decodable {
        let status: String
        let operationId: UUID
        let through: String?
    }
    private struct Acknowledgement: Decodable {}

    enum Claim: String {
        case first, resume, pair, recover
        var path: String { self == .recover ? "recovery" : rawValue }
    }

    private enum Authorization {
        case ordinary, history, refresh
    }

    private let http = URLSession(configuration: .ephemeral, delegate: HistoryOriginRedirectPolicy(), delegateQueue: nil)
    private var rotating: [Int64: Task<Stored, Error>] = [:]

    func hasSession(owner: Int64) -> Bool {
        stored(owner: owner)?.session.valid(owner: owner) == true
    }

    func hasDeviceKey(owner: Int64) -> Bool {
        read(owner: owner, item: "key") != nil
    }

    /// Synchronously revokes the local Keychain session for `owner` and returns
    /// the revoked refresh token snapshot so remote logout can run asynchronously
    /// without racing a rapid re-login of the same UID (`0004e65e3`).
    nonisolated static func takeAndDeleteLocalSession(owner: Int64) -> String? {
        guard owner > 0 else { return nil }
        let query: [CFString: Any] = [
            kSecClass: kSecClassGenericPassword,
            kSecAttrService: "com.shaft.ShaftiOS.history.session",
            kSecAttrAccount: String(owner),
        ]
        var readQuery = query
        readQuery[kSecReturnData] = true
        var result: CFTypeRef?
        let token: String?
        if SecItemCopyMatching(readQuery as CFDictionary, &result) == errSecSuccess,
           let data = result as? Data,
           let stored = try? JSONDecoder().decode(Stored.self, from: data) {
            token = stored.session.refresh_token
        } else {
            token = nil
        }
        SecItemDelete(query as CFDictionary)
        return token
    }

    /// Sends the remote logout request for an already-revoked refresh token snapshot.
    func notifyRemoteLogout(refreshToken: String) {
        guard !refreshToken.isEmpty,
              let device = UserDefaults.standard.string(forKey: "pixshaft_auth_device_id"),
              !device.isEmpty else { return }
        Task {
            let _: Acknowledgement? = try? await self.requestRaw(
                "auth/logout",
                body: ["refresh_token": refreshToken, "device_id": device]
            )
        }
    }

    func claim(_ claim: Claim, owner: Int64, code: String? = nil, email: Bool = false) async throws {
        try plazaCheckAccount(owner)
        let key = try signingKey(owner: owner)
        let challenge: Challenge = try await request("auth/device/challenge", owner: owner, authorization: .ordinary,
                                                       body: ["purpose": claim.rawValue, "public_key": Self.publicKey(key)])
        var proof = try signed(challenge, key: key)
        if let code {
            proof[claim == .recover && !email ? "recovery_code" : "code"] = code
        }
        let session: Session = try await request("auth/\(claim.path)/claim", owner: owner, authorization: .ordinary, body: proof)
        try plazaCheckAccount(owner)
        guard session.valid(owner: owner) else { throw URLError(.cannotParseResponse) }
        try save(.init(session: session), owner: owner)
    }

    func pair(owner: Int64) async throws -> Pair {
        try await performPrivileged("pair", path: "auth/pair/start", owner: owner)
    }

    func sendRecoveryEmail(owner: Int64, setup: Bool) async throws {
        if setup {
            let _: Acknowledgement = try await performPrivileged("recovery_email_start", path: "auth/recovery/email/start", owner: owner)
        } else {
            let _: Acknowledgement = try await request("auth/recovery/start", owner: owner,
                                                      authorization: .ordinary, body: [String: String]())
        }
    }

    func confirmRecoveryEmail(owner: Int64, code: String) async throws -> Recovery {
        try await performPrivileged("recovery_email_confirm", path: "auth/recovery/email/confirm", owner: owner, code: code)
    }

    private func performPrivileged<T: Decodable>(_ action: String, path: String, owner: Int64, code: String = "") async throws -> T {
        let key = try signingKey(owner: owner)
        var current = try await verified(owner: owner)
        if current.receipt == nil {
            let challenge: Challenge = try await request("auth/device/continuity/challenge", owner: owner, authorization: .history,
                                                          body: ["action": "register", "public_key": Self.publicKey(key)])
            let result: Receipt = try await request("auth/device/continuity/register", owner: owner, authorization: .history,
                                                    body: signed(challenge, key: key))
            let latest = try await verified(owner: owner)
            guard latest.session.session_id == current.session.session_id else { throw URLError(.userAuthenticationRequired) }
            current = latest
            current.receipt = result.receipt
            try save(current, owner: owner)
        }
        let digest = SHA256.hash(data: Data([action, "", code].joined(separator: "\n").utf8))
        let challenge: Challenge = try await request("auth/device/continuity/challenge", owner: owner, authorization: .history,
                                                       body: ["action": action, "action_hash": Self.base64URL(Data(digest))])
        var proof = try signed(challenge, key: key)
        proof["receipt"] = current.receipt
        if !code.isEmpty { proof["code"] = code }
        return try await request(path, owner: owner, authorization: .history, body: proof)
    }

    func page(owner: Int64, types: [String], query: String, before: String?) async throws -> HistoryCloudWindow {
        if query.isEmpty {
            var items = [URLQueryItem(name: "types", value: types.joined(separator: ","))]
            if let before { items.append(.init(name: "before", value: before)) }
            return try await request("windows", owner: owner, authorization: .history, query: items)
        }
        var fields: [String: Any] = ["types": types, "q": query]
        if let before { fields["before"] = before }
        return try await request("search", owner: owner, authorization: .history, body: fields)
    }

    struct Operation: Codable, Equatable {
        let id: UUID
        let kind: String
        let at: Date
        var entry: HistoryStore.Entry?
        var enabled: Bool?
        var boundBase: String?
        var attempted: Bool
        var payloadMode: String?

        init(_ kind: String, entry: HistoryStore.Entry? = nil, enabled: Bool? = nil) {
            self.id = UUID()
            self.kind = kind
            self.at = .now
            self.entry = entry
            self.enabled = enabled
            self.attempted = false
            self.payloadMode = nil
        }

        private enum CodingKeys: String, CodingKey {
            case id, kind, at, entry, enabled, boundBase, attempted, payloadMode
        }

        init(from decoder: Decoder) throws {
            let c = try decoder.container(keyedBy: CodingKeys.self)
            id = try c.decode(UUID.self, forKey: .id)
            kind = try c.decode(String.self, forKey: .kind)
            at = try c.decode(Date.self, forKey: .at)
            entry = try c.decodeIfPresent(HistoryStore.Entry.self, forKey: .entry)
            enabled = try c.decodeIfPresent(Bool.self, forKey: .enabled)
            boundBase = try c.decodeIfPresent(String.self, forKey: .boundBase)
            attempted = try c.decodeIfPresent(Bool.self, forKey: .attempted) ?? false
            payloadMode = try c.decodeIfPresent(String.self, forKey: .payloadMode)
        }

        var viewedAtMilliseconds: Int64? {
            guard let entry else { return nil }
            let millis = (entry.viewedAt.timeIntervalSince1970 * 1000).rounded(.towardZero)
            guard millis >= 1, millis <= 9_007_199_254_740_991 else { return nil }
            return Int64(millis)
        }

        var isValid: Bool {
            switch kind {
            case "upsert", "delete_one":
                guard let entry, entry.id > 0, entry.id <= 1_000_000_000_000_000 else { return false }
                return kind == "delete_one" || viewedAtMilliseconds != nil
            case "sync_pref": return enabled != nil
            case "clear_all": return true
            default: return false
            }
        }
    }

    func base(owner: Int64) async throws -> String {
        let changes: FeedChanges = try await request("changes", owner: owner, authorization: .history)
        return changes.base
    }

    func checkWorkMeta(
        owner: Int64,
        targetType: String,
        targetId: String,
        hint: HistoryWorkMetaHint?
    ) async throws -> HistoryWorkMetaCheckResult {
        var fields: [String: Any] = ["targetType": targetType, "targetId": targetId]
        if let hint {
            fields["hint"] = hint.jsonObject
        }
        return try await request("work-meta/check", owner: owner, authorization: .history, body: fields)
    }

    func submitWorkMeta(
        owner: Int64,
        targetType: String,
        targetId: String,
        payload: [String: Any]
    ) async throws -> HistoryWorkMetaSubmitResult {
        let fields: [String: Any] = [
            "targetType": targetType,
            "targetId": targetId,
            "payload": payload,
        ]
        return try await request("work-meta/submit", owner: owner, authorization: .history, body: fields)
    }

    func mutate(owner: Int64, operation: Operation, base: String) async throws -> MutationReply {
        var fields: [String: Any] = ["operationId": operation.id.uuidString.lowercased(), "op": operation.kind, "base": base]
        if let enabled = operation.enabled { fields["enabled"] = enabled }
        if let payloadMode = operation.payloadMode { fields["payloadMode"] = payloadMode }
        if let entry = operation.entry {
            fields["targetType"] = entry.syncType
            fields["targetId"] = String(entry.id)
            if operation.kind == "upsert", let millis = operation.viewedAtMilliseconds {
                fields["viewedAt"] = String(millis)
                if let json = entry.sourceJSON, json.utf8.count < 60_000,
                   let payload = try? JSONSerialization.jsonObject(with: Data(json.utf8)) as? [String: Any] {
                    fields["payload"] = payload
                }
            }
        }
        let reply: MutationReply = try await request("mutations", owner: owner, authorization: .history,
                                                       body: fields, acceptsConflict: true)
        guard reply.operationId == operation.id,
              ["accepted", "conflict", "reset_required", "operation_id_reused"].contains(reply.status) else {
            throw URLError(.badServerResponse)
        }
        return reply
    }

    private func requestRaw<T: Decodable>(_ path: String, body: [String: Any]) async throws -> T {
        let address = URLComponents(string: "https://pixshaft.com/v2/history/\(path)")!
        var req = URLRequest(url: address.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        req.httpMethod = "POST"
        req.setValue("ios", forHTTPHeaderField: "X-Shaft-Flavor")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
        let (data, response) = try await http.data(for: req)
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let code = (try? JSONDecoder().decode(Reply.self, from: data))?.error
            throw HistoryCloudFailure(status: status, code: code ?? "history_sync_unavailable")
        }
        return try JSONDecoder().decode(T.self, from: data)
    }

    private func request<T: Decodable>(_ path: String, owner: Int64, authorization: Authorization,
                                       query: [URLQueryItem] = [], body: [String: Any]? = nil, attempt: String? = nil,
                                       acceptsConflict: Bool = false) async throws -> T {
        var address = URLComponents(string: "https://pixshaft.com/v2/history/\(path)")!
        if !query.isEmpty { address.queryItems = query }
        var request = URLRequest(url: address.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 17)
        request.setValue("ios", forHTTPHeaderField: "X-Shaft-Flavor")
        if let attempt { request.setValue(attempt, forHTTPHeaderField: "Idempotency-Key") }
        if let body {
            request.httpMethod = "POST"
            request.httpBody = try JSONSerialization.data(withJSONObject: body, options: [.sortedKeys])
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        var rejected: String?
        for index in 0...1 {
            let access: String?
            switch authorization {
            case .ordinary: access = try await ReferralSession.shared.token(uid: owner, rejected: rejected)
            case .history: access = try await verified(owner: owner, rejected: rejected).session.access_token
            case .refresh: access = nil
            }
            if authorization != .refresh {
                try plazaCheckAccount(owner)
            }
            try Task.checkCancellation()
            request.setValue(access.map { "Bearer \($0)" }, forHTTPHeaderField: "Authorization")
            let (data, response) = try await http.data(for: request)
            if authorization != .refresh {
                try plazaCheckAccount(owner)
            }
            try Task.checkCancellation()
            let httpResponse = response as? HTTPURLResponse
            let status = httpResponse?.statusCode ?? 0
            if status == 401, index == 0, let access { rejected = access; continue }
            guard (200..<300).contains(status) || (acceptsConflict && status == 409) else {
                let code = (try? JSONDecoder().decode(Reply.self, from: data))?.error
                let retryAfter = httpResponse?.value(forHTTPHeaderField: "Retry-After")
                    .flatMap { Int($0.trimmingCharacters(in: .whitespaces)) }
                    .map { max(1, min($0, 86_400)) }
                let failure = HistoryCloudFailure(
                    status: status,
                    code: code ?? "history_sync_unavailable",
                    retryAfterSeconds: retryAfter
                )
                if authorization == .history, let access, HistoryCloudFailure.requiresAuthorization(failure),
                   stored(owner: owner)?.session.access_token == access {
                    SecItemDelete(keychain(owner: owner, item: "session") as CFDictionary)
                }
                throw failure
            }
            return try JSONDecoder().decode(T.self, from: data)
        }
        throw HistoryCloudFailure(status: 401, code: "unauthorized")
    }

    private func verified(owner: Int64, rejected: String? = nil) async throws -> Stored {
        try plazaCheckAccount(owner)
        if let flight = rotating[owner] { return try await flight.value }
        guard let value = stored(owner: owner) else { throw URLError(.userAuthenticationRequired) }
        if value.attempt == nil, value.session.access_token != rejected,
           value.session.access_expires_at > Int64(Date().timeIntervalSince1970 * 1000) + 30_000 { return value }
        let flight = Task { try await self.rotate(value, owner: owner) }
        rotating[owner] = flight
        defer { rotating[owner] = nil }
        return try await flight.value
    }

    private func rotate(_ stored: Stored, owner: Int64) async throws -> Stored {
        var current = stored
        let attempt = stored.attempt ?? UUID().uuidString
        current.attempt = attempt
        try persistUnchecked(current, owner: owner)
        guard let device = UserDefaults.standard.string(forKey: "pixshaft_auth_device_id") else {
            throw URLError(.userAuthenticationRequired)
        }
        do {
            let refreshed: Session = try await request("auth/token", owner: owner, authorization: .refresh,
                body: ["grant_type": "refresh_token", "refresh_token": current.session.refresh_token, "device_id": device], attempt: attempt)
            guard refreshed.valid(owner: owner), refreshed.generation > current.session.generation,
                  refreshed.session_id == current.session.session_id else { throw URLError(.cannotParseResponse) }
            // A completed rotation must still be persisted to `owner`'s slot even if
            // the user switched away mid-request, preventing `token_reuse_detected` (`3e5377546`).
            guard let live = self.stored(owner: owner),
                  live.session.session_id == current.session.session_id,
                  live.session.generation == current.session.generation else {
                if let replacement = self.stored(owner: owner) {
                    try plazaCheckAccount(owner)
                    return replacement
                }
                throw URLError(.userAuthenticationRequired)
            }
            var updated = live
            updated.session = refreshed
            updated.attempt = nil
            try persistUnchecked(updated, owner: owner)
            try plazaCheckAccount(owner)
            return updated
        } catch where HistoryCloudFailure.requiresAuthorization(error) {
            if self.stored(owner: owner)?.session.refresh_token == current.session.refresh_token {
                SecItemDelete(keychain(owner: owner, item: "session") as CFDictionary)
            }
            throw error
        }
    }

    private func signingKey(owner: Int64) throws -> P256.Signing.PrivateKey {
        if let data = read(owner: owner, item: "key") { return try P256.Signing.PrivateKey(rawRepresentation: data) }
        let key = P256.Signing.PrivateKey()
        try write(key.rawRepresentation, owner: owner, item: "key")
        return key
    }

    private func signed(_ challenge: Challenge, key: P256.Signing.PrivateKey) throws -> [String: String] {
        guard !challenge.nonce.isEmpty, !challenge.message.isEmpty,
              challenge.expires_at > Int64(Date().timeIntervalSince1970 * 1000) else {
            throw URLError(.timedOut)
        }
        let signature = try key.signature(for: Data(challenge.message.utf8))
        return ["nonce": challenge.nonce, "signature": Self.base64URL(signature.derRepresentation)]
    }

    private static func publicKey(_ key: P256.Signing.PrivateKey) -> String {
        // DER SubjectPublicKeyInfo for id-ecPublicKey / prime256v1.
        let prefix: [UInt8] = [0x30, 0x59, 0x30, 0x13, 0x06, 0x07, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x02, 0x01,
                              0x06, 0x08, 0x2a, 0x86, 0x48, 0xce, 0x3d, 0x03, 0x01, 0x07, 0x03, 0x42, 0x00]
        return base64URL(Data(prefix) + key.publicKey.x963Representation)
    }

    private static func base64URL(_ data: Data) -> String {
        data.base64EncodedString().replacingOccurrences(of: "+", with: "-")
            .replacingOccurrences(of: "/", with: "_").replacingOccurrences(of: "=", with: "")
    }

    private func stored(owner: Int64) -> Stored? {
        read(owner: owner, item: "session").flatMap { try? JSONDecoder().decode(Stored.self, from: $0) }
    }

    private func save(_ value: Stored, owner: Int64) throws {
        try plazaCheckAccount(owner)
        try write(JSONEncoder().encode(value), owner: owner, item: "session")
    }

    private func persistUnchecked(_ value: Stored, owner: Int64) throws {
        try write(JSONEncoder().encode(value), owner: owner, item: "session")
    }

    private func keychain(owner: Int64, item: String) -> [CFString: Any] {
        [kSecClass: kSecClassGenericPassword, kSecAttrService: "com.shaft.ShaftiOS.history.\(item)",
         kSecAttrAccount: String(owner)]
    }

    private func read(owner: Int64, item: String) -> Data? {
        var query = keychain(owner: owner, item: item)
        query[kSecReturnData] = true
        var result: CFTypeRef?
        guard SecItemCopyMatching(query as CFDictionary, &result) == errSecSuccess else { return nil }
        return result as? Data
    }

    private func write(_ data: Data, owner: Int64, item: String) throws {
        var query = keychain(owner: owner, item: item)
        var status = SecItemUpdate(query as CFDictionary, [kSecValueData: data] as CFDictionary)
        if status == errSecItemNotFound {
            query[kSecValueData] = data
            query[kSecAttrAccessible] = kSecAttrAccessibleAfterFirstUnlockThisDeviceOnly
            status = SecItemAdd(query as CFDictionary, nil)
        }
        guard status == errSecSuccess else { throw URLError(.userAuthenticationRequired) }
    }
}

private final class HistoryOriginRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

@MainActor @Observable
final class HistoryCloud {
    private struct Outbox: Codable {
        let operations: [HistoryCloudAPI.Operation]
        let base: String?
        let workMetaQueue: [HistoryWorkMetaTask]?
        let deadLetters: [HistoryDeadLetter]?
    }

    private enum PrecheckOutcome {
        case skipMeta
        case needSubmit
        case unsupported
        case fallback
    }

    private static let workMetaUnsupportedCodes: Set<Int> = [404, 405, 410, 501]
    private static let workMetaQuarantineErrors: Set<String> = [
        "invalid_target", "invalid_payload", historyInvalidPayloadKey, "payload_too_large"
    ]
    private static let maxDeadLetters = 200
    private static let workMetaUnsupportedTTL: TimeInterval = 15 * 60

    static let shared = HistoryCloud()
    private(set) var owner: Int64 = 0
    private(set) var capability: HistoryCloudCapabilities?
    private(set) var trusted = false
    private(set) var enabled = false
    private(set) var syncing = false
    private(set) var issue: Error?
    private(set) var revision = 0
    private(set) var deadLetters: [HistoryDeadLetter] = []
    private var operations: [HistoryCloudAPI.Operation] = []
    private var workMetaQueue: [HistoryWorkMetaTask] = []
    private var mutationBase: String?
    private var workMetaUnsupportedUntil: Date?
    private var task: Task<Void, Never>?
    private var workMetaTask: Task<Void, Never>?
    private var retryTask: Task<Void, Never>?
    private var generation = 0
    private let api = HistoryCloudAPI.shared

    func logoutAccount(_ uid: Int64) {
        guard uid > 0 else { return }
        let revokedRefreshToken = HistoryCloudAPI.takeAndDeleteLocalSession(owner: uid)
        if owner == uid {
            activate(uid, forceReset: true)
        }
        if let revokedRefreshToken {
            Task { await api.notifyRemoteLogout(refreshToken: revokedRefreshToken) }
        }
    }

    func activate(_ uid: Int64, forceReset: Bool = false) {
        guard forceReset || owner != uid else { return }
        generation += 1
        task?.cancel()
        task = nil
        workMetaTask?.cancel()
        workMetaTask = nil
        retryTask?.cancel()
        retryTask = nil
        owner = uid
        capability = nil
        trusted = false
        syncing = false
        issue = nil
        workMetaUnsupportedUntil = nil
        enabled = UserDefaults.standard.bool(forKey: "history-cloud-enabled.\(uid)")
        let data = UserDefaults.standard.data(forKey: queueKey)
        let decoder = JSONDecoder()
        if let data, let outbox = try? decoder.decode(Outbox.self, from: data) {
            operations = outbox.operations
            mutationBase = outbox.base
            workMetaQueue = outbox.workMetaQueue ?? []
            deadLetters = outbox.deadLetters ?? []
        } else {
            operations = data.flatMap { try? decoder.decode([HistoryCloudAPI.Operation].self, from: $0) } ?? []
            mutationBase = UserDefaults.standard.string(forKey: baseKey)
            workMetaQueue = []
            deadLetters = []
            for index in operations.indices where operations[index].kind == "upsert" {
                operations[index].boundBase = mutationBase
            }
        }
    }

    func prepare(_ uid: Int64) async {
        guard uid > 0, uid == plazaCurrentUID() else { return }
        activate(uid)
        if capability == nil {
            let result = try? await PixshaftAccountClient.shared.historyCapabilities(uid: uid)
            guard uid == owner, !Task.isCancelled else { return }
            capability = result
        }
        guard capability?.historyV2Enabled == true else { return }
        let session = await api.hasSession(owner: uid)
        guard uid == owner, !Task.isCancelled else { return }
        trusted = session
        if enabled && trusted {
            if operations.isEmpty {
                do {
                    let base = try await api.base(owner: uid)
                    guard uid == owner, !Task.isCancelled, operations.isEmpty else { return }
                    mutationBase = base
                    persist()
                } catch { handleReadFailure(error, owner: uid) }
            }
        }
        flush()
        flushWorkMeta()
    }

    func authorize(code: String? = nil, recovery: Bool = false, email: Bool = false) async throws {
        let uid = owner
        guard capability?.historyV2Enabled == true, capability?.historyDeviceEnrollmentEnabled == true else {
            throw URLError(.resourceUnavailable)
        }
        if let code {
            try await api.claim(recovery ? .recover : .pair, owner: uid, code: code, email: email)
        } else {
            let existing = await api.hasDeviceKey(owner: uid)
            if existing {
                do { try await api.claim(.resume, owner: uid) }
                catch let error as HistoryCloudFailure where error.status == 403 && capability?.historyFirstDeviceEnrollmentEnabled == true {
                    try await api.claim(.first, owner: uid)
                }
            } else if capability?.historyFirstDeviceEnrollmentEnabled == true {
                try await api.claim(.first, owner: uid)
            } else {
                throw URLError(.userAuthenticationRequired)
            }
        }
        guard uid == owner else { throw CancellationError() }
        trusted = true
        revision += 1
        flush()
        flushWorkMeta()
    }

    func setEnabled(_ value: Bool) {
        guard owner > 0, owner == plazaCurrentUID(), trusted else { return }
        enabled = value
        UserDefaults.standard.set(value, forKey: "history-cloud-enabled.\(owner)")
        if !value {
            generation += 1
            task?.cancel()
            task = nil
            workMetaTask?.cancel()
            workMetaTask = nil
            retryTask?.cancel()
            retryTask = nil
            syncing = false
            operations.removeAll()
            workMetaQueue.removeAll()
        }
        append(.init("sync_pref", enabled: value))
        revision += 1
    }

    func record(_ entry: HistoryStore.Entry) {
        guard enabled, owner > 0, owner == plazaCurrentUID() else { return }
        append(.init("upsert", entry: entry))
    }

    func record(_ entries: [HistoryStore.Entry]) {
        guard enabled, owner > 0, owner == plazaCurrentUID() else { return }
        var addedAny = false
        var quarantinedAny = false
        for entry in entries {
            var operation = HistoryCloudAPI.Operation("upsert", entry: entry)
            guard operation.isValid else { continue }
            switch sanitizeOperation(&operation, stage: "enqueue") {
            case true:
                operation.boundBase = mutationBase
                operations.append(operation)
                addedAny = true
            case false:
                quarantinedAny = true
            }
        }
        guard addedAny || quarantinedAny else { return }
        persist()
        if addedAny { flush() }
    }

    func delete(_ entry: HistoryStore.Entry) {
        guard enabled, owner > 0, owner == plazaCurrentUID() else { return }
        workMetaQueue.removeAll { $0.targetType == entry.syncType && $0.targetId == entry.id }
        append(.init("delete_one", entry: entry))
    }

    func clearCloud() {
        guard enabled, trusted, !isClearPending else { return }
        workMetaQueue.removeAll()
        append(.init("clear_all"))
    }

    var hasPendingOperations: Bool { !operations.isEmpty }
    var isClearPending: Bool { operations.contains { $0.kind == "clear_all" } }

    var pendingDeletions: (all: Bool, ids: Set<String>) {
        (isClearPending,
         Set(operations.filter { $0.kind == "delete_one" }.compactMap { $0.entry?.compositeID }))
    }

    func handleReadFailure(_ error: Error, owner uid: Int64) {
        guard uid == owner, uid == plazaCurrentUID(), HistoryCloudFailure.requiresAuthorization(error) else { return }
        trusted = false
        retryTask?.cancel()
        retryTask = nil
        workMetaTask?.cancel()
        workMetaTask = nil
        issue = error
    }

    private var queueKey: String { "history-cloud-outbox.\(owner)" }
    private var baseKey: String { "history-cloud-base.\(owner)" }

    private func sanitizeOperation(_ operation: inout HistoryCloudAPI.Operation, stage: String) -> Bool {
        guard operation.kind == "upsert", let raw = operation.entry?.sourceJSON else { return true }
        switch cleanHistoryUploadPayload(raw) {
        case .cleaned(let cleaned):
            operation.entry?.sourceJSON = cleaned
            return true
        case .rejected(let error):
            recordDeadLetter(
                viewerUid: owner,
                operationId: operation.id.uuidString.lowercased(),
                op: operation.kind,
                targetType: operation.entry?.syncType,
                targetId: operation.entry?.id,
                viewedAt: operation.viewedAtMilliseconds,
                stage: stage,
                error: error
            )
            return false
        }
    }

    private func recordDeadLetter(
        viewerUid: Int64,
        operationId: String,
        op: String,
        targetType: String?,
        targetId: Int64?,
        viewedAt: Int64?,
        stage: String,
        error: String
    ) {
        if deadLetters.contains(where: { $0.viewerUid == viewerUid && $0.operationId == operationId }) {
            return
        }
        deadLetters.append(
            HistoryDeadLetter(
                viewerUid: viewerUid,
                operationId: operationId,
                op: op,
                targetType: targetType,
                targetId: targetId,
                viewedAt: viewedAt,
                stage: stage,
                error: error,
                rejectedAt: Int64(Date().timeIntervalSince1970 * 1000)
            )
        )
        if deadLetters.count > Self.maxDeadLetters {
            deadLetters.removeFirst(deadLetters.count - Self.maxDeadLetters)
        }
    }

    private func append(_ candidate: HistoryCloudAPI.Operation) {
        guard candidate.isValid else { return }
        var operation = candidate
        if !sanitizeOperation(&operation, stage: "enqueue") {
            persist()
            return
        }
        if operation.kind == "upsert" { operation.boundBase = mutationBase }
        operations.append(operation)
        persist()
        flush()
    }

    private func persist() {
        let outbox = Outbox(
            operations: operations,
            base: mutationBase,
            workMetaQueue: workMetaQueue,
            deadLetters: deadLetters
        )
        if let data = try? JSONEncoder().encode(outbox) {
            UserDefaults.standard.set(data, forKey: queueKey)
            UserDefaults.standard.removeObject(forKey: baseKey)
        }
    }

    private func isWorkMetaUnsupported(now: Date = .now) -> Bool {
        guard let until = workMetaUnsupportedUntil else { return false }
        return until > now
    }

    private func markWorkMetaUnsupported() {
        workMetaUnsupportedUntil = Date().addingTimeInterval(Self.workMetaUnsupportedTTL)
    }

    private func precheckWorkMeta(
        owner uid: Int64,
        targetType: String,
        targetId: String,
        payloadObject: [String: Any]
    ) async -> PrecheckOutcome {
        if isWorkMetaUnsupported() { return .unsupported }
        let hint = HistoryWorkMetadata.hint(targetType: targetType, work: payloadObject)
        do {
            let result = try await api.checkWorkMeta(
                owner: uid,
                targetType: targetType,
                targetId: targetId,
                hint: hint
            )
            guard result.ok == true, let needMeta = result.needMeta else { return .fallback }
            return needMeta ? .needSubmit : .skipMeta
        } catch let failure as HistoryCloudFailure {
            if Self.workMetaUnsupportedCodes.contains(failure.status) {
                markWorkMetaUnsupported()
                return .unsupported
            }
            handleReadFailure(failure, owner: uid)
            return .fallback
        } catch {
            return .fallback
        }
    }

    func flush() {
        guard trusted, owner > 0, task == nil, !operations.isEmpty else { return }
        retryTask?.cancel()
        retryTask = nil
        let uid = owner
        let session = generation
        syncing = true
        task = Task {
            defer {
                if generation == session { syncing = false; task = nil }
            }
            do {
                var base: String
                if let mutationBase { base = mutationBase }
                else { base = try await api.base(owner: uid) }
                guard generation == session, !Task.isCancelled else { return }
                mutationBase = base
                persist()
                while !Task.isCancelled && generation == session, var operation = operations.first {
                    if !operation.isValid || (operation.kind != "sync_pref" && operation.at < Date().addingTimeInterval(-14 * 86_400)) {
                        operations.removeFirst()
                        persist()
                        continue
                    }

                    // Clean rows queued before upgrade; an already-attempted request must replay unchanged (`ea9f5209f`).
                    var precheck: PrecheckOutcome? = nil
                    if !operation.attempted {
                        if !sanitizeOperation(&operation, stage: "prepare") {
                            operations.removeFirst()
                            persist()
                            continue
                        }
                        if operation.kind == "upsert",
                           let entry = operation.entry,
                           let raw = entry.sourceJSON,
                           let rawData = raw.data(using: .utf8),
                           let payloadObj = (try? JSONSerialization.jsonObject(with: rawData)) as? [String: Any] {
                            let outcome = await precheckWorkMeta(
                                owner: uid,
                                targetType: entry.syncType,
                                targetId: String(entry.id),
                                payloadObject: payloadObj
                            )
                            guard generation == session, !Task.isCancelled, trusted,
                                  operations.first?.id == operation.id else { return }
                            precheck = outcome
                            if outcome == .skipMeta {
                                if let viewerState = extractHistoryViewerState(payloadObj),
                                   let viewerData = try? JSONSerialization.data(withJSONObject: viewerState, options: [.sortedKeys]),
                                   let viewerJSON = String(data: viewerData, encoding: .utf8) {
                                    operation.entry?.sourceJSON = viewerJSON
                                } else {
                                    operation.entry?.sourceJSON = nil
                                }
                                operation.payloadMode = "viewer_state"
                            } else {
                                operation.payloadMode = nil
                            }
                        }
                        operation.attempted = true
                        operation.boundBase = operation.boundBase ?? base
                        operations[0] = operation
                        persist()
                    } else if operation.boundBase == nil {
                        operation.boundBase = base
                        operations[0] = operation
                        persist()
                    }

                    let attemptBase = operation.boundBase ?? base
                    let reply: HistoryCloudAPI.MutationReply
                    do {
                        reply = try await api.mutate(owner: uid, operation: operation, base: attemptBase)
                    } catch let error as HistoryCloudFailure where error.status == 400 || error.status == 413 {
                        guard generation == session, !Task.isCancelled else { return }
                        if error.status == 400 && (error.code == "invalid_payload_encoding" || error.code == historyInvalidPayloadKey) {
                            recordDeadLetter(
                                viewerUid: uid,
                                operationId: operation.id.uuidString.lowercased(),
                                op: operation.kind,
                                targetType: operation.entry?.syncType,
                                targetId: operation.entry?.id,
                                viewedAt: operation.viewedAtMilliseconds,
                                stage: "upload",
                                error: error.code
                            )
                        }
                        operations.removeFirst()
                        persist()
                        continue
                    }
                    guard generation == session, !Task.isCancelled, operations.first?.id == operation.id else { return }
                    if reply.status == "accepted" || reply.status == "reset_required" {
                        guard let through = reply.through else { throw URLError(.badServerResponse) }
                        base = through
                        mutationBase = base
                    }
                    operations.removeFirst()

                    if reply.status == "accepted",
                       operation.kind == "upsert",
                       operation.payloadMode == nil,
                       precheck != .unsupported,
                       enabled,
                       let entry = operation.entry,
                       let viewedAt = operation.viewedAtMilliseconds,
                       let metaJSON = HistoryWorkMetadata.snapshot(
                           targetType: entry.syncType,
                           targetId: entry.id,
                           rawPayload: entry.sourceJSON
                       ) {
                        let metaTask = HistoryWorkMetaTask(
                            viewerUid: uid,
                            targetType: entry.syncType,
                            targetId: entry.id,
                            operationId: operation.id.uuidString.lowercased(),
                            createdAt: operation.at,
                            viewedAt: viewedAt,
                            payload: metaJSON,
                            needsSubmit: precheck == .needSubmit
                        )
                        workMetaQueue.removeAll { $0.compositeKey == metaTask.compositeKey }
                        workMetaQueue.append(metaTask)
                    }

                    if reply.status == "accepted", operation.kind == "clear_all" || operation.kind == "delete_one" {
                        for index in operations.indices where operations[index].kind == "upsert" {
                            if operation.kind == "clear_all" || operations[index].entry?.compositeID == operation.entry?.compositeID {
                                operations[index].boundBase = base
                            }
                        }
                        revision += 1
                    } else if reply.status == "reset_required", operation.kind == "sync_pref" {
                        operations.insert(.init("sync_pref", enabled: operation.enabled), at: 0)
                        persist()
                        throw HistoryCloudFailure(status: 409, code: reply.status)
                    }
                    persist()
                    if !workMetaQueue.isEmpty { flushWorkMeta() }
                    if operation.kind == "clear_all", reply.status != "accepted" {
                        throw HistoryCloudFailure(status: 409, code: reply.status)
                    }
                }
                issue = nil
                revision += 1
            } catch {
                guard generation == session, !isCancellation(error) else { return }
                issue = error
                handleReadFailure(error, owner: uid)
                if trusted && !operations.isEmpty {
                    let waitSeconds = (error as? HistoryCloudFailure)?.retryAfterSeconds ?? 30
                    retryTask = Task {
                        do { try await Task.sleep(for: .seconds(waitSeconds)) }
                        catch { return }
                        guard generation == session else { return }
                        retryTask = nil
                        flush()
                    }
                }
            }
        }
    }

    func flushWorkMeta() {
        guard enabled, trusted, owner > 0, workMetaTask == nil, !workMetaQueue.isEmpty else { return }
        let uid = owner
        let session = generation
        workMetaTask = Task {
            defer {
                if generation == session { workMetaTask = nil }
            }
            while !Task.isCancelled, generation == session, enabled, trusted, owner == uid {
                let cutoff = Date().addingTimeInterval(-14 * 86_400)
                let beforeCount = workMetaQueue.count
                workMetaQueue.removeAll { $0.createdAt < cutoff }
                if workMetaQueue.count != beforeCount { persist() }
                guard var next = workMetaQueue.first else { return }

                guard let data = next.payload.data(using: .utf8),
                      let payloadObject = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
                    workMetaQueue.removeFirst()
                    recordDeadLetter(
                        viewerUid: uid,
                        operationId: next.operationId,
                        op: "upsert",
                        targetType: next.targetType,
                        targetId: next.targetId,
                        viewedAt: next.viewedAt,
                        stage: "work_meta_prepare",
                        error: "invalid_payload"
                    )
                    persist()
                    continue
                }

                let targetIdStr = String(next.targetId)
                if !next.needsSubmit {
                    let hint = HistoryWorkMetadata.hint(targetType: next.targetType, work: payloadObject)
                    do {
                        let checked = try await api.checkWorkMeta(
                            owner: uid,
                            targetType: next.targetType,
                            targetId: targetIdStr,
                            hint: hint
                        )
                        guard generation == session, !Task.isCancelled,
                              workMetaQueue.first?.operationId == next.operationId else { return }
                        guard checked.ok == true, let needMeta = checked.needMeta else {
                            try? await Task.sleep(for: .seconds(30))
                            continue
                        }
                        if !needMeta {
                            workMetaQueue.removeFirst()
                            persist()
                            continue
                        }
                        next.needsSubmit = true
                        workMetaQueue[0] = next
                        persist()
                    } catch {
                        guard generation == session, !isCancellation(error) else { return }
                        if let delay = handleWorkMetaError(error, task: next, stage: "work_meta_check", owner: uid) {
                            try? await Task.sleep(for: .seconds(delay))
                        }
                        continue
                    }
                }

                do {
                    let submitted = try await api.submitWorkMeta(
                        owner: uid,
                        targetType: next.targetType,
                        targetId: targetIdStr,
                        payload: payloadObject
                    )
                    guard generation == session, !Task.isCancelled,
                          workMetaQueue.first?.operationId == next.operationId else { return }
                    guard submitted.ok == true else {
                        try? await Task.sleep(for: .seconds(30))
                        continue
                    }
                    workMetaQueue.removeFirst()
                    persist()
                } catch {
                    guard generation == session, !isCancellation(error) else { return }
                    if let delay = handleWorkMetaError(error, task: next, stage: "work_meta_submit", owner: uid) {
                        try? await Task.sleep(for: .seconds(delay))
                    }
                }
            }
        }
    }

    private func handleWorkMetaError(
        _ error: Error,
        task: HistoryWorkMetaTask,
        stage: String,
        owner uid: Int64
    ) -> Int? {
        if let failure = error as? HistoryCloudFailure {
            if HistoryCloudFailure.requiresAuthorization(failure) {
                handleReadFailure(failure, owner: uid)
                return nil
            }
            if failure.status == 400 || failure.status == 413 {
                workMetaQueue.removeAll { $0.operationId == task.operationId }
                if Self.workMetaQuarantineErrors.contains(failure.code) {
                    recordDeadLetter(
                        viewerUid: uid,
                        operationId: task.operationId,
                        op: "upsert",
                        targetType: task.targetType,
                        targetId: task.targetId,
                        viewedAt: task.viewedAt,
                        stage: stage,
                        error: failure.code
                    )
                }
                persist()
                return nil
            }
            if Self.workMetaUnsupportedCodes.contains(failure.status) {
                markWorkMetaUnsupported()
                workMetaQueue.removeAll()
                persist()
                return nil
            }
            return failure.retryAfterSeconds ?? 30
        }
        return 30
    }
}

struct HistoryDeviceAccessView: View {
    var openEmailRecovery: Bool = false

    @State private var cloud = HistoryCloud.shared
    @State private var mode = EntryMode.pair
    @State private var appliedInitialEmailMode = false
    @State private var code = ""
    @State private var generated: String?
    @State private var pairExpires: Date?
    @State private var notice: String?
    @State private var busy = false
    @State private var showConsent = false
    @State private var showClear = false
    @State private var sent = false
    @Environment(OnboardingStore.self) private var l10n

    private enum EntryMode: String, CaseIterable { case pair, recovery, email }
    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }
    private var owner: Int64 { plazaCurrentUID() }
    private var emailAvailable: Bool { cloud.capability?.historyRecoveryEmailEnabled == true }

    var body: some View {
        Form {
            if cloud.capability?.historyV2Enabled == true {
                if cloud.trusted {
                    Section {
                        Toggle(copy.text("cloud_history_sync"), isOn: Binding(get: { cloud.enabled }, set: { value in
                            if value { showConsent = true } else { cloud.setEnabled(false) }
                        }))
                        if cloud.enabled {
                            Button(copy.text("clear_cloud_history"), role: .destructive) { showClear = true }
                                .disabled(cloud.isClearPending)
                        }
                    } footer: {
                        Text(copy.text("history_device_ready"))
                    }
                }
                if cloud.capability?.historyDeviceEnrollmentEnabled == true {
                    if cloud.trusted { trustedControls } else { enrollmentControls }
                }
                if cloud.trusted, cloud.issue != nil {
                    if cloud.hasPendingOperations {
                        InlineError(message: copy.text("history_cloud_retry")) { cloud.flush() }
                    } else {
                        Text(copy.text("history_cloud_retry")).foregroundStyle(.secondary)
                    }
                }
            } else {
                Text(copy.text("cloud_history_verification_unavailable"))
                    .foregroundStyle(.secondary)
            }
            if busy { ProgressView(copy.text("history_device_wait")) }
            if let generated {
                Section {
                    Text(generated).font(.title.monospaced()).textSelection(.enabled).privacySensitive()
                    if let pairExpires {
                        Text(copy.format("history_device_pair_result", pairExpires.formatted(date: .omitted, time: .shortened)))
                    } else {
                        Text(copy.text("history_device_recovery_code_message"))
                    }
                    Button(copy.text(pairExpires != nil ? "history_device_copy_pair" : "history_device_copy_recovery")) {
                        UIPasteboard.general.setItems([[UTType.plainText.identifier: generated]], options: [
                            .localOnly: true, .expirationDate: Date().addingTimeInterval(120)
                        ])
                    }
                }
            }
        }
        .navigationTitle(copy.text("history_device_access"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: owner) {
            await cloud.prepare(owner)
            if openEmailRecovery && !appliedInitialEmailMode && emailAvailable {
                appliedInitialEmailMode = true
                mode = .email
            }
        }
        .onChange(of: emailAvailable) { _, available in
            if openEmailRecovery && !appliedInitialEmailMode && available {
                appliedInitialEmailMode = true
                mode = .email
            }
        }
        .alert(notice ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {}
        .alert(copy.text("cloud_history_consent_title"), isPresented: $showConsent) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(copy.text("cloud_history_consent_keep")) { cloud.setEnabled(true) }
        } message: { Text(copy.text("cloud_history_consent_message")) }
        .alert(copy.text("clear_cloud_history_confirm_title"), isPresented: $showClear) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(copy.text("clear_cloud_history"), role: .destructive) {
                cloud.clearCloud()
                notice = copy.text("clear_cloud_history_queued")
            }
        } message: { Text(copy.text("clear_cloud_history_confirm_message")) }
    }

    @ViewBuilder
    private var trustedControls: some View {
        Section {
            Button(copy.text("history_device_generate_pair")) {
                run {
                    let result = try await HistoryCloudAPI.shared.pair(owner: owner)
                    generated = result.code
                    pairExpires = Date(timeIntervalSince1970: Double(result.expires_at) / 1000)
                }
            }
        }
        if emailAvailable {
            Section(copy.text("history_device_bind_email")) {
                Button(copy.text("history_device_send_mail")) {
                    run { try await HistoryCloudAPI.shared.sendRecoveryEmail(owner: owner, setup: true); sent = true }
                }
                if sent {
                    input(copy.text("history_device_mail_label"), numeric: true)
                    Button(copy.text("history_device_confirm_email")) {
                        run {
                            let result = try await HistoryCloudAPI.shared.confirmRecoveryEmail(owner: owner, code: code)
                            code = ""; sent = false
                            pairExpires = nil; generated = result.recovery_code
                        }
                    }.disabled(busy || code.count != 8)
                }
            }
        }
    }

    private var enrollmentControls: some View {
        Section {
            Button(copy.text("history_device_authorization_required")) {
                run { try await cloud.authorize(); showConsent = !cloud.enabled }
            }.disabled(busy)
            Picker(copy.text("history_device_access"), selection: $mode) {
                Text(copy.text("history_device_enter_pair")).tag(EntryMode.pair)
                if cloud.capability?.historyRecoveryEnabled == true {
                    Text(copy.text("history_device_restore")).tag(EntryMode.recovery)
                }
                if emailAvailable { Text(copy.text("history_device_restore_by_email")).tag(EntryMode.email) }
            }.onChange(of: mode) { _, _ in code = ""; sent = false }
            if mode == .email {
                Button(copy.text("history_device_send_mail")) {
                    run { try await HistoryCloudAPI.shared.sendRecoveryEmail(owner: owner, setup: false); sent = true }
                }.disabled(busy)
            }
            if mode != .email || sent {
                input(prompt, numeric: mode == .email)
                Button(copy.text(mode == .pair ? "history_device_pair_action" : "history_device_restore_action")) {
                    run {
                        let value = code.trimmingCharacters(in: .whitespacesAndNewlines)
                        try await cloud.authorize(code: value, recovery: mode != .pair, email: mode == .email)
                        code = ""; sent = false
                        showConsent = !cloud.enabled
                    }
                }.disabled(busy || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
            }
        } footer: {
            Text(copy.text(emailAvailable ? "history_device_untrusted" : "history_device_untrusted_pair_only"))
        }
    }

    private var prompt: String {
        copy.text(mode == .pair ? "history_device_pair_label" :
                    mode == .email ? "history_device_mail_label" : "history_device_recovery_label")
    }

    private func input(_ prompt: String, numeric: Bool) -> some View {
        SecureField(prompt, text: $code)
            .keyboardType(numeric ? .numberPad : .asciiCapable)
            .textInputAutocapitalization(numeric ? .never : .characters).autocorrectionDisabled()
    }

    private func run(_ operation: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        Task {
            defer { busy = false }
            do { try await operation() }
            catch {
                guard !isCancellation(error) else { return }
                let status = (error as? HistoryCloudFailure)?.status
                notice = copy.text(status == 429 ? "history_device_rate_limited"
                    : status == 410 ? "history_device_expired_code"
                    : status == 403 ? "history_device_invalid_code" : "history_device_unavailable")
            }
        }
    }
}
