import Foundation

/// 统一自定义文件夹系统导航解析器（1:1 对齐 Android `FolderNavigation.kt`）。
enum FolderNavigation {
    static func route(for preview: FolderItemPreview, currentUid: Int64) -> AppRoute? {
        route(itemType: preview.itemType, targetId: preview.targetId, metaJson: preview.metaJson, currentUid: currentUid)
    }

    static func route(for item: UserFolderItemEntity, currentUid: Int64) -> AppRoute? {
        route(itemType: item.type, targetId: item.targetId, metaJson: item.metaJson, currentUid: currentUid)
    }

    static func route(
        itemType: FolderItemType,
        targetId: String,
        metaJson: String = "{}",
        currentUid: Int64
    ) -> AppRoute? {
        switch itemType {
        case .artist:
            guard let artistId = Int64(targetId), artistId > 0 else { return nil }
            return .userProfile(artistId)

        case .artlist:
            guard let artlistId = Int64(targetId), artlistId > 0 else { return nil }
            return .artlistDetail(artlistId)

        case .bookmarkTag:
            let tagName = targetId.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !tagName.isEmpty else { return nil }
            let meta = FolderItemKey.parseBookmarkTagMeta(metaJson)
            let restrict = meta.isPrivate ? "private" : "public"
            if meta.isPixivSource {
                guard currentUid > 0 else { return nil }
                if meta.isNovel {
                    return .userNovelBookmarks(userId: currentUid, classic: true, restrict: restrict, tag: tagName)
                } else {
                    return .userBookmarks(userId: currentUid, classic: true, restrict: restrict, tag: tagName)
                }
            } else {
                let contentType = meta.isNovel ? MirrorContentType.novel.code : MirrorContentType.illust.code
                return .bookmarkLibrary(contentType: contentType, restrict: restrict, initialTag: tagName)
            }
        }
    }

    static var unfiledFollowingRoute: AppRoute {
        .bookmarkLibrary(contentType: MirrorContentType.user.code, restrict: "public", initialUnfiled: true)
    }

    static func followingInFolderRoute(_ folderId: Int64) -> AppRoute {
        .bookmarkLibrary(contentType: MirrorContentType.user.code, restrict: "public", initialFolderId: folderId)
    }
}
