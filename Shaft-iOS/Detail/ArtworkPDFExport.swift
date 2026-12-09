import SwiftUI
import ImageIO

enum ArtworkPDFExport {
    enum Failure: Error { case missingPage }

    static func make(_ work: Illust, original: Bool,
                     progress: @escaping @MainActor (Int, Int) -> Void) async throws -> URL {
        let pages = IllustPages.pages(for: work)
        guard !pages.isEmpty, pages.count == (work.pageCount ?? pages.count) else { throw Failure.missingPage }
        let folder = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let output = folder.appendingPathComponent("pixiv-\(work.id).pdf")
        var succeeded = false
        defer { if !succeeded { try? FileManager.default.removeItem(at: folder) } }

        var images: [URL] = []
        for (index, page) in pages.enumerated() {
            try Task.checkCancellation()
            guard let url = original ? page.original : page.large ?? page.original,
                  let data = await PixivImageCache.shared.loadData(url, forDownload: true) else { throw Failure.missingPage }
            let file = folder.appendingPathComponent("page-\(index)")
            try data.write(to: file)
            images.append(file)
            await progress(index + 1, pages.count)
        }

        try Task.checkCancellation()
        let imageFiles = images
        let writer = Task.detached(priority: .userInitiated) {
            try write(imageFiles, to: output, original: original)
        }
        try await withTaskCancellationHandler {
            try await writer.value
        } onCancel: {
            writer.cancel()
        }
        try Task.checkCancellation()
        for image in images { try? FileManager.default.removeItem(at: image) }
        succeeded = true
        return output
    }

    static func write(_ files: [URL], to output: URL, original: Bool) throws {
        let bounds = CGRect(x: 0, y: 0, width: 595, height: 842)
        guard let consumer = CGDataConsumer(url: output as CFURL) else { throw Failure.missingPage }
        var mediaBox = bounds
        guard let context = CGContext(consumer: consumer, mediaBox: &mediaBox, nil) else { throw Failure.missingPage }
        defer { context.closePDF() }
        for file in files {
            try Task.checkCancellation()
            try autoreleasepool {
                guard let source = CGImageSourceCreateWithURL(file as CFURL, nil),
                      let info = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
                      let width = info[kCGImagePropertyPixelWidth] as? Int,
                      let height = info[kCGImagePropertyPixelHeight] as? Int else { throw Failure.missingPage }
                let longestEdge = max(width, height)
                let limit = original ? longestEdge : min(longestEdge, 1600)
                let options: [CFString: Any] = [
                    kCGImageSourceCreateThumbnailFromImageAlways: true,
                    kCGImageSourceCreateThumbnailWithTransform: true,
                    kCGImageSourceThumbnailMaxPixelSize: limit
                ]
                guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
                    throw Failure.missingPage
                }
                let scale = min(bounds.width / CGFloat(image.width), bounds.height / CGFloat(image.height))
                let size = CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
                context.beginPDFPage(nil)
                context.setFillColor(CGColor(gray: 1, alpha: 1))
                context.fill(bounds)
                context.draw(image, in: CGRect(x: (bounds.width - size.width) / 2,
                                              y: (bounds.height - size.height) / 2,
                                              width: size.width, height: size.height))
                context.endPDFPage()
            }
        }
    }
}
