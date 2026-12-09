import SwiftUI

struct ArtlistDetailView: View {
    let id: Int64
    @State private var model = ArtlistDetailModel()
    @State private var changes = ArtlistChanges.shared
    @State private var mute = MuteStore.shared
    @State private var related: [Artlist] = []
    @State private var editing: Artlist?
    @State private var confirmation: Confirmation?
    @State private var showConfirmation = false
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pushRoute) private var pushRoute

    private var params: ArtlistDetailModel.Parameters {
        .init(id: id, uid: changes.viewerUID, restriction: mute.hideR18 ? 0 : 2)
    }
    private var visible: [Illust] { mute.filter(model.works) }
    private struct LoadKey: Equatable {
        let parameters: ArtlistDetailModel.Parameters
        let revision: Int
    }

    private enum Confirmation {
        case delete(Artlist)
        case remove(Illust)
        var title: LocalizedKey {
            switch self {
            case .delete: .artlistDelete
            case .remove: .artlistRemove
            }
        }
    }

    var body: some View {
        let works = visible
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if let list = model.list {
                    ArtlistCard(list: list, header: true)
                    actions(list, first: works.first)
                    if list.uid != params.uid {
                        HStack {
                            NavigationLink(value: AppRoute.userProfile(list.uid)) { Label(list.ownerName, systemImage: "person") }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            CommunityFollowButton(target: list.uid)
                        }.padding(.horizontal, 16)
                    }
                    if !related.isEmpty {
                        Text(PlazaCopy(tag: l10n.activeTag).text("artlist_related_title")).font(.headline)
                        ScrollView(.horizontal) {
                            HStack {
                                ForEach(related) { entry in
                                    NavigationLink(value: AppRoute.artlistDetail(entry.id)) {
                                        ArtlistCard(list: entry).frame(width: 230)
                                    }.buttonStyle(.plain)
                                }
                            }
                        }.scrollIndicators(.hidden)
                    }
                    if !model.loading && model.error == nil && works.isEmpty && model.next == nil {
                        Text(l10n.t(list.workCount == 0 ? .artlistWorksEmpty : .artlistFilteredEmpty))
                            .multilineTextAlignment(.center)
                            .font(.subheadline)
                            .foregroundStyle(Theme.v3Text2)
                            .frame(maxWidth: .infinity)
                            .padding(.vertical, 30)
                    }
                } else if model.loading {
                    ProgressView().frame(maxWidth: .infinity).padding(48)
                }
                if let failure = model.mutationError {
                    Text(l10n.t(failure)).font(.footnote).foregroundStyle(Theme.v3Danger)
                }
                if !works.isEmpty {
                    worksGrid(works)
                }
                if let error = model.error {
                    InlineError(message: l10n.t(error)) {
                        Task { await model.retry(params) }
                    }
                } else if let next = model.next {
                    ProgressView()
                        .frame(maxWidth: .infinity).padding(12)
                        .task(id: next) { await model.loadMore(params) }
                } else if model.loading && model.list != nil {
                    ProgressView().frame(maxWidth: .infinity).padding(12)
                }
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.v3Bg)
        .navigationTitle(l10n.t(.artlistTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if let list = model.list {
                ToolbarItem(placement: .topBarTrailing) { menu(list) }
            }
        }
        .task(id: LoadKey(parameters: params, revision: changes.revision)) { await reload(clear: true) }
        .refreshable { await reload() }
        .scrollEdgeFeedback()
        .cardMenuHost()
        .sheet(item: $editing) { ArtlistEditor(list: $0) { _ in } }
        .alert(l10n.t(confirmation?.title ?? .artlistDelete), isPresented: $showConfirmation, presenting: confirmation) { operation in
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(l10n.t(operation.title), role: .destructive) { perform(operation) }
        } message: { operation in
            switch operation {
            case .delete(let list): Text(l10n.t(.artlistDeleteConfirm, list.name))
            case .remove(let work): Text(l10n.t(.artlistRemoveConfirm, work.title ?? ""))
            }
        }
    }

    private func reload(clear: Bool = false) async {
        let request = params
        if clear { related = [] }
        async let suggestions = ArtlistAPI().related(uid: request.uid, id: id, restriction: request.restriction)
        await model.reset(request)
        if let results = try? await suggestions, !Task.isCancelled, request == params {
            related = results
        }
    }

    private func actions(_ list: Artlist, first: Illust?) -> some View {
        VStack(spacing: 8) {
            if let first {
                Button(l10n.t(.artlistBrowse)) { pushRoute(.illustDetail(first.id)) }
                    .buttonStyle(ArtlistActionStyle(primary: true))
            }
            if list.uid == params.uid {
                Button(l10n.t(.artlistEdit)) { editing = list }
                    .buttonStyle(ArtlistActionStyle())
            } else {
                Button(l10n.t(list.saved ? .artlistCollected : .artlistCollect)) {
                    let request = params
                    Task {
                        await model.mutate {
                            try await ArtlistAPI().setSaved(!list.saved, uid: request.uid, id: id, restriction: request.restriction)
                        }
                    }
                }
                .buttonStyle(ArtlistActionStyle(primary: first == nil))
                .disabled(model.mutating)
            }
        }
        .padding(.horizontal, 16)
    }

    private func menu(_ list: Artlist) -> some View {
        Menu {
            ShareLink(item: list.shareURL) { Label(l10n.t(.artlistShare), systemImage: "square.and.arrow.up") }
            Button { pushRoute(.search) } label: {
                Label(l10n.t(.artlistMoreAdd), systemImage: "plus")
            }
            if list.uid == params.uid {
                Button { editing = list } label: { Label(l10n.t(.artlistEdit), systemImage: "pencil") }
                Button(role: .destructive) {
                    confirmation = .delete(list)
                    showConfirmation = true
                } label: {
                    Label(l10n.t(.artlistDelete), systemImage: "trash")
                }
            }
        } label: {
            Image(systemName: "ellipsis.circle")
        }
        .disabled(model.mutating)
    }

    private func worksGrid(_ works: [Illust]) -> some View {
        WaterfallGrid(items: works, columns: mute.waterfallColumns, spacing: 8,
                      estimatedRelativeHeight: { $0.waterfallImageHeightRatio }, aspectRatio: { $0.imageAspectRatio }) { work in
            NavigationLink(value: AppRoute.illustDetail(work.id)) {
                IllustWaterfallCell(illust: work)
            }
            .buttonStyle(.plain)
            .contextMenu {
                if model.list?.uid == params.uid {
                    Button {
                        let request = params
                        Task {
                            await model.mutate {
                                try await ArtlistAPI().edit(uid: request.uid, id: id, restriction: request.restriction, coverID: work.id)
                            }
                        }
                    } label: {
                        Label(l10n.t(.artlistSetCover), systemImage: "photo")
                    }
                    .disabled(model.mutating)
                    Button(role: .destructive) {
                        confirmation = .remove(work)
                        showConfirmation = true
                    } label: {
                        Label(l10n.t(.artlistRemove), systemImage: "trash")
                    }
                    .disabled(model.mutating)
                    Divider()
                }
                IllustCardMenuItems(illust: work) { works }
            }
        }
    }

    private func perform(_ operation: Confirmation) {
        let request = params
        Task {
            switch operation {
            case .delete(let list):
                guard list.uid == request.uid else { return }
                if await model.mutate({ try await ArtlistAPI().delete(uid: request.uid, id: id); return nil }) {
                    dismiss()
                }
            case .remove(let work):
                guard model.list?.uid == request.uid else { return }
                await model.mutate {
                    try await ArtlistAPI().remove(work.id, uid: request.uid, id: id, restriction: request.restriction)
                }
            }
        }
    }
}

@MainActor
@Observable
private final class ArtlistDetailModel {
    struct Parameters: Hashable {
        let id: Int64
        let uid: Int64
        let restriction: Int
    }

    var list: Artlist?
    var works: [Illust] = []
    var next: String?
    var loading = true
    var mutating = false
    var error: LocalizedKey?
    var mutationError: LocalizedKey?
    private var current: Parameters?
    private var request = UUID()

    func reset(_ params: Parameters) async {
        if current != params {
            works = []
            list = nil
        }
        current = params
        next = nil
        let id = UUID()
        request = id
        loading = true
        error = nil
        defer { if id == request { loading = false } }
        do {
            let api = ArtlistAPI()
            async let header = api.detail(uid: params.uid, id: params.id, restriction: params.restriction)
            async let workPage = api.works(uid: params.uid, id: params.id, restriction: params.restriction, cursor: nil)
            let (metadata, page) = try await (header, workPage)
            let mirrored = await BookmarkMirrorService.shared.bookmarkedAmong(contentType: .illust, targetIds: page.illusts.map(\.id))
            guard request == id, !Task.isCancelled, BookmarkMirrorService.loggedInUid() == params.uid else { return }
            list = metadata
            works = []
            append(page, mirrored: mirrored, cursor: nil, listID: params.id)
        } catch {
            if id == request, !Task.isCancelled { self.error = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
        }
    }

    func loadMore(_ params: Parameters) async {
        guard !loading, params == current, let cursor = next else { return }
        let id = request
        loading = true
        error = nil
        defer { if id == request { loading = false } }
        do {
            let page = try await ArtlistAPI().works(uid: params.uid, id: params.id, restriction: params.restriction, cursor: cursor)
            let mirrored = await BookmarkMirrorService.shared.bookmarkedAmong(contentType: .illust, targetIds: page.illusts.map(\.id))
            guard request == id, !Task.isCancelled, BookmarkMirrorService.loggedInUid() == params.uid else { return }
            append(page, mirrored: mirrored, cursor: cursor, listID: params.id)
        } catch {
            if request == id, !Task.isCancelled { self.error = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
        }
    }

    func retry(_ params: Parameters) async {
        if next == nil { await reset(params) } else { await loadMore(params) }
    }

    private func append(_ page: IllustResponse, mirrored: Set<Int64>, cursor: String?, listID: Int64) {
        var known = Set(works.map(\.id))
        works += page.illusts.filter { known.insert($0.id).inserted }.map {
            BookmarkMirrorMapper.withBookmarkedState($0, mirrored.contains($0.id) ? true : nil)
        }
        next = page.nextUrl.flatMap { value in
            value != cursor && ArtlistAPI.worksQuery(value, id: listID) != nil ? value : nil
        }
    }

    @discardableResult
    func mutate(_ action: () async throws -> Artlist?) async -> Bool {
        guard !mutating else { return false }
        mutating = true
        mutationError = nil
        defer { mutating = false }
        do {
            if let item = try await action() { list = item }
            ArtlistChanges.shared.revision += 1
            return true
        } catch {
            if !Task.isCancelled { mutationError = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
            return false
        }
    }
}

struct ArtlistEditor: View {
    let list: Artlist?
    let saved: (Artlist) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var l10n
    @State private var name: String
    @State private var description: String
    @State private var busy = false
    @State private var error: LocalizedKey?
    @State private var requestID = UUID()
    @State private var saveTask: Task<Void, Never>?
    @State private var uid = BookmarkMirrorService.loggedInUid()

    init(list: Artlist?, saved: @escaping (Artlist) -> Void) {
        self.list = list
        self.saved = saved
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
                let updated: Artlist
                if let list {
                    updated = try await api.edit(uid: uid, id: list.id, restriction: restriction, name: trimmed, description: about)
                } else {
                    let owner = KeychainTokenStore.shared.load()?.user?.name ?? ""
                    updated = try await api.create(uid: uid, name: trimmed, description: about, owner: owner, requestID: requestID)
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
