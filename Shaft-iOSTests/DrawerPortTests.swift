import XCTest
import UIKit
@testable import Shaft_iOS

@MainActor
final class DrawerPortTests: XCTestCase {
    func testSnapshotCreatesAndRoundTripsAllPagesAndComments() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let library = ArtworkSnapshotStore(directory: root.appending(path: "library"))
        let importedLibrary = ArtworkSnapshotStore(directory: root.appending(path: "imported"))
        let png = testImage()
        let title = "漫画" + String(repeating: "👩‍👩‍👧‍👦", count: 26)
        let data = Data("""
        {"id":42,"type":"manga","title":"\(title)","page_count":2,"user":{"id":7,"name":"作者","profile_image_urls":{"medium":"https://i.pximg.net/author.png"}},"meta_pages":[{"image_urls":{"large":"https://i.pximg.net/p0_large.png","original":"https://i.pximg.net/p0.png"}},{"image_urls":{"large":"https://i.pximg.net/p1_large.png","original":"https://i.pximg.net/p1.png"}}]}
        """.utf8)
        let artwork = try JSONDecoder().decode(Illust.self, from: data)
        let comments = try JSONDecoder().decode(CommentsResponse.self, from: Data("""
        {"comments":[{"id":111,"comment":"保存されたコメント","has_replies":true}]}
        """.utf8))
        let replies = try JSONDecoder().decode(CommentsResponse.self, from: Data("""
        {"comments":[{"id":222,"comment":"保存された返信"}]}
        """.utf8))
        let manifest = try await library.create(id: 42, options: .init(original: true, comments: true),
            source: .init(detail: { _ in artwork }, image: { _ in png }, comments: { _ in comments },
                          replies: { _ in replies }, animation: { _ in [] }))
        XCTAssertEqual(manifest.originalPageCount, 2)
        XCTAssertEqual(manifest.coverWidth, 64)
        let exported = try await library.export([manifest.id])
        let archive = try XCTUnwrap(exported.first)
        XCTAssertLessThan(archive.lastPathComponent.utf8.count, 220)
        defer { try? FileManager.default.removeItem(at: archive.deletingLastPathComponent()) }
        let files = try ZipReader.unpackAll(Data(contentsOf: archive))
        XCTAssertNotNil(files["assets.json"])
        XCTAssertNotNil(files["manifest.json"])
        XCTAssertNotNil(files["illust.json"])
        XCTAssertEqual(files["images/p1.png"], png)

        _ = try await importedLibrary.importArchive(archive)
        _ = try await importedLibrary.importArchive(archive)
        let matching = try await importedLibrary.list()
        XCTAssertEqual(matching.count, 1)
        let snapshot = try await importedLibrary.open(manifest.id)
        XCTAssertEqual(snapshot.pages.count, 2)
        XCTAssertTrue(snapshot.pages.allSatisfy(\.isFileURL))
        XCTAssertEqual(snapshot.artwork.title, title)
        XCTAssertEqual(snapshot.comments?.threads.first?.replies.first?.id, 222)
        XCTAssertEqual(snapshot.assets["https://i.pximg.net/p1_large.png"], snapshot.pages[1])
        try await importedLibrary.remove([manifest.id])
        let empty = try await importedLibrary.list()
        XCTAssertTrue(empty.isEmpty)
    }

    func testReadsDeflatedAndroidCompatibleZIPAndRejectsBadCRC() throws {
        let encoded = "UEsDBBQAAAAIAMZlfV0FqwpZFQAAABMAAAANAAAAbWFuaWZlc3QuanNvbqtWKk7OSM1NDEstKs7Mz1OyMqwFAFBLAQIUAxQAAAAIAMZlfV0FqwpZFQAAABMAAAANAAAAAAAAAAAAAACAAQAAAABtYW5pZmVzdC5qc29uUEsFBgAAAAABAAEAOwAAAEAAAAAAAA=="
        let archive = try XCTUnwrap(Data(base64Encoded: encoded))
        XCTAssertEqual(try ZipReader.unpackAll(archive)["manifest.json"], Data(#"{"schemaVersion":1}"#.utf8))
        var corrupt = archive
        corrupt[80] ^= 1
        XCTAssertThrowsError(try ZipReader.unpackAll(corrupt))
    }

    func testSnapshotBackfillPreservesPausedRunsAcrossAccountsAndReloads() throws {
        let suite = "snapshot-backfill-tests-\(UUID())"
        let defaults = try XCTUnwrap(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let paused = SnapshotBackfill.Run(owner: 41, original: true, wifi: true, shelves: ["public"],
                                          cursor: "next", pending: [121, 122])
        defaults.set(try JSONEncoder().encode(paused), forKey: "ios_snapshot_backfill_v1")
        let backfill = SnapshotBackfill(defaults: defaults)
        backfill.start(owner: 42, shelves: ["private"], original: false, comments: true, wifi: true)
        backfill.pause()

        let restored = SnapshotBackfill(defaults: defaults)
        XCTAssertEqual(restored.run(for: 41)?.cursor, "next")
        XCTAssertEqual(restored.run(for: 41)?.pending, [121, 122])
        XCTAssertEqual(restored.run(for: 42)?.shelves, ["private"])
        XCTAssertEqual(restored.run(for: 42)?.comments, true)
        restored.clear(owner: 41)
        XCTAssertNil(restored.run(for: 41))
        XCTAssertEqual(restored.run(for: 42)?.shelves, ["private"])
    }

    func testSnapshotBackfillPromotesMatchingAutomaticSnapshotWithoutFetchingAgain() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ArtworkSnapshotStore(directory: root.appending(path: "library"))
        let artwork = try JSONDecoder().decode(Illust.self, from: Data(
            #"{"id":42,"image_urls":{"large":"https://i.pximg.net/a.png"}}"#.utf8))
        let image = testImage()
        let options = SnapshotOptions(original: false, comments: false)
        let source = ArtworkSnapshotStore.Source(detail: { _ in artwork }, image: { _ in image },
            comments: { _ in throw CancellationError() }, replies: { _ in throw CancellationError() },
            animation: { _ in throw CancellationError() })
        let automatic = try await store.create(id: 42, options: options, source: source, automaticLimit: 1024 * 1024)
        XCTAssertEqual(automatic.automatic, true)
        let offline = ArtworkSnapshotStore.Source(detail: { _ in throw CancellationError() }, image: source.image,
            comments: source.comments, replies: source.replies, animation: source.animation)
        try await store.completeBackfill(id: 42, options: options, source: offline, automaticCandidate: automatic)
        let entries = try await store.list()
        XCTAssertEqual(entries.map(\.id), [automatic.id])
        XCTAssertNil(entries.first?.manifest.automatic)
    }

    func testInvalidSnapshotNeverPublishesPartialFiles() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let store = ArtworkSnapshotStore(directory: root.appending(path: "library"))
        var zip = StoredZipWriter()
        zip.addEntry(name: "../escaped.txt", data: Data("outside".utf8))
        let input = root.appending(path: "invalid.shaftsnap")
        try zip.finish().write(to: input)
        do {
            _ = try await store.importArchive(input)
            XCTFail("The archive should be rejected")
        } catch SnapshotError.invalidArchive {}
        let list = try await store.list()
        XCTAssertTrue(list.isEmpty)
        XCTAssertFalse(FileManager.default.fileExists(atPath: root.appending(path: "escaped.txt").path))

        let artwork = try JSONDecoder().decode(Illust.self, from: Data(
            #"{"id":42,"page_count":2,"meta_pages":[{"image_urls":{"large":"https://i.pximg.net/p0.png"}}]}"#.utf8))
        let image = testImage()
        do {
            _ = try await store.create(id: 42, options: .init(original: false, comments: false),
                source: .init(detail: { _ in artwork }, image: { _ in image },
                              comments: { _ in throw CancellationError() }, replies: { _ in throw CancellationError() },
                              animation: { _ in throw CancellationError() }))
            XCTFail("A missing page must fail")
        } catch SnapshotError.missingPage(let page) {
            XCTAssertEqual(page, 2)
        }
        let contents = try FileManager.default.contentsOfDirectory(atPath: root.appending(path: "library").path)
        XCTAssertTrue(contents.isEmpty)
    }

    func testLocalTXTCanBeOpenedAgainWithoutItsSourceFile() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "A chapter.txt")
        let text = "第一章\n\n隔天是个好天气。"
        try XCTUnwrap(text.data(using: .utf16)).write(to: source)
        let library = LocalNovelLibrary(root: root.appending(path: "library"))
        let first = try await library.importItems([source])
        XCTAssertEqual(first.succeeded, 1)
        let repeatImport = try await library.importItems([source])
        XCTAssertEqual(repeatImport.succeeded, 0)
        try FileManager.default.removeItem(at: source)
        let entries = try await library.list()
        let item = try XCTUnwrap(entries.first)
        XCTAssertLessThan(item.id, 0)
        let (entry, body) = try await library.document(item.id)
        XCTAssertEqual(entry.title, "A chapter")
        XCTAssertEqual(body, text)
    }

    func testLocalTXTDecodesEitherUTF32ByteOrder() throws {
        let text = "読書\n虹🌈"
        let littleEndian = try XCTUnwrap(text.data(using: .utf32LittleEndian))
        let bigEndian = try XCTUnwrap(text.data(using: .utf32BigEndian))
        XCTAssertEqual(LocalNovelLibrary.decode(Data([0xff, 0xfe, 0x00, 0x00]) + littleEndian), text)
        XCTAssertEqual(LocalNovelLibrary.decode(Data([0x00, 0x00, 0xfe, 0xff]) + bigEndian), text)
    }

    func testBothBundledEnhancementModelsRunAndDoubleTheImage() async throws {
        let root = try temporaryDirectory()
        defer { try? FileManager.default.removeItem(at: root) }
        let source = root.appending(path: "test.png")
        try testImage().write(to: source)
        let file = try LocalMangaFile.copy(source)
        for model in ImageEnhanceModel.allCases {
            let image = try await ImageEnhanceWorker.shared.enhance(file, model: model) { _ in }
            XCTAssertEqual(image.width, 128, model.name)
            XCTAssertEqual(image.height, 96, model.name)
        }
    }

    private func temporaryDirectory() throws -> URL {
        let result = URL.temporaryDirectory.appending(path: "shaft-drawer-tests-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: result, withIntermediateDirectories: true)
        return result
    }

    private func testImage() -> Data {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: .init(width: 64, height: 48), format: format).pngData { context in
            UIColor.white.setFill()
            context.fill(.init(x: 0, y: 0, width: 64, height: 48))
            UIColor.blue.setFill()
            context.fill(.init(x: 14, y: 13, width: 25, height: 18))
        }
    }
}
