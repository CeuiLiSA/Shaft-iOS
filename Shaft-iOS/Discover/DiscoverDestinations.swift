import SwiftUI

// MARK: - 好P友作品 (NiceFriendIllustFeedFragment)

@MainActor
@Observable
private final class NiceFriendIllustsVM {
    var illusts: [Illust] = []
    var nextUrl: String?
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?

    @ObservationIgnored private let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)

    func loadIfNeeded() async { if illusts.isEmpty { await load() } }

    func load() async {
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        do {
            let r = try await api.niceFriendIllusts()
            illusts = r.illusts
            nextUrl = r.nextUrl
        } catch { errorMessage = error.localizedDescription }
    }

    func loadMore() async {
        guard let url = nextUrl, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let r: IllustResponse = try? await api.nextPage(url) {
            illusts.append(contentsOf: r.illusts)
            nextUrl = r.nextUrl
        }
    }
}

/// 好P友的插画/漫画作品 — mypixiv (mutual friends) illust feed, plain nextUrl paging.
struct NiceFriendIllustsView: View {
    @State private var vm = NiceFriendIllustsVM()
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        IllustWaterfallList(
            illusts: vm.illusts,
            isLoading: vm.isLoading,
            errorMessage: vm.errorMessage,
            onRefresh: { await vm.load() },
            onLoadMore: { await vm.loadMore() },
            hasMore: vm.nextUrl != nil
        )
        .navigationTitle(l10n.t(.niceFriendWorksPageTitle))
        .navigationBarTitleDisplayMode(.inline)
        .task { await vm.loadIfNeeded() }
    }
}

// MARK: - 关注者的小说 (FollowingNovelFeedFragment, standalone form)

@MainActor
@Observable
private final class FollowingNovelsVM {
    var novels: [Novel] = []
    var nextUrl: String?
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?

    @ObservationIgnored private let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)

    func loadIfNeeded() async { if novels.isEmpty { await load() } }

    func load() async {
        isLoading = true; errorMessage = nil
        defer { isLoading = false }
        do {
            // TemplateActivity entry: restrict defaults to Params.TYPE_ALL.
            let r = try await api.newNovelsFromFollowing(restrict: "all")
            novels = r.novels
            nextUrl = r.nextUrl
        } catch { errorMessage = error.localizedDescription }
    }

    func loadMore() async {
        guard let url = nextUrl, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let r: NovelResponse = try? await api.nextPage(url) {
            novels.append(contentsOf: r.novels)
            nextUrl = r.nextUrl
        }
    }
}

/// 关注者的最新小说 — followed artists' newest novels (restrict=all).
struct FollowingNovelsView: View {
    @State private var vm = FollowingNovelsVM()
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        NovelList(
            novels: vm.novels,
            isLoading: vm.isLoading,
            onLoadMore: { await vm.loadMore() },
            hasMore: vm.nextUrl != nil
        )
        .refreshable { await vm.load() }
        .overlay {
            if vm.novels.isEmpty, !vm.isLoading, let err = vm.errorMessage {
                InlineError(message: err) { Task { await vm.load() } }.padding()
            }
        }
        .navigationTitle(l10n.t(.followingNovelsPageTitle))
        .navigationBarTitleDisplayMode(.inline)
        .task { await vm.loadIfNeeded() }
    }
}

// MARK: - Remaining FragmentCenter destinations

/// Web destinations share the existing persistent browser session.
/// This shell does not reproduce Android's native comic or discovery feeds.
struct DiscoverWebDestinationView: View {
    let titleKey: LocalizedKey
    let url: URL
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        WebArticleView(url: url)
            .navigationTitle(l10n.t(titleKey))
            .navigationBarTitleDisplayMode(.inline)
    }
}

struct PixivComicView: View {
    var body: some View {
        DiscoverWebDestinationView(
            titleKey: .pixivComic,
            url: URL(string: "https://comic.pixiv.net/")!
        )
    }
}

/// Uses the local bookmark mirror as the taste profile, then ranks candidates
/// from the related-works feed. Account and content filters remain in effect.
struct LocalDiscoveryProfile: Sendable {
    let tagWeights: [String: Int]
    let authorWeights: [Int64: Int]
    let seeds: [Int64]
    let bookmarked: Set<Int64>

    var ready: Bool { tagWeights.count >= 8 && authorWeights.count >= 5 && seeds.count >= 2 }

    static func load(owner: Int64) async -> Self {
        var works: [Illust] = []
        guard owner > 0 else { return Self(tagWeights: [:], authorWeights: [:], seeds: [], bookmarked: []) }
        for restrict in MirrorRestrict.allCases {
            let shelf = BookmarkShelf(ownerUid: owner, contentType: .illust, restrict: restrict)
            let rows = try? await BookmarkLibraryRepo.page(BookmarkFilter(shelfKey: shelf.key), limit: 120, offset: 0)
            works += rows?.compactMap(BookmarkLibraryRepo.toIllust) ?? []
        }
        var tags: [String: Int] = [:]
        var authors: [Int64: Int] = [:]
        var ids = Set<Int64>()
        var seeds: [Int64] = []
        var seedAuthors = Set<Int64>()
        for work in works where work.visible != false && ids.insert(work.id).inserted {
            if let author = work.user?.id {
                authors[author, default: 0] += 1
                if seeds.count < 30, seedAuthors.insert(author).inserted { seeds.append(work.id) }
            }
            for tag in work.tags?.compactMap(\.name) ?? [] { tags[tag, default: 0] += 1 }
        }
        return Self(tagWeights: tags, authorWeights: authors, seeds: seeds, bookmarked: ids)
    }

    func rank(_ works: [Illust]) -> [Illust] {
        func score(_ item: Illust) -> Double {
            let tags = item.tags?.compactMap(\.name) ?? []
            let affinity = tags.map { log1p(Double(tagWeights[$0] ?? 0)) }.sorted(by: >).prefix(4).reduce(0, +)
            let author = item.user.map { log1p(Double(authorWeights[$0.id] ?? 0)) } ?? 0
            let popularity = Double((item.totalBookmarks ?? 0) + 1) / Double(max(1, item.totalView ?? 0))
            return affinity + author + min(1, popularity)
        }
        var pending = works.map { ($0, score($0)) }.sorted {
            if $0.1 == $1.1 { return $0.0.id > $1.0.id }
            return $0.1 > $1.1
        }
        var result: [Illust] = []
        while !pending.isEmpty {
            let recent = result.suffix(3).compactMap { $0.user?.id }
            let next = pending.firstIndex { pair in
                guard let author = pair.0.user?.id else { return true }
                return !recent.contains(author)
            } ?? 0
            result.append(pending.remove(at: next).0)
        }
        return result
    }
}

@MainActor
@Observable
private final class DiscoverIllustFeedVM {
    var illusts: [Illust] = []
    var isLoading = false
    var errorMessage: String?
    var needsProfile = false
    var hasMore: Bool { remaining.count > 0 }

    private var profile: LocalDiscoveryProfile?
    private var remaining: [Int64] = []
    private var seen = Set<Int64>()
    private var generation = 0

    func loadIfNeeded() async {
        if profile == nil && !isLoading { await load() }
    }

    func load() async {
        generation += 1
        let request = generation
        isLoading = true
        errorMessage = nil
        let owner = InteractionStore.shared.ownerUid
        let profile = await LocalDiscoveryProfile.load(owner: owner)
        guard generation == request, !Task.isCancelled, InteractionStore.shared.ownerUid == owner else {
            if generation == request { isLoading = false }
            return
        }
        self.profile = profile
        self.needsProfile = !profile.ready
        remaining = profile.ready ? profile.seeds : []
        seen = profile.bookmarked
        illusts = []
        isLoading = false
        await loadMore()
    }

    func loadMore() async {
        guard let profile, !isLoading, !remaining.isEmpty else { return }
        let request = generation
        let owner = InteractionStore.shared.ownerUid
        let api = PixivAPI.forAccount(owner)
        isLoading = true
        errorMessage = nil
        defer { if generation == request { isLoading = false } }
        while let seed = remaining.first, !Task.isCancelled, generation == request {
            do {
                let response = try await api.relatedIllusts(seed)
                guard generation == request, !Task.isCancelled, InteractionStore.shared.ownerUid == owner else { return }
                remaining.removeFirst()
                let candidates = response.illusts.filter { $0.id > 0 && seen.insert($0.id).inserted }
                let visible = MuteStore.shared.filter(candidates)
                if !visible.isEmpty {
                    illusts.append(contentsOf: profile.rank(visible))
                    return
                }
            } catch {
                if !Task.isCancelled, generation == request { errorMessage = error.localizedDescription }
                return
            }
        }
    }
}

struct DiscoveryFeedView: View {
    @State private var vm = DiscoverIllustFeedVM()
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        IllustWaterfallList(
            illusts: vm.illusts,
            isLoading: vm.isLoading,
            errorMessage: vm.errorMessage,
            onRefresh: { await vm.load() },
            onLoadMore: { await vm.loadMore() },
            hasMore: vm.hasMore
        )
        .overlay {
            if vm.needsProfile {
                ContentUnavailableView(l10n.t(.drawerDiscoveryNeedsProfile), systemImage: "sparkles")
            }
        }
        .overlay(alignment: .bottom) {
            if let error = vm.errorMessage, !vm.illusts.isEmpty {
                InlineError(message: error) { Task { await vm.loadMore() } }
                    .padding(8)
            }
        }
        .navigationTitle(l10n.t(.discoveryFeed))
        .navigationBarTitleDisplayMode(.inline)
        .task { await vm.loadIfNeeded() }
    }
}

@MainActor
@Observable
private final class DailyRecommendationsVM {
    var illusts: [Illust] = []
    var nextCursor: String?
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?
    var errorKey: LocalizedKey?
    var isPersonalized = false
    var date: String?
    var refreshAt: Int64?

    @ObservationIgnored private let shaft = ShaftApiV2Client.shared
    @ObservationIgnored private var generation = 0
    @ObservationIgnored private var accountUID: Int64?

    func loadIfNeeded() async {
        guard !isLoading else { return }
        let uid = KeychainTokenStore.shared.load()?.user?.id ?? 0
        let expired = refreshAt.map { Date().timeIntervalSince1970 * 1000 >= Double($0) } ?? false
        if accountUID != uid || illusts.isEmpty || expired { await load() }
    }

    func load() async {
        generation += 1
        let loadGeneration = generation
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        errorKey = nil
        defer { if generation == loadGeneration { isLoading = false } }
        let uid = KeychainTokenStore.shared.load()?.user?.id ?? 0
        if accountUID != uid {
            accountUID = uid
            illusts = []
            nextCursor = nil
            date = nil
            refreshAt = nil
            isPersonalized = false
        }
        guard uid > 0 else {
            errorKey = .dailyRecommendationsLogin
            return
        }
        guard ShaftEventsConfig.hmacEnabled else {
            errorKey = .dailyRecommendationsUnavailable
            return
        }
        do {
            let page = try await shaft.dailyRecommendations(uid: uid)
            try Task.checkCancellation()
            guard generation == loadGeneration,
                  KeychainTokenStore.shared.load()?.user?.id == uid else { return }
            illusts = page.illusts
            errorMessage = nil
            errorKey = nil
            nextCursor = page.nextCursor
            date = page.date
            refreshAt = page.refreshAt
            isPersonalized = page.mode == "personalized"
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration, !Task.isCancelled,
                  KeychainTokenStore.shared.load()?.user?.id == uid else { return }
            errorKey = dailyErrorKey(for: error)
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard !isLoadingMore, !isLoading else { return }
        let uid = KeychainTokenStore.shared.load()?.user?.id ?? 0
        guard accountUID == uid else { await load(); return }
        guard uid > 0, let cursor = nextCursor, errorKey == nil else { return }
        let loadGeneration = generation
        isLoadingMore = true
        defer { if generation == loadGeneration { isLoadingMore = false } }
        do {
            let page = try await shaft.dailyRecommendations(uid: uid, cursor: cursor)
            try Task.checkCancellation()
            guard generation == loadGeneration,
                  KeychainTokenStore.shared.load()?.user?.id == uid else { return }
            illusts.append(contentsOf: page.illusts)
            nextCursor = page.nextCursor
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration, !Task.isCancelled,
                  KeychainTokenStore.shared.load()?.user?.id == uid else { return }
            errorKey = dailyErrorKey(for: error)
            errorMessage = error.localizedDescription
        }
    }

    private func dailyErrorKey(for error: Error) -> LocalizedKey {
        if case ShaftApiError.http(let status) = error, status == 409 {
            return .dailyRecommendationsExpired
        }
        return .dailyRecommendationsUnavailable
    }
}

/// Daily recommendations are the account-aware Shaft feed; a signed-out or
/// unavailable account is shown as an explicit state instead of a different feed.
struct DailyRecommendationsView: View {
    @State private var vm = DailyRecommendationsVM()
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.rankPreview) private var preview
    @Environment(\.scenePhase) private var scenePhase
    @State private var mute = MuteStore.shared

    var body: some View {
        let visible = mute.filter(vm.illusts)
        Group {
            IllustWaterfallList(
                illusts: Array(visible.prefix(preview.limit)),
                isLoading: vm.isLoading,
                errorMessage: vm.errorKey.map { l10n.t($0) } ?? vm.errorMessage,
                onRefresh: { await vm.load() },
                onLoadMore: { await vm.loadMore() },
                hasMore: !preview.gated && vm.nextCursor != nil && vm.errorKey == nil,
                prefiltered: true,
                rankFooter: RankPreviewFooter(count: visible.count, next: vm.nextCursor != nil && vm.errorKey == nil)
            )
            .overlay {
                if mute.filter(vm.illusts).isEmpty, !vm.isLoading,
                   vm.errorKey == nil, vm.errorMessage == nil {
                    Text(l10n.t(.dailyRecommendationsEmpty))
                        .font(.footnote)
                        .foregroundStyle(Theme.v3Text2)
                        .multilineTextAlignment(.center)
                        .padding(24)
                }
            }
            .overlay(alignment: .bottom) {
                if !vm.illusts.isEmpty,
                   let message = vm.errorKey.map({ l10n.t($0) }) ?? vm.errorMessage {
                    InlineError(message: message) { Task { await vm.load() } }
                        .padding(8)
                }
            }
        }
        .nativeScrollBar(.top) {
            Text(dailySummary)
                .font(.montserratMedium(14))
                .foregroundStyle(Theme.v3Text2)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
        }
        .navigationTitle(l10n.t(.dailyRecommendations))
        .navigationBarTitleDisplayMode(.inline)
        .background(Theme.v3Bg)
        .task(id: scenePhase) {
            if scenePhase == .active { await vm.loadIfNeeded() }
        }
    }

    private var dailySummary: String {
        guard let date = vm.date, !date.isEmpty else {
            return l10n.t(.dailyRecommendationsIntro)
        }
        let key: LocalizedKey = vm.isPersonalized
            ? .dailyRecommendationsPersonalized
            : .dailyRecommendationsPopular
        return String(format: l10n.t(key), date)
    }
}

@MainActor
@Observable
private final class CorpusLibraryVM {
    var tags: [CorpusTagSummary] = []
    var nextCursor: String?
    var isLoading = false
    var isPaging = false
    var errorMessage: String?
    var pagingError = false
    private var generation = 0
    private var loadedRestriction: Int?

    func loadIfNeeded(r18: Int?) async {
        if tags.isEmpty || loadedRestriction != r18 { await load(r18: r18) }
    }

    func load(r18: Int?) async {
        generation += 1
        let request = generation
        if loadedRestriction != r18 {
            tags = []
            nextCursor = nil
        }
        isLoading = true
        isPaging = false
        pagingError = false
        errorMessage = nil
        defer { if request == generation { isLoading = false } }
        do {
            let page: CorpusTagPage
            if let r18 {
                page = try await ShaftApiV2Client.shared.tagRank(r18: r18)
            } else {
                let tags = try await ShaftApiV2Client.shared.corpusTags()
                page = CorpusTagPage(tags: tags, nextCursor: nil)
            }
            guard request == generation, !Task.isCancelled else { return }
            tags = page.tags
            nextCursor = page.nextCursor
            loadedRestriction = r18
        } catch {
            guard request == generation, !isCancellation(error) else { return }
            errorMessage = error.localizedDescription
        }
    }

    func loadMore(r18: Int) async {
        guard let cursor = nextCursor, loadedRestriction == r18, !isLoading, !isPaging else { return }
        let request = generation
        isPaging = true
        pagingError = false
        defer { if request == generation { isPaging = false } }
        do {
            let page = try await ShaftApiV2Client.shared.tagRank(r18: r18, cursor: cursor)
            guard request == generation, !Task.isCancelled else { return }
            var names = Set(tags.map(\.name))
            tags += page.tags.filter { names.insert($0.name).inserted }
            nextCursor = page.nextCursor == cursor ? nil : page.nextCursor
        } catch {
            guard request == generation, !isCancellation(error) else { return }
            pagingError = true
        }
    }
}

struct CorpusLibraryView: View {
    var ranked = false
    @State private var vm = CorpusLibraryVM()
    @State private var mute = MuteStore.shared
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.rankPreview) private var preview

    private var restriction: Int? { ranked ? (mute.hideR18 ? 0 : 2) : nil }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: ranked ? 12 : 18) {
                if vm.isLoading && vm.tags.isEmpty {
                    ForEach(0..<6, id: \.self) { _ in
                        RoundedRectangle(cornerRadius: 22)
                            .fill(Theme.v3Surface2)
                            .frame(height: ranked ? 152 : 112)
                            .shimmering()
                    }
                } else if let error = vm.errorMessage, vm.tags.isEmpty {
                    InlineError(message: error) { Task { await vm.load(r18: restriction) } }
                } else if vm.tags.isEmpty {
                    ContentUnavailableView(l10n.t(.nothingHere), systemImage: "tag")
                } else {
                    ForEach(vm.tags.prefix(preview.limit)) { tag in
                        NavigationLink(value: AppRoute.corpusTagDetail(tag: tag.name)) {
                            if ranked { RankedCorpusTagCard(tag: tag) }
                            else { CorpusTagCard(tag: tag) }
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                    if let error = vm.errorMessage {
                        InlineError(message: error) { Task { await vm.load(r18: restriction) } }
                    }
                    RankPreviewFooter(count: vm.tags.count, next: vm.nextCursor != nil)
                    if !preview.gated, let restriction, let cursor = vm.nextCursor, vm.errorMessage == nil {
                        if vm.pagingError {
                            Button(l10n.t(.actionRetry)) { Task { await vm.loadMore(r18: restriction) } }
                                .frame(minHeight: 48)
                        } else {
                            ProgressView()
                                .padding(12)
                                .task(id: cursor) { await vm.loadMore(r18: restriction) }
                        }
                    }
                }
            }
            .padding(16)
            .frame(maxWidth: ranked ? 720 : .infinity)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.v3Bg)
        .refreshable { await vm.load(r18: restriction) }
        .navigationTitle(l10n.t(ranked ? .tagRank : .corpusLibrary))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: restriction) { await vm.loadIfNeeded(r18: restriction) }
    }
}

struct RankedCorpusTagCard: View {
    let tag: CorpusTagSummary
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text(tag.name)
                .font(.montserratSemiBold(16))
                .foregroundStyle(Theme.v3Text1)
                .lineSpacing(2)
                .lineLimit(3)
            Text(l10n.t(.corpusTagWorkCount, tag.count.formatted(.number.locale(l10n.currentLocale))))
                .font(.montserratMedium(13))
                .foregroundStyle(Theme.v3Text2)
            if !tag.previewURLs.isEmpty {
                HStack(spacing: 8) {
                    ForEach(0..<3, id: \.self) { index in
                        Color.clear.aspectRatio(1, contentMode: .fit)
                            .overlay {
                                if let url = tag.previewURLs.indices.contains(index) ? URL(string: tag.previewURLs[index]) : nil,
                                   url.scheme == "https" {
                                    PixivAsyncImage(url: url, contentMode: .fill, showsProgress: false, placeholder: Theme.v3Surface2)
                                        .clipShape(.rect(cornerRadius: 8))
                                }
                            }
                    }
                }
                .padding(.top, 6)
                .accessibilityHidden(true)
            }
        }
        .padding(16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.v3CardHairline, lineWidth: 0.5))
        .contentShape(.rect(cornerRadius: 22))
    }
}

private struct CorpusTagCard: View {
    let tag: CorpusTagSummary
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(tag.name)
                .font(.system(size: 18, weight: .bold))
                .foregroundStyle(Theme.v3Text1)
                .lineLimit(1)
                .padding(.bottom, 4)
            Text(l10n.t(.corpusTagWorkCount, String(tag.count)))
                .font(.system(size: 15))
                .foregroundStyle(Theme.v3Text2)
            if !tag.previewURLs.isEmpty {
                GeometryReader { proxy in
                    HStack(spacing: 2) {
                        ForEach(0..<3, id: \.self) { index in
                            if index < tag.previewURLs.count {
                                PixivAsyncImage(
                                    url: URL(string: tag.previewURLs[index]),
                                    showsProgress: false,
                                    placeholder: Theme.v3Surface2
                                )
                                .frame(width: (proxy.size.width - 4) / 3,
                                       height: (proxy.size.width - 4) / 3)
                                .clipped()
                                .clipShape(RoundedRectangle(cornerRadius: 2, style: .continuous))
                            } else {
                                Color.clear
                                    .frame(width: (proxy.size.width - 4) / 3,
                                           height: (proxy.size.width - 4) / 3)
                            }
                        }
                    }
                }
                .aspectRatio(3, contentMode: .fit)
                .padding(.top, 8)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }
}

@MainActor
@Observable
private final class CorpusTagWorksVM {
    let tag: String
    var illusts: [Illust] = []
    var cursor: String?
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?
    @ObservationIgnored private let api = ShaftApiV2Client.shared
    @ObservationIgnored private var generation = 0

    init(tag: String) { self.tag = tag }
    func loadIfNeeded() async { if illusts.isEmpty, !isLoading { await load() } }
    func load() async {
        generation += 1
        let loadGeneration = generation
        isLoading = true; errorMessage = nil
        defer { if generation == loadGeneration { isLoading = false } }
        do {
            let page = try await api.corpusWorks(tag: tag, r18: MuteStore.shared.hideR18 ? 0 : 2)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            illusts = page.illusts; cursor = page.nextCursor
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
    func loadMore() async {
        guard let cursor, !isLoadingMore, !isLoading else { return }
        let loadGeneration = generation
        isLoadingMore = true
        defer { isLoadingMore = false }
        do {
            let page = try await api.corpusWorks(tag: tag, cursor: cursor,
                                                 r18: MuteStore.shared.hideR18 ? 0 : 2)
            guard generation == loadGeneration, !Task.isCancelled else { return }
            illusts.append(contentsOf: page.illusts); self.cursor = page.nextCursor
        } catch is CancellationError {
            return
        } catch {
            guard generation == loadGeneration, !Task.isCancelled else { return }
            errorMessage = error.localizedDescription
        }
    }
}

struct CorpusTagWorksView: View {
    let tag: String
    @State private var vm: CorpusTagWorksVM
    @State private var mute = MuteStore.shared
    @Environment(\.pushRoute) private var push
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.rankPreview) private var preview

    init(tag: String) { self.tag = tag; _vm = State(wrappedValue: CorpusTagWorksVM(tag: tag)) }

    var body: some View {
        let visible = mute.filter(vm.illusts)
        IllustWaterfallList(
            illusts: Array(visible.prefix(preview.limit)),
            isLoading: vm.isLoading,
            errorMessage: vm.errorMessage,
            onRefresh: { await vm.load() },
            onLoadMore: { await vm.loadMore() },
            hasMore: !preview.gated && vm.cursor != nil,
                prefiltered: true,
                rankFooter: RankPreviewFooter(count: visible.count, next: vm.cursor != nil)
        )
        .overlay(alignment: .bottom) {
            if let error = vm.errorMessage, !vm.illusts.isEmpty {
                InlineError(message: error) { Task { await vm.load() } }
                    .padding(8)
            }
        }
        .navigationTitle(tag)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button {
                    if preview.gated { preview.open(.topic) }
                    else { push(.corpusTopicAuthors(tag: tag)) }
                } label: {
                    Label(l10n.t(.corpusTopicAuthors), systemImage: "person.2")
                }
            }
        }
        .task { await vm.loadIfNeeded() }
    }
}

// Both shelves are bounded. During a cold build keep polling the same request
// briefly, and keep any partial results usable after that.
@MainActor
@Observable
private final class CorpusTopicLoader<Row> {
    enum Phase {
        case loading, ready, partial, failed
    }

    var items: [Row] = []
    var phase: Phase = .loading
    @ObservationIgnored private var generation = 0

    func load(request: () async throws -> (items: [Row], pending: Bool, incomplete: Bool)) async {
        generation += 1
        let current = generation
        phase = .loading
        do {
            var page = try await request()
            for wait in [1500, 3000, 5500] where page.pending && page.items.isEmpty {
                guard generation == current else { return }
                try await Task.sleep(for: .milliseconds(wait))
                page = try await request()
            }
            try Task.checkCancellation()
            guard generation == current else { return }
            items = page.items
            if page.pending || page.incomplete {
                phase = items.isEmpty ? .failed : .partial
            } else {
                phase = .ready
            }
        } catch {
            if generation == current, !isCancellation(error) { phase = .failed }
        }
    }
}

struct CorpusTopicAuthorsView: View {
    let tag: String
    @State private var model = CorpusTopicLoader<CorpusTopicAuthor>()
    @State private var mute = MuteStore.shared
    @State private var mirroredAuthors: Set<Int64> = []
    @State private var mirrorOwner: Int64 = 0
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        let visible = model.items.compactMap { author -> CorpusTopicAuthor? in
            let works = mute.filter(author.illusts)
            return works.isEmpty ? nil : CorpusTopicAuthor(user: author.user, illusts: works)
        }
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(visible) { author in
                    ArtistPreviewRow(
                        user: author.user,
                        illusts: author.illusts,
                        requireKnownFollowState: true,
                        mirroredFollow: mirrorOwner == InteractionStore.shared.ownerUid && mirroredAuthors.contains(author.id)
                    )
                    Divider()
                }
            }
            .padding(.horizontal, 12).padding(.vertical, 8)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
        }
        .overlay {
            if model.phase == .loading && visible.isEmpty {
                RowSkeletonList { MediaRowSkeleton(coverWidth: 48, coverHeight: 48) }
            } else if visible.isEmpty && model.phase == .failed {
                InlineError(message: l10n.t(.corpusTopicUnavailable)) { Task { await load() } }.padding()
            } else if visible.isEmpty {
                ContentUnavailableView(l10n.t(.nothingHere), systemImage: "person.2")
            }
        }
        .refreshable { await load() }
        .task(id: mute.hideR18) { await load() }
        .task(id: model.items.map(\.id)) {
            let ids = model.items.map(\.id)
            let owner = InteractionStore.shared.ownerUid
            let followed = await BookmarkMirrorService.shared.bookmarkedAmong(contentType: .user, targetIds: ids)
            guard !Task.isCancelled, owner == InteractionStore.shared.ownerUid,
                  ids == model.items.map(\.id) else { return }
            mirroredAuthors = followed
            mirrorOwner = owner
        }
        .navigationTitle(l10n.t(.corpusTopicAuthors))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func load() async {
        let r18 = mute.hideR18 ? 0 : 2
        await model.load {
            let page = try await ShaftApiV2Client.shared.corpusTopicAuthors(tag: tag, r18: r18)
            return (page.authors, page.pending, page.incomplete)
        }
    }
}

private struct CorpusTopicLane: Sendable {
    enum Stage: Sendable { case tagPopular, keywordPopular, tagNew, keywordNew, done }

    let tag: String
    var stage = Stage.tagPopular
    var cursor: String?
    var tagged = 0
    var keyword = 0

    func fetch(r18: Int, excludeAI: Bool) async throws -> (Self, [Illust]) {
        var lane = self
        while lane.stage != .done {
            let byKeyword = lane.stage == .keywordPopular || lane.stage == .keywordNew
            let isNew = lane.stage == .tagNew || lane.stage == .keywordNew
            let page = try await ShaftApiV2Client.shared.corpusWorks(tag: tag, cursor: lane.cursor, limit: 15,
                r18: r18, byKeyword: byKeyword, sort: isNew ? "new" : "popular", excludeAI: excludeAI)
            let count = page.illusts.count
            if byKeyword { lane.keyword += count } else { lane.tagged += count }
            if let next = page.nextCursor, !next.isEmpty, next != lane.cursor, count > 0 {
                lane.cursor = next
                return (lane, page.illusts)
            }
            lane.cursor = nil
            switch lane.stage {
            case .tagPopular: lane.stage = lane.tagged < 30 ? .keywordPopular : .tagNew
            case .keywordPopular: lane.stage = lane.tagged > 0 ? .tagNew : lane.keyword > 0 ? .keywordNew : .done
            case .tagNew: lane.stage = lane.keyword > 0 ? .keywordNew : .done
            case .keywordNew: lane.stage = .done
            case .done: break
            }
            if count > 0 { return (lane, page.illusts) }
        }
        return (lane, [])
    }
}

@MainActor @Observable
private final class CorpusTopicUpdatesModel {
    var items: [Illust] = []
    var loading = false
    var paging = false
    var failed = false
    var nextRound = 0
    var hasMore: Bool { lanes.contains { $0.stage != .done } }
    private var laneOffset = 0
    private var lanes: [CorpusTopicLane] = []
    private var generation = 0

    func reset(tags: [String], r18: Int, excludeAI: Bool) async {
        generation += 1
        let request = generation
        let clean = tags.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
        var unique = Set<String>()
        lanes = clean.filter { !$0.isEmpty && unique.insert($0.lowercased()).inserted }
            .prefix(12).map { .init(tag: $0) }
        items = []; nextRound = 0; laneOffset = 0; paging = false; failed = false
        guard !lanes.isEmpty else { return }
        loading = true
        defer { if request == generation { loading = false } }
        do {
            var first = try await ShaftApiV2Client.shared.corpusTopicUpdates(tags: lanes.map(\.tag), r18: r18, excludeAI: excludeAI)
            for delay in [1200, 2000] where first.pending && first.illusts.count < 24 {
                try await Task.sleep(for: .milliseconds(delay))
                first = try await ShaftApiV2Client.shared.corpusTopicUpdates(tags: lanes.map(\.tag), r18: r18, excludeAI: excludeAI)
            }
            guard request == generation, !Task.isCancelled else { return }
            append(first.illusts)
        } catch { if isCancellation(error) || request != generation { return } }
        if items.count < 24 && hasMore {
            await loadMore(r18: r18, excludeAI: excludeAI)
        }
    }

    func loadMore(r18: Int, excludeAI: Bool) async {
        guard !paging, hasMore else { return }
        let request = generation
        paging = true
        failed = false
        defer { if request == generation { paging = false } }
        let indices = lanes.indices.map { ($0 + laneOffset) % lanes.count }.filter { lanes[$0].stage != .done }.prefix(3)
        let work = indices.map { ($0, lanes[$0]) }
        let pages = await withTaskGroup(of: (Int, CorpusTopicLane?, [Illust]).self) { group in
            for (index, lane) in work {
                group.addTask {
                    guard let (next, items) = try? await lane.fetch(r18: r18, excludeAI: excludeAI) else { return (index, nil, []) }
                    return (index, next, items)
                }
            }
            var pages: [Int: (CorpusTopicLane, [Illust])] = [:]
            for await (index, lane, items) in group {
                if let lane { pages[index] = (lane, items) }
            }
            return pages
        }
        guard generation == request, !Task.isCancelled else { return }
        failed = pages.isEmpty
        let ordered = work.compactMap { pages[$0.0] }
        for (index, result) in pages { lanes[index] = result.0 }
        laneOffset = ((indices.last ?? laneOffset) + 1) % lanes.count
        nextRound += 1
        let depth = ordered.map { $0.1.count }.max() ?? 0
        let merged = (0..<depth).flatMap { row in
            ordered.compactMap { $0.1.indices.contains(row) ? $0.1[row] : nil }
        }
        append(merged)
    }

    private func append(_ incoming: [Illust]) {
        var seen = Set(items.map(\.id))
        items += incoming.filter { $0.id > 0 && seen.insert($0.id).inserted }
    }
}

struct CorpusTopicUpdatesView: View {
    let tags: [String]
    @State private var model = CorpusTopicUpdatesModel()
    @State private var mute = MuteStore.shared
    @State private var settings = AppSettingsStore.shared
    @Environment(OnboardingStore.self) private var l10n

    private var r18: Int { mute.hideR18 ? 0 : 2 }
    private var excludeAI: Bool { settings.deleteAIIllust && settings.aiBlockExemptAuthorIds.isEmpty }

    var body: some View {
        let visible = mute.filter(model.items)
        IllustWaterfallList(
            illusts: visible,
            isLoading: model.loading,
            errorMessage: model.failed && visible.isEmpty ? l10n.t(.corpusTopicUnavailable) : nil,
            onRefresh: { await load() },
            onLoadMore: { await more() },
            hasMore: model.hasMore && !model.failed,
            prefiltered: true,
            paginationID: model.nextRound
        )
        .overlay {
            if !model.loading && !model.paging && !model.failed && visible.isEmpty && !model.hasMore {
                ContentUnavailableView(l10n.t(.nothingHere), systemImage: "sparkles").allowsHitTesting(false)
            }
        }
        .safeAreaInset(edge: .bottom) {
            if model.failed && !visible.isEmpty {
                InlineError(message: l10n.t(.corpusTopicUnavailable)) { Task { await more() } }
                    .padding(.horizontal, 12)
            }
        }
        .task(id: [r18, excludeAI ? 1 : 0]) { await load() }
        .task(id: [model.nextRound, model.loading ? 1 : 0]) {
            if visible.isEmpty, !model.loading, model.hasMore, !model.failed { await more() }
        }
        .navigationTitle(l10n.t(.corpusTopicUpdates))
        .navigationBarTitleDisplayMode(.inline)
    }

    private func load() async { await model.reset(tags: tags, r18: r18, excludeAI: excludeAI) }
    private func more() async { await model.loadMore(r18: r18, excludeAI: excludeAI) }
}
