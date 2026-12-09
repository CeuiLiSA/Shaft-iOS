import SwiftUI

struct ArtlistSelection: Identifiable {
    let id = UUID()
    let workIDs: [Int64]
    let ownerUID = BookmarkMirrorService.loggedInUid()

    init(workIDs: [Int64]) {
        var seen = Set<Int64>()
        self.workIDs = Array(workIDs.filter { $0 > 0 && seen.insert($0).inserted }.prefix(1000))
    }
}

struct ArtlistCatalogView: View {
    let isMine: Bool
    var author: Int64? = nil
    var workID: Int64? = nil
    var selection: ArtlistSelection?
    @State private var scope: ArtlistScope
    @State private var feed = ArtlistCatalogModel()
    @State private var changes = ArtlistChanges.shared
    @State private var mute = MuteStore.shared
    @State private var showCreate = false
    @State private var target: Artlist?
    @State private var showConfirmation = false
    @State private var adding: Artlist?
    @State private var batchTask: Task<Void, Never>?
    @State private var completed = 0
    @State private var addError: LocalizedKey?
    @State private var addDone: String?
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.dismiss) private var dismiss

    init(isMine: Bool, selection: ArtlistSelection? = nil, author: Int64? = nil, workID: Int64? = nil) {
        self.isMine = isMine
        self.selection = selection
        self.author = author
        self.workID = workID
        _scope = State(initialValue: isMine || selection != nil ? .mine : .all)
    }

    private var params: ArtlistCatalogModel.Parameters {
        .init(scope: scope, restriction: mute.hideR18 ? 0 : 2,
              contains: workID ?? (selection?.workIDs.count == 1 ? selection?.workIDs.first : nil),
              author: author,
              uid: changes.viewerUID, revision: changes.revision)
    }
    private var isPicker: Bool { selection != nil }
    private var canCreate: Bool { isPicker || scope == .mine }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 12) {
                if isPicker {
                    Text(l10n.t(.artlistPublicHint))
                        .font(.subheadline)
                        .foregroundStyle(Theme.v3Text2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                } else if author == nil && workID == nil {
                    ScrollView(.horizontal) {
                        HStack {
                            ForEach(ArtlistScope.allCases, id: \.self) { option in
                                Button(option == .recommended ? PlazaCopy(tag: l10n.activeTag).text("artlist_recommended") : l10n.t(option.title)) {
                                    scope = option
                                }
                                .buttonStyle(.bordered)
                                .tint(option == scope ? .accentColor : .secondary)
                                .accessibilityAddTraits(option == scope ? .isSelected : [])
                                .frame(minHeight: 44)
                            }
                        }
                    }.scrollIndicators(.hidden)
                }
                if canCreate {
                    Button(l10n.t(.artlistCreate)) { showCreate = true }
                        .buttonStyle(ArtlistActionStyle(primary: feed.items.isEmpty))
                        .disabled(batchTask != nil)
                }
                if feed.loading && feed.items.isEmpty {
                    ArtlistLoadingCards()
                } else if feed.items.isEmpty && feed.error == nil {
                    emptyContent
                }
                ForEach(feed.items) { list in
                    if isPicker {
                        Button {
                            choose(list)
                        } label: {
                            ArtlistCard(list: list, picker: true)
                        }
                        .buttonStyle(.plain)
                        .disabled(batchTask != nil || list.containsWork == true)
                    } else {
                        NavigationLink(value: AppRoute.artlistDetail(list.id)) {
                            ArtlistCard(list: list)
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let error = feed.error {
                    InlineError(message: l10n.t(error)) { Task { await feed.loadMore(params) } }
                } else if let next = feed.next {
                    ProgressView()
                        .padding(12)
                        .task(id: next) { await feed.loadMore(params) }
                }
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.v3Bg)
        .navigationTitle(l10n.t(isPicker ? .artlistAdd : isMine ? .artlistMineTitle : .artlistTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if isPicker {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.t(.actionCancel)) { dismiss() }
                }
            }
        }
        .nativeScrollBar(.bottom, showsEdgeEffect: adding != nil || addDone != nil) {
            if adding != nil || addDone != nil { batchStatus }
        }
        .scrollEdgeFeedback()
        .task(id: params) { await feed.reset(params) }
        .refreshable { await feed.reset(params) }
        .sheet(isPresented: $showCreate) {
            ArtlistEditor(list: nil) { created in
                if !isPicker { pushRoute(.artlistDetail(created.id)) }
            }
        }
        .alert(l10n.t(.artlistAdd), isPresented: $showConfirmation, presenting: target) { list in
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(l10n.t(.artlistAdd)) { add(to: list) }
        } message: { list in
            Text(l10n.t(.artlistBulkConfirm, list.name))
        }
        .onDisappear { batchTask?.cancel() }
        .onChange(of: changes.viewerUID, initial: true) { _, uid in
            if let selection, selection.ownerUID != uid {
                batchTask?.cancel()
                dismiss()
            }
        }
    }

    private var emptyContent: some View {
        VStack(spacing: 14) {
            Text(l10n.t(scope == .saved ? .artlistSavedEmpty : scope == .mine ? .artlistEmpty : .artlistFilteredEmpty))
                .font(.subheadline)
                .multilineTextAlignment(.center)
                .foregroundStyle(Theme.v3Text2)
            if scope == .saved {
                Button(l10n.t(.artlistExplore)) { scope = .all }
                    .buttonStyle(ArtlistActionStyle())
            }
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 34)
    }

    private var batchStatus: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let adding, let selection {
                Text(String(format: l10n.t(.artlistBulkProgress), completed, selection.workIDs.count, adding.name))
                    .font(.subheadline.weight(.semibold))
                if let addError {
                    Text(l10n.t(addError)).font(.footnote).foregroundStyle(Theme.v3Danger)
                    Text(l10n.t(.artlistBulkRetry)).font(.footnote).foregroundStyle(Theme.v3Text2)
                } else {
                    ProgressView(value: Double(completed), total: Double(selection.workIDs.count))
                    Text(l10n.t(.artlistBulkRunningHint)).font(.footnote).foregroundStyle(Theme.v3Text2)
                }
            }
            if let addDone {
                Text(addDone).font(.subheadline.weight(.semibold))
                Button(l10n.t(.actionDone)) { dismiss() }.buttonStyle(ArtlistActionStyle(primary: true))
            }
        }
        .accessibilityElement(children: .contain)
        .frame(maxWidth: 720, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.vertical, 8)
        .frame(maxWidth: .infinity)
        .background(Theme.v3Bg.opacity(0.95))
    }

    private func choose(_ list: Artlist) {
        guard let selection, !selection.workIDs.isEmpty else { return }
        target = list
        if selection.workIDs.count == 1 || adding?.id == list.id {
            add(to: list)
        } else {
            showConfirmation = true
        }
    }

    private func add(to list: Artlist) {
        guard let selection, !selection.workIDs.isEmpty, batchTask == nil else { return }
        let uid = params.uid
        guard uid > 0, list.uid == uid, selection.ownerUID == uid else { return }
        let restriction = params.restriction
        let ids = selection.workIDs
        var batch = ArtlistBatch.load(uid: uid, target: list.id, ids: ids)
        batch.save(uid: uid)
        adding = list
        addError = nil
        addDone = nil
        completed = batch.completed
        batchTask = Task {
            defer { batchTask = nil }
            do {
                let api = ArtlistAPI()
                for index in batch.completed..<batch.ids.count {
                    try Task.checkCancellation()
                    _ = try await api.add(batch.ids[index], uid: uid, id: list.id, restriction: restriction)
                    batch.completed = index + 1
                    batch.save(uid: uid)
                    completed = batch.completed
                }
                batch.clear(uid: uid)
                changes.revision += 1
                adding = nil
                addDone = l10n.t(.artlistAddDone, list.name)
            } catch {
                if !Task.isCancelled { addError = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
                if completed > 0 { changes.revision += 1 }
            }
        }
    }
}

@MainActor
@Observable
private final class ArtlistCatalogModel {
    struct Parameters: Hashable {
        let scope: ArtlistScope
        let restriction: Int
        let contains: Int64?
        let author: Int64?
        let uid: Int64
        let revision: Int
    }

    var items: [Artlist] = []
    var next: Int64?
    var error: LocalizedKey?
    var loading = true
    private var request = UUID()
    private var current: Parameters?
    private var hasLoaded = false

    func reset(_ parameters: Parameters) async {
        let sameFeed = current.map { $0.scope == parameters.scope && $0.uid == parameters.uid && $0.restriction == parameters.restriction } ?? false
        current = parameters
        hasLoaded = false
        if !sameFeed { items = [] }
        next = nil
        await load(parameters, before: nil, replacing: true)
    }

    func loadMore(_ parameters: Parameters) async {
        guard parameters == current, !loading else { return }
        if !hasLoaded {
            await load(parameters, before: nil, replacing: true)
        } else if let next {
            await load(parameters, before: next, replacing: false)
        }
    }

    private func load(_ parameters: Parameters, before: Int64?, replacing: Bool) async {
        let id = UUID()
        request = id
        loading = true
        error = nil
        defer { if id == request { loading = false } }
        do {
            let page = try await ArtlistAPI().lists(uid: parameters.uid, scope: parameters.scope, before: before,
                                                   work: parameters.contains, restriction: parameters.restriction, author: parameters.author)
            guard id == request, !Task.isCancelled else { return }
            var seen = Set(replacing ? [] : items.map(\.id))
            let new = page.items.filter { seen.insert($0.id).inserted }
            if replacing { items = new } else { items += new }
            next = page.nextBefore == before ? nil : page.nextBefore
            hasLoaded = true
        } catch {
            if id == request, !Task.isCancelled { self.error = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
        }
    }
}

private struct ArtlistBatch: Codable {
    let target: Int64
    let ids: [Int64]
    var completed = 0

    static func load(uid: Int64, target: Int64, ids: [Int64]) -> Self {
        if let data = UserDefaults.standard.data(forKey: key(uid)),
           let saved = try? JSONDecoder().decode(Self.self, from: data),
           saved.target == target, saved.completed >= 0, saved.completed <= saved.ids.count,
           Set(saved.ids) == Set(ids) { return saved }
        return Self(target: target, ids: ids)
    }

    func save(uid: Int64) {
        if let data = try? JSONEncoder().encode(self) { UserDefaults.standard.set(data, forKey: Self.key(uid)) }
    }
    func clear(uid: Int64) { UserDefaults.standard.removeObject(forKey: Self.key(uid)) }
    private static func key(_ uid: Int64) -> String { "artlist_batch_\(uid)" }
}

struct ArtlistCard: View {
    let list: Artlist
    var header = false
    var picker = false
    @Environment(OnboardingStore.self) private var l10n
    @State private var mute = MuteStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            PixivAsyncImage(url: coverURL, contentMode: .fill, showsProgress: false, placeholder: Theme.v3Surface2)
                .frame(height: header ? 180 : 150)
                .frame(maxWidth: .infinity)
                .clipShape(.rect(cornerRadius: 17))
                .accessibilityHidden(true)
            Text(list.name)
                .font(.montserratBold(header ? 26 : 19, relativeTo: .title3))
                .lineLimit(header ? nil : 2)
                .foregroundStyle(Theme.v3Text1)
            Text(l10n.t(.artlistCreator, list.ownerName.isEmpty ? l10n.t(.artlistCreatorUID, String(list.uid)) : list.ownerName))
                .font(.subheadline.weight(.medium))
                .foregroundStyle(Theme.v3Text2)
            if !list.description.isEmpty {
                Text(list.description)
                    .font(.subheadline)
                    .foregroundStyle(Theme.v3Text2)
                    .lineSpacing(3)
                    .lineLimit(header ? nil : 2)
            }
            Text(String(format: l10n.t(.artlistCounts), list.workCount, list.saveCount))
                .font(.footnote.weight(.medium))
                .foregroundStyle(Theme.v3Text2)
            if let count = list.overlapCount, count > 0 {
                Text(PlazaCopy(tag: l10n.activeTag).format("artlist_overlap_badge", String(count)))
                    .font(.footnote).foregroundStyle(Theme.v3TextAccent)
            }
            if picker {
                Text(l10n.t(list.containsWork == true ? .artlistAdded : .artlistAdd))
                    .font(.subheadline.weight(.semibold)).foregroundStyle(Theme.v3TextAccent)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(header ? Color.clear : Theme.v3Surface1, in: .rect(cornerRadius: 22))
        .contentShape(.rect(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }

    private var coverURL: URL? {
        guard let cover = list.cover, !mute.isIllustMuted(cover.id),
              !mute.filter([cover]).isEmpty else { return nil }
        return cover.imageUrls?.medium.flatMap(URL.init(string:))
    }
}

struct ArtlistActionStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .multilineTextAlignment(.center)
            .padding(.horizontal, 18)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: 48)
            .foregroundStyle(primary ? Color.white : Theme.v3TextAccent)
            .background(primary ? Theme.brand : Theme.brand.opacity(0.12), in: .capsule)
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
    }
}

private struct ArtlistLoadingCards: View {
    var body: some View {
        ForEach(0..<2) { _ in
            VStack(alignment: .leading, spacing: 12) {
                RoundedRectangle(cornerRadius: 17).frame(height: 150)
                RoundedRectangle(cornerRadius: 4).frame(width: 150, height: 19)
                RoundedRectangle(cornerRadius: 4).frame(width: 90, height: 12)
            }
            .foregroundStyle(Theme.v3Surface2)
            .padding(16)
            .background(Theme.v3Surface1, in: .rect(cornerRadius: 22))
            .accessibilityHidden(true)
        }
    }
}
