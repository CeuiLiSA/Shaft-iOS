import CoreTransferable
import ImageIO
import UIKit
import UniformTypeIdentifiers
import Vision

/// A picker URL only lives for the duration of its callback. Keep a private
/// file for as long as the reader, OCR, or a pending Photos save needs it.
final class LocalMangaFile: Transferable, Identifiable, Sendable {
    let id: UUID
    let url: URL
    let name: String

    private init(id: UUID, url: URL, name: String) {
        self.id = id
        self.url = url
        self.name = name
    }

    deinit {
        try? FileManager.default.removeItem(at: url.deletingLastPathComponent())
    }

    static var transferRepresentation: some TransferRepresentation {
        FileRepresentation(importedContentType: .image) { received in
            try copy(received.file)
        }
    }

    static func copy(_ source: URL) throws -> LocalMangaFile {
        let id = UUID()
        let folder = URL.temporaryDirectory.appending(path: "shaft-local-manga-\(id)", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = LocalMangaFile(id: id, url: folder.appending(path: "source"), name: source.lastPathComponent)
        try FileManager.default.copyItem(at: source, to: file.url)
        return file
    }
}

struct LocalMangaText: Equatable, Sendable {
    let bounds: CGRect
    let text: String
}

struct LocalMangaResult: Equatable, Sendable {
    let id = UUID()
    let text: [LocalMangaText]
    let coversPage: Bool

    static func applying(_ text: [LocalMangaText], region: CGRect?, to previous: Self?) -> Self {
        guard let region, let previous else { return Self(text: text, coversPage: region == nil) }
        guard !text.isEmpty else { return previous }
        let untouched = previous.text.filter { old in
            !region.contains(CGPoint(x: old.bounds.midX, y: old.bounds.midY))
                && !text.contains { $0.bounds.intersects(old.bounds) }
        }
        return Self(text: untouched + text, coversPage: previous.coversPage)
    }
}

enum LocalMangaImageError: Error {
    case unreadable, selectionTooSmall, incompleteTranslation, encodeFailed, photosDenied
}

actor LocalMangaImageWorker {
    static let shared = LocalMangaImageWorker()

    func importDocument(_ url: URL) throws -> LocalMangaFile {
        let hasAccess = url.startAccessingSecurityScopedResource()
        defer { if hasAccess { url.stopAccessingSecurityScopedResource() } }
        let file = try LocalMangaFile.copy(url)
        try validate(file)
        return file
    }

    func validate(_ file: LocalMangaFile) throws {
        guard let source = CGImageSourceCreateWithURL(file.url as CFURL, nil),
              CGImageSourceGetCount(source) > 0,
              CGImageSourceGetStatus(source) == .statusComplete else {
            throw LocalMangaImageError.unreadable
        }
    }

    func preview(_ file: LocalMangaFile) throws -> CGImage {
        try decode(file, maxPixels: 4_000_000, maxDimension: 2600)
    }

    func recognize(_ file: LocalMangaFile, language: String, region: CGRect?) throws -> [LocalMangaText] {
        try Task.checkCancellation()
        let decoded = try decode(file, maxPixels: 12_000_000, maxDimension: 9000)
        let size = CGSize(width: decoded.width, height: decoded.height)
        let imageBounds = CGRect(origin: .zero, size: size)
        let crop = region.map { LocalMangaDrawing.scaled($0, to: size).integral.intersection(imageBounds) }
            ?? imageBounds
        guard crop.width >= 12, crop.height >= 12 else { throw LocalMangaImageError.selectionTooSmall }
        guard let image = region == nil ? decoded : decoded.cropping(to: crop) else {
            throw LocalMangaImageError.unreadable
        }

        let horizontal = try Self.readText(image, language: language).compactMap { observation -> LocalMangaText? in
            guard let text = observation.topCandidates(1).first?.string
                .trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            let box = Self.pageBounds(visionBounds: observation.boundingBox, crop: crop, size: size)
            guard !box.isNull, !box.isEmpty else { return nil }
            return LocalMangaText(bounds: box, text: text)
        }
        let vertical: [LocalMangaText]
        if language == "ja" {
            let additional = try? verticalJapanese(in: image, crop: crop, annotated: horizontal,
                                                   pageSize: size, minimumGlyphs: region == nil ? 3 : 2)
            vertical = additional ?? []
        } else {
            vertical = []
        }
        try Task.checkCancellation()
        return Self.combineLines(horizontal + vertical, language: language, imageSize: size)
    }

    private static func readText(_ image: CGImage, language: String) throws -> [VNRecognizedTextObservation] {
        let request = VNRecognizeTextRequest()
        request.recognitionLevel = .accurate
        request.recognitionLanguages = [language == "ja" ? "ja-JP" : language]
        request.usesLanguageCorrection = true
        try VNImageRequestHandler(cgImage: image).perform([request])
        return request.results ?? []
    }

    private struct Column {
        let glyphs: [CGRect]
        let bounds: CGRect
    }

    /// Vision reads horizontal Japanese. Find upright glyphs in a column and
    /// lay them out side by side on a temporary OCR sheet, preserving page bounds.
    private func verticalJapanese(in image: CGImage, crop: CGRect, annotated: [LocalMangaText],
                                  pageSize: CGSize, minimumGlyphs: Int) throws -> [LocalMangaText] {
        let request = VNDetectContoursRequest()
        request.maximumImageDimension = 1280
        try VNImageRequestHandler(cgImage: image).perform([request])
        guard let contours = request.results?.first else { return [] }
        let imageSize = CGSize(width: image.width, height: image.height)
        let imageBounds = CGRect(origin: .zero, size: imageSize)
        let horizontalBoxes = annotated.map { block in
            LocalMangaDrawing.scaled(block.bounds, to: pageSize).offsetBy(dx: -crop.minX, dy: -crop.minY)
        }
        let minimum = max(3, min(imageSize.width, imageSize.height) / 320)
        let maximum = min(imageSize.width * 0.27, imageSize.height * 0.22)
        var pieces: [CGRect] = []
        for index in 0..<contours.contourCount {
            if index.isMultiple(of: 256) { try Task.checkCancellation() }
            let normalized = try contours.contour(at: index).normalizedPath.boundingBoxOfPath
            let flipped = CGRect(x: normalized.minX, y: 1 - normalized.maxY,
                                 width: normalized.width, height: normalized.height)
            let rect = LocalMangaDrawing.scaled(flipped, to: imageSize).integral.intersection(imageBounds)
            guard rect.width >= minimum, rect.height >= minimum,
                  max(rect.width, rect.height) <= maximum,
                  !horizontalBoxes.contains(where: { Self.overlap(rect, $0) > 0.65 }) else { continue }
            pieces.append(rect)
        }
        guard pieces.count >= minimumGlyphs else { return [] }
        let seeds = pieces.filter { $0.width / $0.height >= 0.55 && $0.width / $0.height <= 1.65 }
            .sorted { $0.width * $0.height > $1.width * $1.height }
        // A dense illustration can contain thousands of unrelated contours.
        var proposals: [Column] = []
        for (index, seed) in seeds.prefix(600).enumerated() {
            if index.isMultiple(of: 32) { try Task.checkCancellation() }
            let pitch = max(seed.width, seed.height)
            let centered = pieces.filter {
                abs($0.midX - seed.midX) <= pitch * 0.51
                    && max($0.width, $0.height) <= pitch * 1.25
            }.sorted { $0.minY < $1.minY }

            var glyphs: [CGRect] = []
            for piece in centered {
                if let last = glyphs.last, piece.minY - last.maxY <= pitch * 0.16 {
                    let combined = last.union(piece)
                    if combined.height <= pitch * 1.27 && combined.width <= pitch * 1.3 {
                        glyphs[glyphs.count - 1] = combined
                        continue
                    }
                }
                glyphs.append(piece)
            }
            let letters = glyphs.filter {
                $0.width >= pitch * 0.48 && $0.height >= pitch * 0.46 && $0.height <= pitch * 1.27
            }
            var run: [CGRect] = []
            func appendRun() {
                guard run.count >= minimumGlyphs, run.contains(where: { $0.intersects(seed) }) else { return }
                // Keep individual rows on the OCR sheet below 2400 pixels.
                for first in stride(from: 0, to: run.count, by: 48) {
                    let glyphs = Array(run[first..<min(first + 48, run.count)])
                    let bounds = glyphs.reduce(CGRect.null) { $0.union($1) }
                    guard glyphs.count >= minimumGlyphs, bounds.height > bounds.width * 1.5 else { continue }
                    proposals.append(Column(glyphs: glyphs, bounds: bounds))
                }
            }
            for letter in letters {
                if let last = run.last {
                    let step = letter.midY - last.midY
                    if step < pitch * 0.65 || step > pitch * 1.85 || abs(last.midX - letter.midX) > pitch * 0.48 {
                        appendRun()
                        run.removeAll()
                    }
                }
                run.append(letter)
            }
            appendRun()
        }

        var columns: [Column] = []
        for proposal in proposals.sorted(by: { $0.glyphs.count > $1.glyphs.count }) {
            guard !columns.contains(where: { Self.overlap($0.bounds, proposal.bounds) > 0.65 }) else { continue }
            columns.append(proposal)
            if columns.count == 32 { break }
        }
        guard let longest = columns.map({ $0.glyphs.count }).max() else { return [] }
        let cell = 48
        let rowHeight = 68
        let width = (longest + 1) * cell
        let height = columns.count * rowHeight
        guard let sheet = CGContext(data: nil, width: width, height: height, bitsPerComponent: 8,
                                    bytesPerRow: 0, space: CGColorSpaceCreateDeviceGray(),
                                    bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return [] }
        sheet.setFillColor(gray: 1, alpha: 1)
        sheet.fill(CGRect(x: 0, y: 0, width: width, height: height))
        for (row, column) in columns.enumerated() {
            guard let glyphSize = column.glyphs.map({ max($0.width, $0.height) }).max() else { continue }
            let scale = 38 / glyphSize
            for (index, box) in column.glyphs.enumerated() {
                let padded = box.insetBy(dx: -1, dy: -1).intersection(imageBounds)
                guard let glyph = image.cropping(to: padded) else { continue }
                let size = CGSize(width: CGFloat(glyph.width) * scale, height: CGFloat(glyph.height) * scale)
                let centerX = CGFloat(index * cell + cell)
                let centerY = CGFloat(height - row * rowHeight - rowHeight / 2)
                sheet.draw(glyph, in: CGRect(x: centerX - size.width / 2, y: centerY - size.height / 2,
                                             width: size.width, height: size.height))
            }
        }
        guard let ocrSheet = sheet.makeImage() else { return [] }
        let recognized = try Self.readText(ocrSheet, language: "ja")
        return columns.enumerated().compactMap { index, column in
            let words = recognized.filter {
                Int((1 - $0.boundingBox.midY) * CGFloat(columns.count)) == index
            }.sorted { $0.boundingBox.minX < $1.boundingBox.minX }
            let text = words.compactMap { $0.topCandidates(1).first }
                .filter { $0.confidence >= 0.4 }.map(\.string).joined()
            let letters = text.unicodeScalars.filter { (0x3040...0x30ff).contains($0.value) || (0x3400...0x9fff).contains($0.value) }
            guard letters.count >= minimumGlyphs, letters.count * 2 >= text.count else { return nil }
            let pageBounds = column.bounds.offsetBy(dx: crop.minX, dy: crop.minY)
            return LocalMangaText(bounds: CGRect(x: pageBounds.minX / pageSize.width, y: pageBounds.minY / pageSize.height,
                                                 width: pageBounds.width / pageSize.width, height: pageBounds.height / pageSize.height),
                                  text: text)
        }
    }

    private static func overlap(_ a: CGRect, _ b: CGRect) -> CGFloat {
        let rect = a.intersection(b)
        return rect.isNull ? 0 : rect.width * rect.height / min(a.width * a.height, b.width * b.height)
    }

    /// Vision uses a unit square with its origin at the bottom left of the
    /// image it saw. All viewer and export coordinates use the oriented page.
    static func pageBounds(visionBounds: CGRect, crop: CGRect, size: CGSize) -> CGRect {
        CGRect(x: (crop.minX + visionBounds.minX * crop.width) / size.width,
               y: (crop.minY + (1 - visionBounds.maxY) * crop.height) / size.height,
               width: visionBounds.width * crop.width / size.width,
               height: visionBounds.height * crop.height / size.height)
            .intersection(CGRect(x: 0, y: 0, width: 1, height: 1))
    }

    static func combineLines(_ lines: [LocalMangaText], language: String, imageSize: CGSize) -> [LocalMangaText] {
        // Join nearby, overlapping lines of one bubble before translating.
        // Work in pixel space so a tall page doesn't skew the line geometry.
        let vertical: (LocalMangaText) -> Bool = {
            let bounds = LocalMangaDrawing.scaled($0.bounds, to: imageSize)
            return bounds.height > bounds.width * 1.3
        }
        let horizontal = lines.filter { !vertical($0) }.sorted { $0.bounds.minY < $1.bounds.minY }
        let columns = lines.filter(vertical).sorted { $0.bounds.midX > $1.bounds.midX }
        let noSpaces = ["ja", "zh"].contains(language.split(separator: "-").first.map(String.init))
        var result: [LocalMangaText] = []
        for (group, isVertical) in [(horizontal, false), (columns, true)] {
            var blocks: [(text: LocalMangaText, last: CGRect)] = []
            for line in group {
                let box = LocalMangaDrawing.scaled(line.bounds, to: imageSize)
                let match = blocks.indices.reversed().first { index in
                    let last = blocks[index].last
                    let thickness = isVertical ? min(box.width, last.width) : min(box.height, last.height)
                    let gap = isVertical ? last.minX - box.maxX : box.minY - last.maxY
                    let overlap = isVertical
                        ? min(box.maxY, last.maxY) - max(box.minY, last.minY)
                        : min(box.maxX, last.maxX) - max(box.minX, last.minX)
                    let length = isVertical ? min(box.height, last.height) : min(box.width, last.width)
                    return gap >= -0.3 * thickness && gap <= 0.8 * thickness && overlap >= 0.65 * length
                }
                if let match {
                    let prior = blocks[match].text
                    let text = prior.text + (noSpaces ? "" : " ") + line.text
                    blocks[match] = (LocalMangaText(bounds: prior.bounds.union(line.bounds), text: text), box)
                } else {
                    blocks.append((line, box))
                }
            }
            result.append(contentsOf: blocks.map(\.text))
        }
        return result
    }

    func export(_ file: LocalMangaFile, text: [LocalMangaText]) throws -> URL {
        let image = try decode(file, maxPixels: 12_000_000, maxDimension: 12_000)
        let size = CGSize(width: image.width, height: image.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { _ in
            UIImage(cgImage: image).draw(in: CGRect(origin: .zero, size: size))
            LocalMangaDrawing.draw(text, size: size)
        }
        let url = URL.temporaryDirectory.appending(path: "shaft-manga-export-\(UUID()).png")
        try data.write(to: url, options: .atomic)
        return url
    }

    static func exportName(source: String, index: Int, pageCount: Int) -> String {
        let base = (source as NSString).deletingPathExtension
        let stem = base.isEmpty ? "image" : String(base.prefix(120))
        let page = pageCount > 1 ? "_p\(index + 1)" : ""
        return "\(stem)\(page)_translated.png"
    }

    private func decode(_ file: LocalMangaFile, maxPixels: Double, maxDimension: Int) throws -> CGImage {
        let options = [kCGImageSourceShouldCache: false] as CFDictionary
        guard let source = CGImageSourceCreateWithURL(file.url as CFURL, options),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let width = props[kCGImagePropertyPixelWidth] as? Int,
              let height = props[kCGImagePropertyPixelHeight] as? Int, width > 0, height > 0 else {
            throw LocalMangaImageError.unreadable
        }
        let factor = min(1, sqrt(maxPixels / (Double(width) * Double(height))))
        let longestSide = max(1, Int((Double(max(width, height)) * factor).rounded(.down)))
        guard let image = CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(longestSide, maxDimension),
            kCGImageSourceShouldCacheImmediately: true
        ] as CFDictionary) else { throw LocalMangaImageError.unreadable }
        return image
    }
}

/// Both the zoomed viewer and the exported PNG use this layout.
enum LocalMangaDrawing {
    static func scaled(_ rect: CGRect, to size: CGSize) -> CGRect {
        CGRect(x: rect.minX * size.width, y: rect.minY * size.height,
               width: rect.width * size.width, height: rect.height * size.height)
    }

    static func draw(_ blocks: [LocalMangaText], size: CGSize) {
        let image = CGRect(origin: .zero, size: size)
        let unit = min(size.width, size.height)
        let paragraph = NSMutableParagraphStyle()
        paragraph.alignment = .center
        paragraph.lineBreakMode = .byWordWrapping
        let boxes = blocks.map { scaled($0.bounds, to: size) }
        for (index, block) in blocks.enumerated() {
            let original = boxes[index]
            let padding = max(2, min(unit * 0.009, min(original.width, original.height) * 0.16))
            var area = original.insetBy(dx: -padding, dy: -padding).intersection(image)
            if original.height > original.width * 2 {
                // A narrow Japanese column needs room for horizontal translations.
                let width = max(area.width, min(unit * 0.21, original.height))
                let expanded = area.insetBy(dx: (area.width - width) / 2, dy: 0).intersection(image)
                if !boxes.indices.contains(where: { $0 != index && boxes[$0].intersects(expanded) }) {
                    area = expanded
                }
            }
            let textArea = area.insetBy(dx: padding / 2, dy: padding / 2)
            guard textArea.width > 1, textArea.height > 1 else { continue }
            let options: NSStringDrawingOptions = [.usesLineFragmentOrigin, .usesFontLeading]
            var lower = max(2, unit * 0.006)
            var upper = max(lower, min(unit * 0.065, textArea.height))
            func attributed(_ fontSize: CGFloat) -> NSAttributedString {
                NSAttributedString(string: block.text, attributes: [
                    .font: UIFont.systemFont(ofSize: fontSize, weight: .medium),
                    .foregroundColor: UIColor.black,
                    .paragraphStyle: paragraph
                ])
            }
            for _ in 0..<9 {
                let candidate = (upper + lower) / 2
                let measured = attributed(candidate).boundingRect(
                    with: CGSize(width: textArea.width, height: .greatestFiniteMagnitude), options: options, context: nil)
                if measured.height > textArea.height { upper = candidate } else { lower = candidate }
            }
            let text = attributed(lower)
            let measured = text.boundingRect(
                with: CGSize(width: textArea.width, height: .greatestFiniteMagnitude), options: options, context: nil)
            UIColor.white.setFill()
            UIBezierPath(roundedRect: area, cornerRadius: padding * 0.7).fill()
            let baseline = textArea.minY + max(0, (textArea.height - measured.height) / 2)
            text.draw(with: CGRect(x: textArea.minX, y: baseline, width: textArea.width, height: textArea.maxY - baseline),
                      options: options, context: nil)
        }
    }
}
