import Foundation
import Observation

/// 侧边栏分组（1:1 对应 Android `DrawerSection`，`key` 为持久化契约，只增不改）。
enum DrawerSection: String, CaseIterable, Hashable, Codable, Sendable, Identifiable {
    case mine = "mine"
    case usage = "usage"
    case records = "records"
    case others = "others"
    case experimental = "experimental"
    case contact = "contact"

    var id: String { rawValue }
    var key: String { rawValue }

    @MainActor
    func title(l10n: OnboardingStore, copy: DrawerCopy) -> String {
        switch self {
        case .mine: return l10n.t(.drawerMine)
        case .usage: return l10n.t(.drawerSearchUsage)
        case .records: return l10n.t(.drawerRecords)
        case .others: return l10n.t(.drawerOther)
        case .experimental: return l10n.t(.drawerExperimental)
        case .contact: return copy("drawer_section_contact_developer")
        }
    }
}

/// 侧边栏全部入口（声明顺序即默认顺序，1:1 对应 Android `DrawerEntry`，`key` 为跨端持久化契约）。
enum DrawerEntry: String, CaseIterable, Hashable, Codable, Sendable, Identifiable {
    case publishIllust = "publish_illust"
    case illustBookmarks = "illust_bookmarks"
    case novelBookmarks = "novel_bookmarks"
    case watchLater = "watch_later"
    case artlists = "artlists"
    case folders = "folders"
    case pinnedContent = "pinned_content"
    case featureList = "feature_list"
    case watchlist = "watchlist"
    case novelMarkers = "novel_markers"
    case following = "following"
    case fans = "fans"
    case communityFollows = "community_follows"

    case usage = "usage"
    case loginInvite = "login_invite"
    case referral = "referral"

    case history = "history"
    case downloads = "downloads"
    case snapshots = "snapshots"
    case notifications = "notifications"
    case muted = "muted"
    case eventHistory = "event_history"

    case settings = "settings"
    case qrLogin = "qr_login"
    case aiUpscale = "ai_upscale"
    case localMangaTranslate = "local_manga_translate"
    case reverseSearch = "reverse_search"
    case about = "about"

    case discovery = "discovery"
    case localNovel = "local_novel"
    case networkTest = "network_test"

    case developerFeedback = "developer_feedback"

    var id: String { rawValue }
    var key: String { rawValue }

    var section: DrawerSection {
        switch self {
        case .publishIllust, .illustBookmarks, .novelBookmarks, .watchLater, .artlists, .folders,
             .pinnedContent, .featureList, .watchlist, .novelMarkers, .following, .fans, .communityFollows:
            return .mine
        case .usage, .loginInvite, .referral:
            return .usage
        case .history, .downloads, .snapshots, .notifications, .muted, .eventHistory:
            return .records
        case .settings, .qrLogin, .aiUpscale, .localMangaTranslate, .reverseSearch, .about:
            return .others
        case .discovery, .localNovel, .networkTest:
            return .experimental
        case .developerFeedback:
            return .contact
        }
    }

    var isNew: Bool {
        switch self {
        case .publishIllust, .folders, .usage, .loginInvite, .referral:
            return true
        default:
            return false
        }
    }

    var iconAssetName: String {
        switch self {
        case .publishIllust: return "drawer-publish"
        case .illustBookmarks: return "drawer-illust"
        case .novelBookmarks: return "drawer-novel"
        case .watchLater: return "drawer-watch-later"
        case .artlists: return "drawer-artlists"
        case .folders: return "drawer-folders"
        case .pinnedContent: return "drawer-pinned"
        case .featureList: return "drawer-highlights"
        case .watchlist: return "drawer-watchlist"
        case .novelMarkers: return "drawer-markers"
        case .following: return "drawer-following"
        case .fans: return "drawer-followers"
        case .communityFollows: return "drawer-following"
        case .usage: return "drawer-usage"
        case .loginInvite: return "drawer-referral"
        case .referral: return "drawer-referral"
        case .history: return "drawer-history"
        case .downloads: return "drawer-downloads"
        case .snapshots: return "drawer-snapshots"
        case .notifications: return "drawer-notifications"
        case .muted: return "drawer-muted"
        case .eventHistory: return "drawer-events"
        case .settings: return "drawer-settings"
        case .qrLogin: return "drawer-qr-login"
        case .aiUpscale: return "drawer-enhance"
        case .localMangaTranslate: return "drawer-local-manga"
        case .reverseSearch: return "drawer-reverse"
        case .about: return "drawer-about"
        case .discovery: return "drawer-discovery-experiment"
        case .localNovel: return "drawer-local-novels"
        case .networkTest: return "drawer-network-test"
        case .developerFeedback: return "drawer-notifications"
        }
    }

    @MainActor
    func title(l10n: OnboardingStore, drawerCopy: DrawerCopy) -> String {
        switch self {
        case .publishIllust: return PublishCopy(tag: l10n.activeTag)("publish_illust_entry")
        case .illustBookmarks: return l10n.t(.drawerIllustBookmarks)
        case .novelBookmarks: return l10n.t(.drawerNovelBookmarks)
        case .watchLater: return l10n.t(.watchLaterTitle)
        case .artlists: return l10n.t(.artlistMineTitle)
        case .folders: return FolderCopy(tag: l10n.activeTag)("folders_title")
        case .pinnedContent: return l10n.t(.pinnedContent)
        case .featureList: return l10n.t(.drawerHighlights)
        case .watchlist: return l10n.t(.watchlistTitle)
        case .novelMarkers: return l10n.t(.novelMarkersTitle)
        case .following: return l10n.t(.drawerFollowing)
        case .fans: return l10n.t(.drawerFollowers)
        case .communityFollows: return PlazaCopy(tag: l10n.activeTag).text("community_follows_entry")
        case .usage: return l10n.t(.drawerUsageTitle)
        case .loginInvite: return PlazaCopy(tag: l10n.activeTag).text("my_invite_title")
        case .referral: return ReferralCopy(tag: l10n.activeTag).text("entry")
        case .history: return l10n.t(.historyTitle)
        case .downloads: return l10n.t(.downloadsTitle)
        case .snapshots: return l10n.t(.snapshotTitle)
        case .notifications: return l10n.t(.drawerAnnouncements)
        case .muted: return l10n.t(.mutedTitle)
        case .eventHistory: return l10n.t(.eventHistory)
        case .settings: return l10n.t(.settingsTitle)
        case .qrLogin: return l10n.t(.qrLoginEntry)
        case .aiUpscale: return l10n.t(.drawerUpscale)
        case .localMangaTranslate: return l10n.t(.localMangaTitle)
        case .reverseSearch: return l10n.t(.drawerReverseSearch)
        case .about: return l10n.t(.aboutTitle)
        case .discovery: return l10n.t(.discoveryFeed)
        case .localNovel: return l10n.t(.drawerLocalNovels)
        case .networkTest: return l10n.t(.drawerNetworkTest)
        case .developerFeedback: return drawerCopy("drawer_developer_feedback")
        }
    }

    func route(userId: Int64?, hasCommunityUnread: Bool = false) -> AppRoute? {
        switch self {
        case .publishIllust: return .publishIllust
        case .illustBookmarks: return userId.map { .userBookmarks(userId: $0) }
        case .novelBookmarks: return userId.map { .userNovelBookmarks(userId: $0) }
        case .watchLater: return .watchLater
        case .artlists: return .artlists(mine: true)
        case .folders: return .folders
        case .pinnedContent: return .pinnedTags
        case .featureList: return .highlights
        case .watchlist: return .watchlist
        case .novelMarkers: return .novelMarkers
        case .following: return userId.map { .userFollowing(userId: $0) }
        case .fans: return userId.map { .userFollower(userId: $0) }
        case .communityFollows: return .communityFollows(.following)
        case .usage: return .searchUsage
        case .loginInvite: return .myLoginInvite
        case .referral: return .referral()
        case .history: return .history
        case .downloads: return .downloads
        case .snapshots: return .artworkSnapshots
        case .notifications: return hasCommunityUnread ? .communityInbox : .notifications
        case .muted: return .mute
        case .eventHistory: return .eventHistory
        case .settings: return .settings
        case .qrLogin: return .qrLoginScan
        case .aiUpscale: return .imageEnhance
        case .localMangaTranslate: return .localManga
        case .reverseSearch: return .reverseImageSearch
        case .about: return .about
        case .discovery: return .discoveryFeed
        case .localNovel: return .localNovels
        case .networkTest: return .networkTest
        case .developerFeedback: return .chatThread(peerUid: 31_660_292, title: "meppoi")
        }
    }

    static func fromKey(_ key: String) -> DrawerEntry? {
        DrawerEntry(rawValue: key)
    }

    static func defaults(of section: DrawerSection) -> [DrawerEntry] {
        allCases.filter { $0.section == section }
    }
}

/// 入口动态门控（1:1 对应 Android `DrawerGates`）。
struct DrawerGates: Equatable, Sendable {
    var loggedIn: Bool = true
    var isLite: Bool = false
    var isDebug: Bool = false
    var discoveryReady: Bool = false
    var referralEnabled: Bool = false
    var feedbackEnabled: Bool = true

    func allows(_ entry: DrawerEntry) -> Bool {
        if isLite {
            if entry.section == .usage || entry.section == .experimental { return false }
            if entry == .publishIllust || entry == .developerFeedback || entry == .artlists || entry == .communityFollows {
                return false
            }
        }
        switch entry.section {
        case .mine, .usage:
            if !loggedIn { return false }
        default:
            break
        }
        switch entry {
        case .referral: return referralEnabled
        case .qrLogin: return loggedIn
        case .discovery: return discoveryReady
        case .developerFeedback: return loggedIn && feedbackEnabled
        default: return true
        }
    }
}

/// 侧边栏当前布局结果：常用磁贴、各分组可见行、已隐藏入口。
struct DrawerMenuLayout: Equatable, Sendable {
    struct Section: Equatable, Sendable, Identifiable {
        let section: DrawerSection
        let entries: [DrawerEntry]
        var id: DrawerSection { section }
    }

    let quick: [DrawerEntry]
    let sections: [Section]
    let hidden: [DrawerEntry]
}

/// 用户对侧边栏的增量改动（1:1 移植自 Android `DrawerCustomization.kt`，#1482）。
///
/// 只记录**与默认不同**的部分：
/// - `quick == nil` 表示沿用 `defaultQuick`；`quick == []` 表示用户主动清空；
/// - `order` 只保存用户真正拖过的分组，未改动的分组跟随版本默认顺序；
/// - `hidden` 保存被隐藏的入口；新版本新增入口自动锚定在默认前驱之后。
struct DrawerCustomization: Equatable, Sendable {
    static let `default` = DrawerCustomization()

    static let defaultQuick: [DrawerEntry] = [
        .illustBookmarks,
        .history,
        .downloads,
        .settings,
    ]

    static let maxQuick = 8

    var quick: [DrawerEntry]? = nil
    var order: [DrawerSection: [DrawerEntry]] = [:]
    var hidden: Set<DrawerEntry> = []

    var isCustomized: Bool { self != Self.default }

    private var effectiveQuick: [DrawerEntry] { quick ?? Self.defaultQuick }

    func layout(gates: DrawerGates) -> DrawerMenuLayout {
        let pinned = effectiveQuick.filter { !hidden.contains($0) }
        let pinnedSet = Set(pinned)
        let sections: [DrawerMenuLayout.Section] = DrawerSection.allCases.compactMap { section in
            let rows = orderOf(section).filter { gates.allows($0) && !hidden.contains($0) && !pinnedSet.contains($0) }
            return rows.isEmpty ? nil : DrawerMenuLayout.Section(section: section, entries: rows)
        }
        let hiddenEntries = DrawerSection.allCases
            .flatMap { orderOf($0) }
            .filter { hidden.contains($0) && gates.allows($0) }
        return DrawerMenuLayout(
            quick: pinned.filter { gates.allows($0) },
            sections: sections,
            hidden: hiddenEntries
        )
    }

    func pin(_ entry: DrawerEntry) -> DrawerCustomization {
        if effectiveQuick.contains(entry) && !hidden.contains(entry) {
            return self
        }
        var nextQuick = effectiveQuick.filter { $0 != entry }
        nextQuick.append(entry)
        var nextHidden = hidden
        nextHidden.remove(entry)
        return DrawerCustomization(quick: nextQuick, order: order, hidden: nextHidden).normalized()
    }

    func unpin(_ entry: DrawerEntry) -> DrawerCustomization {
        let nextQuick = effectiveQuick.filter { $0 != entry }
        return DrawerCustomization(quick: nextQuick, order: order, hidden: hidden).normalized()
    }

    func hide(_ entry: DrawerEntry) -> DrawerCustomization {
        let nextQuick = effectiveQuick.filter { $0 != entry }
        var nextHidden = hidden
        nextHidden.insert(entry)
        return DrawerCustomization(quick: nextQuick, order: order, hidden: nextHidden).normalized()
    }

    func show(_ entry: DrawerEntry) -> DrawerCustomization {
        var nextHidden = hidden
        nextHidden.remove(entry)
        return DrawerCustomization(quick: quick, order: order, hidden: nextHidden).normalized()
    }

    /// `visible` 为屏幕上重排后的可见顺序；看不见的入口（隐藏、被门控）留在原槽位。
    func reorderQuick(_ visible: [DrawerEntry]) -> DrawerCustomization {
        let nextQuick = Self.withVisibleOrder(effectiveQuick, visible: visible)
        return DrawerCustomization(quick: nextQuick, order: order, hidden: hidden).normalized()
    }

    func reorderSection(_ section: DrawerSection, visible: [DrawerEntry]) -> DrawerCustomization {
        var nextOrder = order
        nextOrder[section] = Self.withVisibleOrder(orderOf(section), visible: visible)
        return DrawerCustomization(quick: quick, order: nextOrder, hidden: hidden).normalized()
    }

    /// 上移 / 下移一步（既服务无障碍读屏，也服务便捷排序）。
    func moveBy(_ entry: DrawerEntry, delta: Int, gates: DrawerGates) -> DrawerCustomization {
        let current = layout(gates: gates)
        if let idx = current.quick.firstIndex(of: entry) {
            let target = max(0, min(current.quick.count - 1, idx + delta))
            guard target != idx else { return self }
            var copy = current.quick
            let moved = copy.remove(at: idx)
            copy.insert(moved, at: target)
            return reorderQuick(copy)
        }
        if let sec = current.sections.first(where: { $0.section == entry.section }),
           let idx = sec.entries.firstIndex(of: entry) {
            let target = max(0, min(sec.entries.count - 1, idx + delta))
            guard target != idx else { return self }
            var copy = sec.entries
            let moved = copy.remove(at: idx)
            copy.insert(moved, at: target)
            return reorderSection(entry.section, visible: copy)
        }
        return self
    }

    func orderOf(_ section: DrawerSection) -> [DrawerEntry] {
        let defaults = DrawerEntry.defaults(of: section)
        guard let saved = order[section] else { return defaults }
        var merged = saved
        // 存档之后新增的入口：紧跟在默认顺序里排它前面且已经就位的最后一条之后
        for (index, entry) in defaults.enumerated() {
            if merged.contains(entry) { continue }
            let anchor = defaults[0..<index].last { merged.contains($0) }
            if let anchor, let anchorIdx = merged.firstIndex(of: anchor) {
                merged.insert(entry, at: anchorIdx + 1)
            } else {
                merged.insert(entry, at: 0)
            }
        }
        return merged
    }

    func normalized() -> DrawerCustomization {
        let normQuick: [DrawerEntry]? = (quick == Self.defaultQuick) ? nil : quick
        let normOrder = order.filter { section, saved in
            saved != DrawerEntry.defaults(of: section)
        }
        return DrawerCustomization(quick: normQuick, order: normOrder, hidden: hidden)
    }

    func encode() -> String {
        let norm = normalized()
        if norm == Self.default { return "" }
        var obj: [String: Any] = [:]
        if let q = norm.quick {
            obj["quick"] = q.map(\.key)
        }
        if !norm.order.isEmpty {
            var orderObj: [String: [String]] = [:]
            for (sec, list) in norm.order {
                orderObj[sec.key] = list.map(\.key)
            }
            obj["order"] = orderObj
        }
        if !norm.hidden.isEmpty {
            // Preserve stable deterministic ordering in JSON
            let orderedHidden = DrawerEntry.allCases.filter { norm.hidden.contains($0) }.map(\.key)
            obj["hidden"] = orderedHidden
        }
        guard let data = try? JSONSerialization.data(withJSONObject: obj, options: [.sortedKeys]),
              let str = String(data: data, encoding: .utf8) else {
            return ""
        }
        return str
    }

    static func decode(_ raw: String?) -> DrawerCustomization {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let data = raw.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return Self.default
        }
        let quickList: [DrawerEntry]? = (obj["quick"] as? [Any]).map(parseEntryList)
        var orderMap: [DrawerSection: [DrawerEntry]] = [:]
        if let savedOrder = obj["order"] as? [String: Any] {
            for section in DrawerSection.allCases {
                if let rawList = savedOrder[section.key] as? [Any] {
                    let parsed = parseEntryList(rawList).filter { $0.section == section }
                    orderMap[section] = parsed
                }
            }
        }
        let hiddenSet: Set<DrawerEntry> = (obj["hidden"] as? [Any]).map { Set(parseEntryList($0)) } ?? []
        return DrawerCustomization(quick: quickList, order: orderMap, hidden: hiddenSet).normalized()
    }

    private static func parseEntryList(_ raw: [Any]) -> [DrawerEntry] {
        var seen = Set<DrawerEntry>()
        var out: [DrawerEntry] = []
        for item in raw {
            guard let key = item as? String, let entry = DrawerEntry.fromKey(key), seen.insert(entry).inserted else {
                continue
            }
            out.append(entry)
        }
        return out
    }

    private static func withVisibleOrder<T: Hashable>(_ base: [T], visible: [T]) -> [T] {
        let present = Set(base)
        let next = visible.filter { present.contains($0) }
        let slots = Set(next)
        var iter = next.makeIterator()
        return base.map { item in
            slots.contains(item) ? (iter.next() ?? item) : item
        }
    }
}

// MARK: - Persistent Store

@MainActor
@Observable
final class DrawerMenuStore {
    static let shared = DrawerMenuStore()

    private(set) var customization: DrawerCustomization
    @ObservationIgnored private let readRaw: @MainActor () -> String
    @ObservationIgnored private let writeRaw: @MainActor (String) -> Void

    init(
        readRaw: @escaping @MainActor () -> String = { AppSettingsStore.shared.drawerCustomization },
        writeRaw: @escaping @MainActor (String) -> Void = { AppSettingsStore.shared.drawerCustomization = $0 }
    ) {
        self.readRaw = readRaw
        self.writeRaw = writeRaw
        self.customization = DrawerCustomization.decode(readRaw())
    }

    func reload() {
        customization = DrawerCustomization.decode(readRaw())
    }

    @discardableResult
    func update(_ transform: (DrawerCustomization) -> DrawerCustomization) -> Bool {
        let next = transform(customization)
        guard next != customization else { return false }
        customization = next
        writeRaw(next.encode())
        return true
    }

    func reset() {
        update { _ in .default }
    }
}

// MARK: - 7-Language Drawer Localization (`drawer-strings.json`)

struct DrawerCopy: Sendable {
    let tag: String

    private static let table: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "drawer-strings", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [String: String]].self, from: data) else {
            return [:]
        }
        return decoded
    }()

    static var bundledTable: [String: [String: String]] { table }

    static func resolveTag(_ raw: String) -> String {
        FolderCopy.resolveTag(raw)
    }

    func text(_ key: String) -> String {
        let resolved = Self.resolveTag(tag)
        return Self.table[resolved]?[key]
            ?? Self.table["zh-Hans"]?[key]
            ?? Self.table["en"]?[key]
            ?? key
    }

    func callAsFunction(_ key: String) -> String { text(key) }

    func format(_ key: String, _ arg: String) -> String {
        text(key)
            .replacingOccurrences(of: "%1$s", with: arg)
            .replacingOccurrences(of: "%1$d", with: arg)
            .replacingOccurrences(of: "%s", with: arg)
            .replacingOccurrences(of: "%d", with: arg)
    }
}
