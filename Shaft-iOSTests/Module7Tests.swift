import JavaScriptCore
import XCTest
import SwiftUI
import UIKit
@testable import Shaft_iOS

final class Module7Tests: XCTestCase {

    // MARK: - Part A: Web Login Redirect Guard, Cookie Utils & Session Manager

    func testRedirectGuardTriggersOnRepeatedSameURLAndResets() {
        let guarder = WebLoginRedirectGuard(windowMs: 10_000, sameURLThreshold: 4, totalRedirectThreshold: 10)
        XCTAssertFalse(guarder.recordNavigation("https://accounts.pixiv.net/login?return_to=1", nowMs: 1_000))
        XCTAssertFalse(guarder.recordNavigation("https://accounts.pixiv.net/login?return_to=2", nowMs: 2_000))
        XCTAssertFalse(guarder.recordNavigation("https://accounts.pixiv.net/login?return_to=3", nowMs: 3_000))
        XCTAssertTrue(guarder.recordNavigation("https://accounts.pixiv.net/login?return_to=4", nowMs: 4_000))
        // Once triggered, stays latched until reset()
        XCTAssertFalse(guarder.recordNavigation("https://accounts.pixiv.net/login?return_to=5", nowMs: 5_000))

        guarder.reset()
        XCTAssertFalse(guarder.recordNavigation("https://accounts.pixiv.net/login", nowMs: 6_000))
    }

    func testRedirectGuardTriggersOnAlternatingLoopAndIgnoresNonHTTP() {
        let guarder = WebLoginRedirectGuard(windowMs: 10_000, sameURLThreshold: 6, totalRedirectThreshold: 6)
        XCTAssertFalse(guarder.recordNavigation("about:blank", nowMs: 100))
        XCTAssertFalse(guarder.recordNavigation("javascript:void(0)", nowMs: 200))
        XCTAssertFalse(guarder.recordNavigation("data:text/html,hi", nowMs: 300))

        for step in 0..<5 {
            let url = step.isMultiple(of: 2) ? "https://accounts.pixiv.net/a" : "https://www.pixiv.net/b"
            XCTAssertFalse(guarder.recordNavigation(url, nowMs: Int64(1_000 + step * 500)))
        }
        XCTAssertTrue(guarder.recordNavigation("https://www.pixiv.net/b", nowMs: 4_000))
    }

    func testIsPixivWebURLDoesNotMisclassifyReturnToQuery() {
        XCTAssertTrue(PixivWebURLs.isPixivWebURL("https://www.pixiv.net"))
        XCTAssertTrue(PixivWebURLs.isPixivWebURL("https://www.pixiv.net/"))
        XCTAssertTrue(PixivWebURLs.isPixivWebURL("https://www.pixiv.net/en/artworks/12345"))
        XCTAssertFalse(PixivWebURLs.isPixivWebURL("https://accounts.pixiv.net/login?return_to=https%3A%2F%2Fwww.pixiv.net%2F"))
        XCTAssertFalse(PixivWebURLs.isPixivWebURL("https://www.fanbox.cc/"))
    }

    func testWebCookieNormalizationSessionMatchAndUnauthenticatedClassifier() {
        let raw = "cf_clearance=aaa; PHPSESSID=123456_abcdef1234; PHPSESSID=anonhash; device_token=xyz"
        let normalized = PixivWebSessionUtils.normalizeWebCookie(raw)
        XCTAssertTrue(PixivWebSessionUtils.isLoggedInWebCookie(normalized))
        XCTAssertTrue(PixivWebSessionUtils.matchesAccount(cookie: normalized, appUid: 123456))
        XCTAssertFalse(PixivWebSessionUtils.matchesAccount(cookie: normalized, appUid: 999999))

        // Different analytics/Cloudflare cookies with same PHPSESSID remain same session (`8bbacce69`)
        let refreshedNoise = "cf_clearance=bbb; PHPSESSID=123456_abcdef1234; _ga=GA1.2.3"
        XCTAssertTrue(PixivWebSessionUtils.isSameSession(normalized, refreshedNoise))
        XCTAssertFalse(PixivWebSessionUtils.isSameSession(normalized, "PHPSESSID=123456_different99"))

        // CSRF token format
        XCTAssertTrue(PixivWebSessionUtils.isValidCsrfToken("0123456789abcdef0123456789abcdef"))
        XCTAssertFalse(PixivWebSessionUtils.isValidCsrfToken("not-a-csrf"))

        // Unauthenticated web classifier
        let err400 = Data(#"{"error":true,"message":"Invalid request"}"#.utf8)
        XCTAssertTrue(PixivWebSessionUtils.isUnauthenticatedWebResponse(statusCode: 400, body: err400))
        let err401Deleted = Data(#"{"error":true,"message":""}"#.utf8)
        XCTAssertTrue(PixivWebSessionUtils.isUnauthenticatedWebResponse(
            statusCode: 401, body: err401Deleted, setCookieHeader: "PHPSESSID=deleted; path=/"
        ))
        let waf403 = Data("<html>Cloudflare challenge</html>".utf8)
        XCTAssertFalse(PixivWebSessionUtils.isUnauthenticatedWebResponse(statusCode: 403, body: waf403))
    }

    @MainActor
    func testWebSessionManagerLifecycleAndFakeExpiredForTesting() {
        let suiteName = "module7-websession-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        let mgr = PixivWebSessionManager(defaults: defaults)
        let uid: Int64 = 424242
        let cookie = "PHPSESSID=424242_validhash99; device_token=abc"

        XCTAssertTrue(mgr.recordSuccess(uid: uid, cookie: cookie, now: Date(timeIntervalSince1970: 10_000)))
        XCTAssertTrue(mgr.hasRecentSuccess(for: uid, cookie: cookie, now: Date(timeIntervalSince1970: 11_000)))
        XCTAssertFalse(mgr.hasRecentSuccess(for: uid, cookie: cookie, now: Date(timeIntervalSince1970: 14_000)))

        mgr.saveCsrfToken("0123456789abcdef0123456789abcdef", for: uid)
        XCTAssertEqual(mgr.csrfToken(for: uid), "0123456789abcdef0123456789abcdef")

        mgr.markFailedForTesting(uid: uid)
        XCTAssertEqual(mgr.status(for: uid), .failed)
        XCTAssertEqual(mgr.storedCookie(for: uid), "")
        XCTAssertNil(mgr.csrfToken(for: uid))
        XCTAssertFalse(mgr.hasRecentSuccess(for: uid))

        mgr.clear(uid: uid)
        XCTAssertEqual(mgr.status(for: uid), .unknown)
    }

    @MainActor
    func testWebSessionManagerCheckRejectsStaleOnLogoutOrMidFlightReplacement() async {
        let suiteName = "module7-websession-stale-\(UUID().uuidString)"
        let defaults = UserDefaults(suiteName: suiteName)!
        defer { defaults.removePersistentDomain(forName: suiteName) }

        var activeUid: Int64 = 555
        let oldCookie = "PHPSESSID=555_oldsession1"
        let newCookie = "PHPSESSID=555_newsession2"

        // Case 1: user logs out mid-flight -> stale, must NOT recordFailure
        let mgr = PixivWebSessionManager(defaults: defaults, currentUidProvider: { activeUid }) { _, _ in
            await MainActor.run { activeUid = 0 }
            return .expired
        }
        mgr.saveCookie(oldCookie, for: 555)
        let r1 = await mgr.check(uid: 555, cookie: oldCookie)
        XCTAssertEqual(r1, .stale)
        XCTAssertEqual(mgr.status(for: 555), .unknown)

        // Case 2: user replaces cookie mid-flight -> stale, must NOT overwrite newer valid session
        activeUid = 555
        var mgr2: PixivWebSessionManager!
        mgr2 = PixivWebSessionManager(defaults: defaults, currentUidProvider: { activeUid }) { _, _ in
            await MainActor.run { _ = mgr2.recordSuccess(uid: 555, cookie: newCookie) }
            return .expired
        }
        mgr2.saveCookie(oldCookie, for: 555)
        let r2 = await mgr2.check(uid: 555, cookie: oldCookie)
        XCTAssertEqual(r2, .stale)
        XCTAssertEqual(mgr2.status(for: 555), .success)
        XCTAssertTrue(PixivWebSessionUtils.isSameSession(mgr2.storedCookie(for: 555), newCookie))
    }

    @MainActor
    func testExtractTokenJSRegexMatchesNextDataEscapedAndPlainToken() {
        let ctx = JSContext()!
        // Test the exact regex embedded inside WebLoginController.extractTokenJS
        let expected = "0123456789abcdef0123456789abcdef"
        let escapedSetup = """
        var document = {
            getElementById: function(id) {
                if (id === '__NEXT_DATA__') {
                    return { textContent: '{"props":{"pageProps":{"preloadedState":"{\\\\"token\\\\":\\\\"\(expected)\\\\"}"}}}' };
                }
                return null;
            },
            documentElement: { innerHTML: '' }
        };
        """
        ctx.evaluateScript(escapedSetup)
        let extractedEscaped = ctx.evaluateScript(WebLoginController.extractTokenJS)?.toString()
        XCTAssertEqual(extractedEscaped, expected)

        let plainSetup = """
        var document = {
            getElementById: function(id) {
                if (id === 'meta-global-data') {
                    return { getAttribute: function() { return '{"token":"\(expected)"}'; } };
                }
                return null;
            },
            documentElement: { innerHTML: '' }
        };
        """
        ctx.evaluateScript(plainSetup)
        let extractedPlain = ctx.evaluateScript(WebLoginController.extractTokenJS)?.toString()
        XCTAssertEqual(extractedPlain, expected)
    }

    // MARK: - Part B: Cloud History Payload Sanitization, Work-Meta Digest & Viewport Order

    func testHistoryPayloadSanitizationCollisionAndViewerState() {
        // NUL byte stripped in values and keys
        let dirty = "{\"title\":\"hello\\u0000world\",\"user\":{\"id\":7,\"is_followed\":true},\"is_bookmarked\":true}"
        let cleaned = cleanHistoryUploadPayload(dirty)
        guard case .cleaned(let json?) = cleaned else {
            return XCTFail("Expected cleaned payload")
        }
        XCTAssertFalse(json.contains("\u{0000}"))
        XCTAssertTrue(json.contains("helloworld"))

        // Key collision after NUL strip is rejected for dead-letter quarantine
        let colliding = "{\"a\":1,\"a\\u0000\":2}"
        XCTAssertEqual(cleanHistoryUploadPayload(colliding), .rejected(historyInvalidPayloadKey))

        // omitViewerState strips viewer flags while extractHistoryViewerState preserves them
        guard case .cleaned(let withoutViewer?) = cleanHistoryUploadPayload(dirty, omitViewerState: true) else {
            return XCTFail("Expected cleaned payload without viewer state")
        }
        XCTAssertFalse(withoutViewer.contains("is_bookmarked"))
        XCTAssertFalse(withoutViewer.contains("is_followed"))

        let obj = try! JSONSerialization.jsonObject(with: Data(json.utf8)) as! [String: Any]
        let extracted = extractHistoryViewerState(obj)
        XCTAssertEqual(extracted?["is_bookmarked"] as? Bool, true)
        XCTAssertEqual((extracted?["user"] as? [String: Any])?["is_followed"] as? Bool, true)
        XCTAssertNil(extracted?["title"])
    }

    func testHistoryWorkMetadataSnapshotAndDeterministicHint() {
        let raw = #"{"id":9988,"title":"Test \"Work\"","x_restrict":1,"illust_ai_type":2,"page_count":4,"is_bookmarked":true,"user":{"id":777}}"#
        let snap = HistoryWorkMetadata.snapshot(targetType: "illust", targetId: 9988, rawPayload: raw)
        XCTAssertNotNil(snap)
        XCTAssertFalse(snap!.contains("is_bookmarked"))
        XCTAssertNil(HistoryWorkMetadata.snapshot(targetType: "illust", targetId: 1111, rawPayload: raw))
        XCTAssertNil(HistoryWorkMetadata.snapshot(targetType: "unknown", targetId: 9988, rawPayload: raw))

        let obj = try! JSONSerialization.jsonObject(with: Data(snap!.utf8)) as! [String: Any]
        let hint = HistoryWorkMetadata.hint(targetType: "illust", work: obj)
        XCTAssertEqual(hint?.xRestrict, 1)
        XCTAssertEqual(hint?.digest?.count, 8)

        // Same payload yields identical digest; changing title flips digest
        let hint2 = HistoryWorkMetadata.hint(targetType: "illust", work: obj)
        XCTAssertEqual(hint, hint2)
        var modified = obj
        modified["title"] = "Other"
        XCTAssertNotEqual(HistoryWorkMetadata.hint(targetType: "illust", work: modified)?.digest, hint?.digest)
    }

    func testHistoryViewportOrderPinsRevisitedItemInPlaceUntilReset() {
        let t1 = Date(timeIntervalSince1970: 1_000)
        let t2 = Date(timeIntervalSince1970: 2_000)
        let t3 = Date(timeIntervalSince1970: 3_000)
        let t4 = Date(timeIntervalSince1970: 4_000)

        let a = HistoryStore.Entry(kind: .illust, id: 1, title: "A", subtitle: "", imageURL: nil, viewedAt: t1)
        let b = HistoryStore.Entry(kind: .illust, id: 2, title: "B", subtitle: "", imageURL: nil, viewedAt: t2)
        let c = HistoryStore.Entry(kind: .illust, id: 3, title: "C", subtitle: "", imageURL: nil, viewedAt: t3)

        var order = HistoryViewportOrder()
        let initial = order.ordered([a, b, c])
        XCTAssertEqual(initial.map(\.id), [3, 2, 1])

        // Revisit item 1 with newer timestamp t4: keeps bottom slot in viewport, shows updated viewedAt
        let aRevisited = HistoryStore.Entry(kind: .illust, id: 1, title: "A", subtitle: "", imageURL: nil, viewedAt: t4)
        let pinned = order.ordered([aRevisited, b, c])
        XCTAssertEqual(pinned.map(\.id), [3, 2, 1])
        XCTAssertEqual(pinned.last?.viewedAt, t4)

        // After pull-to-refresh reset, item 1 moves to top
        order.reset()
        let refreshed = order.ordered([aRevisited, b, c])
        XCTAssertEqual(refreshed.map(\.id), [1, 3, 2])
    }

    @MainActor
    func testHistoryViewportOrderCachePersistsAcrossMultipleReadsAndPaginatedLoads() {
        let t1 = Date(timeIntervalSince1970: 1_000)
        let t2 = Date(timeIntervalSince1970: 2_000)
        let t3 = Date(timeIntervalSince1970: 3_000)
        let t4 = Date(timeIntervalSince1970: 4_000)

        let cache = HistoryViewportOrderCache()
        let a = HistoryStore.Entry(kind: .illust, id: 1, title: "A", subtitle: "", imageURL: nil, viewedAt: t1)
        let b = HistoryStore.Entry(kind: .illust, id: 2, title: "B", subtitle: "", imageURL: nil, viewedAt: t2)
        let c = HistoryStore.Entry(kind: .illust, id: 3, title: "C", subtitle: "", imageURL: nil, viewedAt: t3)

        // First render freezes [3, 2], then pagination appends older item 1
        _ = cache.ordered([c, b], for: .all)
        let afterPaging = cache.ordered([c, b, a], for: .all)
        XCTAssertEqual(afterPaging.map(\.id), [3, 2, 1])
        XCTAssertTrue(cache.contains(a.compositeID, in: .all))

        // Revisit paginated item 1 with newer timestamp t4 -> stays in slot 3 without jumping
        let aRevisited = HistoryStore.Entry(kind: .illust, id: 1, title: "A", subtitle: "", imageURL: nil, viewedAt: t4)
        let afterRevisit = cache.ordered([aRevisited, c, b], for: .all)
        XCTAssertEqual(afterRevisit.map(\.id), [3, 2, 1])
        XCTAssertEqual(afterRevisit.last?.viewedAt, t4)

        // Reset restores latest-first ordering
        cache.reset(section: .all)
        let afterRefresh = cache.ordered([aRevisited, c, b], for: .all)
        XCTAssertEqual(afterRefresh.map(\.id), [1, 3, 2])
    }

    // MARK: - Part C: 7 UX Details

    func testBottomBarHideLabelsInBackupSchema() {
        XCTAssertEqual(BackupPreferenceSchema.native["st_bottomBarHideLabels"], .boolean)
        XCTAssertTrue(BackupPreferenceSchema.androidCommon.contains("bottomBarHideLabels"))
    }

    @MainActor
    func testCommentsDisabledModelPlaceholderFilteringPoolMergeAndComposerBlock() async {
        let json = """
        {
          "comment_access_control": 1,
          "comments": [
            {"id": 100, "comment": "この作品にはコメントできません。", "user": {"id": 11, "name": "pixiv事務局"}, "has_replies": false},
            {"id": 101, "comment": "Older real comment", "user": {"id": 222, "name": "Alice"}, "has_replies": false},
            {"id": 102, "comment": "Official with replies", "user": {"id": 11, "name": "pixiv事務局"}, "has_replies": true}
          ]
        }
        """
        let resp = try! JSONDecoder().decode(CommentsResponse.self, from: Data(json.utf8))
        XCTAssertTrue(resp.isCommentsDisabled)
        let visible = resp.visibleComments()
        XCTAssertEqual(visible.map(\.id), [101, 102])

        // Pool preserves authoritative comment_access_control when a list snapshot has nil
        let store = InteractionStore.shared
        let workId: Int64 = 777_888_999
        store.updateIllustCommentAccessControl(id: workId, control: PixivCommentAccessControl.disabled)
        XCTAssertTrue(store.isIllustCommentsDisabled(id: workId, fallback: nil))

        let listSnapshot = Illust(
            id: workId, title: "T", caption: nil, type: "illust", imageUrls: nil, user: nil,
            tags: nil, pageCount: 1, width: 100, height: 100, totalBookmarks: 0, totalView: 0,
            isBookmarked: false, createDate: nil, metaSinglePage: nil, metaPages: nil,
            series: nil, xRestrict: 0, illustAIType: 0, commentAccessControl: nil
        )
        store.ingest(illust: listSnapshot)
        XCTAssertTrue(store.isIllustCommentsDisabled(id: workId, fallback: nil))

        // Composer blocks posting when comments are disabled
        let vm = CommentsViewModel(target: .illust(workId, authorID: 1)) { _ in resp }
        await vm.load()
        XCTAssertTrue(vm.isCommentsDisabled)
        let posted = await vm.post("Should be blocked")
        XCTAssertFalse(posted)
    }

    func testTitleSearchQueryResolverAndMenuItems() {
        XCTAssertEqual(TitleSearchQueryResolver.resolve("異世界転生 第3話")?.coreTitle, "異世界転生")
        XCTAssertEqual(TitleSearchQueryResolver.resolve("放課後メモ #12")?.coreTitle, "放課後メモ")
        XCTAssertEqual(TitleSearchQueryResolver.resolve("星屑ダイアリー (2)")?.coreTitle, "星屑ダイアリー")
        XCTAssertEqual(TitleSearchQueryResolver.resolve("My Comic Ep.5")?.coreTitle, "My Comic")
        XCTAssertEqual(TitleSearchQueryResolver.resolve("物語その3")?.coreTitle, "物語")
        XCTAssertEqual(TitleSearchQueryResolver.resolve("夏の日【完結】")?.coreTitle, "夏の日")
        XCTAssertEqual(TitleSearchQueryResolver.resolve("Short story 1/3")?.coreTitle, "Short story")
        XCTAssertEqual(TitleSearchQueryResolver.resolve("日常③")?.coreTitle, "日常")
        XCTAssertEqual(TitleSearchQueryResolver.resolve("冒険ログ 第4話 【完結】")?.coreTitle, "冒険ログ")

        // Must NOT over-strip titles whose numbers are part of the core title or leave <2 chars
        XCTAssertNil(TitleSearchQueryResolver.resolve("Persona 5")?.coreTitle)
        XCTAssertNil(TitleSearchQueryResolver.resolve("FF14")?.coreTitle)
        XCTAssertNil(TitleSearchQueryResolver.resolve("2026")?.coreTitle)
        XCTAssertNil(TitleSearchQueryResolver.resolve("第1話")?.coreTitle)

        let manga = Illust(
            id: 500, title: "星屑ダイアリー 第3話", caption: nil, type: "manga", imageUrls: nil, user: nil,
            tags: nil, pageCount: 8, width: 100, height: 100, totalBookmarks: 0, totalView: 0,
            isBookmarked: false, createDate: nil, metaSinglePage: nil, metaPages: nil,
            series: IllustSeriesRef(id: 99, title: "星屑シリーズ"), xRestrict: 0, illustAIType: 0
        )
        let copy = Module7Copy(tag: "zh-Hans")
        let items = ArtworkTitleSearch.buildMenuItems(illust: manga, copy: copy, includeSeriesShortcut: true)
        XCTAssertEqual(items.count, 5) // series-manga, full-manga, all-artworks, open-series, copy
        XCTAssertEqual(items[0].action, .searchByTitle(query: "星屑ダイアリー", mangaOnly: true))
        XCTAssertEqual(
            items[0].action.route(),
            .searchResults(word: "星屑ダイアリー", section: "illust", searchTargetRaw: "title_and_caption", contentTypeRaw: "manga")
        )
        XCTAssertEqual(items[3].action, .openSeries(seriesId: 99, seriesTitle: "星屑シリーズ"))
    }

    func testDownloadConcurrencyPolicyTierGatingAndClamping() {
        XCTAssertEqual(DownloadConcurrencyPolicy.allOptions.map(\.count), [1, 2, 3, 8, 16])
        XCTAssertEqual(DownloadConcurrencyPolicy.effectiveConcurrency(configured: 1, currentTier: .free), 1)
        XCTAssertEqual(DownloadConcurrencyPolicy.effectiveConcurrency(configured: 5, currentTier: .free), 3)
        XCTAssertEqual(DownloadConcurrencyPolicy.effectiveConcurrency(configured: 16, currentTier: .free), 3)
        XCTAssertEqual(DownloadConcurrencyPolicy.effectiveConcurrency(configured: 8, currentTier: .pro), 8)
        XCTAssertEqual(DownloadConcurrencyPolicy.effectiveConcurrency(configured: 16, currentTier: .pro), 8)
        XCTAssertEqual(DownloadConcurrencyPolicy.effectiveConcurrency(configured: 12, currentTier: .pro), 8)
        XCTAssertEqual(DownloadConcurrencyPolicy.effectiveConcurrency(configured: 16, currentTier: .max), 16)
        XCTAssertEqual(DownloadConcurrencyPolicy.effectiveConcurrency(configured: 32, currentTier: .max), 16)
        XCTAssertEqual(DownloadConcurrencyPolicy.effectiveConcurrency(configured: 0, currentTier: .max), 1)
    }

    @MainActor
    func testTwoStageBookmarkHapticsParameters() {
        let on = BookmarkHaptics.parameters(for: true)
        XCTAssertEqual(on.pressIntensity, 0.80, accuracy: 0.001)
        XCTAssertEqual(on.releaseIntensity, 0.34, accuracy: 0.001)
        XCTAssertEqual(on.gapMilliseconds, 110)

        let off = BookmarkHaptics.parameters(for: false)
        XCTAssertEqual(off.pressIntensity, 0.36, accuracy: 0.001)
        XCTAssertEqual(off.releaseIntensity, 0.22, accuracy: 0.001)
        XCTAssertEqual(off.gapMilliseconds, 110)
    }

    func testFollowingOffsetCapAndWithinReachStaleDeletion() async throws {
        XCTAssertFalse(isBeyondFollowingOffsetCap(nil))
        XCTAssertFalse(isBeyondFollowingOffsetCap("https://app-api.pixiv.net/v1/user/following?offset=5000"))
        XCTAssertTrue(isBeyondFollowingOffsetCap("https://app-api.pixiv.net/v1/user/following?offset=5001"))
        XCTAssertTrue(isBeyondFollowingOffsetCap("https://app-api.pixiv.net/v1/user/following?offset=5010"))

        let dbURL = FileManager.default.temporaryDirectory
            .appendingPathComponent("mirror-cap-test-\(UUID().uuidString).sqlite")
        defer { try? FileManager.default.removeItem(at: dbURL) }

        let db = BookmarkMirrorDatabase(storageURL: dbURL)
        let shelf = BookmarkShelf(ownerUid: 100, contentType: .user, restrict: .public)
        let now: Int64 = 1_700_000_000_000

        func row(id: Int64, seq: Int64, gen: Int) -> MirrorRow {
            let user = PixivUser(id: id, name: "User \(id)", account: "u\(id)", profileImageUrls: nil, isFollowed: true)
            let preview = UserPreview(user: user, illusts: [], novels: [], isMuted: false)
            return BookmarkMirrorMapper.fromUserPreview(
                shelf: shelf,
                preview: preview,
                bookmarkSeq: seq,
                generation: gen,
                now: now
            )
        }

        // Gen 1 stored 4 rows at seq 400, 300, 200, 100.
        // Gen 2 truncated after reaching seq 200: saw 400 and 200, missed 300 (unfollowed within reach) and 100 (beyond cap).
        let seed = [
            row(id: 4, seq: 400, gen: 2),
            row(id: 3, seq: 300, gen: 1),
            row(id: 2, seq: 200, gen: 2),
            row(id: 1, seq: 100, gen: 1),
        ]
        try await db.writePage(rows: seed.map(\.row), tags: seed.flatMap(\.tags))

        let removed = try await db.deleteStaleRowsWithinReach(shelfKey: shelf.key, generation: 2)
        XCTAssertEqual(removed, 1)
        let remaining = try await db.countOf(shelfKey: shelf.key)
        XCTAssertEqual(remaining, 3, "Row 300 within reach removed; row 100 beyond cap preserved")
        let row3 = try await db.findRow(shelfKey: shelf.key, targetId: 3)
        let row1 = try await db.findRow(shelfKey: shelf.key, targetId: 1)
        XCTAssertNil(row3)
        XCTAssertNotNil(row1)

        // Legacy upgrade case: truncated run wrote 0 rows in generation 3 -> MIN(bookmarkSeq) is NULL -> deletes 0 rows
        let removedOnEmptyGen = try await db.deleteStaleRowsWithinReach(shelfKey: shelf.key, generation: 3)
        XCTAssertEqual(removedOnEmptyGen, 0)
        let remainingAfterEmptyGen = try await db.countOf(shelfKey: shelf.key)
        XCTAssertEqual(remainingAfterEmptyGen, 3)
    }

    // MARK: - 7-Language Localization Audit

    func testModule7StringsCompleteAcrossAll7Locales() {
        let expectedLocales = ["en", "ja", "ko", "ru", "tr", "zh-Hans", "zh-Hant"]
        XCTAssertEqual(Module7Copy.supportedLocales(), expectedLocales)
        let baseKeys = Module7Copy.allKeys
        XCTAssertGreaterThanOrEqual(baseKeys.count, 65)

        for locale in expectedLocales {
            let table = Module7Copy.rawTable(for: locale)
            let missing = baseKeys.subtracting(table.keys)
            XCTAssertTrue(missing.isEmpty, "Missing keys in \(locale): \(missing)")
            for (k, v) in table {
                XCTAssertFalse(v.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, "Empty value for \(k) in \(locale)")
            }
        }
    }

    // MARK: - Visual Snapshot Verification (Light & Dark)

    @MainActor
    func testModule7VisualSnapshots() {
        let onboarding = OnboardingStore()
        onboarding.apply(tag: "zh-Hans")
        let copy = Module7Copy(tag: "zh-Hans")

        // 1. Web Login Ready Bars (Verifying / Ready / Finishing) + History Unavailable Bars
        let barsView = VStack(spacing: 14) {
            Text("Web Login Two-Stage Floating Bars")
                .font(.montserratBold(14))
                .foregroundStyle(Theme.v3Text1)
                .frame(maxWidth: .infinity, alignment: .leading)
            WebLoginReadyBarView(state: .verifying, copy: copy, onNext: {}, onCollapse: {})
            WebLoginReadyBarView(state: .ready, copy: copy, onNext: {}, onCollapse: {})
            WebLoginReadyBarView(state: .finishing, copy: copy, onNext: {}, onCollapse: {})

            Divider().padding(.vertical, 4)

            Text("Cloud History Unavailable Bars")
                .font(.montserratBold(14))
                .foregroundStyle(Theme.v3Text1)
                .frame(maxWidth: .infinity, alignment: .leading)
            HistoryUnavailableBarView(reason: .permission, copy: copy, onExplain: {}, onDismiss: {})
            HistoryUnavailableBarView(reason: .service, copy: copy, onExplain: {}, onDismiss: {})
        }
        .padding(16)
        .background(Theme.v3Bg)
        .environment(onboarding)

        attachSnapshot(barsView, name: "m7-bars-light", size: CGSize(width: 393, height: 520), style: .light)
        attachSnapshot(barsView, name: "m7-bars-dark", size: CGSize(width: 393, height: 520), style: .dark)

        // 2. Download Concurrency Tier Picker Sheet (Free user seeing PRO/MAX locked badges)
        let concurrencySheet = DownloadConcurrencyPickerSheet(
            configuredConcurrency: .constant(3),
            currentTier: .free,
            onUpgradeRequested: {},
            onChanged: { _ in }
        )
        .environment(onboarding)

        attachSnapshot(concurrencySheet, name: "m7-concurrency-light", size: CGSize(width: 393, height: 420), style: .light)
        attachSnapshot(concurrencySheet, name: "m7-concurrency-dark", size: CGSize(width: 393, height: 420), style: .dark)

        // 3. Comments Disabled Banner & Bulk Select Download Badges
        let sampleIllusts = [
            Illust(
                id: 1, title: "Full Downloaded", caption: nil, type: "illust", imageUrls: nil, user: nil,
                tags: nil, pageCount: 3, width: 100, height: 100, totalBookmarks: 0, totalView: 0,
                isBookmarked: false, createDate: nil, metaSinglePage: nil, metaPages: nil,
                series: nil, xRestrict: 0, illustAIType: 0, commentAccessControl: 1
            ),
            Illust(
                id: 2, title: "Partial Multi", caption: nil, type: "manga", imageUrls: nil, user: nil,
                tags: nil, pageCount: 6, width: 100, height: 100, totalBookmarks: 0, totalView: 0,
                isBookmarked: false, createDate: nil, metaSinglePage: nil, metaPages: nil,
                series: nil, xRestrict: 0, illustAIType: 0, commentAccessControl: 0
            ),
            Illust(
                id: 3, title: "Ugoira Downloaded", caption: nil, type: "ugoira", imageUrls: nil, user: nil,
                tags: nil, pageCount: 1, width: 100, height: 100, totalBookmarks: 0, totalView: 0,
                isBookmarked: false, createDate: nil, metaSinglePage: nil, metaPages: nil,
                series: nil, xRestrict: 0, illustAIType: 0, commentAccessControl: 0
            ),
        ]

        let disabledAndBulk = VStack(spacing: 16) {
            // Comments disabled static banner
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.exclamationmark.bubble.right")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.v3Text2)
                Text(copy("comments_disabled_by_author"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.v3Text2)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 15)
            .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
            .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.v3CardHairline, lineWidth: 1))

            // Comments disabled empty state
            VStack(spacing: 12) {
                Image(systemName: "bubble.left.and.exclamationmark.bubble.right")
                    .font(.system(size: 44, weight: .light))
                    .foregroundStyle(Theme.brand.opacity(0.60))
                Text(copy("comments_disabled_by_author"))
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.v3Text2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 22)
            .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))

            // Bulk Select Grid preview with Downloaded / Partial / GIF badges
            HStack(spacing: 8) {
                bulkPreviewCard(illust: sampleIllusts[0], badge: .full, selected: true, copy: copy)
                bulkPreviewCard(illust: sampleIllusts[1], badge: .partial, selected: false, copy: copy)
                bulkPreviewCard(illust: sampleIllusts[2], badge: .full, selected: true, copy: copy)
            }
        }
        .padding(16)
        .background(Theme.v3Bg)
        .environment(onboarding)

        attachSnapshot(disabledAndBulk, name: "m7-comments-bulk-dark", size: CGSize(width: 393, height: 420), style: .dark)
        attachSnapshot(disabledAndBulk, name: "m7-comments-bulk-light", size: CGSize(width: 393, height: 420), style: .light)
    }

    @MainActor
    private func bulkPreviewCard(illust: Illust, badge: DownloadBadgeState, selected: Bool, copy: Module7Copy) -> some View {
        ZStack {
            LinearGradient(
                colors: [Theme.brand.opacity(0.35), Theme.v3Surface2],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            )
        }
        .frame(height: 118)
        .frame(maxWidth: .infinity)
        .clipShape(.rect(cornerRadius: 10))
        .overlay(alignment: .topTrailing) {
            if (illust.pageCount ?? 1) > 1 {
                Text("\(illust.pageCount ?? 1)P")
                    .font(.system(size: 9, weight: .bold))
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(.black.opacity(0.6), in: .capsule)
                    .foregroundStyle(.white)
                    .padding(5)
            }
        }
        .overlay(alignment: .bottomLeading) {
            VStack(alignment: .leading, spacing: 4) {
                if illust.type == "ugoira" {
                    Text("GIF")
                        .font(.system(size: 9, weight: .bold))
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.68), in: .capsule)
                        .foregroundStyle(Color(hex: 0xFFB454))
                }
                if badge != .none {
                    Text(copy(badge == .full ? "illust_badge_downloaded" : "illust_badge_partially_downloaded"))
                        .font(.system(size: 10, weight: .bold))
                        .lineLimit(1)
                        .padding(.horizontal, 7).padding(.vertical, 3)
                        .background(Theme.brand, in: .capsule)
                        .foregroundStyle(.white)
                }
            }
            .padding(6)
            .padding(.trailing, 28)
        }
        .overlay {
            RoundedRectangle(cornerRadius: 10)
                .strokeBorder(selected ? Theme.brand : Color.clear, lineWidth: 3)
        }
        .overlay(alignment: .bottomTrailing) {
            Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                .font(.title3)
                .foregroundStyle(selected ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(Color.white))
                .background(Circle().fill(.black.opacity(0.25)))
                .padding(5)
        }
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
        host.view.backgroundColor = style == .dark
            ? UIColor(red: 8 / 255, green: 8 / 255, blue: 12 / 255, alpha: 1)
            : UIColor(red: 250 / 255, green: 250 / 255, blue: 250 / 255, alpha: 1)

        let window = UIWindow(frame: CGRect(origin: .zero, size: size))
        window.overrideUserInterfaceStyle = style
        window.rootViewController = host
        window.makeKeyAndVisible()
        host.view.setNeedsLayout()
        host.view.layoutIfNeeded()
        RunLoop.main.run(until: Date(timeIntervalSinceNow: 0.20))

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
}
