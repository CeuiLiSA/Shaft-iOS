import XCTest
import SwiftUI
import UIKit
import SQLite3
@testable import Shaft_iOS

final class SettingsPortRegressionTests: XCTestCase {
    @MainActor
    func testCancelledUgoiraLoadDoesNotResetItsReplacement() async throws {
        let firstStarted = expectation(description: "first playback request")
        let secondStarted = expectation(description: "replacement playback request")
        var requests: [CheckedContinuation<UgoiraAnimation, Error>] = []
        let loader = UgoiraLoader {
            try await withCheckedThrowingContinuation { continuation in
                requests.append(continuation)
                if requests.count == 1 { firstStarted.fulfill() }
                else { secondStarted.fulfill() }
            }
        }

        let first = Task { await loader.load(request: 0) }
        await fulfillment(of: [firstStarted], timeout: 2)
        first.cancel()
        let second = Task { await loader.load(request: 0) }
        await fulfillment(of: [secondStarted], timeout: 2)

        let cancelled = try XCTUnwrap(requests.first)
        cancelled.resume(throwing: CancellationError())
        await first.value
        if case .loading = loader.state {} else { XCTFail("Replacement must remain in progress") }
        let replacement = try XCTUnwrap(requests.dropFirst().first)
        replacement.resume(returning: UgoiraAnimation(frames: [.init(image: UIImage(), duration: 0.1)]))
        await second.value
        if case .ready(let animation) = loader.state {
            XCTAssertEqual(animation.frames.count, 1)
        } else {
            XCTFail("Replacement must publish the animation")
        }
    }

    @MainActor
    func testCommentPaginationCanRetryAfterAnEntirePageIsFiltered() async throws {
        let settings = AppSettingsStore.shared
        let saved = settings.filterComment
        settings.filterComment = true
        defer { settings.filterComment = saved }

        let first = try decodeComments(#"{"comments":[{"id":1,"comment":"https://discord.gg/example"}],"next_url":"next"}"#)
        let second = try decodeComments(#"{"comments":[{"id":1,"comment":"https://discord.gg/example"},{"id":2,"comment":"Nice drawing!"}]}"#)
        var nextAttempts = 0
        let model = CommentsViewModel(target: .novel(123)) { cursor in
            guard let cursor else { return first }
            XCTAssertEqual(cursor, "next")
            nextAttempts += 1
            if nextAttempts == 1 { throw URLError(.networkConnectionLost) }
            return second
        }
        await model.load()
        XCTAssertTrue(CommentSpamFilter.visible(model.comments).isEmpty)
        await model.loadMore()
        XCTAssertNotNil(model.paginationError)
        XCTAssertEqual(model.nextUrl, "next")
        await model.loadMore()
        XCTAssertNil(model.paginationError)
        XCTAssertNil(model.nextUrl)
        XCTAssertEqual(model.comments.map(\.id), [1, 2])
        XCTAssertEqual(CommentSpamFilter.visible(model.comments).map(\.id), [2])
    }

    func testCommentPostingAcceptsLegacyEmptySuccessAndReturnedComment() async throws {
        let config = URLSessionConfiguration.ephemeral
        config.protocolClasses = [CommentWriteFixture.self]
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        let api = PixivAPI(tokenProvider: CommentFixtureTokenProvider(), session: session)

        let novel = try await api.postNovelComment(123, comment: "A comment")
        XCTAssertNil(novel.comment)
        let artwork = try await api.postIllustComment(456, comment: "", stampID: 1)
        XCTAssertEqual(artwork.comment?.id, 321)
    }

    @MainActor
    func testWorkCommentsAndPreviewDrawFullWidthSeparators() async throws {
        let fixture = try decodeComments(#"""
        {"comments":[
          {"id":1,"comment":"The details in this illustration are wonderful. (star)","date":"2026-11-29T15:28:00+09:00","user":{"id":10,"name":"Kirari"},"has_replies":true},
          {"id":2,"comment":"很喜欢这幅画的光影！","date":"2026-11-28T20:03:00+09:00","user":{"id":20,"name":"月白"},"has_replies":true},
          {"id":3,"comment":"ありがとうございます！","date":"2026-11-27T13:45:00+09:00","user":{"id":30,"name":"Minato"}}
        ]}
        """#)
        let target = AppRoute.CommentTarget.novel(123, authorID: 10)
        let model = CommentsViewModel(target: target) { _ in fixture }
        model.comments = fixture.comments
        model.loadedReplies = [2]
        model.replies[2] = Array(fixture.comments.suffix(1))

        let language = OnboardingStore()
        language.chosenTag = "zh-Hans"
        for dark in [false, true] {
            try await assertCommentSeparators(
                NavigationStack { CommentsView(model: model) }.environment(language),
                name: "work-comments", dark: dark
            )
            try await assertCommentSeparators(
                V3CommentPreviewRows(comments: fixture.comments[...], authorID: 10)
                    .background(Theme.v3Bg)
                    .environment(language),
                name: "work-comment-preview", dark: dark
            )
        }
    }

    @MainActor
    private func assertCommentSeparators<Content: View>(_ content: Content, name: String, dark: Bool) async throws {
        let bounds = CGRect(x: 0, y: 0, width: 414, height: 852)
        let host = UIHostingController(rootView: content
            .frame(width: bounds.width, height: bounds.height, alignment: .top)
            .background(Theme.v3Bg)
            .environment(\.colorScheme, dark ? .dark : .light)
            .ignoresSafeArea())
        host.overrideUserInterfaceStyle = dark ? .dark : .light
        let window = UIWindow(frame: bounds)
        window.rootViewController = host
        window.isHidden = false
        defer { window.isHidden = true }
        try await Task.sleep(for: .milliseconds(300))

        let format = UIGraphicsImageRendererFormat()
        format.scale = 2
        let screenshot = UIGraphicsImageRenderer(bounds: bounds, format: format).image { _ in
            host.view.drawHierarchy(in: bounds, afterScreenUpdates: true)
        }
        let attachment = XCTAttachment(data: try XCTUnwrap(screenshot.pngData()), uniformTypeIdentifier: "public.png")
        attachment.name = "\(name)-\(dark ? "dark" : "light")"
        attachment.lifetime = .keepAlways
        add(attachment)

        let image = try XCTUnwrap(screenshot.cgImage)
        let context = try XCTUnwrap(CGContext(
            data: nil, width: image.width, height: image.height, bitsPerComponent: 8,
            bytesPerRow: image.width * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!,
            bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue
        ))
        context.draw(image, in: CGRect(x: 0, y: 0, width: image.width, height: image.height))
        let pixels = try XCTUnwrap(context.data).assumingMemoryBound(to: UInt8.self)
        // SwiftUI can split a half-point line across two pixels at fractional row positions.
        let dividerRange = dark ? 22...56 : 202...236
        let matchingRows = (0..<image.height).filter { y in
            let left = (y * image.width) * 4
            let right = left + (image.width - 1) * 4
            let middle = left + (image.width / 2) * 4
            return [left, middle, right].allSatisfy { offset in
                dividerRange.contains(Int(pixels[offset])) &&
                    abs(Int(pixels[offset]) - Int(pixels[offset + 2])) <= 6
            }
        }
        XCTAssertGreaterThanOrEqual(matchingRows.count, 2, "Expected dividers from edge to edge")
    }

    @MainActor
    func testNovelLimitsRejectOutOfRangeThresholdsAndLeaveSharedMuteUnchanged() throws {
        let decoder = JSONDecoder()
        let short = try decoder.decode(Novel.self, from: Data(#"{"id":1,"text_length":100}"#.utf8))
        let unstated = try decoder.decode(Novel.self, from: Data(#"{"id":2}"#.utf8))
        let settings = AppSettingsStore.shared
        let saved = settings.novelFilterMinTextLength
        let savedMaximum = settings.novelFilterMaxTextLength
        settings.novelFilterMinTextLength = 500
        settings.novelFilterMaxTextLength = 0
        defer {
            settings.novelFilterMinTextLength = saved
            settings.novelFilterMaxTextLength = savedMaximum
        }
        XCTAssertFalse(settings.novelLimits.includes(short))
        XCTAssertTrue(settings.novelLimits.includes(unstated))
        XCTAssertEqual(MuteStore().filter([short]).map(\.id), [1])
        let invalid = NovelLimits(minimumLength: 500, maximumLength: 100, maximumTagLength: .max)
        XCTAssertEqual(invalid.maximumTagLength, 0)
        XCTAssertTrue(invalid.includes(short))
    }

    @MainActor
    func testRestoredNovelLimitsAreNormalizedBeforeAnotherBackup() {
        let defaults = UserDefaults.standard
        let fields = ["st_novelFilterMinTextLength", "st_novelFilterMaxTextLength", "st_novelFilterMaxTagNameLength"]
        let original = fields.map { defaults.object(forKey: $0) }
        let settings = AppSettingsStore.shared
        defer {
            for (field, value) in zip(fields, original) { defaults.set(value, forKey: field) }
            settings.reload()
        }
        for (field, value) in zip(fields, [500, 100, Int(Int32.max) + 1]) {
            defaults.set(value, forKey: field)
        }
        settings.reload()
        XCTAssertEqual(fields.map { defaults.integer(forKey: $0) }, [0, 0, 0])
        XCTAssertEqual(settings.novelLimits.maximumTagLength, 0)
    }

    private func decodeComments(_ json: String) throws -> CommentsResponse {
        try JSONDecoder().decode(CommentsResponse.self, from: Data(json.utf8))
    }
}

private struct CommentFixtureTokenProvider: PixivTokenProvider {
    func currentAccessToken() async -> String? { "comment-fixture" }
    func refreshAccessToken() async -> String? { nil }
}

private final class CommentWriteFixture: URLProtocol {
    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }

    override func startLoading() {
        guard let url = request.url else {
            client?.urlProtocol(self, didFailWithError: URLError(.badURL))
            return
        }
        let status: Int
        switch url.path {
        case "/v1/novel/comment/add": status = 204
        case "/v1/illust/comment/add": status = 200
        default: status = 404
        }
        guard let response = HTTPURLResponse(url: url, statusCode: status, httpVersion: nil, headerFields: nil) else {
            client?.urlProtocol(self, didFailWithError: URLError(.badServerResponse))
            return
        }
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        if status == 200 {
            client?.urlProtocol(self, didLoad: Data(#"{"comment":{"id":321,"stamp":{"stamp_id":1}}}"#.utf8))
        }
        client?.urlProtocolDidFinishLoading(self)
    }

    override func stopLoading() {}
}

/// Pure-logic checks for the 2026-09 Android sync (TTS text, following-mirror
/// paging, pinned combos, APCA, HSV).
final class AndroidSyncPortTests: XCTestCase {

    // MARK: NovelTtsText

    func testSplitKeepsSourceOffsetsAndSentenceBoundaries() {
        // A sentence boundary is only used when it falls in the back half of the
        // window; otherwise the window is cut hard (upstream NovelTtsText.split).
        let text = "第一句话好。第二句。第三"
        let segments = NovelTtsText.split(text, maxChars: 8)
        XCTAssertEqual(segments.map(\.text), ["第一句话好。", "第二句。第三"])
        XCTAssertEqual(NovelTtsText.split("第一句。第二句很长很长", maxChars: 8).map(\.text), ["第一句。第二句很", "长很长"])
        let ns = text as NSString
        for s in segments {
            XCTAssertEqual(ns.substring(with: NSRange(location: s.sourceStart, length: s.sourceEnd - s.sourceStart)), s.text)
        }
    }

    func testSplitNeverCutsASurrogatePair() {
        let text = String(repeating: "a", count: 3) + "😀" + "bbbb"
        let segments = NovelTtsText.split(text, maxChars: 4)
        XCTAssertFalse(segments.contains { $0.text.unicodeScalars.contains { $0.value == 0xFFFD } })
        XCTAssertEqual(segments.map(\.text).joined(), text)
    }

    func testDetectsJapaneseByKana() {
        XCTAssertEqual(NovelTtsText.detectLanguage("こんにちは世界"), "ja-JP")
        XCTAssertNil(NovelTtsText.detectLanguage("你好世界"))
        XCTAssertEqual(NovelTtsText.maxChars(forLanguage: "ja-JP"), NovelTtsText.japaneseMaxChars)
    }

    func testSegmentsStartMidParagraph() {
        let tokens: [ContentToken] = [
            .chapter(sourceStart: 0, sourceEnd: 5, title: "第一章"),
            .paragraph(sourceStart: 6, sourceEnd: 16, text: "0123456789", textSourceStart: 6, inlineSpans: []),
        ]
        let segments = NovelTtsText.segmentsFromTokens(tokens, startCharIndex: 10)
        XCTAssertEqual(segments.map(\.text), ["456789"])
        XCTAssertEqual(segments.first?.sourceStart, 10)
        XCTAssertEqual(NovelTtsText.paragraphStart(tokens, charIndex: 12), 6)
        XCTAssertEqual(NovelTtsText.paragraphStart(tokens, charIndex: 2), 0)
    }

    // MARK: Following mirror paging

    func testOverlapRewindsOffsetButNeverBackToCurrentPage() {
        let next = "https://app-api.pixiv.net/v1/user/following?user_id=1&restrict=public&offset=30"
        XCTAssertEqual(overlapNextUrl(requested: nil, next: next, overlap: 5),
                       "https://app-api.pixiv.net/v1/user/following?user_id=1&restrict=public&offset=25")
        let page2 = "https://app-api.pixiv.net/v1/user/following?user_id=1&restrict=public&offset=28"
        // Rewinding 5 from 30 would land before the current page (28) → clamp to 29.
        XCTAssertEqual(overlapNextUrl(requested: page2, next: next, overlap: 5),
                       "https://app-api.pixiv.net/v1/user/following?user_id=1&restrict=public&offset=29")
        XCTAssertEqual(overlapNextUrl(requested: nil, next: "https://x/y?max_bookmark_id=9", overlap: 5), "https://x/y?max_bookmark_id=9")
        XCTAssertNil(overlapNextUrl(requested: nil, next: nil, overlap: 5))
    }

    // MARK: Pinned combos

    func testSearchTermsCombinationIdentity() {
        XCTAssertTrue(SearchTerms.same(["原神", "胡桃"], ["胡桃", "原神"]))
        XCTAssertFalse(SearchTerms.same(["a", "OR", "b"], ["b", "OR", "a"]))
        XCTAssertEqual(SearchTerms.split("  原神   胡桃 "), ["原神", "胡桃"])
        XCTAssertEqual(SearchTerms.displayName(["原神", "胡桃"]), "原神 + 胡桃")
    }

    // MARK: Colour

    func testApcaReferenceValues() {
        XCTAssertEqual(ApcaContrast.lc(text: .black, background: .white), 106, accuracy: 1)
        XCTAssertEqual(ApcaContrast.lc(text: .white, background: .black), -107.9, accuracy: 1)
    }

    func testTagLegibilityZeroBoostIsUnchangedAndFullBoostReachesBodyLine() {
        let base = TagLegibility.originalTextUIColor(isDark: true, boost: 0)
        let traits = UITraitCollection(userInterfaceStyle: .dark)
        XCTAssertEqual(base.rgb24, UIColor(Theme.v3TagText).resolvedColor(with: traits).rgb24)
        let boosted = TagLegibility.originalTextUIColor(isDark: true, boost: 1)
        let bg = TagLegibility.composite(UIColor(Theme.brand), alpha: 0.2, over: UIColor(Theme.v3CardFill).resolvedColor(with: traits))
        XCTAssertGreaterThanOrEqual(abs(ApcaContrast.lc(text: boosted, background: bg)), 74.5)
    }

    func testHsvRoundTripAndHexNormalize() {
        for rgb: UInt32 in [0xFF0000, 0x10B7F5, 0x333333, 0xFFFFFF, 0x000000] {
            XCTAssertEqual(HSV(rgb: rgb).rgb, rgb)
        }
        XCTAssertEqual(HSV.normalize("#abc"), "#AABBCC")
        XCTAssertNil(HSV.normalize("#12345"))
        XCTAssertEqual(HSV.parse("10b7f5"), 0x10B7F5)
    }

    // MARK: Tablet columns

    func testAdaptiveColumnsNeverFewerThanTheSetting() {
        XCTAssertGreaterThanOrEqual(AdaptiveStaggerColumns.columns(contentWidth: 300, base: 3), 3)
    }

    func testTagRankDecodesCursorAndMixedPreviewShapes() throws {
        let page = try ShaftApiV2Client.decodeCorpusTags(Data("""
        {"tags":[{"name":"原神","count":103,"preview":["https://example.com/1",{"url":"https://example.com/2"}]}],"next_cursor":"abc=="}
        """.utf8))
        XCTAssertEqual(page.nextCursor, "abc==")
        XCTAssertEqual(page.tags.first?.count, 103)
        XCTAssertEqual(page.tags.first?.previewURLs, ["https://example.com/1", "https://example.com/2"])
        XCTAssertNil(try ShaftApiV2Client.decodeCorpusTags(Data(#"{"tags":[],"next_cursor":null}"#.utf8)).nextCursor)
    }

    func testPinnedSearchAndXMLSupportJapaneseAndTranslatedNames() throws {
        let tag = PinnedTag(name: "ﾐｸ", translatedName: "Hatsune & \"Friends\"", previewURLs: [], pinnedAt: .init(timeIntervalSince1970: 1))
        let snapshot = PinnedSnapshot(tags: [tag], users: [], history: [
            SearchHistoryEntry(keyword: "123", kind: .novelId, searchTime: .init(timeIntervalSince1970: 10)),
        ])
        let terms = PinnedSearchMatcher.normalize("みく ＦＲＩＥＮＤＳ").split(separator: " ").map(String.init)
        XCTAssertEqual(snapshot.matching(terms).tags, [tag])
        let xml = PinnedExportFormatter.format(snapshot, as: .xml, sections: [.tags, .history], language: "en")
        let parser = XMLParser(data: Data(xml.utf8))
        XCTAssertTrue(parser.parse(), parser.parserError?.localizedDescription ?? "")
        XCTAssertTrue(xml.contains("&amp; &quot;Friends&quot;"))
        XCTAssertTrue(xml.contains(#"keyword="123" type="novel_id""#))
    }

    func testTranslatedHistorySurvivesBackupRoundTrip() throws {
        let date = Date(timeIntervalSince1970: 8)
        let entry = SearchHistoryEntry(keyword: "ねこ", kind: .keyword, searchTime: date, translatedName: "猫")
        let row = try ShaftBackupBridge.searchRow(entry)
        let prepared = try ShaftBackupBridge.prepare(ShaftBackup(searchEntityList: [row]))
        XCTAssertEqual(prepared.searches, [entry])
    }

    func testPinnedAuthorBackupCanReexportAnOutOfRangeTimestamp() throws {
        let value = BackupValue.object(["id": .integer(42), "json": .string(#"{"id":42,"name":"Artist"}"#),
                                        "recordType": .integer(9), "updatedTime": .integer(.max)])
        let author = try XCTUnwrap(PinnedAuthor(backup: value))
        let row = try author.backupRow()
        XCTAssertEqual(row.object?["id"]?.number, 42)
        XCTAssertEqual(row.object?["updatedTime"]?.number, 0)
    }

    func testChatAlbumFrameOrderAndBackwardsCompatibility() throws {
        let ids = ["first", "second", "third"]
        let outgoing = ChatFrameEncoder.msg1v1(toUid: 246, clientMsgId: "id", text: "[Photo]", mediaIDs: ids)
        let json = try XCTUnwrap(JSONSerialization.jsonObject(with: Data(outgoing.utf8)) as? [String: Any])
        XCTAssertEqual(json["media_ids"] as? [String], ids)
        XCTAssertEqual(json["to_uid"] as? Int, 246)

        let frame = #"{"kind":"msg","room":"global","uid":10,"client_msg_id":"id","ts":123,"has_attachment":true}"#
        guard case .msg(let message) = ChatFrameDecoder.decode(frame) else { return XCTFail("Missing chat message") }
        XCTAssertEqual(ChatMessage.fromBroadcast(message)?.hasAttachment, true)
        let old = try JSONDecoder().decode(ChatHistoryItem.self, from: Data(#"{"id":1,"uid":10,"ts":123}"#.utf8))
        XCTAssertNil(ChatMessage.fromHistory(old, room: "global").hasAttachment)
    }

    func testChatAlbumTilesStayInsideTheContainerWithoutOverlap() {
        let ratios = [0.65, 1.5, 0.8, 2.1, 1, 1, 0.52, 2.2, 0.7]
        for count in 1...9 {
            let cells = ChatAlbumLayout.rectangles(width: 214, ratios: Array(ratios.prefix(count)))
            XCTAssertEqual(cells.count, count)
            XCTAssertEqual(cells.map(\.maxX).max(), 214)
            for (index, cell) in cells.enumerated() {
                XCTAssertGreaterThan(cell.width, 0)
                XCTAssertGreaterThan(cell.height, 0)
                XCTAssertFalse(cells.prefix(index).contains { $0.intersects(cell) })
            }
        }
        let portraitLead = ChatAlbumLayout.rectangles(width: 214, ratios: Array(ratios.prefix(3)))
        XCTAssertEqual(portraitLead[1].minX, portraitLead[2].minX)
        XCTAssertEqual(portraitLead[0].maxY, portraitLead[2].maxY)
    }

    func testFollowingWithoutVisiblePreviewsIsUnavailableAfterSync() throws {
        let shelf = BookmarkShelf(ownerUid: 99, contentType: .user, restrict: .public)
        func visibility(_ json: String, loaded: Bool = true) throws -> Bool {
            let preview = try JSONDecoder().decode(UserPreview.self, from: Data(json.utf8))
            return BookmarkMirrorMapper.fromUserPreview(shelf: shelf, preview: preview,
                bookmarkSeq: 0, generation: 1, now: 1, previewLoaded: loaded).row.isVisible
        }
        XCTAssertFalse(try visibility(#"{"user":{"id":1},"illusts":[],"novels":[]}"#))
        XCTAssertFalse(try visibility(#"{"user":{"id":1},"illusts":[{"id":4,"visible":false}]}"#))
        XCTAssertTrue(try visibility(#"{"user":{"id":1},"novels":[{"id":4}]}"#))
        XCTAssertTrue(try visibility(#"{"user":{"id":1},"illusts":[]}"#, loaded: false))
        var filter = BookmarkFilter(shelfKey: shelf.key)
        filter.validity = .invalidOnly
        filter.keyword = "artist"
        let selection = BookmarkMirrorQuery.targetIDs(filter)
        XCTAssertTrue(selection.sql.contains("isVisible = 0"))
        XCTAssertTrue(selection.sql.contains("searchText LIKE"))
    }

    func testNovelReadingProgressUsesMeasuredScrollAndKeepsLegacyPageFallback() {
        typealias Progress = ReaderProgressStore.Progress
        XCTAssertEqual(Progress(charIndex: 97, pageIndex: 0, totalPages: 0, scrollPercent: 100).readingPercent(textLength: 100), 100)
        XCTAssertEqual(Progress(charIndex: 0, pageIndex: 0, totalPages: 0, scrollPercent: 50).readingPercent(textLength: 0), 50)
        XCTAssertEqual(Progress(charIndex: 900, pageIndex: 1, totalPages: 10, scrollPercent: nil).readingPercent(textLength: 1000), 20)
        XCTAssertEqual(Progress(charIndex: 100, pageIndex: 0, totalPages: 0, scrollPercent: nil).readingPercent(textLength: 200), 50)
        XCTAssertNil(Progress(charIndex: 0, pageIndex: 0, totalPages: 10, scrollPercent: 0).readingPercent(textLength: 200))
        XCTAssertEqual(Progress.scrollPercent(for: 0.999), 99)
        XCTAssertEqual(Progress.scrollPercent(for: 1), 100)
    }

    func testChatPhotoListSelectsMedium() throws {
        let photo = try JSONDecoder().decode(ChatPhoto.self, from: Data("""
        {"mediaId":"photo","width":3000,"height":2000,"resourceList":[
          {"type":"original","url":"https://example.com/original.png","expiresAt":123},
          {"type":"medium","url":"https://example.com/medium.webp","expiresAt":123}]}
        """.utf8))
        XCTAssertEqual(photo.thumbnail?.lastPathComponent, "medium.webp")
        XCTAssertEqual(photo.original?.lastPathComponent, "original.png")
    }

    func testChatKeepsUploadedAlbumOnRoomClosureAndIgnoresEarlierTimeout() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let store = ChatMessageStore(fileURL: folder.appendingPathComponent("chat.json"))
        let firstAttempt = UUID()
        let outgoing = ChatMessage(localKey: "album", serverId: nil, clientMsgId: "album", uid: 1,
                                   room: "global", displayName: nil, text: "[Photo]", illustId: nil, ts: 1, state: .sending,
                                   hasAttachment: true, mediaIDs: ["resource"], photoAttempt: firstAttempt)
        await store.upsert([outgoing])
        let removed = await store.rejectSend(room: "global", key: "album", dropText: true)
        XCTAssertFalse(removed)
        let retried = await store.beginPhotoRetry(room: "global", key: "album")
        let secondAttempt = try XCTUnwrap(retried?.photoAttempt)
        XCTAssertNotEqual(firstAttempt, secondAttempt)
        XCTAssertEqual(retried?.mediaIDs, ["resource"])

        await store.rejectSend(room: "global", key: "album", photoAttempt: firstAttempt)
        let statesAfterOldTimeout = await store.snapshot(room: "global", limit: 1)
        XCTAssertEqual(statesAfterOldTimeout.first?.state, .sending)
        await store.rejectSend(room: "global", key: "album", photoAttempt: secondAttempt)
        let statesAfterNewTimeout = await store.snapshot(room: "global", limit: 1)
        XCTAssertEqual(statesAfterNewTimeout.first?.state, .failed)
    }

    func testMirrorRemovalWinsAgainstAnAlreadyRequestedPage() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = BookmarkMirrorDatabase(storageURL: folder.appendingPathComponent("mirror.sqlite"))
        let shelf = BookmarkShelf(ownerUid: 7, contentType: .illust, restrict: .public)
        let work = try JSONDecoder().decode(Illust.self, from: Data(#"{"id":21,"visible":false,"tags":[{"name":"stale"}]}"#.utf8))
        let mapped = BookmarkMirrorMapper.fromIllust(shelf: shelf, illust: work, bookmarkSeq: 1, generation: 1, now: 1)
        try await db.writePage(rows: [mapped.row], tags: mapped.tags)
        let pageID = await db.startRemotePage(for: shelf)
        let removed = try await db.removeTarget(ownerUid: shelf.ownerUid, contentType: shelf.contentType, targetId: work.id)
        XCTAssertEqual(removed, 1)
        let written = try await db.writeRemotePage(pageID, rows: [mapped.row], tags: mapped.tags)
        XCTAssertTrue(written.isEmpty)
        let resurrected = try await db.findRow(shelfKey: shelf.key, targetId: work.id)
        XCTAssertNil(resurrected)
        let laterID = await db.startRemotePage(for: shelf)
        let later = try await db.writeRemotePage(laterID, rows: [mapped.row], tags: mapped.tags)
        XCTAssertEqual(later, [work.id])
    }

    func testFollowingMigrationKeepsEmptyLocalPlaceholderIneligibleForCleanup() async throws {
        let folder = URL.temporaryDirectory.appendingPathComponent(UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: folder) }
        let path = folder.appendingPathComponent("mirror.sqlite")
        let db = BookmarkMirrorDatabase(storageURL: path)
        let shelf = BookmarkShelf(ownerUid: 7, contentType: .user, restrict: .public)
        let sources = [
            #"{"user":{"id":21},"illusts":[],"novels":[]}"#,
            #"{"user":{"id":22},"illusts":[],"novels":[],"is_muted":false}"#,
            #"{"user":{"id":23},"illusts":[{"id":10,"visible":false}]}"#,
        ]
        let rows = try sources.map { json in
            let preview = try JSONDecoder().decode(UserPreview.self, from: Data(json.utf8))
            return BookmarkMirrorMapper.fromUserPreview(shelf: shelf, preview: preview, bookmarkSeq: preview.user.id,
                                                       generation: 1, now: 10, previewLoaded: false).row
        }
        try await db.writePage(rows: rows, tags: [])
        var raw: OpaquePointer?
        XCTAssertEqual(sqlite3_open_v2(path.path, &raw, SQLITE_OPEN_READWRITE, nil), SQLITE_OK)
        defer { sqlite3_close(raw) }
        XCTAssertEqual(sqlite3_exec(raw, """
            UPDATE bookmark_mirror_table SET isVisible=0 WHERE targetId=21;
            PRAGMA user_version=1;
            """, nil, nil, nil), SQLITE_OK)

        let upgraded = BookmarkMirrorDatabase(storageURL: path)
        var filter = BookmarkFilter(shelfKey: shelf.key)
        filter.validity = .invalidOnly
        let ids = try await upgraded.rawTargetIDs(BookmarkMirrorQuery.targetIDs(filter))
        XCTAssertEqual(Set(ids), [22, 23])
    }

    @MainActor
    func testArtlistCursorsAndShareRoutesDoNotLeaveTheirDesignatedEndpoint() throws {
        let cursor = "https://pixshaft.com/v1/artlists/123/works?after=30&limit=30&r18=2"
        let query = try XCTUnwrap(ArtlistAPI.worksQuery(cursor, id: 123))
        XCTAssertEqual(query.map(\.name), ["after", "limit"])
        XCTAssertNil(ArtlistAPI.worksQuery(cursor, id: 124))
        XCTAssertNil(ArtlistAPI.worksQuery("https://pixshaft.com.example.com/v1/artlists/123/works", id: 123))
        XCTAssertNil(ArtlistAPI.worksQuery("https://pixshaft.com:456/v1/artlists/123/works", id: 123))
        XCTAssertEqual(ArtlistChanges.linkID(URL(string: "shaftintent://artlist?id=123")!), 123)
        XCTAssertNil(ArtlistChanges.linkID(URL(string: "shaftintent://artlist?id=123&id=124")!))
    }

    func testArtlistDecodesPublicProjectionAndExportsOnlyExplicitlyAvailableWorks() throws {
        let lists = try JSONDecoder().decode(ArtlistPage.self, from: Data("""
        {"items":[{"id":12,"uid":345,"name":"Seaside","description":"","ownerName":"Artist",
        "workCount":2,"saveCount":4,"saved":true,"cover":{"id":678},"containsWork":true}],"nextBefore":9}
        """.utf8))
        XCTAssertEqual(lists.items.first?.cover?.id, 678)
        XCTAssertEqual(lists.items.first?.containsWork, true)
        XCTAssertEqual(lists.items.first?.shareURL.absoluteString, "https://pixshaft.com/artlists/12")
        let work = try JSONDecoder().decode(Illust.self, from: Data(#"{"id":3,"restrict":1,"is_mypixiv_only":true}"#.utf8))
        XCTAssertEqual(work.restrict, 1)
        XCTAssertEqual(work.isMypixivOnly, true)
    }
}
