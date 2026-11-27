import Foundation
import Observation

/// What a history row *was* when it was searched — upstream `SearchEntity.searchType`
/// (`SearchTypeUtil.SEARCH_TYPE_DB_*`). Re-tapping a row replays the same kind of
/// jump instead of always running a keyword search. Raw values match the DB ints.
enum SearchHistoryKind: Int, Codable, Hashable, Sendable {
    case keyword = 0
    case illustId = 1
    /// Deprecated upstream (kept for old rows); behaves like `.keyword`.
    case userKeyword = 2
    case userId = 3
    case novelId = 4
    case url = 5
}

/// One `search_table` row. Identity is `keyword + kind` — upstream's primary key
/// is `keyword.hashCode() + searchType`, so the same word searched as a keyword
/// and as an illust ID are two separate rows.
struct SearchHistoryEntry: Codable, Hashable, Identifiable, Sendable {
    let keyword: String
    let kind: SearchHistoryKind
    var searchTime: Date
    var translatedName: String? = nil

    var id: String { "\(kind.rawValue):\(keyword)" }
}

/// Recent (unpinned) search rows, persisted to UserDefaults. Mirrors the
/// `getRecentUnpinned(50)` half of Pixiv-Shaft's `FragmentSearch`; the pinned
/// half is `PinnedTagsStore`, and moving a row between the two is `pin` / the
/// store's `unpin` + `record`.
@MainActor
@Observable
final class SearchHistoryStore {
    static let shared = SearchHistoryStore()

    private let key = "search_history_v2"
    private let legacyKey = "search_history_v1"
    private let defaults = UserDefaults.standard
    @ObservationIgnored private var saveTask: Task<Void, Never>?

    /// Newest first.
    private(set) var entries: [SearchHistoryEntry] = []
    var recentEntries: ArraySlice<SearchHistoryEntry> { entries.prefix(50) }

    init() {
        if let data = defaults.data(forKey: key),
           let decoded = try? JSONDecoder().decode([SearchHistoryEntry].self, from: data) {
            entries = decoded
        } else if let legacy = defaults.stringArray(forKey: legacyKey) {
            // Pre-typed store: plain strings, all keyword searches.
            let now = Date()
            entries = legacy.enumerated().map { i, term in
                SearchHistoryEntry(keyword: term, kind: .keyword,
                                   searchTime: now.addingTimeInterval(-Double(i)))
            }
            if let migrated = try? JSONEncoder().encode(entries) {
                defaults.set(migrated, forKey: key)
                defaults.removeObject(forKey: legacyKey)
            }
        }
    }

    /// Insert-or-refresh (`insertSearchHistory` → `REPLACE` on the id): the row
    /// moves to the front with a fresh timestamp.
    func record(_ term: String, kind: SearchHistoryKind = .keyword, translatedName: String? = nil) {
        let t = term.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var translation = translatedName
        entries.removeAll { entry in
            guard entry.keyword == t, entry.kind == kind else { return false }
            translation = translation ?? entry.translatedName
            return true
        }
        entries.insert(SearchHistoryEntry(keyword: t, kind: kind, searchTime: Date(), translatedName: translation), at: 0)
        save()
    }

    func remove(_ entry: SearchHistoryEntry) {
        entries.removeAll { $0.id == entry.id }
        save()
    }

    /// `deleteAllUnpinned` — pinned tags are untouched.
    func clear() {
        entries.removeAll()
        saveTask?.cancel()
        defaults.set(Data("[]".utf8), forKey: key)
    }

    func mergeBackup(_ imported: [SearchHistoryEntry]) {
        var merged = Dictionary(entries.map { ($0.id, $0) }, uniquingKeysWith: { $0.searchTime > $1.searchTime ? $0 : $1 })
        for entry in imported {
            if let old = merged[entry.id], old.searchTime >= entry.searchTime { continue }
            merged[entry.id] = entry
        }
        entries = merged.values.sorted { $0.searchTime > $1.searchTime }
        save()
    }

    private func save() {
        saveTask?.cancel()
        let snapshot = entries
        saveTask = Task {
            do { try await Task.sleep(for: .milliseconds(120)) } catch { return }
            let data = await Task.detached(priority: .utility) { try? JSONEncoder().encode(snapshot) }.value
            guard !Task.isCancelled, let data else { return }
            self.defaults.set(data, forKey: self.key)
        }
    }
}
