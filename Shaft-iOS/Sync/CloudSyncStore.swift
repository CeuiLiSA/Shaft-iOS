import Foundation

/// Atomic JSON-backed persistence for Cloud Sync V2 metadata, per-collection cursors,
/// record hashes, and coalescing outbox (mirrors `NovelReaderLocalStore` / `ComicReaderLocalStore`).
actor FileCloudSyncStore: SyncStateStore {
    private struct Snapshot: Codable {
        var ownerUid: Int64?
        var deviceId: String?
        var accounts: [String: SyncAccountState] = [:]
        var collectionStates: [String: SyncCollectionState] = [:]
        var recordStates: [String: SyncRecordState] = [:]
        var outbox: [String: SyncOutboxItem] = [:]
    }

    private let fileURL: URL?
    private var snapshot: Snapshot

    init(fileURL: URL? = FileCloudSyncStore.defaultURL) {
        self.fileURL = fileURL
        if let fileURL, let data = try? Data(contentsOf: fileURL),
           let decoded = try? JSONDecoder().decode(Snapshot.self, from: data) {
            self.snapshot = decoded
        } else {
            self.snapshot = Snapshot()
        }
    }

    static var defaultURL: URL {
        let dir = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir.appendingPathComponent("cloud_sync_v2_state.json")
    }

    private func persist() {
        guard let fileURL else { return }
        if let data = try? JSONEncoder().encode(snapshot) {
            try? data.write(to: fileURL, options: .atomic)
        }
    }

    private func colKey(_ uid: Int64, _ collection: String) -> String {
        "\(uid)|\(collection)"
    }

    private func recKey(_ uid: Int64, _ collection: String, _ entityKey: String) -> String {
        "\(uid)|\(collection)|\(entityKey)"
    }

    func getOwnerUid() -> Int64? {
        snapshot.ownerUid.flatMap { $0 > 0 ? $0 : nil }
    }

    func setOwnerUid(_ uid: Int64?) {
        snapshot.ownerUid = uid.flatMap { $0 > 0 ? $0 : nil }
        persist()
    }

    func getOrCreateDeviceId() -> String {
        if let existing = snapshot.deviceId, !existing.isEmpty {
            return existing
        }
        let generated = "ios_\(UUID().uuidString.lowercased())"
        snapshot.deviceId = generated
        persist()
        return generated
    }

    func getAccountState(uid: Int64) -> SyncAccountState? {
        snapshot.accounts[String(uid)]
    }

    func upsertAccountState(_ state: SyncAccountState) {
        snapshot.accounts[String(state.uid)] = state
        persist()
    }

    func getCollectionStates(uid: Int64, collections: Set<String>) -> [SyncCollectionState] {
        collections.compactMap { snapshot.collectionStates[colKey(uid, $0)] }
    }

    func upsertCollectionStates(_ states: [SyncCollectionState]) {
        guard !states.isEmpty else { return }
        for state in states {
            snapshot.collectionStates[colKey(state.uid, state.collection)] = state
        }
        persist()
    }

    func getRecordState(uid: Int64, collection: String, entityKey: String) -> SyncRecordState? {
        snapshot.recordStates[recKey(uid, collection, entityKey)]
    }

    func getRecordStates(uid: Int64, collections: Set<String>) -> [SyncRecordState] {
        snapshot.recordStates.values.filter { $0.uid == uid && collections.contains($0.collection) }
    }

    func upsertRecordStates(_ states: [SyncRecordState]) {
        guard !states.isEmpty else { return }
        for state in states {
            snapshot.recordStates[recKey(state.uid, state.collection, state.entityKey)] = state
        }
        persist()
    }

    func deleteRecordStates(uid: Int64, collections: Set<String>) {
        guard !collections.isEmpty else { return }
        let toRemove = snapshot.recordStates.filter { $0.value.uid == uid && collections.contains($0.value.collection) }.keys
        for k in toRemove { snapshot.recordStates.removeValue(forKey: k) }
        persist()
    }

    func upsertOutbox(_ item: SyncOutboxItem) {
        snapshot.outbox[recKey(item.uid, item.collection, item.entityKey)] = item
        persist()
    }

    func upsertOutboxBatch(_ items: [SyncOutboxItem]) {
        guard !items.isEmpty else { return }
        for item in items {
            snapshot.outbox[recKey(item.uid, item.collection, item.entityKey)] = item
        }
        persist()
    }

    func getOutboxItem(uid: Int64, collection: String, entityKey: String) -> SyncOutboxItem? {
        snapshot.outbox[recKey(uid, collection, entityKey)]
    }

    func getPendingOutbox(uid: Int64, collections: Set<String>, nowMs: Int64, limit: Int) -> [SyncOutboxItem] {
        snapshot.outbox.values
            .filter { $0.uid == uid && collections.contains($0.collection) && $0.nextRetryAt <= nowMs }
            .sorted { $0.enqueuedAt < $1.enqueuedAt }
            .prefix(max(0, limit))
            .map { $0 }
    }

    func getAllOutboxKeys(uid: Int64, collection: String) -> Set<String> {
        Set(snapshot.outbox.values.filter { $0.uid == uid && $0.collection == collection }.map(\.entityKey))
    }

    func countOutbox(uid: Int64, collections: Set<String>?) -> Int {
        snapshot.outbox.values.reduce(into: 0) { count, item in
            guard item.uid == uid else { return }
            if let collections, !collections.contains(item.collection) { return }
            count += 1
        }
    }

    func deleteOutbox(uid: Int64, collection: String, entityKey: String) {
        snapshot.outbox.removeValue(forKey: recKey(uid, collection, entityKey))
        persist()
    }

    func updateOutboxRetry(uid: Int64, collection: String, entityKey: String, attempts: Int, nextRetryAt: Int64) {
        let key = recKey(uid, collection, entityKey)
        guard var item = snapshot.outbox[key] else { return }
        item.attempts = attempts
        item.nextRetryAt = nextRetryAt
        snapshot.outbox[key] = item
        persist()
    }

    func clearAccount(uid: Int64) {
        snapshot.accounts.removeValue(forKey: String(uid))
        for k in snapshot.collectionStates.filter({ $0.value.uid == uid }).keys {
            snapshot.collectionStates.removeValue(forKey: k)
        }
        for k in snapshot.recordStates.filter({ $0.value.uid == uid }).keys {
            snapshot.recordStates.removeValue(forKey: k)
        }
        for k in snapshot.outbox.filter({ $0.value.uid == uid }).keys {
            snapshot.outbox.removeValue(forKey: k)
        }
        persist()
    }
}
