import SwiftUI
import UIKit
import XCTest
@testable import Shaft_iOS

@MainActor
final class PublishWorkbenchTests: XCTestCase {
    private func makeTestPNGData(width: Int = 240, height: Int = 320, color: UIColor = .systemBlue) -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let image = UIGraphicsImageRenderer(size: CGSize(width: width, height: height), format: format).image { ctx in
            color.setFill()
            ctx.fill(CGRect(x: 0, y: 0, width: width, height: height))
            UIColor.white.withAlphaComponent(0.35).setFill()
            ctx.fill(CGRect(x: 24, y: 24, width: width - 48, height: height - 48))
        }
        return image.pngData() ?? Data()
    }

    private func writeTempFile(name: String, data: Data) throws -> URL {
        let dir = FileManager.default.temporaryDirectory
            .appendingPathComponent("publish-tests-\(UUID().uuidString)", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let url = dir.appendingPathComponent(name)
        try data.write(to: url, options: .atomic)
        return url
    }

    private func makeValidMediaItem(id: String = "m1", path: String = "/tmp/a.png", bytes: Int64 = 1024, width: Int = 1200, height: Int = 1600, mime: String = "image/png", transcode: String? = nil, error: PublishMediaError? = nil) -> PublishMediaItem {
        PublishMediaItem(
            id: id,
            filePath: path,
            sourceKey: "key_\(id)",
            displayName: "\(id).png",
            mimeType: mime,
            sizeBytes: bytes,
            width: width,
            height: height,
            willTranscodeTo: transcode,
            error: error
        )
    }

    // MARK: - Tag Normalization & Parser

    func testTagNormalizerAndParser() throws {
        XCTAssertEqual(PublishTagNormalizer.normalize("  ##＃オリジナル\n風景\r  "), "オリジナル 風景")
        XCTAssertEqual(PublishTagNormalizer.normalize("###  "), "")

        let deduped = PublishTagNormalizer.deduplicate([
            PublishTagItem(name: "#Original", translatedName: "原创", workCount: 1200),
            PublishTagItem(name: "original", translatedName: "dup"),
            PublishTagItem(name: "  "),
            PublishTagItem(name: "＃風景", translatedName: "風景"), // same as name -> translatedName nil
        ])
        XCTAssertEqual(deduped.count, 2)
        XCTAssertEqual(deduped[0].name, "Original")
        XCTAssertEqual(deduped[0].translatedName, "原创")
        XCTAssertEqual(deduped[0].workCount, 1200)
        XCTAssertEqual(deduped[1].name, "風景")
        XCTAssertNil(deduped[1].translatedName)

        let rawJSON = Data(#"""
        {
          "tags": [
            "#女の子",
            { "name": "オリジナル", "translated_name": "原创", "work_count": 58400 },
            { "name": "女の子", "translated_name": "女孩" },
            { "name": "風景", "work_count": "3210" }
          ]
        }
        """#.utf8)
        let parsed = PublishTagsParser.parse(data: rawJSON)
        XCTAssertEqual(parsed.map(\.name), ["女の子", "オリジナル", "風景"])
        XCTAssertEqual(parsed[1].translatedName, "原创")
        XCTAssertEqual(parsed[1].workCount, 58_400)
        XCTAssertEqual(parsed[2].workCount, 3210)
    }

    // MARK: - Validator, Dock Style & Rating Lock

    func testValidatorOrderDockStyleAndRatingLock() {
        var draft = PublishDraftData()
        XCTAssertEqual(
            PublishValidator.validate(draft),
            [.noImages, .titleEmpty, .noTags, .guidelinesNotAcknowledged]
        )
        XCTAssertEqual(PublishDockButtonStyle.resolve(isReadyToPublish: false, hasIssues: true), .destructive)
        XCTAssertEqual(PublishDockButtonStyle.resolve(isReadyToPublish: false, hasIssues: false), .pending)
        XCTAssertEqual(PublishDockButtonStyle.resolve(isReadyToPublish: true, hasIssues: false), .active)

        draft.media = [makeValidMediaItem(error: .animatedGifUnsupported)]
        draft.title = String(repeating: "あ", count: 33)
        draft.caption = String(repeating: "x", count: 3001)
        draft.tags = (0..<11).map { PublishTagItem(name: "tag\($0)") }
        XCTAssertEqual(
            PublishValidator.validate(draft),
            [.invalidImage, .titleTooLong, .captionTooLong, .tooManyTags, .guidelinesNotAcknowledged]
        )

        // Exceed total size (> 200 MB)
        draft.media = [
            makeValidMediaItem(id: "a", bytes: 120 * 1024 * 1024),
            makeValidMediaItem(id: "b", bytes: 90 * 1024 * 1024),
        ]
        draft.title = "Valid Title"
        draft.caption = "Caption"
        draft.tags = [PublishTagItem(name: "オリジナル")]
        draft.guidelinesAcknowledged = true
        XCTAssertEqual(PublishValidator.validate(draft), [.totalSizeExceeded])

        // Valid draft
        draft.media = [makeValidMediaItem()]
        XCTAssertEqual(PublishValidator.validate(draft), [])

        // Sexual content lock & preview auto-tags
        draft.sfwSexualContent = .none
        draft.ageRating = .allAges
        XCTAssertFalse(draft.isSexualContentLockedByRating)
        XCTAssertEqual(draft.effectiveSexualContent, .none)
        XCTAssertEqual(draft.displayPreviewTags.map(\.name), ["オリジナル"])

        draft.ageRating = .r18
        XCTAssertTrue(draft.isSexualContentLockedByRating)
        XCTAssertEqual(draft.effectiveSexualContent, .contains)
        XCTAssertEqual(draft.displayPreviewTags.map(\.name), ["R-18", "オリジナル"])

        // Switching back to All Ages restores preserved sfwSexualContent
        draft.ageRating = .allAges
        XCTAssertEqual(draft.effectiveSexualContent, .none)

        // R-18G auto-tag deduplication (case-insensitive)
        draft.ageRating = .r18g
        draft.tags = [PublishTagItem(name: "r-18g"), PublishTagItem(name: "Test")]
        XCTAssertEqual(draft.displayPreviewTags.map(\.name), ["r-18g", "Test"])
    }

    // MARK: - Strict Multipart Text Field Ordering & Semantics

    func testFormFieldsStrictOrderAndInversions() {
        var draft = PublishDraftData()
        draft.workType = .manga
        draft.title = "  Starlight  "
        draft.caption = "Chapter 1\nLine 2"
        draft.visibility = .myPixiv // "3" (skips "2")
        draft.ageRating = .r18
        draft.sfwSexualContent = .none // overridden to "true" by R-18
        draft.aiType = .aiGenerated // "2"
        draft.commentsEnabled = false // "1"
        draft.allowCitationWork = false // "false"
        draft.allowOthersEditTags = false // tag_full_lock = "1" (inverted)
        draft.isUserEvent = true // "true"
        draft.tags = [
            PublishTagItem(name: "#オリジナル"),
            PublishTagItem(name: "漫画"),
        ]

        let fields = PublishFormFields.buildTextFields(from: draft)
        let pairs = fields.map { "\($0.name)=\($0.value)" }
        XCTAssertEqual(pairs, [
            "type=manga",
            "title=Starlight",
            "caption=Chapter 1\nLine 2",
            "visibility_scope=3",
            "x_restrict=r18",
            "is_sexual=true",
            "illust_ai_type=2",
            "comment_access_control=1",
            "is_allow_citation_work=false",
            "tag_full_lock=1",
            "is_user_event=true",
            "tags[]=オリジナル",
            "tags[]=漫画",
        ])

        // Check default inversions (commentsEnabled=true -> "0", allowOthersEditTags=true -> "0")
        let defaults = Dictionary(
            PublishFormFields.buildTextFields(from: PublishDraftData()).map { ($0.name, $0.value) },
            uniquingKeysWith: { first, _ in first }
        )
        XCTAssertEqual(defaults["type"], "illust")
        XCTAssertEqual(defaults["visibility_scope"], "0")
        XCTAssertEqual(defaults["x_restrict"], "none")
        XCTAssertEqual(defaults["is_sexual"], "false")
        XCTAssertEqual(defaults["illust_ai_type"], "1")
        XCTAssertEqual(defaults["comment_access_control"], "0")
        XCTAssertEqual(defaults["is_allow_citation_work"], "true")
        XCTAssertEqual(defaults["tag_full_lock"], "0")
        XCTAssertEqual(defaults["is_user_event"], "false")
    }

    // MARK: - Media Preparer (Magic Bytes, GIF GCE Scan, Inspect & Multipart Spool)

    func testMediaFormatDetectionAnimatedGifAndMultipartSpool() throws {
        XCTAssertEqual(PublishMediaPreparer.detectFormat(header: Data([0xFF, 0xD8, 0xFF, 0xE0])), .jpeg)
        XCTAssertEqual(PublishMediaPreparer.detectFormat(header: Data([0x89, 0x50, 0x4E, 0x47, 0x0D, 0x0A, 0x1A, 0x0A])), .png)
        XCTAssertEqual(PublishMediaPreparer.detectFormat(header: Data("GIF89a".utf8)), .gif)
        XCTAssertEqual(PublishMediaPreparer.detectFormat(header: Data("RIFF\u{00}\u{00}\u{00}\u{00}WEBP".utf8)), .transcodable)
        XCTAssertEqual(PublishMediaPreparer.detectFormat(header: Data([0x00, 0x00, 0x00, 0x18, 0x66, 0x74, 0x79, 0x70, 0x68, 0x65, 0x69, 0x63])), .transcodable)
        XCTAssertEqual(PublishMediaPreparer.detectFormat(header: Data([0x42, 0x4D, 0x00, 0x00])), .transcodable)
        XCTAssertEqual(PublishMediaPreparer.detectFormat(header: Data("not-an-image".utf8)), .unsupported)

        // Static GIF (1 GCE) vs Animated GIF (2 GCEs)
        var staticGif = Data("GIF89a".utf8)
        staticGif.append(contentsOf: [0x21, 0xF9, 0x04, 0x00, 0x00, 0x00, 0x00, 0x00])
        XCTAssertFalse(PublishMediaPreparer.isAnimatedGif(data: staticGif))

        var animGif = staticGif
        animGif.append(contentsOf: [0x21, 0xF9, 0x04, 0x00, 0x05, 0x00, 0x00, 0x00])
        XCTAssertTrue(PublishMediaPreparer.isAnimatedGif(data: animGif))

        // Inspect real PNG file & reject animated GIF file
        let pngURL = try writeTempFile(name: "sample.png", data: makeTestPNGData(width: 320, height: 480))
        defer { try? FileManager.default.removeItem(at: pngURL.deletingLastPathComponent()) }
        let inspectedPng = PublishMediaPreparer.inspectFile(at: pngURL)
        XCTAssertTrue(inspectedPng.isValid)
        XCTAssertEqual(inspectedPng.mimeType, "image/png")
        XCTAssertEqual(inspectedPng.width, 320)
        XCTAssertEqual(inspectedPng.height, 480)
        XCTAssertNil(inspectedPng.willTranscodeTo)

        let animGifURL = try writeTempFile(name: "anim.gif", data: animGif)
        defer { try? FileManager.default.removeItem(at: animGifURL.deletingLastPathComponent()) }
        let inspectedAnim = PublishMediaPreparer.inspectFile(at: animGifURL)
        XCTAssertEqual(inspectedAnim.error, .animatedGifUnsupported)
        XCTAssertFalse(inspectedAnim.isValid)

        // Build full multipart body and inspect spooled file
        var draft = PublishDraftData()
        draft.media = [inspectedPng]
        draft.title = "Multipart Test"
        draft.caption = "Hello Pixiv"
        draft.tags = [PublishTagItem(name: "TestTag")]
        draft.guidelinesAcknowledged = true

        var progressCalls: [(Int, Int)] = []
        let payload = try PublishMediaPreparer.prepareUpload(draft: draft) { cur, total in
            progressCalls.append((cur, total))
        }
        defer { payload.cleanup() }

        XCTAssertEqual(progressCalls.count, 1)
        XCTAssertEqual(progressCalls.first?.0, 1)
        XCTAssertEqual(progressCalls.first?.1, 1)
        XCTAssertGreaterThan(payload.totalBytes, 0)

        let bodyData = try Data(contentsOf: payload.multipartFileURL)
        let bodyString = String(decoding: bodyData, as: UTF8.self)
        XCTAssertTrue(bodyString.contains("name=\"type\"\r\n\r\nillust"))
        XCTAssertTrue(bodyString.contains("name=\"title\"\r\n\r\nMultipart Test"))
        XCTAssertTrue(bodyString.contains("name=\"tags[]\"\r\n\r\nTestTag"))
        XCTAssertTrue(bodyString.contains("name=\"files[]\"; filename=\"image_0.png\"\r\nContent-Type: image/png"))
        XCTAssertTrue(bodyString.hasSuffix("--\(payload.boundary)--\r\n"))

        payload.cleanup()
        XCTAssertFalse(FileManager.default.fileExists(atPath: payload.multipartFileURL.path))
    }

    // MARK: - Per-UID Draft Store, Error Mapper & ViewModel Actions

    func testDraftStoreIsolationErrorMapperAndViewModel() {
        let suite = "PublishWorkbenchTests.\(UUID().uuidString)"
        let store = PublishDraftStore(suiteName: suite)
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let uidA: Int64 = 10_001
        let uidB: Int64 = 10_002

        var draftA = PublishDraftData()
        draftA.title = "User A Work"
        draftA.tags = [PublishTagItem(name: "ArtA")]
        store.saveDraft(draftA, uid: uidA)
        store.markGuidelinesAcknowledged(uid: uidA, acknowledged: true)

        XCTAssertTrue(store.hasSavedDraft(uid: uidA))
        XCTAssertFalse(store.hasSavedDraft(uid: uidB))
        XCTAssertTrue(store.isGuidelinesAcknowledged(uid: uidA))
        XCTAssertFalse(store.isGuidelinesAcknowledged(uid: uidB))
        XCTAssertEqual(store.loadDraft(uid: uidA)?.title, "User A Work")

        let copy = PublishCopy(tag: "zh-Hans")

        // Error mapper parses Pixiv error.user_message / message / reason & HTTP fallback
        let userMsgErr = PixivAPI.APIError.http(code: 400, body: #"{"error":{"user_message":"标题包含禁用词","message":"bad_request"}}"#)
        XCTAssertEqual(PublishErrorMapper.resolveMessage(userMsgErr, copy: copy), "标题包含禁用词")
        let fallbackHttp = PixivAPI.APIError.http(code: 503, body: "Service Unavailable")
        XCTAssertTrue(PublishErrorMapper.resolveMessage(fallbackHttp, copy: copy).contains("503"))
        let timeoutErr = URLError(.timedOut)
        XCTAssertEqual(PublishErrorMapper.resolveMessage(timeoutErr, copy: copy), copy("publish_error_timeout"))

        // ViewModel mutations: restore, comma auto-commit, dedupe, reorder, remove+undo
        let vm = PublishIllustViewModel(uid: uidA, draftStore: store)
        XCTAssertTrue(vm.hasRestorableDraft)
        XCTAssertTrue(vm.draft.guidelinesAcknowledged)
        vm.restoreSavedDraft(copy: copy)
        XCTAssertEqual(vm.draft.title, "User A Work")
        XCTAssertFalse(vm.hasRestorableDraft)

        vm.updateTagQuery("風景，", copy: copy)
        XCTAssertEqual(vm.tagQuery, "")
        XCTAssertEqual(vm.draft.tags.map(\.name), ["ArtA", "風景"])
        XCTAssertFalse(vm.addTag(PublishTagItem(name: "arta"), copy: copy))

        let m1 = makeValidMediaItem(id: "1")
        let m2 = makeValidMediaItem(id: "2")
        let m3 = makeValidMediaItem(id: "3")
        vm.appendMediaItemsForTesting([m1, m2, m3])
        vm.setAsCover(index: 2)
        XCTAssertEqual(vm.draft.media.map(\.id), ["3", "1", "2"])
        vm.moveMedia(from: 0, to: 2)
        XCTAssertEqual(vm.draft.media.map(\.id), ["1", "2", "3"])
        vm.removeMedia(id: "2", copy: copy)
        XCTAssertEqual(vm.draft.media.map(\.id), ["1", "3"])
        XCTAssertNotNil(vm.undoRemoved)
        vm.undoLastMediaRemoval()
        XCTAssertEqual(vm.draft.media.map(\.id), ["1", "2", "3"])

        // Guidelines locked sexual content behavior via VM
        vm.setSfwSexualContent(.none)
        vm.setAgeRating(.r18)
        vm.setSfwSexualContent(.contains) // ignored while locked
        vm.setAgeRating(.allAges)
        XCTAssertEqual(vm.draft.effectiveSexualContent, .none)
    }

    // MARK: - 7-Language Localization Coverage

    func testPublishLocalizationCoverage() {
        let keys = [
            "publish_illust_entry",
            "publish_illust_title",
            "publish_toolbar_clear",
            "publish_section_artwork",
            "publish_section_info",
            "publish_section_classification",
            "publish_section_visibility",
            "publish_dock_publish",
            "publish_dock_publish_manga",
            "publish_dock_preview",
            "publish_dock_publish_disabled",
            "publish_preview_badge",
            "publish_preview_back_edit",
            "publish_preview_confirm_publish",
            "publish_progress_uploading_title",
            "publish_success_title",
            "publish_guidelines_title",
            "publish_guidelines_penalty",
        ]
        for lang in ["zh-Hans", "zh-Hant", "en", "ja", "ko", "ru", "tr"] {
            let copy = PublishCopy(tag: lang)
            for key in keys {
                XCTAssertNotEqual(copy(key), key, "Missing \(key) in \(lang)")
            }
        }
    }

    // MARK: - Visual Layout Snapshots (Workbench, Preview, Progress, Success, Drawer)

    func testPublishWorkbenchAndPreviewSnapshots() async throws {
        AppFonts.register()
        let l10n = OnboardingStore()
        l10n.chosenTag = "zh-Hans"
        let auth = AuthViewModel(restoresSession: false)

        let suite = "PublishSnapshot.\(UUID().uuidString)"
        let store = PublishDraftStore(suiteName: suite)
        defer { UserDefaults.standard.removePersistentDomain(forName: suite) }

        let img1URL = try writeTempFile(name: "cover.png", data: makeTestPNGData(width: 900, height: 1200, color: .systemIndigo))
        let img2URL = try writeTempFile(name: "page2.png", data: makeTestPNGData(width: 900, height: 1200, color: .systemTeal))
        let img3URL = try writeTempFile(name: "page3.png", data: makeTestPNGData(width: 900, height: 1200, color: .systemPink))
        defer {
            try? FileManager.default.removeItem(at: img1URL.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: img2URL.deletingLastPathComponent())
            try? FileManager.default.removeItem(at: img3URL.deletingLastPathComponent())
        }

        let item1 = PublishMediaPreparer.inspectFile(at: img1URL, displayName: "starlight_01.png")
        let item2 = PublishMediaPreparer.inspectFile(at: img2URL, displayName: "starlight_02.png")
        let item3 = PublishMediaPreparer.inspectFile(at: img3URL, displayName: "starlight_03.png")

        // 1. Empty workbench (Light mode — destructive dock)
        let emptyVM = PublishIllustViewModel(uid: 88_001, draftStore: store)
        emptyVM.recommendedTags = [
            PublishTagItem(name: "オリジナル", translatedName: "原创", workCount: 540_000),
            PublishTagItem(name: "女の子", translatedName: "女孩", workCount: 410_000),
            PublishTagItem(name: "風景", translatedName: "风景", workCount: 190_000),
        ]

        // 2. Populated ready workbench (Dark mode — active primary dock + R-18 + 3 pages)
        let readyVM = PublishIllustViewModel(uid: 88_001, draftStore: store)
        readyVM.draft.media = [item1, item2, item3]
        readyVM.draft.title = "夏夜星海 · Starlight"
        readyVM.draft.caption = "尝试了新的厚涂打光和玻璃质感，希望能喜欢！"
        readyVM.draft.tags = [
            PublishTagItem(name: "オリジナル", translatedName: "原创"),
            PublishTagItem(name: "星空", translatedName: "星空"),
        ]
        readyVM.draft.ageRating = .allAges
        readyVM.draft.guidelinesAcknowledged = true
        readyVM.recommendedTags = emptyVM.recommendedTags

        // 3. Progress & Success overlay VMs
        let progressVM = PublishIllustViewModel(uid: 88_001, draftStore: store)
        progressVM.draft = readyVM.draft
        progressVM.stage = .uploading(sentBytes: 4_200_000, totalBytes: 6_800_000, percent: 62)

        let successVM = PublishIllustViewModel(uid: 88_001, draftStore: store)
        successVM.draft = readyVM.draft
        successVM.stage = .succeeded(illustId: 129_876_543, illust: nil)

        let sampleUser = PixivOAuthUser(
            id: 88_001,
            name: "MikaSensei",
            account: "mika_art",
            isPremium: true,
            xRestrict: nil,
            mailAddress: nil
        )

        let cases: [(String, CGSize, ColorScheme, AnyView)] = [
            ("publish-workbench-empty-light", CGSize(width: 390, height: 844), .light, AnyView(
                NavigationStack { PublishIllustView(uid: 88_001, viewModel: emptyVM) }
            )),
            ("publish-workbench-ready-dark", CGSize(width: 390, height: 844), .dark, AnyView(
                NavigationStack { PublishIllustView(uid: 88_001, viewModel: readyVM) }
            )),
            ("publish-workbench-full-light", CGSize(width: 390, height: 2200), .light, AnyView(
                NavigationStack { PublishIllustView(uid: 88_001, viewModel: readyVM) }
            )),
            ("publish-info-guidelines-light", CGSize(width: 390, height: 760), .light, AnyView(
                PublishInfoSheet(topic: .guidelines)
            )),
            ("publish-preview-top-light", CGSize(width: 390, height: 844), .light, AnyView(
                PublishArtworkPreviewView(
                    draft: readyVM.draft,
                    user: sampleUser,
                    isReadyToPublish: true,
                    onBackToEdit: {},
                    onConfirmPublish: {}
                )
            )),
            ("publish-preview-full-dark", CGSize(width: 390, height: 1580), .dark, AnyView(
                PublishArtworkPreviewView(
                    draft: readyVM.draft,
                    user: sampleUser,
                    isReadyToPublish: true,
                    onBackToEdit: {},
                    onConfirmPublish: {}
                )
            )),
            ("publish-status-progress-light", CGSize(width: 390, height: 844), .light, AnyView(
                PublishStatusOverlayView(vm: progressVM, onViewPublished: { _ in }, onAnother: {}, onDone: {})
            )),
            ("publish-status-success-dark", CGSize(width: 390, height: 844), .dark, AnyView(
                PublishStatusOverlayView(vm: successVM, onViewPublished: { _ in }, onAnother: {}, onDone: {})
            )),
            ("publish-drawer-entry-light", CGSize(width: 390, height: 844), .light, AnyView(
                HomeDrawer(user: sampleUser, accountInfo: nil, onSelect: { _ in }, onDismiss: {})
            )),
        ]

        for (name, size, scheme, content) in cases {
            let view = content
                .environment(l10n)
                .environment(auth)
                .environment(\.colorScheme, scheme)
            let host = UIHostingController(rootView: view)
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = host
            window.isHidden = false
            defer { window.isHidden = true }
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(450))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: window.bounds.size, format: format).image { _ in
                host.view.drawHierarchy(in: window.bounds, afterScreenUpdates: true)
            }
            XCTAssertEqual(image.size.width, size.width)
            let attachment = XCTAttachment(image: image)
            attachment.name = name
            attachment.lifetime = .keepAlways
            add(attachment)
        }
    }
}
