import XCTest
@testable import Shaft_iOS

final class CloudSyncV2Tests: XCTestCase {

    // MARK: - Canonical JSON & Hashing

    func testCanonicalJSONSortsKeysAndStripsNulls() {
        let ios = #"{"z": 1, "a": {"d": true, "b": "hi", "n": null}, "empty": null}"#
        let android = #"{"a":{"b":"hi","d":true},"z":1}"#
        XCTAssertEqual(SyncJSONValue.canonicalizeJSON(ios), android)
        XCTAssertEqual(
            SyncHasher.hashRecord(deleted: false, canonicalPayloadJSON: SyncJSONValue.canonicalizeJSON(ios)),
            SyncHasher.hashRecord(deleted: false, canonicalPayloadJSON: android)
        )
    }

    // MARK: - Engine Tests

    func testBootstrapMergesRemoteAndPushesLocalOnly() async {
        let store = FileCloudSyncStore(fileURL: nil)
        let adapter = FakeSyncAdapter(collection: SyncCollectionID.mutes.rawValue)
        await adapter.seedLocal(
            SyncRecord(collection: "mutes", entityKey: "tag:ios_only", deleted: false, updatedAt: 1_000, payloadJSON: #"{"name":"ios_only"}"#)
        )
        let transport = FakeSyncTransport()
        await transport.putRemote(
            SyncRecord(collection: "mutes", entityKey: "tag:from_android", deleted: false, rev: 1, seq: 1, updatedAt: 900, payloadJSON: #"{"name":"from_android"}"#)
        )
        let engine = CloudSyncEngine(store: store, transport: transport, adapters: [adapter], clock: { 2_000 })

        let state = await engine.syncNow(uid: 1001, enabledCollections: ["mutes"])
        guard case .synced(let uid, _, let pending) = state else {
            return XCTFail("Expected synced state, got \(state)")
        }
        XCTAssertEqual(uid, 1001)
        XCTAssertEqual(pending, 0)
        let localKeys = await adapter.localKeys()
        XCTAssertEqual(localKeys, ["tag:ios_only", "tag:from_android"])
        let remoteKeys = await transport.activeKeys(collection: "mutes")
        XCTAssertEqual(remoteKeys, ["tag:ios_only", "tag:from_android"])
    }

    func testEnablingSecondCollectionLaterBootstrapsHistoricalRecordsBeforeOtherCursor() async {
        let store = FileCloudSyncStore(fileURL: nil)
        let mutes = FakeSyncAdapter(collection: "mutes")
        let pinned = FakeSyncAdapter(collection: "pinned")
        let transport = FakeSyncTransport()
        await transport.putRemote(
            SyncRecord(collection: "pinned", entityKey: "user:42", deleted: false, rev: 1, seq: 10, updatedAt: 1_000, payloadJSON: #"{"kind":"user","userId":42}"#)
        )
        await transport.putRemote(
            SyncRecord(collection: "mutes", entityKey: "tag:spam", deleted: false, rev: 1, seq: 50, updatedAt: 2_000, payloadJSON: #"{"kind":"tag","name":"spam"}"#)
        )
        let engine = CloudSyncEngine(store: store, transport: transport, adapters: [mutes, pinned], clock: { 3_000 })

        _ = await engine.syncNow(uid: 1001, enabledCollections: ["mutes"])
        let mutesAfter1 = await mutes.localKeys()
        let pinnedAfter1 = await pinned.localKeys()
        XCTAssertEqual(mutesAfter1, ["tag:spam"])
        XCTAssertTrue(pinnedAfter1.isEmpty)

        // Enabling `pinned` later must pull seq 10 even though `mutes` is already at cursor 50.
        _ = await engine.syncNow(uid: 1001, enabledCollections: ["mutes", "pinned"])
        let pinnedAfter2 = await pinned.localKeys()
        XCTAssertEqual(pinnedAfter2, ["user:42"])
    }

    func testOfflineLocalEditCapturedBeforeFetchMetaFailureAndSurvivesResetRequired() async {
        let store = FileCloudSyncStore(fileURL: nil)
        let watchLater = FakeSyncAdapter(collection: "watch_later")
        let transport = FakeSyncTransport()
        await transport.putRemote(
            SyncRecord(collection: "watch_later", entityKey: "illust:1", deleted: false, rev: 1, seq: 1, updatedAt: 1_000, payloadJSON: #"{"kind":"illust","workId":1}"#)
        )
        let engine = CloudSyncEngine(store: store, transport: transport, adapters: [watchLater], clock: { 5_000 })
        _ = await engine.syncNow(uid: 55, enabledCollections: ["watch_later"])

        // Offline local edit (out-of-band, no direct enqueueLocalUpsert).
        await watchLater.seedLocal(
            SyncRecord(collection: "watch_later", entityKey: "illust:offline", deleted: false, updatedAt: 5_000, payloadJSON: #"{"kind":"illust","workId":99}"#)
        )
        await transport.setNextMetaError(URLError(.notConnectedToInternet))

        let err = await engine.syncNow(uid: 55, enabledCollections: ["watch_later"])
        guard case .error(_, _, _, let pending) = err else {
            return XCTFail("Expected error state, got \(err)")
        }
        XCTAssertEqual(pending, 1)

        // Back online with server resetRequired.
        await transport.setNextMetaError(nil)
        await transport.rotateAndReplaceRemote(
            newGeneration: "gen_2",
            record: SyncRecord(collection: "watch_later", entityKey: "illust:remote", deleted: false, rev: 1, seq: 10, updatedAt: 4_000, payloadJSON: #"{"kind":"illust","workId":10}"#)
        )

        let recovered = await engine.syncNow(uid: 55, enabledCollections: ["watch_later"])
        guard case .synced = recovered else {
            return XCTFail("Expected synced state, got \(recovered)")
        }
        let localKeys = await watchLater.localKeys()
        let remoteKeys = await transport.activeKeys(collection: "watch_later")
        XCTAssertEqual(localKeys, ["illust:offline", "illust:remote"])
        XCTAssertEqual(remoteKeys, ["illust:offline", "illust:remote"])
    }

    func testUnsupportedEntityKeysAreNeverDeletedOnLocalDiff() async {
        let store = FileCloudSyncStore(fileURL: nil)
        let adapter = FakeSyncAdapter(collection: "mutes", supportedPrefixes: ["tag:"])
        let transport = FakeSyncTransport()
        // Android pushed a regex mute rule that iOS does not store locally.
        await transport.putRemote(
            SyncRecord(collection: "mutes", entityKey: "regex:^spam.*", deleted: false, rev: 1, seq: 1, updatedAt: 1_000, payloadJSON: #"{"kind":"tag","name":"^spam.*","regex":true}"#)
        )
        let engine = CloudSyncEngine(store: store, transport: transport, adapters: [adapter], clock: { 2_000 })

        _ = await engine.syncNow(uid: 77, enabledCollections: ["mutes"])
        // Next sync must NOT emit a tombstone deleting regex:^spam.* from cloud!
        _ = await engine.syncNow(uid: 77, enabledCollections: ["mutes"])
        let pushCalls = await transport.getPushCalls()
        let remoteKeys = await transport.activeKeys(collection: "mutes")
        XCTAssertEqual(pushCalls, 0)
        XCTAssertEqual(remoteKeys, ["regex:^spam.*"])
    }

    func testAccountMismatchProtectsOwnerUntilExplicitlyRebound() async {
        let store = FileCloudSyncStore(fileURL: nil)
        let adapter = FakeSyncAdapter(collection: "mutes")
        let transport = FakeSyncTransport()
        let engine = CloudSyncEngine(store: store, transport: transport, adapters: [adapter])

        _ = await engine.syncNow(uid: 100, enabledCollections: ["mutes"])
        let mismatch = await engine.syncNow(uid: 200, enabledCollections: ["mutes"])
        guard case .accountMismatch(let owner, let current, _) = mismatch else {
            return XCTFail("Expected accountMismatch, got \(mismatch)")
        }
        XCTAssertEqual(owner, 100)
        XCTAssertEqual(current, 200)

        await engine.bindOwner(uid: 200, clearPreviousAccount: true)
        let synced = await engine.syncNow(uid: 200, enabledCollections: ["mutes"])
        guard case .synced = synced else {
            return XCTFail("Expected synced after bindOwner, got \(synced)")
        }
    }

    // MARK: - HTTP Transport Tests

    func testTransportAttachesBearerRefreshes401AndOmitsUnknownMutationStatus() async throws {
        let calls = LockedCounter()
        let transport = CloudSyncTransport(
            baseURL: URL(string: "https://pixshaft.com")!,
            send: { req in
                let step = calls.increment()
                let url = req.url!
                if url.path == "/v2/sync/changes" && step == 1 {
                    XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer stale_tok")
                    XCTAssertEqual(req.value(forHTTPHeaderField: "X-Pixshaft-Auth-Version"), "2")
                    let resp = HTTPURLResponse(url: url, statusCode: 401, httpVersion: nil, headerFields: nil)!
                    return (Data(#"{"error":"access_token_expired"}"#.utf8), resp)
                }
                if url.path == "/v2/sync/changes" && step == 2 {
                    XCTAssertEqual(req.value(forHTTPHeaderField: "Authorization"), "Bearer fresh_tok")
                    let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    let body = #"{"generation":"gen_1","fromSeq":0,"throughSeq":2,"hasMore":false,"resetRequired":false,"items":[]}"#
                    return (Data(body.utf8), resp)
                }
                if url.path == "/v2/sync/mutations" {
                    let resp = HTTPURLResponse(url: url, statusCode: 200, httpVersion: nil, headerFields: nil)!
                    let body = """
                    {
                      "generation": "gen_1",
                      "throughSeq": 3,
                      "results": [
                        {"opId":"op_unknown","collection":"mutes","entityKey":"tag:keep","status":"future_deferred","rev":0,"seq":0},
                        {"opId":"op_invalid","collection":"mutes","entityKey":"tag:bad","status":"invalid","rev":0,"seq":0}
                      ]
                    }
                    """
                    return (Data(body.utf8), resp)
                }
                XCTFail("Unexpected request \(url)")
                return (Data(), HTTPURLResponse(url: url, statusCode: 500, httpVersion: nil, headerFields: nil)!)
            },
            tokenProvider: { _, rejected in
                rejected == nil ? "stale_tok" : "fresh_tok"
            },
            currentUidProvider: { 1001 }
        )

        let page = try await transport.fetchChanges(uid: 1001, collections: ["mutes"], afterSeq: 0, limit: 200, generation: nil)
        XCTAssertEqual(page.throughSeq, 2)

        let pushed = try await transport.pushMutations(uid: 1001, deviceId: "ios_test", clientTimeMs: 1_000, mutations: [])
        XCTAssertEqual(pushed.results.count, 1)
        XCTAssertEqual(pushed.results.first?.entityKey, "tag:bad")
        XCTAssertEqual(pushed.results.first?.status, .invalid)
    }

    func testTransportAbortsWithCancellationWhenAccountSwitchesMidFlight() async {
        let activeUid = LockedValue<Int64>(1001)
        let transport = CloudSyncTransport(
            baseURL: URL(string: "https://pixshaft.com")!,
            send: { req in
                // Simulate user switching from 1001 -> 2002 while HTTP request is in flight.
                activeUid.set(2002)
                let resp = HTTPURLResponse(url: req.url!, statusCode: 200, httpVersion: nil, headerFields: nil)!
                let body = #"{"enabled":true,"generation":"gen_1","collections":{}}"#
                return (Data(body.utf8), resp)
            },
            tokenProvider: { _, _ in "tok_1001" },
            currentUidProvider: { activeUid.get() }
        )

        do {
            _ = try await transport.fetchMeta(uid: 1001)
            XCTFail("Expected CancellationError when account switched mid-flight")
        } catch is CancellationError {
            // Expected
        } catch {
            XCTFail("Unexpected error: \(error)")
        }
    }

    func testConcurrentSyncNowSerializesInsteadOfDroppingSecondCall() async {
        let store = FileCloudSyncStore(fileURL: nil)
        let mutes = FakeSyncAdapter(collection: "mutes")
        let pinned = FakeSyncAdapter(collection: "pinned")
        let transport = FakeSyncTransport()
        await transport.putRemote(
            SyncRecord(collection: "mutes", entityKey: "tag:a", deleted: false, rev: 1, seq: 1, updatedAt: 1_000, payloadJSON: #"{"kind":"tag","name":"a"}"#)
        )
        await transport.putRemote(
            SyncRecord(collection: "pinned", entityKey: "user:99", deleted: false, rev: 1, seq: 2, updatedAt: 1_000, payloadJSON: #"{"kind":"user","userId":99}"#)
        )
        await transport.pauseNextMetaFetch()

        let engine = CloudSyncEngine(store: store, transport: transport, adapters: [mutes, pinned], clock: { 2_000 })

        let first = Task { await engine.syncNow(uid: 1001, enabledCollections: ["mutes"]) }
        await transport.waitUntilMetaFetchEntered()

        // Start a second sync (now including `pinned`) while the first is still awaiting network.
        let second = Task { await engine.syncNow(uid: 1001, enabledCollections: ["mutes", "pinned"]) }
        try? await Task.sleep(for: .milliseconds(40))
        await transport.resumeMetaFetch()

        let state1 = await first.value
        let state2 = await second.value
        guard case .synced = state1, case .synced = state2 else {
            return XCTFail("Expected both serialized syncs to finish synced, got \(state1) and \(state2)")
        }
        let mutesKeys = await mutes.localKeys()
        let pinnedKeys = await pinned.localKeys()
        XCTAssertEqual(mutesKeys, ["tag:a"])
        XCTAssertEqual(pinnedKeys, ["user:99"])
    }

    @MainActor
    func testApplyingRemoteSynchronouslySuppressesLocalChangeCallback() async {
        let store = FileCloudSyncStore(fileURL: nil)
        let transport = FakeSyncTransport()
        await transport.putRemote(
            SyncRecord(collection: "mutes", entityKey: "tag:remote", deleted: false, rev: 1, seq: 1, updatedAt: 1_000, payloadJSON: #"{"kind":"tag","name":"remote"}"#)
        )

        var depth = 0
        var observedSuppressedDuringApply = false

        let probeAdapter = MainActorProbeAdapter(collection: "mutes") {
            observedSuppressedDuringApply = (depth > 0)
        }
        let engine = CloudSyncEngine(
            store: store,
            transport: transport,
            adapters: [probeAdapter],
            onApplyingRemoteChanged: { applying in
                depth += applying ? 1 : -1
            }
        )

        let state = await engine.syncNow(uid: 3001, enabledCollections: ["mutes"])
        guard case .synced = state else {
            return XCTFail("Expected synced, got \(state)")
        }
        XCTAssertTrue(observedSuppressedDuringApply, "Local notifications must be suppressed synchronously on MainActor while applyRemote executes")
        XCTAssertEqual(depth, 0, "Suppression depth must balance back to 0 after applyRemote completes")
    }

    @MainActor
    func testRichAndroidMuteAndPausedTagDoNotPingPongOrEmitDeleteTombstone() async {
        let suiteName = "cloud_sync_v2_test_\(UUID().uuidString)"
        let testDefaults = UserDefaults(suiteName: suiteName)!
        defer { testDefaults.removePersistentDomain(forName: suiteName) }

        let muteStore = MuteStore.shared
        let testUserID: Int64 = 999_888_771
        let pausedTag = "CloudSyncV2PausedTag_\(UUID().uuidString.prefix(6))"
        let wasUserMuted = muteStore.isUserMuted(testUserID)
        defer {
            muteStore.setUserMuted(testUserID, wasUserMuted)
            muteStore.removeSyncTag(normalizedLowercase: pausedTag.lowercased())
        }
        muteStore.setUserMuted(testUserID, false)
        muteStore.removeSyncTag(normalizedLowercase: pausedTag.lowercased())

        let adapter = MutesSyncAdapter(muteStore: muteStore, settingsStore: .shared, defaults: testDefaults)
        let store = FileCloudSyncStore(fileURL: nil)
        let transport = FakeSyncTransport()
        let richUserPayload = #"{"account":"artist_acc","avatarUrl":"https://example.com/a.jpg","createdAt":1700000000,"kind":"user","name":"Artist","userId":999888771}"#
        let pausedTagPayload = #"{"createdAt":1700000001,"effective":false,"kind":"tag","name":"\#(pausedTag)","regex":false,"translatedName":"暂停标签"}"#

        await transport.putRemote(
            SyncRecord(collection: "mutes", entityKey: "user:\(testUserID)", deleted: false, rev: 1, seq: 1, updatedAt: 1_000, payloadJSON: richUserPayload)
        )
        await transport.putRemote(
            SyncRecord(collection: "mutes", entityKey: "tag:\(pausedTag.lowercased())", deleted: false, rev: 1, seq: 2, updatedAt: 1_000, payloadJSON: pausedTagPayload)
        )

        let engine = CloudSyncEngine(store: store, transport: transport, adapters: [adapter], clock: { 5_000 })

        // Sync #1 (bootstrap)
        _ = await engine.syncNow(uid: 4001, enabledCollections: ["mutes"])
        XCTAssertTrue(muteStore.isUserMuted(testUserID))
        XCTAssertFalse(muteStore.isTagMuted(pausedTag), "Paused Android tag (effective=false) must not actively mute on iOS")

        let pushCallsAfterBootstrap = await transport.getPushCalls()

        // Sync #2 (already bootstrapped: must NOT overwrite rich Android user or delete paused Android tag)
        _ = await engine.syncNow(uid: 4001, enabledCollections: ["mutes"])
        let pushCallsAfterSecond = await transport.getPushCalls()
        XCTAssertEqual(pushCallsAfterSecond, pushCallsAfterBootstrap, "Thinner iOS store must not ping-pong or overwrite Android metadata")

        let remoteUserPayload = await transport.payload(collection: "mutes", entityKey: "user:\(testUserID)")
        XCTAssertEqual(remoteUserPayload, richUserPayload, "Rich Android muted user payload must remain intact on server")

        let remoteActiveKeys = await transport.activeKeys(collection: "mutes")
        XCTAssertTrue(remoteActiveKeys.contains("tag:\(pausedTag.lowercased())"), "Paused Android mute tag must NOT be deleted from server")

        // If user explicitly mutes that tag on iOS, next sync resumes it (effective=true).
        muteStore.applySyncTag(pausedTag)
        _ = await engine.syncNow(uid: 4001, enabledCollections: ["mutes"])
        let resumedPayload = await transport.payload(collection: "mutes", entityKey: "tag:\(pausedTag.lowercased())")
        XCTAssertEqual(SyncJSONValue.parse(resumedPayload)?.objectValue?["effective"]?.boolValue, true)
    }

    @MainActor
    func testDiffCanonicalProjectionsPreventCrossPlatformPingPongWhilePreservingRealEdits() {
        let watchLater = WatchLaterSyncAdapter()
        let androidWL = #"{"addedAt":1700000000,"authorId":12,"authorName":"A","kind":"illust","pageCount":3,"thumbUrl":"https://x","title":"T","workId":555}"#
        let iosWL = #"{"kind":"illust","title":"T","workId":555}"#
        XCTAssertEqual(watchLater.diffCanonicalPayload(androidWL), watchLater.diffCanonicalPayload(iosWL))

        let pinned = PinnedSyncAdapter()
        let androidPin = #"{"account":"acc","avatarUrl":"https://a","kind":"user","name":"N","pinnedAt":1700000000,"userId":88}"#
        let iosPin = #"{"kind":"user","userId":88}"#
        XCTAssertEqual(pinned.diffCanonicalPayload(androidPin), pinned.diffCanonicalPayload(iosPin))

        let progress = ReadingProgressSyncAdapter()
        let androidProg = #"{"charIndex":1200,"completed":false,"kind":"novel","lastReadTime":1700000001,"novelId":77}"#
        let iosProg = #"{"charIndex":1200,"completed":false,"kind":"novel","lastReadTime":1700009999,"novelId":77,"scrollPercent":-1}"#
        let iosProgEdited = #"{"charIndex":2400,"completed":false,"kind":"novel","lastReadTime":1700009999,"novelId":77,"scrollPercent":-1}"#
        XCTAssertEqual(progress.diffCanonicalPayload(androidProg), progress.diffCanonicalPayload(iosProg))
        XCTAssertNotEqual(progress.diffCanonicalPayload(androidProg), progress.diffCanonicalPayload(iosProgEdited))

        let marks = ReadingMarksSyncAdapter()
        let androidBm = #"{"charIndex":300,"createdTime":1700000000,"kind":"novel_bookmark","note":"android note","novelId":77,"preview":"hello"}"#
        let iosBm = #"{"charIndex":300,"createdTime":1700005000,"kind":"novel_bookmark","novelId":77,"preview":"hello"}"#
        XCTAssertEqual(marks.diffCanonicalPayload(androidBm), marks.diffCanonicalPayload(iosBm))

        let androidNote = #"{"charEnd":20,"charStart":10,"color":-256,"createdTime":1700000000,"excerpt":"abc","kind":"novel_note","note":"v1","novelId":77,"updatedTime":1700000001}"#
        let iosNoteSame = #"{"charEnd":20,"charStart":10,"color":-256,"createdTime":1700000000,"excerpt":"xyz","kind":"novel_note","note":"v1","novelId":77,"updatedTime":1700009999}"#
        let iosNoteEdited = #"{"charEnd":20,"charStart":10,"color":-256,"createdTime":1700000000,"excerpt":"abc","kind":"novel_note","note":"v2","novelId":77,"updatedTime":1700009999}"#
        XCTAssertEqual(marks.diffCanonicalPayload(androidNote), marks.diffCanonicalPayload(iosNoteSame))
        XCTAssertNotEqual(marks.diffCanonicalPayload(androidNote), marks.diffCanonicalPayload(iosNoteEdited))
    }

    // MARK: - Adapter Tests

    @MainActor
    func testNovelProgressRemoteApplyClearsStalePagesAndUnionsCompleted() async {
        let store = ReaderProgressStore.shared
        let testNovelID: Int64 = 999_888_777
        defer { store.clear(novelId: testNovelID) }

        store.save(
            novelId: testNovelID,
            progress: .init(charIndex: 500, pageIndex: 1, totalPages: 20, scrollPercent: nil, lastReadTime: 1_000, completed: false)
        )
        XCTAssertEqual(store.readingPercent(novelId: testNovelID, textLength: 5_000), 10)

        await store.applyRemoteProgress(
            novelId: testNovelID,
            charIndex: 4_500,
            scrollPercent: 90,
            lastReadTime: 5_000,
            completed: true
        )
        let loaded = store.load(novelId: testNovelID)
        XCTAssertEqual(loaded?.charIndex, 4_500)
        XCTAssertEqual(loaded?.pageIndex, 0)
        XCTAssertEqual(loaded?.totalPages, 0)
        XCTAssertEqual(loaded?.completed, true)
        XCTAssertEqual(store.readingPercent(novelId: testNovelID, textLength: 5_000), 90)
    }
}

// MARK: - Test Doubles

private final class LockedCounter: @unchecked Sendable {
    private let lock = NSLock()
    private var value = 0
    func increment() -> Int {
        lock.lock()
        defer { lock.unlock() }
        value += 1
        return value
    }
}

private final class LockedValue<T>: @unchecked Sendable {
    private let lock = NSLock()
    private var value: T
    init(_ initial: T) { self.value = initial }
    func get() -> T {
        lock.lock()
        defer { lock.unlock() }
        return value
    }
    func set(_ next: T) {
        lock.lock()
        defer { lock.unlock() }
        value = next
    }
}

@MainActor
private final class MainActorProbeAdapter: SyncCollectionAdapter {
    nonisolated let collection: String
    private let onApply: @MainActor () -> Void

    init(collection: String, onApply: @escaping @MainActor () -> Void) {
        self.collection = collection
        self.onApply = onApply
    }

    func readAllLocal() async -> [SyncRecord] { [] }
    func applyRemote(_ records: [SyncRecord]) async { onApply() }
    func reconcileReset(activeRemote: [SyncRecord], preservedOutboxKeys: Set<String>) async { onApply() }
}

private actor FakeSyncAdapter: SyncCollectionAdapter {
    nonisolated let collection: String
    nonisolated let supportedPrefixes: [String]?
    private var local: [String: SyncRecord] = [:]

    init(collection: String, supportedPrefixes: [String]? = nil) {
        self.collection = collection
        self.supportedPrefixes = supportedPrefixes
    }

    nonisolated func supportsEntityKey(_ entityKey: String) -> Bool {
        guard let supportedPrefixes else { return true }
        return supportedPrefixes.contains { entityKey.hasPrefix($0) }
    }

    func seedLocal(_ record: SyncRecord) {
        local[record.entityKey] = record
    }

    func localKeys() -> Set<String> {
        Set(local.keys)
    }

    func readAllLocal() async -> [SyncRecord] {
        Array(local.values)
    }

    func applyRemote(_ records: [SyncRecord]) async {
        for r in records {
            guard supportsEntityKey(r.entityKey) else { continue }
            if r.deleted {
                local.removeValue(forKey: r.entityKey)
            } else {
                local[r.entityKey] = r
            }
        }
    }

    func reconcileReset(activeRemote: [SyncRecord], preservedOutboxKeys: Set<String>) async {
        let remoteKeys = Set(activeRemote.map(\.entityKey))
        for k in Array(local.keys) where !remoteKeys.contains(k) && !preservedOutboxKeys.contains(k) {
            local.removeValue(forKey: k)
        }
        for r in activeRemote where !preservedOutboxKeys.contains(r.entityKey) && supportsEntityKey(r.entityKey) {
            local[r.entityKey] = r
        }
    }
}

private actor FakeSyncTransport: SyncTransport {
    private var generation = "gen_1"
    private var seqCounter: Int64 = 0
    private var items: [String: SyncRecord] = [:]
    private var nextMetaError: Error? = nil
    private var forceResetOnNextIncremental = false
    private var pushCalls = 0
    private var shouldPauseNextMeta = false
    private var metaEntered = false
    private var metaEnteredWaiter: CheckedContinuation<Void, Never>?
    private var metaResumeWaiter: CheckedContinuation<Void, Never>?

    func getPushCalls() -> Int { pushCalls }

    func pauseNextMetaFetch() {
        shouldPauseNextMeta = true
        metaEntered = false
    }

    func waitUntilMetaFetchEntered() async {
        if metaEntered { return }
        await withCheckedContinuation { cont in
            metaEnteredWaiter = cont
        }
    }

    func resumeMetaFetch() {
        metaResumeWaiter?.resume()
        metaResumeWaiter = nil
    }

    func payload(collection: String, entityKey: String) -> String? {
        items["\(collection)|\(entityKey)"]?.payloadJSON
    }

    func setNextMetaError(_ error: Error?) {
        nextMetaError = error
    }

    func putRemote(_ record: SyncRecord) {
        let seq: Int64
        if record.seq > 0 {
            seqCounter = max(seqCounter, record.seq)
            seq = record.seq
        } else {
            seqCounter += 1
            seq = seqCounter
        }
        var copy = record
        copy.seq = seq
        items["\(record.collection)|\(record.entityKey)"] = copy
    }

    func rotateAndReplaceRemote(newGeneration: String, record: SyncRecord) {
        generation = newGeneration
        items.removeAll()
        putRemote(record)
        forceResetOnNextIncremental = true
    }

    func activeKeys(collection: String) -> Set<String> {
        Set(items.values.filter { $0.collection == collection && !$0.deleted }.map(\.entityKey))
    }

    func fetchMeta(uid: Int64) async throws -> SyncMeta {
        if shouldPauseNextMeta {
            shouldPauseNextMeta = false
            metaEntered = true
            metaEnteredWaiter?.resume()
            metaEnteredWaiter = nil
            await withCheckedContinuation { cont in
                metaResumeWaiter = cont
            }
        }
        if let err = nextMetaError { throw err }
        var byCol: [String: Int64] = [:]
        for item in items.values {
            byCol[item.collection] = max(byCol[item.collection] ?? 0, item.seq)
        }
        return SyncMeta(enabled: true, generation: generation, maxBatchSize: 50, serverTime: 1_000, collections: byCol)
    }

    func fetchChanges(
        uid: Int64,
        collections: Set<String>,
        afterSeq: Int64,
        limit: Int,
        generation: String?
    ) async throws -> SyncChangesPage {
        if forceResetOnNextIncremental && afterSeq > 0 {
            forceResetOnNextIncremental = false
            return SyncChangesPage(generation: self.generation, fromSeq: afterSeq, throughSeq: afterSeq, hasMore: false, resetRequired: true)
        }
        let matching = items.values
            .filter { collections.contains($0.collection) && $0.seq > afterSeq }
            .filter { afterSeq > 0 || !$0.deleted }
            .sorted { $0.seq < $1.seq }
        let page = Array(matching.prefix(limit))
        let through = page.last?.seq ?? afterSeq
        return SyncChangesPage(
            generation: self.generation,
            fromSeq: afterSeq,
            throughSeq: through,
            hasMore: matching.count > limit,
            resetRequired: false,
            items: page
        )
    }

    func pushMutations(
        uid: Int64,
        deviceId: String,
        clientTimeMs: Int64,
        mutations: [SyncMutationInput]
    ) async throws -> SyncMutationBatchResponse {
        pushCalls += 1
        var results: [SyncMutationResult] = []
        for m in mutations {
            let k = "\(m.collection)|\(m.entityKey)"
            let nextRev = (items[k]?.rev ?? 0) + 1
            seqCounter += 1
            let nextSeq = seqCounter
            items[k] = SyncRecord(
                collection: m.collection,
                entityKey: m.entityKey,
                deleted: m.deleted,
                rev: nextRev,
                seq: nextSeq,
                updatedAt: m.clientUpdatedAt,
                payloadJSON: m.payloadJSON
            )
            results.append(
                SyncMutationResult(opId: m.opId, collection: m.collection, entityKey: m.entityKey, status: .applied, rev: nextRev, seq: nextSeq)
            )
        }
        return SyncMutationBatchResponse(generation: generation, throughSeq: seqCounter, results: results)
    }
}
