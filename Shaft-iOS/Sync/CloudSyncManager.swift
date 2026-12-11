import Foundation
import Observation

enum CloudSyncLegacyImportResult: Equatable, Sendable {
    case imported(muteCount: Int, pinnedAuthorCount: Int, version: Int)
    case notFound
    case notLoggedIn
    case accountMismatch(ownerUid: Int64, currentUid: Int64)
    case failed(String)
}

/// App-wide Cloud Sync V2 coordinator for Shaft-iOS (parity with Android `CloudSyncManager`).
@MainActor
@Observable
final class CloudSyncManager {
    static let shared = CloudSyncManager()

    private static let enabledKey = "cloud_sync_v2_enabled"
    private static let colPrefix = "cloud_sync_v2_col_"
    private static let autoSyncMinIntervalSec: TimeInterval = 5 * 60

    private(set) var enabled: Bool = false
    private(set) var currentUid: Int64 = 0
    private(set) var ownerUid: Int64? = nil
    private(set) var syncState: SyncState = .idle(uid: 0, lastSyncAt: 0, pendingCount: 0)
    private(set) var enabledCollections: Set<SyncCollectionID> = Set(SyncCollectionID.allCases)
    private(set) var localCounts: [SyncCollectionID: Int] = [:]
    private(set) var lastSyncAt: Int64 = 0
    private(set) var pendingCount: Int = 0
    private(set) var importingLegacy: Bool = false

    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let engine: CloudSyncEngine
    @ObservationIgnored private let adaptersByID: [SyncCollectionID: SyncCollectionAdapter]
    @ObservationIgnored private var lastAutoSyncDate: Date? = nil
    @ObservationIgnored private var started = false
    @ObservationIgnored private var suppressLocalNotificationsDepth = 0

    private init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        let mutes = MutesSyncAdapter()
        let pinned = PinnedSyncAdapter()
        let watchLater = WatchLaterSyncAdapter()
        let progress = ReadingProgressSyncAdapter()
        let marks = ReadingMarksSyncAdapter()
        let prefs = PreferencesSyncAdapter()
        let allAdapters: [SyncCollectionAdapter] = [mutes, pinned, watchLater, progress, marks, prefs]
        self.adaptersByID = [
            .mutes: mutes,
            .pinned: pinned,
            .watchLater: watchLater,
            .readingProgress: progress,
            .readingMarks: marks,
            .preferences: prefs,
        ]
        self.engine = CloudSyncEngine(
            store: FileCloudSyncStore(),
            transport: CloudSyncTransport(),
            adapters: allAdapters,
            onStateChange: { newState in
                Task { @MainActor in
                    CloudSyncManager.shared.handleEngineState(newState)
                }
            },
            onApplyingRemoteChanged: { applying in
                if applying {
                    CloudSyncManager.shared.beginApplyingRemote()
                } else {
                    CloudSyncManager.shared.endApplyingRemote()
                }
            }
        )
        self.enabled = defaults.bool(forKey: Self.enabledKey)
        self.enabledCollections = Self.loadEnabledCollections(defaults: defaults)
        self.currentUid = Self.loggedInUid()
    }

    private static func loggedInUid() -> Int64 {
        KeychainTokenStore.shared.load()?.user?.id ?? 0
    }

    private static func loadEnabledCollections(defaults: UserDefaults) -> Set<SyncCollectionID> {
        var set: Set<SyncCollectionID> = []
        for col in SyncCollectionID.allCases {
            let key = "\(colPrefix)\(col.rawValue)"
            if defaults.object(forKey: key) == nil || defaults.bool(forKey: key) {
                set.insert(col)
            }
        }
        return set
    }

    private var enabledCollectionRawValues: Set<String> {
        Set(enabledCollections.map(\.rawValue))
    }

    // MARK: - Lifecycle

    func start() {
        guard !started else { return }
        started = true
        Task {
            await refreshSnapshot(includeCounts: false)
            let uid = Self.loggedInUid()
            if uid > 0, enabled {
                await maybeAutoSync(uid: uid, force: false)
            }
        }
    }

    func onAppBecameActive() {
        Task {
            let uid = Self.loggedInUid()
            if uid != currentUid {
                await refreshSnapshot(includeCounts: false)
            }
            if uid > 0, enabled {
                await maybeAutoSync(uid: uid, force: false)
            }
        }
    }

    func activate(_ uid: Int64) {
        let normalizedUid = max(0, uid)
        let changed = normalizedUid != currentUid
        currentUid = normalizedUid
        if changed {
            lastAutoSyncDate = nil
        }
        Task {
            if changed || normalizedUid == 0 {
                await engine.cancelPendingScheduledSync()
            }
            await refreshSnapshot(includeCounts: false)
            if normalizedUid > 0, enabled {
                await maybeAutoSync(uid: normalizedUid, force: false)
            }
        }
    }

    func onAccountChanged() {
        activate(Self.loggedInUid())
    }

    // MARK: - User Controls

    func setEnabled(_ value: Bool) {
        let uid = Self.loggedInUid()
        if value && uid <= 0 {
            enabled = false
            return
        }
        enabled = value
        defaults.set(value, forKey: Self.enabledKey)
        Task {
            if value, uid > 0 {
                if await engine.getOwnerUid() == nil {
                    await engine.bindOwner(uid: uid)
                }
                await refreshSnapshot(includeCounts: true)
                await syncNowInternal(uid: uid, forcePull: true)
            } else {
                await engine.cancelPendingScheduledSync()
                await refreshSnapshot(includeCounts: true)
            }
        }
    }

    func setCollectionEnabled(_ col: SyncCollectionID, _ isOn: Bool) {
        defaults.set(isOn, forKey: "\(Self.colPrefix)\(col.rawValue)")
        if isOn { enabledCollections.insert(col) } else { enabledCollections.remove(col) }
        Task {
            await refreshSnapshot(includeCounts: true)
            let uid = Self.loggedInUid()
            if isOn, enabled, uid > 0 {
                await engine.scheduleDebouncedSync(uid: uid, enabledCollections: enabledCollectionRawValues, delayMs: 800)
            }
        }
    }

    func syncNow(forcePull: Bool = true) {
        Task {
            let uid = Self.loggedInUid()
            guard enabled, uid > 0 else {
                await refreshSnapshot(includeCounts: true)
                return
            }
            if let owner = await engine.getOwnerUid(), owner != uid {
                await refreshSnapshot(includeCounts: true)
                return
            }
            await syncNowInternal(uid: uid, forcePull: forcePull)
        }
    }

    func switchOwnerToCurrentAccount() {
        Task {
            let uid = Self.loggedInUid()
            guard uid > 0 else { return }
            await engine.bindOwner(uid: uid, clearPreviousAccount: true)
            await refreshSnapshot(includeCounts: true)
            if enabled {
                await syncNowInternal(uid: uid, forcePull: true)
            }
        }
    }

    func refreshSnapshot(includeCounts: Bool = true) async {
        let uid = Self.loggedInUid()
        let owner = await engine.getOwnerUid()
        let account = uid > 0 ? await engine.getAccountState(uid: uid) : nil
        let pending = uid > 0 ? await engine.pendingCount(uid: uid, collections: enabledCollectionRawValues) : 0

        if includeCounts {
            var nextCounts: [SyncCollectionID: Int] = [:]
            for (col, adapter) in adaptersByID {
                nextCounts[col] = (await adapter.readAllLocal()).count
            }
            localCounts = nextCounts
        }

        let engineState = await engine.state
        let effectiveState: SyncState
        if let owner, uid > 0, owner != uid {
            effectiveState = .accountMismatch(ownerUid: owner, currentUid: uid, pendingCount: pending)
        } else {
            effectiveState = engineState
        }

        currentUid = uid
        ownerUid = owner
        syncState = effectiveState
        lastSyncAt = account?.lastSyncAt ?? 0
        pendingCount = pending
    }

    func beginApplyingRemote() {
        suppressLocalNotificationsDepth += 1
    }

    func endApplyingRemote() {
        suppressLocalNotificationsDepth = max(0, suppressLocalNotificationsDepth - 1)
    }

    private func withSuppressingLocalNotifications(_ work: () -> Void) {
        beginApplyingRemote()
        defer { endApplyingRemote() }
        work()
    }

    /// Lightweight local write hook called by iOS stores. Zero work when disabled or applying remote changes.
    func notifyLocalChange(_ collection: SyncCollectionID) {
        guard suppressLocalNotificationsDepth == 0 else { return }
        guard enabled, enabledCollections.contains(collection) else { return }
        let uid = Self.loggedInUid()
        guard uid > 0 else { return }
        let cols = enabledCollectionRawValues
        Task {
            guard await !engine.isApplyingRemote else { return }
            await engine.scheduleDebouncedSync(uid: uid, enabledCollections: cols)
        }
    }

    /// One-way import from legacy MoonSync (`/v1/settings/:uid`), guarded against AccountMismatch.
    func importFromLegacyMoonSync() async -> CloudSyncLegacyImportResult {
        guard !importingLegacy else { return .failed("busy") }
        let uid = Self.loggedInUid()
        guard uid > 0 else { return .notLoggedIn }

        if let owner = await engine.getOwnerUid(), owner != uid {
            return .accountMismatch(ownerUid: owner, currentUid: uid)
        }

        importingLegacy = true
        defer { importingLegacy = false }

        do {
            guard let (revision, prepared) = try await MoonSettingsService.shared.prepare(owner: uid) else {
                return .notFound
            }
            let muteCount = prepared.mutedTags.count + prepared.mutedUsers.count +
                prepared.mutedIllusts.count + prepared.mutedNovels.count
            let authorCount = prepared.authors.count

            // Apply only cross-platform mute / pin / whitelist preferences (never secrets or device paths).
            withSuppressingLocalNotifications {
                MuteStore.shared.mergeBackup(
                    users: prepared.mutedUsers,
                    tags: prepared.mutedTags,
                    illusts: prepared.mutedIllusts,
                    novels: prepared.mutedNovels
                )
                PinnedTagsStore.shared.mergeBackup(prepared.pins)
                if !prepared.authors.isEmpty {
                    PinnedAuthorsStore.shared.merge(prepared.authors)
                }
                if let hideR18 = prepared.nativeSettings["content_hide_r18_v1"]?.boolean {
                    MuteStore.shared.setHideR18(hideR18)
                }
                if let cols = prepared.nativeSettings["ui_waterfall_columns_v1"]?.number {
                    MuteStore.shared.setWaterfallColumns(Int(clamping: cols))
                }
                if let deleteAI = prepared.nativeSettings["st_deleteAIIllust"]?.boolean {
                    AppSettingsStore.shared.deleteAIIllust = deleteAI
                }
                if let lang = prepared.nativeSettings["st_translateTargetLanguage"]?.text {
                    AppSettingsStore.shared.translateTargetLanguage = lang
                }
                if let showLike = prepared.nativeSettings["st_showIllustCardBookmarkButton"]?.boolean {
                    AppSettingsStore.shared.showIllustCardBookmarkButton = showLike
                }
            }

            await refreshSnapshot(includeCounts: true)
            if enabled {
                await syncNowInternal(uid: uid, forcePull: false)
            }
            return .imported(muteCount: muteCount, pinnedAuthorCount: authorCount, version: revision.version)
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    // MARK: - Internals

    private func handleEngineState(_ state: SyncState) {
        if let owner = ownerUid, currentUid > 0, owner != currentUid {
            syncState = .accountMismatch(ownerUid: owner, currentUid: currentUid, pendingCount: pendingCount)
        } else if currentUid <= 0 {
            syncState = .idle(uid: 0, lastSyncAt: 0, pendingCount: 0)
            pendingCount = 0
        } else {
            syncState = state
            pendingCount = state.pendingCount
            if case .synced(_, let ts, _) = state {
                lastSyncAt = ts
            }
        }
    }

    private func maybeAutoSync(uid: Int64, force: Bool) async {
        let now = Date()
        if !force, let prev = lastAutoSyncDate, now.timeIntervalSince(prev) < Self.autoSyncMinIntervalSec {
            return
        }
        lastAutoSyncDate = now
        await syncNowInternal(uid: uid, forcePull: false)
    }

    private func syncNowInternal(uid: Int64, forcePull: Bool) async {
        let cols = enabledCollectionRawValues
        guard !cols.isEmpty else {
            await refreshSnapshot(includeCounts: true)
            return
        }
        _ = await engine.syncNow(uid: uid, enabledCollections: cols, forcePull: forcePull)
        await refreshSnapshot(includeCounts: true)
    }
}
