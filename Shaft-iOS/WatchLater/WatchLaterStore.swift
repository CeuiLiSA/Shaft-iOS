import Foundation
import Observation

/// Local "稍后再看" (Watch Later) store — a 1:1 port of Pixiv-Shaft's watch-later
/// feature, which upstream implements as a purely **local** list (no server API).
///
/// Upstream (`EntityWrapper` + Room `general_table`, `recordType = WATCH_LATER (7)`):
/// stores the full `Illust` JSON per row, keeps an in-memory `Set<Long>` of ids
/// for O(1) menu lookups, and fires an `ACTION_WATCH_LATER_CHANGED` LocalBroadcast
/// so the list page refreshes.
///
/// iOS equivalents:
/// - Room table  → UserDefaults JSON array of full `Illust` values (same shape as
///   `HistoryStore`), ordered most-recently-added first (`updatedTime DESC`).
/// - id `Set`    → `ids`, kept in sync for O(1) `contains`.
/// - LocalBroadcast → this `@Observable` singleton: any view reading `items`
///   re-renders automatically, so there is no NotificationCenter hop to make.
///
/// Watch Later holds illust/manga works (`items`) and — since upstream issue
/// #974 added `addNovelToWatchLater` — novels (`novelItems`) as two separate
/// lists. It is user-curated (manual add/remove), so — like upstream — there is
/// no size cap.
@MainActor
@Observable
final class WatchLaterStore {
    static let shared = WatchLaterStore()

    private let key = "watch_later_v1"
    private let novelKey = "watch_later_novels_v1"
    private let defaults = UserDefaults.standard

    /// Saved works, most-recently-added first (upstream orders by `updatedTime DESC`).
    private(set) var items: [Illust] = []

    /// O(1) membership mirror of `items` — the iOS stand-in for upstream's
    /// `_watchLaterIllustIds`; card long-press menus check this each time they open.
    @ObservationIgnored private var ids: Set<Int64> = []

    /// Saved novels, most-recently-added first (`isNovelInWatchLater` /
    /// `addNovelToWatchLater` / `removeNovelFromWatchLater` upstream).
    private(set) var novelItems: [Novel] = []
    @ObservationIgnored private var novelIds: Set<Int64> = []

    private init() {
        items = load()
        ids = Set(items.map(\.id))
        novelItems = loadNovels()
        novelIds = Set(novelItems.map(\.id))
    }

    /// Whether a work is already saved — O(1), drives the card long-press menu
    /// label ("加入 / 移出稍后再看").
    func contains(_ id: Int64) -> Bool { ids.contains(id) }

    /// Add a work, or move it to the front if already present. Upstream `insert`
    /// uses `OnConflictStrategy.REPLACE` on the `(id, recordType)` key, refreshing
    /// `updatedTime` so re-adding re-tops the entry and never duplicates it.
    func add(_ illust: Illust) {
        items.removeAll { $0.id == illust.id }
        items.insert(illust, at: 0)
        ids.insert(illust.id)
        save()
        CloudSyncManager.shared.notifyLocalChange(.watchLater)
    }

    func remove(_ id: Int64) {
        items.removeAll { $0.id == id }
        ids.remove(id)
        save()
        CloudSyncManager.shared.notifyLocalChange(.watchLater)
    }

    /// Card long-press toggle. Returns the new membership (true = now saved).
    @discardableResult
    func toggle(_ illust: Illust) -> Bool {
        if contains(illust.id) {
            remove(illust.id)
            return false
        }
        add(illust)
        return true
    }

    func clear() {
        items.removeAll()
        ids.removeAll()
        save()
        CloudSyncManager.shared.notifyLocalChange(.watchLater)
    }

    // MARK: Novels

    func containsNovel(_ id: Int64) -> Bool { novelIds.contains(id) }

    func addNovel(_ novel: Novel) {
        novelItems.removeAll { $0.id == novel.id }
        novelItems.insert(novel, at: 0)
        novelIds.insert(novel.id)
        saveNovels()
        CloudSyncManager.shared.notifyLocalChange(.watchLater)
    }

    func removeNovel(_ id: Int64) {
        novelItems.removeAll { $0.id == id }
        novelIds.remove(id)
        saveNovels()
        CloudSyncManager.shared.notifyLocalChange(.watchLater)
    }

    /// Novel-card long-press toggle. Returns the new membership (true = now saved).
    @discardableResult
    func toggleNovel(_ novel: Novel) -> Bool {
        if containsNovel(novel.id) {
            removeNovel(novel.id)
            return false
        }
        addNovel(novel)
        return true
    }

    func clearNovels() {
        novelItems.removeAll()
        novelIds.removeAll()
        saveNovels()
        CloudSyncManager.shared.notifyLocalChange(.watchLater)
    }

    /// Cross-platform sync upsert: preserves richer local Illust when already stored locally.
    func applySyncIllust(_ remote: Illust) {
        if ids.contains(remote.id) { return }
        items.insert(remote, at: 0)
        ids.insert(remote.id)
        save()
    }

    /// Cross-platform sync upsert: preserves richer local Novel when already stored locally.
    func applySyncNovel(_ remote: Novel) {
        if novelIds.contains(remote.id) { return }
        novelItems.insert(remote, at: 0)
        novelIds.insert(remote.id)
        saveNovels()
    }

    func merge(illusts: [Illust], novels: [Novel]) {
        let newWorks = illusts.filter { ids.insert($0.id).inserted }
        let newNovels = novels.filter { novelIds.insert($0.id).inserted }
        if !newWorks.isEmpty {
            items.append(contentsOf: newWorks)
            save()
        }
        if !newNovels.isEmpty {
            novelItems.append(contentsOf: newNovels)
            saveNovels()
        }
    }

    func waitForPersistence() async {
        let works = saveTask
        let novels = saveNovelsTask
        await works?.value
        await novels?.value
    }

    // MARK: Persistence

    private func load() -> [Illust] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([Illust].self, from: data)
        else { return [] }
        return decoded
    }

    private func loadNovels() -> [Novel] {
        guard let data = defaults.data(forKey: novelKey),
              let decoded = try? JSONDecoder().decode([Novel].self, from: data)
        else { return [] }
        return decoded
    }

    @ObservationIgnored private var saveTask: Task<Void, Never>?
    @ObservationIgnored private var saveNovelsTask: Task<Void, Never>?

    private func saveNovels() {
        saveNovelsTask?.cancel()
        saveNovelsTask = save(novelItems, key: novelKey)
    }

    /// Coalesced, off-main persistence — same pattern as `HistoryStore`: adds fire
    /// from a context-menu tap while the menu/navigation animation is running, so
    /// JSON-encoding the array on the main thread there would compete with it. Each
    /// mutation captures its own post-mutation snapshot before the 300ms debounce.
    private func save() {
        saveTask?.cancel()
        saveTask = save(items, key: key)
    }

    private func save<T: Encodable & Sendable>(_ snapshot: [T], key: String) -> Task<Void, Never> {
        Task { [defaults] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let data = await Task.detached(priority: .utility) { try? JSONEncoder().encode(snapshot) }.value
            guard !Task.isCancelled, let data else { return }
            defaults.set(data, forKey: key)
        }
    }
}
