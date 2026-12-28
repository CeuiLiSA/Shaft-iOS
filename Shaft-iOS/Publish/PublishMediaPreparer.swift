import CryptoKit
import Foundation
import ImageIO
import UIKit

// MARK: - Media Inspection, Transcoding & Multipart File Builder (1:1 PublishMediaPreparer.kt)

enum PublishMediaFormat: Equatable, Sendable {
    case jpeg
    case png
    case gif
    case transcodable
    case unsupported

    var nativeMimeType: String? {
        switch self {
        case .jpeg: "image/jpeg"
        case .png: "image/png"
        case .gif: "image/gif"
        case .transcodable, .unsupported: nil
        }
    }

    var nativeExtension: String? {
        switch self {
        case .jpeg: "jpeg"
        case .png: "png"
        case .gif: "gif"
        case .transcodable, .unsupported: nil
        }
    }
}

struct PreparedUploadPayload: Sendable {
    let boundary: String
    let multipartFileURL: URL
    let totalBytes: Int64
    private let tempFiles: [URL]

    init(boundary: String, multipartFileURL: URL, totalBytes: Int64, tempFiles: [URL]) {
        self.boundary = boundary
        self.multipartFileURL = multipartFileURL
        self.totalBytes = totalBytes
        self.tempFiles = tempFiles
    }

    func cleanup() {
        let fm = FileManager.default
        try? fm.removeItem(at: multipartFileURL)
        for url in tempFiles {
            try? fm.removeItem(at: url)
        }
    }
}

enum PublishMediaPreparerError: Error, LocalizedError {
    case unreadableFile(String)
    case singleFileTooLarge
    case totalSizeExceeded
    case unsupportedFormat
    case transcodeFailed

    var errorDescription: String? {
        switch self {
        case .unreadableFile(let name): "Unreadable image: \(name)"
        case .singleFileTooLarge: "Image exceeds 32 MB limit"
        case .totalSizeExceeded: "Total upload size exceeds 200 MB limit"
        case .unsupportedFormat: "Unsupported image format"
        case .transcodeFailed: "Failed to convert image for upload"
        }
    }
}

enum PublishMediaPreparer {
    private static let gifScanLimit = 256 * 1024
    private static let staleAgeSeconds: TimeInterval = 3600

    static func draftMediaDirectory(uid: Int64) -> URL {
        let base = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("PublishDrafts/\(uid)", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    static func uploadTempDirectory() -> URL {
        let base = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask).first
            ?? FileManager.default.temporaryDirectory
        let dir = base.appendingPathComponent("publish_upload_tmp", isDirectory: true)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        return dir
    }

    /// Removes stale temporary upload/multipart files older than 1 hour.
    static func pruneStaleTempFiles(in dir: URL? = nil, olderThan age: TimeInterval = staleAgeSeconds) {
        let target = dir ?? uploadTempDirectory()
        let fm = FileManager.default
        guard let urls = try? fm.contentsOfDirectory(
            at: target,
            includingPropertiesForKeys: [.contentModificationDateKey],
            options: .skipsHiddenFiles
        ) else { return }
        let cutoff = Date().addingTimeInterval(-age)
        for url in urls {
            let name = url.lastPathComponent
            guard name.hasPrefix("upload_") || name.hasPrefix("multipart_") else { continue }
            if let modified = (try? url.resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate,
               modified < cutoff {
                try? fm.removeItem(at: url)
            }
        }
    }

    /// Detects image container format from the first 32 magic bytes, falling back to MIME / extension.
    static func detectFormat(header: Data, mimeHint: String? = nil, filename: String? = nil) -> PublishMediaFormat {
        let b = [UInt8](header)
        if b.count >= 3, b[0] == 0xFF, b[1] == 0xD8, b[2] == 0xFF { return .jpeg }
        if b.count >= 8, b[0] == 0x89, b[1] == 0x50, b[2] == 0x4E, b[3] == 0x47,
           b[4] == 0x0D, b[5] == 0x0A, b[6] == 0x1A, b[7] == 0x0A { return .png }
        if b.count >= 4, b[0] == 0x47, b[1] == 0x49, b[2] == 0x46, b[3] == 0x38 { return .gif }
        if b.count >= 12,
           b[0] == 0x52, b[1] == 0x49, b[2] == 0x46, b[3] == 0x46,
           b[8] == 0x57, b[9] == 0x45, b[10] == 0x42, b[11] == 0x50 { return .transcodable }
        if b.count >= 12,
           b[4] == 0x66, b[5] == 0x74, b[6] == 0x79, b[7] == 0x70,
           let brand = String(bytes: b[8..<12], encoding: .ascii)?.lowercased(),
           ["heic", "heix", "hevc", "hevx", "mif1", "msf1", "avif"].contains(brand) { return .transcodable }
        if b.count >= 2, b[0] == 0x42, b[1] == 0x4D { return .transcodable }

        if let mime = mimeHint?.lowercased() {
            if mime == "image/jpeg" || mime == "image/jpg" { return .jpeg }
            if mime == "image/png" { return .png }
            if mime == "image/gif" { return .gif }
            if ["image/webp", "image/heic", "image/heif", "image/bmp", "image/avif"].contains(mime) {
                return .transcodable
            }
        }
        if let ext = filename?.split(separator: ".").last?.lowercased() {
            if ext == "jpg" || ext == "jpeg" { return .jpeg }
            if ext == "png" { return .png }
            if ext == "gif" { return .gif }
            if ["webp", "heic", "heif", "bmp", "avif"].contains(ext) { return .transcodable }
        }
        return .unsupported
    }

    /// Scans up to the first 256 KB of a GIF for Graphic Control Extension headers (`0x21 0xF9 0x04`).
    /// More than 1 GCE indicates an animated GIF, which Pixiv illustration upload rejects.
    static func isAnimatedGif(data: Data) -> Bool {
        let limit = min(data.count, gifScanLimit)
        guard limit >= 3 else { return false }
        var gceCount = 0
        let bytes = [UInt8](data.prefix(limit))
        var i = 0
        while i + 2 < limit {
            if bytes[i] == 0x21, bytes[i + 1] == 0xF9, bytes[i + 2] == 0x04 {
                gceCount += 1
                if gceCount > 1 { return true }
                i += 3
            } else {
                i += 1
            }
        }
        return false
    }

    /// Reads EXIF-adjusted pixel dimensions without decoding full bitmap into memory.
    static func imageDimensions(at url: URL) -> (width: Int, height: Int)? {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, nil),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let rawW = props[kCGImagePropertyPixelWidth] as? Int,
              let rawH = props[kCGImagePropertyPixelHeight] as? Int,
              rawW > 0, rawH > 0 else { return nil }
        let orientation = (props[kCGImagePropertyOrientation] as? Int) ?? 1
        // EXIF orientations 5..8 rotate 90°/270° and swap width/height.
        if (5...8).contains(orientation) {
            return (rawH, rawW)
        }
        return (rawW, rawH)
    }

    /// Persists imported raw bytes into the per-account draft folder and returns an inspected `PublishMediaItem`.
    static func importData(
        _ data: Data,
        displayName: String,
        sourceKey: String?,
        mimeHint: String? = nil,
        uid: Int64
    ) -> PublishMediaItem {
        let digest = SHA256.hash(data: data).prefix(12).map { String(format: "%02x", $0) }.joined()
        let stableKey = sourceKey?.isEmpty == false ? sourceKey! : "sha:\(digest)"
        let id = UUID().uuidString
        let ext = URL(fileURLWithPath: displayName).pathExtension
        let safeExt = ext.isEmpty ? "img" : ext.lowercased()
        let destURL = draftMediaDirectory(uid: uid).appendingPathComponent("\(id).\(safeExt)")
        do {
            try data.write(to: destURL, options: .atomic)
        } catch {
            return PublishMediaItem(
                id: id, filePath: destURL.path, sourceKey: stableKey, displayName: displayName,
                mimeType: mimeHint ?? "application/octet-stream", sizeBytes: Int64(data.count),
                width: 0, height: 0, willTranscodeTo: nil, error: .unreadable
            )
        }
        return inspectFile(
            at: destURL,
            id: id,
            sourceKey: stableKey,
            displayName: displayName,
            mimeHint: mimeHint
        )
    }

    /// Inspects an existing local file URL according to Android `PublishMediaPreparer.inspectUri` rules.
    static func inspectFile(
        at url: URL,
        id: String = UUID().uuidString,
        sourceKey: String? = nil,
        displayName: String? = nil,
        mimeHint: String? = nil
    ) -> PublishMediaItem {
        let name = displayName?.isEmpty == false ? displayName! : url.lastPathComponent
        let key = sourceKey?.isEmpty == false ? sourceKey! : url.path
        let fm = FileManager.default
        guard fm.fileExists(atPath: url.path),
              let attrs = try? fm.attributesOfItem(atPath: url.path),
              let fileSize = (attrs[.size] as? NSNumber)?.int64Value,
              fileSize > 0,
              let handle = try? FileHandle(forReadingFrom: url) else {
            return PublishMediaItem(
                id: id, filePath: url.path, sourceKey: key, displayName: name,
                mimeType: mimeHint ?? "application/octet-stream", sizeBytes: 0,
                width: 0, height: 0, willTranscodeTo: nil, error: .unreadable
            )
        }
        defer { try? handle.close() }
        let header = (try? handle.read(upToCount: 32)) ?? Data()
        let format = detectFormat(header: header, mimeHint: mimeHint, filename: name)

        if format == .unsupported {
            return PublishMediaItem(
                id: id, filePath: url.path, sourceKey: key, displayName: name,
                mimeType: mimeHint ?? "application/octet-stream", sizeBytes: fileSize,
                width: 0, height: 0, willTranscodeTo: nil, error: .unsupportedFormat
            )
        }

        if format == .gif {
            try? handle.seek(toOffset: 0)
            let scanData = (try? handle.read(upToCount: gifScanLimit)) ?? Data()
            if isAnimatedGif(data: scanData) {
                return PublishMediaItem(
                    id: id, filePath: url.path, sourceKey: key, displayName: name,
                    mimeType: "image/gif", sizeBytes: fileSize,
                    width: 0, height: 0, willTranscodeTo: nil, error: .animatedGifUnsupported
                )
            }
        }

        let maxAllowed = format == .transcodable ? PublishLimits.maxTranscodeSourceBytes : PublishLimits.maxSingleImageBytes
        if fileSize > maxAllowed {
            return PublishMediaItem(
                id: id, filePath: url.path, sourceKey: key, displayName: name,
                mimeType: format.nativeMimeType ?? (mimeHint ?? "image/jpeg"),
                sizeBytes: fileSize, width: 0, height: 0,
                willTranscodeTo: format == .transcodable ? "JPG" : nil,
                error: .fileTooLarge
            )
        }

        guard let dims = imageDimensions(at: url) else {
            return PublishMediaItem(
                id: id, filePath: url.path, sourceKey: key, displayName: name,
                mimeType: format.nativeMimeType ?? (mimeHint ?? "image/jpeg"),
                sizeBytes: fileSize, width: 0, height: 0,
                willTranscodeTo: format == .transcodable ? "JPG" : nil,
                error: .unreadable
            )
        }

        return PublishMediaItem(
            id: id,
            filePath: url.path,
            sourceKey: key,
            displayName: name,
            mimeType: format.nativeMimeType ?? (mimeHint ?? "image/jpeg"),
            sizeBytes: fileSize,
            width: dims.width,
            height: dims.height,
            willTranscodeTo: format == .transcodable ? "JPG" : nil,
            error: nil
        )
    }

    /// Prepares all draft media items (transcoding WebP/HEIC/BMP as needed) and spools the
    /// exact `POST /v2/upload/illust` multipart body to a temporary file on disk.
    static func prepareUpload(
        draft: PublishDraftData,
        onPreparing: @Sendable (Int, Int) -> Void
    ) throws -> PreparedUploadPayload {
        pruneStaleTempFiles()
        let tempDir = uploadTempDirectory()
        let fm = FileManager.default
        let totalCount = draft.media.count
        guard totalCount > 0 else { throw PublishMediaPreparerError.unsupportedFormat }

        struct FileSpec {
            let url: URL
            let mimeType: String
            let ext: String
            let size: Int64
        }

        var specs: [FileSpec] = []
        var createdTempFiles: [URL] = []
        var cumulativeImageBytes: Int64 = 0

        do {
            for (index, item) in draft.media.enumerated() {
                try Task.checkCancellation()
                onPreparing(index + 1, totalCount)

                let sourceURL = item.fileURL
                guard fm.fileExists(atPath: sourceURL.path) else {
                    throw PublishMediaPreparerError.unreadableFile(item.displayName)
                }

                if item.willTranscodeTo != nil {
                    let (outURL, mime, ext, bytes) = try transcodeToUploadFile(
                        sourceURL: sourceURL,
                        index: index,
                        tempDir: tempDir
                    )
                    createdTempFiles.append(outURL)
                    guard bytes <= PublishLimits.maxSingleImageBytes else {
                        throw PublishMediaPreparerError.singleFileTooLarge
                    }
                    cumulativeImageBytes += bytes
                    guard cumulativeImageBytes <= PublishLimits.maxTotalBytes else {
                        throw PublishMediaPreparerError.totalSizeExceeded
                    }
                    specs.append(FileSpec(url: outURL, mimeType: mime, ext: ext, size: bytes))
                } else {
                    let attrs = try fm.attributesOfItem(atPath: sourceURL.path)
                    let bytes = (attrs[.size] as? NSNumber)?.int64Value ?? 0
                    guard bytes > 0 else {
                        throw PublishMediaPreparerError.unreadableFile(item.displayName)
                    }
                    guard bytes <= PublishLimits.maxSingleImageBytes else {
                        throw PublishMediaPreparerError.singleFileTooLarge
                    }
                    cumulativeImageBytes += bytes
                    guard cumulativeImageBytes <= PublishLimits.maxTotalBytes else {
                        throw PublishMediaPreparerError.totalSizeExceeded
                    }
                    let ext: String
                    switch item.mimeType.lowercased() {
                    case "image/png": ext = "png"
                    case "image/gif": ext = "gif"
                    default: ext = "jpeg"
                    }
                    specs.append(FileSpec(url: sourceURL, mimeType: item.mimeType, ext: ext, size: bytes))
                }
            }

            let boundary = "ShaftBoundary-\(UUID().uuidString)"
            let multipartURL = tempDir.appendingPathComponent("multipart_\(Int64(Date().timeIntervalSince1970 * 1000))_\(UUID().uuidString.prefix(8)).tmp")
            fm.createFile(atPath: multipartURL.path, contents: nil)
            let out = try FileHandle(forWritingTo: multipartURL)
            defer { try? out.close() }

            // 1. Ordered text fields matching Android PublishFormFields.buildTextFields 1:1
            for field in PublishFormFields.buildTextFields(from: draft) {
                let part = "--\(boundary)\r\nContent-Disposition: form-data; name=\"\(field.name)\"\r\n\r\n\(field.value)\r\n"
                try out.write(contentsOf: Data(part.utf8))
            }

            // 2. Repeated `files[]` binary parts streamed in 64 KB chunks
            let chunkSize = 64 * 1024
            for (index, spec) in specs.enumerated() {
                try Task.checkCancellation()
                let header = "--\(boundary)\r\nContent-Disposition: form-data; name=\"files[]\"; filename=\"image_\(index).\(spec.ext)\"\r\nContent-Type: \(spec.mimeType)\r\n\r\n"
                try out.write(contentsOf: Data(header.utf8))

                let reader = try FileHandle(forReadingFrom: spec.url)
                defer { try? reader.close() }
                while true {
                    try Task.checkCancellation()
                    let chunk = try reader.read(upToCount: chunkSize) ?? Data()
                    if chunk.isEmpty { break }
                    try out.write(contentsOf: chunk)
                }
                try out.write(contentsOf: Data("\r\n".utf8))
            }

            try out.write(contentsOf: Data("--\(boundary)--\r\n".utf8))
            try out.synchronize()

            let multipartAttrs = try fm.attributesOfItem(atPath: multipartURL.path)
            let totalBytes = (multipartAttrs[.size] as? NSNumber)?.int64Value ?? 0
            return PreparedUploadPayload(
                boundary: boundary,
                multipartFileURL: multipartURL,
                totalBytes: totalBytes,
                tempFiles: createdTempFiles
            )
        } catch {
            for url in createdTempFiles { try? fm.removeItem(at: url) }
            throw error
        }
    }

    private static func transcodeToUploadFile(
        sourceURL: URL,
        index: Int,
        tempDir: URL
    ) throws -> (url: URL, mimeType: String, ext: String, size: Int64) {
        guard let image = UIImage(contentsOfFile: sourceURL.path),
              let cgImage = image.cgImage else {
            throw PublishMediaPreparerError.transcodeFailed
        }
        let alpha = cgImage.alphaInfo
        let hasAlpha = alpha == .first || alpha == .last || alpha == .premultipliedFirst || alpha == .premultipliedLast
        let encoded: Data?
        let mime: String
        let ext: String
        if hasAlpha {
            encoded = image.pngData()
            mime = "image/png"
            ext = "png"
        } else {
            encoded = image.jpegData(compressionQuality: 0.95)
            mime = "image/jpeg"
            ext = "jpeg"
        }
        guard let data = encoded, !data.isEmpty else {
            throw PublishMediaPreparerError.transcodeFailed
        }
        let ts = Int64(Date().timeIntervalSince1970 * 1000)
        let outURL = tempDir.appendingPathComponent("upload_\(ts)_\(index).\(ext)")
        try data.write(to: outURL, options: .atomic)
        return (outURL, mime, ext, Int64(data.count))
    }
}
