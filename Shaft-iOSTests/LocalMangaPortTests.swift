import XCTest
import SwiftUI
import UIKit
@testable import Shaft_iOS

@MainActor
final class LocalMangaPortTests: XCTestCase {
    func testImportBatchKeepsOrderAndResultsWhenPagesAreAdded() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let page = try writeManga(in: directory, name: "page.png")
        let blank = try writeManga(in: directory, name: "blank.png", layout: .blank)
        let reader = LocalMangaReader()
        reader.beginImport(.files([page, blank]))
        await reader.loadImport()
        XCTAssertEqual(reader.pages.map(\.name), ["page.png", "blank.png"])
        let first = try XCTUnwrap(reader.pages.first)

        reader.beginTranslation(reader.pages, all: true, region: nil, target: "en")
        let job = try XCTUnwrap(reader.translationJob)
        await reader.process(job) { lines in lines.map { LocalMangaText(bounds: $0.bounds, text: "Translated") } }
        reader.cancelTranslation()
        let translated = try XCTUnwrap(reader.results["en"]?[first.id])
        XCTAssertTrue(translated.coversPage)
        XCTAssertFalse(translated.text.isEmpty)
        XCTAssertEqual(reader.results["en"]?[reader.pages[1].id]?.text, [])
        if case .batch(1, 1, 0, skipped: 0) = reader.notice {} else { XCTFail("Incorrect page totals") }

        reader.beginImport(.files([page]))
        await reader.loadImport()
        XCTAssertEqual(reader.pages.map(\.name), ["page.png", "blank.png", "page.png"])
        XCTAssertEqual(reader.currentPage?.id, first.id)
        XCTAssertEqual(reader.results["en"]?[first.id], translated)
        reader.beginTranslation(reader.pages, all: true, region: nil, target: "en")
        XCTAssertEqual(reader.translationJob?.pages.map(\.id), [reader.pages[2].id])
        XCTAssertEqual(LocalMangaImageWorker.exportName(source: first.name, index: 0, pageCount: 3), "page_p1_translated.png")
        XCTAssertEqual(LocalMangaImageWorker.exportName(source: first.name, index: 2, pageCount: 3), "page_p3_translated.png")
    }

    func testCancelledTranslationCannotWriteBackIntoTheReplacementJob() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try writeManga(in: directory, name: "page.png")
        let reader = LocalMangaReader()
        reader.beginImport(.files([url]))
        await reader.loadImport()
        reader.beginTranslation(reader.pages, all: false, region: nil, target: "en")
        let first = try XCTUnwrap(reader.translationJob)
        let reachedTranslation = expectation(description: "OCR has returned")
        var paused: CheckedContinuation<[LocalMangaText], Error>?
        let oldTask = Task {
            await reader.process(first) { _ in
                try await withCheckedThrowingContinuation { continuation in
                    paused = continuation
                    reachedTranslation.fulfill()
                }
            }
        }
        await fulfillment(of: [reachedTranslation], timeout: 5)
        reader.cancelTranslation()
        reader.beginTranslation(reader.pages, all: false, region: nil, target: "ru")
        let second = try XCTUnwrap(reader.translationJob)
        paused?.resume(returning: [LocalMangaText(bounds: CGRect(x: 0, y: 0, width: 1, height: 1), text: "Old")])
        await oldTask.value
        XCTAssertNil(reader.results["en"])
        XCTAssertEqual(reader.translationJob?.id, second.id)
    }

    func testRegionCoordinatesAndPNGExportMatchTheOrientedPage() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try writeManga(in: directory, name: "page.png")
        let file = try await LocalMangaImageWorker.shared.importDocument(url)
        let region = CGRect(x: 0.05, y: 0.12, width: 0.84, height: 0.3)
        let lines = try await LocalMangaImageWorker.shared.recognize(file, language: "ja", region: region)
        XCTAssertTrue(lines.map(\.text).joined().contains("今日は"))
        XCTAssertTrue(lines.allSatisfy { region.contains($0.bounds) }, "\(lines)")
        let rendered = try await LocalMangaImageWorker.shared.export(file, text: lines.map {
            LocalMangaText(bounds: $0.bounds, text: "Good morning!")
        })
        defer { try? FileManager.default.removeItem(at: rendered) }
        let source = try XCTUnwrap(UIImage(contentsOfFile: url.path))
        let result = try XCTUnwrap(UIImage(contentsOfFile: rendered.path))
        XCTAssertEqual(result.size, source.size)
        XCTAssertNotEqual(try Data(contentsOf: rendered), try Data(contentsOf: url))
    }

    func testVerticalJapaneseOCR() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let name = try writeManga(in: directory, name: "vertical.png", layout: .vertical)
        let file = try await LocalMangaImageWorker.shared.importDocument(name)
        let text = try await LocalMangaImageWorker.shared.recognize(file, language: "ja", region: nil)
            .map(\.text).joined()
        XCTAssertTrue(text.contains("今日は"), "Vision recognized \(text.debugDescription)")
    }

    func testLocalReaderRendersWithNarrowLargeTextAndOnIPad() async throws {
        let directory = try makeDirectory()
        defer { try? FileManager.default.removeItem(at: directory) }
        let url = try writeManga(in: directory, name: "page.png")
        let reader = LocalMangaReader()
        reader.beginImport(.files([url, url]))
        await reader.loadImport()
        reader.beginTranslation(reader.pages, all: true, region: nil, target: "en")
        let job = try XCTUnwrap(reader.translationJob)
        await reader.process(job) { lines in
            lines.map { LocalMangaText(bounds: $0.bounds, text: "Today is a good day for a walk.") }
        }
        reader.cancelTranslation()
        reader.notice = nil
        let settings = AppSettingsStore.shared
        let oldTarget = settings.translateTargetLanguage
        settings.translateTargetLanguage = "en"
        defer { settings.translateTargetLanguage = oldTarget }
        for (size, scheme, type) in [
            (CGSize(width: 320, height: 650), ColorScheme.dark, DynamicTypeSize.accessibility3),
            (CGSize(width: 834, height: 1000), ColorScheme.light, DynamicTypeSize.large)
        ] {
            let view = NavigationStack { LocalMangaView(reader: reader) }
                .environment(OnboardingStore())
                .environment(\.colorScheme, scheme)
                .environment(\.dynamicTypeSize, type)
            let host = UIHostingController(rootView: view)
            let window = UIWindow(frame: CGRect(origin: .zero, size: size))
            window.rootViewController = host
            window.isHidden = false
            host.view.frame = window.bounds
            host.view.layoutIfNeeded()
            try await Task.sleep(for: .milliseconds(350))
            let format = UIGraphicsImageRendererFormat()
            format.scale = 1
            let image = UIGraphicsImageRenderer(size: size, format: format).image { _ in
                host.view.drawHierarchy(in: host.view.bounds, afterScreenUpdates: true)
            }
            let screenshot = XCTAttachment(image: image)
            screenshot.name = "Local Manga \(Int(size.width))pt \(scheme)"
            screenshot.lifetime = .keepAlways
            add(screenshot)
            let scroll = try XCTUnwrap(Self.zoomCanvas(host.view))
            XCTAssertGreaterThan(scroll.bounds.height, 150)
            window.isHidden = true
        }
    }

    private static func zoomCanvas(_ view: UIView) -> ZoomImageScrollViewImpl? {
        if let scroll = view as? ZoomImageScrollViewImpl { return scroll }
        return view.subviews.lazy.compactMap(zoomCanvas).first
    }

    private enum FixtureLayout { case horizontal, vertical, blank }

    private func makeDirectory() throws -> URL {
        let url = URL.temporaryDirectory.appending(path: "shaft-manga-test-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: url, withIntermediateDirectories: false)
        return url
    }

    private func writeManga(in folder: URL, name: String, layout: FixtureLayout = .horizontal) throws -> URL {
        let rect = CGRect(x: 0, y: 0, width: 800, height: 1000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(bounds: rect, format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(rect)
            let attributes: [NSAttributedString.Key: Any] = [
                .font: UIFont.systemFont(ofSize: 52, weight: .bold),
                .foregroundColor: UIColor.black
            ]
            switch layout {
            case .horizontal:
                ("今日はいい天気です。" as NSString).draw(at: CGPoint(x: 66, y: 166), withAttributes: attributes)
                ("明日も晴れるでしょう。" as NSString).draw(at: CGPoint(x: 66, y: 680), withAttributes: attributes)
            case .vertical:
                for (offset, character) in "今日はいい天気です".enumerated() {
                    (String(character) as NSString).draw(at: CGPoint(x: 520, y: 130 + offset * 63), withAttributes: attributes)
                }
            case .blank: break
            }
        }
        let url = folder.appending(path: name)
        try data.write(to: url)
        return url
    }
}

final class FollowingExportPortTests: XCTestCase {
    func testExportUsesCurrentShelfSearchSortAndRequestedFieldOrder() async throws {
        let folder = URL.temporaryDirectory.appending(path: "shaft-follow-export-\(UUID())", directoryHint: .isDirectory)
        defer { try? FileManager.default.removeItem(at: folder) }
        let db = BookmarkMirrorDatabase(storageURL: folder.appending(path: "mirror.sqlite"))
        let shelf = BookmarkShelf(ownerUid: 42, contentType: .user, restrict: .private)
        let other = BookmarkShelf(ownerUid: 42, contentType: .user, restrict: .public)
        let fixtures: [(Int64, Int64, String, String, BookmarkShelf)] = [
            (1, 100, "Match\nNew", "@new", shelf),
            (2, 30, "Match   Old", "old", shelf),
            (3, 2, "Ignore", "ignored", shelf),
            (4, 4, "Match Public", "public", other)
        ]
        for (id, sequence, name, account, shelf) in fixtures {
            let user = PixivUser(id: id, name: name, account: account, profileImageUrls: nil,
                                 isFollowed: true, comment: nil, isPremium: nil, isAcceptRequest: nil)
            let preview = UserPreview(user: user, illusts: [], novels: [], isMuted: nil)
            let row = BookmarkMirrorMapper.fromUserPreview(shelf: shelf, preview: preview,
                                                          bookmarkSeq: sequence, generation: 0, now: 0)
            try await db.writePage(rows: [row.row], tags: row.tags)
        }
        var filter = BookmarkFilter(shelfKey: shelf.key)
        filter.keyword = "match"
        filter.sort = .bookmarkOldest
        let output = try await db.followingExport(filter: filter, fields: [.account, .name, .artistID])
        XCTAssertEqual(output.count, 2)
        XCTAssertEqual(output.text, "@old · Match Old · 2\n@new · Match New · 1")
    }
}
