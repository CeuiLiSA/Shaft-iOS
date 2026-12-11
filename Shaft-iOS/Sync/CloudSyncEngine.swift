import Foundation

/// Cross-platform Cloud Sync V2 state machine (Swift actor parity with Android `SyncEngine`).
///
/// Guarantees:
/// - Independent per-collection cursors & bootstrap flags so enabling or resuming a collection
///   never skips historical remote changes.
/// - Pre-network `reconcileLocalDiffs` for already-bootstrapped collections so offline edits
///   enter the outbox immediately and survive a future `resetRequired`.
/// - Echo suppression via `applyRemoteDepth` while applying remote changes to local stores.
/// - Multi-account protection via `ownerUid` check (`SyncState.accountMismatch`).
actor CloudSyncEngine {
    private let store: SyncStateStore
    private let transport: SyncTransport
    private let adapterMap: [String: SyncCollectionAdapter]
    private let policy: SyncPolicy
    private let clock: @Sendable () -> Int64
    private let idGenerator: @Sendable () -> String
    private let onStateChange: (@Sendable (SyncState) -> Void)?
    private let onApplyingRemoteChanged: (@MainActor @Sendable (Bool) -> Void)?

    private var applyRemoteDepth = 0
    private var syncLockHeld = false
    private var syncLockWaiters: [CheckedContinuation<Void, Never>] = []
    private var debounceTask: Task<Void, Never>?
    private var currentState: SyncState = .idle(uid: 0, lastSyncAt: 0, pendingCount: 0)

    init(
        store: SyncStateStore,
        transport: SyncTransport,
        adapters: [SyncCollectionAdapter],
        policy: SyncPolicy = SyncPolicy(),
        clock: @escaping @Sendable () -> Int64 = { Int64(Date().timeIntervalSince1970 * 1000) },
        idGenerator: @escaping @Sendable () -> String = { UUID().uuidString.lowercased() },
        onStateChange: (@Sendable (SyncState) -> Void)? = nil,
        onApplyingRemoteChanged: (@MainActor @Sendable (Bool) -> Void)? = nil
    ) {
        self.store = store
        self.transport = transport
        self.adapterMap = Dictionary(uniqueKeysWithValues: adapters.map { ($0.collection, $0) })
        self.policy = policy
        self.clock = clock
        self.idGenerator = idGenerator
        self.onStateChange = onStateChange
        self.onApplyingRemoteChanged = onApplyingRemoteChanged
    }

    var state: SyncState { currentState }
    var isApplyingRemote: Bool { applyRemoteDepth > 0 }

    func getOwnerUid() async -> Int64? {
        await store.getOwnerUid()
    }

    func getAccountState(uid: Int64) async -> SyncAccountState? {
        await store.getAccountState(uid: uid)
    }

    func pendingCount(uid: Int64, collections: Set<String>? = nil) async -> Int {
        await store.countOutbox(uid: uid, collections: collections)
    }

    func bindOwner(uid: Int64, clearPreviousAccount: Bool = false) async {
        guard uid > 0 else { return }
        await acquireSyncLock()
        defer { releaseSyncLock() }
        let previous = await store.getOwnerUid()
        if clearPreviousAccount, let previous, previous != uid {
            await store.clearAccount(uid: previous)
        }
        await store.setOwnerUid(uid)
        let account = await store.getAccountState(uid: uid)
        let pending = await store.countOutbox(uid: uid, collections: nil)
        publish(.idle(uid: uid, lastSyncAt: account?.lastSyncAt ?? 0, pendingCount: pending))
    }

    @discardableResult
    func enqueueLocalUpsert(
        uid: Int64,
        collection: String,
        entityKey: String,
        payloadJSON: String,
        updatedAt: Int64? = nil
    ) async -> Bool {
        await enqueueLocal(
            uid: uid,
            collection: collection,
            entityKey: entityKey,
            deleted: false,
            payloadJSON: payloadJSON,
            updatedAt: updatedAt ?? clock()
        )
    }

    @discardableResult
    func enqueueLocalDelete(
        uid: Int64,
        collection: String,
        entityKey: String,
        updatedAt: Int64? = nil
    ) async -> Bool {
        await enqueueLocal(
            uid: uid,
            collection: collection,
            entityKey: entityKey,
            deleted: true,
            payloadJSON: nil,
            updatedAt: updatedAt ?? clock()
        )
    }

    private func enqueueLocal(
        uid: Int64,
        collection: String,
        entityKey: String,
        deleted: Bool,
        payloadJSON: String?,
        updatedAt: Int64
    ) async -> Bool {
        guard uid > 0, !isApplyingRemote, adapterMap[collection] != nil else { return false }
        if let owner = await store.getOwnerUid(), owner != uid { return false }
        let normalizedKey = entityKey.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !normalizedKey.isEmpty else { return false }

        let canonicalPayload = deleted ? nil : canonicalize(collection: collection, payloadJSON: payloadJSON)
        let diffPayload = deleted ? nil : diffCanonical(collection: collection, payloadJSON: canonicalPayload)
        let newHash = SyncHasher.hashRecord(deleted: deleted, canonicalPayloadJSON: diffPayload)
        let known = await store.getRecordState(uid: uid, collection: collection, entityKey: normalizedKey)
        let existingOutbox = await store.getOutboxItem(uid: uid, collection: collection, entityKey: normalizedKey)

        if existingOutbox == nil, let known, known.deleted == deleted, known.localHash == newHash {
            return false
        }
        if let existingOutbox, existingOutbox.deleted == deleted,
           SyncHasher.hashRecord(
               deleted: existingOutbox.deleted,
               canonicalPayloadJSON: existingOutbox.deleted ? nil : diffCanonical(collection: collection, payloadJSON: existingOutbox.payloadJSON)
           ) == newHash {
            return false
        }

        let now = clock()
        let effectiveTime = updatedAt > 0 ? updatedAt : now
        await store.upsertOutbox(
            SyncOutboxItem(
                uid: uid,
                collection: collection,
                entityKey: normalizedKey,
                opId: idGenerator(),
                deleted: deleted,
                clientUpdatedAt: effectiveTime,
                baseRev: existingOutbox?.baseRev ?? known?.rev ?? 0,
                payloadJSON: canonicalPayload,
                enqueuedAt: now,
                attempts: 0,
                nextRetryAt: 0
            )
        )
        return true
    }

    func scheduleDebouncedSync(uid: Int64, enabledCollections: Set<String>, delayMs: Int64? = nil) {
        guard uid > 0, !enabledCollections.isEmpty else { return }
        let waitMs = delayMs ?? policy.debounceMs
        debounceTask?.cancel()
        debounceTask = Task {
            if waitMs > 0 {
                try? await Task.sleep(for: .milliseconds(waitMs))
            }
            guard !Task.isCancelled else { return }
            _ = await self.syncNow(uid: uid, enabledCollections: enabledCollections, forcePull: false)
        }
    }

    func cancelPendingScheduledSync() {
        debounceTask?.cancel()
        debounceTask = nil
    }

    @discardableResult
    func reconcileLocalDiffs(uid: Int64, enabledCollections: Set<String>) async -> Int {
        guard uid > 0 else { return 0 }
        let activeCollections = Set(enabledCollections.filter { adapterMap[$0] != nil })
        guard !activeCollections.isEmpty else { return 0 }

        let knownStates = Dictionary(
            uniqueKeysWithValues: await store.getRecordStates(uid: uid, collections: activeCollections)
                .map { ("\($0.collection)|\($0.entityKey)", $0) }
        )
        let now = clock()
        var toEnqueue: [SyncOutboxItem] = []

        for collection in activeCollections.sorted() {
            guard let adapter = adapterMap[collection] else { continue }
            let localRecords = await adapter.readAllLocal()
            var localByKey: [String: SyncRecord] = [:]
            for record in localRecords where !record.deleted {
                localByKey[record.entityKey] = record
                let known = knownStates["\(collection)|\(record.entityKey)"]
                let canonicalPayload = canonicalize(collection: collection, payloadJSON: record.payloadJSON)
                let diffPayload = diffCanonical(collection: collection, payloadJSON: canonicalPayload)
                let localHash = SyncHasher.hashRecord(deleted: false, canonicalPayloadJSON: diffPayload)
                if known == nil || known?.deleted == true || known?.localHash != localHash {
                    let existingOutbox = await store.getOutboxItem(uid: uid, collection: collection, entityKey: record.entityKey)
                    let outboxHash = existingOutbox.map {
                        SyncHasher.hashRecord(
                            deleted: $0.deleted,
                            canonicalPayloadJSON: $0.deleted ? nil : diffCanonical(collection: collection, payloadJSON: $0.payloadJSON)
                        )
                    }
                    if existingOutbox == nil || existingOutbox?.deleted == true || outboxHash != localHash {
                        toEnqueue.append(
                            SyncOutboxItem(
                                uid: uid,
                                collection: collection,
                                entityKey: record.entityKey,
                                opId: idGenerator(),
                                deleted: false,
                                clientUpdatedAt: record.updatedAt > 0 ? record.updatedAt : now,
                                baseRev: existingOutbox?.baseRev ?? known?.rev ?? 0,
                                payloadJSON: canonicalPayload,
                                enqueuedAt: now,
                                attempts: 0,
                                nextRetryAt: 0
                            )
                        )
                    }
                }
            }

            // Detect local deletions only for record keys natively managed by this platform.
            for (_, known) in knownStates where known.collection == collection && !known.deleted {
                guard adapter.supportsEntityKey(known.entityKey) else { continue }
                if localByKey[known.entityKey] == nil {
                    let existingOutbox = await store.getOutboxItem(uid: uid, collection: collection, entityKey: known.entityKey)
                    if existingOutbox == nil || existingOutbox?.deleted == false {
                        toEnqueue.append(
                            SyncOutboxItem(
                                uid: uid,
                                collection: collection,
                                entityKey: known.entityKey,
                                opId: idGenerator(),
                                deleted: true,
                                clientUpdatedAt: now,
                                baseRev: existingOutbox?.baseRev ?? known.rev,
                                payloadJSON: nil,
                                enqueuedAt: now,
                                attempts: 0,
                                nextRetryAt: 0
                            )
                        )
                    }
                }
            }
        }

        if !toEnqueue.isEmpty {
            await store.upsertOutboxBatch(toEnqueue)
        }
        return toEnqueue.count
    }

    func syncNow(uid: Int64, enabledCollections: Set<String>, forcePull: Bool = false) async -> SyncState {
        await acquireSyncLock()
        defer { releaseSyncLock() }

        if uid <= 0 {
            let idle = SyncState.idle(uid: 0, lastSyncAt: 0, pendingCount: 0)
            publish(idle)
            return idle
        }

        let activeCollections = Set(enabledCollections.filter { adapterMap[$0] != nil })
        if activeCollections.isEmpty {
            let pending = await store.countOutbox(uid: uid, collections: nil)
            let account = await store.getAccountState(uid: uid)
            let idle = SyncState.idle(uid: uid, lastSyncAt: account?.lastSyncAt ?? 0, pendingCount: pending)
            publish(idle)
            return idle
        }

        if let owner = await store.getOwnerUid() {
            if owner != uid {
                let pending = await store.countOutbox(uid: owner, collections: nil)
                let mismatch = SyncState.accountMismatch(ownerUid: owner, currentUid: uid, pendingCount: pending)
                publish(mismatch)
                return mismatch
            }
        } else {
            await store.setOwnerUid(uid)
        }

        let savedStates = Dictionary(
            uniqueKeysWithValues: await store.getCollectionStates(uid: uid, collections: activeCollections)
                .map { ($0.collection, $0) }
        )
        var collectionStates: [String: SyncCollectionState] = [:]
        for col in activeCollections {
            collectionStates[col] = savedStates[col] ?? SyncCollectionState(uid: uid, collection: col)
        }

        let toBootstrap = Set(activeCollections.filter { collectionStates[$0]?.bootstrapped != true })
        let alreadyBootstrapped = Set(activeCollections.filter { collectionStates[$0]?.bootstrapped == true })

        if !alreadyBootstrapped.isEmpty {
            await reconcileLocalDiffs(uid: uid, enabledCollections: alreadyBootstrapped)
        }

        let initialPending = await store.countOutbox(uid: uid, collections: activeCollections)
        publish(.syncing(uid: uid, phase: .checkingMeta, pendingCount: initialPending))

        do {
            let meta = try await transport.fetchMeta(uid: uid)
            if !meta.enabled {
                let pending = await store.countOutbox(uid: uid, collections: activeCollections)
                let disabled = SyncState.disabled(uid: uid, reason: "server_disabled", pendingCount: pending)
                publish(disabled)
                return disabled
            }

            let account = await store.getAccountState(uid: uid) ?? SyncAccountState(uid: uid)
            let batchSize = min(max(meta.maxBatchSize, 1), 100)

            if !toBootstrap.isEmpty {
                let bootstrapped = try await runBootstrap(uid: uid, collections: toBootstrap, meta: meta)
                for (col, st) in bootstrapped { collectionStates[col] = st }
            }

            if !alreadyBootstrapped.isEmpty {
                try await pullCollectionsGroupedByCursor(
                    uid: uid,
                    collections: alreadyBootstrapped,
                    collectionStates: &collectionStates,
                    meta: meta,
                    forcePull: forcePull
                )
            }

            let deviceId = await store.getOrCreateDeviceId()
            let maxMetaHead = meta.maxHeadSeq(for: activeCollections)
            let pushOutcome = try await drainOutbox(
                uid: uid,
                activeCollections: activeCollections,
                deviceId: deviceId,
                batchSize: batchSize,
                collectionStates: &collectionStates,
                maxMetaHead: maxMetaHead
            )

            if !pushOutcome.followUpPullCollections.isEmpty {
                try await pullCollectionsGroupedByCursor(
                    uid: uid,
                    collections: pushOutcome.followUpPullCollections,
                    collectionStates: &collectionStates,
                    meta: meta,
                    forcePull: true
                )
            }

            let finishedAt = clock()
            let activeStates = activeCollections.compactMap { collectionStates[$0] }
            let summaryCursor = activeStates.map(\.cursorSeq).max() ?? account.cursorSeq
            let summaryGen = activeStates.first(where: { !$0.generation.isEmpty })?.generation
                ?? (meta.generation.isEmpty ? account.generation : meta.generation)
            let updatedAccount = SyncAccountState(
                uid: uid,
                generation: summaryGen,
                cursorSeq: max(account.cursorSeq, summaryCursor),
                lastSyncAt: finishedAt,
                lastServerHeadSeq: max(account.lastServerHeadSeq, maxMetaHead),
                bootstrapped: activeStates.contains(where: \.bootstrapped) || account.bootstrapped
            )
            await store.upsertAccountState(updatedAccount)

            let remaining = await store.countOutbox(uid: uid, collections: activeCollections)
            let result: SyncState
            if let retryAt = pushOutcome.retryAtMs {
                result = .error(
                    uid: uid,
                    message: pushOutcome.errorMessage ?? "push_retry_scheduled",
                    retryAtMs: retryAt,
                    pendingCount: remaining
                )
            } else {
                result = .synced(uid: uid, lastSyncAt: finishedAt, pendingCount: remaining)
            }
            publish(result)
            return result
        } catch is CancellationError {
            let pending = await store.countOutbox(uid: uid, collections: activeCollections)
            let account = await store.getAccountState(uid: uid)
            let idle = SyncState.idle(uid: uid, lastSyncAt: account?.lastSyncAt ?? 0, pendingCount: pending)
            publish(idle)
            return idle
        } catch let http as SyncHTTPFailure {
            let pending = await store.countOutbox(uid: uid, collections: activeCollections)
            if http.statusCode == 404 || http.statusCode == 501 {
                let disabled = SyncState.disabled(uid: uid, reason: "endpoint_unavailable", pendingCount: pending)
                publish(disabled)
                return disabled
            }
            let retryAt = clock() + policy.retryDelayMs(attempts: 1, retryAfterSeconds: http.retryAfterSeconds)
            let err = SyncState.error(uid: uid, message: http.message, retryAtMs: retryAt, pendingCount: pending)
            publish(err)
            return err
        } catch {
            let pending = await store.countOutbox(uid: uid, collections: activeCollections)
            let retryAt = clock() + policy.retryDelayMs(attempts: 1)
            let err = SyncState.error(uid: uid, message: error.localizedDescription, retryAtMs: retryAt, pendingCount: pending)
            publish(err)
            return err
        }
    }

    // MARK: - Pull & Bootstrap

    private struct CursorGroupKey: Hashable {
        let generation: String
        let cursorSeq: Int64
    }

    private func pullCollectionsGroupedByCursor(
        uid: Int64,
        collections: Set<String>,
        collectionStates: inout [String: SyncCollectionState],
        meta: SyncMeta,
        forcePull: Bool
    ) async throws {
        var groups: [CursorGroupKey: Set<String>] = [:]
        for col in collections {
            let colState = collectionStates[col] ?? SyncCollectionState(uid: uid, collection: col)
            let remoteHead = meta.collections[col] ?? 0
            let needsPull = forcePull || colState.generation != meta.generation || remoteHead > colState.cursorSeq
            guard needsPull else { continue }
            let key = CursorGroupKey(generation: colState.generation, cursorSeq: colState.cursorSeq)
            groups[key, default: []].insert(col)
        }
        guard !groups.isEmpty else { return }

        let pending = await store.countOutbox(uid: uid, collections: Set(collectionStates.keys))
        publish(.syncing(uid: uid, phase: .pulling, pendingCount: pending))

        for (cursorKey, groupCols) in groups {
            let updated = try await runIncrementalPull(
                uid: uid,
                collections: groupCols,
                initialGeneration: cursorKey.generation,
                initialCursorSeq: cursorKey.cursorSeq
            )
            for (col, st) in updated {
                collectionStates[col] = st
            }
        }
    }

    private func runBootstrap(
        uid: Int64,
        collections: Set<String>,
        meta: SyncMeta
    ) async throws -> [String: SyncCollectionState] {
        let pending = await store.countOutbox(uid: uid, collections: collections)
        publish(.syncing(uid: uid, phase: .pulling, pendingCount: pending))

        var preExistingLocal: [String: SyncRecord] = [:]
        for col in collections {
            guard let adapter = adapterMap[col] else { continue }
            for record in await adapter.readAllLocal() where !record.deleted {
                preExistingLocal["\(col)|\(record.entityKey)"] = record
            }
        }

        let pulled = try await fetchAllPagesFromZero(uid: uid, collections: collections)
        let remoteByKey = Dictionary(uniqueKeysWithValues: pulled.items.map { ("\($0.collection)|\($0.entityKey)", $0) })

        await applyRecordsByCollection(pulled.items)

        let now = clock()
        let states = pulled.items.map { item in
            SyncRecordState(
                uid: uid,
                collection: item.collection,
                entityKey: item.entityKey,
                rev: item.rev,
                deleted: item.deleted,
                localHash: SyncHasher.hashRecord(
                    deleted: item.deleted,
                    canonicalPayloadJSON: item.deleted ? nil : diffCanonical(collection: item.collection, payloadJSON: item.payloadJSON)
                ),
                updatedAt: item.updatedAt > 0 ? item.updatedAt : now
            )
        }
        await store.upsertRecordStates(states)

        var toPush: [SyncOutboxItem] = []
        for (pairKey, localRecord) in preExistingLocal {
            let remote = remoteByKey[pairKey]
            let shouldPush: Bool
            if remote == nil || remote?.deleted == true {
                shouldPush = true
            } else if localRecord.collection == SyncCollectionID.readingProgress.rawValue,
                      localRecord.updatedAt > (remote?.updatedAt ?? 0) {
                shouldPush = true
            } else {
                shouldPush = false
            }
            if shouldPush {
                toPush.append(
                    SyncOutboxItem(
                        uid: uid,
                        collection: localRecord.collection,
                        entityKey: localRecord.entityKey,
                        opId: idGenerator(),
                        deleted: false,
                        clientUpdatedAt: localRecord.updatedAt > 0 ? localRecord.updatedAt : now,
                        baseRev: remote?.rev ?? 0,
                        payloadJSON: canonicalize(collection: localRecord.collection, payloadJSON: localRecord.payloadJSON),
                        enqueuedAt: now,
                        attempts: 0,
                        nextRetryAt: 0
                    )
                )
            }
        }
        if !toPush.isEmpty {
            await store.upsertOutboxBatch(toPush)
        }

        let effectiveGen = pulled.generation.isEmpty ? meta.generation : pulled.generation
        var result: [String: SyncCollectionState] = [:]
        for col in collections {
            let colHead = pulled.completed
                ? max(pulled.throughSeq, meta.collections[col] ?? 0)
                : pulled.throughSeq
            result[col] = SyncCollectionState(
                uid: uid,
                collection: col,
                generation: effectiveGen,
                cursorSeq: colHead,
                bootstrapped: pulled.completed
            )
        }
        await store.upsertCollectionStates(Array(result.values))
        return result
    }

    private func runIncrementalPull(
        uid: Int64,
        collections: Set<String>,
        initialGeneration: String,
        initialCursorSeq: Int64
    ) async throws -> [String: SyncCollectionState] {
        var generation = initialGeneration
        var cursorSeq = initialCursorSeq
        var pages = 0

        while pages < policy.maxPagesPerCycle {
            pages += 1
            let page = try await transport.fetchChanges(
                uid: uid,
                collections: collections,
                afterSeq: cursorSeq,
                limit: policy.pageLimit,
                generation: generation.isEmpty ? nil : generation
            )

            if page.resetRequired {
                return try await runResetPull(uid: uid, collections: collections)
            }

            if !page.items.isEmpty {
                var filteredToApply: [SyncRecord] = []
                var stateUpdates: [SyncRecordState] = []
                let now = clock()

                for item in page.items {
                    let pending = await store.getOutboxItem(uid: uid, collection: item.collection, entityKey: item.entityKey)
                    let localWins = pending != nil && (pending?.clientUpdatedAt ?? 0) > item.updatedAt
                    if localWins, var p = pending {
                        p.baseRev = max(p.baseRev, item.rev)
                        await store.upsertOutbox(p)
                    } else {
                        if pending != nil {
                            await store.deleteOutbox(uid: uid, collection: item.collection, entityKey: item.entityKey)
                        }
                        filteredToApply.append(item)
                        stateUpdates.append(
                            SyncRecordState(
                                uid: uid,
                                collection: item.collection,
                                entityKey: item.entityKey,
                                rev: item.rev,
                                deleted: item.deleted,
                                localHash: SyncHasher.hashRecord(
                                    deleted: item.deleted,
                                    canonicalPayloadJSON: item.deleted ? nil : diffCanonical(collection: item.collection, payloadJSON: item.payloadJSON)
                                ),
                                updatedAt: item.updatedAt > 0 ? item.updatedAt : now
                            )
                        )
                    }
                }

                await applyRecordsByCollection(filteredToApply)
                await store.upsertRecordStates(stateUpdates)
            }

            cursorSeq = max(cursorSeq, page.throughSeq)
            if !page.generation.isEmpty { generation = page.generation }
            let updatedStates = collections.map {
                SyncCollectionState(uid: uid, collection: $0, generation: generation, cursorSeq: cursorSeq, bootstrapped: true)
            }
            await store.upsertCollectionStates(updatedStates)

            if !page.hasMore || page.throughSeq <= page.fromSeq {
                break
            }
        }

        return Dictionary(uniqueKeysWithValues: collections.map {
            ($0, SyncCollectionState(uid: uid, collection: $0, generation: generation, cursorSeq: cursorSeq, bootstrapped: true))
        })
    }

    private func runResetPull(uid: Int64, collections: Set<String>) async throws -> [String: SyncCollectionState] {
        let pulled = try await fetchAllPagesFromZero(uid: uid, collections: collections)
        let activeByCollection = Dictionary(grouping: pulled.items.filter { !$0.deleted }, by: \.collection)
        let now = clock()

        await withApplyingRemote {
            for col in collections {
                guard let adapter = adapterMap[col] else { continue }
                let preserved = await store.getAllOutboxKeys(uid: uid, collection: col)
                await adapter.reconcileReset(activeRemote: activeByCollection[col] ?? [], preservedOutboxKeys: preserved)
            }
        }

        await store.deleteRecordStates(uid: uid, collections: collections)
        let newStates = pulled.items.filter { !$0.deleted }.map { item in
            SyncRecordState(
                uid: uid,
                collection: item.collection,
                entityKey: item.entityKey,
                rev: item.rev,
                deleted: false,
                localHash: SyncHasher.hashRecord(
                    deleted: false,
                    canonicalPayloadJSON: diffCanonical(collection: item.collection, payloadJSON: item.payloadJSON)
                ),
                updatedAt: item.updatedAt > 0 ? item.updatedAt : now
            )
        }
        await store.upsertRecordStates(newStates)

        let resetStates = Dictionary(uniqueKeysWithValues: collections.map {
            ($0, SyncCollectionState(
                uid: uid,
                collection: $0,
                generation: pulled.generation,
                cursorSeq: pulled.throughSeq,
                bootstrapped: pulled.completed
            ))
        })
        await store.upsertCollectionStates(Array(resetStates.values))
        return resetStates
    }

    private struct PulledSnapshot {
        let generation: String
        let throughSeq: Int64
        let items: [SyncRecord]
        let completed: Bool
    }

    private func fetchAllPagesFromZero(uid: Int64, collections: Set<String>) async throws -> PulledSnapshot {
        var cursor: Int64 = 0
        var generation = ""
        var merged: [String: SyncRecord] = [:]
        var orderedKeys: [String] = []
        var pages = 0
        var completed = true

        while pages < policy.maxPagesPerCycle {
            pages += 1
            let page = try await transport.fetchChanges(
                uid: uid,
                collections: collections,
                afterSeq: cursor,
                limit: policy.pageLimit,
                generation: nil
            )
            if !page.generation.isEmpty { generation = page.generation }
            for item in page.items {
                let k = "\(item.collection)|\(item.entityKey)"
                if merged[k] == nil { orderedKeys.append(k) }
                merged[k] = item
            }
            let nextCursor = max(cursor, page.throughSeq)
            let progressed = nextCursor > cursor
            cursor = nextCursor
            if !page.hasMore || !progressed {
                completed = !page.hasMore
                break
            }
            if pages >= policy.maxPagesPerCycle {
                completed = false
            }
        }
        return PulledSnapshot(
            generation: generation,
            throughSeq: cursor,
            items: orderedKeys.compactMap { merged[$0] },
            completed: completed
        )
    }

    // MARK: - Outbox Push

    private struct PushOutcome {
        let followUpPullCollections: Set<String>
        var retryAtMs: Int64? = nil
        var errorMessage: String? = nil
    }

    private func drainOutbox(
        uid: Int64,
        activeCollections: Set<String>,
        deviceId: String,
        batchSize: Int,
        collectionStates: inout [String: SyncCollectionState],
        maxMetaHead: Int64
    ) async throws -> PushOutcome {
        var followUpPullCollections: Set<String> = []
        var batches = 0

        while batches < policy.maxPagesPerCycle {
            batches += 1
            let now = clock()
            let batch = await store.getPendingOutbox(uid: uid, collections: activeCollections, nowMs: now, limit: batchSize)
            if batch.isEmpty {
                return PushOutcome(followUpPullCollections: followUpPullCollections)
            }

            let pendingCount = await store.countOutbox(uid: uid, collections: activeCollections)
            publish(.syncing(uid: uid, phase: .pushing, pendingCount: pendingCount))

            let inputs = batch.map { item in
                SyncMutationInput(
                    opId: item.opId,
                    collection: item.collection,
                    entityKey: item.entityKey,
                    deleted: item.deleted,
                    clientUpdatedAt: item.clientUpdatedAt,
                    baseRev: item.baseRev,
                    payloadJSON: item.payloadJSON
                )
            }

            let response: SyncMutationBatchResponse
            do {
                response = try await transport.pushMutations(
                    uid: uid,
                    deviceId: deviceId,
                    clientTimeMs: now,
                    mutations: inputs
                )
            } catch let http as SyncHTTPFailure where http.statusCode == 429 || http.statusCode >= 500 {
                let retryAt = await scheduleBatchRetry(batch, retryAfterSeconds: http.retryAfterSeconds)
                return PushOutcome(followUpPullCollections: followUpPullCollections, retryAtMs: retryAt, errorMessage: http.message)
            } catch is CancellationError {
                throw CancellationError()
            } catch let http as SyncHTTPFailure {
                throw http
            } catch {
                let retryAt = await scheduleBatchRetry(batch, retryAfterSeconds: nil)
                return PushOutcome(
                    followUpPullCollections: followUpPullCollections,
                    retryAtMs: retryAt,
                    errorMessage: error.localizedDescription
                )
            }

            let resultByKey = Dictionary(
                response.results.map { ("\($0.collection)|\($0.entityKey)", $0) },
                uniquingKeysWith: { _, newer in newer }
            )
            let pushedCollections = Set(batch.map(\.collection))
            var authoritativeToApply: [SyncRecord] = []
            var recordStates: [SyncRecordState] = []
            let handledTime = clock()

            for outboxItem in batch {
                let key = "\(outboxItem.collection)|\(outboxItem.entityKey)"
                guard let result = resultByKey[key] else {
                    let attempts = outboxItem.attempts + 1
                    await store.updateOutboxRetry(
                        uid: uid,
                        collection: outboxItem.collection,
                        entityKey: outboxItem.entityKey,
                        attempts: attempts,
                        nextRetryAt: handledTime + policy.retryDelayMs(attempts: attempts)
                    )
                    continue
                }

                let currentOutbox = await store.getOutboxItem(uid: uid, collection: outboxItem.collection, entityKey: outboxItem.entityKey)
                let sameOp = currentOutbox?.opId == outboxItem.opId

                switch result.status {
                case .applied:
                    if sameOp {
                        await store.deleteOutbox(uid: uid, collection: outboxItem.collection, entityKey: outboxItem.entityKey)
                    } else if var newer = currentOutbox {
                        newer.baseRev = max(newer.baseRev, result.rev)
                        await store.upsertOutbox(newer)
                    }
                    recordStates.append(
                        SyncRecordState(
                            uid: uid,
                            collection: outboxItem.collection,
                            entityKey: outboxItem.entityKey,
                            rev: result.rev,
                            deleted: outboxItem.deleted,
                            localHash: SyncHasher.hashRecord(
                                deleted: outboxItem.deleted,
                                canonicalPayloadJSON: outboxItem.deleted ? nil : diffCanonical(collection: outboxItem.collection, payloadJSON: outboxItem.payloadJSON)
                            ),
                            updatedAt: outboxItem.clientUpdatedAt
                        )
                    )
                case .merged, .staleIgnored:
                    let auth = result.authoritativeItem
                    if sameOp {
                        await store.deleteOutbox(uid: uid, collection: outboxItem.collection, entityKey: outboxItem.entityKey)
                        if let auth {
                            authoritativeToApply.append(auth)
                            recordStates.append(
                                SyncRecordState(
                                    uid: uid,
                                    collection: auth.collection,
                                    entityKey: auth.entityKey,
                                    rev: auth.rev,
                                    deleted: auth.deleted,
                                    localHash: SyncHasher.hashRecord(
                                        deleted: auth.deleted,
                                        canonicalPayloadJSON: auth.deleted ? nil : diffCanonical(collection: auth.collection, payloadJSON: auth.payloadJSON)
                                    ),
                                    updatedAt: auth.updatedAt > 0 ? auth.updatedAt : handledTime
                                )
                            )
                        } else {
                            followUpPullCollections.insert(outboxItem.collection)
                        }
                    } else if var newer = currentOutbox {
                        newer.baseRev = max(newer.baseRev, auth?.rev ?? result.rev)
                        await store.upsertOutbox(newer)
                    }
                case .invalid:
                    if sameOp {
                        await store.deleteOutbox(uid: uid, collection: outboxItem.collection, entityKey: outboxItem.entityKey)
                    }
                }
            }

            if !authoritativeToApply.isEmpty {
                await applyRecordsByCollection(authoritativeToApply)
            }
            if !recordStates.isEmpty {
                await store.upsertRecordStates(recordStates)
            }

            let maxResultSeq = response.results.map(\.seq).max() ?? 0
            var advancedStates: [SyncCollectionState] = []
            for col in activeCollections {
                guard var colState = collectionStates[col] else { continue }
                if !response.generation.isEmpty && !colState.generation.isEmpty && response.generation != colState.generation {
                    followUpPullCollections.insert(col)
                } else if response.throughSeq > colState.cursorSeq {
                    if maxResultSeq == response.throughSeq &&
                        response.throughSeq - colState.cursorSeq <= Int64(response.results.count) {
                        if !response.generation.isEmpty { colState.generation = response.generation }
                        colState.cursorSeq = response.throughSeq
                        collectionStates[col] = colState
                        advancedStates.append(colState)
                    } else if pushedCollections.contains(col) || colState.cursorSeq >= maxMetaHead {
                        followUpPullCollections.insert(col)
                    }
                }
            }
            if !advancedStates.isEmpty {
                await store.upsertCollectionStates(advancedStates)
            }
        }

        return PushOutcome(followUpPullCollections: followUpPullCollections)
    }

    private func scheduleBatchRetry(_ batch: [SyncOutboxItem], retryAfterSeconds: Int64?) async -> Int64 {
        let now = clock()
        var earliest = Int64.max
        for item in batch {
            let attempts = item.attempts + 1
            let retryAt = now + policy.retryDelayMs(attempts: attempts, retryAfterSeconds: retryAfterSeconds)
            if retryAt < earliest { earliest = retryAt }
            await store.updateOutboxRetry(
                uid: item.uid,
                collection: item.collection,
                entityKey: item.entityKey,
                attempts: attempts,
                nextRetryAt: retryAt
            )
        }
        return earliest == Int64.max ? now + policy.baseRetryMs : earliest
    }

    private func applyRecordsByCollection(_ records: [SyncRecord]) async {
        guard !records.isEmpty else { return }
        let grouped = Dictionary(grouping: records, by: \.collection)
        await withApplyingRemote {
            for (col, list) in grouped {
                if let adapter = adapterMap[col] {
                    await adapter.applyRemote(list)
                }
            }
        }
    }

    private func canonicalize(collection: String, payloadJSON: String?) -> String? {
        adapterMap[collection]?.canonicalizePayload(payloadJSON) ?? payloadJSON
    }

    private func diffCanonical(collection: String, payloadJSON: String?) -> String? {
        adapterMap[collection]?.diffCanonicalPayload(payloadJSON) ?? canonicalize(collection: collection, payloadJSON: payloadJSON)
    }

    private func acquireSyncLock() async {
        if !syncLockHeld {
            syncLockHeld = true
            return
        }
        await withCheckedContinuation { continuation in
            syncLockWaiters.append(continuation)
        }
    }

    private func releaseSyncLock() {
        if !syncLockWaiters.isEmpty {
            let next = syncLockWaiters.removeFirst()
            next.resume()
        } else {
            syncLockHeld = false
        }
    }

    private func withApplyingRemote(_ work: () async -> Void) async {
        applyRemoteDepth += 1
        await onApplyingRemoteChanged?(true)
        await work()
        await onApplyingRemoteChanged?(false)
        applyRemoteDepth -= 1
    }

    private func publish(_ state: SyncState) {
        currentState = state
        onStateChange?(state)
    }
}
