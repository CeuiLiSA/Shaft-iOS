import Foundation

/// 拟物化文件夹外观材质（对应 Android `FolderMaterial` / React Bits Solid / Glass / Matte 三态）。
enum FolderMaterial: Int, Codable, CaseIterable, Hashable, Sendable {
    case solid = 0
    case glass = 1
    case matte = 2

    var code: Int { rawValue }

    var isTranslucentFront: Bool { self == .glass }

    static func fromCode(_ code: Int) -> FolderMaterial {
        FolderMaterial(rawValue: code) ?? .solid
    }
}

/// 统一文件夹系统支持的成员对象类型（#1463）：
/// - `artist`：已关注画师（`targetId = artistId`）
/// - `artlist`：画单（用户创建或收藏的画单，`targetId = artlistId`）
/// - `bookmarkTag`：Pixiv 收藏标签分组（公开/悄悄 × 插画/小说，`targetId = tagName`）
enum FolderItemType: String, Codable, CaseIterable, Hashable, Sendable {
    case artist = "artist"
    case artlist = "artlist"
    case bookmarkTag = "bookmark_tag"

    var apiValue: String { rawValue }

    static func fromApi(_ raw: String?) -> FolderItemType? {
        guard let trimmed = raw?.trimmingCharacters(in: .whitespacesAndNewlines).lowercased(),
              !trimmed.isEmpty else { return nil }
        return FolderItemType(rawValue: trimmed)
    }
}

/// 规范化 `itemKey` 与各类型元数据编解码。
enum FolderItemKey {
    /// Pixiv 官网/接口原生的用户收藏标签（打开时走 Pixiv 收藏标签接口）。
    static let bookmarkTagSourcePixiv = "pixiv"
    /// 本地收藏库镜像里的作品标签筛选（打开时走本地收藏库预筛标签）。
    static let bookmarkTagSourceMirror = "mirror"

    static func artist(_ artistId: Int64) -> String { "artist:\(artistId)" }

    static func artlist(_ artlistId: Int64) -> String { "artlist:\(artlistId)" }

    static func bookmarkTag(workType: String, restrict: String, tagName: String) -> String {
        let normWork = workType.caseInsensitiveCompare("novel") == .orderedSame ? "novel" : "illust"
        let normRestrict = restrict.caseInsensitiveCompare("private") == .orderedSame ? "private" : "public"
        return "btag:\(normWork):\(normRestrict):\(tagName.trimmingCharacters(in: .whitespacesAndNewlines))"
    }

    struct BookmarkTagMeta: Hashable, Sendable {
        var workType: String = "illust"
        var restrict: String = "public"
        var count: Int = 0
        var translatedName: String = ""
        /// `"pixiv"` = Pixiv 收藏标签；`"mirror"` = 本地收藏库作品标签；空串兼容历史数据。
        var source: String = ""

        var isNovel: Bool { workType == "novel" }
        var isPrivate: Bool { restrict == "private" }
        var isPixivSource: Bool { source.caseInsensitiveCompare(FolderItemKey.bookmarkTagSourcePixiv) == .orderedSame }

        func toJSON() -> String {
            var dict: [String: Any] = [
                "workType": isNovel ? "novel" : "illust",
                "restrict": isPrivate ? "private" : "public",
            ]
            if count > 0 { dict["count"] = count }
            if !translatedName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                dict["translatedName"] = String(translatedName.prefix(80))
            }
            if source == FolderItemKey.bookmarkTagSourcePixiv || source == FolderItemKey.bookmarkTagSourceMirror {
                dict["source"] = source
            }
            guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
                  let str = String(data: data, encoding: .utf8) else { return "{}" }
            return str
        }
    }

    struct ArtlistMeta: Hashable, Sendable {
        var ownerName: String = ""
        var workCount: Int = 0
        var isMine: Bool = false
        var isNsfw: Bool = false

        func toJSON() -> String {
            var dict: [String: Any] = [:]
            if !ownerName.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                dict["ownerName"] = String(ownerName.prefix(60))
            }
            if workCount > 0 { dict["workCount"] = workCount }
            if isMine { dict["isMine"] = true }
            if isNsfw { dict["isNsfw"] = true }
            guard let data = try? JSONSerialization.data(withJSONObject: dict, options: [.sortedKeys]),
                  let str = String(data: data, encoding: .utf8) else { return "{}" }
            return str
        }
    }

    static func parseBookmarkTagMeta(_ metaJson: String?) -> BookmarkTagMeta {
        guard let metaJson, !metaJson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let data = metaJson.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return BookmarkTagMeta()
        }
        let rawWork = (obj["workType"] as? String)?.lowercased()
        let workType = (rawWork == "illust" || rawWork == "novel") ? rawWork! : "illust"
        let rawRestrict = (obj["restrict"] as? String)?.lowercased()
        let restrict = (rawRestrict == "public" || rawRestrict == "private") ? rawRestrict! : "public"
        let count = max(0, (obj["count"] as? Int) ?? (obj["count"] as? NSNumber)?.intValue ?? 0)
        let translated = (obj["translatedName"] as? String) ?? ""
        let rawSource = (obj["source"] as? String)?.lowercased() ?? ""
        let source = (rawSource == bookmarkTagSourcePixiv || rawSource == bookmarkTagSourceMirror) ? rawSource : ""
        return BookmarkTagMeta(
            workType: workType,
            restrict: restrict,
            count: count,
            translatedName: translated,
            source: source
        )
    }

    static func parseArtlistMeta(_ metaJson: String?) -> ArtlistMeta {
        guard let metaJson, !metaJson.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let data = metaJson.data(using: .utf8),
              let obj = try? JSONSerialization.jsonObject(with: data) as? [String: Any] else {
            return ArtlistMeta()
        }
        return ArtlistMeta(
            ownerName: (obj["ownerName"] as? String) ?? "",
            workCount: max(0, (obj["workCount"] as? Int) ?? (obj["workCount"] as? NSNumber)?.intValue ?? 0),
            isMine: (obj["isMine"] as? Bool) ?? false,
            isNsfw: (obj["isNsfw"] as? Bool) ?? false
        )
    }
}

/// 关注库自定义文件夹筛选（#1463）：限定属于指定文件夹或尚未归入任何文件夹的画师。
enum FollowingFolderFilter: Hashable, Sendable {
    case inFolder(Int64)
    case unfiled
}

/// 统一自定义文件夹本地镜像实体（`user_folder_table`）。
struct UserFolderEntity: Identifiable, Hashable, Sendable {
    var id: Int64
    var ownerUid: Int64
    var name: String
    var description: String = ""
    /// `#RRGGBB`；空串表示跟随当前应用主题色。
    var colorHex: String = ""
    /// 见 `FolderMaterial.code`。
    var material: Int = FolderMaterial.solid.code
    var sortOrder: Int = 0
    var createdAt: Int64 = 0
    var updatedAt: Int64 = 0

    var folderMaterial: FolderMaterial {
        FolderMaterial.fromCode(material)
    }
}

/// 统一文件夹成员归属本地镜像实体（`user_folder_item_table`）。
struct UserFolderItemEntity: Identifiable, Hashable, Sendable {
    var folderId: Int64
    var ownerUid: Int64
    var itemKey: String
    var itemType: String
    var targetId: String
    var title: String = ""
    var subtitle: String = ""
    var avatarUrl: String = ""
    var previewImageUrl: String = ""
    var metaJson: String = "{}"
    var addedAt: Int64 = 0

    var id: String { "\(folderId):\(itemKey)" }

    var type: FolderItemType {
        FolderItemType.fromApi(itemType) ?? .artist
    }

    var numericTargetId: Int64? {
        Int64(targetId)
    }

    func toPreview() -> FolderItemPreview {
        FolderItemPreview(
            itemKey: itemKey,
            itemType: type,
            targetId: targetId,
            title: title,
            subtitle: subtitle,
            avatarUrl: avatarUrl,
            previewImageUrl: previewImageUrl,
            metaJson: metaJson,
            addedAt: addedAt
        )
    }

    func toSnapshot() -> FolderItemSnapshot {
        FolderItemSnapshot(
            itemKey: itemKey,
            itemType: type,
            targetId: targetId,
            title: title,
            subtitle: subtitle,
            avatarUrl: avatarUrl,
            previewImageUrl: previewImageUrl,
            metaJson: metaJson
        )
    }
}

/// 拟物化 3D 文件夹里用于展示的一张插片预览卡。
struct FolderItemPreview: Identifiable, Hashable, Sendable {
    var itemKey: String
    var itemType: FolderItemType
    var targetId: String
    var title: String
    var subtitle: String = ""
    var avatarUrl: String = ""
    var previewImageUrl: String = ""
    var metaJson: String = "{}"
    var addedAt: Int64 = 0

    var id: String { itemKey }

    var displayImageUrl: String {
        let p = previewImageUrl.trimmingCharacters(in: .whitespacesAndNewlines)
        return p.isEmpty ? avatarUrl.trimmingCharacters(in: .whitespacesAndNewlines) : p
    }

    var numericTargetId: Int64? { Int64(targetId) }
}

/// 文件夹概览聚合（驱动文件夹网格、关注库横滑架与选择面板）。
struct UserFolderSummary: Identifiable, Hashable, Sendable {
    var folder: UserFolderEntity
    var itemCount: Int
    var artistCount: Int
    var artlistCount: Int
    var bookmarkTagCount: Int
    var previewCards: [FolderItemPreview]

    var id: Int64 { folder.id }
    var name: String { folder.name }
    var description: String { folder.description }
    var colorHex: String { folder.colorHex }
    var material: FolderMaterial { folder.folderMaterial }
    var collectionCount: Int { artlistCount + bookmarkTagCount }
}

/// 轻量彩色徽章（展示在关注库画师卡、画单卡、收藏标签行上，零 N+1）。
struct FolderBadge: Identifiable, Hashable, Sendable {
    var folderId: Int64
    var name: String
    var colorHex: String
    var material: FolderMaterial = .solid

    var id: Int64 { folderId }
}

/// 批量查询画师/对象所属文件夹徽章的扁平投影行。
struct ItemFolderBadgeRow: Hashable, Sendable {
    let itemKey: String
    let itemType: String
    let targetId: String
    let folderId: Int64
    let folderName: String
    let colorHex: String
    let material: Int
}

/// 收藏标签汇总与示例作品 JSON 投影（供统一文件夹系统添加收藏标签与预览图水合）。
struct MirroredTagSummaryRow: Hashable, Sendable {
    let tagName: String
    let displayName: String
    let translatedName: String
    let hitCount: Int
    let samplePayloadJson: String?
}

/// 任意对象（画师 / 画单 / 收藏标签）写入或归类时的统一快照。
struct FolderItemSnapshot: Identifiable, Hashable, Sendable {
    var itemKey: String
    var itemType: FolderItemType
    var targetId: String
    var title: String = ""
    var subtitle: String = ""
    var avatarUrl: String = ""
    var previewImageUrl: String = ""
    var metaJson: String = "{}"

    var id: String { itemKey }

    func toApiPayload() -> FolderItemPayload {
        FolderItemPayload(
            itemKey: itemKey,
            itemType: itemType.apiValue,
            targetId: targetId,
            title: title,
            subtitle: subtitle,
            avatarUrl: avatarUrl,
            previewImageUrl: previewImageUrl,
            metaJson: metaJson
        )
    }

    static func fromArtist(
        artistId: Int64,
        name: String,
        account: String = "",
        avatarUrl: String = "",
        previewImageUrl: String = ""
    ) -> FolderItemSnapshot {
        let trimmedAccount = account.trimmingCharacters(in: .whitespacesAndNewlines)
        let formattedAccount = (!trimmedAccount.isEmpty && !trimmedAccount.hasPrefix("@"))
            ? "@\(trimmedAccount)"
            : trimmedAccount
        return FolderItemSnapshot(
            itemKey: FolderItemKey.artist(artistId),
            itemType: .artist,
            targetId: String(artistId),
            title: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)),
            subtitle: String(formattedAccount.prefix(120)),
            avatarUrl: avatarUrl.trimmingCharacters(in: .whitespacesAndNewlines),
            previewImageUrl: previewImageUrl.trimmingCharacters(in: .whitespacesAndNewlines),
            metaJson: "{}"
        )
    }

    static func fromUserPreview(_ preview: UserPreview) -> FolderItemSnapshot {
        let user = preview.user
        let firstIllust = preview.illusts?.first {
            !($0.imageUrls?.medium ?? "").isEmpty || !($0.imageUrls?.squareMedium ?? "").isEmpty
        }
        let firstWorkUrl = firstIllust?.imageUrls?.medium
            ?? firstIllust?.imageUrls?.squareMedium
            ?? preview.novels?.first { !($0.imageUrls?.medium ?? "").isEmpty }?.imageUrls?.medium
            ?? ""
        let avatar = user.profileImageUrls?.medium ?? user.profileImageUrls?.px170x170 ?? ""
        return fromArtist(
            artistId: user.id,
            name: user.name ?? "",
            account: user.account ?? "",
            avatarUrl: avatar,
            previewImageUrl: firstWorkUrl
        )
    }

    static func fromArtlist(_ artlist: Artlist, currentUid: Int64) -> FolderItemSnapshot {
        let coverUrl = artlist.coverImage?.preview?.absoluteString
            ?? artlist.cover?.imageUrls?.medium
            ?? artlist.cover?.imageUrls?.squareMedium
            ?? ""
        let meta = FolderItemKey.ArtlistMeta(
            ownerName: artlist.ownerName,
            workCount: artlist.workCount,
            isMine: currentUid > 0 && artlist.uid == currentUid,
            isNsfw: artlist.isNsfw == true
        )
        return FolderItemSnapshot(
            itemKey: FolderItemKey.artlist(artlist.id),
            itemType: .artlist,
            targetId: String(artlist.id),
            title: String(artlist.name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)),
            subtitle: String(artlist.ownerName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)),
            avatarUrl: (artlist.ownerAvatarUrl ?? "").trimmingCharacters(in: .whitespacesAndNewlines),
            previewImageUrl: coverUrl.trimmingCharacters(in: .whitespacesAndNewlines),
            metaJson: meta.toJSON()
        )
    }

    static func fromBookmarkTag(
        tagName: String,
        workType: String,
        restrict: String,
        count: Int = 0,
        translatedName: String = "",
        previewImageUrl: String = "",
        source: String = ""
    ) -> FolderItemSnapshot {
        let cleanTag = String(tagName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120))
        let normWork = workType.caseInsensitiveCompare("novel") == .orderedSame ? "novel" : "illust"
        let normRestrict = restrict.caseInsensitiveCompare("private") == .orderedSame ? "private" : "public"
        let lowerSource = source.lowercased()
        let normSource = (lowerSource == FolderItemKey.bookmarkTagSourcePixiv || lowerSource == FolderItemKey.bookmarkTagSourceMirror)
            ? lowerSource
            : ""
        let meta = FolderItemKey.BookmarkTagMeta(
            workType: normWork,
            restrict: normRestrict,
            count: max(0, count),
            translatedName: translatedName.trimmingCharacters(in: .whitespacesAndNewlines),
            source: normSource
        )
        return FolderItemSnapshot(
            itemKey: FolderItemKey.bookmarkTag(workType: normWork, restrict: normRestrict, tagName: cleanTag),
            itemType: .bookmarkTag,
            targetId: cleanTag,
            title: cleanTag,
            subtitle: String(translatedName.trimmingCharacters(in: .whitespacesAndNewlines).prefix(120)),
            avatarUrl: "",
            previewImageUrl: previewImageUrl.trimmingCharacters(in: .whitespacesAndNewlines),
            metaJson: meta.toJSON()
        )
    }
}

/// 统一「添加内容」多选面板中的候选项（画师 / 画单 / 收藏标签）。
struct FolderPickerCandidate: Identifiable, Hashable, Sendable {
    let snapshot: FolderItemSnapshot
    let secondaryLabel: String
    let badgeText: String
    let searchText: String

    var id: String { snapshot.itemKey }
}

/// 文件夹页列表排序方式。
enum FolderSortMode: String, CaseIterable, Hashable, Sendable {
    case custom
    case recentUpdated
    case mostItems
    case nameAsc
}

/// 文件夹概览页内容类型筛选。
enum FolderOverviewFilter: String, CaseIterable, Hashable, Sendable {
    case all
    case hasArtists
    case hasCollections
}

/// 文件夹详情页内容类型筛选。
enum FolderDetailTypeFilter: String, CaseIterable, Hashable, Sendable {
    case all
    case artist
    case artlist
    case bookmarkTag
}

// MARK: - 7-Language Folder Localization (`folders-strings.json`)

struct FolderCopy: Sendable {
    let tag: String

    private static let table: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "folders-strings", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [String: String]].self, from: data) else {
            return [:]
        }
        return decoded
    }()

    static var bundledTable: [String: [String: String]] { table }

    static func resolveTag(_ raw: String) -> String {
        let lower = raw.lowercased()
        if lower.hasPrefix("zh-hant") || lower.hasPrefix("zh-tw") || lower.hasPrefix("zh-hk") { return "zh-Hant" }
        if lower.hasPrefix("zh") { return "zh-Hans" }
        if lower.hasPrefix("ja") { return "ja" }
        if lower.hasPrefix("ko") { return "ko" }
        if lower.hasPrefix("ru") { return "ru" }
        if lower.hasPrefix("tr") { return "tr" }
        if lower.hasPrefix("en") { return "en" }
        return "zh-Hans"
    }

    static var current: FolderCopy {
        let preferred = UserDefaults.standard.string(forKey: "app_language_tag")
            ?? Locale.preferredLanguages.first
            ?? "zh-Hans"
        return FolderCopy(tag: resolveTag(preferred))
    }

    func text(_ key: String) -> String {
        let resolved = Self.resolveTag(tag)
        return Self.table[resolved]?[key]
            ?? Self.table["zh-Hans"]?[key]
            ?? Self.table["en"]?[key]
            ?? key
    }

    func callAsFunction(_ key: String) -> String { text(key) }

    func format(_ key: String, _ args: String...) -> String {
        var result = text(key)
        for (index, arg) in args.enumerated() {
            let pos = index + 1
            result = result.replacingOccurrences(of: "%\(pos)$s", with: arg)
            result = result.replacingOccurrences(of: "%\(pos)$d", with: arg)
        }
        if args.count == 1 {
            result = result.replacingOccurrences(of: "%s", with: args[0])
            result = result.replacingOccurrences(of: "%d", with: args[0])
        }
        return result
    }

    func formatCompositionShort(_ summary: UserFolderSummary) -> String {
        if summary.itemCount == 0 { return text("folders_empty_card_hint") }
        var parts: [String] = []
        if summary.artistCount > 0 {
            parts.append("\(summary.artistCount) \(text("folders_item_type_artist"))")
        }
        if summary.artlistCount > 0 {
            parts.append("\(summary.artlistCount) \(text("folders_item_type_artlist"))")
        }
        if summary.bookmarkTagCount > 0 {
            parts.append("\(summary.bookmarkTagCount) \(text("folders_item_type_bookmark_tag"))")
        }
        return parts.joined(separator: " · ")
    }
}
