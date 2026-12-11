import CryptoKit
import Foundation
import XCTest
@testable import Shaft_iOS

final class QrLoginTests: XCTestCase {

    func testQrCodeFormattingAndPinDisplay() {
        let session = QrLoginKeySession()
        let sessionId = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef"
        let qr = session.qrCodeString(sessionId: sessionId)
        let parts = qr.split(separator: "/")
        XCTAssertEqual(parts.count, 3)
        XCTAssertEqual(String(parts[0]), "shaft-qr-login:1")
        XCTAssertEqual(String(parts[1]), sessionId)
        XCTAssertEqual(parts[2].count, 43)

        XCTAssertEqual(QrLoginKeySession.formatPin("12345678"), "1234 5678")
        XCTAssertEqual(QrLoginKeySession.formatPin("0012-9988"), "0012 9988")
    }

    func testEcdhRoundTripAndTamperDetection() throws {
        let targetSession = QrLoginKeySession()
        let sessionId = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef"
        let original = QrLoginPayload(
            v: 1,
            account: PortablePixivAccount(
                PixivOAuthResponse(
                    accessToken: "acc_token_1",
                    refreshToken: "ref_token_2",
                    expiresIn: 3600,
                    tokenType: "bearer",
                    scope: "",
                    user: .init(
                        id: 424242,
                        name: "Alice",
                        account: "alice_px",
                        isPremium: true,
                        xRestrict: 1,
                        mailAddress: "alice@example.com"
                    ),
                    issuedAt: Date(timeIntervalSince1970: 1_765_425_000)
                )
            ),
            autoCloudSync: true,
            cloudSyncPending: false,
            sourcePlatform: "android",
            sourceDeviceName: "Pixel 9"
        )
        let plainData = try JSONEncoder().encode(original)
        let blob = try QrLoginKeySession.encryptRaw(
            sessionId: sessionId,
            targetPublicKeyBase64Url: targetSession.publicKeyBase64Url,
            plaintext: plainData
        )

        let decoded = try targetSession.decryptPayload(sessionId: sessionId, blob: blob)
        XCTAssertEqual(decoded.v, 1)
        XCTAssertEqual(decoded.autoCloudSync, true)
        let oauth = try decoded.account.session(expectedUID: 424242)
        XCTAssertEqual(oauth.accessToken, "acc_token_1")
        XCTAssertEqual(oauth.refreshToken, "ref_token_2")
        XCTAssertEqual(oauth.user?.id, 424242)
        XCTAssertEqual(oauth.user?.name, "Alice")

        // Wrong sessionId (AAD + HKDF salt mismatch) must throw
        XCTAssertThrowsError(
            try targetSession.decryptPayload(sessionId: "fedcbaZYXWVUTSRQPONMLKJIHGFEDCBA", blob: blob)
        )
    }

    func testMatchesCrossPlatformNodeAndAndroidVector() throws {
        let sessionId = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef"
        let targetPrivRaw = Data(repeating: 0x11, count: 32)
        let scannerPrivRaw = Data(repeating: 0x22, count: 32)
        let targetPriv = try P256.KeyAgreement.PrivateKey(rawRepresentation: targetPrivRaw)
        let scannerPriv = try P256.KeyAgreement.PrivateKey(rawRepresentation: scannerPrivRaw)
        let targetSession = QrLoginKeySession(privateKey: targetPriv)

        let expectedTargetPub = "BAIX5hfwtkQ5KCePlpmeaaI6TywVK99tbN9m5bgCgtTtGUp968uXcS0t2jyoWqh2Wlb0X8dYWZZS8ol8ZTBuV5Q"
        let expectedTargetHash = "K60P1hDZnq5EPpMqJhQryh5fqZW0UYRSgn547x8xf_A"
        let expectedScannerPub = "BNZak5d8qj0bCBhS_1ennkZfFmBXcwS66tUF3TpIWJzzUBheiVNy32Ih6joTdVfkc_3bZ1XwW9UHw8Uz_OnJEoU"
        let expectedIv = "AAECAwQFBgcICQoL"
        let expectedCiphertext =
            "W2tW-82aJJwSdARtw3iSnRwGB0_iGYg4lJ_B6Q5ruXrbI68VBey2Ksf4Htz3GHsseB1buNKeftztVeerQWpqqveyEL0SR9U2zNdSUfQrCkvgB_csOUs2icBTMU_XMcFKbDu4jGgvt4lR-gubQ-t9T1UeEGgwgdGqD-N2pMLvmkxSYbmX_hZv-NN5jpxJfRkfRLcPYmekBdcMWR1GEnlXai33KbqgC7bi6tk2DrsH0d3fdQmSULUlSmF1G3GmVAf01hE7H41i7prZgmr8wvcurlIg9N9llUOcPa2T3zz3k6kLCskxZLwSq7jUCy9Ys1fRUEZcfmAzZgKNTTyhqgCVLrwYj2QeqUBtgjIWFR68CbdHIIVeQrJJ5uZi16hYXACmmTks2CYhjPI-ceyOHgDBx-HKjwICh1GdIZFqPZiMMo00Q8rCl-QnYtELLNgi4YmAg0wpKsYM8r5PBh4-iIY62IwHh-TqNcqETGKtbbHJ6wXpMyCW73tVivc"
        let expectedTag = "IYs3D4xacHOIadzmtb_HIQ"

        XCTAssertEqual(targetSession.publicKeyBase64Url, expectedTargetPub)
        XCTAssertEqual(targetSession.publicKeyHashBase64Url, expectedTargetHash)
        XCTAssertEqual(targetSession.qrCodeString(sessionId: sessionId), "shaft-qr-login:1/\(sessionId)/\(expectedTargetHash)")

        // Decrypt ciphertext produced by Node / Android
        let blob = QrLoginEncryptedBlob(
            scannerPublicKey: expectedScannerPub,
            ciphertext: expectedCiphertext,
            iv: expectedIv,
            tag: expectedTag
        )
        let decrypted = try targetSession.decryptPayload(sessionId: sessionId, blob: blob)
        XCTAssertEqual(decrypted.v, 1)
        XCTAssertEqual(decrypted.autoCloudSync, true)
        XCTAssertEqual(decrypted.cloudSyncPending, false)
        XCTAssertEqual(decrypted.sourcePlatform, "android")
        XCTAssertEqual(decrypted.sourceDeviceName, "Pixel 9")
        let oauth = try decrypted.account.session(expectedUID: 123456)
        XCTAssertEqual(oauth.accessToken, "at_123")
        XCTAssertEqual(oauth.refreshToken, "rt_456")
        XCTAssertEqual(oauth.user?.name, "Alice")
        XCTAssertEqual(oauth.user?.isPremium, true)

        // Verify deterministic encryption matches byte-for-byte too
        let plainJson = #"{"v":1,"account":{"access_token":"at_123","refresh_token":"rt_456","expires_in":3600,"token_type":"bearer","scope":"","user":{"id":123456,"name":"Alice","account":"alice","is_premium":true,"x_restrict":1,"mail_address":"a@b.c","is_login":true,"lastTokenTime":1765425000000}},"autoCloudSync":true,"cloudSyncPending":false,"sourcePlatform":"android","sourceDeviceName":"Pixel 9"}"#
        let nonce = Data((0..<12).map { UInt8($0) })
        let reEncrypted = try QrLoginKeySession.encryptRaw(
            sessionId: sessionId,
            targetPublicKeyBase64Url: expectedTargetPub,
            plaintext: Data(plainJson.utf8),
            scannerPrivateKey: scannerPriv,
            nonceOverride: nonce
        )
        XCTAssertEqual(reEncrypted, blob)
    }

    func testQrLoginApiSignsRequestsAndDecodesCreateAndPoll() async throws {
        let secret = "0123456789abcdef0123456789abcdef0123456789abcdef0123456789abcdef"
        final class Recorder: @unchecked Sendable {
            var requests: [URLRequest] = []
        }
        let recorder = Recorder()
        let api = QrLoginAPI(
            baseURL: URL(string: "https://example.test")!,
            hmacSecret: secret
        ) { request in
            recorder.requests.append(request)
            let path = request.url?.path ?? ""
            let resp = HTTPURLResponse(url: request.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
            if path.hasSuffix("/create") {
                let json = #"{"sessionId":"ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef","pinCode":"12345678","pollSecret":"aaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaaa","expiresAt":1765425120000,"ttlSeconds":120,"pollIntervalMs":1500,"serverTime":1765425000000}"#
                return (Data(json.utf8), resp)
            } else {
                let json = #"{"status":"scanned","expiresAt":1765425150000,"serverTime":1765425030000,"scanner":{"uid":123456,"name":"Alice","platform":"android","deviceName":"Pixel 9"}}"#
                return (Data(json.utf8), resp)
            }
        }

        let keySession = QrLoginKeySession()
        let created = try await api.create(
            deviceName: "iPhone",
            appVersion: "1.0",
            targetPublicKey: keySession.publicKeyBase64Url
        )
        XCTAssertEqual(created.pinCode, "12345678")
        XCTAssertEqual(recorder.requests.count, 1)

        // Verify X-Shaft-Sign HMAC matches body
        let firstReq = recorder.requests[0]
        let body = try XCTUnwrap(firstReq.httpBody)
        let expectedSig = HMAC<SHA256>.authenticationCode(for: body, using: SymmetricKey(data: Data(secret.utf8)))
            .map { String(format: "%02x", $0) }
            .joined()
        XCTAssertEqual(firstReq.value(forHTTPHeaderField: "X-Shaft-Sign"), expectedSig)

        let poll = try await api.poll(sessionId: created.sessionId, pollSecret: created.pollSecret)
        XCTAssertEqual(poll.status, "scanned")
        XCTAssertEqual(poll.scanner?.uid, 123456)
        XCTAssertEqual(poll.scanner?.deviceName, "Pixel 9")
    }

    func testQrCodeDecodeAndScannerEncryptRoundTrip() throws {
        let target = QrLoginKeySession()
        let sessionId = "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdef"
        let qrText = target.qrCodeString(sessionId: sessionId)

        let parsed = try XCTUnwrap(QrLoginCode.decode(qrText))
        XCTAssertEqual(parsed.sessionId, sessionId)
        XCTAssertTrue(
            QrLoginCode.verifyTargetPublicKeyHash(
                targetPublicKeyBase64Url: target.publicKeyBase64Url,
                expectedHash: parsed.targetKeyHash
            )
        )
        XCTAssertNil(QrLoginCode.decode("https://pixshaft.com"))
        XCTAssertNil(QrLoginCode.decode("shaft-qr-login:1/short/abc"))
        XCTAssertEqual(QrLoginCode.normalizePinCode("1234 5678"), "12345678")
        XCTAssertEqual(QrLoginCode.normalizePinCode("0012-9988"), "00129988")
        XCTAssertNil(QrLoginCode.normalizePinCode("1234567"))
        XCTAssertNil(QrLoginCode.normalizePinCode("1234abcd"))

        let payload = QrLoginPayload(
            v: 1,
            account: PortablePixivAccount(
                PixivOAuthResponse(
                    accessToken: "ios_at",
                    refreshToken: "ios_rt",
                    expiresIn: 3600,
                    tokenType: "bearer",
                    scope: "",
                    user: .init(id: 777888, name: "Bob", account: "bob_px", isPremium: false, xRestrict: 0, mailAddress: nil),
                    issuedAt: Date(timeIntervalSince1970: 1_765_425_000)
                )
            ),
            autoCloudSync: true,
            cloudSyncPending: false,
            sourcePlatform: "ios",
            sourceDeviceName: "iPhone · iOS 26.0"
        )
        let encrypted = try QrLoginKeySession.encryptPayload(
            sessionId: sessionId,
            targetPublicKeyBase64Url: target.publicKeyBase64Url,
            payload: payload
        )
        let decrypted = try target.decryptPayload(sessionId: sessionId, blob: encrypted)
        XCTAssertEqual(decrypted.sourcePlatform, "ios")
        let session = try decrypted.account.session(expectedUID: 777888)
        XCTAssertEqual(session.accessToken, "ios_at")
        XCTAssertEqual(session.refreshToken, "ios_rt")
    }

    func testAwaitTaskWithTimeoutReturnsImmediatelyWithoutCancellingSlowTask() async {
        let slowTask = Task<Int, Never> {
            try? await Task.sleep(for: .seconds(5))
            return 42
        }
        let start = ContinuousClock.now
        let result = await CloudSyncManager.awaitTaskWithTimeout(slowTask, timeoutSeconds: 0.05)
        let elapsed = ContinuousClock.now - start
        XCTAssertNil(result)
        XCTAssertLessThan(elapsed, .seconds(1))
        XCTAssertFalse(slowTask.isCancelled)
        slowTask.cancel()

        let fastTask = Task<Int, Never> { 99 }
        let fastResult = await CloudSyncManager.awaitTaskWithTimeout(fastTask, timeoutSeconds: 1.0)
        XCTAssertEqual(fastResult, 99)
    }

    func testQrLoginApiPreservesNetworkErrorWhenTokenBootstrapOffline() async {
        let api = QrLoginAPI(
            baseURL: URL(string: "https://example.test")!,
            hmacSecret: "secret",
            send: { _ in throw URLError(.notConnectedToInternet) },
            tokenProvider: { _, _ in throw URLError(.notConnectedToInternet) },
            currentUidProvider: { 12345 }
        )
        do {
            _ = try await api.scan(uid: 12345, pinCode: "12345678", accountName: "Alice", deviceName: "iPhone")
            XCTFail("Expected URLError")
        } catch let urlError as URLError {
            XCTAssertEqual(urlError.code, .notConnectedToInternet)
        } catch {
            XCTFail("Unexpected error type: \(error)")
        }
    }
}
