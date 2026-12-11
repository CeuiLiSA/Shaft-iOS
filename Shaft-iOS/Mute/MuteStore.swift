import Foundation
import Observation

/// Local mute lists for users and tags. Pixiv's API doesn't expose a server
/// mute primitive in the public app endpoints — Shaft keeps these client-side
/// in MMKV. We do the same in UserDefaults.
@MainActor
@Observable
final class MuteStore {
    static let shared = MuteStore()

    private let mutedUserKey = "muted_user_ids_v1"
    private let mutedTagKey = "muted_tags_v1"
    /// Upstream keeps a Room row per muted work (`IllustMuteEntity`); the V3
    /// detail page's full-page mask reads it (see `attachMuteObserver`).
    private let mutedIllustKey = "muted_illust_ids_v1"
    /// Upstream `NovelMuteStore` — the novel-card "屏蔽此作品" row (issue #974).
    private let mutedNovelKey = "muted_novel_ids_v1"
    private let hideR18Key = "content_hide_r18_v1"
    private let waterfallColumnsKey = "ui_waterfall_columns_v1"
    private let defaults = UserDefaults.standard

    /// Tags that mark a work as R-18/R-18G. Pixiv tags are stable strings.
    private static let r18Tags: Set<String> = ["R-18", "R-18G"]

    var mutedUserIDs: Set<Int64> = []
    var mutedTags: Set<String> = []
    var mutedIllustIDs: Set<Int64> = []
    var mutedNovelIDs: Set<Int64> = []
    private(set) var defaultHideR18 = true
    private var temporaryHideR18: Bool?
    var hideR18: Bool {
        get { temporaryHideR18 ?? defaultHideR18 }
        set { temporaryHideR18 = newValue }
    }
    var waterfallColumns: Int = 2

    init() {
        if let arr = defaults.array(forKey: mutedUserKey) as? [Int] {
            mutedUserIDs = Set(arr.map { Int64($0) })
        } else if let arr = defaults.array(forKey: mutedUserKey) as? [Int64] {
            mutedUserIDs = Set(arr)
        }
        if let tags = defaults.stringArray(forKey: mutedTagKey) {
            mutedTags = Set(tags)
        }
        if let arr = defaults.array(forKey: mutedIllustKey) as? [Int] {
            mutedIllustIDs = Set(arr.map { Int64($0) })
        }
        if let arr = defaults.array(forKey: mutedNovelKey) as? [Int] {
            mutedNovelIDs = Set(arr.map { Int64($0) })
        }
        if defaults.object(forKey: hideR18Key) != nil {
            defaultHideR18 = defaults.bool(forKey: hideR18Key)
        }
        let storedCols = defaults.integer(forKey: waterfallColumnsKey)
        if storedCols >= 1 && storedCols <= 4 {
            waterfallColumns = storedCols
        }
    }

    func setHideR18(_ value: Bool) {
        defaultHideR18 = value
        temporaryHideR18 = nil
        defaults.set(value, forKey: hideR18Key)
        CloudSyncManager.shared.notifyLocalChange(.preferences)
    }

    func toggleTemporaryR18() {
        temporaryHideR18 = !hideR18
    }

    func resetTemporaryR18() {
        temporaryHideR18 = nil
    }

    func mergeBackup(users: Set<Int64>, tags: Set<String>, illusts: Set<Int64>, novels: Set<Int64>) {
        mutedUserIDs.formUnion(users); mutedTags.formUnion(tags)
        mutedIllustIDs.formUnion(illusts); mutedNovelIDs.formUnion(novels)
        defaults.set(mutedUserIDs.sorted(), forKey: mutedUserKey)
        defaults.set(mutedTags.sorted(), forKey: mutedTagKey)
        defaults.set(mutedIllustIDs.sorted(), forKey: mutedIllustKey)
        defaults.set(mutedNovelIDs.sorted(), forKey: mutedNovelKey)
    }

    func setWaterfallColumns(_ value: Int) {
        let clamped = max(1, min(value, 4))
        waterfallColumns = clamped
        defaults.set(clamped, forKey: waterfallColumnsKey)
        CloudSyncManager.shared.notifyLocalChange(.preferences)
    }

    func isUserMuted(_ id: Int64) -> Bool { mutedUserIDs.contains(id) }
    func isIllustMuted(_ id: Int64) -> Bool { mutedIllustIDs.contains(id) }

    /// `IllustMuteStore.setMuted` — the detail page's mask and the "mute this
    /// work" menu row both go through here so they can never disagree.
    func setIllustMuted(_ id: Int64, _ muted: Bool) {
        if muted { mutedIllustIDs.insert(id) } else { mutedIllustIDs.remove(id) }
        defaults.set(Array(mutedIllustIDs).map { Int($0) }, forKey: mutedIllustKey)
        CloudSyncManager.shared.notifyLocalChange(.mutes)
    }
    func isNovelMuted(_ id: Int64) -> Bool { mutedNovelIDs.contains(id) }

    /// `NovelMuteStore.setMuted` — novel-card spoiler mask + its menu row.
    func setNovelMuted(_ id: Int64, _ muted: Bool) {
        if muted { mutedNovelIDs.insert(id) } else { mutedNovelIDs.remove(id) }
        defaults.set(Array(mutedNovelIDs).map { Int($0) }, forKey: mutedNovelKey)
        CloudSyncManager.shared.notifyLocalChange(.mutes)
    }
    func isTagMuted(_ tag: String) -> Bool { mutedTags.contains(tag) }

    /// Upstream `IllustNovelFilter.isTagNameMuted` (pixez#1182): does a bare tag
    /// name — a hot-tag row / shelf entry with no work attached — hit the
    /// muted-tag rules? Same whole-name rule as the work tag filter.
    func isTagNameMuted(_ name: String?) -> Bool {
        guard let name, !name.isEmpty else { return false }
        return mutedTags.contains(name)
    }

    /// Hot tags minus the muted ones — filtered at render time so muting /
    /// unmuting anywhere re-filters without another request.
    func visibleTrendingTags(_ tags: [TrendingTag]) -> [TrendingTag] {
        tags.filter { !isTagNameMuted($0.tag) }
    }

    func toggleUser(_ id: Int64) {
        setUserMuted(id, !mutedUserIDs.contains(id))
    }

    func setUserMuted(_ id: Int64, _ muted: Bool) {
        if muted { mutedUserIDs.insert(id) } else { mutedUserIDs.remove(id) }
        defaults.set(Array(mutedUserIDs).map { Int($0) }, forKey: mutedUserKey)
        CloudSyncManager.shared.notifyLocalChange(.mutes)
    }

    func toggleTag(_ tag: String) {
        if mutedTags.contains(tag) { mutedTags.remove(tag) }
        else { mutedTags.insert(tag) }
        defaults.set(Array(mutedTags), forKey: mutedTagKey)
        CloudSyncManager.shared.notifyLocalChange(.mutes)
    }

    /// Cross-platform sync upsert: replaces any case-variant tag sharing the same lowercase key.
    func applySyncTag(_ name: String) {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return }
        let norm = trimmed.lowercased()
        mutedTags = mutedTags.filter { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != norm }
        mutedTags.insert(trimmed)
        defaults.set(Array(mutedTags).sorted(), forKey: mutedTagKey)
    }

    func removeSyncTag(normalizedLowercase norm: String) {
        let before = mutedTags.count
        mutedTags = mutedTags.filter { $0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() != norm }
        if mutedTags.count != before {
            defaults.set(Array(mutedTags).sorted(), forKey: mutedTagKey)
        }
    }

    /// Filter helper used by feeds to drop muted users, muted tags, and
    /// (optionally) R-18/R-18G content before display.
    ///
    /// Search passes `applyR18: false` because its per-search R-18 mode governs
    /// age visibility (by real `x_restrict`, not the tag hack) — the global
    /// `hideR18` toggle must not double-filter those results.
    func filter<T: HasMuteAttributes>(_ items: [T], applyR18: Bool = true, hideAI: Bool? = nil) -> [T] {
        let settings = AppSettingsStore.shared
        let blockAI = hideAI ?? settings.deleteAIIllust
        let exempt = AIExemptAuthors.enabled(ids: settings.aiBlockExemptAuthorIds, disabled: settings.aiBlockExemptDisabledIds)
        return items.filter { item in
            if blockAI, item.muteAIType == 2, !(item.muteUserID.map(exempt.contains) ?? false) { return false }
            if applyR18, hideR18, (item.muteXRestrict ?? 0) > 0 { return false }
            if let uid = item.muteUserID, mutedUserIDs.contains(uid) { return false }
            if let tags = item.muteTags, !tags.isEmpty {
                if !mutedTags.isDisjoint(with: tags) { return false }
                if applyR18, hideR18, !Self.r18Tags.isDisjoint(with: tags) { return false }
            }
            return true
        }
    }
}

struct NovelLimits {
    let minimumLength: Int
    let maximumLength: Int
    let maximumTagLength: Int

    init(minimumLength: Int, maximumLength: Int, maximumTagLength: Int) {
        let minimum = Self.normalized(minimumLength)
        let maximum = Self.normalized(maximumLength)
        let validRange = maximum == 0 || minimum <= maximum
        self.minimumLength = validRange ? minimum : 0
        self.maximumLength = validRange ? maximum : 0
        self.maximumTagLength = Self.normalized(maximumTagLength)
    }

    private static func normalized(_ value: Int) -> Int {
        (0...Int(Int32.max)).contains(value) ? value : 0
    }

    func includes(_ novel: Novel) -> Bool {
        if let length = novel.textLength, length > 0 {
            if minimumLength > 0, length < minimumLength { return false }
            if maximumLength > 0, length > maximumLength { return false }
        }
        guard maximumTagLength > 0, let tags = novel.tags else { return true }
        return !tags.contains { ($0.name?.utf16.count ?? 0) > maximumTagLength }
    }
}

protocol HasMuteAttributes {
    var muteUserID: Int64? { get }
    var muteTags: Set<String>? { get }
    var muteXRestrict: Int? { get }
    var muteAIType: Int? { get }
}

extension Illust: HasMuteAttributes {
    var muteAIType: Int? { illustAIType }
    var muteXRestrict: Int? { xRestrict }
    var muteUserID: Int64? { user?.id }
    var muteTags: Set<String>? {
        guard let tags else { return nil }
        return Set(tags.compactMap { $0.name })
    }
}

extension Novel: HasMuteAttributes {
    var muteAIType: Int? { novelAIType }
    var muteXRestrict: Int? { xRestrict }
    var muteUserID: Int64? { user?.id }
    var muteTags: Set<String>? {
        guard let tags else { return nil }
        return Set(tags.compactMap { $0.name })
    }
}
