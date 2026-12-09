import SwiftUI
import UniformTypeIdentifiers

/// Local view-history list with All/Illusts/Novels/Users tabs, mirroring
/// FragmentHistoryV3 from Pixiv-Shaft.
struct HistoryView: View {
    @State private var store = HistoryStore.shared
    @State private var section: Section = .all
    @State private var cloud = HistoryCloud.shared
    @State private var cloudItems: [HistoryStore.Entry] = []
    @State private var cloudNext: String?
    @State private var cloudError = false
    @State private var cloudLoading = false
    @State private var cloudRequest = 0
    @State private var onlyDevice = false
    @State private var localLimit = 60
    @State private var query = ""
    @State private var importing = false
    @State private var showLegacyImport = false
    @State private var showClear = false
    @State private var showExporter = false
    @State private var showImporter = false
    @State private var exportDoc: HistoryBackupDocument?
    @State private var alertMessage: String?
    @Environment(OnboardingStore.self) private var l10n

    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }
    private struct Request: Equatable {
        let owner: Int64
        let section: Section
        let query: String
        let enabled: Bool
        let trusted: Bool
        let local: Bool
        let revision: Int
    }
    private var request: Request {
        .init(owner: store.owner, section: section, query: query.trimmingCharacters(in: .whitespacesAndNewlines),
              enabled: cloud.enabled, trusted: cloud.trusted, local: onlyDevice, revision: cloud.revision)
    }

    enum Section: Hashable, CaseIterable {
        case all, illust, novel, user

        var wireTypes: [String] {
            switch self {
            case .all: ["illust", "manga", "novel", "user"]
            case .illust: ["illust", "manga"]
            case .novel: ["novel"]
            case .user: ["user"]
            }
        }

        var kind: HistoryStore.Kind? {
            switch self {
            case .all:    return nil
            case .illust: return .illust
            case .novel:  return .novel
            case .user:   return .user
            }
        }
    }

    var body: some View {
        TabView(selection: $section) {
            ForEach(Section.allCases, id: \.self) { sec in
                list(for: sec).tag(sec)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .nativeScrollBar(.top) {
            PagerTabBar(
                titles: Section.allCases.map { ($0, label(for: $0)) },
                selection: $section
            )
        }
        .navigationTitle(onlyDevice ? copy.text("device_browse_history") : l10n.t(.historyTitle))
        .searchable(text: $query, prompt: l10n.t(.searchTitle))
        .task(id: request) {
            localLimit = 60
            cloudRequest += 1
            cloudLoading = false
            cloudItems = []; cloudNext = nil; cloudError = false
            await loadCloud(reset: true)
        }
        .task(id: store.owner) { await cloud.prepare(store.owner) }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if store.owner > 0 {
                        NavigationLink(value: AppRoute.historyDeviceAccess) {
                            Label(copy.text("history_device_access"), systemImage: "icloud")
                        }
                        if !store.legacyEntries.isEmpty {
                            Toggle(copy.text("device_browse_history"), isOn: $onlyDevice)
                            Button(copy.text("import_device_history_to_account")) { showLegacyImport = true }
                                .disabled(importing)
                        }
                    }
                    Button {
                        let entries = onlyDevice ? store.legacyEntries : store.entries
                        if entries.isEmpty {
                            alertMessage = l10n.t(.historyExportEmpty)
                        } else if let data = try? JSONEncoder().encode(entries) {
                            exportDoc = HistoryBackupDocument(data: data)
                            showExporter = true
                        }
                    } label: {
                        Label(l10n.t(.actionExport), systemImage: "square.and.arrow.up")
                    }
                    if !onlyDevice {
                        Button {
                            showImporter = true
                        } label: {
                            Label(l10n.t(.actionImport), systemImage: "square.and.arrow.down")
                        }
                    }
                    if !onlyDevice, !store.entries.isEmpty {
                        Divider()
                        Button(role: .destructive) { showClear = true } label: {
                            Label(l10n.t(.actionClear), systemImage: "trash")
                        }
                    }
                } label: {
                    Image(systemName: "ellipsis.circle")
                }
            }
        }
        // Save the snapshot to Files / share, and restore one back (1:1 with
        // BrowseHistoryBackup's export/import — local only).
        .fileExporter(isPresented: $showExporter, document: exportDoc,
                      contentType: .json, defaultFilename: "shaft-history") { _ in }
        .fileImporter(isPresented: $showImporter, allowedContentTypes: [.json]) { result in
            handleImport(result)
        }
        .alert(l10n.t(.actionClear), isPresented: $showClear) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(l10n.t(.actionClear), role: .destructive) { store.clear() }
        }
        .alert(copy.text("history_import_legacy_title"), isPresented: $showLegacyImport) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(copy.text("history_import_now")) {
                let added = store.importDevice()
                alertMessage = String(format: l10n.t(.historyImportedFmt), "\(added)")
            }
        } message: {
            let user = KeychainTokenStore.shared.load()?.user
            let name = user.map { copy.format("history_import_account_name", $0.name, String($0.id)) } ?? String(store.owner)
            Text(copy.format("history_import_legacy_message", name) + "\n\n" +
                 copy.text(cloud.enabled ? "history_import_cloud_on" : "history_import_cloud_off"))
        }
        .alert(alertMessage ?? "", isPresented: Binding(
            get: { alertMessage != nil },
            set: { if !$0 { alertMessage = nil } }
        )) {
            Button(l10n.t(.actionDone), role: .cancel) {}
        }
    }

    private func handleImport(_ result: Result<URL, Error>) {
        guard case .success(let url) = result else {
            alertMessage = l10n.t(.historyImportFailed)
            return
        }
        guard !importing else { alertMessage = copy.text("history_import_already_pending"); return }
        importing = true
        let owner = store.owner
        Task {
            defer { importing = false }
            do {
                let imported = try await Task.detached(priority: .utility) {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    return try HistoryStore.decodeBackup(Data(contentsOf: url, options: .mappedIfSafe))
                }.value
                guard owner == store.owner else { return }
                let added = store.merge(imported)
                alertMessage = String(format: l10n.t(.historyImportedFmt), "\(added)")
            } catch { alertMessage = l10n.t(.historyImportFailed) }
        }
    }

    private func list(for section: Section) -> some View {
        let local = filtered(for: section)
        var merged = Dictionary(local.prefix(localLimit).map { ($0.compositeID, $0) }, uniquingKeysWith: { a, _ in a })
        if self.section == section, !onlyDevice, cloud.owner == store.owner, cloud.enabled, cloud.trusted {
            let pending = cloud.pendingDeletions
            if !pending.all {
                for entry in cloudItems where !pending.ids.contains(entry.compositeID) {
                    if let existing = merged[entry.compositeID], existing.viewedAt >= entry.viewedAt { continue }
                    merged[entry.compositeID] = entry
                }
            }
        }
        let entries = merged.values.sorted { $0.viewedAt > $1.viewedAt }
        return List {
            if importing { ProgressView() }
            if cloud.enabled && !cloud.trusted && !onlyDevice {
                NavigationLink(copy.text("history_cloud_permission_required"), value: AppRoute.historyDeviceAccess)
            } else if cloudError && !onlyDevice {
                InlineError(message: copy.text("history_cloud_retry")) { Task { await loadCloud(reset: true) } }
            } else if cloud.issue != nil && !onlyDevice {
                if cloud.hasPendingOperations {
                    InlineError(message: copy.text("history_cloud_retry")) { cloud.flush() }
                } else {
                    NavigationLink(copy.text("history_cloud_retry"), value: AppRoute.historyDeviceAccess)
                }
            }
            if entries.isEmpty && !cloudLoading && !importing {
                ContentUnavailableView(l10n.t(.nothingHere), systemImage: "clock.arrow.circlepath")
            }
            ForEach(entries, id: \.compositeID) { entry in
                NavigationLink(value: route(for: entry)) {
                    HistoryRow(entry: entry)
                }
                .swipeActions {
                    if !onlyDevice {
                        Button(role: .destructive) {
                            cloudItems.removeAll { $0.compositeID == entry.compositeID }
                            store.entries.removeAll { $0.compositeID == entry.compositeID }
                            store.persist()
                            cloud.delete(entry)
                        } label: { Label(l10n.t(.actionDelete), systemImage: "trash") }
                    }
                }
            }
            if self.section == section {
                if cloudLoading { ProgressView() }
                if local.count > localLimit {
                    Color.clear.frame(height: 44)
                        .accessibilityHidden(true)
                        .task(id: localLimit) { localLimit += 60 }
                }
                if !onlyDevice, let cursor = cloudNext {
                    Color.clear.frame(height: 44)
                        .accessibilityHidden(true)
                        .task(id: cursor) { await loadCloud(reset: false) }
                }
            }
        }
        .listStyle(.plain)
        .refreshable { if section == self.section { await loadCloud(reset: true) } }
    }

    private func filtered(for section: Section) -> [HistoryStore.Entry] {
        let terms = query.split(whereSeparator: \.isWhitespace)
        let entries = onlyDevice ? store.legacyEntries : store.entries
        return entries.filter { entry in
            (section.kind == nil || section.kind == entry.kind) &&
                terms.allSatisfy { term in
                    [entry.title, entry.subtitle, String(entry.id)].contains { $0.localizedStandardContains(String(term)) }
                }
        }
    }

    private func loadCloud(reset: Bool) async {
        let input = request
        guard input.enabled, input.trusted, !input.local, input.owner > 0,
              reset || (!cloudLoading && cloudNext != nil) else { return }
        cloudRequest += 1
        let stamp = cloudRequest
        cloudLoading = true
        cloudError = false
        defer { if cloudRequest == stamp { cloudLoading = false } }
        let before = reset ? nil : cloudNext
        if reset { cloudNext = nil }
        do {
            if reset && !input.query.isEmpty { try await Task.sleep(for: .milliseconds(280)) }
            let result = try await HistoryCloudAPI.shared.page(owner: input.owner, types: input.section.wireTypes,
                                                               query: input.query, before: before)
            guard cloudRequest == stamp, input == request, !Task.isCancelled else { return }
            let additions = result.items.compactMap(\.entry)
            var seen = Set<String>()
            cloudItems = ((reset ? [] : cloudItems) + additions).filter { seen.insert($0.compositeID).inserted }
            cloudNext = result.nextCursor == before ? nil : result.nextCursor
            cloudError = result.status == "partial"
        } catch {
            if cloudRequest == stamp, input == request, !isCancellation(error) {
                cloud.handleReadFailure(error, owner: input.owner)
                cloudError = true
                cloudNext = nil
            }
        }
    }

    private func label(for s: Section) -> String {
        switch s {
        case .all:    return l10n.t(.historyAll)
        case .illust: return l10n.t(.searchTabIllust)
        case .novel:  return l10n.t(.searchTabNovel)
        case .user:   return l10n.t(.searchTabUser)
        }
    }

    private func route(for entry: HistoryStore.Entry) -> AppRoute {
        switch entry.kind {
        case .illust: return .illustDetail(entry.id)
        case .novel:  return .novelDetail(entry.id)
        case .user:   return .userProfile(entry.id)
        }
    }
}

private struct HistoryRow: View {
    let entry: HistoryStore.Entry

    var body: some View {
        HStack(spacing: 12) {
            PixivAsyncImage(url: entry.imageURL.flatMap(URL.init(string:)))
                .frame(width: 56, height: 56)
                .clipShape(.rect(cornerRadius: entry.kind == .user ? 28 : 6))
            VStack(alignment: .leading, spacing: 2) {
                Text(entry.title.isEmpty ? "(\(entry.kind.rawValue))" : entry.title)
                    .font(.subheadline.weight(.semibold))
                    .lineLimit(1)
                Text(entry.subtitle)
                    .font(.caption).foregroundStyle(.secondary).lineLimit(1)
                Text(entry.viewedAt, format: .relative(presentation: .numeric))
                    .font(.caption2).foregroundStyle(.tertiary)
            }
            Spacer()
        }
        .padding(.vertical, 2)
    }
}

/// Thin `FileDocument` wrapper so `.fileExporter` can write the history-backup
/// JSON to Files / a share sheet, and the importer can read one back.
struct HistoryBackupDocument: FileDocument {
    static var readableContentTypes: [UTType] { [.json] }

    var data: Data

    init(data: Data) { self.data = data }

    init(configuration: ReadConfiguration) throws {
        data = configuration.file.regularFileContents ?? Data()
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}
