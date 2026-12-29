import Foundation
import Observation

/// 统一自定义文件夹仓库（#1463，1:1 移植自 Android `UserFolderRepository.kt`）。
///
/// 云端 `/v1/folders` 为真源；本地 SQLite（`user_folder_table` / `user_folder_item_table`）为账号隔离镜像缓存。
/// 一个文件夹内可同时归类已关注画师（`artist`）、画单（`artlist`）与 Pixiv 收藏标签（`bookmark_tag`）。
actor UserFolderRepository {
    static let maxPreviewCards = 5
    private static let syncCooldownMs: Int64 = 20_000
    private static let batchChunkSize = 150
    private static let fallbackFollowingMaxPages = 5
    private static let bookmarkTagMaxPages = 10

    static let shared = UserFolderRepository()

    private let db: BookmarkMirrorDatabase
    private let api: any UserFolderAPIProtocol
    private let currentUidProvider: @Sendable () -> Int64
    private let artlistAPI: ArtlistAPI
    private let pixivAPIProvider: @Sendable () -> PixivAPI

    private var lastSyncedAtByUid: [Int64: Int64] = [:]
    private var inFlightSyncs: [Int64: Task<Result<Void, Error>, Never>] = [:]

    init(
        db: BookmarkMirrorDatabase = .shared,
        api: any UserFolderAPIProtocol = UserFolderAPI(),
        artlistAPI: ArtlistAPI = ArtlistAPI(),
        currentUidProvider: @escaping @Sendable () -> Int64 = {
            KeychainTokenStore.shared.load()?.user?.id ?? 0
        },
        pixivAPIProvider: @escaping @Sendable () -> PixivAPI = {
            PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
        }
    ) {
        self.db = db
        self.api = api
        self.artlistAPI = artlistAPI
        self.currentUidProvider = currentUidProvider
        self.pixivAPIProvider = pixivAPIProvider
    }

    private func nowMs() -> Int64 {
        Int64(Date().timeIntervalSince1970 * 1000)
    }

    private func currentUid() -> Int64 {
        currentUidProvider()
    }

    private func userShelfKeys(ownerUid: Int64) -> [String] {
        [
            BookmarkShelf(ownerUid: ownerUid, contentType: .user, restrict: .public).key,
            BookmarkShelf(ownerUid: ownerUid, contentType: .user, restrict: .private).key,
        ]
    }

    private func bookmarkShelfKey(ownerUid: Int64, workType: String, restrict: String) -> String {
        let ct: MirrorContentType = workType.caseInsensitiveCompare("novel") == .orderedSame ? .novel : .illust
        let r: MirrorRestrict = restrict.caseInsensitiveCompare("private") == .orderedSame ? .private : .public
        return BookmarkShelf(ownerUid: ownerUid, contentType: ct, restrict: r).key
    }

    // MARK: - Local Mirror Reads

    struct LocalSnapshot: Sendable {
        let ownerUid: Int64
        let summaries: [UserFolderSummary]
        let itemsByFolder: [Int64: [UserFolderItemEntity]]
        let artistBadges: [Int64: [FolderBadge]]
        let artlistBadges: [String: [FolderBadge]]
        let tagBadges: [String: [FolderBadge]]
        let distinctItemCount: Int
        let unfiledArtistCount: Int
    }

    func loadLocalSnapshot(ownerUid: Int64? = nil) async -> LocalSnapshot {
        let uid = ownerUid ?? currentUid()
        guard uid > 0 else {
            return LocalSnapshot(
                ownerUid: 0, summaries: [], itemsByFolder: [:],
                artistBadges: [:], artlistBadges: [:], tagBadges: [:],
                distinctItemCount: 0, unfiledArtistCount: 0
            )
        }
        do {
            let folders = try await db.listFolders(ownerUid: uid)
            let items = try await db.listOwnerFolderItems(ownerUid: uid)
            let itemsByFolder = Dictionary(grouping: items, by: \.folderId)
            let summaries = folders.map { folder in
                Self.buildSummary(folder: folder, items: itemsByFolder[folder.id] ?? [])
            }
            let artistRows = try await db.listFolderBadges(ownerUid: uid, itemType: FolderItemType.artist.apiValue)
            var artistBadges: [Int64: [FolderBadge]] = [:]
            for row in artistRows {
                guard let aid = Int64(row.targetId) else { continue }
                artistBadges[aid, default: []].append(
                    FolderBadge(folderId: row.folderId, name: row.folderName, colorHex: row.colorHex, material: FolderMaterial.fromCode(row.material))
                )
            }
            let artlistRows = try await db.listFolderBadges(ownerUid: uid, itemType: FolderItemType.artlist.apiValue)
            var artlistBadges: [String: [FolderBadge]] = [:]
            for row in artlistRows {
                artlistBadges[row.itemKey, default: []].append(
                    FolderBadge(folderId: row.folderId, name: row.folderName, colorHex: row.colorHex, material: FolderMaterial.fromCode(row.material))
                )
            }
            let tagRows = try await db.listFolderBadges(ownerUid: uid, itemType: FolderItemType.bookmarkTag.apiValue)
            var tagBadges: [String: [FolderBadge]] = [:]
            for row in tagRows {
                tagBadges[row.itemKey, default: []].append(
                    FolderBadge(folderId: row.folderId, name: row.folderName, colorHex: row.colorHex, material: FolderMaterial.fromCode(row.material))
                )
            }
            let distinctCount = try await db.distinctFolderItemCount(ownerUid: uid)
            let unfiled = try await db.countUnfiledFollowingArtists(shelfKeys: userShelfKeys(ownerUid: uid), ownerUid: uid)
            return LocalSnapshot(
                ownerUid: uid,
                summaries: summaries,
                itemsByFolder: itemsByFolder,
                artistBadges: artistBadges,
                artlistBadges: artlistBadges,
                tagBadges: tagBadges,
                distinctItemCount: distinctCount,
                unfiledArtistCount: unfiled
            )
        } catch {
            return LocalSnapshot(
                ownerUid: uid, summaries: [], itemsByFolder: [:],
                artistBadges: [:], artlistBadges: [:], tagBadges: [:],
                distinctItemCount: 0, unfiledArtistCount: 0
            )
        }
    }

    func countUnfiledFollowingArtists(ownerUid: Int64? = nil) async -> Int {
        let uid = ownerUid ?? currentUid()
        guard uid > 0 else { return 0 }
        return (try? await db.countUnfiledFollowingArtists(shelfKeys: userShelfKeys(ownerUid: uid), ownerUid: uid)) ?? 0
    }

    func listItemFolderIds(itemKey: String, ownerUid: Int64? = nil) async -> Set<Int64> {
        let uid = ownerUid ?? currentUid()
        guard uid > 0, !itemKey.isEmpty else { return [] }
        return Set((try? await db.listItemFolderIds(ownerUid: uid, itemKey: itemKey)) ?? [])
    }

    func listFolderItemKeys(folderId: Int64, ownerUid: Int64? = nil) async -> Set<String> {
        let uid = ownerUid ?? currentUid()
        guard uid > 0, folderId > 0 else { return [] }
        return Set(((try? await db.listFolderItems(ownerUid: uid, folderId: folderId)) ?? []).map(\.itemKey))
    }

    func findFolder(folderId: Int64, ownerUid: Int64? = nil) async -> UserFolderEntity? {
        let uid = ownerUid ?? currentUid()
        guard uid > 0, folderId > 0 else { return nil }
        return try? await db.findFolder(ownerUid: uid, folderId: folderId)
    }

    // MARK: - Cloud Sync & Mutations

    /// 拉取云端全部文件夹与成员快照并原子写入本地 SQLite 镜像（20s 单飞冷却，`force = true` 强制刷新）。
    func syncFromServer(ownerUid: Int64? = nil, force: Bool = false) async -> Result<Void, Error> {
        let uid = ownerUid ?? currentUid()
        guard uid > 0 else { return .success(()) }

        if !force, let last = lastSyncedAtByUid[uid], nowMs() - last < Self.syncCooldownMs {
            return .success(())
        }
        if let existing = inFlightSyncs[uid] {
            return await existing.value
        }

        let task = Task<Result<Void, Error>, Never> {
            do {
                guard uid == self.currentUid() else { return .success(()) }
                let payload = try await self.api.list(uid: uid, includeItems: 1)
                if uid != self.currentUid() || payload.folders.contains(where: { $0.uid > 0 && $0.uid != uid }) {
                    return .success(())
                }
                let folderEntities = payload.folders.map { $0.toEntity(ownerUid: uid) }
                let itemEntities = payload.folders.flatMap { dto -> [UserFolderItemEntity] in
                    let source = dto.items ?? dto.previewCards
                    return source.map { $0.toEntity(folderId: dto.id, ownerUid: uid) }
                }
                try await self.db.replaceFolderOwnerSnapshot(ownerUid: uid, folders: folderEntities, items: itemEntities)
                self.setLastSynced(uid: uid)
                return .success(())
            } catch {
                return .failure(error)
            }
        }
        inFlightSyncs[uid] = task
        let result = await task.value
        inFlightSyncs[uid] = nil
        return result
    }

    private func setLastSynced(uid: Int64) {
        lastSyncedAtByUid[uid] = nowMs()
    }

    func syncFolderDetail(folderId: Int64, ownerUid: Int64? = nil) async -> Result<UserFolderSummary, Error> {
        let uid = ownerUid ?? currentUid()
        guard uid > 0, folderId > 0 else {
            return .failure(FolderAPIError(code: "invalid_parameter", httpStatus: 400, message: FolderCopy.current("folders_err_invalid_folder")))
        }
        do {
            try requireUid(uid)
            let detail: FolderDetailResponse
            do {
                detail = try await api.get(folderId: folderId, uid: uid)
            } catch let apiErr as FolderAPIError where apiErr.code == "folder_not_found" {
                try? await db.deleteFolder(ownerUid: uid, folderId: folderId)
                throw apiErr
            }
            try requireUid(uid)
            if detail.folder.uid > 0 && detail.folder.uid != uid {
                throw FolderAPIError(code: "uid_forbidden", httpStatus: 403, message: FolderCopy.current("folders_err_account_switched"))
            }
            let folderEntity = detail.folder.toEntity(ownerUid: uid)
            let itemEntities = detail.items.map { $0.toEntity(folderId: folderEntity.id, ownerUid: uid) }
            try await db.replaceFolderWithItems(ownerUid: uid, folder: folderEntity, items: itemEntities)
            return .success(Self.buildSummary(folder: folderEntity, items: itemEntities))
        } catch {
            return .failure(error)
        }
    }

    func createFolder(
        name: String,
        description: String = "",
        colorHex: String = "",
        material: FolderMaterial = .solid,
        requestId: String = UUID().uuidString.lowercased(),
        ownerUid: Int64? = nil
    ) async -> Result<UserFolderEntity, Error> {
        let uid = ownerUid ?? currentUid()
        do {
            try requireUid(uid)
            let dto = try await api.create(
                uid: uid,
                body: FolderCreateRequest(
                    name: name.trimmingCharacters(in: .whitespacesAndNewlines),
                    description: description.trimmingCharacters(in: .whitespacesAndNewlines),
                    colorHex: colorHex.trimmingCharacters(in: .whitespacesAndNewlines),
                    material: material.code,
                    requestId: requestId
                )
            )
            try requireUid(uid)
            let entity = dto.toEntity(ownerUid: uid)
            try await db.upsertFolder(entity)
            return .success(entity)
        } catch {
            return .failure(error)
        }
    }

    func updateFolder(
        folderId: Int64,
        name: String? = nil,
        description: String? = nil,
        colorHex: String? = nil,
        material: FolderMaterial? = nil,
        sortOrder: Int? = nil,
        ownerUid: Int64? = nil
    ) async -> Result<UserFolderEntity, Error> {
        let uid = ownerUid ?? currentUid()
        do {
            try requireUid(uid)
            let dto = try await api.update(
                folderId: folderId,
                uid: uid,
                body: FolderUpdateRequest(
                    name: name?.trimmingCharacters(in: .whitespacesAndNewlines),
                    description: description?.trimmingCharacters(in: .whitespacesAndNewlines),
                    colorHex: colorHex?.trimmingCharacters(in: .whitespacesAndNewlines),
                    material: material?.code,
                    sortOrder: sortOrder
                )
            )
            try requireUid(uid)
            let entity = dto.toEntity(ownerUid: uid)
            try await db.upsertFolder(entity)
            return .success(entity)
        } catch {
            return .failure(error)
        }
    }

    func deleteFolder(folderId: Int64, ownerUid: Int64? = nil) async -> Result<Void, Error> {
        let uid = ownerUid ?? currentUid()
        do {
            try requireUid(uid)
            _ = try await api.delete(folderId: folderId, uid: uid)
            try requireUid(uid)
            try await db.deleteFolder(ownerUid: uid, folderId: folderId)
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    func reorderFolders(orderedIds: [Int64], ownerUid: Int64? = nil) async -> Result<Void, Error> {
        let uid = ownerUid ?? currentUid()
        do {
            try requireUid(uid)
            let resp = try await api.reorder(uid: uid, body: FolderReorderRequest(folderIds: orderedIds))
            try requireUid(uid)
            let entities = resp.folders.map { $0.toEntity(ownerUid: uid) }
            if !entities.isEmpty {
                try await db.upsertFolders(entities)
            }
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    func updateFolderItems(
        folderId: Int64,
        add: [FolderItemSnapshot] = [],
        removeKeys: [String] = [],
        ownerUid: Int64? = nil
    ) async -> Result<UserFolderSummary, Error> {
        let uid = ownerUid ?? currentUid()
        do {
            try requireUid(uid)
            let enrichedAdd = await enrichSnapshotsWithLocalPreviews(ownerUid: uid, snapshots: add)
            let addPayloads = enrichedAdd.map { $0.toApiPayload() }
            var seenRemove = Set<String>()
            let dedupedRemove = removeKeys.filter { seenRemove.insert($0).inserted }

            // 单次请求遵循后端 MAX_BATCH_ITEMS=200 上限；超出时按 ≤150 分批（先删后增以释放容量）。
            var latestDetail: FolderDetailResponse?
            if addPayloads.count + dedupedRemove.count <= Self.batchChunkSize {
                latestDetail = try await api.updateItems(
                    folderId: folderId,
                    uid: uid,
                    body: FolderUpdateItemsRequest(add: addPayloads, removeKeys: dedupedRemove)
                )
            } else {
                for chunk in dedupedRemove.chunked(into: Self.batchChunkSize) {
                    try requireUid(uid)
                    latestDetail = try await api.updateItems(
                        folderId: folderId,
                        uid: uid,
                        body: FolderUpdateItemsRequest(add: [], removeKeys: chunk)
                    )
                }
                for chunk in addPayloads.chunked(into: Self.batchChunkSize) {
                    try requireUid(uid)
                    latestDetail = try await api.updateItems(
                        folderId: folderId,
                        uid: uid,
                        body: FolderUpdateItemsRequest(add: chunk, removeKeys: [])
                    )
                }
            }

            let detail: FolderDetailResponse
            if let latestDetail {
                detail = latestDetail
            } else {
                detail = try await api.get(folderId: folderId, uid: uid)
            }
            try requireUid(uid)
            let folderEntity = detail.folder.toEntity(ownerUid: uid)
            let itemEntities = detail.items.map { $0.toEntity(folderId: folderEntity.id, ownerUid: uid) }
            try await db.replaceFolderWithItems(ownerUid: uid, folder: folderEntity, items: itemEntities)
            return .success(Self.buildSummary(folder: folderEntity, items: itemEntities))
        } catch {
            return .failure(error)
        }
    }

    func removeItemFromFolder(
        folderId: Int64,
        itemKey: String,
        ownerUid: Int64? = nil
    ) async -> Result<Void, Error> {
        let uid = ownerUid ?? currentUid()
        do {
            try requireUid(uid)
            _ = try await api.removeItem(folderId: folderId, uid: uid, itemKey: itemKey)
            try requireUid(uid)
            let now = nowMs()
            try await db.deleteFolderItem(ownerUid: uid, folderId: folderId, itemKey: itemKey)
            try await db.touchFolders(ownerUid: uid, folderIds: [folderId], updatedAt: now)
            return .success(())
        } catch {
            return .failure(error)
        }
    }

    func restoreItemToFolder(
        folderId: Int64,
        snapshot: FolderItemSnapshot,
        ownerUid: Int64? = nil
    ) async -> Result<UserFolderSummary, Error> {
        await updateFolderItems(folderId: folderId, add: [snapshot], removeKeys: [], ownerUid: ownerUid)
    }

    func setItemFolders(
        snapshot: FolderItemSnapshot,
        targetFolderIds: [Int64],
        ownerUid: Int64? = nil
    ) async -> Result<Set<Int64>, Error> {
        let uid = ownerUid ?? currentUid()
        do {
            try requireUid(uid)
            let enriched = await enrichSnapshotsWithLocalPreviews(ownerUid: uid, snapshots: [snapshot]).first ?? snapshot
            var seen = Set<Int64>()
            let dedupedIds = targetFolderIds.filter { seen.insert($0).inserted }
            let resp = try await api.setItemMemberships(
                uid: uid,
                body: FolderItemMembershipsRequest(
                    item: enriched.toApiPayload(),
                    itemKey: nil,
                    folderIds: dedupedIds
                )
            )
            try requireUid(uid)
            let resolvedKey = resp.itemKey.isEmpty ? enriched.itemKey : resp.itemKey
            let needsFullSync = try await db.replaceItemMemberships(
                ownerUid: uid,
                itemKey: resolvedKey,
                targetFolderIds: resp.folderIds,
                snapshot: enriched,
                timestampMs: nowMs()
            )
            if needsFullSync {
                _ = await syncFromServer(ownerUid: uid, force: true)
            }
            return .success(Set(resp.folderIds))
        } catch {
            return .failure(error)
        }
    }

    func purgeOwner(_ ownerUid: Int64) async {
        guard ownerUid > 0 else { return }
        lastSyncedAtByUid.removeValue(forKey: ownerUid)
        inFlightSyncs[ownerUid]?.cancel()
        inFlightSyncs[ownerUid] = nil
        try? await db.purgeFolderOwner(ownerUid: ownerUid)
    }

    // MARK: - Hydration & Unified Candidate Loaders

    func hydrateArtistUserPreviews(
        items: [UserFolderItemEntity],
        ownerUid: Int64? = nil
    ) async -> [Int64: UserPreview] {
        let uid = ownerUid ?? currentUid()
        let artistItems = items.filter { $0.type == .artist }
        guard !artistItems.isEmpty else { return [:] }
        var seenIds = Set<Int64>()
        let artistIds = artistItems.compactMap(\.numericTargetId).filter { seenIds.insert($0).inserted }

        var mirroredById: [Int64: UserPreview] = [:]
        if uid > 0, !artistIds.isEmpty {
            let shelves = userShelfKeys(ownerUid: uid)
            let decoder = JSONDecoder()
            for chunk in artistIds.chunked(into: 400) {
                if let rows = try? await db.findFollowingRowsByArtistIds(shelfKeys: shelves, artistIds: chunk) {
                    for row in rows {
                        guard mirroredById[row.targetId] == nil else { continue }
                        if let parsed = try? decoder.decode(UserPreview.self, from: Data(row.payloadJson.utf8)) {
                            mirroredById[row.targetId] = parsed
                        }
                    }
                }
            }
        }

        var result: [Int64: UserPreview] = [:]
        for item in artistItems {
            guard let artistId = item.numericTargetId else { continue }
            result[artistId] = mirroredById[artistId] ?? Self.syntheticUserPreview(item: item, artistId: artistId)
        }
        return result
    }

    func loadFollowedArtistCandidates(ownerUid: Int64? = nil) async -> Result<[FolderPickerCandidate], Error> {
        let uid = ownerUid ?? currentUid()
        guard uid > 0 else { return .success([]) }
        let shelves = userShelfKeys(ownerUid: uid)
        if let rows = try? await db.findFollowingRowsForPicker(shelfKeys: shelves), !rows.isEmpty {
            var seen = Set<Int64>()
            var candidates: [FolderPickerCandidate] = []
            candidates.reserveCapacity(rows.count)
            let decoder = JSONDecoder()
            for row in rows {
                guard seen.insert(row.targetId).inserted else { continue }
                let snapshot: FolderItemSnapshot
                if let preview = try? decoder.decode(UserPreview.self, from: Data(row.payloadJson.utf8)) {
                    snapshot = FolderItemSnapshot.fromUserPreview(preview)
                } else {
                    snapshot = FolderItemSnapshot.fromArtist(
                        artistId: row.targetId,
                        name: row.authorName.isEmpty ? "ID \(row.targetId)" : row.authorName
                    )
                }
                candidates.append(FolderPickerCandidate(
                    snapshot: snapshot,
                    secondaryLabel: snapshot.subtitle,
                    badgeText: "",
                    searchText: "\(snapshot.title) \(snapshot.subtitle) \(snapshot.targetId)".lowercased()
                ))
            }
            return .success(candidates)
        }

        // 本地关注镜像为空时，兜底直拉 Pixiv 公开关注（不触碰悄悄关注，严守隐私边界）
        do {
            let pixiv = pixivAPIProvider()
            var seen = Set<Int64>()
            var candidates: [FolderPickerCandidate] = []
            var offset: Int? = nil
            var pages = 0
            while pages < Self.fallbackFollowingMaxPages {
                let resp = try await pixiv.userFollowing(uid, restrict: "public", offset: offset)
                let list = resp.userPreviews
                if list.isEmpty { break }
                for preview in list {
                    let user = preview.user
                    guard user.id > 0, seen.insert(user.id).inserted else { continue }
                    let snapshot = FolderItemSnapshot.fromUserPreview(preview)
                    candidates.append(FolderPickerCandidate(
                        snapshot: snapshot,
                        secondaryLabel: snapshot.subtitle,
                        badgeText: "",
                        searchText: "\(snapshot.title) \(snapshot.subtitle) \(snapshot.targetId)".lowercased()
                    ))
                }
                if (resp.nextUrl ?? "").isEmpty { break }
                offset = (offset ?? 0) + list.count
                pages += 1
            }
            return .success(candidates)
        } catch {
            return .failure(error)
        }
    }

    func loadArtlistCandidates(ownerUid: Int64? = nil, copy: FolderCopy = .current) async -> Result<[FolderPickerCandidate], Error> {
        let uid = ownerUid ?? currentUid()
        guard uid > 0 else { return .success([]) }
        var collectedOrder: [Int64] = []
        var collected: [Int64: Artlist] = [:]
        var succeededScopes = 0
        var lastError: Error?

        for scope in [ArtlistScope.mine, ArtlistScope.saved] {
            do {
                var before: Int64? = nil
                var pages = 0
                while pages < 4 {
                    let page = try await artlistAPI.lists(
                        uid: uid,
                        scope: scope,
                        before: before,
                        work: nil,
                        restriction: 2
                    )
                    for artlist in page.items {
                        if collected[artlist.id] == nil {
                            collected[artlist.id] = artlist
                            collectedOrder.append(artlist.id)
                        }
                    }
                    before = page.nextBefore
                    if before == nil || page.items.isEmpty { break }
                    pages += 1
                }
                succeededScopes += 1
            } catch {
                if error is CancellationError { return .failure(error) }
                lastError = error
            }
        }
        if succeededScopes == 0, let lastError {
            return .failure(lastError)
        }
        let candidates = collectedOrder.compactMap { id -> FolderPickerCandidate? in
            guard let artlist = collected[id] else { return nil }
            let snapshot = FolderItemSnapshot.fromArtlist(artlist, currentUid: uid)
            let badge = copy(artlist.uid == uid ? "folders_badge_artlist_mine" : "folders_badge_artlist_saved")
            return FolderPickerCandidate(
                snapshot: snapshot,
                secondaryLabel: "\(artlist.workCount) · \(artlist.ownerName)",
                badgeText: badge,
                searchText: "\(artlist.name) \(artlist.ownerName) \(artlist.description)".lowercased()
            )
        }
        return .success(candidates)
    }

    func loadBookmarkTagCandidates(ownerUid: Int64? = nil, copy: FolderCopy = .current) async -> Result<[FolderPickerCandidate], Error> {
        let uid = ownerUid ?? currentUid()
        guard uid > 0 else { return .success([]) }
        var keyOrder: [String] = []
        var byKey: [String: FolderPickerCandidate] = [:]

        let shelfConfigs: [(MirrorContentType, MirrorRestrict, String, String)] = [
            (.illust, .public, "illust", "public"),
            (.illust, .private, "illust", "private"),
            (.novel, .public, "novel", "public"),
            (.novel, .private, "novel", "private"),
        ]

        let pixiv = pixivAPIProvider()
        var pixivSucceeded = 0
        var lastPixivError: Error?

        // 1. 优先拉取真实 Pixiv 用户收藏标签（含翻页；未访问过悄悄书架时绝不静默请求悄悄接口）
        for (contentType, restrict, workType, restrictApi) in shelfConfigs {
            let shelfKey = BookmarkShelf(ownerUid: uid, contentType: contentType, restrict: restrict).key
            let allowPrivateFetch: Bool
            if restrict == .public {
                allowPrivateFetch = true
            } else {
                allowPrivateFetch = (try? await db.findState(shelfKey: shelfKey)) != nil
            }
            guard allowPrivateFetch else { continue }

            do {
                var collected: [BookmarkTag] = []
                let first: BookmarkTagsResponse = workType == "novel"
                    ? try await pixiv.userNovelBookmarkTags(uid, restrict: restrictApi)
                    : try await pixiv.userBookmarkTags(uid, restrict: restrictApi)
                collected.append(contentsOf: first.bookmarkTags)
                var nextUrl = first.nextUrl
                var pages = 1
                while let next = nextUrl, !next.isEmpty, pages < Self.bookmarkTagMaxPages {
                    guard let nextPage: BookmarkTagsResponse = try? await pixiv.nextPage(next) else { break }
                    collected.append(contentsOf: nextPage.bookmarkTags)
                    nextUrl = nextPage.nextUrl
                    pages += 1
                }
                pixivSucceeded += 1
                let badge = Self.buildBookmarkTagBadge(workType: workType, restrict: restrictApi, copy: copy)
                for tagBean in collected {
                    let tag = (tagBean.name ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
                    guard !tag.isEmpty else { continue }
                    let previewUrl = await findTopBookmarkPreviewUrl(tagName: tag, workType: workType, restrict: restrictApi, ownerUid: uid)
                    let count = max(0, tagBean.count ?? 0)
                    let translated = tagBean.translatedName ?? ""
                    let snapshot = FolderItemSnapshot.fromBookmarkTag(
                        tagName: tag,
                        workType: workType,
                        restrict: restrictApi,
                        count: count,
                        translatedName: translated,
                        previewImageUrl: previewUrl,
                        source: FolderItemKey.bookmarkTagSourcePixiv
                    )
                    if byKey[snapshot.itemKey] == nil {
                        var sub = ""
                        if !translated.isEmpty {
                            sub += translated
                            if count > 0 { sub += " · " }
                        }
                        if count > 0 { sub += "\(count)" }
                        keyOrder.append(snapshot.itemKey)
                        byKey[snapshot.itemKey] = FolderPickerCandidate(
                            snapshot: snapshot,
                            secondaryLabel: sub,
                            badgeText: badge,
                            searchText: "\(tag) \(translated) \(badge)".lowercased()
                        )
                    }
                }
            } catch {
                if error is CancellationError { return .failure(error) }
                lastPixivError = error
            }
        }

        // 2. 合并本地收藏镜像标签（同名以真实 Pixiv 收藏标签优先）
        var hasMirrorTags = false
        for (contentType, restrict, workType, restrictApi) in shelfConfigs {
            let shelfKey = BookmarkShelf(ownerUid: uid, contentType: contentType, restrict: restrict).key
            let localRows = (try? await db.findMirroredTagSummaries(shelfKey: shelfKey, limit: 160)) ?? []
            if !localRows.isEmpty { hasMirrorTags = true }
            let badge = Self.buildBookmarkTagBadge(workType: workType, restrict: restrictApi, copy: copy)
            for row in localRows {
                let tag = row.displayName.trimmingCharacters(in: .whitespacesAndNewlines)
                guard !tag.isEmpty else { continue }
                let previewUrl = Self.extractPreviewUrlFromPayload(row.samplePayloadJson, contentType: contentType)
                let snapshot = FolderItemSnapshot.fromBookmarkTag(
                    tagName: tag,
                    workType: workType,
                    restrict: restrictApi,
                    count: row.hitCount,
                    translatedName: row.translatedName,
                    previewImageUrl: previewUrl,
                    source: FolderItemKey.bookmarkTagSourceMirror
                )
                if byKey[snapshot.itemKey] == nil {
                    var sub = ""
                    if !row.translatedName.isEmpty { sub += "\(row.translatedName) · " }
                    sub += "\(row.hitCount)"
                    keyOrder.append(snapshot.itemKey)
                    byKey[snapshot.itemKey] = FolderPickerCandidate(
                        snapshot: snapshot,
                        secondaryLabel: sub,
                        badgeText: badge,
                        searchText: "\(tag) \(row.translatedName) \(badge)".lowercased()
                    )
                }
            }
        }

        if pixivSucceeded == 0, !hasMirrorTags, let lastPixivError {
            return .failure(lastPixivError)
        }
        return .success(keyOrder.compactMap { byKey[$0] })
    }

    func findTopBookmarkPreviewUrl(
        tagName: String,
        workType: String,
        restrict: String,
        ownerUid: Int64? = nil
    ) async -> String {
        let uid = ownerUid ?? currentUid()
        let trimmed = tagName.trimmingCharacters(in: .whitespacesAndNewlines)
        guard uid > 0, !trimmed.isEmpty else { return "" }
        let shelfKey = bookmarkShelfKey(ownerUid: uid, workType: workType, restrict: restrict)
        guard let payload = (try? await db.findLatestPayloadForTag(shelfKey: shelfKey, tagNameLower: trimmed.lowercased())) ?? nil else {
            return ""
        }
        let ct: MirrorContentType = workType.caseInsensitiveCompare("novel") == .orderedSame ? .novel : .illust
        return Self.extractPreviewUrlFromPayload(payload, contentType: ct)
    }

    // MARK: - Internal Helpers

    private func enrichSnapshotsWithLocalPreviews(
        ownerUid: Int64,
        snapshots: [FolderItemSnapshot]
    ) async -> [FolderItemSnapshot] {
        guard ownerUid > 0, !snapshots.isEmpty else { return snapshots }
        var seenArtistIds = Set<Int64>()
        let artistIdsNeedingPreview = snapshots
            .filter { $0.itemType == .artist && ($0.previewImageUrl.isEmpty || $0.avatarUrl.isEmpty) }
            .compactMap { Int64($0.targetId) }
            .filter { seenArtistIds.insert($0).inserted }

        var artistMirrorById: [Int64: FolderItemSnapshot] = [:]
        if !artistIdsNeedingPreview.isEmpty {
            let shelves = userShelfKeys(ownerUid: ownerUid)
            let decoder = JSONDecoder()
            for chunk in artistIdsNeedingPreview.chunked(into: 400) {
                if let rows = try? await db.findFollowingRowsByArtistIds(shelfKeys: shelves, artistIds: chunk) {
                    for row in rows {
                        guard artistMirrorById[row.targetId] == nil else { continue }
                        if let parsed = try? decoder.decode(UserPreview.self, from: Data(row.payloadJson.utf8)) {
                            artistMirrorById[row.targetId] = FolderItemSnapshot.fromUserPreview(parsed)
                        }
                    }
                }
            }
        }

        var output: [FolderItemSnapshot] = []
        output.reserveCapacity(snapshots.count)
        for snap in snapshots {
            var enriched = snap
            if snap.itemType == .artist && (snap.previewImageUrl.isEmpty || snap.avatarUrl.isEmpty),
               let aid = Int64(snap.targetId),
               let mirrored = artistMirrorById[aid] {
                if enriched.avatarUrl.isEmpty { enriched.avatarUrl = mirrored.avatarUrl }
                if enriched.previewImageUrl.isEmpty { enriched.previewImageUrl = mirrored.previewImageUrl }
                if enriched.subtitle.isEmpty { enriched.subtitle = mirrored.subtitle }
            } else if snap.itemType == .bookmarkTag && snap.previewImageUrl.isEmpty {
                let meta = FolderItemKey.parseBookmarkTagMeta(snap.metaJson)
                let preview = await findTopBookmarkPreviewUrl(
                    tagName: snap.targetId,
                    workType: meta.workType,
                    restrict: meta.restrict,
                    ownerUid: ownerUid
                )
                if !preview.isEmpty { enriched.previewImageUrl = preview }
            }
            output.append(enriched)
        }
        return output
    }

    private func requireUid(_ uid: Int64) throws {
        guard uid > 0 else {
            throw FolderAPIError(code: "auth_required", httpStatus: 401, message: FolderCopy.current("folders_err_auth_required"))
        }
        guard uid == currentUid() else {
            throw FolderAPIError(code: "uid_forbidden", httpStatus: 403, message: FolderCopy.current("folders_err_account_switched"))
        }
    }

    static func buildSummary(folder: UserFolderEntity, items: [UserFolderItemEntity]) -> UserFolderSummary {
        var artistCount = 0
        var artlistCount = 0
        var bookmarkTagCount = 0
        for item in items {
            switch item.type {
            case .artist: artistCount += 1
            case .artlist: artlistCount += 1
            case .bookmarkTag: bookmarkTagCount += 1
            }
        }
        return UserFolderSummary(
            folder: folder,
            itemCount: items.count,
            artistCount: artistCount,
            artlistCount: artlistCount,
            bookmarkTagCount: bookmarkTagCount,
            previewCards: Array(items.prefix(maxPreviewCards)).map { $0.toPreview() }
        )
    }

    private static func extractPreviewUrlFromPayload(_ payloadJson: String?, contentType: MirrorContentType) -> String {
        guard let payloadJson, !payloadJson.isEmpty, let data = payloadJson.data(using: .utf8) else { return "" }
        let decoder = JSONDecoder()
        if contentType == .novel {
            let novel = try? decoder.decode(Novel.self, from: data)
            return novel?.imageUrls?.medium ?? novel?.imageUrls?.squareMedium ?? ""
        } else {
            let illust = try? decoder.decode(Illust.self, from: data)
            return illust?.imageUrls?.medium ?? illust?.imageUrls?.squareMedium ?? ""
        }
    }

    private static func buildBookmarkTagBadge(workType: String, restrict: String, copy: FolderCopy) -> String {
        switch (workType == "novel", restrict == "private") {
        case (true, true): return copy("folders_badge_btag_novel_private")
        case (true, false): return copy("folders_badge_btag_novel_public")
        case (false, true): return copy("folders_badge_btag_illust_private")
        case (false, false): return copy("folders_badge_btag_illust_public")
        }
    }

    private static func syntheticUserPreview(item: UserFolderItemEntity, artistId: Int64) -> UserPreview {
        let cleanAccount = item.subtitle.hasPrefix("@") ? String(item.subtitle.dropFirst()) : item.subtitle
        let avatarUrls: ImageUrls? = item.avatarUrl.isEmpty ? nil : ImageUrls(
            url: nil, large: nil, medium: item.avatarUrl, original: nil,
            small: nil, squareMedium: nil, px170x170: nil, px50x50: nil
        )
        let user = PixivUser(
            id: artistId,
            name: item.title.isEmpty ? "ID \(artistId)" : item.title,
            account: cleanAccount.isEmpty ? nil : cleanAccount,
            profileImageUrls: avatarUrls,
            isFollowed: nil
        )
        return UserPreview(user: user, illusts: [], novels: [], isMuted: nil)
    }
}

private extension Array {
    func chunked(into size: Int) -> [[Element]] {
        guard size > 0 else { return [self] }
        var out: [[Element]] = []
        var idx = 0
        while idx < count {
            let end = Swift.min(idx + size, count)
            out.append(Array(self[idx..<end]))
            idx = end
        }
        return out
    }
}

// MARK: - MainActor Observable Store (Single UI Source of Truth)

@MainActor
@Observable
final class UserFolderStore {
    static let shared = UserFolderStore()

    private(set) var ownerUid: Int64 = 0
    private(set) var folders: [UserFolderSummary] = []
    private(set) var itemsByFolder: [Int64: [UserFolderItemEntity]] = [:]
    private(set) var artistBadges: [Int64: [FolderBadge]] = [:]
    private(set) var artlistBadges: [String: [FolderBadge]] = [:]
    private(set) var tagBadges: [String: [FolderBadge]] = [:]
    private(set) var distinctItemCount: Int = 0
    private(set) var unfiledArtistCount: Int = 0
    private(set) var syncing: Bool = false
    private(set) var initialSyncDone: Bool = false
    private(set) var lastSyncError: String? = nil

    @ObservationIgnored let repository: UserFolderRepository

    init(repository: UserFolderRepository = .shared) {
        self.repository = repository
    }

    var loggedIn: Bool { ownerUid > 0 }

    func activate(_ uid: Int64) {
        let changed = ownerUid != uid
        ownerUid = uid
        if uid <= 0 || changed {
            folders = []
            itemsByFolder = [:]
            artistBadges = [:]
            artlistBadges = [:]
            tagBadges = [:]
            distinctItemCount = 0
            unfiledArtistCount = 0
            syncing = false
            lastSyncError = nil
        }
        if uid <= 0 {
            initialSyncDone = true
            return
        }
        if changed {
            initialSyncDone = false
        }
        Task {
            await reloadLocal(ownerUid: uid)
        }
    }

    func purgeRemovedAccount(_ uid: Int64) {
        guard uid > 0 else { return }
        Task {
            await repository.purgeOwner(uid)
            if ownerUid == uid {
                activate(0)
            }
        }
    }

    func reloadLocal(ownerUid explicitUid: Int64? = nil) async {
        let uid = explicitUid ?? (ownerUid > 0 ? ownerUid : (KeychainTokenStore.shared.load()?.user?.id ?? 0))
        if uid != ownerUid { ownerUid = uid }
        let snap = await repository.loadLocalSnapshot(ownerUid: uid)
        guard snap.ownerUid == ownerUid else { return }
        folders = snap.summaries
        itemsByFolder = snap.itemsByFolder
        artistBadges = snap.artistBadges
        artlistBadges = snap.artlistBadges
        tagBadges = snap.tagBadges
        distinctItemCount = snap.distinctItemCount
        unfiledArtistCount = snap.unfiledArtistCount
        if !folders.isEmpty { initialSyncDone = true }
    }

    func refresh(force: Bool = true) async -> Result<Void, Error> {
        let keychainUid = KeychainTokenStore.shared.load()?.user?.id ?? 0
        let uid = keychainUid > 0 ? keychainUid : ownerUid
        if uid != ownerUid { activate(uid) }
        guard uid > 0 else {
            initialSyncDone = true
            return .success(())
        }
        await reloadLocal(ownerUid: uid)
        syncing = true
        defer {
            syncing = false
            initialSyncDone = true
        }
        let result = await repository.syncFromServer(ownerUid: uid, force: force)
        if case .failure(let err) = result {
            lastSyncError = err.localizedDescription
        } else {
            lastSyncError = nil
        }
        await reloadLocal(ownerUid: uid)
        return result
    }

    func refreshUnfiledCount() async {
        guard ownerUid > 0 else { return }
        unfiledArtistCount = await repository.countUnfiledFollowingArtists(ownerUid: ownerUid)
    }

    func folderSummary(id: Int64) -> UserFolderSummary? {
        folders.first { $0.id == id }
    }

    func items(in folderId: Int64) -> [UserFolderItemEntity] {
        itemsByFolder[folderId] ?? []
    }

    func folderIds(for itemKey: String) -> Set<Int64> {
        var ids = Set<Int64>()
        for (fid, items) in itemsByFolder where items.contains(where: { $0.itemKey == itemKey }) {
            ids.insert(fid)
        }
        return ids
    }

    func artistFolderCount(_ artistId: Int64) -> Int {
        artistBadges[artistId]?.count ?? 0
    }

    func syncFolderDetail(folderId: Int64) async -> Result<UserFolderSummary, Error> {
        let result = await repository.syncFolderDetail(folderId: folderId, ownerUid: ownerUid)
        await reloadLocal(ownerUid: ownerUid)
        return result
    }

    func createFolder(
        name: String,
        description: String = "",
        colorHex: String = "",
        material: FolderMaterial = .solid,
        requestId: String = UUID().uuidString.lowercased()
    ) async -> Result<UserFolderEntity, Error> {
        let result = await repository.createFolder(
            name: name,
            description: description,
            colorHex: colorHex,
            material: material,
            requestId: requestId,
            ownerUid: ownerUid
        )
        if case .success = result {
            await reloadLocal(ownerUid: ownerUid)
        }
        return result
    }

    func updateFolder(
        folderId: Int64,
        name: String? = nil,
        description: String? = nil,
        colorHex: String? = nil,
        material: FolderMaterial? = nil,
        sortOrder: Int? = nil
    ) async -> Result<UserFolderEntity, Error> {
        let result = await repository.updateFolder(
            folderId: folderId,
            name: name,
            description: description,
            colorHex: colorHex,
            material: material,
            sortOrder: sortOrder,
            ownerUid: ownerUid
        )
        if case .success = result {
            await reloadLocal(ownerUid: ownerUid)
        }
        return result
    }

    func deleteFolder(folderId: Int64) async -> Result<Void, Error> {
        let result = await repository.deleteFolder(folderId: folderId, ownerUid: ownerUid)
        if case .success = result {
            await reloadLocal(ownerUid: ownerUid)
        }
        return result
    }

    func moveFolder(folderId: Int64, delta: Int) async -> Result<Void, Error> {
        let ordered = folders.sorted { a, b in
            if a.folder.sortOrder != b.folder.sortOrder { return a.folder.sortOrder < b.folder.sortOrder }
            if a.folder.updatedAt != b.folder.updatedAt { return a.folder.updatedAt > b.folder.updatedAt }
            return a.id > b.id
        }
        guard let idx = ordered.firstIndex(where: { $0.id == folderId }) else { return .success(()) }
        let targetIdx = max(0, min(ordered.count - 1, idx + delta))
        guard targetIdx != idx else { return .success(()) }
        var reordered = ordered.map(\.id)
        let moved = reordered.remove(at: idx)
        reordered.insert(moved, at: targetIdx)
        let result = await repository.reorderFolders(orderedIds: reordered, ownerUid: ownerUid)
        if case .success = result {
            await reloadLocal(ownerUid: ownerUid)
        }
        return result
    }

    func updateFolderItems(
        folderId: Int64,
        add: [FolderItemSnapshot] = [],
        removeKeys: [String] = []
    ) async -> Result<UserFolderSummary, Error> {
        let result = await repository.updateFolderItems(
            folderId: folderId,
            add: add,
            removeKeys: removeKeys,
            ownerUid: ownerUid
        )
        if case .success = result {
            await reloadLocal(ownerUid: ownerUid)
        }
        return result
    }

    func removeItemFromFolder(folderId: Int64, itemKey: String) async -> Result<Void, Error> {
        let result = await repository.removeItemFromFolder(folderId: folderId, itemKey: itemKey, ownerUid: ownerUid)
        if case .success = result {
            await reloadLocal(ownerUid: ownerUid)
        }
        return result
    }

    func restoreItemToFolder(folderId: Int64, snapshot: FolderItemSnapshot) async -> Result<UserFolderSummary, Error> {
        let result = await repository.restoreItemToFolder(folderId: folderId, snapshot: snapshot, ownerUid: ownerUid)
        if case .success = result {
            await reloadLocal(ownerUid: ownerUid)
        }
        return result
    }

    func setItemFolders(snapshot: FolderItemSnapshot, targetFolderIds: [Int64]) async -> Result<Set<Int64>, Error> {
        let result = await repository.setItemFolders(snapshot: snapshot, targetFolderIds: targetFolderIds, ownerUid: ownerUid)
        if case .success = result {
            await reloadLocal(ownerUid: ownerUid)
        }
        return result
    }

    /// 供测试和 SwiftUI 预览直接注入状态（不触碰全局网络/SQLite）。
    func seedForPreview(
        ownerUid: Int64 = 1001,
        folders: [UserFolderSummary],
        itemsByFolder: [Int64: [UserFolderItemEntity]] = [:],
        unfiledArtistCount: Int = 0
    ) {
        self.ownerUid = ownerUid
        self.folders = folders
        self.itemsByFolder = itemsByFolder
        self.unfiledArtistCount = unfiledArtistCount
        var distinctKeys = Set<String>()
        var aBadges: [Int64: [FolderBadge]] = [:]
        for summary in folders {
            let badge = FolderBadge(folderId: summary.id, name: summary.name, colorHex: summary.colorHex, material: summary.material)
            for item in (itemsByFolder[summary.id] ?? []) {
                distinctKeys.insert(item.itemKey)
                if item.type == .artist, let aid = item.numericTargetId {
                    aBadges[aid, default: []].append(badge)
                }
            }
            for card in summary.previewCards {
                distinctKeys.insert(card.itemKey)
            }
        }
        self.artistBadges = aBadges
        self.distinctItemCount = max(distinctKeys.count, folders.reduce(0) { $0 + $1.itemCount })
        self.initialSyncDone = true
        self.syncing = false
    }
}
