import XCTest
import SwiftUI
import UIKit
@testable import Shaft_iOS

final class UserFoldersTests: XCTestCase {

    // MARK: - 1. SkeuomorphicFolderMathTest (1:1 port of Android JVM math tests)

    func testColorPresetsParseAndGuaranteeWCAGContrast() {
        let sampleColors: [UInt32] = FolderColorPresets.all.compactMap { FolderColorPresets.parseHexOrNull($0.hex) }
            + [0xFFFF_FFFF, 0xFF00_0000, 0xFFFE_E65E, 0xFF03_D0BF]

        XCTAssertNil(FolderColorPresets.parseHexOrNull(""))
        XCTAssertNil(FolderColorPresets.parseHexOrNull("#12345"))
        XCTAssertNotNil(FolderColorPresets.parseHexOrNull("#5227FF"))
        XCTAssertEqual(FolderColorPresets.all.count, 9)

        for base in sampleColors {
            for isDark in [false, true] {
                let p = FolderColorPalette.derive(baseColor: base, isDarkSurface: isDark)
                let fgOpaque = compositeOver(fg: p.tabInkColor, bg: p.insideTop)
                let ratio = FolderColorPalette.contrastRatio(fgOpaque, p.insideTop)
                XCTAssertGreaterThanOrEqual(
                    ratio, 4.5,
                    "tab ink contrast too low (\(String(format: "%.2f", ratio))) for base=0x\(String(base, radix: 16)) dark=\(isDark)"
                )
            }
        }
    }

    func testFolderGeometryAspectRatioAndTabClamping() {
        let gNarrow = FolderGeometry.compute(left: 10, top: 20, width: 224, preferredTabTextWidth: 4)
        XCTAssertEqual(gNarrow.bodyW, 224, accuracy: 0.01)
        XCTAssertEqual(gNarrow.bodyH, 176, accuracy: 0.01)
        XCTAssertEqual(gNarrow.tabH, 20, accuracy: 0.01)
        XCTAssertEqual(gNarrow.shoulder, 15, accuracy: 0.01)
        XCTAssertGreaterThanOrEqual(gNarrow.tabW, 224 * 0.34 - 0.01)

        let gWide = FolderGeometry.compute(left: 0, top: 0, width: 224, preferredTabTextWidth: 500)
        XCTAssertLessThanOrEqual(gWide.tabW, 224 * 0.62 + 0.01)
        XCTAssertEqual(gWide.perspectiveDepth, 224 * 5, accuracy: 0.01)
    }

    func testCardPosesFloorClampAndOpenFanSpread() {
        let g = FolderGeometry.compute(left: 0, top: 0, width: 224)
        let floor = g.bodyH * 0.14

        for i in 0..<5 {
            let rest = FolderPoseMath.targetCardPose(index: i, count: 5, state: .rest, geometry: g)
            let peek = FolderPoseMath.targetCardPose(index: i, count: 5, state: .peek, geometry: g)
            let open = FolderPoseMath.targetCardPose(index: i, count: 5, state: .open, geometry: g)

            XCTAssertLessThanOrEqual(rest.y, floor + 0.01, "rest card \(i) poked out floor")
            XCTAssertLessThan(peek.y, rest.y, "peek card \(i) should rise above rest")
            XCTAssertLessThan(open.y, -g.bodyH * 0.30, "open card \(i) should lift above pocket")
        }

        let leftCard = FolderPoseMath.targetCardPose(index: 0, count: 5, state: .open, geometry: g)
        let rightCard = FolderPoseMath.targetCardPose(index: 4, count: 5, state: .open, geometry: g)
        XCTAssertLessThan(leftCard.x, -g.bodyW * 0.35)
        XCTAssertGreaterThan(rightCard.x, g.bodyW * 0.35)
        XCTAssertLessThan(leftCard.rotationDeg, 0)
        XCTAssertGreaterThan(rightCard.rotationDeg, 0)
    }

    func testFlapDynamicLightingBounds() {
        let rest = FolderPoseMath.computeFlapLighting(angleDeg: FolderPoseMath.angleRest)
        XCTAssertEqual(rest.glintAlpha, 0, accuracy: 0.001)
        XCTAssertEqual(rest.dimAlpha, 0, accuracy: 0.001)

        let open = FolderPoseMath.computeFlapLighting(angleDeg: FolderPoseMath.angleOpen)
        XCTAssertGreaterThanOrEqual(open.glintAlpha, 0)
        XCTAssertLessThanOrEqual(open.glintAlpha, 0.18)
        XCTAssertGreaterThan(open.dimAlpha, 0.15)
        XCTAssertLessThanOrEqual(open.dimAlpha, 0.50)
    }

    func testSpringEngineSettlesDelaysFlapOnCloseAndNeverOvershootsZero() {
        let g = FolderGeometry.compute(left: 0, top: 0, width: 224)
        let engine = FolderSpringEngine(bounce: 0.26, maxCards: 5)

        engine.setState(.rest, cardCount: 4, geometry: g, animate: false)
        XCTAssertTrue(engine.isSettled())
        XCTAssertEqual(engine.flapAngle.value, 0, accuracy: 0.01)

        engine.setState(.open, cardCount: 4, geometry: g, animate: true)
        XCTAssertFalse(engine.isSettled())
        var openSteps = 0
        while engine.step(dtSeconds: 1.0 / 60.0, geometry: g) && openSteps < 240 {
            openSteps += 1
        }
        XCTAssertTrue(engine.isSettled(), "spring should settle within 4s (took \(openSteps) frames)")
        XCTAssertEqual(engine.flapAngle.value, FolderPoseMath.angleOpen, accuracy: 0.1)

        // Closing: on first frame, flap must pause while cards tuck back in
        engine.setState(.rest, cardCount: 4, geometry: g, animate: true)
        engine.step(dtSeconds: 1.0 / 60.0, geometry: g)
        XCTAssertEqual(engine.flapAngle.value, FolderPoseMath.angleOpen, accuracy: 0.05)

        var closeSteps = 0
        while engine.step(dtSeconds: 1.0 / 60.0, geometry: g) && closeSteps < 240 {
            XCTAssertLessThanOrEqual(engine.flapAngle.value, 0.001, "flap must not overshoot positive past 0°")
            closeSteps += 1
        }
        XCTAssertTrue(engine.isSettled())
        XCTAssertEqual(engine.flapAngle.value, 0, accuracy: 0.05)
    }

    // MARK: - 2. SQLite DAO & BookmarkMirrorQuery Tests (1:1 port of Android DAO tests)

    func testFolderDaoIsolatesOwnersAndHandlesSpecialBookmarkTags() async throws {
        let db = makeTempDatabase()

        try await db.upsertFolders([
            UserFolderEntity(id: 1, ownerUid: 1001, name: "精选", colorHex: "#5227FF", material: 1, sortOrder: 0, createdAt: 10, updatedAt: 10),
            UserFolderEntity(id: 2, ownerUid: 1001, name: "风景", colorHex: "#0EA5E9", material: 0, sortOrder: 1, createdAt: 11, updatedAt: 11),
            UserFolderEntity(id: 3, ownerUid: 2002, name: "他人文件夹", colorHex: "", material: 2, sortOrder: 0, createdAt: 12, updatedAt: 12),
        ])

        let specialTag = "R-18G / 风景 #光影 100%"
        let tagKey = FolderItemKey.bookmarkTag(workType: "illust", restrict: "public", tagName: specialTag)
        try await db.upsertFolderItems([
            UserFolderItemEntity(folderId: 1, ownerUid: 1001, itemKey: FolderItemKey.artist(88881), itemType: "artist", targetId: "88881", title: "画师A", addedAt: 100),
            UserFolderItemEntity(folderId: 1, ownerUid: 1001, itemKey: FolderItemKey.artlist(4201), itemType: "artlist", targetId: "4201", title: "蓝调画单", addedAt: 101),
            UserFolderItemEntity(folderId: 1, ownerUid: 1001, itemKey: tagKey, itemType: "bookmark_tag", targetId: specialTag, title: specialTag, addedAt: 102),
            UserFolderItemEntity(folderId: 2, ownerUid: 1001, itemKey: FolderItemKey.artist(88881), itemType: "artist", targetId: "88881", title: "画师A", addedAt: 103),
            UserFolderItemEntity(folderId: 3, ownerUid: 2002, itemKey: FolderItemKey.artist(88881), itemType: "artist", targetId: "88881", title: "画师A", addedAt: 104),
        ])

        let folders1001 = try await db.listFolders(ownerUid: 1001)
        let folders2002 = try await db.listFolders(ownerUid: 2002)
        XCTAssertEqual(folders1001.count, 2)
        XCTAssertEqual(folders2002.count, 1)

        let artistFolders = try await db.listItemFolderIds(ownerUid: 1001, itemKey: FolderItemKey.artist(88881))
        XCTAssertEqual(Set(artistFolders), Set([1, 2]))
        let tagFolders = try await db.listItemFolderIds(ownerUid: 1001, itemKey: tagKey)
        XCTAssertEqual(tagFolders, [1])

        // Purge 1001 must not affect 2002
        try await db.purgeFolderOwner(ownerUid: 1001)
        let afterPurge1001 = try await db.listFolders(ownerUid: 1001)
        let afterPurgeItems1001 = try await db.listOwnerFolderItems(ownerUid: 1001)
        let afterPurge2002 = try await db.listFolders(ownerUid: 2002)
        let afterPurgeItems2002 = try await db.listOwnerFolderItems(ownerUid: 2002)
        XCTAssertTrue(afterPurge1001.isEmpty)
        XCTAssertTrue(afterPurgeItems1001.isEmpty)
        XCTAssertEqual(afterPurge2002.count, 1)
        XCTAssertEqual(afterPurgeItems2002.count, 1)
    }

    func testFollowingFolderQueryInFolderAndUnfiled() async throws {
        let db = makeTempDatabase()
        let ownerUid: Int64 = 1001
        let shelf = BookmarkShelf(ownerUid: ownerUid, contentType: .user, restrict: .public)

        let artists: [BookmarkMirrorEntity] = [101, 102, 103].enumerated().map { idx, id in
            BookmarkMirrorEntity(
                shelfKey: shelf.key,
                targetId: id,
                ownerUid: ownerUid,
                contentType: MirrorContentType.user.code,
                restrictCode: MirrorRestrict.public.code,
                bookmarkSeq: Int64(100 - idx),
                payloadJson: "{}",
                title: "",
                authorId: id,
                authorName: "Artist \(id)",
                workType: "user",
                pageCount: 0,
                width: 0,
                height: 0,
                aspectRatio: 0,
                orientation: 0,
                totalBookmarks: 0,
                totalView: 0,
                textLength: 0,
                createDateMs: 0,
                aiType: 0,
                xRestrict: 0,
                sanityLevel: 0,
                isVisible: true,
                isMuted: false,
                seriesId: 0,
                tagCount: 0,
                searchText: "artist \(id)",
                syncedAt: 1,
                generation: 1
            )
        }
        try await db.writePage(rows: artists, tags: [])

        try await db.upsertFolder(UserFolderEntity(id: 77, ownerUid: ownerUid, name: "神仙画师", createdAt: 1, updatedAt: 1))
        try await db.upsertFolderItems([
            UserFolderItemEntity(folderId: 77, ownerUid: ownerUid, itemKey: FolderItemKey.artist(101), itemType: "artist", targetId: "101", title: "Artist 101", addedAt: 10),
            UserFolderItemEntity(folderId: 77, ownerUid: ownerUid, itemKey: FolderItemKey.artlist(999), itemType: "artlist", targetId: "999", title: "画单", addedAt: 11),
        ])

        var inFolderFilter = BookmarkFilter(shelfKey: shelf.key)
        inFolderFilter.folderFilter = .inFolder(77)
        let inFolderRows = try await db.rawRows(BookmarkMirrorQuery.rows(inFolderFilter, limit: 30, offset: 0))
        XCTAssertEqual(inFolderRows.map(\.targetId), [101])

        var unfiledFilter = BookmarkFilter(shelfKey: shelf.key)
        unfiledFilter.folderFilter = .unfiled
        let unfiledRows = try await db.rawRows(BookmarkMirrorQuery.rows(unfiledFilter, limit: 30, offset: 0))
        XCTAssertEqual(unfiledRows.map(\.targetId), [102, 103])

        let unfiledCount = try await db.countUnfiledFollowingArtists(shelfKeys: [shelf.key], ownerUid: ownerUid)
        XCTAssertEqual(unfiledCount, 2)
    }

    func testUpdatingOrReorderingFoldersPreservesChildItemsWithoutCascadeDelete() async throws {
        let db = makeTempDatabase()
        let ownerUid: Int64 = 1001
        let f1 = UserFolderEntity(id: 10, ownerUid: ownerUid, name: "原始名称", colorHex: "#5227FF", material: 0, sortOrder: 0, createdAt: 100, updatedAt: 100)
        let f2 = UserFolderEntity(id: 20, ownerUid: ownerUid, name: "风景画单", colorHex: "#0EA5E9", material: 1, sortOrder: 1, createdAt: 101, updatedAt: 101)
        try await db.upsertFolders([f1, f2])
        try await db.upsertFolderItems([
            UserFolderItemEntity(folderId: 10, ownerUid: ownerUid, itemKey: FolderItemKey.artist(501), itemType: "artist", targetId: "501", title: "A", addedAt: 1),
            UserFolderItemEntity(folderId: 10, ownerUid: ownerUid, itemKey: FolderItemKey.artlist(601), itemType: "artlist", targetId: "601", title: "L", addedAt: 2),
            UserFolderItemEntity(folderId: 20, ownerUid: ownerUid, itemKey: FolderItemKey.bookmarkTag(workType: "illust", restrict: "public", tagName: "风景"), itemType: "bookmark_tag", targetId: "风景", title: "风景", addedAt: 3),
        ])

        // Update appearance in-place must NOT trigger ON DELETE CASCADE
        var renamed = f1
        renamed.name = "改名后的精选"
        renamed.colorHex = "#10B981"
        renamed.material = FolderMaterial.matte.code
        renamed.updatedAt = 200
        try await db.upsertFolder(renamed)

        let items10AfterUpdate = try await db.listFolderItems(ownerUid: ownerUid, folderId: 10)
        let found10 = try await db.findFolder(ownerUid: ownerUid, folderId: 10)
        XCTAssertEqual(items10AfterUpdate.count, 2)
        XCTAssertEqual(found10?.name, "改名后的精选")

        // Batch reorder sortOrder must NOT trigger cascade delete
        var f2First = f2
        f2First.sortOrder = 0
        var f1Second = renamed
        f1Second.sortOrder = 1
        try await db.upsertFolders([f2First, f1Second])

        let items10AfterReorder = try await db.listFolderItems(ownerUid: ownerUid, folderId: 10)
        let items20AfterReorder = try await db.listFolderItems(ownerUid: ownerUid, folderId: 20)
        let orderedIds = try await db.listFolders(ownerUid: ownerUid).map(\.id)
        XCTAssertEqual(items10AfterReorder.count, 2)
        XCTAssertEqual(items20AfterReorder.count, 1)
        XCTAssertEqual(orderedIds, [20, 10])

        // Explicit deleteFolder MUST cascade-delete child items
        try await db.deleteFolder(ownerUid: ownerUid, folderId: 10)
        let items10AfterDelete = try await db.listFolderItems(ownerUid: ownerUid, folderId: 10)
        let items20AfterDelete = try await db.listFolderItems(ownerUid: ownerUid, folderId: 20)
        XCTAssertTrue(items10AfterDelete.isEmpty)
        XCTAssertEqual(items20AfterDelete.count, 1)
    }

    func testReplaceItemMembershipsPreservesPreviewReportsMissingLocalAndTouchesUpdatedAt() async throws {
        let db = makeTempDatabase()
        let ownerUid: Int64 = 1001
        try await db.upsertFolders([
            UserFolderEntity(id: 1, ownerUid: ownerUid, name: "旧组", sortOrder: 0, createdAt: 10, updatedAt: 10),
            UserFolderEntity(id: 2, ownerUid: ownerUid, name: "新组", sortOrder: 1, createdAt: 20, updatedAt: 20),
        ])
        let itemKey = FolderItemKey.artist(8888)
        try await db.upsertFolderItem(
            UserFolderItemEntity(
                folderId: 1,
                ownerUid: ownerUid,
                itemKey: itemKey,
                itemType: FolderItemType.artist.apiValue,
                targetId: "8888",
                title: "米山舞",
                subtitle: "@yoneyamai",
                avatarUrl: "https://i.pximg.net/user-profile/avatar.jpg",
                previewImageUrl: "https://i.pximg.net/c/540x540_70/work1.jpg",
                metaJson: "{}",
                addedAt: 50
            )
        )

        let hasMissing = try await db.replaceItemMemberships(
            ownerUid: ownerUid,
            itemKey: itemKey,
            targetFolderIds: [2, 999],
            snapshot: FolderItemSnapshot.fromArtist(
                artistId: 8888,
                name: "米山舞",
                avatarUrl: "https://i.pximg.net/user-profile/avatar.jpg"
            ),
            timestampMs: 500
        )

        XCTAssertTrue(hasMissing)
        let oldItems = try await db.listFolderItems(ownerUid: ownerUid, folderId: 1)
        let movedItems = try await db.listFolderItems(ownerUid: ownerUid, folderId: 2)
        XCTAssertTrue(oldItems.isEmpty)
        XCTAssertEqual(movedItems.count, 1)
        XCTAssertEqual(movedItems[0].previewImageUrl, "https://i.pximg.net/c/540x540_70/work1.jpg")
        XCTAssertEqual(movedItems[0].subtitle, "@yoneyamai")

        let f1Updated = try await db.findFolder(ownerUid: ownerUid, folderId: 1)?.updatedAt
        let f2Updated = try await db.findFolder(ownerUid: ownerUid, folderId: 2)?.updatedAt
        XCTAssertEqual(f1Updated, 500)
        XCTAssertEqual(f2Updated, 500)
    }

    func testBookmarkTagSourceRoutingDistinguishesPixivFromMirrorAndLegacy() {
        let pixivSnap = FolderItemSnapshot.fromBookmarkTag(
            tagName: "壁纸",
            workType: "illust",
            restrict: "public",
            count: 42,
            translatedName: "Wallpaper",
            source: FolderItemKey.bookmarkTagSourcePixiv
        )
        let parsedPixiv = FolderItemKey.parseBookmarkTagMeta(pixivSnap.metaJson)
        XCTAssertTrue(parsedPixiv.isPixivSource)
        XCTAssertEqual(parsedPixiv.count, 42)
        let pixivRoute = FolderNavigation.route(
            itemType: .bookmarkTag,
            targetId: pixivSnap.targetId,
            metaJson: pixivSnap.metaJson,
            currentUid: 1001
        )
        XCTAssertEqual(pixivRoute, .userBookmarks(userId: 1001, classic: true, restrict: "public", tag: "壁纸"))

        let mirrorSnap = FolderItemSnapshot.fromBookmarkTag(
            tagName: "風景",
            workType: "novel",
            restrict: "private",
            count: 7,
            source: FolderItemKey.bookmarkTagSourceMirror
        )
        let parsedMirror = FolderItemKey.parseBookmarkTagMeta(mirrorSnap.metaJson)
        XCTAssertFalse(parsedMirror.isPixivSource)
        XCTAssertTrue(parsedMirror.isNovel)
        XCTAssertTrue(parsedMirror.isPrivate)
        let mirrorRoute = FolderNavigation.route(
            itemType: .bookmarkTag,
            targetId: mirrorSnap.targetId,
            metaJson: mirrorSnap.metaJson,
            currentUid: 1001
        )
        XCTAssertEqual(
            mirrorRoute,
            .bookmarkLibrary(contentType: MirrorContentType.novel.code, restrict: "private", initialTag: "風景")
        )

        // Legacy JSON without source field routes safely to local BookmarkLibrary
        let legacyMeta = FolderItemKey.parseBookmarkTagMeta(#"{"workType":"illust","restrict":"public","count":3}"#)
        XCTAssertFalse(legacyMeta.isPixivSource)
        XCTAssertEqual(legacyMeta.source, "")
    }

    // MARK: - 3. Repository Batch Chunking (>150) & 404 Convergence

    func testRepositoryBatchChunkingRemovesFirstThenAddsAndConverges404() async throws {
        let db = makeTempDatabase()
        let mockApi = MockFolderAPI()
        let repo = UserFolderRepository(
            db: db,
            api: mockApi,
            currentUidProvider: { 1001 }
        )

        // Pre-populate folder 42 locally
        try await db.upsertFolder(UserFolderEntity(id: 42, ownerUid: 1001, name: "大文件夹"))

        let toRemove = (1...160).map { FolderItemKey.artist(Int64($0)) }
        let toAdd = (200...370).map { FolderItemSnapshot.fromArtist(artistId: Int64($0), name: "Artist \($0)") }
        let updateResult = await repo.updateFolderItems(folderId: 42, add: toAdd, removeKeys: toRemove, ownerUid: 1001)
        if case .failure(let err) = updateResult {
            XCTFail("Expected chunked update to succeed, got \(err)")
        }

        let recordedCalls = await mockApi.recordedUpdateItemsCalls
        // 160 removes -> 2 chunks (150 + 10), 171 adds -> 2 chunks (150 + 21) = 4 calls total, removes strictly before adds!
        XCTAssertEqual(recordedCalls.count, 4)
        XCTAssertEqual(recordedCalls[0].removeKeys.count, 150)
        XCTAssertTrue(recordedCalls[0].add.isEmpty)
        XCTAssertEqual(recordedCalls[1].removeKeys.count, 10)
        XCTAssertTrue(recordedCalls[1].add.isEmpty)
        XCTAssertEqual(recordedCalls[2].add.count, 150)
        XCTAssertTrue(recordedCalls[2].removeKeys.isEmpty)
        XCTAssertEqual(recordedCalls[3].add.count, 21)
        XCTAssertTrue(recordedCalls[3].removeKeys.isEmpty)

        // 404 convergence deletes local mirror row
        await mockApi.setNextGetNotFound(true)
        let detailRes = await repo.syncFolderDetail(folderId: 42, ownerUid: 1001)
        if case .success = detailRes {
            XCTFail("Expected 404 folder_not_found error")
        }
        let deletedFolder = try await db.findFolder(ownerUid: 1001, folderId: 42)
        XCTAssertNil(deletedFolder, "404 folder_not_found must purge local mirror row")
    }

    @MainActor
    func testFolderStoreActivateImmediatelyClearsPreviousAccountStateOnSwitch() {
        let store = makeSampleStore()
        XCTAssertEqual(store.ownerUid, 1001)
        XCTAssertFalse(store.folders.isEmpty)
        XCTAssertFalse(store.artistBadges.isEmpty)

        // Switching to account 2002 must synchronously clear account 1001's data before async SQLite load finishes
        store.activate(2002)
        XCTAssertEqual(store.ownerUid, 2002)
        XCTAssertTrue(store.folders.isEmpty)
        XCTAssertTrue(store.itemsByFolder.isEmpty)
        XCTAssertTrue(store.artistBadges.isEmpty)
        XCTAssertEqual(store.distinctItemCount, 0)
        XCTAssertFalse(store.initialSyncDone)
    }

    // MARK: - 4. 7-Language Localization Coverage Audit

    func testFolderLocalizationCoverageAllSevenLocales() {
        let table = FolderCopy.bundledTable
        let expectedLocales = ["zh-Hans", "zh-Hant", "en", "ja", "ko", "ru", "tr"]
        for loc in expectedLocales {
            let entries = table[loc]
            XCTAssertNotNil(entries, "Missing locale \(loc) in folders-strings.json")
            XCTAssertEqual(entries?.count, 121, "Locale \(loc) should have 121 keys")
        }

        let requiredKeys = [
            "folders_title", "folders_subtitle_stats", "folders_subtitle_empty",
            "folders_new", "folders_open_with_arrow", "folders_manage_with_arrow",
            "folders_add_to_folder", "folders_add_to_folder_count", "folders_add_content",
            "folders_edit_appearance", "folders_move_up", "folders_move_down", "folders_delete",
            "folders_delete_title", "folders_delete_message", "folders_filter_all",
            "folders_filter_artists", "folders_filter_collections", "folders_filter_unfiled_artists",
            "folders_sort_custom", "folders_sort_recent", "folders_sort_most_items", "folders_sort_name",
            "folders_detail_all", "folders_detail_artists", "folders_detail_artlists",
            "folders_detail_bookmark_tags", "folders_detail_search_hint",
            "folders_empty_title", "folders_empty_desc", "folders_empty_cta",
            "folders_preset_illustration", "folders_preset_scenery", "folders_preset_artlists", "folders_preset_bookmarks",
            "folders_editor_title_create", "folders_editor_title_edit",
            "folders_material_solid", "folders_material_glass", "folders_material_matte",
            "folders_picker_title", "folders_picker_confirm", "folders_picker_confirm_clear",
            "folders_add_sheet_title", "folders_add_save_changes", "folders_add_no_changes",
            "folders_following_chip_label", "folders_following_shelf_title",
            "folders_following_shelf_invite_title", "folders_file_tag_menu",
        ]
        for key in requiredKeys {
            for loc in expectedLocales {
                let value = table[loc]?[key] ?? ""
                XCTAssertFalse(value.isEmpty, "Missing key '\(key)' in locale '\(loc)'")
            }
        }
    }

    // MARK: - 5. Headless SwiftUI Visual Snapshots (Light & Dark Modes)

    @MainActor
    func testFolderScreensVisualSnapshots() {
        let onboarding = OnboardingStore()
        let store = makeSampleStore()

        // 1. Overview Grid (Light & Dark, with Folder #1 open fanning cards + glowing border)
        attachSnapshot(
            FoldersView(store: store, autoSync: false, initialOpenFolderId: 1)
                .environment(onboarding),
            name: "folders-overview-light",
            size: CGSize(width: 393, height: 852),
            style: .light
        )
        attachSnapshot(
            FoldersView(store: store, autoSync: false, initialOpenFolderId: 1)
                .environment(onboarding),
            name: "folders-overview-dark",
            size: CGSize(width: 393, height: 852),
            style: .dark
        )

        // 2. Interactive Empty State (Light)
        let emptyStore = UserFolderStore()
        emptyStore.seedForPreview(ownerUid: 1001, folders: [], itemsByFolder: [:], unfiledArtistCount: 0)
        attachSnapshot(
            FoldersView(store: emptyStore, autoSync: false)
                .environment(onboarding),
            name: "folders-empty-light",
            size: CGSize(width: 393, height: 852),
            style: .light
        )

        // 3. Folder Detail View (Light & Dark)
        attachSnapshot(
            FolderDetailView(folderId: 1, store: store, autoSync: false, initialHeroOpen: true)
                .environment(onboarding),
            name: "folders-detail-light",
            size: CGSize(width: 393, height: 852),
            style: .light
        )
        attachSnapshot(
            FolderDetailView(folderId: 2, store: store, autoSync: false, initialHeroOpen: false)
                .environment(onboarding),
            name: "folders-detail-dark",
            size: CGSize(width: 393, height: 852),
            style: .dark
        )

        // 4. Editor Sheet (Dark, Glass material live preview)
        let sampleFolder = store.folders[1].folder
        attachSnapshot(
            FolderEditorSheet(
                initial: sampleFolder,
                initialPreviews: store.folders[1].previewCards,
                initialItemCount: store.folders[1].itemCount
            ) { _, _, _, _, _ in .success(sampleFolder) }
                .environment(onboarding),
            name: "folders-editor-sheet-dark",
            size: CGSize(width: 393, height: 760),
            style: .dark
        )

        // 5. Item Folder Picker Sheet (Light, populated with pre-checked folder #1)
        let artistSnap = FolderItemSnapshot.fromArtist(artistId: 10010, name: "米山舞", account: "yoneyamai")
        attachSnapshot(
            ItemFolderPickerSheet(snapshot: artistSnap, store: store, autoSync: false)
                .environment(onboarding),
            name: "folders-picker-sheet-light",
            size: CGSize(width: 393, height: 680),
            style: .light
        )

        // 6. Following Library Horizontal 3D Shelf (populated) + Badges (Light)
        attachSnapshot(
            VStack(alignment: .leading, spacing: 14) {
                FollowingFolderShelfView(
                    folders: store.folders,
                    onManageAll: {},
                    onOpenDetail: { _ in },
                    onPreviewClick: { _ in },
                    onCreateFirst: {}
                )
                FolderBadgesStripView(
                    badges: [
                        FolderBadge(folderId: 1, name: "原画插画", colorHex: "#5227FF", material: .solid),
                        FolderBadge(folderId: 2, name: "氛围风景", colorHex: "#0EA5E9", material: .glass),
                        FolderBadge(folderId: 3, name: "常用收藏", colorHex: "#10B981", material: .matte),
                        FolderBadge(folderId: 4, name: "精选画单", colorHex: "#F59E0B", material: .solid),
                    ]
                )
                .padding(.horizontal, 16)
                Spacer(minLength: 0)
            }
            .background(Theme.v3Bg)
            .environment(onboarding),
            name: "folders-following-shelf-light",
            size: CGSize(width: 393, height: 340),
            style: .light
        )
    }

    // MARK: - Helpers

    private func makeTempDatabase() -> BookmarkMirrorDatabase {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return BookmarkMirrorDatabase(storageURL: dir.appendingPathComponent("test_folders.sqlite"))
    }

    @MainActor
    private func makeSampleStore() -> UserFolderStore {
        let store = UserFolderStore()
        let f1 = UserFolderEntity(id: 1, ownerUid: 1001, name: "原画插画", description: "超喜欢的色彩与光影构图灵感收藏", colorHex: "#5227FF", material: FolderMaterial.solid.code, sortOrder: 0, createdAt: 100, updatedAt: 400)
        let f2 = UserFolderEntity(id: 2, ownerUid: 1001, name: "氛围风景", description: "蓝调时刻与云海建筑参考", colorHex: "#0EA5E9", material: FolderMaterial.glass.code, sortOrder: 1, createdAt: 101, updatedAt: 350)
        let f3 = UserFolderEntity(id: 3, ownerUid: 1001, name: "精选画单", description: "", colorHex: "#F59E0B", material: FolderMaterial.solid.code, sortOrder: 2, createdAt: 102, updatedAt: 300)
        let f4 = UserFolderEntity(id: 4, ownerUid: 1001, name: "常用收藏", description: "", colorHex: "#10B981", material: FolderMaterial.matte.code, sortOrder: 3, createdAt: 103, updatedAt: 250)

        let items1: [UserFolderItemEntity] = [
            UserFolderItemEntity(folderId: 1, ownerUid: 1001, itemKey: FolderItemKey.artist(10010), itemType: "artist", targetId: "10010", title: "米山舞", subtitle: "@yoneyamai", addedAt: 500),
            UserFolderItemEntity(folderId: 1, ownerUid: 1001, itemKey: FolderItemKey.artist(10011), itemType: "artist", targetId: "10011", title: "LAM", subtitle: "@ramdayo1122", addedAt: 490),
            UserFolderItemEntity(folderId: 1, ownerUid: 1001, itemKey: FolderItemKey.artlist(501), itemType: "artlist", targetId: "501", title: "赛博霓虹配色集", subtitle: "meppoi", metaJson: FolderItemKey.ArtlistMeta(ownerName: "meppoi", workCount: 68).toJSON(), addedAt: 480),
            UserFolderItemEntity(folderId: 1, ownerUid: 1001, itemKey: FolderItemKey.bookmarkTag(workType: "illust", restrict: "public", tagName: "厚涂"), itemType: "bookmark_tag", targetId: "厚涂", title: "厚涂", subtitle: "Impasto", metaJson: FolderItemKey.BookmarkTagMeta(workType: "illust", restrict: "public", count: 124, translatedName: "Impasto", source: "pixiv").toJSON(), addedAt: 470),
        ]
        let items2: [UserFolderItemEntity] = [
            UserFolderItemEntity(folderId: 2, ownerUid: 1001, itemKey: FolderItemKey.artist(10020), itemType: "artist", targetId: "10020", title: "焦茶", subtitle: "@BARD713", addedAt: 460),
            UserFolderItemEntity(folderId: 2, ownerUid: 1001, itemKey: FolderItemKey.bookmarkTag(workType: "illust", restrict: "public", tagName: "青空"), itemType: "bookmark_tag", targetId: "青空", title: "青空", subtitle: "Blue Sky", metaJson: FolderItemKey.BookmarkTagMeta(workType: "illust", restrict: "public", count: 56, translatedName: "Blue Sky", source: "mirror").toJSON(), addedAt: 450),
        ]
        let items3: [UserFolderItemEntity] = [
            UserFolderItemEntity(folderId: 3, ownerUid: 1001, itemKey: FolderItemKey.artlist(502), itemType: "artlist", targetId: "502", title: "年度神作合集", subtitle: "Shaft", metaJson: FolderItemKey.ArtlistMeta(ownerName: "Shaft", workCount: 120).toJSON(), addedAt: 440),
        ]
        let summaries = [
            UserFolderRepository.buildSummary(folder: f1, items: items1),
            UserFolderRepository.buildSummary(folder: f2, items: items2),
            UserFolderRepository.buildSummary(folder: f3, items: items3),
            UserFolderRepository.buildSummary(folder: f4, items: []),
        ]
        store.seedForPreview(
            ownerUid: 1001,
            folders: summaries,
            itemsByFolder: [1: items1, 2: items2, 3: items3, 4: []],
            unfiledArtistCount: 18
        )
        return store
    }

    @MainActor
    private func attachSnapshot<V: View>(
        _ view: V,
        name: String,
        size: CGSize,
        style: UIUserInterfaceStyle
    ) {
        let host = UIHostingController(rootView: view)
        host.overrideUserInterfaceStyle = style
        host.view.frame = CGRect(origin: .zero, size: size)
        host.view.backgroundColor = style == .dark ? UIColor(red: 8/255, green: 8/255, blue: 12/255, alpha: 1) : UIColor(red: 250/255, green: 250/255, blue: 250/255, alpha: 1)

        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.15))

        let renderer = UIGraphicsImageRenderer(size: size)
        let image = renderer.image { _ in
            host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(image: image)
        attachment.name = name
        attachment.lifetime = .keepAlways
        add(attachment)
        window.isHidden = true
    }

    private func compositeOver(fg: UInt32, bg: UInt32) -> UInt32 {
        let a = Float((fg >> 24) & 0xFF) / 255.0
        let inv = 1 - a
        let r = UInt32(max(0, min(255, Int(Float((fg >> 16) & 0xFF) * a + Float((bg >> 16) & 0xFF) * inv + 0.5))))
        let g = UInt32(max(0, min(255, Int(Float((fg >> 8) & 0xFF) * a + Float((bg >> 8) & 0xFF) * inv + 0.5))))
        let b = UInt32(max(0, min(255, Int(Float(fg & 0xFF) * a + Float(bg & 0xFF) * inv + 0.5))))
        return 0xFF00_0000 | (r << 16) | (g << 8) | b
    }
}

// MARK: - Mock Folder API for Repository Unit Tests

private actor MockFolderAPI: UserFolderAPIProtocol {
    var recordedUpdateItemsCalls: [FolderUpdateItemsRequest] = []
    var nextGetNotFound = false

    func setNextGetNotFound(_ value: Bool) {
        nextGetNotFound = value
    }

    func list(uid: Int64, includeItems: Int) async throws -> FolderListResponse {
        FolderListResponse(folders: [])
    }

    func create(uid: Int64, body: FolderCreateRequest) async throws -> FolderDTO {
        FolderDTO(id: 1, uid: uid, name: body.name, description: body.description, colorHex: body.colorHex, material: body.material)
    }

    func get(folderId: Int64, uid: Int64) async throws -> FolderDetailResponse {
        if nextGetNotFound {
            throw FolderAPIError.mapped(code: "folder_not_found", status: 404)
        }
        return FolderDetailResponse(folder: FolderDTO(id: folderId, uid: uid, name: "Mock"), items: [])
    }

    func update(folderId: Int64, uid: Int64, body: FolderUpdateRequest) async throws -> FolderDTO {
        FolderDTO(id: folderId, uid: uid, name: body.name ?? "Mock")
    }

    func delete(folderId: Int64, uid: Int64) async throws -> FolderOkResponse {
        try JSONDecoder().decode(FolderOkResponse.self, from: Data(#"{"ok":true}"#.utf8))
    }

    func reorder(uid: Int64, body: FolderReorderRequest) async throws -> FolderReorderResponse {
        try JSONDecoder().decode(FolderReorderResponse.self, from: Data(#"{"ok":true,"folders":[]}"#.utf8))
    }

    func updateItems(folderId: Int64, uid: Int64, body: FolderUpdateItemsRequest) async throws -> FolderDetailResponse {
        recordedUpdateItemsCalls.append(body)
        return FolderDetailResponse(folder: FolderDTO(id: folderId, uid: uid, name: "大文件夹"), items: [])
    }

    func removeItem(folderId: Int64, uid: Int64, itemKey: String) async throws -> FolderRemoveItemResponse {
        try JSONDecoder().decode(FolderRemoveItemResponse.self, from: Data(#"{"ok":true}"#.utf8))
    }

    func setItemMemberships(uid: Int64, body: FolderItemMembershipsRequest) async throws -> FolderItemMembershipsResponse {
        FolderItemMembershipsResponse(itemKey: body.item?.itemKey ?? "", folderIds: body.folderIds)
    }
}
