import PhotosUI
import SwiftUI

struct ArtlistCoverCropSource: Identifiable {
    let id = UUID()
    var local: UIImage?
    var remote: IllustPageURLs?
}

struct ArtlistCoverWorkPicker: View {
    let list: Artlist
    let uid: Int64
    let restriction: Int
    var initialWork: Illust? = nil
    let choice: (IllustPageURLs) -> Void
    @Environment(OnboardingStore.self) private var language
    @Environment(\.dismiss) private var dismiss
    @State private var works: [Illust] = []
    @State private var next: String?
    @State private var loading = false
    @State private var loaded = false
    @State private var failed = false
    @State private var selected: Illust?
    @State private var openedInitialWork = false
    private var copy: ArtlistCopy { .init(tag: language.activeTag) }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 12) {
                    PlazaText(value: copy.format("artlist_cover_pick_work_subtitle_count", String(list.workCount)),
                              size: 13, color: Theme.v3Text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !works.isEmpty {
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                            ForEach(works) { work in
                                Button {
                                    if (work.pageCount ?? 1) > 1, IllustPages.pages(for: work).count > 1 { selected = work }
                                    else if let page = IllustPages.pages(for: work).first { choice(page); dismiss() }
                                } label: {
                                    tile(URL(string: work.imageUrls?.squareMedium ?? work.imageUrls?.medium ?? ""),
                                         badge: (work.pageCount ?? 1) > 1 ? String(work.pageCount ?? 1) : nil)
                                }
                                .accessibilityLabel(work.title ?? String(work.id))
                                .buttonStyle(PlazaPressStyle())
                            }
                        }
                    }
                    if failed {
                        Button(copy.text("artlist_cover_pick_load_more_retry")) { Task { await fetch() } }
                            .buttonStyle(ArtlistDockButtonStyle())
                    } else if loading || !loaded || next != nil {
                        ProgressView().padding()
                    } else if works.isEmpty {
                        PlazaStateView(text: copy.text("artlist_cover_pick_work_empty"))
                    }
                    if let next, !failed {
                        Color.clear.frame(height: 1).task(id: next) { await fetch() }
                    }
                }.frame(maxWidth: 720).padding(16).frame(maxWidth: .infinity)
            }
            .background(Theme.v3Bg)
            .navigationTitle(copy.text("artlist_cover_pick_work_title")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(language.t(.actionCancel)) { dismiss() } }
            }
            .navigationDestination(item: $selected) { work in
                let pages = IllustPages.pages(for: work)
                ScrollView {
                    VStack(spacing: 12) {
                        PlazaText(value: copy.format("artlist_cover_pick_page_subtitle", String(pages.count)),
                                  size: 13, color: Theme.v3Text2)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 5), count: 3), spacing: 5) {
                            ForEach(Array(pages.enumerated()), id: \.offset) { index, page in
                                Button { choice(page); dismiss() } label: {
                                    tile(page.large ?? page.original, badge: String(index + 1))
                                }
                                .buttonStyle(PlazaPressStyle())
                                .accessibilityLabel(copy.format("artlist_cover_pick_page_badge_desc", String(index + 1), String(pages.count)))
                            }
                        }
                    }.frame(maxWidth: 720).padding(16).frame(maxWidth: .infinity)
                }
                .background(Theme.v3Bg).navigationTitle(copy.text("artlist_cover_pick_page_title"))
                .navigationBarTitleDisplayMode(.inline)
            }
            .task {
                if !openedInitialWork, let initialWork {
                    openedInitialWork = true
                    selected = initialWork
                }
                if !loaded { await fetch() }
            }
        }
    }

    private func tile(_ url: URL?, badge: String?) -> some View {
        PixivAsyncImage(url: url, showsProgress: false, placeholder: Theme.v3Surface2)
            .aspectRatio(1, contentMode: .fit)
            .clipShape(.rect(cornerRadius: 10))
            .overlay(alignment: .topTrailing) {
                if let badge {
                    PlazaText(value: badge, size: 11, weight: 700, color: .white)
                        .padding(.horizontal, 6).padding(.vertical, 3)
                        .background(.black.opacity(0.65), in: Capsule()).padding(5)
                }
            }
    }

    private func fetch() async {
        guard !loading, !loaded || next != nil else { return }
        loading = true
        failed = false
        let cursor = next
        defer { loading = false }
        do {
            let page = try await ArtlistAPI().works(uid: uid, id: list.id, restriction: restriction, cursor: cursor)
            try Task.checkCancellation()
            var known = Set(works.map(\.id))
            works += MuteStore.shared.filter(page.illusts, hideAI: false).filter {
                !MuteStore.shared.isIllustMuted($0.id) && known.insert($0.id).inserted
            }
            next = page.nextUrl.flatMap { $0 != cursor && ArtlistAPI.worksQuery($0, id: list.id) != nil ? $0 : nil }
            loaded = true
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }
}

struct ArtlistCoverCropEditor: View {
    let source: ArtlistCoverCropSource
    let finish: (UIImage) -> Void
    @Environment(OnboardingStore.self) private var language
    @Environment(\.dismiss) private var dismiss
    @State private var loaded: UIImage?
    @State private var failed = false
    @State private var confirmedZoom = 1.0
    @State private var confirmedOffset: CGSize = .zero
    @GestureState private var magnification: CGFloat = 1
    @GestureState private var drag: CGSize = .zero

    private var copy: ArtlistCopy { .init(tag: language.activeTag) }
    private var image: UIImage? { source.local ?? loaded }
    private var zoom: CGFloat { min(6, max(1, confirmedZoom * magnification)) }

    var body: some View {
        NavigationStack {
            GeometryReader { geometry in
                let side = max(1, min(geometry.size.width - 32, geometry.size.height - 105, 520))
                VStack(spacing: 14) {
                    PlazaText(value: copy.text("artlist_cover_crop_hint"), size: 13, color: Theme.v3Text2)
                        .multilineTextAlignment(.center)
                    if let image {
                        crop(image, side: side)
                        HStack(spacing: 8) {
                            Button(copy.text("artlist_cover_crop_reset")) { reset() }
                                .buttonStyle(ArtlistDockButtonStyle())
                            Button(copy.text("artlist_cover_crop_confirm")) {
                                if let result = render(image, side: side) { finish(result); dismiss() }
                                else { failed = true }
                            }.buttonStyle(ArtlistDockButtonStyle(primary: true))
                        }
                    } else if failed {
                        InlineError(message: copy.text("artlist_cover_crop_remote_failed")) { Task { await load() } }
                    } else {
                        ProgressView(copy.text("artlist_cover_crop_loading")).padding(30)
                    }
                }
                .padding(.horizontal, 16).frame(maxWidth: .infinity, maxHeight: .infinity)
            }
            .background(Theme.v3Bg)
            .navigationTitle(copy.text("artlist_cover_crop_title")).navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button(language.t(.actionCancel)) { dismiss() } }
            }
            .task { await load() }
            .alert(copy.text("artlist_cover_crop_failed"), isPresented: Binding(get: { failed && image != nil }, set: { if !$0 { failed = false } })) {}
        }
    }

    private func crop(_ image: UIImage, side: CGFloat) -> some View {
        let size = dimensions(image, side: side, zoom: zoom)
        let translation = offset(for: size, side: side)
        return Color.black
            .overlay {
                Image(uiImage: image).resizable().frame(width: size.width, height: size.height)
                    .offset(translation)
            }
            .frame(width: side, height: side)
            .clipped()
            .overlay {
                Path { path in
                    for step in [1.0 / 3, 2.0 / 3] {
                        path.move(to: CGPoint(x: side * step, y: 0))
                        path.addLine(to: CGPoint(x: side * step, y: side))
                        path.move(to: CGPoint(x: 0, y: side * step))
                        path.addLine(to: CGPoint(x: side, y: side * step))
                    }
                }.stroke(.white.opacity(0.55), lineWidth: 0.5)
            }
            .overlay { Rectangle().strokeBorder(.white.opacity(0.85), lineWidth: 1) }
            .contentShape(Rectangle())
            .gesture(DragGesture().updating($drag) { value, state, _ in state = value.translation }
                .onEnded { value in
                    confirmedOffset = clamped(CGSize(width: confirmedOffset.width + value.translation.width,
                                                    height: confirmedOffset.height + value.translation.height),
                                              image: dimensions(image, side: side, zoom: zoom), side: side)
                })
            .simultaneousGesture(MagnifyGesture().updating($magnification) { value, state, _ in state = value.magnification }
                .onEnded { value in
                    confirmedZoom = min(6, max(1, confirmedZoom * value.magnification))
                    confirmedOffset = clamped(confirmedOffset, image: dimensions(image, side: side, zoom: confirmedZoom), side: side)
                })
            .accessibilityLabel(copy.text("artlist_cover_crop_title"))
            .accessibilityAdjustableAction { direction in
                let delta = direction == .increment ? 0.25 : -0.25
                confirmedZoom = min(6, max(1, confirmedZoom + delta))
                confirmedOffset = clamped(confirmedOffset, image: dimensions(image, side: side, zoom: confirmedZoom), side: side)
            }
    }

    private func dimensions(_ image: UIImage, side: CGFloat, zoom: CGFloat) -> CGSize {
        let scale = side / min(image.size.width, image.size.height) * zoom
        return CGSize(width: image.size.width * scale, height: image.size.height * scale)
    }

    private func offset(for size: CGSize, side: CGFloat) -> CGSize {
        clamped(CGSize(width: confirmedOffset.width + drag.width, height: confirmedOffset.height + drag.height), image: size, side: side)
    }

    private func clamped(_ offset: CGSize, image: CGSize, side: CGFloat) -> CGSize {
        let x = max(0, (image.width - side) / 2), y = max(0, (image.height - side) / 2)
        return CGSize(width: min(x, max(-x, offset.width)), height: min(y, max(-y, offset.height)))
    }

    private func reset() {
        confirmedZoom = 1
        confirmedOffset = .zero
    }

    private func load() async {
        guard image == nil, let page = source.remote else { return }
        failed = false
        let urls = [page.original, page.large].compactMap { $0 }
        for url in urls {
            if let data = await PixivImageCache.shared.loadData(url),
               let image = await PixivImageCache.decodeThumbnail(data, longEdgeCap: 3072), !Task.isCancelled {
                loaded = image
                return
            }
            if Task.isCancelled { return }
        }
        failed = true
    }

    private func render(_ image: UIImage, side: CGFloat) -> UIImage? {
        guard image.size.width > 0, image.size.height > 0 else { return nil }
        let pixels = max(1, min(1080, floor(min(image.size.width, image.size.height) / zoom)))
        let output = CGSize(width: pixels, height: pixels)
        let size = dimensions(image, side: pixels, zoom: zoom)
        let imageOffset = offset(for: dimensions(image, side: side, zoom: zoom), side: side)
        let scale = pixels / side
        let rect = CGRect(x: (pixels - size.width) / 2 + imageOffset.width * scale,
                          y: (pixels - size.height) / 2 + imageOffset.height * scale, width: size.width, height: size.height)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: output, format: format).image { context in
            UIColor.white.setFill()
            context.fill(CGRect(origin: .zero, size: output))
            image.draw(in: rect)
        }
    }
}

enum ArtlistCoverUpload {
    static func upload(_ image: UIImage, uid: Int64, progress: @escaping @Sendable (Double) -> Void) async throws -> String {
        guard let data = image.jpegData(compressionQuality: 0.92), let pixels = image.cgImage?.width,
              image.cgImage?.height == pixels else { throw ArtlistFailure(message: .artlistInvalidError) }
        let directory = FileManager.default.temporaryDirectory.appendingPathComponent("artlist-cover-\(UUID())", isDirectory: true)
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: directory) }
        let file = "cover.jpg"
        try data.write(to: directory.appendingPathComponent(file), options: .atomic)
        let attachment = PlazaAttachment(id: UUID(), fileName: file, contentType: "image/jpeg",
                                         size: data.count, width: pixels, height: pixels)
        let media = try await PlazaMediaUploader().upload(attachment, directory: directory, uid: uid, scene: "artlist_cover",
                                                         saveTicket: { _ in }, progress: progress)
        return media.mediaId
    }
}

struct ArtlistEditor: View {
    let list: Artlist?
    let saved: (Artlist) -> Void
    let initialCoverWork: Illust?
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var l10n
    @State private var name: String
    @State private var description: String
    @State private var busy = false
    @State private var error: LocalizedKey?
    @State private var requestID = UUID()
    @State private var saveTask: Task<Void, Never>?
    @State private var uid = BookmarkMirrorService.loggedInUid()
    @State private var cover: UIImage?
    @State private var cleared = false
    @State private var uploadedCover: String?
    @State private var uploadProgress: Double?
    @State private var chooseSource = false
    @State private var showWorks = false
    @State private var coverPickerWork: Illust?
    @State private var showPhotos = false
    @State private var photo: PhotosPickerItem?
    @State private var crop: ArtlistCoverCropSource?
    @State private var pendingCrop: ArtlistCoverCropSource?
    @State private var coverError: String?
    @State private var loadedInitial = false
    private var copy: ArtlistCopy { .init(tag: l10n.activeTag) }

    init(list: Artlist?, initialCoverWork: Illust? = nil, saved: @escaping (Artlist) -> Void) {
        self.list = list
        self.saved = saved
        self.initialCoverWork = initialCoverWork
        _name = State(initialValue: list?.name ?? "")
        _description = State(initialValue: list?.description ?? "")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 14) {
                    Text(l10n.t(.artlistPublicHint)).font(.subheadline).foregroundStyle(Theme.v3Text2)
                    field(.artlistName, hint: .artlistNameHint, value: $name, lines: 1...1)
                    field(.artlistDescription, hint: .artlistDescriptionHint, value: $description, lines: 5...10)
                    coverControls
                    if let coverError { Text(coverError).font(.subheadline).foregroundStyle(Theme.v3Danger) }
                    if let error { Text(l10n.t(error)).font(.subheadline).foregroundStyle(Theme.v3Danger) }
                    Button(l10n.t(busy ? .artlistSaving : .artlistSaveChanges), action: save)
                        .buttonStyle(ArtlistActionStyle(primary: true))
                        .disabled(busy)
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(20)
                .frame(maxWidth: .infinity)
            }
            .background(Theme.v3Bg)
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle(l10n.t(list == nil ? .artlistCreate : .artlistEdit))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.t(.actionCancel)) { dismiss() }
                }
            }
        }
        .interactiveDismissDisabled(busy)
        .onDisappear { saveTask?.cancel() }
        .confirmationDialog(copy.text("artlist_cover_source_title"), isPresented: $chooseSource, titleVisibility: .visible) {
            if let list, list.workCount > 0 {
                Button(copy.text("artlist_cover_source_works_title")) { showWorks = true }
            }
            Button(copy.text("artlist_cover_source_gallery_title")) { showPhotos = true }
            if cover != nil || (list?.coverMediaId != nil && !cleared) {
                Button(copy.text("artlist_cover_restore_default"), role: .destructive) {
                    cover = nil
                    uploadedCover = nil
                    cleared = true
                    coverError = nil
                }
            }
        }
        .photosPicker(isPresented: $showPhotos, selection: $photo, matching: .images)
        .task(id: photo) {
            guard let photo else { return }
            do {
                guard let file = try await photo.loadTransferable(type: PlazaImportedFile.self) else {
                    throw ArtlistFailure(message: .artlistInvalidError)
                }
                defer { try? FileManager.default.removeItem(at: file.url) }
                let size = try file.url.resourceValues(forKeys: [.fileSizeKey]).fileSize ?? 0
                guard size > 0, size <= PlazaPhotoFiles.maxBytes else {
                    coverError = copy.text("artlist_cover_too_large")
                    return
                }
                let data = try Data(contentsOf: file.url, options: .mappedIfSafe)
                guard let image = await PixivImageCache.decodeThumbnail(data, longEdgeCap: 3072) else {
                    throw ArtlistFailure(message: .artlistInvalidError)
                }
                try Task.checkCancellation()
                crop = ArtlistCoverCropSource(local: image)
            } catch {
                if !Task.isCancelled { coverError = copy.text("artlist_cover_invalid") }
            }
        }
        .sheet(isPresented: $showWorks, onDismiss: {
            if let pendingCrop { crop = pendingCrop; self.pendingCrop = nil }
            coverPickerWork = nil
        }) {
            if let list {
                ArtlistCoverWorkPicker(list: list, uid: uid, restriction: MuteStore.shared.hideR18 ? 0 : 2,
                                       initialWork: coverPickerWork) { page in
                    pendingCrop = ArtlistCoverCropSource(remote: page)
                }
            }
        }
        .sheet(item: $crop) { source in
            ArtlistCoverCropEditor(source: source) { image in
                cover = image
                coverError = nil
                uploadedCover = nil
                cleared = false
            }
        }
        .task {
            if !loadedInitial, let initialCoverWork, let page = IllustPages.pages(for: initialCoverWork).first {
                loadedInitial = true
                if IllustPages.pages(for: initialCoverWork).count > 1 {
                    coverPickerWork = initialCoverWork
                    showWorks = true
                } else {
                    crop = ArtlistCoverCropSource(remote: page)
                }
            }
        }
    }

    private var coverControls: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(copy.text("artlist_cover")).font(.headline)
            HStack(spacing: 12) {
                ZStack {
                    Theme.v3Surface2
                    if let cover { Image(uiImage: cover).resizable().scaledToFill() }
                    else if !cleared, let url = list.flatMap(artlistCoverURL) {
                        PixivAsyncImage(url: url, showsProgress: false, placeholder: Theme.v3Surface2)
                    } else if let work = list?.cover, let url = work.imageUrls?.medium.flatMap(URL.init(string:)),
                              !MuteStore.shared.isIllustMuted(work.id), !MuteStore.shared.filter([work], hideAI: false).isEmpty {
                        PixivAsyncImage(url: url, showsProgress: false, placeholder: Theme.v3Surface2)
                    } else {
                        Image(systemName: "photo.on.rectangle.angled").font(.title2).foregroundStyle(ArtlistPalette.accent)
                    }
                }
                .frame(width: 72, height: 72).clipShape(.rect(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 5) {
                    PlazaText(value: cover != nil || (!cleared && list?.coverMediaId != nil)
                              ? copy.text("artlist_cover_custom_hint") : copy.text("artlist_cover_default_hint"),
                              size: 13, color: Theme.v3Text2)
                    Button(copy.text(cover != nil || (!cleared && list?.coverMediaId != nil) ? "artlist_cover_change" : "artlist_cover_choose")) {
                        photo = nil
                        chooseSource = true
                    }.buttonStyle(ArtlistDockButtonStyle()).disabled(busy)
                }
            }.padding(12).frame(maxWidth: .infinity, alignment: .leading)
                .background(ArtlistPalette.card, in: .rect(cornerRadius: 18))
            if let uploadProgress {
                ProgressView(value: uploadProgress) {
                    Text(copy.format("artlist_cover_uploading", String(Int(uploadProgress * 100))))
                }.tint(ArtlistPalette.primary)
            }
        }.padding(.top, 12)
    }

    private func field(_ label: LocalizedKey, hint: LocalizedKey, value: Binding<String>, lines: ClosedRange<Int>) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            Text(l10n.t(label)).font(.headline)
            TextField(l10n.t(hint), text: value, axis: lines.upperBound > 1 ? .vertical : .horizontal)
                .lineLimit(lines)
                .font(.body)
                .accessibilityLabel(l10n.t(label))
                .padding(16)
                .frame(minHeight: 56)
                .background(Theme.v3Surface1, in: .rect(cornerRadius: 16))
                .disabled(busy)
        }
        .padding(.top, 12)
    }

    private func save() {
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        let about = description.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !busy else { return }
        guard (1...60).contains(trimmed.unicodeScalars.count) else { error = .artlistNameRequired; return }
        guard about.unicodeScalars.count <= 1000 else { error = .artlistDescriptionLimit; return }
        busy = true
        error = nil
        let restriction = MuteStore.shared.hideR18 ? 0 : 2
        saveTask = Task {
            defer { busy = false; saveTask = nil }
            do {
                let api = ArtlistAPI()
                var media = uploadedCover
                if let cover, media == nil {
                    uploadProgress = 0
                    do {
                        media = try await ArtlistCoverUpload.upload(cover, uid: uid) { value in
                            Task { @MainActor in if uploadProgress != nil { uploadProgress = value } }
                        }
                        uploadedCover = media
                        uploadProgress = nil
                    } catch {
                        uploadProgress = nil
                        if !Task.isCancelled { coverError = copy.text("artlist_cover_upload_failed") }
                        return
                    }
                }
                let updated: Artlist
                if let list {
                    updated = try await api.edit(uid: uid, id: list.id, restriction: restriction, name: trimmed, description: about, coverMediaID: media, clearCover: cleared ? true : nil)
                } else {
                    let owner = KeychainTokenStore.shared.load()?.user?.name ?? ""
                    updated = try await api.create(uid: uid, name: trimmed, description: about, owner: owner, requestID: requestID, coverMediaID: media)
                }
                ArtlistChanges.shared.revision += 1
                dismiss()
                saved(updated)
            } catch {
                if !Task.isCancelled { self.error = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
            }
        }
    }
}
