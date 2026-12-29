import Foundation
import Observation

/// Device-only records from older installations and account-scoped history.
@MainActor
@Observable
final class HistoryStore {
    static let shared = HistoryStore()

    private let legacyKey = "view_history_v1"
    private(set) var owner: Int64 = 0
    private let defaults = UserDefaults.standard
    private var deviceEntries: [Entry] = []

    struct LocalHistoryChange: Equatable, Sendable {
        let seq: Int64
        let uid: Int64
        let visitCompositeID: String?
        let visitedAt: Date?
    }

    private(set) var changeSeq: Int64 = 0
    private(set) var lastChange: LocalHistoryChange?

    var entries: [Entry] = []

    init() { entries = load(key: legacyKey) }

    var legacyEntries: [Entry] { owner == 0 ? entries : deviceEntries }

    func useAccount(_ uid: Int64) {
        guard uid != owner else { return }
        saveNow()
        if owner == 0 { deviceEntries = entries }
        owner = uid
        entries = load(key: storageKey)
        if uid == 0 { deviceEntries = [] }
    }

    @discardableResult
    func importDevice() -> Int {
        let original = legacyEntries
        let existing = Set(entries.map(\.compositeID))
        let added = merge(original)
        saveNow()
        HistoryCloud.shared.record(original.filter { !existing.contains($0.compositeID) })
        return added
    }

    private var storageKey: String { owner > 0 ? "view_history_v2.\(owner)" : legacyKey }

    enum Kind: String, Codable, Sendable, CaseIterable {
        case illust, novel, user
    }

    struct Entry: Codable, Hashable, Sendable, Identifiable {
        let kind: Kind
        let id: Int64
        let title: String
        let subtitle: String
        let imageURL: String?
        let viewedAt: Date
        var sourceJSON: String? = nil
        var cloudType: String? = nil

        var syncType: String { kind == .illust && cloudType == "manga" ? "manga" : kind.rawValue }

        var compositeID: String { "\(kind.rawValue):\(id)" }
        var idForList: String { compositeID }

        // Identifiable
        var identifier: String { compositeID }
    }

    func record(illust: Illust) {
        guard AppSettingsStore.shared.saveViewHistory else { return }
        let entry = Entry(
            kind: .illust, id: illust.id,
            title: illust.title ?? "",
            subtitle: illust.user?.name ?? "",
            imageURL: illust.imageUrls?.squareMedium ?? illust.imageUrls?.medium,
            viewedAt: Date(), sourceJSON: (try? JSONEncoder().encode(illust)).flatMap { String(data: $0, encoding: .utf8) },
            cloudType: illust.type == "manga" ? "manga" : nil
        )
        prepend(entry)
    }

    func record(novel: Novel) {
        guard AppSettingsStore.shared.saveViewHistory else { return }
        let entry = Entry(
            kind: .novel, id: novel.id,
            title: novel.title ?? "",
            subtitle: novel.user?.name ?? "",
            imageURL: novel.imageUrls?.medium ?? novel.imageUrls?.squareMedium,
            viewedAt: Date(), sourceJSON: (try? JSONEncoder().encode(novel)).flatMap { String(data: $0, encoding: .utf8) }
        )
        prepend(entry)
    }

    func record(user: PixivUser) {
        guard AppSettingsStore.shared.saveViewHistory else { return }
        let entry = Entry(
            kind: .user, id: user.id,
            title: user.name ?? "",
            subtitle: "@" + (user.account ?? ""),
            imageURL: user.profileImageUrls?.medium ?? user.profileImageUrls?.px170x170,
            viewedAt: Date(),
            sourceJSON: (try? JSONEncoder().encode(user)).map { String(decoding: $0, as: UTF8.self) }
        )
        prepend(entry)
    }

    func clear() {
        entries.removeAll()
        publishChange(uid: owner, visitCompositeID: nil, visitedAt: nil)
        save()
    }

    // MARK: Backup (local JSON export / import)

    /// JSON snapshot of every entry — the backup file the export flow writes.
    /// 1:1 in spirit with upstream `BrowseHistoryBackup.exportToJson`; ours is
    /// purely local (iOS history has no cloud-sync tier to push to).
    func exportJSON() -> Data? {
        try? JSONEncoder().encode(entries)
    }

    /// Merge a previously-exported snapshot into the store: dedupe by
    /// `compositeID`, keep whichever copy was viewed more recently, re-sort by
    /// recency, and apply the same cap. Returns the count of brand-new entries
    /// (mirrors `importFromJson`'s imported tally). Restores cleanly even when
    /// the current store is empty.
    @discardableResult
    func merge(_ imported: [Entry]) -> Int {
        var byID: [String: Entry] = [:]
        for e in entries { byID[e.compositeID] = e }
        var added = 0
        for e in imported {
            if let existing = byID[e.compositeID] {
                if e.viewedAt > existing.viewedAt { byID[e.compositeID] = e }
            } else {
                byID[e.compositeID] = e
                added += 1
            }
        }
        entries = byID.values.sorted { $0.viewedAt > $1.viewedAt }
        publishChange(uid: owner, visitCompositeID: nil, visitedAt: nil)
        save()
        return added
    }

    /// Decode a backup file's bytes into entries. Throws on malformed JSON so
    /// the caller can surface the "couldn't read that file" message.
    nonisolated static func decodeBackup(_ data: Data) throws -> [Entry] {
        struct Portable: Decodable {
            let targetType: String
            let targetId: Int64
            let viewedAt: Int64
            let title: String?
            let payload: String?
            let thumbnailUrl: String?
            let name: String?
        }
        struct LegacyUser: Decodable {
            let id: Int64
            let json: String?
            let updatedTime: Int64
        }
        struct Backup: Decodable {
            let browseHistory: [Portable]?
            let illustHistory: [BackupHistoryRow]?
            let illustHistoryEntityList: [BackupHistoryRow]?
            let userHistory: [LegacyUser]?
        }
        let decoder = JSONDecoder()
        if let data = try? decoder.decode([Entry].self, from: data) { return data }
        let backup = try decoder.decode(Backup.self, from: data)
        guard backup.browseHistory != nil || backup.illustHistory != nil || backup.illustHistoryEntityList != nil || backup.userHistory != nil else {
            throw URLError(.cannotParseResponse)
        }
        var entries = (backup.browseHistory ?? []).compactMap { row -> Entry? in
            guard let kind = Kind(rawValue: row.targetType == "manga" ? "illust" : row.targetType),
                  row.targetId > 0, row.viewedAt > 0 else { return nil }
            return Entry(kind: kind, id: row.targetId, title: row.title ?? "", subtitle: row.name ?? "",
                         imageURL: row.thumbnailUrl, viewedAt: Date(timeIntervalSince1970: Double(row.viewedAt) / 1000),
                         sourceJSON: row.payload, cloudType: row.targetType)
        }
        for row in backup.illustHistory ?? backup.illustHistoryEntityList ?? [] {
            guard let at = row.time, at > 0, row.illustID > 0, let source = row.illustJson else { continue }
            let payload = (try? decoder.decode(BackupValue.self, from: Data(source.utf8)))?.object
            let images = payload?["image_urls"]?.object
            entries.append(.init(kind: row.type == 1 ? .novel : .illust, id: row.illustID,
                                 title: payload?["title"]?.text ?? "", subtitle: payload?["user"]?.object?["name"]?.text ?? "",
                                 imageURL: images?["square_medium"]?.text ?? images?["medium"]?.text,
                                 viewedAt: Date(timeIntervalSince1970: Double(at) / 1000), sourceJSON: source,
                                 cloudType: payload?["type"]?.text == "manga" ? "manga" : nil))
        }
        for row in backup.userHistory ?? [] {
            guard row.id > 0, row.updatedTime > 0, let json = row.json,
                  let user = try? decoder.decode(PixivUser.self, from: Data(json.utf8)) else { continue }
            entries.append(.init(kind: .user, id: row.id, title: user.name ?? "", subtitle: user.account ?? "",
                                 imageURL: user.profileImageUrls?.medium, viewedAt: Date(timeIntervalSince1970: Double(row.updatedTime) / 1000),
                                 sourceJSON: json))
        }
        return entries
    }

    /// Persist the current entries array. Useful after callers mutate
    /// `entries` directly (e.g. row deletion in HistoryView).
    func persist() {
        publishChange(uid: owner, visitCompositeID: nil, visitedAt: nil)
        save()
    }

    func waitForPersistence() async { await saveTask?.value }

    private func publishChange(uid: Int64, visitCompositeID: String?, visitedAt: Date?) {
        changeSeq += 1
        lastChange = LocalHistoryChange(
            seq: changeSeq,
            uid: uid,
            visitCompositeID: visitCompositeID,
            visitedAt: visitedAt
        )
    }

    private func prepend(_ e: Entry) {
        // Dedupe by compositeID.
        entries.removeAll { $0.compositeID == e.compositeID }
        entries.insert(e, at: 0)
        publishChange(uid: owner, visitCompositeID: e.compositeID, visitedAt: e.viewedAt)
        HistoryCloud.shared.record(e)
        save()
    }

    private func load(key: String) -> [Entry] {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode([Entry].self, from: data)
        else { return [] }
        return decoded
    }

    private func saveNow() {
        guard saveTask != nil else { return }
        saveTask?.cancel()
        saveTask = nil
        if let data = try? JSONEncoder().encode(entries) { defaults.set(data, forKey: storageKey) }
    }

    @ObservationIgnored private var saveTask: Task<Void, Never>?

    /// Coalesced, off-main persistence. `record()` fires exactly when a detail
    /// page is being pushed — JSON-encoding up to 500 entries on the main
    /// thread there competes with the navigation transition. The 300ms window
    /// also collapses bursts (e.g. multi-row swipe deletes) into one write.
    private func save() {
        saveTask?.cancel()
        let snapshot = entries
        saveTask = Task { [defaults, key = storageKey] in
            try? await Task.sleep(for: .milliseconds(300))
            guard !Task.isCancelled else { return }
            let data = await Task.detached(priority: .utility) { try? JSONEncoder().encode(snapshot) }.value
            // Publish on the same actor that cancels superseded writes.
            guard !Task.isCancelled, let data else { return }
            defaults.set(data, forKey: key)
            saveTask = nil
        }
    }
}

extension HistoryStore.Entry: Equatable {
    static func == (l: HistoryStore.Entry, r: HistoryStore.Entry) -> Bool {
        l.compositeID == r.compositeID
    }
}
