import SwiftUI
import ImageIO
import UniformTypeIdentifiers

struct ArtworkSnapshotLibrary: View {
    @Environment(OnboardingStore.self) private var l10n
    @State private var snapshots: [ArtworkSnapshotSummary]?
    @State private var filter: Filter = .all
    @State private var showImporter = false
    @State private var backfill = SnapshotBackfill.shared
    @State private var showBackfill = false
    @State private var selection: Set<String>?
    @State private var pendingDelete: Set<String>?
    @State private var deleteConfirmed = false
    @State private var activity: LocalizedKey?
    @State private var message: String?
    @State private var share: Export?
    @State private var shareFolder: URL?

    private let store = ArtworkSnapshotStore.shared

    private enum Filter: CaseIterable, Identifiable {
        case all, illustration, manga
        var id: Self { self }
        var title: LocalizedKey {
            switch self {
            case .all: .snapshotAll
            case .illustration: .snapshotIllustrations
            case .manga: .snapshotManga
            }
        }
        func includes(_ item: ArtworkSnapshotSummary) -> Bool {
            switch self {
            case .all: true
            case .illustration: item.manifest.type != "manga"
            case .manga: item.manifest.type == "manga"
            }
        }
    }

    private struct Export: Identifiable {
        let id = UUID()
        let files: [URL]
    }

    private var visible: [ArtworkSnapshotSummary] { snapshots?.filter(filter.includes) ?? [] }

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                if let activity { ProgressView(l10n.t(activity)).padding(12) }
                if let run = backfill.run(for: InteractionStore.shared.ownerUid) {
                    Button { showBackfill = true } label: {
                        HStack {
                            Text(l10n.t(.snapshotBackfill)).font(.montserratBold(14))
                            Spacer()
                            Text("\(run.processed) / \(run.discovered.count)").monospacedDigit()
                        }
                        .frame(minHeight: 44)
                        .padding(.horizontal, 12)
                    }
                    .buttonStyle(.bordered)
                    .padding(.horizontal, 12)
                }
                if let message {
                    Text(message).font(.subheadline).foregroundStyle(Theme.v3Text2)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 16)
                }
                if snapshots == nil && message == nil {
                    ProgressView().padding(24)
                } else if visible.isEmpty && activity == nil && snapshots != nil {
                    ContentUnavailableView {
                        Label(l10n.t(.snapshotTitle), systemImage: "photo.on.rectangle")
                    } description: {
                        Text(l10n.t(.snapshotEmpty))
                    } actions: {
                        Button(l10n.t(.snapshotImport)) { showImporter = true }
                            .buttonStyle(.bordered)
                    }
                } else {
                    WaterfallGrid(items: visible, columns: MuteStore.shared.waterfallColumns, spacing: 8,
                                  estimatedRelativeHeight: { $0.coverAspect + 0.3 },
                                  aspectRatio: { 1 / $0.coverAspect }) { item in
                        if let selection {
                            Button { toggle(item.id) } label: {
                                card(item)
                                    .overlay(alignment: .topTrailing) {
                                        Image(systemName: selection.contains(item.id) ? "checkmark.circle.fill" : "circle")
                                            .font(.title2)
                                            .foregroundStyle(Theme.v3TextAccent)
                                            .padding(6)
                                            .background(.regularMaterial, in: .circle)
                                            .padding(6)
                                            .accessibilityHidden(true)
                                    }
                            }
                            .buttonStyle(.plain)
                            .accessibilityAddTraits(selection.contains(item.id) ? .isSelected : [])
                        } else {
                            NavigationLink(value: AppRoute.artworkSnapshot(item.id)) { card(item) }
                                .buttonStyle(.plain)
                                .contextMenu {
                                    Button(l10n.t(.snapshotExport), systemImage: "square.and.arrow.up") { export([item.id]) }
                                    Button(l10n.t(.snapshotDelete), systemImage: "trash", role: .destructive) {
                                        confirmDelete([item.id])
                                    }
                                }
                                .accessibilityIdentifier("offline-snapshot-card")
                        }
                    }
                    .padding(.horizontal, 8)
                }
            }
            .padding(.vertical, 12)
        }
        .background(Theme.v3Bg)
        .navigationTitle(l10n.t(.snapshotTitle))
        .navigationBarTitleDisplayMode(.inline)
        .nativeScrollBar(.top) {
            Picker(l10n.t(.snapshotTitle), selection: $filter) {
                ForEach(Filter.allCases) { Text(l10n.t($0.title)).tag($0) }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                if selection == nil {
                    Button { showImporter = true } label: {
                        Label(l10n.t(.snapshotImport), systemImage: "square.and.arrow.down")
                    }
                    .accessibilityIdentifier("offline-snapshot-import")
                    Menu {
                        Button(l10n.t(.snapshotBackfill), systemImage: "square.stack") { showBackfill = true }
                            .disabled(InteractionStore.shared.ownerUid <= 0)
                        Button(l10n.t(.snapshotBatchExport), systemImage: "checkmark.circle") { selection = [] }
                            .disabled(visible.isEmpty)
                    } label: {
                        Label(l10n.t(.snapshotBatchExport), systemImage: "ellipsis.circle")
                    }
                } else {
                    Button(l10n.t(.actionCancel)) { selection = nil }
                }
            }
        }
        .safeAreaInset(edge: .bottom) {
            if let selection {
                VStack(spacing: 2) {
                    Text(String(format: l10n.t(.snapshotSelected), selection.count))
                        .font(.subheadline).foregroundStyle(Theme.v3Text2)
                    HStack {
                        Button(l10n.t(.snapshotSelectAll)) {
                            self.selection = selection.count == visible.count ? [] : Set(visible.map(\.id))
                        }
                        Spacer(minLength: 8)
                        Button(l10n.t(.snapshotExport), systemImage: "square.and.arrow.up") { export(selection.sorted()) }
                            .labelStyle(.iconOnly).disabled(selection.isEmpty)
                        Button(l10n.t(.snapshotDelete), systemImage: "trash", role: .destructive) {
                            confirmDelete(selection)
                        }
                        .labelStyle(.iconOnly).disabled(selection.isEmpty)
                    }
                    .buttonStyle(.bordered)
                    .controlSize(.large)
                }
                .padding(12)
                .background(.regularMaterial)
            }
        }
        .onChange(of: filter) { _, _ in selection = nil }
        .task { await load() }
        .refreshable { await load() }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.zip, .shaftSnapshot, .data],
                      allowsMultipleSelection: true) { result in
            switch result {
            case let .success(urls): if !urls.isEmpty { importSnapshots(urls) }
            case .failure: message = l10n.t(.snapshotInvalid)
            }
        }
        .sheet(isPresented: $showBackfill, onDismiss: { Task { await load() } }) {
            SnapshotBackfillSheet(owner: InteractionStore.shared.ownerUid)
        }
        .onChange(of: backfill.running) { _, running in
            if !running { Task { await load() } }
        }
        .sheet(item: $share, onDismiss: {
            if let shareFolder { try? FileManager.default.removeItem(at: shareFolder) }
            shareFolder = nil
        }) { export in
            V3ShareSheet(items: export.files)
        }
        .confirmationDialog(
            String(format: l10n.t(.snapshotDeleteConfirm), pendingDelete?.count ?? 0),
            isPresented: $deleteConfirmed, titleVisibility: .visible
        ) {
            Button(l10n.t(.snapshotDelete), role: .destructive) {
                let ids = pendingDelete ?? []
                pendingDelete = nil
                Task {
                    do { try await store.remove(ids); selection = nil; await load() }
                    catch { message = l10n.t(.snapshotDeleteFailed); await load(keepMessage: true) }
                }
            }
        }
    }

    private func card(_ item: ArtworkSnapshotSummary) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            let fixed = IllustListLayout.current == .grid
            SnapshotLocalImage(url: item.cover, size: 840, fill: fixed)
                .aspectRatio(fixed ? 1 : 1 / item.coverAspect, contentMode: .fit)
                .clipped()
                .clipShape(.rect(cornerRadius: 12))
            if IllustListLayout.current != .justified {
                Text(item.manifest.title ?? l10n.t(.snapshotUntitled))
                    .font(.montserratBold(14, relativeTo: .subheadline))
                    .foregroundStyle(Theme.v3Text1)
                    .lineLimit(2)
                Text(item.manifest.authorName ?? item.manifest.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.footnote).foregroundStyle(Theme.v3Text2)
                    .lineLimit(1)
                if item.manifest.automatic == true {
                    Text(l10n.t(.snapshotAutomaticBadge)).font(.caption.weight(.semibold))
                        .foregroundStyle(Theme.v3TextAccent)
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    private func toggle(_ id: String) {
        if selection?.contains(id) == true { selection?.remove(id) } else { selection?.insert(id) }
    }

    private func confirmDelete(_ ids: Set<String>) {
        guard activity == nil, !ids.isEmpty else { return }
        pendingDelete = ids
        deleteConfirmed = true
    }

    private func load(keepMessage: Bool = false) async {
        do {
            snapshots = try await store.list()
            if !keepMessage { message = nil }
        } catch { message = l10n.t(.snapshotInvalid) }
    }

    private func importSnapshots(_ urls: [URL]) {
        guard activity == nil else { return }
        activity = .snapshotImporting
        message = nil
        Task {
            var successful = 0
            for url in urls where (try? await store.importArchive(url)) != nil { successful += 1 }
            await load()
            message = String(format: l10n.t(.snapshotImportResult), successful, urls.count - successful)
            activity = nil
        }
    }

    private func export(_ ids: [String]) {
        guard activity == nil, !ids.isEmpty else { return }
        activity = .snapshotExporting
        message = nil
        Task {
            defer { activity = nil }
            do {
                let files = try await store.export(ids)
                if let first = files.first {
                    shareFolder = first.deletingLastPathComponent()
                    share = Export(files: files)
                    selection = nil
                }
            } catch { message = l10n.t(.snapshotInvalid) }
        }
    }
}

private extension UTType {
    static var shaftSnapshot: UTType {
        UTType(filenameExtension: "shaftsnap", conformingTo: .zip) ?? .zip
    }
}

struct ArtworkSnapshotCreateSheet: View {
    let illustID: Int64
    let account: Int64
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss
    @State private var original = AppSettingsStore.shared.showOriginalPreviewImage
    @State private var comments = false
    @State private var request: UUID?
    @State private var progress: SnapshotProgress = .metadata
    @State private var notice: String?
    @State private var completed = false

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Toggle(l10n.t(.snapshotOriginal), isOn: $original)
                    Toggle(l10n.t(.snapshotIncludeComments), isOn: $comments)
                }
                .disabled(request != nil || completed)

                if request != nil {
                    ProgressView(progressText)
                }
                if let notice {
                    Text(notice).foregroundStyle(Theme.v3Text2)
                }
                Button(l10n.t(completed ? .actionDone : .snapshotStart)) {
                    if completed { dismiss() } else { request = UUID() }
                }
                .font(.montserratBold(15))
                .frame(maxWidth: .infinity, minHeight: 44)
                .disabled(request != nil)
                .accessibilityIdentifier("offline-snapshot-create")
            }
            .navigationTitle(l10n.t(.snapshotCreate))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.t(.actionCancel)) { dismiss() }
                }
            }
            .task(id: request) {
                guard request != nil else { return }
                await create()
            }
        }
    }

    private var progressText: String {
        switch progress {
        case .metadata: l10n.t(.snapshotMetadata)
        case .images(let done, let all): String(format: l10n.t(.snapshotImages), done, all)
        case .animation: l10n.t(.snapshotAnimation)
        case .artist: l10n.t(.snapshotArtist)
        case .comments: l10n.t(.snapshotFetchComments)
        case .writing: l10n.t(.snapshotWriting)
        }
    }

    private func create() async {
        notice = nil
        do {
            _ = try await ArtworkSnapshotStore.shared.create(
                id: illustID, options: .init(original: original, comments: comments), source: .pixiv(account: account)
            ) { progress = $0 }
            completed = true
            notice = l10n.t(.snapshotSaved)
        } catch {
            if !Task.isCancelled { notice = l10n.t(.snapshotInvalid) }
        }
        request = nil
    }
}

struct ArtworkSnapshotDetail: View {
    let id: String
    @Environment(OnboardingStore.self) private var l10n
    @State private var snapshot: ArtworkSnapshot?
    @State private var failure = false
    @State private var page = 0
    @State private var viewer = false
    @State private var saving = false
    @State private var note: LocalizedKey?

    var body: some View {
        Group {
            if let snapshot {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        stage(snapshot)
                        metadata(snapshot)
                    }
                    .frame(maxWidth: 720)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(maxWidth: .infinity)
                }
                .toolbar {
                    ToolbarItem(placement: .topBarTrailing) {
                        if saving { ProgressView() }
                        else {
                            Button(l10n.t(.localMangaSave), systemImage: "square.and.arrow.down") {
                                save(snapshot, index: page)
                            }
                        }
                    }
                }
                .fullScreenCover(isPresented: $viewer) {
                    SnapshotFullScreenViewer(snapshot: snapshot, page: $page)
                }
            } else if failure {
                ContentUnavailableView(l10n.t(.snapshotInvalid), systemImage: "exclamationmark.triangle")
            } else {
                ProgressView()
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.v3Bg)
        .navigationTitle(l10n.t(.snapshotTitle))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            do { snapshot = try await ArtworkSnapshotStore.shared.open(id) }
            catch { failure = true }
        }
        .alert(note.map(l10n.t) ?? "", isPresented: Binding(
            get: { note != nil },
            set: { if !$0 { note = nil } }
        )) { Button(l10n.t(.actionDone)) { note = nil } }
    }

    private func stage(_ snapshot: ArtworkSnapshot) -> some View {
        VStack(spacing: 6) {
            Button { viewer = true } label: {
                Group {
                    if snapshot.frames.isEmpty {
                        SnapshotLocalImage(url: snapshot.pages[page], size: 1900)
                    } else {
                        SnapshotAnimatedImage(frames: snapshot.frames)
                    }
                }
                .frame(maxWidth: .infinity, minHeight: 240, maxHeight: 470)
                .background(Theme.v3Surface2, in: .rect(cornerRadius: 18))
                .clipShape(.rect(cornerRadius: 18))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l10n.t(.snapshotCover))
            SnapshotPageControls(page: $page, count: snapshot.pages.count)
        }
    }

    private func metadata(_ snapshot: ArtworkSnapshot) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(snapshot.artwork.title ?? l10n.t(.snapshotUntitled)).font(.montserratBold(23, relativeTo: .title2))
            HStack(spacing: 10) {
                if let user = snapshot.artwork.user {
                    avatar(user, assets: snapshot.assets)
                    Text(user.name ?? "").font(.montserratBold(14))
                }
                Spacer(minLength: 0)
                Text(snapshot.manifest.date.formatted(date: .abbreviated, time: .omitted))
                    .font(.subheadline).foregroundStyle(Theme.v3Text2)
            }
            if let caption = snapshot.artwork.caption, !caption.isEmpty {
                if let rich = try? AttributedString(markdown: caption, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)) {
                    Text(rich).textSelection(.enabled)
                } else { Text(caption).textSelection(.enabled) }
            }
            let tags = snapshot.artwork.tags?.compactMap(\.name) ?? []
            if !tags.isEmpty {
                Text(tags.map { "#" + $0 }.joined(separator: "  "))
                    .font(.subheadline).foregroundStyle(Theme.v3TextAccent).textSelection(.enabled)
            }
            if let comments = snapshot.comments {
                Divider()
                Text(l10n.t(.snapshotCommentsTitle)).font(.montserratBold(18))
                if snapshot.artwork.isCommentsDisabled {
                    HStack(spacing: 8) {
                        Image(systemName: "bubble.left.and.exclamationmark.bubble.right")
                            .font(.system(size: 15))
                            .foregroundStyle(Theme.v3Text2)
                        Text(Module7Copy(tag: l10n.activeTag)("comments_disabled_by_author"))
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.v3Text2)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.vertical, 12)
                    .padding(.horizontal, 14)
                    .background(Theme.v3CardFill, in: .rect(cornerRadius: 16))
                    .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.v3CardHairline, lineWidth: 1))
                }
                if comments.threads.isEmpty && !snapshot.artwork.isCommentsDisabled {
                    Text(l10n.t(.commentsEmpty)).foregroundStyle(Theme.v3Text2)
                }
                ForEach(comments.threads) { thread in
                    comment(thread.comment, assets: snapshot.assets)
                    ForEach(thread.replies) { reply in
                        comment(reply, assets: snapshot.assets).padding(.leading, 26)
                    }
                }
            } else if snapshot.artwork.isCommentsDisabled {
                Divider()
                Text(l10n.t(.snapshotCommentsTitle)).font(.montserratBold(18))
                HStack(spacing: 8) {
                    Image(systemName: "bubble.left.and.exclamationmark.bubble.right")
                        .font(.system(size: 15))
                        .foregroundStyle(Theme.v3Text2)
                    Text(Module7Copy(tag: l10n.activeTag)("comments_disabled_by_author"))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.v3Text2)
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .padding(.horizontal, 14)
                .background(Theme.v3CardFill, in: .rect(cornerRadius: 16))
                .overlay(RoundedRectangle(cornerRadius: 16).strokeBorder(Theme.v3CardHairline, lineWidth: 1))
            }
        }
        .foregroundStyle(Theme.v3Text1)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private func avatar(_ user: PixivUser, assets: [String: URL]) -> some View {
        let images = user.profileImageUrls
        let file = [images?.px170x170, images?.medium, images?.small, images?.large, images?.original, images?.squareMedium]
            .compactMap { $0 }.lazy.compactMap { assets[$0] }.first
        return SnapshotLocalImage(url: file, size: 96, fill: true)
            .frame(width: 32, height: 32)
            .clipShape(.circle)
            .accessibilityHidden(true)
    }

    private func comment(_ item: CommentItem, assets: [String: URL]) -> some View {
        HStack(alignment: .top, spacing: 8) {
            if let user = item.user { avatar(user, assets: assets) }
            VStack(alignment: .leading, spacing: 4) {
                Text(item.user?.name ?? "").font(.montserratBold(14))
                if let url = item.stamp?.stampUrl, let file = assets[url] {
                    SnapshotLocalImage(url: file, size: 200).frame(width: 60, height: 60)
                } else if let text = item.comment {
                    Text(text).font(.subheadline).textSelection(.enabled)
                }
            }
        }
    }

    private func save(_ snapshot: ArtworkSnapshot, index: Int) {
        guard !saving else { return }
        saving = true
        Task {
            defer { saving = false }
            guard await PhotoLibrarySaver.requestAuthorization() else {
                note = .localMangaPhotosDenied
                return
            }
            do {
                let data = try await Task.detached {
                    if snapshot.frames.isEmpty { return try Data(contentsOf: snapshot.pages[index], options: .mappedIfSafe) }
                    let frames: [UgoiraGIF.Frame] = try snapshot.frames.map {
                        .init(data: try Data(contentsOf: $0.url, options: .mappedIfSafe), delaySeconds: Double($0.delay) / 1000)
                    }
                    return try await UgoiraGIF.encode(frames)
                }.value
                try await PhotoLibrarySaver.save(data: data)
                note = .crMsgSaved
            } catch { note = .crMsgOpFailed }
        }
    }
}

private struct SnapshotFullScreenViewer: View {
    let snapshot: ArtworkSnapshot
    @Binding var page: Int
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").frame(width: 48, height: 48)
                }
                .accessibilityLabel(l10n.t(.actionDone))
                Spacer()
                SnapshotPageControls(page: $page, count: snapshot.pages.count)
            }
            if snapshot.frames.isEmpty {
                TabView(selection: $page) {
                    ForEach(Array(snapshot.pages.enumerated()), id: \.offset) { index, url in
                        Group {
                            if abs(index - page) <= 1 { SnapshotZoomPage(url: url) }
                            else { Color.black }
                        }
                        .tag(index)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
            } else {
                SnapshotAnimatedImage(frames: snapshot.frames)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
            }
        }
        .foregroundStyle(.white)
        .background(.black)
    }
}

private struct SnapshotPageControls: View {
    @Binding var page: Int
    let count: Int
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        if count > 1 {
            HStack(spacing: 4) {
                Button { page -= 1 } label: { Image(systemName: "chevron.backward").frame(width: 44, height: 44) }
                    .disabled(page == 0).accessibilityLabel(l10n.t(.localMangaPrevious))
                Text(String(format: l10n.t(.localMangaPageNumber), page + 1, count))
                    .font(.montserratBold(14)).monospacedDigit().multilineTextAlignment(.center)
                Button { page += 1 } label: { Image(systemName: "chevron.forward").frame(width: 44, height: 44) }
                    .disabled(page >= count - 1).accessibilityLabel(l10n.t(.localMangaNext))
            }
            .buttonStyle(.plain)
        }
    }
}

private struct SnapshotZoomPage: View {
    let url: URL
    @State private var image: TileImageSource?

    var body: some View {
        Group {
            if let image {
                ZoomImageScrollView(source: image, onSingleTap: {})
            } else {
                SnapshotLocalImage(url: url, size: 1200)
            }
        }
        .task(id: url) {
            image = nil
            let loaded = await Task.detached(priority: .userInitiated) {
                (try? Data(contentsOf: url, options: .mappedIfSafe)).flatMap(TileImageSource.init(data:))
            }.value
            guard !Task.isCancelled else { return }
            image = loaded
        }
    }
}

private struct SnapshotLocalImage: View {
    let url: URL?
    let size: Int
    var fill = false
    @State private var image: CGImage?

    var body: some View {
        GeometryReader { geometry in
            Group {
                if let image {
                    Image(decorative: image, scale: 1)
                        .resizable().aspectRatio(contentMode: fill ? .fill : .fit)
                } else {
                    Image(systemName: "photo").foregroundStyle(Theme.v3Text2)
                }
            }
            .frame(width: geometry.size.width, height: geometry.size.height)
            .clipped()
        }
        .background(Theme.v3Surface2)
        .task(id: url) {
            image = nil
            guard let url else { return }
            let result = await Self.read(url, maximum: size)
            if !Task.isCancelled { image = result }
        }
    }

    static func read(_ url: URL, maximum: Int) async -> CGImage? {
        await Task.detached(priority: .utility) {
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else { return nil }
            return CGImageSourceCreateThumbnailAtIndex(source, 0, [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceThumbnailMaxPixelSize: maximum,
                kCGImageSourceShouldCacheImmediately: true,
            ] as CFDictionary)
        }.value
    }
}

private struct SnapshotAnimatedImage: View {
    let frames: [ArtworkSnapshot.Frame]
    @State private var image: CGImage?

    var body: some View {
        Group {
            if let image { Image(decorative: image, scale: 1).resizable().scaledToFit() }
            else { ProgressView() }
        }
        .task(id: frames.first?.url) {
            guard !frames.isEmpty else { return }
            let clock = ContinuousClock()
            var end = clock.now
            while !Task.isCancelled {
                for frame in frames {
                    if Task.isCancelled { return }
                    let decoded = await SnapshotLocalImage.read(frame.url, maximum: 1280)
                    guard !Task.isCancelled else { return }
                    if let decoded { image = decoded }
                    end = max(end.advanced(by: .milliseconds(frame.delay)), clock.now)
                    try? await clock.sleep(until: end)
                }
            }
        }
    }
}

@MainActor
@Observable
final class SnapshotBackfill {
    static let shared = SnapshotBackfill()

    struct Run: Codable {
        let owner: Int64
        let original: Bool
        let wifi: Bool
        var shelves: [String]
        var comments: Bool?
        var cursor: String?
        var pending: [Int64] = []
        var discovered: Set<Int64> = []
        var failures: [Int64] = []
        var processed = 0
    }

    private let storage = "ios_snapshot_backfill_v1"
    private let defaults: UserDefaults
    @ObservationIgnored private var task: Task<Void, Never>?
    @ObservationIgnored private var execution: UUID?
    private(set) var runningAccount: Int64?
    private var failedAccounts: Set<Int64> = []
    private var runs: [Int64: Run] = [:]

    init(defaults: UserDefaults = .standard) {
        self.defaults = defaults
        if let persisted = defaults.data(forKey: storage) {
            if let accounts = try? JSONDecoder().decode([Int64: Run].self, from: persisted) {
                runs = accounts
            } else if let legacy = try? JSONDecoder().decode(Run.self, from: persisted) {
                runs[legacy.owner] = legacy
            }
        }
    }

    func run(for owner: Int64) -> Run? { runs[owner] }
    func fetchFailed(for owner: Int64) -> Bool { failedAccounts.contains(owner) }
    var running: Bool { runningAccount != nil }

    func start(owner: Int64, shelves: [String], original: Bool, comments: Bool, wifi: Bool) {
        guard owner > 0, !running else { return }
        save(Run(owner: owner, original: original, wifi: wifi, shelves: shelves, comments: comments))
        resume(owner: owner)
    }

    func resume(owner: Int64, retry: Bool = false) {
        guard !running, var next = runs[owner] else { return }
        if retry {
            next.pending = next.failures
            next.processed -= next.failures.count
            next.failures = []
            save(next)
        }
        guard !next.pending.isEmpty || !next.shelves.isEmpty else { return }
        let id = UUID()
        execution = id
        runningAccount = owner
        failedAccounts.remove(owner)
        task = Task { await execute(owner: owner, execution: id) }
    }

    func pause() { task?.cancel() }

    func clear(owner: Int64) {
        guard runningAccount != owner else { return }
        runs[owner] = nil
        failedAccounts.remove(owner)
        persist()
    }

    private func execute(owner: Int64, execution id: UUID) async {
        defer {
            if execution == id {
                task = nil
                runningAccount = nil
                execution = nil
            }
        }
        let store = ArtworkSnapshotStore.shared
        let api = PixivAPI.forAccount(owner)
        let source = ArtworkSnapshotStore.Source.pixiv(account: owner)
        let existing = (try? await store.list())?.map(\.manifest) ?? []
        var available = Set(existing.filter { $0.automatic != true }.map(\.illustId))
        let automatic = Dictionary(existing.filter { $0.automatic == true }.map { ($0.illustId, $0) },
                                   uniquingKeysWith: { first, _ in first })
        while let current = runs[owner], execution == id, !Task.isCancelled, InteractionStore.shared.ownerUid == owner {
            if current.wifi && !NetworkReachability.shared.isWiFi {
                try? await Task.sleep(for: .seconds(2))
                continue
            }
            if let artwork = current.pending.first {
                var updated = current
                if !available.contains(artwork) {
                    do {
                        try await store.completeBackfill(id: artwork,
                            options: .init(original: current.original, comments: current.comments == true),
                            source: source, automaticCandidate: automatic[artwork])
                        available.insert(artwork)
                    } catch {
                        if Task.isCancelled { return }
                        updated.failures.append(artwork)
                    }
                }
                updated.pending.removeFirst()
                updated.processed += 1
                save(updated)
                if current.pending.count > 1 || !current.shelves.isEmpty { try? await Task.sleep(for: .seconds(2)) }
            } else if let scope = current.shelves.first {
                do {
                    let page: IllustResponse
                    if let cursor = current.cursor { page = try await api.nextPage(cursor) }
                    else { page = try await api.userBookmarkedIllusts(owner, restrict: scope) }
                    guard !Task.isCancelled, execution == id else { return }
                    var updated = current
                    updated.pending = page.illusts.filter { $0.id > 0 && updated.discovered.insert($0.id).inserted }.map(\.id)
                    updated.cursor = page.nextUrl
                    if updated.cursor == nil || updated.cursor == current.cursor { updated.cursor = nil; updated.shelves.removeFirst() }
                    save(updated)
                } catch {
                    if !Task.isCancelled { failedAccounts.insert(owner) }
                    return
                }
            } else {
                return
            }
        }
    }

    private func save(_ next: Run) {
        runs[next.owner] = next
        persist()
    }

    private func persist() {
        if let data = try? JSONEncoder().encode(runs) { defaults.set(data, forKey: storage) }
    }
}

private struct SnapshotBackfillSheet: View {
    let owner: Int64
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss
    @State private var controller = SnapshotBackfill.shared
    @State private var includePrivate = false
    @State private var includePublic = true
    @State private var original = AppSettingsStore.shared.showOriginalPreviewImage
    @State private var comments = false
    @State private var wifi = true

    var body: some View {
        NavigationStack {
            Form {
                if let run = controller.run(for: owner) {
                    LabeledContent(l10n.t(.snapshotBackfill), value: "\(run.processed) / \(run.discovered.count)")
                    if !run.failures.isEmpty {
                        Text(String(format: l10n.t(.snapshotBackfillResult), run.processed - run.failures.count, run.failures.count))
                    }
                    if controller.runningAccount == owner {
                        if run.wifi && !NetworkState.shared.isWiFi { Text(l10n.t(.snapshotBackfillWaitingWiFi)) }
                        Button(l10n.t(.snapshotBackfillPause)) { controller.pause() }
                    } else {
                        if controller.fetchFailed(for: owner) { Text(l10n.t(.snapshotInvalid)).foregroundStyle(Theme.v3Danger) }
                        if !run.pending.isEmpty || !run.shelves.isEmpty {
                            Button(l10n.t(.snapshotBackfillResume)) { controller.resume(owner: owner) }
                                .disabled(controller.running)
                        } else if !run.failures.isEmpty {
                            Button(l10n.t(.actionRetry)) { controller.resume(owner: owner, retry: true) }
                                .disabled(controller.running)
                        }
                        Button(l10n.t(.snapshotBackfillReset), role: .destructive) { controller.clear(owner: owner) }
                    }
                } else {
                    Toggle(l10n.t(.bookmarkShelfPublicIllust), isOn: $includePublic)
                    Toggle(l10n.t(.bookmarkShelfPrivateIllust), isOn: $includePrivate)
                    Toggle(l10n.t(.snapshotOriginal), isOn: $original)
                    Toggle(l10n.t(.snapshotCommentsTitle), isOn: $comments)
                    Toggle(l10n.t(.snapshotBackfillWiFi), isOn: $wifi)
                    Button(l10n.t(.snapshotStart)) {
                        let scopes = [includePublic ? "public" : nil, includePrivate ? "private" : nil].compactMap { $0 }
                        controller.start(owner: owner, shelves: scopes, original: original, comments: comments, wifi: wifi)
                    }
                    .disabled(owner <= 0 || (!includePublic && !includePrivate) || controller.running)
                }
            }
            .navigationTitle(l10n.t(.snapshotBackfill))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button(l10n.t(.actionDone)) { dismiss() } }
            }
        }
    }
}
