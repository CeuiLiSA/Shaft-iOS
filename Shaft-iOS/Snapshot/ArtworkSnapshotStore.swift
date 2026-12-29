import Foundation
import ImageIO
import UIKit

struct ArtworkSnapshotManifest: Codable, Identifiable, Sendable {
    let schemaVersion: Int
    let snapshotId: String
    let createdAt: Int64
    let illustId: Int64
    let type: String?
    let includeComments: Bool?
    let includeOriginal: Bool?
    let originalPageCount: Int?
    let isBookmarked: Bool?
    let isFollowed: Bool?
    let xRestrict: Int?
    let pageCount: Int?
    let title: String?
    let authorName: String?
    let authorId: Int64?
    let coverPath: String?
    let coverWidth: Int?
    let coverHeight: Int?
    let fileCount: Int?
    let totalSize: Int64?
    var automatic: Bool? = nil

    var id: String { snapshotId }
    var date: Date { Date(timeIntervalSince1970: Double(createdAt) / 1000) }
    var heightRatio: CGFloat {
        guard let width = coverWidth, let height = coverHeight, width > 0, height > 0 else { return 1 }
        return min(2, max(0.6, CGFloat(height) / CGFloat(width)))
    }

    var exportName: String {
        let invalid = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.controlCharacters)
        let sanitized = (title ?? "").components(separatedBy: invalid).joined(separator: "_")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var trimmed = ""
        var remaining = 180
        for character in sanitized {
            let size = String(character).utf8.count
            guard size <= remaining else { break }
            trimmed.append(character)
            remaining -= size
        }
        return "\(trimmed.isEmpty ? "snapshot" : trimmed)_\(illustId).shaftsnap"
    }
}

struct ArtworkSnapshotSummary: Identifiable, Sendable {
    let manifest: ArtworkSnapshotManifest
    let cover: URL?
    let coverAspect: CGFloat
    var id: String { manifest.id }
}

struct ArtworkSnapshot: Sendable {
    struct Threads: Codable, Sendable {
        let threads: [Thread]
    }

    struct Thread: Codable, Identifiable, Sendable {
        let comment: CommentItem
        let replies: [CommentItem]
        var id: Int64 { comment.id }
    }

    struct Frame: Sendable {
        let url: URL
        let delay: Int
    }

    let manifest: ArtworkSnapshotManifest
    let artwork: Illust
    let pages: [URL]
    let frames: [Frame]
    let comments: Threads?
    let assets: [String: URL]
}

struct SnapshotOptions: Sendable {
    var original: Bool
    var comments: Bool
}

enum SnapshotProgress: Sendable {
    case metadata, images(Int, Int), animation, artist, comments, writing
}

enum SnapshotError: Error {
    case invalidArchive, missingPage(Int), refusedImage, missingAnimation
}

actor ArtworkSnapshotStore {
    static let shared = ArtworkSnapshotStore()
    private static let maxPages = 3000
    private static let maxMetadata = 24 * 1024 * 1024
    private let directory: URL
    private var pendingAutomatic = Set<Int64>()
    private var automaticQueue: [(id: Int64, account: Int64, limitMB: Int)] = []
    private var runningAutomatic = false
    private var prepared = false

    struct Source: Sendable {
        let detail: @Sendable (Int64) async throws -> Illust
        let image: @Sendable (URL) async throws -> Data
        let comments: @Sendable (Int64) async throws -> CommentsResponse
        let replies: @Sendable (Int64) async throws -> CommentsResponse
        let animation: @Sendable (Int64) async throws -> [UgoiraGIF.Frame]

        static func pixiv(account: Int64) -> Self {
            let api = PixivAPI.forAccount(account)
            return Source(
                detail: { try await api.illustDetail($0).illust },
                image: { url in
                    guard let data = await PixivImageCache.shared.loadData(url, forDownload: true) else {
                        try Task.checkCancellation()
                        throw SnapshotError.refusedImage
                    }
                    return data
                },
                comments: { try await api.illustComments($0) },
                replies: { try await api.illustCommentReplies($0) },
                animation: { try await UgoiraGIF.fetchFrames(illustId: $0, api: api, onPhase: { _ in }) }
            )
        }
    }

    init(directory: URL = URL.applicationSupportDirectory.appending(path: "ShaftSnapshots", directoryHint: .isDirectory)) {
        self.directory = directory
    }

    func list() throws -> [ArtworkSnapshotSummary] {
        try prepareRoot()
        return try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: [.isDirectoryKey],
                                                            options: [.skipsHiddenFiles]).compactMap { folder in
            guard let manifest: ArtworkSnapshotManifest = try? read("manifest.json", in: folder),
                  manifest.schemaVersion == 1, manifest.id == folder.lastPathComponent else { return nil }
            let cover = manifest.coverPath.flatMap { try? file($0, in: folder) }
            let aspect: CGFloat
            if let width = manifest.coverWidth, let height = manifest.coverHeight, width > 0, height > 0 {
                aspect = manifest.heightRatio
            } else if let cover, let dimensions = Self.dimensions(at: cover) {
                aspect = min(2, max(0.6, CGFloat(dimensions.height) / CGFloat(dimensions.width)))
            } else {
                aspect = 1
            }
            return ArtworkSnapshotSummary(manifest: manifest, cover: cover, coverAspect: aspect)
        }.sorted { ($0.manifest.createdAt, $0.id) > ($1.manifest.createdAt, $1.id) }
    }

    func open(_ id: String) throws -> ArtworkSnapshot { try validate(in: folder(id)) }

    func remove(_ ids: Set<String>) throws {
        for id in ids {
            let path = try folder(id)
            try FileManager.default.removeItem(at: path)
        }
    }

    func completeBackfill(id: Int64, options: SnapshotOptions, source: Source,
                          automaticCandidate: ArtworkSnapshotManifest?) async throws {
        if let automaticCandidate, !options.comments, !options.original || automaticCandidate.includeOriginal == true,
           let snapshot = try? open(automaticCandidate.id) {
            var promoted = snapshot.manifest
            guard promoted.automatic == true else { return }
            promoted.automatic = nil
            let manifest = try folder(promoted.id).appending(path: "manifest.json")
            try JSONEncoder().encode(promoted).write(to: manifest, options: .atomic)
            return
        }
        _ = try await create(id: id, options: options, source: source)
        if let automaticCandidate, let current = try? open(automaticCandidate.id), current.manifest.automatic == true {
            try? remove([automaticCandidate.id])
        }
    }

    func saveAutomatically(id: Int64, account: Int64, limitMB: Int) async {
        guard id > 0, account > 0, pendingAutomatic.insert(id).inserted else { return }
        automaticQueue.append((id, account, limitMB))
        guard !runningAutomatic else { return }
        runningAutomatic = true
        defer { runningAutomatic = false }
        while !automaticQueue.isEmpty {
            let next = automaticQueue.removeFirst()
            defer { pendingAutomatic.remove(next.id) }
            let enabled = await MainActor.run {
                InteractionStore.shared.ownerUid == next.account
                    && UserDefaults.standard.bool(forKey: "st_autoSnapshotOnBookmark")
            }
            guard enabled else { continue }
            do {
                guard try !list().contains(where: { $0.manifest.illustId == next.id }) else { continue }
                _ = try await create(id: next.id, options: .init(original: false, comments: false),
                                     source: .pixiv(account: next.account),
                                     automaticLimit: Int64(next.limitMB) * 1024 * 1024)
            } catch {
                // The bookmark has already succeeded.
            }
        }
    }

    func create(id: Int64, options: SnapshotOptions, source: Source, automaticLimit: Int64? = nil,
                onProgress: @MainActor @Sendable (SnapshotProgress) -> Void = { _ in }) async throws -> ArtworkSnapshotManifest {
        await onProgress(.metadata)
        let artwork = try await source.detail(id)
        guard id > 0, artwork.id == id else { throw SnapshotError.invalidArchive }
        let count = try pageCount(of: artwork)
        let staging = try makeStaging()
        defer { try? FileManager.default.removeItem(at: staging) }
        var paths: [String: String] = [:]
        var bytes = 0
        var originalPages = 0
        var cover: String?
        await onProgress(.images(0, count))
        for index in 0..<count {
            let variants = Self.pageVariants(artwork, index: index)
            let choices = options.original
                ? [variants.original, variants.large, variants.medium, variants.square]
                : [variants.large, variants.original, variants.medium, variants.square]
            guard let url = choices.compactMap({ $0 }).first else { throw SnapshotError.missingPage(index + 1) }
            let saved = try await saveImage(url, path: "images/p\(index)", source: source, folder: staging, bytes: &bytes)
            if let automaticLimit, bytes > automaticLimit { throw ZipReader.ZipError.tooLarge }
            if index == 0 { cover = saved }
            if url == variants.original { originalPages += 1 }
            for variant in variants.urls { paths[variant.absoluteString] = saved }
            await onProgress(.images(index + 1, count))
        }
        if let cover {
            for url in Self.variants(artwork.imageUrls).urls { paths[url.absoluteString] = cover }
        }
        if artwork.type == "ugoira" {
            await onProgress(.animation)
            let frames = try await source.animation(artwork.id)
            guard !frames.isEmpty, frames.count <= 10_000 else { throw SnapshotError.missingAnimation }
            var delays: [String] = []
            for (index, frame) in frames.enumerated() {
                try Task.checkCancellation()
                let jpeg: Data
                if frame.data.starts(with: [0xff, 0xd8]) {
                    jpeg = frame.data
                } else if let data = UIImage(data: frame.data)?.jpegData(compressionQuality: 0.95) {
                    jpeg = data
                } else {
                    throw SnapshotError.missingAnimation
                }
                try write(jpeg, to: String(format: "ugoira/%08d.jpg", index), in: staging, bytes: &bytes)
                if let automaticLimit, bytes > automaticLimit { throw ZipReader.ZipError.tooLarge }
                delays.append(String(max(10, Int((frame.delaySeconds * 1000).rounded()))))
            }
            try write(Data(delays.joined(separator: "\n").utf8), to: "ugoira/delays.txt", in: staging, bytes: &bytes)
        }
        if let avatar = Self.avatar(artwork.user) {
            await onProgress(.artist)
            paths[avatar.absoluteString] = try await saveImage(avatar, path: "avatars/author", source: source,
                                                             folder: staging, bytes: &bytes)
        }
        var resolvedArtwork = artwork
        if options.comments {
            await onProgress(.comments)
            let response = try await source.comments(artwork.id)
            if let control = response.commentAccessControl {
                resolvedArtwork.commentAccessControl = control
            }
            var threads: [ArtworkSnapshot.Thread] = []
            for comment in response.visibleComments() {
                var replies: [CommentItem] = []
                if comment.hasReplies == true {
                    do { replies = try await source.replies(comment.id).comments }
                    catch { try Task.checkCancellation() }
                }
                threads.append(.init(comment: comment, replies: replies))
                for item in [comment] + replies {
                    for url in [Self.avatar(item.user), Self.remoteURL(item.stamp?.stampUrl)].compactMap({ $0 })
                    where paths[url.absoluteString] == nil {
                        paths[url.absoluteString] = try await saveImage(url, path: "comments/a\(paths.count)", source: source,
                                                                      folder: staging, bytes: &bytes)
                    }
                }
            }
            try write(JSONEncoder().encode(ArtworkSnapshot.Threads(threads: threads)), to: "comments.json", in: staging, bytes: &bytes)
        }
        await onProgress(.writing)
        try write(JSONEncoder().encode(resolvedArtwork), to: "illust.json", in: staging, bytes: &bytes)
        try write(JSONEncoder().encode(AssetPaths(assets: paths)), to: "assets.json", in: staging, bytes: &bytes)
        let coverURL = try cover.map { try file($0, in: staging) }
        let dimensions = coverURL.flatMap(Self.dimensions)
        var manifest = ArtworkSnapshotManifest(
            schemaVersion: 1, snapshotId: UUID().uuidString, createdAt: Int64(Date.now.timeIntervalSince1970 * 1000),
            illustId: artwork.id, type: artwork.type, includeComments: options.comments,
            includeOriginal: options.original, originalPageCount: originalPages, isBookmarked: artwork.isBookmarked,
            isFollowed: artwork.user?.isFollowed, xRestrict: artwork.xRestrict, pageCount: count, title: artwork.title,
            authorName: artwork.user?.name, authorId: artwork.user?.id, coverPath: cover,
            coverWidth: dimensions?.width, coverHeight: dimensions?.height,
            fileCount: try files(in: staging).count, totalSize: Int64(bytes)
        )
        manifest.automatic = automaticLimit.map { _ in true }
        try write(JSONEncoder().encode(manifest), to: "manifest.json", in: staging, bytes: &bytes)
        if let automaticLimit, bytes > automaticLimit { throw ZipReader.ZipError.tooLarge }
        try Task.checkCancellation()
        if automaticLimit != nil, let existing = try list().first(where: { $0.manifest.illustId == artwork.id }) {
            return existing.manifest
        }
        try commit(staging, id: manifest.id)
        if let automaticLimit { pruneAutomatic(limit: automaticLimit) }
        return manifest
    }

    @discardableResult
    func importArchive(_ source: URL) throws -> ArtworkSnapshotManifest {
        let hasAccess = source.startAccessingSecurityScopedResource()
        defer { if hasAccess { source.stopAccessingSecurityScopedResource() } }
        let staging = try makeStaging()
        defer { try? FileManager.default.removeItem(at: staging) }
        let copy = try makeStaging()
        defer { try? FileManager.default.removeItem(at: copy) }
        let localArchive = copy.appending(path: "source.shaftsnap")
        // A document provider may replace or truncate its file. Parse a stable
        // private copy so mapped ZIP ranges cannot change during validation.
        var coordinationError: NSError?
        let coordinator = NSFileCoordinator()
        var copyResult: Result<Void, Error>?
        coordinator.coordinate(readingItemAt: source, options: [], error: &coordinationError) { readable in
            copyResult = Result {
                let values = try readable.resourceValues(forKeys: [.fileSizeKey, .isSymbolicLinkKey, .isRegularFileKey])
                guard values.isRegularFile == true, values.isSymbolicLink != true else { throw SnapshotError.invalidArchive }
                guard let size = values.fileSize, size > 0, size <= SnapshotArchive.byteLimit else {
                    throw ZipReader.ZipError.tooLarge
                }
                try FileManager.default.copyItem(at: readable, to: localArchive)
            }
        }
        if let coordinationError { throw coordinationError }
        guard let copyResult else { throw SnapshotError.invalidArchive }
        try copyResult.get()
        try SnapshotArchive.extract(localArchive, into: staging)
        let snapshot = try validate(in: staging)
        var imported = snapshot.manifest
        if imported.automatic == true {
            imported.automatic = nil
            let data = try JSONEncoder().encode(imported)
            try data.write(to: staging.appending(path: "manifest.json"), options: .atomic)
        }
        try Task.checkCancellation()
        // An existing snapshot with the same ID remains intact.
        let target = try folder(snapshot.manifest.id)
        if !FileManager.default.fileExists(atPath: target.path) {
            try commit(staging, id: snapshot.manifest.id)
        }
        return imported
    }

    func export(_ ids: [String]) throws -> [URL] {
        let temporary = URL.temporaryDirectory.appending(path: "shaft-snapshots-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: temporary, withIntermediateDirectories: false)
        do {
            return try ids.enumerated().map { index, id in
                let source = try folder(id)
                let manifest: ArtworkSnapshotManifest = try read("manifest.json", in: source)
                let destination = temporary.appending(path: manifest.exportName)
                let unique = FileManager.default.fileExists(atPath: destination.path)
                    ? temporary.appending(path: "\(index + 1)_\(manifest.exportName)") : destination
                try SnapshotArchive.write(from: source, files: files(in: source).sorted { $0.path < $1.path }, to: unique)
                return unique
            }
        } catch {
            try? FileManager.default.removeItem(at: temporary)
            throw error
        }
    }

    private func validate(in directory: URL) throws -> ArtworkSnapshot {
        let manifest: ArtworkSnapshotManifest = try read("manifest.json", in: directory)
        let artwork: Illust = try read("illust.json", in: directory)
        guard manifest.schemaVersion == 1, Self.validID(manifest.id), manifest.illustId == artwork.id,
              artwork.id > 0 else { throw SnapshotError.invalidArchive }
        let count = try pageCount(of: artwork)
        let raw: AssetPaths = try read("assets.json", in: directory)
        let assets = try raw.assets.mapValues { try file($0, in: directory) }
        let pages = try (0..<count).map { index in
            let variants = Self.pageVariants(artwork, index: index)
            if let url = variants.urls.lazy.compactMap({ assets[$0.absoluteString] }).first {
                guard Self.dimensions(at: url) != nil else { throw SnapshotError.missingPage(index + 1) }
                return url
            }
            if index == 0, let cover = manifest.coverPath,
               let url = try? file(cover, in: directory), Self.dimensions(at: url) != nil { return url }
            throw SnapshotError.missingPage(index + 1)
        }
        let comments: ArtworkSnapshot.Threads? = manifest.includeComments == true
            ? try read("comments.json", in: directory) : nil
        var needed = [Self.avatar(artwork.user)].compactMap { $0 }
        for thread in comments?.threads ?? [] {
            for item in [thread.comment] + thread.replies {
                needed += [Self.avatar(item.user), Self.remoteURL(item.stamp?.stampUrl)].compactMap { $0 }
            }
        }
        for url in Set(needed) {
            guard let asset = assets[url.absoluteString], Self.dimensions(at: asset) != nil else {
                throw SnapshotError.invalidArchive
            }
        }
        var frames: [ArtworkSnapshot.Frame] = []
        if artwork.type == "ugoira" {
            let delayText = try String(decoding: data("ugoira/delays.txt", in: directory, limit: 100_000), as: UTF8.self)
            let lines = delayText.split(whereSeparator: \.isNewline)
            let delays = lines.compactMap { Int($0.trimmingCharacters(in: .whitespaces)) }
            let images = try files(in: directory.appending(path: "ugoira", directoryHint: .isDirectory))
                .filter { $0.pathExtension.lowercased() == "jpg" }
                .sorted { $0.lastPathComponent.localizedStandardCompare($1.lastPathComponent) == .orderedAscending }
            guard !delays.isEmpty, delays.count <= 10_000, delays.count == lines.count,
                  images.count == delays.count, delays.allSatisfy({ (0...60_000).contains($0) }),
                  images.allSatisfy({ Self.dimensions(at: $0) != nil }) else { throw SnapshotError.missingAnimation }
            frames = zip(images, delays).map { .init(url: $0, delay: max(10, $1)) }
        }
        return ArtworkSnapshot(manifest: manifest, artwork: artwork, pages: pages, frames: frames, comments: comments, assets: assets)
    }

    private func pageCount(of artwork: Illust) throws -> Int {
        let count = artwork.pageCount ?? max(1, artwork.metaPages?.count ?? 1)
        guard (1...Self.maxPages).contains(count) else { throw SnapshotError.invalidArchive }
        return count
    }

    private struct AssetPaths: Codable { let assets: [String: String] }

    private struct Variants {
        let original: URL?
        let large: URL?
        let medium: URL?
        let square: URL?
        var urls: [URL] { [original, large, medium, square].compactMap { $0 } }
    }

    private static func variants(_ images: ImageUrls?, original: String? = nil) -> Variants {
        Variants(original: remoteURL(original) ?? remoteURL(images?.original), large: remoteURL(images?.large),
                 medium: remoteURL(images?.medium), square: remoteURL(images?.squareMedium))
    }

    private static func pageVariants(_ artwork: Illust, index: Int) -> Variants {
        if max(artwork.pageCount ?? 1, artwork.metaPages?.count ?? 0) > 1 {
            let page = artwork.metaPages.flatMap { $0.indices.contains(index) ? $0[index] : nil }
            return variants(page?.imageUrls)
        }
        return variants(artwork.imageUrls, original: artwork.metaSinglePage?.originalImageUrl)
    }

    private static func avatar(_ user: PixivUser?) -> URL? {
        let images = user?.profileImageUrls
        return remoteURL(images?.px170x170 ?? images?.medium ?? images?.small ?? images?.large ?? images?.original ?? images?.squareMedium)
    }

    private static func remoteURL(_ value: String?) -> URL? {
        guard let value, let url = URL(string: value), url.scheme == "https", let host = url.host(),
              host == "pximg.net" || host.hasSuffix(".pximg.net") else { return nil }
        return url
    }

    private func saveImage(_ url: URL, path: String, source: Source, folder: URL, bytes: inout Int) async throws -> String {
        let data = try await source.image(url)
        let suffix = url.pathExtension.lowercased()
        let allowed = ["png", "jpg", "jpeg", "gif", "webp"]
        let target = path + "." + (allowed.contains(suffix) ? suffix : "img")
        try write(data, to: target, in: folder, bytes: &bytes)
        guard Self.dimensions(at: try file(target, in: folder)) != nil else { throw SnapshotError.refusedImage }
        return target
    }

    private func pruneAutomatic(limit: Int64) {
        guard let entries = try? list() else { return }
        let automatic = entries.filter { $0.manifest.automatic == true }
        var used = automatic.reduce(Int64(0)) { $0 + ($1.manifest.totalSize ?? 0) }
        for item in automatic.reversed() where used > limit {
            if (try? remove([item.id])) != nil { used -= item.manifest.totalSize ?? 0 }
        }
    }

    private func prepareRoot() throws {
        guard !prepared else { return }
        let manager = FileManager.default
        if !manager.fileExists(atPath: directory.path) {
            try manager.createDirectory(at: directory, withIntermediateDirectories: true)
            var url = directory
            var value = URLResourceValues()
            value.isExcludedFromBackup = true
            try? url.setResourceValues(value)
        }
        for folder in try manager.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        where folder.lastPathComponent.hasPrefix(".staging-") {
            try? manager.removeItem(at: folder)
        }
        prepared = true
    }

    private func makeStaging() throws -> URL {
        try prepareRoot()
        let path = directory.appending(path: ".staging-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: path, withIntermediateDirectories: false)
        return path
    }

    private func commit(_ path: URL, id: String) throws {
        try FileManager.default.moveItem(at: path, to: folder(id))
    }

    private static func validID(_ id: String) -> Bool {
        !id.isEmpty && id.utf8.count <= 100 && id.utf8.allSatisfy {
            (48...57).contains($0) || (65...90).contains($0) || (97...122).contains($0) || $0 == 45 || $0 == 95
        }
    }

    private func folder(_ id: String) throws -> URL {
        guard Self.validID(id) else { throw SnapshotError.invalidArchive }
        return directory.appending(path: id, directoryHint: .isDirectory)
    }

    private func write(_ data: Data, to path: String, in directory: URL, bytes: inout Int) throws {
        try Task.checkCancellation()
        guard data.count <= 128 * 1024 * 1024, data.count <= SnapshotArchive.byteLimit - bytes else {
            throw ZipReader.ZipError.tooLarge
        }
        let url = try SnapshotArchive.resolve(path, in: directory)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: .atomic)
        bytes += data.count
    }

    private func read<T: Decodable>(_ path: String, in directory: URL) throws -> T {
        try JSONDecoder().decode(T.self, from: data(path, in: directory, limit: Self.maxMetadata))
    }

    private func data(_ path: String, in directory: URL, limit: Int) throws -> Data {
        let url = try file(path, in: directory)
        let size = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
        guard size <= limit else { throw ZipReader.ZipError.tooLarge }
        return try Data(contentsOf: url, options: .mappedIfSafe)
    }

    private func file(_ path: String, in directory: URL) throws -> URL {
        let result = try SnapshotArchive.resolve(path, in: directory)
        let values = try result.resourceValues(forKeys: [.isRegularFileKey, .isSymbolicLinkKey])
        guard values.isRegularFile == true, values.isSymbolicLink != true else { throw SnapshotError.invalidArchive }
        return result
    }

    private func files(in directory: URL) throws -> [URL] {
        let keys: [URLResourceKey] = [.isRegularFileKey, .isSymbolicLinkKey]
        guard let iterator = FileManager.default.enumerator(at: directory, includingPropertiesForKeys: keys) else {
            throw SnapshotError.invalidArchive
        }
        return try iterator.compactMap { entry in
            guard let url = entry as? URL else { return nil }
            let values = try url.resourceValues(forKeys: Set(keys))
            guard values.isSymbolicLink != true else { throw SnapshotError.invalidArchive }
            return values.isRegularFile == true ? url : nil
        }
    }

    static func dimensions(at url: URL) -> (width: Int, height: Int)? {
        guard let image = CGImageSourceCreateWithURL(url as CFURL, nil),
              let properties = CGImageSourceCopyPropertiesAtIndex(image, 0, nil) as? [CFString: Any],
              let width = properties[kCGImagePropertyPixelWidth] as? Int, width > 0,
              let height = properties[kCGImagePropertyPixelHeight] as? Int, height > 0 else { return nil }
        return (width, height)
    }
}
