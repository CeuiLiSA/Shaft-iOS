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
    @State private var filter = ArtlistBrowseFilter()
    @State private var searchFilter = ArtlistBrowseFilter(sort: "relevance")
    @State private var searching = false
    @State private var input = ""
    @State private var history: [String] = []
    @State private var groups: [ArtlistGroup] = []
    @State private var manageGroups = false
    @State private var assign: Artlist?
    @State private var bookmarks: Artlist?
    @State private var folderPickerSnapshot: FolderItemSnapshot?
    @Namespace private var searchAnimation
    @FocusState private var focused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var copy: ArtlistCopy { .init(tag: l10n.activeTag) }
    private var historyKey: String { "artlist.search.\(changes.viewerUID)" }
    private var personal: Bool { !searching && (scope == .mine || scope == .saved) }
    private var activeFilter: Binding<ArtlistBrowseFilter> { searching ? $searchFilter : $filter }
    @State private var changes = ArtlistChanges.shared
    @State private var mute = MuteStore.shared
    @State private var showCreate = false
    @State private var editing: Artlist?
    @State private var quickError: LocalizedKey?
    @State private var dockHidden = false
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

    init(isMine: Bool, selection: ArtlistSelection? = nil, author: Int64? = nil, workID: Int64? = nil, initialScope: ArtlistScope = .all) {
        self.isMine = isMine
        self.selection = selection
        self.author = author
        self.workID = workID
        _scope = State(initialValue: isMine || selection != nil ? .mine : initialScope)
    }

    private var params: ArtlistCatalogModel.Parameters {
        var query = activeFilter.wrappedValue
        if mute.hideR18 && !personal && !isPicker { query.rating = "sfw" }
        return .init(scope: searching ? .all : scope, filter: query, restriction: mute.hideR18 ? 0 : 2,
              contains: workID ?? (selection?.workIDs.count == 1 ? selection?.workIDs.first : nil),
              author: author,
              uid: changes.viewerUID, revision: changes.revision)
    }
    private var isPicker: Bool { selection != nil }
    private var showFilters: Bool { !isPicker && author == nil && workID == nil }
    private var showDock: Bool { showFilters && !searching && !dockHidden && changes.viewerUID > 0 }
    private var displayedItems: [Artlist] {
        if !searching && scope == .saved { return feed.items.filter { changes.applyingSave(to: $0).saved } }
        if mute.hideR18 && !personal && !isPicker { return feed.items.filter { $0.isNsfw != true } }
        return feed.items
    }
    private var title: String { l10n.t(isPicker ? .artlistAdd : isMine ? .artlistMineTitle : .artlistTitle) }

    var body: some View {
        GeometryReader { geometry in
            ScrollView {
                LazyVStack(spacing: 12) {
                    if searching && searchFilter.text.isEmpty {
                        searchLanding
                    } else if feed.loading && displayedItems.isEmpty {
                        ForEach(0..<3) { _ in ArtlistLoadingCard(picker: isPicker) }
                    } else if displayedItems.isEmpty {
                        emptyState.frame(minHeight: max(240, geometry.size.height - (showFilters ? 120 : 80)))
                    }
                    ForEach(searching && searchFilter.text.isEmpty ? [] : displayedItems) { list in
                        if isPicker {
                            Button { choose(list) } label: { ArtlistCard(list: list, picker: true) }
                                .buttonStyle(PlazaPressStyle())
                                .disabled(batchTask != nil || list.containsWork == true)
                        } else {
                            let resolved = changes.applyingSave(to: list)
                            ArtlistBrowseCard(list: resolved, showCurator: author == nil,
                                              viewer: changes.viewerUID, busy: changes.saving.contains(list.id),
                                              quickAction: changes.viewerUID > 0 ? { quickAction(list) } : nil)
                                .contextMenu {
                                    if changes.viewerUID > 0 && (resolved.uid == changes.viewerUID || resolved.saved) {
                                        Button(copy.text("artlist_group_assign_title")) { assign = resolved }
                                    }
                                    if changes.viewerUID > 0 {
                                        Button(FolderCopy(tag: l10n.activeTag)("folders_add_to_folder")) {
                                            folderPickerSnapshot = FolderItemSnapshot.fromArtlist(resolved, currentUid: changes.viewerUID)
                                        }
                                    }
                                    if changes.viewerUID > 0 && resolved.uid == changes.viewerUID {
                                        Button(copy.text("artlist_quick_add_bookmarks")) { bookmarks = resolved }
                                    }
                                }
                        }
                    }
                    if searching && searchFilter.text.isEmpty {
                        EmptyView()
                    } else if !displayedItems.isEmpty, let error = feed.error {
                        InlineError(message: l10n.t(error)) { Task { await feed.loadMore(params) } }
                    } else if let next = feed.next, feed.error == nil {
                        ProgressView()
                            .padding(12)
                            .task(id: next) { await feed.loadMore(params) }
                    }
                }
                .frame(maxWidth: 720)
                .padding(.horizontal, 16)
                .padding(.top, showFilters ? 10 : 6)
                .padding(.bottom, showFilters ? 84 : 12)
                .frame(maxWidth: .infinity)
            }
            .id(params.scope.rawValue + params.filter.text)
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { old, new in
                if new <= 3 { dockHidden = false }
                else if abs(new - old) > 1 { dockHidden = new > old }
            }
            .refreshable { if !searching || !searchFilter.text.isEmpty { await feed.reset(params) } }
        }
        .background(Theme.v3Bg)
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .nativeScrollBar(.top) { topBar }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if isPicker {
                VStack(spacing: 0) {
                    if adding != nil || addDone != nil { batchStatus }
                    Button(l10n.t(.artlistCreate)) { showCreate = true }
                        .buttonStyle(ArtlistActionStyle(primary: true))
                        .disabled(batchTask != nil)
                        .padding(.horizontal, 16).padding(.vertical, 8)
                }
                .background(Theme.v3Bg)
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if showDock {
                Button { showCreate = true } label: {
                    Label(l10n.t(.artlistCreate), systemImage: "plus")
                }
                .buttonStyle(ArtlistDockButtonStyle(primary: true))
                .padding(6)
                .background(.regularMaterial, in: Capsule())
                .padding(.trailing, 16).padding(.bottom, 16)
            }
        }
        .task(id: params) {
            if !searching || !searchFilter.text.isEmpty { await feed.reset(params) }
        }
        .task(id: [changes.viewerUID, Int64(changes.revision)]) {
            history = UserDefaults.standard.stringArray(forKey: historyKey) ?? []
            if changes.viewerUID > 0 {
                let result = try? await ArtlistAPI().groups(uid: changes.viewerUID)
                if !Task.isCancelled, let result { groups = result }
            }
        }
        .onChange(of: groups) { _, values in
            if let id = filter.group, id > 0, !values.contains(where: { $0.id == id }) { filter.group = nil }
        }
        .onChange(of: mute.hideR18) { _, _ in filter.rating = "all"; searchFilter.rating = "all" }
        .sheet(isPresented: $manageGroups) { ArtlistGroupManager(uid: changes.viewerUID, groups: $groups) }
        .sheet(item: $assign) { ArtlistGroupAssignment(list: $0, uid: changes.viewerUID) }
        .sheet(item: $bookmarks) { ArtlistBookmarkPicker(list: $0, uid: changes.viewerUID) }
        .sheet(item: $folderPickerSnapshot) { ItemFolderPickerSheet(snapshot: $0) }
        .sheet(isPresented: $showCreate) {
            ArtlistEditor(list: nil) { created in
                if !isPicker { pushRoute(.artlistDetail(created.id)) }
            }
        }
        .sheet(item: $editing) { ArtlistEditor(list: $0) { _ in } }
        .alert(title, isPresented: Binding(get: { quickError != nil }, set: { if !$0 { quickError = nil } })) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
        } message: {
            if let quickError { Text(l10n.t(quickError)) }
        }
        .alert(l10n.t(.artlistAdd), isPresented: $showConfirmation, presenting: target) { list in
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(l10n.t(.artlistAdd)) { add(to: list) }
        } message: { list in
            Text(l10n.t(.artlistBulkConfirm, list.name))
        }
        .onDisappear { batchTask?.cancel() }
        .onChange(of: changes.viewerUID, initial: true) { previous, uid in
            if let selection, selection.ownerUID != uid {
                batchTask?.cancel()
                dismiss()
            }
            guard previous != uid else { return }
            manageGroups = false
            assign = nil
            bookmarks = nil
            editing = nil
            showCreate = false
            history = UserDefaults.standard.stringArray(forKey: historyKey) ?? []
            groups = []
            filter = .init()
            searchFilter = .init(sort: "relevance")
            searching = false
            input = ""
        }
    }

    private var topBar: some View {
        VStack(spacing: 0) {
            if searching {
                HStack(spacing: 10) {
                    HStack(spacing: 8) {
                        Image(systemName: "magnifyingglass")
                        TextField(copy.text("artlist_search_hint"), text: $input)
                            .focused($focused).submitLabel(.search).onSubmit { submit(input) }
                            .textInputAutocapitalization(.never).autocorrectionDisabled()
                        if !input.isEmpty {
                            Button { input = ""; searchFilter.text = "" } label: { Image(systemName: "xmark.circle.fill") }
                        }
                    }.font(.subheadline).padding(.horizontal, 14).frame(minHeight: 42)
                        .background(ArtlistPalette.card, in: Capsule()).matchedGeometryEffect(id: "search", in: searchAnimation)
                    Button(copy.text("artlist_search_cancel")) { setSearch(false) }
                }.padding(.horizontal, 16).padding(.vertical, 6)
            } else {
                HStack(spacing: 4) {
                    Button { dismiss() } label: { catalogToolbarIcon { Image(systemName: "chevron.left") } }
                        .accessibilityLabel(copy.text("artlist_detail_back")).accessibilityIdentifier("artlist-catalog-back")
                    if !showFilters {
                        PlazaText(value: title, size: 20, weight: 700).lineLimit(1).accessibilityAddTraits(.isHeader)
                        Spacer(minLength: 4)
                    }
                    if showFilters {
                        Button { setSearch(true) } label: {
                            HStack(spacing: 8) {
                                Image(systemName: "magnifyingglass")
                                PlazaText(value: copy.text("artlist_search_action"), size: 13, weight: 500, color: Theme.v3Text2)
                            }.font(.subheadline).foregroundStyle(Theme.v3Text2)
                                .padding(.horizontal, 14).frame(maxWidth: .infinity, minHeight: 36, alignment: .leading)
                                .background(ArtlistPalette.primary.opacity(0.08), in: Capsule())
                                .overlay { Capsule().strokeBorder(ArtlistPalette.hairline) }
                                .matchedGeometryEffect(id: "search", in: searchAnimation)
                        }.accessibilityLabel(copy.text("artlist_search_action"))
                        if changes.viewerUID > 0 {
                            NavigationLink(value: AppRoute.communityInbox) {
                                catalogToolbarIcon { Image(systemName: "bell.fill") }
                            }.accessibilityLabel(PlazaCopy(tag: l10n.activeTag).text("community_notifications"))
                        }
                    }
                }.foregroundStyle(Theme.v3Text1).padding(.horizontal, 8).frame(height: 52).buttonStyle(PlazaPressStyle())
                if showFilters {
                    VaultTabs(titles: ArtlistScope.allCases.map { $0 == .recommended ? copy.text("artlist_recommended") : l10n.t($0.title) },
                              index: Binding(get: { ArtlistScope.allCases.firstIndex(of: scope) ?? 0 }, set: { i in
                                  scope = ArtlistScope.allCases[i]
                                  filter = .init()
                                  dockHidden = false
                              }), compact: true).overlay(alignment: .bottom) { Divider() }
                        .transition(.move(edge: .top).combined(with: .opacity))
                }
            }
            if showFilters || isPicker {
                if !searching || !searchFilter.text.isEmpty { subfilters }
            }
            if isPicker {
                PlazaText(value: l10n.t(.artlistPublicHint), size: 13, color: Theme.v3Text2, lineHeight: 19.2)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(12)
                    .background(ArtlistPalette.primary.opacity(0.08), in: .rect(cornerRadius: 16))
                    .padding(.horizontal, 16).padding(.bottom, 6)
            }
        }
        .frame(maxWidth: .infinity)
        .background {
            Theme.v3Bg
                .overlay(alignment: .bottom) { Rectangle().fill(Theme.v3PageDivider).frame(height: 0.5) }
                .ignoresSafeArea(edges: .top)
        }
    }

    private func catalogToolbarIcon<Content: View>(@ViewBuilder icon: () -> Content) -> some View {
        icon().frame(width: 38, height: 38)
            .nativeToolbarGlassCircle()
            .frame(width: 48, height: 48).contentShape(Rectangle())
    }

    private func setSearch(_ enabled: Bool) {
        withAnimation(reduceMotion ? nil : .spring(duration: 0.36, bounce: 0.16)) {
            searching = enabled
            input = ""
            searchFilter = .init(sort: "relevance")
        }
        focused = enabled
    }

    private func submit(_ raw: String) {
        let text = String(raw.trimmingCharacters(in: .whitespacesAndNewlines).unicodeScalars.prefix(80))
        input = text
        searchFilter.text = text
        focused = false
        guard !text.isEmpty else { return }
        history = [text] + history.filter { $0 != text }.prefix(19)
        UserDefaults.standard.set(history, forKey: historyKey)
    }

    private var searchLanding: some View {
        VStack(alignment: .leading, spacing: 12) {
            if history.isEmpty {
                Text(copy.text("artlist_search_empty_prompt")).foregroundStyle(.secondary).padding(.vertical, 24)
            } else {
                HStack {
                    Text(copy.text("artlist_search_recent")).font(.headline)
                    Spacer()
                    Button(copy.text("artlist_search_clear_history")) {
                        history = []
                        UserDefaults.standard.removeObject(forKey: historyKey)
                    }.font(.footnote)
                }
                FlowLayout(spacing: 8) {
                    ForEach(history, id: \.self) { term in
                        Button(term) { submit(term) }.buttonStyle(.bordered).buttonBorderShape(.capsule)
                    }
                }
            }
        }.frame(maxWidth: .infinity, alignment: .leading).padding(.top, 12)
    }

    private var subfilters: some View {
        VStack(spacing: 0) {
            if !mute.hideR18 || searching || scope == .all || (personal && changes.viewerUID > 0) {
                VaultControlRow(vertical: 7) {
                    if searching, let total = feed.total {
                        Text(copy.format("artlist_search_result_count", String(total))).font(.caption).fixedSize()
                    }
                    if !mute.hideR18 {
                        Picker("", selection: activeFilter.rating) {
                            ForEach(["all","sfw","nsfw"], id: \.self) { Text(copy.text("artlist_rating_" + $0)) }
                        }.pickerStyle(.segmented).fixedSize()
                    }
                    Spacer(minLength: 0)
                    if searching || scope == .all {
                        Menu {
                            Picker("", selection: activeFilter.sort) {
                                ForEach(searching ? ["relevance","recent","popular","updated"] : ["recent","popular","updated"], id: \.self) {
                                    Text(copy.text("artlist_sort_" + $0))
                                }
                            }
                        } label: {
                            HStack(spacing: 5) {
                                Image(systemName: "arrow.up.arrow.down")
                                Text(copy.text("artlist_sort_" + activeFilter.wrappedValue.sort))
                                Image(systemName: "chevron.down").font(.caption2)
                            }
                        }.modifier(ArtlistFilterCapsule())
                    } else if personal && changes.viewerUID > 0 {
                        Button { manageGroups = true } label: {
                            Label(copy.text("artlist_group_manage"), systemImage: "folder.fill")
                        }.modifier(ArtlistFilterCapsule())
                    }
                }
            }
            if personal && !groups.isEmpty {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ArtlistFilterPill(title: copy.text("artlist_group_all"), selected: filter.group == nil) { filter.group = nil }
                        ArtlistFilterPill(title: copy.text("artlist_group_ungrouped"), selected: filter.group == 0) { filter.group = 0 }
                        ForEach(groups) { group in
                            ArtlistFilterPill(title: (group.isNsfw ? "● " : "") + group.name, selected: filter.group == group.id) {
                                filter.group = group.id
                                filter.rating = "all"
                            }
                        }
                    }.padding(.horizontal, 16).frame(minHeight: 44)
                }.scrollIndicators(.hidden)
            }
        }
    }

    private struct ArtlistFilterCapsule: ViewModifier {
        func body(content: Content) -> some View {
            content.font(.caption.bold()).foregroundStyle(Theme.v3Text1).fixedSize()
                .padding(.horizontal, 12).frame(minHeight: 32)
                .background(ArtlistPalette.primary.opacity(0.08), in: Capsule())
                .overlay { Capsule().strokeBorder(ArtlistPalette.hairline) }
        }
    }

    private var emptyState: some View {
        let message = feed.error.map { l10n.t($0) }
            ?? (searching ? copy.format("artlist_search_empty", searchFilter.text) : l10n.t(scope == .saved ? .artlistSavedEmpty : scope == .mine ? .artlistEmpty : .artlistFilteredEmpty))
        return PlazaStateView(text: message, error: feed.error != nil,
                              actionTitle: feed.error != nil ? l10n.t(.actionRetry) : scope == .saved ? l10n.t(.artlistExplore) : nil) {
            if feed.error != nil { Task { await feed.loadMore(params) } }
            else { scope = .all }
        }
    }

    private func quickAction(_ list: Artlist) {
        if list.uid == changes.viewerUID { editing = list; return }
        Task {
            do {
                try await changes.toggleSave(list, restriction: params.restriction)
                if scope == .saved, !changes.applyingSave(to: list).saved {
                    feed.items.removeAll { $0.id == list.id }
                }
            } catch {
                if !Task.isCancelled { quickError = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
            }
        }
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
        let filter: ArtlistBrowseFilter
        let restriction: Int
        let contains: Int64?
        let author: Int64?
        let uid: Int64
        let revision: Int
    }

    var items: [Artlist] = []
    var next: Int64?
    var total: Int?
    private var usesOffset = false
    var error: LocalizedKey?
    var loading = true
    private var request = UUID()
    private var current: Parameters?
    private var hasLoaded = false

    func reset(_ parameters: Parameters) async {
        let sameFeed = current.map {
            $0.scope == parameters.scope && $0.uid == parameters.uid && $0.restriction == parameters.restriction
                && $0.filter == parameters.filter && $0.contains == parameters.contains && $0.author == parameters.author
        } ?? false
        current = parameters
        hasLoaded = false
        if !sameFeed { items = [] }
        next = nil
        total = nil
        usesOffset = false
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
                                                   work: parameters.contains, restriction: parameters.restriction, author: parameters.author,
                                                   filter: parameters.filter, offset: usesOffset)
            guard id == request, !Task.isCancelled else { return }
            var seen = Set(replacing ? [] : items.map(\.id))
            let new = page.items.filter { seen.insert($0.id).inserted }
            if replacing { items = new } else { items += new }
            total = page.totalCount ?? total
            usesOffset = page.nextOffset != nil
            let cursor = page.nextOffset ?? page.nextBefore
            next = cursor == before || (page.nextOffset ?? 0) > 5000 ? nil : cursor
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
    var picker = false
    @Environment(OnboardingStore.self) private var language

    var body: some View {
        HStack(spacing: 12) {
            ArtlistCoverDeck(list: list, size: 64, corner: 14, picker: true)
            VStack(alignment: .leading, spacing: 4) {
                PlazaText(value: list.name, size: 15.5, weight: 700).lineLimit(2)
                if !list.description.isEmpty {
                    PlazaText(value: list.description, size: 12.5, color: Theme.v3Text2).lineLimit(1)
                }
                PlazaText(value: String(format: language.t(.artlistCounts), list.workCount, list.saveCount),
                          size: 12, weight: 500, color: Theme.v3Text2).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if picker {
                PlazaText(value: language.t(list.containsWork == true ? .artlistAdded : .artlistAdd),
                          size: 12, weight: 600, color: ArtlistPalette.accent)
                    .lineLimit(1).padding(.horizontal, 10).padding(.vertical, 6)
                    .background(ArtlistPalette.primary.opacity(0.14), in: Capsule())
            }
        }
        .padding(12)
        .frame(minHeight: 88)
        .background(ArtlistPalette.card, in: .rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5) }
        .contentShape(.rect(cornerRadius: 22))
        .accessibilityElement(children: .combine)
    }
}

struct ArtlistBrowseCard: View {
    let list: Artlist
    var gallery = false
    var stageHeight: CGFloat = 124
    var showCurator = true
    let viewer: Int64
    let busy: Bool
    var quickAction: (() -> Void)?
    @Environment(OnboardingStore.self) private var language

    private var copy: ArtlistCopy { .init(tag: language.activeTag) }
    private var owned: Bool { viewer > 0 && viewer == list.uid }
    private var author: String { list.ownerName.isEmpty ? language.t(.artlistCreatorUID, String(list.uid)) : list.ownerName }

    var body: some View {
        VStack(spacing: 0) {
            stage
            if !gallery, !list.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                NavigationLink(value: AppRoute.artlistDetail(list.id)) {
                    ArtlistNote(text: list.description)
                        .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, showCurator ? 2 : 13)
                }.buttonStyle(.plain)
            }
            if showCurator { footer }
        }
        .background(ArtlistPalette.card)
        .clipShape(.rect(cornerRadius: 22))
        .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5).allowsHitTesting(false) }
    }

    private var stage: some View {
        HStack(alignment: .top, spacing: 0) {
            NavigationLink(value: AppRoute.artlistDetail(list.id)) {
                HStack(spacing: gallery ? 11 : 13) {
                    ArtlistCoverDeck(list: list, size: gallery ? 92 : 84, corner: 16)
                    identity.frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.leading, gallery ? 13 : 14)
                .padding(.vertical, gallery ? 12 : 18)
                .frame(minHeight: gallery ? stageHeight : 118)
                .contentShape(Rectangle())
            }
            .buttonStyle(PlazaPressStyle())
            .accessibilityIdentifier("artlist-open-\(list.id)")
            if let quickAction {
                ArtlistQuickAction(owned: owned, saved: list.saved, busy: busy, action: quickAction)
                    .accessibilityIdentifier("artlist-quick-\(list.id)")
                    .padding(.top, gallery ? 12 : 13)
            }
        }
        .padding(.trailing, quickAction != nil ? (gallery ? 4 : 6) : 13)
        .background { ArtlistStage(url: artlistCoverURL(list)) }
    }

    private var identity: some View {
        VStack(alignment: .leading, spacing: gallery ? 6 : 9) {
            PlazaText(value: list.name, size: gallery ? 15.5 : 16.5, weight: 700, color: .white,
                      lineHeight: gallery ? 19.2 : 20.5)
                .lineLimit(2).shadow(color: .black.opacity(0.32), radius: 3, y: 1)
            FlowLayout(spacing: 7) {
                ArtlistGlassBadge(title: badge)
                if list.isNsfw == true {
                    ArtlistGlassBadge(title: copy.text("artlist_badge_nsfw"))
                        .background(Color(hex: 0x9B153C).opacity(0.8), in: Capsule())
                }
                if let group = list.groupName { ArtlistGlassBadge(title: group) }
                if let date = list.updatedAt ?? list.createdAt, date > 0 {
                    let formatter = RelativeDateTimeFormatter()
                    let time = Date(timeIntervalSince1970: date / 1000)
                    let _ = formatter.locale = language.currentLocale
                    let relative = formatter.localizedString(for: time, relativeTo: Date())
                    PlazaText(value: gallery ? relative : copy.format("artlist_detail_updated_ago", relative),
                              size: gallery ? 10.5 : 11, weight: 500, color: .white.opacity(0.84)).lineLimit(1)
                }
            }
            PlazaText(value: metrics, size: gallery ? 12 : 12.5, weight: 500, color: .white.opacity(0.88))
                .lineLimit(2)
        }
        .multilineTextAlignment(.leading)
    }

    private var metrics: String {
        let works = artlistMetric(list.workCount)
        let saves = artlistMetric(list.saveCount)
        return "\(works) \(copy.text("artlist_detail_unit_works"))  ·  \(saves) \(copy.text("artlist_detail_unit_saves"))"
    }

    private var badge: String {
        if let overlap = list.overlapCount, overlap > 0 { return copy.format("artlist_overlap_badge", String(overlap)) }
        if owned { return language.t(.artlistMineTitle) }
        if gallery, list.highlightReason == "trending" { return copy.text("artlist_discover_badge_trending") }
        if gallery, list.highlightReason == "fresh" { return copy.text("artlist_discover_badge_fresh") }
        return copy.format("artlist_detail_id_badge", String(list.id))
    }

    private var footer: some View {
        NavigationLink(value: AppRoute.userProfile(list.uid)) {
            HStack(spacing: gallery ? 7 : 8) {
                ArtlistAvatar(name: author, url: list.ownerAvatarUrl, size: gallery ? 24 : 26)
                PlazaText(value: author, size: gallery ? 12.5 : 13, weight: 600).lineLimit(1)
                if !gallery {
                    PlazaText(value: copy.text("artlist_detail_curator_badge"), size: 10, weight: 600, color: ArtlistPalette.accent)
                        .lineLimit(1).padding(.horizontal, 6).padding(.vertical, 2)
                        .background(ArtlistPalette.primary.opacity(0.10), in: Capsule())
                }
                Spacer(minLength: 0)
                if gallery, let count = list.distinctArtistCount, count >= 2 {
                    PlazaText(value: copy.format("artlist_discover_artists_count", String(count)), size: 11.5,
                              weight: 500, color: Theme.v3Text2).lineLimit(1).fixedSize()
                }
                Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(Theme.v3Text2.opacity(0.72)).frame(width: 16)
            }
            .frame(minHeight: 48)
            .padding(.leading, gallery ? 13 : 14).padding(.trailing, 10).padding(.top, 2).padding(.bottom, 4)
            .contentShape(Rectangle())
        }
        .buttonStyle(PlazaPressStyle())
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
            .foregroundStyle(primary ? Color.white : ArtlistPalette.accent)
            .background(primary ? ArtlistPalette.primary : ArtlistPalette.primary.opacity(0.12), in: .capsule)
            .opacity(enabled ? 1 : 0.45)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
    }
}

struct ArtlistLoadingCard: View {
    var gallery = false
    var picker = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 13) {
                RoundedRectangle(cornerRadius: 16).frame(width: picker ? 64 : gallery ? 92 : 84,
                                                          height: picker ? 64 : gallery ? 92 : 84)
                VStack(alignment: .leading, spacing: 8) {
                    RoundedRectangle(cornerRadius: 4).frame(height: 14)
                    Capsule().frame(width: 70, height: 13)
                    RoundedRectangle(cornerRadius: 4).frame(height: 11).padding(.trailing, 24)
                }
                if !picker { Circle().frame(width: 34, height: 34).frame(width: 42, height: 48, alignment: .top) }
            }
            .padding(.horizontal, 14).padding(.vertical, picker ? 12 : 16)
            if !picker {
                HStack(spacing: 8) {
                    Circle().frame(width: 24, height: 24)
                    RoundedRectangle(cornerRadius: 4).frame(width: 84, height: 11)
                }
                .padding(.horizontal, 14).frame(height: 54)
            }
        }
        .foregroundStyle(Theme.v3Surface2)
        .background(ArtlistPalette.card, in: .rect(cornerRadius: 22))
        .accessibilityHidden(true)
    }
}

struct ArtlistDockButtonStyle: ButtonStyle {
    var primary = false
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.montserratBold(primary ? 14 : 13.5))
            .lineLimit(1)
            .padding(.horizontal, primary ? 18 : 14)
            .frame(minHeight: 44)
            .foregroundStyle(primary ? Color.white : ArtlistPalette.accent)
            .background(primary ? ArtlistPalette.primary : ArtlistPalette.primary.opacity(0.12), in: Capsule())
            .opacity(enabled ? 1 : 0.5)
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.95 : 1)
    }
}
