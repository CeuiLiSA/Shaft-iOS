import ImageIO
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

enum ImageEnhanceModel: CaseIterable, Identifiable, Sendable {
    case esrgan, cugan
    var id: Self { self }
    var name: String { self == .esrgan ? "Real-ESRGAN" : "Real-CUGAN" }
    var folder: String { self == .esrgan ? "Real-ESRGANv3-anime" : "Real-CUGAN-pro" }
    var nameOnDisk: String { self == .esrgan ? "x2" : "up2x-no-denoise" }
    var limit: Double { self == .esrgan ? 2_000_000 : 360_000 }
}

final class ImageEnhanceExport: Identifiable, Sendable {
    let url: URL

    init(url: URL) { self.url = url }

    deinit { try? FileManager.default.removeItem(at: url.deletingLastPathComponent()) }
}

actor ImageEnhanceWorker {
    static let shared = ImageEnhanceWorker()

    func preview(_ file: LocalMangaFile, maximum: Int) throws -> CGImage {
        guard let source = CGImageSourceCreateWithURL(file.url as CFURL, nil),
              let image = CGImageSourceCreateThumbnailAtIndex(source, 0, options(maximum) as CFDictionary)
        else { throw CocoaError(.fileReadCorruptFile) }
        return image
    }

    func enhance(_ file: LocalMangaFile, model: ImageEnhanceModel,
                 progress: @escaping @Sendable (Double) -> Void) throws -> CGImage {
        guard let size = ArtworkSnapshotStore.dimensions(at: file.url),
              let param = Bundle.main.url(forResource: model.nameOnDisk, withExtension: "param", subdirectory: model.folder),
              let bin = Bundle.main.url(forResource: model.nameOnDisk, withExtension: "bin", subdirectory: model.folder)
        else { throw CocoaError(.fileReadCorruptFile) }
        let pixels = Double(size.width) * Double(size.height)
        let ratio = min(1, sqrt(model.limit / pixels))
        let longest = max(1, Int(Double(max(size.width, size.height)) * ratio))
        let input = try preview(file, maximum: longest)
        return try enhance(input, model: model, parameters: param, weights: bin, progress: progress)
    }

    func enhance(_ image: CGImage, model: ImageEnhanceModel, parameters: URL, weights: URL,
                 progress: @escaping @Sendable (Double) -> Void) throws -> CGImage {
        let result = ShaftImageEnhancer.enhanceImage(image, parameters: parameters.path, weights: weights.path,
                                                     cugan: model == .cugan) { value in
            progress(value)
            return !Task.isCancelled
        }
        try Task.checkCancellation()
        guard let result else { throw CocoaError(.fileReadCorruptFile) }
        return result
    }

    private func options(_ maximum: Int) -> [CFString: Any] {
        [kCGImageSourceCreateThumbnailFromImageAlways: true,
         kCGImageSourceCreateThumbnailWithTransform: true,
         kCGImageSourceThumbnailMaxPixelSize: maximum,
         kCGImageSourceShouldCacheImmediately: true]
    }

    func write(_ image: CGImage, name: String) throws -> ImageEnhanceExport {
        let folder = URL.temporaryDirectory.appending(path: "shaft-enhance-\(UUID())", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: false)
        let file = folder.appending(path: name)
        do {
            guard let writer = CGImageDestinationCreateWithURL(file as CFURL, UTType.png.identifier as CFString, 1, nil)
            else { throw CocoaError(.fileWriteUnknown) }
            CGImageDestinationAddImage(writer, image, nil)
            guard CGImageDestinationFinalize(writer) else { throw CocoaError(.fileWriteUnknown) }
            return ImageEnhanceExport(url: file)
        } catch {
            try? FileManager.default.removeItem(at: folder)
            throw error
        }
    }
}

struct ImageEnhanceView: View {
    private struct ImportRequest {
        let id = UUID()
        let source: Source
        enum Source {
            case photo(PhotosPickerItem), document(URL)
        }
    }

    @Environment(OnboardingStore.self) private var l10n
    @State private var chosen: PhotosPickerItem?
    @State private var importing: ImportRequest?
    @State private var allowsFiles = false
    @State private var source: LocalMangaFile?
    @State private var preview: CGImage?
    @State private var result: CGImage?
    @State private var showOriginal = false
    @State private var model: ImageEnhanceModel = .esrgan
    @State private var request: UUID?
    @State private var progress = 0.0
    @State private var exporting = false
    @State private var export: ImageEnhanceExport?
    @State private var sharedExport: ImageEnhanceExport?
    @State private var feedback: LocalizedKey?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let image = showOriginal ? preview : result ?? preview {
                    Image(decorative: image, scale: 1)
                        .resizable().scaledToFit()
                        .frame(maxWidth: .infinity, maxHeight: 460)
                        .background(Theme.v3Surface2)
                        .clipShape(.rect(cornerRadius: 18))
                }
                HStack {
                    PhotosPicker(selection: $chosen, matching: .images, preferredItemEncoding: .current) {
                        Label(l10n.t(.localMangaChoosePhotos), systemImage: "photo")
                    }
                    Button(l10n.t(.localMangaChooseFiles)) { allowsFiles = true }
                }
                .buttonStyle(.bordered)
                .disabled(request != nil)
                Picker(l10n.t(.stUpscaleModel), selection: $model) {
                    ForEach(ImageEnhanceModel.allCases) { Text($0.name).tag($0) }
                }
                .pickerStyle(.segmented)
                .disabled(request != nil || importing != nil)
                if importing != nil {
                    ProgressView(l10n.t(.localMangaLoading))
                } else if request != nil {
                    ProgressView(value: progress)
                    Button(l10n.t(.actionCancel)) { request = nil }
                } else if preview != nil {
                    Button(l10n.t(.drawerEnhanceRun)) {
                        progress = 0
                        request = UUID()
                        feedback = nil
                    }
                    .buttonStyle(.borderedProminent)
                    .controlSize(.large)
                }
                if result != nil {
                    Button(l10n.t(showOriginal ? .drawerEnhanceResult : .localMangaShowOriginal)) { showOriginal.toggle() }
                    HStack {
                        Button(l10n.t(.localMangaSave)) { savePhoto() }
                            .disabled(exporting)
                        if let export {
                            Button(l10n.t(.actionShare), systemImage: "square.and.arrow.up") {
                                sharedExport = export
                            }
                        }
                    }
                    .buttonStyle(.bordered)
                }
                if let feedback { Text(l10n.t(feedback)).foregroundStyle(Theme.v3Text2) }
            }
            .frame(maxWidth: 680)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.v3Bg)
        .navigationTitle(l10n.t(.drawerUpscale))
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: model) { _, _ in result = nil; export = nil }
        .onChange(of: chosen) { _, chosen in
            guard let chosen else { return }
            importing = ImportRequest(source: .photo(chosen))
        }
        .task(id: importing?.id) {
            if let importing { await load(importing) }
        }
        .fileImporter(isPresented: $allowsFiles, allowedContentTypes: [.image]) { selection in
            switch selection {
            case .success(let url): importing = ImportRequest(source: .document(url))
            case .failure: feedback = .imageFilterLoadFailed
            }
        }
        .sheet(item: $sharedExport) { V3ShareSheet(items: [$0.url]) }
        .task(id: request) {
            if let request, let source { await enhance(source, request: request) }
        }
    }

    private func load(_ request: ImportRequest) async {
        defer { if importing?.id == request.id { importing = nil } }
        do {
            let file: LocalMangaFile
            switch request.source {
            case .photo(let item):
                guard let photo = try await item.loadTransferable(type: LocalMangaFile.self) else {
                    throw CocoaError(.fileReadCorruptFile)
                }
                file = photo
            case .document(let url):
                file = try await LocalMangaImageWorker.shared.importDocument(url)
            }
            let image = try await ImageEnhanceWorker.shared.preview(file, maximum: 1450)
            guard !Task.isCancelled, importing?.id == request.id else { return }
            source = file
            preview = image
            result = nil
            export = nil
            showOriginal = false
            feedback = nil
        } catch {
            if !Task.isCancelled, importing?.id == request.id { feedback = .imageFilterLoadFailed }
        }
    }

    private func enhance(_ file: LocalMangaFile, request: UUID) async {
        let model = model
        do {
            let image = try await ImageEnhanceWorker.shared.enhance(file, model: model) { value in
                Task { @MainActor in if self.request == request { progress = value } }
            }
            try Task.checkCancellation()
            guard self.request == request else { return }
            let stem = (file.name as NSString).deletingPathExtension
            let name = String(decoding: stem.utf8.prefix(180), as: UTF8.self) + "_2x.png"
            let resultFile = try await ImageEnhanceWorker.shared.write(image, name: name)
            guard !Task.isCancelled, self.request == request else { return }
            export = resultFile
            result = image
            showOriginal = false
        } catch {
            if !Task.isCancelled, self.request == request { feedback = .drawerEnhanceFailed }
        }
        if self.request == request { self.request = nil }
    }

    private func savePhoto() {
        guard !exporting, let export else { return }
        exporting = true
        Task {
            defer { exporting = false }
            guard await PhotoLibrarySaver.requestAuthorization() else { feedback = .localMangaPhotosDenied; return }
            do {
                try await PhotoLibrarySaver.save(file: export.url, name: export.url.lastPathComponent)
                feedback = .crMsgSaved
            } catch { feedback = .crMsgOpFailed }
        }
    }
}
