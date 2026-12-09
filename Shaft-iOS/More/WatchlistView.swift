import SwiftUI

@MainActor
@Observable
final class WatchlistVM {
    /// `manga` or `novel` — the two endpoints are symmetric.
    let kind: String
    var items: [WatchlistItem] = []
    var nextUrl: String?
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?
    var pagingError: String?
    /// Errors from row actions (remove) — shown as an alert, since the inline
    /// error overlay only renders on an empty list.
    var actionError: String?

    var isManga: Bool { kind == "manga" }

    @ObservationIgnored private let api: PixivAPI
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var pendingRemovals: Set<Int64> = []
    @ObservationIgnored private var removedDuringRead: Set<Int64> = []

    init(kind: String) {
        self.kind = kind
        self.api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
    }

    func loadIfNeeded() async { if items.isEmpty { await load() } }

    func load() async {
        guard !isLoading else { return }
        generation += 1
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        pagingError = nil
        removedDuringRead = []
        defer { isLoading = false }
        do {
            let r = try await api.watchlist(kind: kind)
            try Task.checkCancellation()
            items = r.series.filter { !pendingRemovals.contains($0.id) && !removedDuringRead.contains($0.id) }
            nextUrl = r.nextUrl
        } catch {
            if !isCancellation(error) { errorMessage = error.localizedDescription }
        }
    }

    func loadMore() async {
        guard let url = nextUrl, !isLoading, !isLoadingMore else { return }
        let request = generation
        isLoadingMore = true
        pagingError = nil
        defer { if request == generation { isLoadingMore = false } }
        do {
            let r: WatchlistResponse = try await api.nextPage(url)
            guard request == generation, !Task.isCancelled else { return }
            var seen = Set(items.map(\.id)).union(pendingRemovals).union(removedDuringRead)
            items.append(contentsOf: r.series.filter { seen.insert($0.id).inserted })
            nextUrl = r.nextUrl == url ? nil : r.nextUrl
        } catch {
            if request == generation, !isCancellation(error) { pagingError = error.localizedDescription }
        }
    }

    /// Optimistic removal; on failure the item is re-inserted at its original
    /// index (a whole-array snapshot would drop pages appended by a concurrent
    /// loadMore while the request was in flight).
    func remove(_ item: WatchlistItem) async {
        guard let removedIndex = items.firstIndex(where: { $0.id == item.id }),
              pendingRemovals.insert(item.id).inserted else { return }
        items.remove(at: removedIndex)
        defer { pendingRemovals.remove(item.id) }
        do {
            _ = try await api.removeFromWatchlist(kind: kind, seriesId: item.id)
            removedDuringRead.insert(item.id)
        } catch {
            items.insert(item, at: min(removedIndex, items.count))
            actionError = error.localizedDescription
        }
    }
}

/// Shaft `FragmentCollection` watchlist tab — manga + novel 追更 lists.
struct WatchlistView: View {
    private enum Kind: Hashable { case manga, novel }
    @State private var kind: Kind = .manga
    @State private var query = ""
    @State private var invalidOnly = false
    @State private var mangaVM = WatchlistVM(kind: "manga")
    @State private var novelVM = WatchlistVM(kind: "novel")
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        Group {
            switch kind {
            case .manga: WatchlistPage(vm: mangaVM, query: query, invalidOnly: invalidOnly)
            case .novel: WatchlistPage(vm: novelVM, query: query, invalidOnly: invalidOnly)
            }
        }
        .nativeScrollBar(.top) {
            Picker("", selection: $kind) {
                Text(l10n.t(.profileManga)).tag(Kind.manga)
                Text(l10n.t(.profileNovels)).tag(Kind.novel)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .searchable(text: $query, prompt: PlazaCopy(tag: l10n.activeTag).text("watchlist_search_hint"))
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    Toggle(PlazaCopy(tag: l10n.activeTag).text("watchlist_filter_invalid_only"), isOn: $invalidOnly)
                } label: {
                    Label(PlazaCopy(tag: l10n.activeTag).text("watchlist_filter_invalid_only"),
                          systemImage: invalidOnly ? "line.3.horizontal.decrease.circle.fill" : "line.3.horizontal.decrease.circle")
                }
            }
        }
        .navigationTitle(l10n.t(.watchlistTitle))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct WatchlistPage: View {
    @Bindable var vm: WatchlistVM
    let query: String
    let invalidOnly: Bool
    @State private var removal: WatchlistItem?
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        let copy = PlazaCopy(tag: l10n.activeTag)
        let words = query.split(whereSeparator: \.isWhitespace).map(String.init)
        let rows = vm.items.filter { item in
            (!invalidOnly || item.isMasked) && words.allSatisfy { word in
                [item.title, item.user?.name, item.maskText, String(item.id)].compactMap { $0 }
                    .contains { $0.localizedStandardContains(word) }
            }
        }
        List {
            ForEach(rows) { item in
                // Masked entries keep the removal action while the server's message replaces the artwork.
                WatchlistRow(item: item, isManga: vm.isManga)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    // 12 between cards = upstream `LinearItemDecoration(12dp)`.
                    .listRowInsets(EdgeInsets(top: 6, leading: 12, bottom: 6, trailing: 12))
                    .swipeActions(edge: .trailing) {
                        Button(role: .destructive) { removal = item } label: {
                            Label(copy.text("reader_menu_watchlist_remove"), systemImage: "trash")
                        }
                    }
                    .contextMenu {
                        Button(role: .destructive) { removal = item } label: {
                            Label(copy.text("reader_menu_watchlist_remove"), systemImage: "trash")
                        }
                    }
            }
            if let error = vm.pagingError {
                InlineError(message: error) { Task { await vm.loadMore() } }
            } else if let error = vm.errorMessage, !vm.items.isEmpty {
                InlineError(message: error) { Task { await vm.load() } }
            } else if vm.nextUrl != nil, !vm.isLoading {
                Color.clear
                    .frame(height: 40)
                    .listRowSeparator(.hidden)
                    .listRowBackground(Color.clear)
                    .task(id: vm.nextUrl) { await vm.loadMore() }
            } else if rows.isEmpty && !vm.items.isEmpty {
                ContentUnavailableView(copy.text("watchlist_filter_empty"), systemImage: "magnifyingglass")
            }
        }
        .listStyle(.plain)
        .scrollContentBackground(.hidden)
        .background(Theme.v3Bg)
        .overlay {
            if vm.isLoading && vm.items.isEmpty {
                RowSkeletonList { MediaRowSkeleton(coverWidth: 84, coverHeight: 112) }
            } else if vm.items.isEmpty, let err = vm.errorMessage {
                InlineError(message: err) { Task { await vm.load() } }.padding()
            } else if vm.items.isEmpty && !vm.isLoading && vm.nextUrl == nil {
                // `watchlist_empty`: an empty watchlist is the normal case, not 「居然啥也没有」.
                ContentUnavailableView(l10n.t(.watchlistEmpty), systemImage: "sparkles.tv")
            }
        }
        .refreshable { await vm.load() }
        .task { await vm.loadIfNeeded() }
        .confirmationDialog(copy.text("reader_menu_watchlist_remove"), isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible, presenting: removal) { item in
            Button(copy.text("reader_menu_watchlist_remove"), role: .destructive) { Task { await vm.remove(item) } }
        } message: { item in
            Text(copy.text("watchlist_unfollow_confirm_message").replacingOccurrences(of: "%s", with: item.title ?? item.maskText ?? String(item.id)))
        }
        .alert(vm.actionError ?? "", isPresented: Binding(
            get: { vm.actionError != nil },
            set: { if !$0 { vm.actionError = nil } }
        )) {}
    }
}

/// Shared V3 series card (`WatchlistFeed.kt` renderers). Card tap → series page
/// for both kinds; the pill is 「查看最新话」→ series page for manga, but
/// 「阅读最新话」→ the latest *work* (`latest_content_id`) for novels.
/// Avatar / author name → artist profile. Masked entries do nothing.
private struct WatchlistRow: View {
    let item: WatchlistItem
    let isManga: Bool
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.pushRoute) private var pushRoute

    var body: some View {
        SeriesCard(
            model: cardModel,
            onAuthorTap: item.isMasked ? nil : { openAuthor() },
            onAction: item.isMasked ? nil : { openLatest() }
        )
        .onTapGesture { openSeries() }
    }

    /// `WatchlistSeries.toCardModel`: ISO datetime → date part only (safe prefix).
    private var cardModel: SeriesCardModel {
        if item.isMasked {
            return SeriesCardModel(
                title: "", coverUrl: nil, countText: "", subtitle: "", subtitleAccent: false,
                authorName: "", authorAvatarUrl: nil, maskText: item.maskText
            )
        }
        let date = item.lastPublishedContentDatetime.map { String($0.prefix(10)) } ?? ""
        return SeriesCardModel(
            title: item.title ?? "",
            coverUrl: item.url,
            countText: l10n.t(.seriesEpisodeCount, "\(item.publishedContentCount ?? 0)"),
            subtitle: date.isEmpty ? "" : l10n.t(.seriesUpdatedAt, date),
            subtitleAccent: false,
            authorName: item.user?.name ?? "",
            authorAvatarUrl: item.user?.profileImageUrls?.medium,
            actionText: l10n.t(isManga ? .watchlistViewLatest : .watchlistReadLatest)
        )
    }

    private func openSeries() {
        guard !item.isMasked else { return }
        pushRoute(isManga ? .illustSeries(seriesId: item.id) : .novelSeries(seriesId: item.id))
    }

    private func openLatest() {
        if isManga {
            openSeries()
        } else if let latest = item.latestContentId {
            // Upstream `PixivOperate.getNovelByID(latest_content_id)`; a missing id is
            // a server edge case — silently ignored rather than NPE'd like legacy.
            pushRoute(.novelDetail(latest))
        }
    }

    private func openAuthor() {
        guard let uid = item.user?.id, uid != 0 else { return }
        pushRoute(.userProfile(uid))
    }
}
