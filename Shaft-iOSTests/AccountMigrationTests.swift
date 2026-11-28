import Foundation
import XCTest
@testable import Shaft_iOS

final class AccountMigrationTests: XCTestCase {
    func testAccountSelectionSurvivesRotatingAnInactiveToken() throws {
        let store = KeychainTokenStore(service: "tests.shaft.accounts.\(UUID())")
        let first = session(uid: 31, token: "one")
        let second = session(uid: 32, token: "two")
        try store.save(first)
        try store.save(second)
        XCTAssertEqual(store.load()?.user?.id, 32)

        let rotated = session(uid: 31, token: "rotated")
        XCTAssertFalse(try store.replace(first, with: rotated))
        XCTAssertEqual(store.load(), second)
        XCTAssertEqual(try store.select(31), rotated)
        XCTAssertNil(try store.remove(31))
        XCTAssertEqual(store.savedUsers().map(\.id), [32])
        XCTAssertFalse(try store.replace(rotated, with: first))
        XCTAssertEqual(try store.select(32), second)
        XCTAssertNil(try store.remove(32))
    }

    func testAndroidTransferCodeAcceptsPaddedAndUnpaddedBase64URL() throws {
        let wire = "shaft-transfer:2/192.168.0.42/49152/__________________________________________8=/AAAAAAAAAAAAAAAAAAAAAA=="
        let code = try XCTUnwrap(DeviceTransferCode(wire))
        XCTAssertEqual(code.text, wire)
        XCTAssertEqual(code.port, 49152)
        XCTAssertEqual(code.fingerprint, Data(repeating: 255, count: 32))
        XCTAssertEqual(code.nonce, Data(repeating: 0, count: 16))
        XCTAssertEqual(DeviceTransferCode(wire.replacingOccurrences(of: "=", with: "")), code)
        XCTAssertNil(DeviceTransferCode(wire.replacingOccurrences(of: "192.168.0.42", with: "127.0.0.1")))
        XCTAssertNil(DeviceTransferCode(wire.replacingOccurrences(of: "192.168.0.42", with: "192.168.00.42")))
        XCTAssertNil(DeviceTransferCode(wire.replacingOccurrences(of: "49152", with: "0")))
        XCTAssertNil(DeviceTransferCode(wire.replacingOccurrences(of: "transfer:2", with: "transfer:1")))
    }

    func testAndroidMigrationFixtureMapsAccountsAndGeneralRecords() throws {
        let android = Data(#"""
        {
          "settings":{"cloudHistorySync":true,"lineCount":3,"themeType":"DARK_MODE"},
          "userEntityList":[
            {"userID":31,"userGson":"{\"access_token\":\"skip\",\"refresh_token\":\"skip\",\"user\":{\"id\":31}}","loginTime":1700000000000},
            {"userID":32,"userGson":"{\"access_token\":\"android\",\"refresh_token\":\"refresh\",\"user\":{\"id\":\"32\",\"name\":\"Android\",\"account\":\"sample\",\"lastTokenTime\":1700000000000}}"},
            {"userID":33,"userGson":"{\"access_token\":\"wrong\",\"refresh_token\":\"wrong\",\"user\":{\"id\":34}}"}
          ],
          "transferRecords":{"records":[
            {"id":90,"json":"{\"id\":90,\"name\":\"Author\",\"account\":\"artist\"}","entityType":2,"recordType":3,"updatedTime":1700000000000},
            {"id":66,"json":"{}","entityType":3,"recordType":5,"updatedTime":1},
            {"id":70,"json":"{\"id\":70,\"title\":\"Novel\"}","entityType":3,"recordType":8,"updatedTime":2}
          ],"synonyms":"{}"}
        }
        """#.utf8)
        let payload = try DeviceTransferBackup.prepare(ShaftBackupCodec.compressed(android), uid: 31)
        XCTAssertEqual(payload.accounts.compactMap { $0.user?.id }, [32])
        XCTAssertEqual(payload.accounts.first?.accessToken, "android")
        XCTAssertEqual(payload.accounts.first?.issuedAt.timeIntervalSince1970, 1_700_000_000)
        XCTAssertEqual(payload.backup.history.first?.title, "Author")
        XCTAssertEqual(payload.backup.mutedNovels, [66])
        XCTAssertEqual(payload.watchLaterNovels.map(\.id), [70])
        XCTAssertEqual(payload.backup.nativeSettings["ui_waterfall_columns_v1"], .integer(3))
        XCTAssertEqual(payload.backup.nativeSettings["st_themeType"], .integer(2))
        XCTAssertNil(payload.backup.nativeSettings["st_cloudHistorySync"])
    }

    func testEmailRecoveryAcceptsLegacyBackupWithoutIndexedUID() throws {
        let data = Data(#"{"uid":null,"account":{"access_token":"fixture","refresh_token":"fixture","user":{"id":"32"}}}"#.utf8)
        let restored = try JSONDecoder().decode(AccountBackupAPI.Restore.self, from: data)
        XCTAssertEqual(try restored.account.session(expectedUID: restored.uid).user?.id, 32)
        XCTAssertThrowsError(try restored.account.session(expectedUID: 31))
    }

    @MainActor func testAccountChangeIsolatesCachedInteractionsAndLateWrites() {
        let previous = InteractionStore.shared.ownerUid
        defer { InteractionStore.useAccount(previous) }
        InteractionStore.useAccount(31)
        let first = InteractionStore.shared
        first.noteNovelBookmark(id: 70, true)
        first.ingestRemoteFollowRestrict("private", id: 90)

        InteractionStore.useAccount(32)
        let second = InteractionStore.shared
        XCTAssertNil(second.novelBookmarked[70])
        XCTAssertFalse(second.isPrivateFollow(id: 90))
        first.noteNovelBookmark(id: 71, true)
        XCTAssertNil(second.novelBookmarked[71])
        XCTAssertEqual(first.novelBookmarked[71], true)
    }

    func testQueuedBookmarkDoesNotUseNewAccountsToken() async throws {
        let store = KeychainTokenStore(service: "tests.shaft.scoped-api.\(UUID())")
        try store.save(session(uid: 31, token: "one"))
        try store.save(session(uid: 32, token: "two"))
        XCTAssertEqual(try store.select(31).user?.id, 31)
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [NoNetworkProtocol.self]
        let api = PixivAPI(tokenProvider: AuthTokenProvider(store: store), session: URLSession(configuration: config),
                           expectedUID: 31)
        XCTAssertEqual(try store.select(32).user?.id, 32)
        defer {
            _ = try? store.remove(31)
            _ = try? store.remove(32)
        }

        do {
            _ = try await api.bookmarkNovel(42, restrict: "private")
            XCTFail("An old account's queued mutation should be rejected")
        } catch PixivAPI.APIError.noToken {
            XCTAssertEqual(store.load()?.user?.id, 32)
        }
    }

    func testIOSBackupUsesAndroidEnvelopeAndOnlyLANIncludesAccounts() throws {
        let token = session(uid: 32, token: "ios")
        let account = try JSONEncoder().encode(PortablePixivAccount(token))
        let wire = DeviceTransferBackup(
            backup: ShaftBackup(settings: ["lineCount": .integer(2)]),
            userEntityList: [.init(userID: 32, userGson: String(decoding: account, as: UTF8.self), loginTime: 12)],
            transferRecords: .init(records: [], synonyms: nil)
        )
        let json = try ShaftBackupCodec.decompressed(wire.compressed())
        let object = try XCTUnwrap(JSONSerialization.jsonObject(with: json) as? [String: Any])
        XCTAssertNotNil(object["settings"])
        XCTAssertNotNil(object["transferRecords"])
        XCTAssertNotNil(object["userEntityList"])
        XCTAssertEqual(try DeviceTransferBackup.prepare(wire.compressed(), uid: 31).accounts, [token])

        let regular = try ShaftBackupCodec.encode(ShaftBackupCodec.decode(json))
        let regularObject = try XCTUnwrap(JSONSerialization.jsonObject(with: regular) as? [String: Any])
        XCTAssertNil(regularObject["userEntityList"])
        XCTAssertNil(regularObject["transferRecords"])
    }

    private func session(uid: Int64, token: String) -> PixivOAuthResponse {
        .init(accessToken: token, refreshToken: "refresh-\(token)", expiresIn: 3600,
              tokenType: "bearer", scope: "", user: .init(id: uid, name: "Test", account: "fixture", isPremium: false),
              issuedAt: Date(timeIntervalSince1970: 1_700_000_000))
    }
}

private final class NoNetworkProtocol: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func startLoading() { client?.urlProtocol(self, didFailWithError: URLError(.unsupportedURL)) }
    override func stopLoading() {}
}
