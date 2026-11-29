import SwiftUI

struct HighlightCollection: Codable, Identifiable, Sendable {
    let id: String
    let date: Date
    let title: String
    let route: AppRoute?
    let illusts: [Illust]
}

actor HighlightsStore {
    static let shared = HighlightsStore()
    let folder: URL

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Highlights", directoryHint: .isDirectory)) {
        self.folder = folder
    }

    func list(_ uid: Int64) throws -> [HighlightCollection] {
        let url = file(uid)
        guard FileManager.default.fileExists(atPath: url.path) else { return [] }
        return try JSONDecoder().decode([HighlightCollection].self, from: Data(contentsOf: url))
    }

    func save(_ illusts: [Illust], uid: Int64, title: String, key: String, route: AppRoute? = nil) throws {
        guard !illusts.isEmpty else { return }
        var seen = Set<Int64>()
        let items = illusts.filter { seen.insert($0.id).inserted }
        var saved = try list(uid)
        saved.removeAll { $0.id == key }
        saved.insert(.init(id: key, date: .now, title: title, route: route, illusts: items), at: 0)
        try write(saved, uid: uid)
    }

    func remove(_ id: String, uid: Int64) throws {
        let items = try list(uid).filter { $0.id != id }
        try write(items, uid: uid)
    }

    private func write(_ items: [HighlightCollection], uid: Int64) throws {
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try JSONEncoder().encode(items).write(to: file(uid), options: .atomic)
    }

    private func file(_ uid: Int64) -> URL { folder.appending(path: "\(uid).json") }
}

struct HighlightsView: View {
    let owner: Int64
    @Environment(OnboardingStore.self) private var l10n
    @State private var groups: [HighlightCollection] = []
    @State private var loaded = false
    @State private var error = false
    @State private var pendingDelete: HighlightCollection?
    @State private var confirmsDelete = false

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if error {
                    InlineError(message: l10n.t(.accountRequestFailed)) { Task { await load() } }
                } else if !loaded {
                    ProgressView()
                } else if groups.isEmpty {
                    ContentUnavailableView(l10n.t(.drawerHighlightsEmpty), systemImage: "crown")
                }
                ForEach(groups) { group in
                    NavigationLink {
                        HighlightsWorksView(group: group)
                    } label: {
                        VStack(alignment: .leading, spacing: 8) {
                            HStack(spacing: 4) {
                                ForEach(group.illusts.prefix(3)) { work in
                                    Color.clear
                                        .aspectRatio(1, contentMode: .fit)
                                        .overlay {
                                            PixivAsyncImage(url: (work.imageUrls?.squareMedium ?? work.imageUrls?.medium).flatMap(URL.init(string:)))
                                        }
                                        .clipped()
                                }
                            }
                            .clipShape(.rect(cornerRadius: 12))
                            Text(group.title)
                                .font(.montserratBold(17))
                                .foregroundStyle(Theme.v3Text1)
                            Text(group.date, format: .dateTime.year().month().day())
                                .font(.subheadline)
                                .foregroundStyle(Theme.v3Text2)
                        }
                        .padding(12)
                        .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
                    }
                    .buttonStyle(.plain)
                    .contextMenu {
                        Button(l10n.t(.snapshotDelete), systemImage: "trash", role: .destructive) {
                            pendingDelete = group
                            confirmsDelete = true
                        }
                    }
                }
            }
            .frame(maxWidth: 720)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.v3Bg)
        .navigationTitle(l10n.t(.drawerHighlights))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: owner) { await load() }
        .confirmationDialog(l10n.t(.drawerHighlightDelete), isPresented: $confirmsDelete, titleVisibility: .visible) {
            Button(l10n.t(.snapshotDelete), role: .destructive) {
                guard let group = pendingDelete else { return }
                Task {
                    do { try await HighlightsStore.shared.remove(group.id, uid: owner); await load() }
                    catch { self.error = true }
                }
            }
        }
    }

    private func load() async {
        do { groups = try await HighlightsStore.shared.list(owner); error = false }
        catch { self.error = true }
        loaded = true
    }
}

private struct HighlightsWorksView: View {
    let group: HighlightCollection
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        IllustWaterfallList(illusts: group.illusts, isLoading: false, errorMessage: nil, onRefresh: {})
            .navigationTitle(group.title)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                if let route = group.route {
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink(value: route) {
                            Label(l10n.t(.detailSeeMore), systemImage: "arrow.up.forward.app")
                        }
                    }
                }
            }
    }
}

struct SaveHighlightsButton: View {
    let works: [Illust]
    let key: String
    let title: String
    let route: AppRoute
    @Environment(OnboardingStore.self) private var l10n
    @State private var notice: LocalizedKey?

    var body: some View {
        Button {
            let uid = InteractionStore.shared.ownerUid
            Task {
                do {
                    try await HighlightsStore.shared.save(works, uid: uid, title: title, key: key, route: route)
                    notice = .drawerHighlightSaved
                } catch { notice = .accountRequestFailed }
            }
        } label: {
            Label(l10n.t(.drawerHighlightSave), systemImage: "crown")
        }
        .disabled(works.isEmpty)
        .alert(notice.map(l10n.t) ?? "", isPresented: Binding(get: { notice != nil }, set: { if !$0 { notice = nil } })) {
            Button(l10n.t(.actionDone)) {}
        }
    }
}
