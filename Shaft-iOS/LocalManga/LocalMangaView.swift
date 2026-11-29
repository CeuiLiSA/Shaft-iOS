import PhotosUI
import SwiftUI
import Translation
import UniformTypeIdentifiers

struct LocalMangaView: View {
    @Environment(OnboardingStore.self) private var l10n
    @State private var reader: LocalMangaReader
    @State private var pickedPhotos: [PhotosPickerItem] = []
    @State private var showPhotos = false
    @State private var showFiles = false
    @State private var targets: [Locale.Language] = []
    @State private var targetOverride: String?
    @State private var selecting = false
    @State private var showTranslation = true
    @State private var preview: CGImage?
    @State private var previewID: UUID?
    @State private var previewFailed = false
    @State private var previewRetry = 0

    init(reader: LocalMangaReader? = nil) {
        _reader = State(initialValue: reader ?? LocalMangaReader())
    }

    private var target: String {
        if let targetOverride { return targetOverride }
        let configured = AppSettingsStore.shared.translateTargetLanguage
        let preferred = translateTargetLang(appTag: l10n.activeTag, configured: configured)
        switch preferred {
        case "zh-CN": return "zh-Hans"
        case "zh-TW": return "zh-Hant"
        case "ja" where configured.isEmpty: return "en"
        default: return preferred
        }
    }

    private var page: LocalMangaFile? { reader.currentPage }
    private var result: LocalMangaResult? {
        page.flatMap { reader.results[target]?[$0.id] }.flatMap { $0.text.isEmpty ? nil : $0 }
    }

    var body: some View {
        Group {
            if let page {
                readerContent(page)
            } else {
                importScreen
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Theme.v3Bg)
        .navigationTitle(l10n.t(.localMangaTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                options
            }
        }
        .photosPicker(isPresented: $showPhotos, selection: $pickedPhotos, selectionBehavior: .ordered,
                      matching: .images, preferredItemEncoding: .current)
        .onChange(of: pickedPhotos) { _, photos in
            guard !photos.isEmpty else { return }
            reader.beginImport(.photos(photos))
            pickedPhotos = []
        }
        .fileImporter(isPresented: $showFiles, allowedContentTypes: [.image], allowsMultipleSelection: true) { result in
            switch result {
            case .success(let urls): if !urls.isEmpty { reader.beginImport(.files(urls)) }
            case .failure: reader.notice = .importFailed
            }
        }
        .task(id: reader.importJob?.id) { await reader.loadImport() }
        .task {
            let available = await LanguageAvailability().supportedLanguages
            targets = available.filter { $0.languageCode?.identifier != "ja" }
                .sorted { targetName($0.minimalIdentifier).localizedStandardCompare(targetName($1.minimalIdentifier)) == .orderedAscending }
        }
        .background {
            if let job = reader.translationJob {
                Color.clear
                    .translationTask(TranslationSession.Configuration(source: Locale.Language(identifier: "ja"),
                                                                      target: Locale.Language(identifier: job.target))) { session in
                        await reader.translate(job, with: session)
                    }
                    .id(job.id)
                    .accessibilityHidden(true)
            }
        }
    }

    private var importScreen: some View {
        ScrollView {
            VStack(spacing: 16) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 32, weight: .medium))
                    .foregroundStyle(Theme.v3TextAccent)
                    .frame(width: 68, height: 68)
                    .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
                    .accessibilityHidden(true)

                Text(l10n.t(.localMangaImportHint))
                    .font(.custom("Montserrat-Regular", size: 16, relativeTo: .body))
                    .foregroundStyle(Theme.v3Text2)
                    .multilineTextAlignment(.center)
                    .fixedSize(horizontal: false, vertical: true)

                if reader.importJob != nil {
                    ProgressView(l10n.t(.localMangaLoading))
                } else {
                    primary(.localMangaChoosePhotos, icon: "photo.on.rectangle") { showPhotos = true }
                    Button(l10n.t(.localMangaChooseFiles)) { showFiles = true }
                        .font(.montserratBold(14, relativeTo: .subheadline))
                        .foregroundStyle(Theme.v3TextAccent)
                        .frame(minHeight: 44)
                }
                notice
            }
            .frame(maxWidth: 420)
            .padding(.horizontal, 24)
            .padding(.vertical, 36)
            .frame(maxWidth: .infinity)
        }
        .scrollBounceBehavior(.basedOnSize)
        .defaultScrollAnchor(.center, for: .alignment)
    }

    private func readerContent(_ page: LocalMangaFile) -> some View {
        VStack(spacing: 0) {
            ZStack {
                if let preview, previewID == page.id {
                    LocalMangaCanvas(image: preview, translation: showTranslation ? result?.text ?? [] : [],
                                     isSelecting: selecting, onSelection: { area in
                        selecting = false
                        translate([page], region: area)
                    }, turnPage: turnPage)
                    .id(page.id)
                    .accessibilityLabel(page.name)
                    .accessibilityValue(showTranslation ? result?.text.map(\.text).joined(separator: "\n") ?? "" : "")
                    .accessibilityAdjustableAction { direction in
                        if direction == .increment { turnPage(1) }
                        if direction == .decrement { turnPage(-1) }
                    }
                } else if previewFailed && previewID == page.id {
                    VStack(spacing: 12) {
                        Text(l10n.t(.imageFilterLoadFailed))
                            .multilineTextAlignment(.center)
                        Button(l10n.t(.actionRetry)) { previewRetry += 1 }
                            .frame(minHeight: 44)
                    }
                    .padding()
                } else {
                    ProgressView(l10n.t(.localMangaLoading))
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.v3Surface2)
            .task(id: PreviewRequest(page: page.id, retry: previewRetry)) { await loadPreview(page) }

            controls(page)
                .padding(.horizontal, 16)
                .padding(.vertical, 8)
                .frame(maxWidth: 680)
                .frame(maxWidth: .infinity)
        }
    }

    private func controls(_ page: LocalMangaFile) -> some View {
        VStack(spacing: 4) {
            if reader.pages.count > 1 {
                HStack(spacing: 12) {
                    pageButton(-1, key: .localMangaPrevious, icon: "chevron.backward")
                    Text(String(format: l10n.t(.localMangaPageNumber), reader.index + 1, reader.pages.count))
                        .font(.montserratBold(14, relativeTo: .subheadline))
                        .monospacedDigit()
                        .foregroundStyle(Theme.v3Text2)
                        .multilineTextAlignment(.center)
                        .accessibilityIdentifier("local-manga-page-number")
                    pageButton(1, key: .localMangaNext, icon: "chevron.forward")
                }
            }
            if let job = reader.translationJob {
                HStack(spacing: 12) {
                    ProgressView()
                    Text(reader.progress == 0
                         ? l10n.t(.localMangaTranslating)
                         : String(format: l10n.t(.localMangaProgress), reader.progress, job.pages.count))
                        .font(.subheadline)
                        .foregroundStyle(Theme.v3Text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button(l10n.t(.actionCancel)) { reader.cancelTranslation() }.frame(minHeight: 44)
                }
            } else if reader.importJob != nil {
                ProgressView(l10n.t(.localMangaLoading)).padding(.vertical, 8)
            } else if selecting {
                Text(l10n.t(.localMangaSelectionHint))
                    .font(.subheadline)
                    .foregroundStyle(Theme.v3Text2)
                    .multilineTextAlignment(.center)
                Button(l10n.t(.actionCancel)) { selecting = false }.frame(minHeight: 44)
            } else if let result {
                if showTranslation {
                    let saving = reader.saving.contains(result.id)
                    let saved = reader.saved.contains(result.id)
                    primary(saving ? .imageFilterSaving : saved ? .imageFilterSaved : .localMangaSave,
                            icon: saved ? "checkmark" : "square.and.arrow.down") {
                        reader.save(page, result: result)
                    }
                    .disabled(saving || saved)
                }
                Button(l10n.t(showTranslation ? .localMangaShowOriginal : .localMangaShowTranslation)) {
                    showTranslation.toggle()
                }
                .font(.montserratBold(14, relativeTo: .subheadline))
                .foregroundStyle(Theme.v3TextAccent)
                .frame(minHeight: 44)
                .accessibilityIdentifier("local-manga-original-toggle")
            } else {
                primary(.localMangaTranslatePage, icon: "translate") { translate([page]) }
                    .disabled(previewID != page.id || preview == nil)
            }
            notice
        }
    }

    private var options: some View {
        Menu {
            if let page {
                Section {
                    Button { translate([page]) } label: {
                        Label(l10n.t(.localMangaTranslatePage), systemImage: "translate")
                    }
                    if reader.pages.count > 1 {
                        Button { translate(reader.pages) } label: {
                            Label(l10n.t(.localMangaTranslateAll), systemImage: "book")
                        }
                    }
                    Button {
                        reader.notice = nil
                        selecting = true
                    } label: {
                        Label(l10n.t(.localMangaSelectRegion), systemImage: "selection.pin.in.out")
                    }
                    .disabled(previewID != page.id || preview == nil)
                }
            }
            Section {
                Menu {
                    Picker(l10n.t(.translateTargetLanguageTitle), selection: Binding(
                        get: { target },
                        set: {
                            targetOverride = $0
                            showTranslation = true
                            reader.notice = nil
                        }
                    )) {
                        // Keep the current app preference visible even when the
                        // device does not provide a translation model for it.
                        if !targets.contains(where: { $0.minimalIdentifier == target }) {
                            Text(targetName(target)).tag(target)
                        }
                        ForEach(targets, id: \.minimalIdentifier) { language in
                            Text(targetName(language.minimalIdentifier)).tag(language.minimalIdentifier)
                        }
                    }
                } label: {
                    Label(l10n.t(.translateTargetLanguageTitle), systemImage: "globe")
                    Text(targetName(target))
                }
                Button { showPhotos = true } label: {
                    Label(l10n.t(.localMangaChoosePhotos), systemImage: "photo.on.rectangle")
                }
                Button { showFiles = true } label: {
                    Label(l10n.t(.localMangaChooseFiles), systemImage: "folder")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
                .font(.system(size: 20))
                .frame(minWidth: 44, minHeight: 44)
        }
        .accessibilityLabel(l10n.t(.localMangaOptions))
        .accessibilityIdentifier("local-manga-options")
        .disabled(reader.translationJob != nil || reader.importJob != nil || selecting)
    }

    @ViewBuilder private var notice: some View {
        if let notice = reader.notice {
            let copy: String = {
                switch notice {
                case .importFailed: return l10n.t(.localMangaImportFailed)
                case .noText: return l10n.t(.localMangaNoText)
                case .selectionTooSmall: return l10n.t(.localMangaSmallSelection)
                case .unsupported: return l10n.t(.localMangaUnsupportedLanguage)
                case .translationFailed: return l10n.t(.localMangaFailed)
                case .photosDenied: return l10n.t(.localMangaPhotosDenied)
                case .saveFailed: return l10n.t(.localMangaSaveFailed)
                case .alreadyTranslated: return l10n.t(.localMangaAlreadyTranslated)
                case .batch(let translated, let empty, let failed, let skipped):
                    let summary = String(format: l10n.t(.localMangaSummary), translated, empty, failed)
                    if skipped > 0 {
                        return String(format: l10n.t(.localMangaSummarySkipped), summary, skipped)
                    }
                    return summary
                }
            }()
            Text(copy)
                .font(.subheadline)
                .foregroundStyle(Theme.v3Text2)
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityIdentifier("local-manga-notice")
        }
    }

    private func primary(_ key: LocalizedKey, icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(l10n.t(key), systemImage: icon)
                .font(.montserratBold(15))
                .multilineTextAlignment(.center)
                .fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, minHeight: 48)
        }
        .buttonStyle(.borderedProminent)
        .buttonBorderShape(.capsule)
        .tint(Theme.v3TextAccent)
        .accessibilityIdentifier(key.rawValue)
    }

    private func pageButton(_ direction: Int, key: LocalizedKey, icon: String) -> some View {
        Button { turnPage(direction) } label: {
            Image(systemName: icon).frame(width: 44, height: 44).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .foregroundStyle(Theme.v3Text1)
        .disabled(selecting || !reader.pages.indices.contains(reader.index + direction))
        .accessibilityLabel(l10n.t(key))
        .accessibilityIdentifier(key.rawValue)
    }

    private func turnPage(_ direction: Int) {
        guard !selecting, reader.pages.indices.contains(reader.index + direction) else { return }
        reader.index += direction
        if reader.translationJob == nil { reader.notice = nil }
    }

    private func translate(_ pages: [LocalMangaFile], region: CGRect? = nil) {
        showTranslation = true
        reader.beginTranslation(pages, all: pages.count > 1, region: region, target: target)
    }

    private func targetName(_ language: String) -> String {
        Locale(identifier: l10n.activeTag).localizedString(forIdentifier: language) ?? language
    }

    private func loadPreview(_ page: LocalMangaFile) async {
        previewFailed = false
        preview = nil
        previewID = page.id
        do {
            let image = try await LocalMangaImageWorker.shared.preview(page)
            try Task.checkCancellation()
            preview = image
        } catch {
            if !Task.isCancelled { previewFailed = true }
        }
    }

    private struct PreviewRequest: Equatable {
        let page: UUID
        let retry: Int
    }
}

@MainActor
@Observable
final class LocalMangaReader {
    enum Notice {
        case importFailed, noText, selectionTooSmall, unsupported, translationFailed, photosDenied, saveFailed, alreadyTranslated
        case batch(Int, Int, Int, skipped: Int)
    }

    enum ImportSelection {
        case photos([PhotosPickerItem]), files([URL])
    }

    struct ImportJob {
        let id = UUID()
        let selection: ImportSelection
    }

    struct TranslationJob {
        let id = UUID()
        let pages: [LocalMangaFile]
        let all: Bool
        let skipped: Int
        let region: CGRect?
        let target: String
    }

    var index = 0
    var notice: Notice?
    private(set) var pages: [LocalMangaFile] = []
    private(set) var importJob: ImportJob?
    private(set) var translationJob: TranslationJob?
    private(set) var results: [String: [UUID: LocalMangaResult]] = [:]
    private(set) var progress = 0
    private(set) var saving: Set<UUID> = []
    private(set) var saved: Set<UUID> = []
    @ObservationIgnored private var activeTranslation: UUID?

    var currentPage: LocalMangaFile? { pages.indices.contains(index) ? pages[index] : nil }

    func beginImport(_ selection: ImportSelection) {
        guard translationJob == nil else { return }
        notice = nil
        importJob = ImportJob(selection: selection)
    }

    func loadImport() async {
        guard let job = importJob else { return }
        let worker = LocalMangaImageWorker.shared
        var imported: [LocalMangaFile] = []
        var failed = false
        switch job.selection {
        case .photos(let selection):
            for photo in selection {
                guard !Task.isCancelled else { return }
                do {
                    guard let file = try await photo.loadTransferable(type: LocalMangaFile.self) else {
                        throw LocalMangaImageError.unreadable
                    }
                    try await worker.validate(file)
                    imported.append(file)
                } catch { failed = true }
            }
        case .files(let urls):
            for url in urls {
                guard !Task.isCancelled else { return }
                do { imported.append(try await worker.importDocument(url)) }
                catch { failed = true }
            }
        }
        guard !Task.isCancelled, importJob?.id == job.id else { return }
        pages.append(contentsOf: imported)
        importJob = nil
        if failed { notice = .importFailed }
    }

    func beginTranslation(_ pages: [LocalMangaFile], all: Bool, region: CGRect?, target: String) {
        guard translationJob == nil, importJob == nil, !pages.isEmpty else { return }
        let pending = all ? pages.filter { results[target]?[$0.id]?.coversPage != true } : pages
        notice = pending.isEmpty ? .alreadyTranslated : nil
        guard !pending.isEmpty else { return }
        progress = 0
        translationJob = TranslationJob(pages: pending, all: all, skipped: pages.count - pending.count,
                                        region: region, target: target)
    }

    func cancelTranslation() {
        translationJob = nil
        activeTranslation = nil
    }

    func translate(_ job: TranslationJob, with session: TranslationSession) async {
        guard translationJob?.id == job.id, activeTranslation != job.id else { return }
        activeTranslation = job.id
        defer {
            if translationJob?.id == job.id { cancelTranslation() }
        }
        let source = Locale.Language(identifier: "ja")
        let target = Locale.Language(identifier: job.target)
        let availability = await LanguageAvailability().status(from: source, to: target)
        guard isCurrent(job) else { return }
        guard availability != .unsupported else {
            notice = .unsupported
            return
        }
        await process(job) { text in try await Self.translateText(text, with: session) }
    }

    func process(_ job: TranslationJob, convert: ([LocalMangaText]) async throws -> [LocalMangaText]) async {
        var translated = 0
        var empty = 0
        var failed = 0
        for (index, page) in job.pages.enumerated() {
            guard isCurrent(job) else { return }
            progress = index + 1
            do {
                let text = try await LocalMangaImageWorker.shared.recognize(page, language: "ja", region: job.region)
                guard isCurrent(job) else { return }
                if text.isEmpty {
                    empty += 1
                    if !job.all { notice = .noText }
                    if job.region != nil || results[job.target]?[page.id] != nil { continue }
                }
                let localized = text.isEmpty ? [] : try await convert(text)
                guard isCurrent(job) else { return }
                let previous = results[job.target]?[page.id]
                results[job.target, default: [:]][page.id] =
                    LocalMangaResult.applying(localized, region: job.region, to: previous)
                if !localized.isEmpty { translated += 1 }
            } catch {
                guard isCurrent(job) else { return }
                if error is CancellationError { return }
                failed += 1
                if !job.all {
                    if case LocalMangaImageError.selectionTooSmall = error { notice = .selectionTooSmall }
                    else { notice = .translationFailed }
                }
            }
        }
        if job.all, isCurrent(job) { notice = .batch(translated, empty, failed, skipped: job.skipped) }
    }

    private func isCurrent(_ job: TranslationJob) -> Bool {
        !Task.isCancelled && translationJob?.id == job.id
    }

    private static func translateText(_ blocks: [LocalMangaText], with session: TranslationSession) async throws -> [LocalMangaText] {
        guard !blocks.isEmpty else { return [] }
        let requests = blocks.enumerated().map {
            TranslationSession.Request(sourceText: $0.element.text, clientIdentifier: String($0.offset))
        }
        let responses = try await session.translations(from: requests)
        var text: [Int: String] = [:]
        for response in responses {
            guard let id = response.clientIdentifier.flatMap(Int.init) else { continue }
            text[id] = response.targetText.trimmingCharacters(in: .whitespacesAndNewlines)
        }
        return try blocks.enumerated().map { index, block in
            guard let value = text[index], !value.isEmpty else { throw LocalMangaImageError.incompleteTranslation }
            return LocalMangaText(bounds: block.bounds, text: value)
        }
    }

    func save(_ page: LocalMangaFile, result: LocalMangaResult) {
        guard let pageIndex = pages.firstIndex(where: { $0.id == page.id }),
              !saved.contains(result.id), saving.insert(result.id).inserted else { return }
        let filename = LocalMangaImageWorker.exportName(source: page.name, index: pageIndex, pageCount: pages.count)
        notice = nil
        // A user-initiated save owns its input and continues when the route is popped.
        Task {
            defer { saving.remove(result.id) }
            do {
                guard await PhotoLibrarySaver.requestAuthorization() else { throw LocalMangaImageError.photosDenied }
                let file = try await LocalMangaImageWorker.shared.export(page, text: result.text)
                defer { try? FileManager.default.removeItem(at: file) }
                try await PhotoLibrarySaver.save(file: file, name: filename)
                saved.insert(result.id)
            } catch {
                if case LocalMangaImageError.photosDenied = error { notice = .photosDenied }
                else { notice = .saveFailed }
            }
        }
    }
}
