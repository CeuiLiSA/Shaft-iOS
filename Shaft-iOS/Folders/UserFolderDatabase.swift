import Foundation
import SQLite3

/// 统一自定义文件夹本地 SQLite DAO 扩展（1:1 移植自 Android `UserFolderDao.kt` + `BookmarkMirrorDao.kt` 文件夹扩展查询）。
///
/// 共享 `BookmarkMirrorDatabase` 的同一份 SQLite 连接，使关注库 `FollowingFolderFilter`
/// 可直接在单条 SQL 内执行 `EXISTS` / `NOT EXISTS` 联合筛选，零内存全表扫描。
extension BookmarkMirrorDatabase {

    // MARK: - Folder Queries (`user_folder_table` / `user_folder_item_table`)

    func listFolders(ownerUid: Int64) throws -> [UserFolderEntity] {
        try query(
            "SELECT id, ownerUid, name, description, colorHex, material, sortOrder, createdAt, updatedAt " +
                "FROM user_folder_table WHERE ownerUid = ? ORDER BY sortOrder ASC, updatedAt DESC, id DESC",
            [.int(ownerUid)],
            Self.readFolder
        )
    }

    func findFolder(ownerUid: Int64, folderId: Int64) throws -> UserFolderEntity? {
        try query(
            "SELECT id, ownerUid, name, description, colorHex, material, sortOrder, createdAt, updatedAt " +
                "FROM user_folder_table WHERE id = ? AND ownerUid = ? LIMIT 1",
            [.int(folderId), .int(ownerUid)],
            Self.readFolder
        ).first
    }

    func listOwnerFolderItems(ownerUid: Int64) throws -> [UserFolderItemEntity] {
        try query(
            "SELECT folderId, ownerUid, itemKey, itemType, targetId, title, subtitle, avatarUrl, previewImageUrl, metaJson, addedAt " +
                "FROM user_folder_item_table WHERE ownerUid = ? ORDER BY addedAt DESC, itemKey ASC",
            [.int(ownerUid)],
            Self.readFolderItem
        )
    }

    func listFolderItems(ownerUid: Int64, folderId: Int64) throws -> [UserFolderItemEntity] {
        try query(
            "SELECT folderId, ownerUid, itemKey, itemType, targetId, title, subtitle, avatarUrl, previewImageUrl, metaJson, addedAt " +
                "FROM user_folder_item_table WHERE folderId = ? AND ownerUid = ? ORDER BY addedAt DESC, itemKey ASC",
            [.int(folderId), .int(ownerUid)],
            Self.readFolderItem
        )
    }

    func listItemFolderIds(ownerUid: Int64, itemKey: String) throws -> [Int64] {
        try query(
            "SELECT folderId FROM user_folder_item_table WHERE ownerUid = ? AND itemKey = ?",
            [.int(ownerUid), .text(itemKey)]
        ) { sqlite3_column_int64($0, 0) }
    }

    func listFolderIds(ownerUid: Int64) throws -> [Int64] {
        try query(
            "SELECT id FROM user_folder_table WHERE ownerUid = ?",
            [.int(ownerUid)]
        ) { sqlite3_column_int64($0, 0) }
    }

    func listOwnerItemsByKey(ownerUid: Int64, itemKey: String) throws -> [UserFolderItemEntity] {
        try query(
            "SELECT folderId, ownerUid, itemKey, itemType, targetId, title, subtitle, avatarUrl, previewImageUrl, metaJson, addedAt " +
                "FROM user_folder_item_table WHERE ownerUid = ? AND itemKey = ? ORDER BY addedAt DESC, folderId ASC",
            [.int(ownerUid), .text(itemKey)],
            Self.readFolderItem
        )
    }

    func listFolderBadges(ownerUid: Int64, itemType: String) throws -> [ItemFolderBadgeRow] {
        try query(
            "SELECT i.itemKey, i.itemType, i.targetId, f.id, f.name, f.colorHex, f.material " +
                "FROM user_folder_item_table i " +
                "INNER JOIN user_folder_table f ON f.id = i.folderId " +
                "WHERE i.ownerUid = ? AND i.itemType = ? " +
                "ORDER BY f.sortOrder ASC, f.updatedAt DESC, f.id DESC",
            [.int(ownerUid), .text(itemType)]
        ) { s in
            ItemFolderBadgeRow(
                itemKey: Self.text(s, 0),
                itemType: Self.text(s, 1),
                targetId: Self.text(s, 2),
                folderId: sqlite3_column_int64(s, 3),
                folderName: Self.text(s, 4),
                colorHex: Self.text(s, 5),
                material: Int(sqlite3_column_int64(s, 6))
            )
        }
    }

    func distinctFolderItemCount(ownerUid: Int64) throws -> Int {
        try scalarInt(
            "SELECT COUNT(DISTINCT itemKey) FROM user_folder_item_table WHERE ownerUid = ?",
            [.int(ownerUid)]
        )
    }

    // MARK: - Folder Mutations (strictly IGNORE + UPDATE on parent table to avoid CASCADE delete!)

    /// 严禁对父表 `user_folder_table` 使用 `INSERT OR REPLACE`：
    /// SQLite 的 `INSERT OR REPLACE` 会先 DELETE 旧行，触发外键 `ON DELETE CASCADE`
    /// 清空该文件夹下全部 `user_folder_item_table` 成员！
    /// 统一使用 `INSERT OR IGNORE` + `UPDATE` 事务原位更新，零级联误删。
    private func upsertFolderNoTx(_ folder: UserFolderEntity) throws {
        try run(
            "INSERT OR IGNORE INTO user_folder_table (id, ownerUid, name, description, colorHex, material, sortOrder, createdAt, updatedAt) " +
                "VALUES (?,?,?,?,?,?,?,?,?)",
            [
                .int(folder.id), .int(folder.ownerUid), .text(folder.name), .text(folder.description),
                .text(folder.colorHex), .int(Int64(folder.material)), .int(Int64(folder.sortOrder)),
                .int(folder.createdAt), .int(folder.updatedAt),
            ]
        )
        if changes() == 0 {
            try run(
                "UPDATE user_folder_table SET ownerUid = ?, name = ?, description = ?, colorHex = ?, " +
                    "material = ?, sortOrder = ?, createdAt = ?, updatedAt = ? WHERE id = ?",
                [
                    .int(folder.ownerUid), .text(folder.name), .text(folder.description),
                    .text(folder.colorHex), .int(Int64(folder.material)), .int(Int64(folder.sortOrder)),
                    .int(folder.createdAt), .int(folder.updatedAt), .int(folder.id),
                ]
            )
        }
    }

    func upsertFolder(_ folder: UserFolderEntity) throws {
        try transaction {
            try upsertFolderNoTx(folder)
        }
    }

    func upsertFolders(_ folders: [UserFolderEntity]) throws {
        guard !folders.isEmpty else { return }
        try transaction {
            for folder in folders {
                try upsertFolderNoTx(folder)
            }
        }
    }

    private func upsertItemNoTx(_ item: UserFolderItemEntity) throws {
        try run(
            "INSERT OR REPLACE INTO user_folder_item_table " +
                "(folderId, ownerUid, itemKey, itemType, targetId, title, subtitle, avatarUrl, previewImageUrl, metaJson, addedAt) " +
                "VALUES (?,?,?,?,?,?,?,?,?,?,?)",
            [
                .int(item.folderId), .int(item.ownerUid), .text(item.itemKey), .text(item.itemType),
                .text(item.targetId), .text(item.title), .text(item.subtitle), .text(item.avatarUrl),
                .text(item.previewImageUrl), .text(item.metaJson), .int(item.addedAt),
            ]
        )
    }

    func upsertFolderItem(_ item: UserFolderItemEntity) throws {
        try transaction {
            try upsertItemNoTx(item)
        }
    }

    func upsertFolderItems(_ items: [UserFolderItemEntity]) throws {
        guard !items.isEmpty else { return }
        try transaction {
            for item in items {
                try upsertItemNoTx(item)
            }
        }
    }

    func touchFolders(ownerUid: Int64, folderIds: [Int64], updatedAt: Int64) throws {
        guard !folderIds.isEmpty else { return }
        let placeholders = Array(repeating: "?", count: folderIds.count).joined(separator: ",")
        try run(
            "UPDATE user_folder_table SET updatedAt = ? WHERE ownerUid = ? AND id IN (\(placeholders))",
            [.int(updatedAt), .int(ownerUid)] + folderIds.map { SQLValue.int($0) }
        )
    }

    func deleteFolder(ownerUid: Int64, folderId: Int64) throws {
        try transaction {
            try run("DELETE FROM user_folder_table WHERE id = ? AND ownerUid = ?", [.int(folderId), .int(ownerUid)])
        }
    }

    func deleteFolderItem(ownerUid: Int64, folderId: Int64, itemKey: String) throws {
        try run(
            "DELETE FROM user_folder_item_table WHERE folderId = ? AND ownerUid = ? AND itemKey = ?",
            [.int(folderId), .int(ownerUid), .text(itemKey)]
        )
    }

    func replaceFolderOwnerSnapshot(
        ownerUid: Int64,
        folders: [UserFolderEntity],
        items: [UserFolderItemEntity]
    ) throws {
        try transaction {
            try run("DELETE FROM user_folder_item_table WHERE ownerUid = ?", [.int(ownerUid)])
            try run("DELETE FROM user_folder_table WHERE ownerUid = ?", [.int(ownerUid)])
            for folder in folders {
                try upsertFolderNoTx(folder)
            }
            for item in items {
                try upsertItemNoTx(item)
            }
        }
    }

    func replaceFolderWithItems(
        ownerUid: Int64,
        folder: UserFolderEntity,
        items: [UserFolderItemEntity]
    ) throws {
        try transaction {
            try upsertFolderNoTx(folder)
            try run("DELETE FROM user_folder_item_table WHERE folderId = ? AND ownerUid = ?", [.int(folder.id), .int(ownerUid)])
            for item in items {
                try upsertItemNoTx(item)
            }
        }
    }

    /// 原子更新某对象在本地的文件夹归属（1:1 对齐 Android `UserFolderDao.replaceItemMemberships`）：
    /// 1. 回填缺失的预览图/头像/元信息，防止跨文件夹移动时丢失富快照；
    /// 2. 过滤本地尚不存在的父文件夹 ID，避免外键约束异常，返回是否存在缺失父文件夹（供仓库补拉云端同步）；
    /// 3. 同步推进新增/移出所涉及文件夹的 `updatedAt`。
    @discardableResult
    func replaceItemMemberships(
        ownerUid: Int64,
        itemKey: String,
        targetFolderIds: [Int64],
        snapshot: FolderItemSnapshot,
        timestampMs: Int64
    ) throws -> Bool {
        try transaction {
            let existingRows = try listOwnerItemsByKey(ownerUid: ownerUid, itemKey: itemKey)
            var existingByFolder: [Int64: UserFolderItemEntity] = [:]
            for row in existingRows { existingByFolder[row.folderId] = row }

            let knownFolderIds = Set(try listFolderIds(ownerUid: ownerUid))
            var seen = Set<Int64>()
            let dedupedTargetIds = targetFolderIds.filter { seen.insert($0).inserted }
            let validTargetIds = dedupedTargetIds.filter { knownFolderIds.contains($0) }
            let hasMissingLocalFolder = validTargetIds.count != dedupedTargetIds.count

            let fallbackTitle = existingRows.first { !$0.title.isEmpty }?.title ?? ""
            let fallbackSubtitle = existingRows.first { !$0.subtitle.isEmpty }?.subtitle ?? ""
            let fallbackAvatar = existingRows.first { !$0.avatarUrl.isEmpty }?.avatarUrl ?? ""
            let fallbackPreview = existingRows.first { !$0.previewImageUrl.isEmpty }?.previewImageUrl ?? ""
            let fallbackMeta = existingRows.first { !$0.metaJson.isEmpty && $0.metaJson != "{}" }?.metaJson ?? "{}"

            let prevIds = Set(existingByFolder.keys)
            let nextIds = Set(validTargetIds)
            let touchedFolderIds = Array(prevIds.symmetricDifference(nextIds).filter { knownFolderIds.contains($0) })

            try run("DELETE FROM user_folder_item_table WHERE ownerUid = ? AND itemKey = ?", [.int(ownerUid), .text(itemKey)])

            for fid in validTargetIds {
                let prev = existingByFolder[fid]
                let resolvedTitle = !snapshot.title.isEmpty ? snapshot.title : (!(prev?.title.isEmpty ?? true) ? prev!.title : fallbackTitle)
                let resolvedSubtitle = !snapshot.subtitle.isEmpty ? snapshot.subtitle : (!(prev?.subtitle.isEmpty ?? true) ? prev!.subtitle : fallbackSubtitle)
                let resolvedAvatar = !snapshot.avatarUrl.isEmpty ? snapshot.avatarUrl : (!(prev?.avatarUrl.isEmpty ?? true) ? prev!.avatarUrl : fallbackAvatar)
                let resolvedPreview = !snapshot.previewImageUrl.isEmpty ? snapshot.previewImageUrl : (!(prev?.previewImageUrl.isEmpty ?? true) ? prev!.previewImageUrl : fallbackPreview)
                let resolvedMeta: String = {
                    if !snapshot.metaJson.isEmpty && snapshot.metaJson != "{}" { return snapshot.metaJson }
                    if let pm = prev?.metaJson, !pm.isEmpty && pm != "{}" { return pm }
                    return fallbackMeta
                }()

                try upsertItemNoTx(UserFolderItemEntity(
                    folderId: fid,
                    ownerUid: ownerUid,
                    itemKey: itemKey,
                    itemType: snapshot.itemType.apiValue,
                    targetId: snapshot.targetId,
                    title: resolvedTitle,
                    subtitle: resolvedSubtitle,
                    avatarUrl: resolvedAvatar,
                    previewImageUrl: resolvedPreview,
                    metaJson: resolvedMeta,
                    addedAt: prev?.addedAt ?? timestampMs
                ))
            }

            if !touchedFolderIds.isEmpty {
                try touchFolders(ownerUid: ownerUid, folderIds: touchedFolderIds, updatedAt: timestampMs)
            }
            return hasMissingLocalFolder
        }
    }

    func purgeFolderOwner(ownerUid: Int64) throws {
        try transaction {
            try run("DELETE FROM user_folder_item_table WHERE ownerUid = ?", [.int(ownerUid)])
            try run("DELETE FROM user_folder_table WHERE ownerUid = ?", [.int(ownerUid)])
        }
    }

    // MARK: - Mirror Cross-Queries (`BookmarkMirrorDao` folder extensions)

    func findFollowingRowsByArtistIds(shelfKeys: [String], artistIds: [Int64]) throws -> [BookmarkMirrorEntity] {
        guard !shelfKeys.isEmpty, !artistIds.isEmpty else { return [] }
        let shelfPlaceholders = Array(repeating: "?", count: shelfKeys.count).joined(separator: ",")
        let idPlaceholders = Array(repeating: "?", count: artistIds.count).joined(separator: ",")
        let args = shelfKeys.map { SQLValue.text($0) } + artistIds.map { SQLValue.int($0) }
        return try query(
            "SELECT * FROM bookmark_mirror_table " +
                "WHERE shelfKey IN (\(shelfPlaceholders)) AND targetId IN (\(idPlaceholders)) " +
                "ORDER BY bookmarkSeq DESC",
            args,
            Self.readRow
        )
    }

    func findFollowingRowsForPicker(shelfKeys: [String]) throws -> [BookmarkMirrorEntity] {
        guard !shelfKeys.isEmpty else { return [] }
        let placeholders = Array(repeating: "?", count: shelfKeys.count).joined(separator: ",")
        return try query(
            "SELECT * FROM bookmark_mirror_table " +
                "WHERE shelfKey IN (\(placeholders)) " +
                "ORDER BY bookmarkSeq DESC, targetId DESC",
            shelfKeys.map { SQLValue.text($0) },
            Self.readRow
        )
    }

    func countUnfiledFollowingArtists(shelfKeys: [String], ownerUid: Int64) throws -> Int {
        guard !shelfKeys.isEmpty, ownerUid > 0 else { return 0 }
        let placeholders = Array(repeating: "?", count: shelfKeys.count).joined(separator: ",")
        let args = shelfKeys.map { SQLValue.text($0) } + [.int(ownerUid)]
        return try scalarInt(
            "SELECT COUNT(DISTINCT targetId) FROM bookmark_mirror_table " +
                "WHERE shelfKey IN (\(placeholders)) AND NOT EXISTS (" +
                "SELECT 1 FROM user_folder_item_table m " +
                "WHERE m.ownerUid = ? AND m.itemKey = ('artist:' || bookmark_mirror_table.targetId)" +
                ")",
            args
        )
    }

    func findMirroredTagSummaries(shelfKey: String, limit: Int = 160) throws -> [MirroredTagSummaryRow] {
        try query(
            "SELECT t.tagName, MIN(t.displayName), MAX(t.translatedName), COUNT(*), " +
                "(SELECT m.payloadJson FROM bookmark_mirror_table m " +
                "INNER JOIN bookmark_mirror_tag_table t2 " +
                "ON t2.shelfKey = m.shelfKey AND t2.targetId = m.targetId " +
                "WHERE t2.shelfKey = ? AND t2.tagName = t.tagName " +
                "ORDER BY m.bookmarkSeq DESC LIMIT 1) " +
                "FROM bookmark_mirror_tag_table t " +
                "WHERE t.shelfKey = ? " +
                "GROUP BY t.tagName " +
                "ORDER BY COUNT(*) DESC, MIN(t.displayName) ASC " +
                "LIMIT ?",
            [.text(shelfKey), .text(shelfKey), .int(Int64(limit))]
        ) { s in
            MirroredTagSummaryRow(
                tagName: Self.text(s, 0),
                displayName: Self.text(s, 1),
                translatedName: Self.text(s, 2),
                hitCount: Int(sqlite3_column_int64(s, 3)),
                samplePayloadJson: Self.optionalText(s, 4)
            )
        }
    }

    func findLatestPayloadForTag(shelfKey: String, tagNameLower: String) throws -> String? {
        try query(
            "SELECT m.payloadJson FROM bookmark_mirror_table m " +
                "INNER JOIN bookmark_mirror_tag_table t " +
                "ON t.shelfKey = m.shelfKey AND t.targetId = m.targetId " +
                "WHERE t.shelfKey = ? AND t.tagName = ? " +
                "ORDER BY m.bookmarkSeq DESC LIMIT 1",
            [.text(shelfKey), .text(tagNameLower)]
        ) { Self.optionalText($0, 0) }.first ?? nil
    }

    // MARK: - Row Decoders

    private static func readFolder(_ s: OpaquePointer) -> UserFolderEntity {
        UserFolderEntity(
            id: sqlite3_column_int64(s, 0),
            ownerUid: sqlite3_column_int64(s, 1),
            name: text(s, 2),
            description: text(s, 3),
            colorHex: text(s, 4),
            material: Int(sqlite3_column_int64(s, 5)),
            sortOrder: Int(sqlite3_column_int64(s, 6)),
            createdAt: sqlite3_column_int64(s, 7),
            updatedAt: sqlite3_column_int64(s, 8)
        )
    }

    private static func readFolderItem(_ s: OpaquePointer) -> UserFolderItemEntity {
        UserFolderItemEntity(
            folderId: sqlite3_column_int64(s, 0),
            ownerUid: sqlite3_column_int64(s, 1),
            itemKey: text(s, 2),
            itemType: text(s, 3),
            targetId: text(s, 4),
            title: text(s, 5),
            subtitle: text(s, 6),
            avatarUrl: text(s, 7),
            previewImageUrl: text(s, 8),
            metaJson: text(s, 9),
            addedAt: sqlite3_column_int64(s, 10)
        )
    }
}
