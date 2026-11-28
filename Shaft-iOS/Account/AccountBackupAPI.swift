import CryptoKit
import Foundation

/// Shared with Android's AccountResponse and device-transfer UserEntity.userGson.
struct PortablePixivAccount: Codable, Sendable {
    struct User: Codable, Sendable {
        let id: PixivNumericID
        let name: String?
        let account: String?
        let is_premium: Bool?
        let x_restrict: Int?
        let mail_address: String?
        var is_login: Bool?
        var lastTokenTime: Int64?
    }

    let access_token: String?
    let refresh_token: String?
    let expires_in: Int?
    let token_type: String?
    let scope: String?
    let user: User?

    init(_ token: PixivOAuthResponse) {
        access_token = token.accessToken
        refresh_token = token.refreshToken
        expires_in = token.expiresIn
        token_type = token.tokenType
        scope = token.scope
        user = token.user.map {
            User(id: PixivNumericID(value: $0.id), name: $0.name, account: $0.account,
                 is_premium: $0.isPremium, x_restrict: $0.xRestrict, mail_address: $0.mailAddress, is_login: true,
                 lastTokenTime: ShaftBackupBridge.milliseconds(token.issuedAt))
        }
    }

    func session(expectedUID: Int64? = nil) throws -> PixivOAuthResponse {
        guard let user, user.id.value > 0, expectedUID.map({ $0 == user.id.value }) != false,
              let access_token, !access_token.isEmpty, let refresh_token, !refresh_token.isEmpty else {
            throw AccountBackupAPI.Failure(code: "account_required")
        }
        return PixivOAuthResponse(
            accessToken: access_token, refreshToken: refresh_token, expiresIn: max(0, expires_in ?? 3600),
            tokenType: token_type ?? "bearer", scope: scope ?? "",
            user: .init(id: user.id.value, name: user.name ?? "", account: user.account ?? "",
                        isPremium: user.is_premium, xRestrict: user.x_restrict, mailAddress: user.mail_address),
            issuedAt: Date(timeIntervalSince1970: Double(max(0, user.lastTokenTime ?? 0)) / 1000)
        )
    }
}

struct AccountBackupAPI: Sendable {
    struct Status: Decodable, Sendable {
        let bound: Bool
        let emailMasked: String?
        let updatedAt: Int64?
    }

    struct Failure: Error, Decodable, Sendable {
        let code: String
        enum CodingKeys: String, CodingKey { case code = "error" }
    }

    private struct Email: Encodable { let email: String }
    private struct UID: Encodable { let uid: Int64 }
    private struct Ack: Decodable { let ok: Bool; let found: Bool? }
    private struct Code: Encodable { let email: String; let code: String; var account: PortablePixivAccount? }
    struct Restore: Decodable {
        let uid: Int64?
        let account: PortablePixivAccount
    }

    func status(uid: Int64) async throws -> Status {
        try await call("bind/status", UID(uid: uid), uid: uid)
    }

    func delete(uid: Int64) async throws {
        let ack: Ack = try await call("bind/delete", UID(uid: uid), uid: uid)
        guard ack.ok else { throw Failure(code: "request_failed") }
    }

    func request(email: String, restoring: Bool) async throws {
        let ack: Ack = try await call(restoring ? "restore/request" : "bind/request", Email(email: email))
        guard ack.ok else { throw Failure(code: "request_failed") }
        if restoring, ack.found != true { throw Failure(code: "not_found") }
    }

    func backup(email: String, code: String, uid: Int64) async throws {
        guard let token = KeychainTokenStore.shared.load(), token.user?.id == uid else {
            throw Failure(code: "account_required")
        }
        let ack: Ack = try await call("bind/confirm", Code(email: email, code: code, account: .init(token)))
        guard ack.ok else { throw Failure(code: "request_failed") }
    }

    func restore(email: String, code: String) async throws -> PixivOAuthResponse {
        let response: Restore = try await call("restore/confirm", Code(email: email, code: code))
        return try response.account.session(expectedUID: response.uid)
    }

    private func call<T: Decodable>(_ path: String, _ body: some Encodable, uid: Int64? = nil) async throws -> T {
        let data = try JSONEncoder().encode(body)
        var request = URLRequest(url: URL(string: "https://pixshaft.com/v1/account/\(path)")!)
        request.httpMethod = "POST"
        request.timeoutInterval = 15
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.httpBody = data
        if uid == nil {
            guard ShaftEventsConfig.hmacEnabled else { throw Failure(code: "unavailable") }
            let key = SymmetricKey(data: Data(ShaftEventsConfig.hmacSecret.utf8))
            let sign = HMAC<SHA256>.authenticationCode(for: data, using: key)
            request.setValue(sign.map { String(format: "%02x", $0) }.joined(), forHTTPHeaderField: "X-Shaft-Sign")
        }
        let (response, urlResponse) = try await send(request, uid: uid)
        let status = (urlResponse as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            throw (try? JSONDecoder().decode(Failure.self, from: response))
                ?? Failure(code: status == 429 ? "rate_limited" : "request_failed")
        }
        return try JSONDecoder().decode(T.self, from: response)
    }

    private func send(_ original: URLRequest, uid: Int64?) async throws -> (Data, URLResponse) {
        guard let uid else { return try await URLSession.shared.data(for: original) }
        let token = try await ReferralSession.shared.token(uid: uid)
        func sendAuthorized(_ bearer: String) async throws -> (Data, URLResponse) {
            try Task.checkCancellation()
            guard KeychainTokenStore.shared.load()?.user?.id == uid else {
                throw Failure(code: "account_required")
            }
            var request = original
            request.setValue("Bearer \(bearer)", forHTTPHeaderField: "Authorization")
            return try await URLSession.shared.data(for: request)
        }
        let result = try await sendAuthorized(token)
        guard (result.1 as? HTTPURLResponse)?.statusCode == 401 else { return result }
        let fresh = try await ReferralSession.shared.token(uid: uid, rejected: token)
        return try await sendAuthorized(fresh)
    }
}
