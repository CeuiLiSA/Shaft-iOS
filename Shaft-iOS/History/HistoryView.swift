import SwiftUI
import UniformTypeIdentifiers

/// Preserves in-viewport row ordering when a user revisits an already-displayed
/// history entry so returning from detail updates the timestamp in place instead
/// of jumping the card to the top (`fe33da873`, `2cb562212`).
struct HistoryViewportOrder {
    private var sortKeys: [String: Date] = [:]

    mutating func reset() {
        sortKeys.removeAll()
    }

    /// Freezes initial sort timestamps for items currently visible in the viewport,
    /// while preserving existing sort keys for revisited items.
    mutating func ordered(_ entries: [HistoryStore.Entry]) -> [HistoryStore.Entry] {
        for entry in entries where sortKeys[entry.compositeID] == nil {
            sortKeys[entry.compositeID] = entry.viewedAt
        }
        return entries.sorted { lhs, rhs in
            let lTime = sortKeys[lhs.compositeID] ?? lhs.viewedAt
            let rTime = sortKeys[rhs.compositeID] ?? rhs.viewedAt
            if lTime != rTime { return lTime > rTime }
            if lhs.kind.rawValue != rhs.kind.rawValue { return lhs.kind.rawValue < rhs.kind.rawValue }
            return lhs.id > rhs.id
        }
    }

    func contains(_ compositeID: String) -> Bool {
        sortKeys[compositeID] != nil
    }
}

/// Non-observable reference box for per-section pinned sort orders so freezing
/// newly loaded pages during list evaluation never triggers SwiftUI state-write
/// reentrancy while still persisting across subsequent revisits.
@MainActor
final class HistoryViewportOrderCache {
    private var orders: [HistoryView.Section: HistoryViewportOrder] = [:]

    func ordered(_ entries: [HistoryStore.Entry], for section: HistoryView.Section) -> [HistoryStore.Entry] {
        var order = orders[section] ?? HistoryViewportOrder()
        let result = order.ordered(entries)
        orders[section] = order
        return result
    }

    func contains(_ compositeID: String, in section: HistoryView.Section) -> Bool {
        orders[section]?.contains(compositeID) == true
    }

    func reset(section: HistoryView.Section) {
        orders[section] = HistoryViewportOrder()
    }

    func resetAll() {
        orders.removeAll()
    }
}

enum HistoryNoticeReason: Equatable {
    case service
    case permission

    var noticeKey: String {
        switch self {
        case .service: return "history_cloud_retry"
        case .permission: return "history_cloud_permission_required"
        }
    }

    var detailKey: String {
        switch self {
        case .service: return "history_cloud_retry_details"
        case .permission: return "history_cloud_permission_details"
        }
    }

    var actionKey: String {
        switch self {
        case .service: return "history_cloud_retry_action"
        case .permission: return "history_device_access"
        }
    }
}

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
    @State private var viewportOrderCache = HistoryViewportOrderCache()
    @State private var dismissedNoticeReason: HistoryNoticeReason?
    @State private var explainingNotice: HistoryNoticeReason?
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.pushRoute) private var pushRoute

    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }
    private var m7Copy: Module7Copy { .init(tag: l10n.activeTag) }

    private var activeNoticeReason: HistoryNoticeReason? {
        guard !onlyDevice, store.owner > 0 else { return nil }
        if cloud.enabled && !cloud.trusted { return .permission }
        if cloudError || cloud.issue != nil { return .service }
        return nil
    }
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
            viewportOrderCache.reset(section: section)
            dismissedNoticeReason = nil
            await loadCloud(reset: true)
        }
        .onChange(of: store.changeSeq) { _, _ in
            guard let change = store.lastChange, change.uid == store.owner else { return }
            if let visitedID = change.visitCompositeID {
                // Revisit an already-shown card → keep its pinned order in-place.
                // Brand-new visit not in current viewport → allow fresh top ordering.
                for sec in Section.allCases where !viewportOrderCache.contains(visitedID, in: sec) {
                    viewportOrderCache.reset(section: sec)
                }
            } else {
                // Structural change (delete / clear / import): re-sort cleanly.
                viewportOrderCache.resetAll()
            }
        }
        .task(id: store.owner) { await cloud.prepare(store.owner) }
        .overlay(alignment: .bottom) {
            if let reason = activeNoticeReason, dismissedNoticeReason != reason {
                HistoryUnavailableBarView(
                    reason: reason,
                    copy: m7Copy,
                    onExplain: { explainingNotice = reason },
                    onDismiss: { dismissedNoticeReason = reason }
                )
                .padding(.horizontal, 12)
                .padding(.bottom, 12)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: activeNoticeReason)
        .animation(.easeInOut(duration: 0.2), value: dismissedNoticeReason)
        .confirmationDialog(
            m7Copy("history_cloud_what_happened"),
            isPresented: Binding(
                get: { explainingNotice != nil },
                set: { if !$0 { explainingNotice = nil } }
            ),
            titleVisibility: .visible,
            presenting: explainingNotice
        ) { reason in
            Button(m7Copy(reason.actionKey)) {
                explainingNotice = nil
                dismissedNoticeReason = reason
                switch reason {
                case .service:
                    if cloud.hasPendingOperations {
                        cloud.flush()
                    }
                    Task { await loadCloud(reset: true) }
                case .permission:
                    pushRoute(.historyDeviceAccess)
                }
            }
            Button(m7Copy("history_device_restore_by_email")) {
                explainingNotice = nil
                dismissedNoticeReason = reason
                pushRoute(.historyEmailRecovery)
            }
            Button(m7Copy("history_device_close"), role: .cancel) {
                explainingNotice = nil
            }
        } message: { reason in
            Text(m7Copy(reason.detailKey))
        }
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
        let unordered = Array(merged.values)
        let entries = orderedEntries(unordered, for: section)
        return List {
            if importing { ProgressView() }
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
        .refreshable {
            if section == self.section {
                viewportOrderCache.reset(section: section)
                dismissedNoticeReason = nil
                await loadCloud(reset: true)
            }
        }
    }

    private func orderedEntries(_ entries: [HistoryStore.Entry], for section: Section) -> [HistoryStore.Entry] {
        viewportOrderCache.ordered(entries, for: section)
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

/// Floating notice bar mirroring Android `HistoryUnavailableBar` (`0501d8f16`),
/// styled with iOS 26 Liquid Glass where available.
struct HistoryUnavailableBarView: View {
    let reason: HistoryNoticeReason
    let copy: Module7Copy
    let onExplain: () -> Void
    let onDismiss: () -> Void

    var body: some View {
        HStack(spacing: 10) {
            Text(copy(reason.noticeKey))
                .font(.system(size: 13.5, weight: .medium))
                .foregroundStyle(Theme.v3Text1)
                .lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button(action: onExplain) {
                Text(copy("history_cloud_what_happened"))
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.v3TextAccent)
                    .padding(.horizontal, 6)
                    .frame(minHeight: 36)
            }
            .buttonStyle(.plain)

            Button(action: onDismiss) {
                Image(systemName: "xmark")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Theme.v3Text2)
                    .frame(width: 34, height: 34)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("history_device_close"))
        }
        .padding(.leading, 14)
        .padding(.trailing, 6)
        .padding(.vertical, 8)
        .modifier(HistoryUnavailableSurfaceModifier())
    }
}

private struct HistoryUnavailableSurfaceModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        } else {
            content
                .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Theme.v3CardHairline, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.12), radius: 8, y: 3)
        }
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
