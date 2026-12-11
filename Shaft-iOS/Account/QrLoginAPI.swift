import CryptoKit
import Foundation

struct QrLoginAPI: Sendable {
    private static let defaultBaseURL = URL(string: "https://pixshaft.com")!
    private static let defaultSession = URLSession(configuration: .ephemeral)

    struct CreatedSession: Decodable, Sendable, Equatable {
        let sessionId: String
        let pinCode: String
        let pollSecret: String
        let expiresAt: Int64
        let ttlSeconds: Int
        let pollIntervalMs: Int
        let serverTime: Int64
    }

    struct ScannerInfo: Decodable, Sendable, Equatable {
        let uid: Int64
        let name: String?
        let platform: String?
        let deviceName: String?
    }

    struct PollResponse: Decodable, Sendable, Equatable {
        let status: String
        let expiresAt: Int64?
        let serverTime: Int64?
        let scanner: ScannerInfo?
        let payload: QrLoginEncryptedBlob?
    }

    struct ScannedSession: Decodable, Sendable, Equatable {
        let sessionId: String
        let status: String?
        let targetPlatform: String?
        let targetDeviceName: String?
        let targetAppVersion: String?
        let targetPublicKey: String
        let expiresAt: Int64?
        let serverTime: Int64?
    }

    struct Failure: Error, Equatable, Sendable {
        let statusCode: Int
        let code: String
    }

    private struct ErrorDTO: Decodable {
        let error: String?
    }

    private struct AckDTO: Decodable {
        let ok: Bool?
    }

    private struct CreateBody: Encodable {
        let platform: String
        let deviceName: String
        let appVersion: String
        let targetPublicKey: String
    }

    private struct PollBody: Encodable {
        let sessionId: String
        let pollSecret: String
    }

    private struct ScanBody: Encodable {
        let sessionId: String?
        let pinCode: String?
        let accountName: String
        let platform: String
        let deviceName: String
    }

    private struct ApproveBody: Encodable {
        let sessionId: String
        let scannerPublicKey: String
        let ciphertext: String
        let iv: String
        let tag: String
    }

    private struct RejectBody: Encodable {
        let sessionId: String
    }

    private let baseURL: URL
    private let hmacSecret: String
    private let send: @Sendable (URLRequest) async throws -> (Data, URLResponse)
    private let tokenProvider: @Sendable (Int64, String?) async throws -> String
    private let currentUidProvider: @Sendable () -> Int64

    init(
        baseURL: URL = QrLoginAPI.defaultBaseURL,
        hmacSecret: String = ShaftEventsConfig.hmacSecret,
        send: @escaping @Sendable (URLRequest) async throws -> (Data, URLResponse) = {
            try await QrLoginAPI.defaultSession.data(for: $0)
        },
        tokenProvider: @escaping @Sendable (Int64, String?) async throws -> String = { uid, rejected in
            try await ReferralSession.shared.token(uid: uid, rejected: rejected)
        },
        currentUidProvider: @escaping @Sendable () -> Int64 = {
            KeychainTokenStore.shared.load()?.user?.id ?? 0
        }
    ) {
        self.baseURL = baseURL
        self.hmacSecret = hmacSecret
        self.send = send
        self.tokenProvider = tokenProvider
        self.currentUidProvider = currentUidProvider
    }

    // MARK: - Unauthenticated Target Endpoints (HMAC X-Shaft-Sign)

    func create(
        deviceName: String,
        appVersion: String,
        targetPublicKey: String
    ) async throws -> CreatedSession {
        try await postSigned(
            path: "v2/auth/qr/create",
            body: CreateBody(
                platform: "ios",
                deviceName: deviceName,
                appVersion: appVersion,
                targetPublicKey: targetPublicKey
            )
        )
    }

    func poll(sessionId: String, pollSecret: String) async throws -> PollResponse {
        try await postSigned(
            path: "v2/auth/qr/poll",
            body: PollBody(sessionId: sessionId, pollSecret: pollSecret)
        )
    }

    func cancel(sessionId: String, pollSecret: String) async {
        let _: AckDTO? = try? await postSigned(
            path: "v2/auth/qr/cancel",
            body: PollBody(sessionId: sessionId, pollSecret: pollSecret)
        )
    }

    // MARK: - Authenticated Scanner Endpoints (Auth V2 Bearer)

    func scan(
        uid: Int64,
        sessionId: String? = nil,
        pinCode: String? = nil,
        accountName: String,
        deviceName: String
    ) async throws -> ScannedSession {
        try await postAuthenticated(
            uid: uid,
            path: "v2/auth/qr/scan",
            body: ScanBody(
                sessionId: sessionId,
                pinCode: pinCode,
                accountName: accountName,
                platform: "ios",
                deviceName: deviceName
            )
        )
    }

    func approve(
        uid: Int64,
        sessionId: String,
        blob: QrLoginEncryptedBlob
    ) async throws {
        let _: AckDTO = try await postAuthenticated(
            uid: uid,
            path: "v2/auth/qr/approve",
            body: ApproveBody(
                sessionId: sessionId,
                scannerPublicKey: blob.scannerPublicKey,
                ciphertext: blob.ciphertext,
                iv: blob.iv,
                tag: blob.tag
            )
        )
    }

    func reject(uid: Int64, sessionId: String) async {
        let _: AckDTO? = try? await postAuthenticated(
            uid: uid,
            path: "v2/auth/qr/reject",
            body: RejectBody(sessionId: sessionId)
        )
    }

    // MARK: - HTTP Helpers

    private func postSigned<T: Decodable, Body: Encodable>(path: String, body: Body) async throws -> T {
        guard !hmacSecret.isEmpty else {
            throw Failure(statusCode: 503, code: "auth_unavailable")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payload = try encoder.encode(body)

        var request = URLRequest(
            url: baseURL.appendingPathComponent(path),
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 15
        )
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("ios", forHTTPHeaderField: "X-Shaft-Flavor")

        let key = SymmetricKey(data: Data(hmacSecret.utf8))
        let signature = HMAC<SHA256>.authenticationCode(for: payload, using: key)
            .map { String(format: "%02x", $0) }
            .joined()
        request.setValue(signature, forHTTPHeaderField: "X-Shaft-Sign")

        let (data, response) = try await send(request)
        return try decodeResponse(data: data, response: response)
    }

    private func postAuthenticated<T: Decodable, Body: Encodable>(
        uid: Int64,
        path: String,
        body: Body
    ) async throws -> T {
        guard uid > 0, currentUidProvider() == uid else {
            throw Failure(statusCode: 401, code: "not_logged_in")
        }
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys, .withoutEscapingSlashes]
        let payload = try encoder.encode(body)

        var request = URLRequest(
            url: baseURL.appendingPathComponent(path),
            cachePolicy: .reloadIgnoringLocalCacheData,
            timeoutInterval: 15
        )
        request.httpMethod = "POST"
        request.httpBody = payload
        request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        request.setValue("2", forHTTPHeaderField: "X-Pixshaft-Auth-Version")
        request.setValue("ios", forHTTPHeaderField: "X-Shaft-Flavor")

        var token: String
        do {
            token = try await tokenProvider(uid, nil)
        } catch is CancellationError {
            throw CancellationError()
        } catch {
            throw Self.mapTokenError(error)
        }

        for attempt in 0...1 {
            try Task.checkCancellation()
            guard currentUidProvider() == uid else {
                throw Failure(statusCode: 401, code: "not_logged_in")
            }
            request.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            let (data, response) = try await send(request)
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, attempt == 0 {
                do {
                    token = try await tokenProvider(uid, token)
                    continue
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    throw Self.mapTokenError(error)
                }
            }
            return try decodeResponse(data: data, response: response)
        }
        throw Failure(statusCode: 401, code: "unauthorized")
    }

    private static func mapTokenError(_ error: Error) -> Error {
        if let referral = error as? ReferralFailure {
            switch referral.code {
            case "rate_limited":
                return Failure(statusCode: 429, code: referral.code)
            case "auth_unavailable":
                return Failure(statusCode: 503, code: referral.code)
            case "login_required", "unauthorized", "uid_forbidden":
                return Failure(statusCode: 401, code: referral.code)
            default:
                return Failure(statusCode: 503, code: referral.code)
            }
        }
        return error
    }

    private func decodeResponse<T: Decodable>(data: Data, response: URLResponse) throws -> T {
        let status = (response as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(status) else {
            let serverErr = (try? JSONDecoder().decode(ErrorDTO.self, from: data))?.error
            throw Failure(
                statusCode: status,
                code: serverErr ?? (status == 429 ? "rate_limited" : "request_failed")
            )
        }
        return try JSONDecoder().decode(T.self, from: data)
    }
}
