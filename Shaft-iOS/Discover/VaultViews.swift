import SwiftUI

extension View {
    func vaultCard() -> some View {
        background(ArtlistPalette.card, in: .rect(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5) }
    }
}

struct VaultTabs: View {
    let titles: [String]
    @Binding var index: Int
    var compact = false
    @Namespace private var selection
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ViewThatFits(in: .horizontal) {
            if !compact { strip(expand: true) }
            ScrollView(.horizontal) { strip(expand: false) }.scrollIndicators(.hidden)
        }
        .sensoryFeedback(.selection, trigger: index) { _, _ in AppSettingsStore.shared.hapticControlsEnable }
    }
    private func strip(expand: Bool) -> some View {
        HStack(spacing: 0) {
            ForEach(titles.indices, id: \.self) { i in
                Button {
                    withAnimation(reduceMotion ? nil : .spring(duration: 0.32, bounce: 0.18)) { index = i }
                } label: {
                    PlazaText(value: titles[i], size: i == index || compact ? 15 : 14.5, weight: i == index ? 700 : 500,
                              color: i == index ? (compact ? Theme.v3Text1 : ArtlistPalette.accent) : Theme.v3Text2)
                        .fixedSize().padding(.horizontal, compact ? 14 : 10)
                        .frame(minWidth: 48, maxWidth: expand ? .infinity : nil, minHeight: compact ? 46 : 48)
                        .overlay(alignment: .bottom) {
                            if index == i {
                                Capsule().fill(LinearGradient(colors: compact ? [ArtlistPalette.primary, Color(hex: 0xAB62ED)] :
                                         [ArtlistPalette.accent, ArtlistPalette.accent], startPoint: .leading, endPoint: .trailing))
                                    .frame(width: compact ? 22 : 30, height: 3)
                                    .matchedGeometryEffect(id: "tab", in: selection).padding(.bottom, compact ? 0 : 2)
                            }
                        }.contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(i == index ? .isSelected : [])
            }
        }.padding(.horizontal, compact ? 6 : 20)
    }
}

struct VaultControlRow<Content: View>: View {
    var vertical: CGFloat = 11
    @ViewBuilder var content: () -> Content

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 5, content: content)
            ScrollView(.horizontal) { HStack(spacing: 5, content: content) }.scrollIndicators(.hidden)
        }
        .padding(.leading, 16).padding(.trailing, 12).padding(.vertical, vertical)
        .overlay(alignment: .bottom) { Divider() }
    }
}

struct VaultSectionTitle: View {
    let title: String
    var body: some View {
        HStack(spacing: 9) {
            Capsule().fill(LinearGradient(colors: [ArtlistPalette.primary, Color(hex: 0xAB62ED)],
                                           startPoint: .top, endPoint: .bottom)).frame(width: 4, height: 17)
            PlazaText(value: title, size: 16, weight: 700)
        }
    }
}

struct VaultFilterBar: View {
    @Binding var filter: VaultFilters
    var selector: VaultSelector = .all
    var shelf = false
    @Environment(OnboardingStore.self) private var language
    @Environment(\.rankPreview) private var preview
    private var copy: VaultCopy { .init(tag: language.activeTag) }

    private var sortOptions: [String] {
        if selector == .all { return ["roam", "popular", "new"] }
        return shelf ? ["popular", "new", "shelf"] : ["popular", "new"]
    }

    private var resolvedSort: String { filter.effectiveSort(for: selector) }

    private func apply(_ change: (inout VaultFilters) -> Void) {
        var next = filter
        change(&next)
        if preview.gated && !next.previewable(for: selector) { preview.open(.picker) } else { filter = next }
    }

    var body: some View {
        VaultControlRow {
            Picker("", selection: Binding(get: { filter.kind }, set: { kind in apply { $0.kind = kind } })) {
                ForEach(["illust", "novel"], id: \.self) { Text(copy("corpus_kind_" + $0)) }
            }.pickerStyle(.segmented).fixedSize()
            Spacer(minLength: 0)
            Menu {
                ForEach(sortOptions, id: \.self) { sort in
                    Button { apply { $0.sort = sort } } label: {
                        Label(copy("corpus_sort_" + sort), systemImage: resolvedSort == sort ? "checkmark" : "arrow.up.arrow.down")
                    }
                }
            } label: {
                pill(
                    copy("corpus_sort_short_" + resolvedSort),
                    sorted: true,
                    accented: resolvedSort != VaultFilters.defaultSort(for: selector)
                )
            }
            Menu {
                ForEach(VaultFilters.thresholds, id: \.self) { n in
                    Button { apply { $0.minimum = n } } label: {
                        Label(n == 0 ? copy("corpus_filter_bookmarks_any") : copy("corpus_filter_bookmarks_threshold", n.formatted()),
                              systemImage: filter.minimum == n ? "checkmark" : "heart")
                    }
                }
                Divider()
                Toggle(copy("corpus_filter_exclude_ai"), isOn: Binding(get: { filter.excludeAI },
                                                                      set: { v in apply { $0.excludeAI = v } }))
                Button(copy("corpus_filter_reset")) { filter = VaultFilters.defaultFilters(for: selector) }
            } label: {
                let count = (filter.minimum > 0 ? 1 : 0) + (filter.excludeAI ? 1 : 0)
                pill(
                    count == 0 ? copy("corpus_filter_title") : copy("corpus_search_more_filters_count", String(count)),
                    accented: count > 0
                )
            }
        }
    }

    private func pill(_ title: String, sorted: Bool = false, accented: Bool = false) -> some View {
        HStack(spacing: 5) {
            if sorted { Image(systemName: "arrow.up.arrow.down").font(.caption2) }
            Text(title).font(.system(size: 12, weight: .semibold))
            Image(systemName: "chevron.down").font(.system(size: 10))
        }.fixedSize().foregroundStyle(accented ? ArtlistPalette.accent : Theme.v3Text1)
            .padding(.horizontal, 10).frame(minHeight: 32)
            .background(ArtlistPalette.primary.opacity(accented ? 0.15 : 0.08), in: Capsule())
            .overlay { Capsule().strokeBorder(accented ? ArtlistPalette.primary.opacity(0.30) : ArtlistPalette.hairline) }
    }
}

@MainActor @Observable
final class VaultFeed {
    struct Request: Hashable {
        let query: VaultQuery
        let r18: Int
        let gated: Bool
        let uid: Int64
    }

    private(set) var active: Request?
    func matches(_ request: Request) -> Bool { active == request }

    func start(_ request: Request) async {
        guard active != request || (!busy && page.count == 0 && error == nil) else { return }
        active = request
        await refresh()
    }

    func refresh() async {
        guard let active else { return }
        await load(active.query, r18: active.r18, reset: true, gated: active.gated)
    }

    var page = VaultPage()
    var busy = false
    var error: String?
    private(set) var refreshGeneration = 0
    private var generation = 0
    private var visited = Set<String>()
    @ObservationIgnored private var lastRoamSeed: Int?
    @ObservationIgnored private var fallbackToPopular = false

    func load(_ query: VaultQuery, r18: Int, reset: Bool, gated: Bool = false) async {
        if reset {
            generation += 1
            refreshGeneration += 1
            page = VaultPage()
            visited.removeAll()
            fallbackToPopular = false
        } else if busy || page.next == nil { return }
        let request = generation
        busy = true
        error = nil
        defer { if generation == request { busy = false } }

        var effectiveQuery = query
        var seed: Int? = nil
        var roamRequested = false
        var previewFallbackAllowed = false

        if case let .corpus(selector, filter) = query, filter.effectiveSort(for: selector) == "roam" {
            roamRequested = true
            previewFallbackAllowed = gated && filter.previewable(for: selector)
            if fallbackToPopular {
                var downgraded = filter
                downgraded.sort = "popular"
                effectiveQuery = .corpus(selector, downgraded)
            } else if reset {
                let nextSeed = VaultRoamSeed.next(previous: lastRoamSeed)
                lastRoamSeed = nextSeed
                seed = nextSeed
            }
        }

        do {
            let result = try await ShaftApiV2Client.shared.vault(effectiveQuery, r18: r18, cursor: page.next, seed: seed)
            guard generation == request, !Task.isCancelled else { return }
            page.append(result)
            if let next = page.next, !visited.insert(next).inserted { page.next = nil }
        } catch let apiError as ShaftApiError where reset && roamRequested && !fallbackToPopular && Self.shouldFallbackRoam(apiError, previewFallbackAllowed: previewFallbackAllowed) {
            fallbackToPopular = true
            if case let .corpus(selector, filter) = query {
                var downgraded = filter
                downgraded.sort = "popular"
                do {
                    let fallbackResult = try await ShaftApiV2Client.shared.vault(.corpus(selector, downgraded), r18: r18, cursor: nil, seed: nil)
                    guard generation == request, !Task.isCancelled else { return }
                    page.append(fallbackResult)
                    if let next = page.next, !visited.insert(next).inserted { page.next = nil }
                    return
                } catch {
                    if generation == request && !isCancellation(error) { self.error = error.localizedDescription }
                    return
                }
            }
        } catch {
            if generation == request && !isCancellation(error) { self.error = error.localizedDescription }
        }
    }

    private static func shouldFallbackRoam(_ error: ShaftApiError, previewFallbackAllowed: Bool) -> Bool {
        guard case .http(let status) = error else { return false }
        if status == 400 { return true }
        return status == 403 && previewFallbackAllowed
    }
}

extension VaultPage {
    @MainActor func visible(limit: Int) -> Self {
        let mute = MuteStore.shared
        var result = self
        result.illusts = mute.filter(Array(illusts.prefix(limit))).filter { !mute.isIllustMuted($0.id) }
        result.novels = mute.filter(Array(novels.prefix(limit))).filter { !mute.isNovelMuted($0.id) }
        result.artists = artists.prefix(limit).filter { !mute.isUserMuted($0.id) }
        result.series = mute.filter(Array(series.prefix(limit))).filter {
            guard let id = $0.workID else { return true }
            return $0.novel ? !mute.isNovelMuted(id) : !mute.isIllustMuted(id)
        }
        return result
    }

    var safeCover: URL? {
        func safe(_ work: some HasMuteAttributes) -> Bool {
            work.muteXRestrict == 0 && !(work.muteTags ?? []).contains {
                ["r-18", "r-18g"].contains($0.trimmingCharacters(in: .whitespacesAndNewlines).lowercased())
            }
        }
        func url(_ urls: ImageUrls?) -> URL? {
            VaultPreview.url(urls?.medium ?? urls?.large ?? urls?.squareMedium)
        }
        for work in illusts where safe(work) { if let cover = url(work.imageUrls) { return cover } }
        for book in novels where safe(book) { if let cover = url(book.imageUrls) { return cover } }
        for row in series where safe(row) { if let cover = VaultPreview.url(row.item.coverUrl) { return cover } }
        return nil
    }
}

struct VaultResults: View {
    let query: VaultQuery
    @Environment(OnboardingStore.self) private var language
    @Environment(\.rankPreview) private var preview
    let feed: VaultFeed
    @State private var mute = MuteStore.shared
    private var copy: VaultCopy { .init(tag: language.activeTag) }
    private var r18: Int { mute.hideR18 ? 0 : 2 }
    @Environment(\.pushRoute) private var push
    var body: some View {
        let matched = feed.matches(request)
        let visible = matched ? feed.page.visible(limit: preview.limit) : VaultPage()
        let images = visible.illusts
        let books = visible.novels
        let users = visible.artists
        LazyVStack(spacing: 10) {
            if matched && feed.page.incomplete {
                Text(copy("corpus_search_incomplete_banner")).font(.footnote).foregroundStyle(.secondary).padding(12)
            }
            if !images.isEmpty {
                WaterfallGrid(items: images, columns: mute.waterfallColumns, spacing: 8,
                              estimatedRelativeHeight: { $0.waterfallImageHeightRatio }, aspectRatio: { $0.imageAspectRatio }) { work in
                    NavigationLink(value: work) {
                        IllustWaterfallCell(illust: work)
                            .overlay(alignment: .bottomLeading) {
                                if let badge = feed.page.badges[work.id] {
                                    Text(badge).font(.caption2.bold()).foregroundStyle(.white).lineLimit(1)
                                        .padding(5).background(.black.opacity(0.55), in: Capsule()).padding(6)
                                }
                            }
                    }.buttonStyle(.plain).contextMenu { IllustCardMenuItems(illust: work) { images } }
                }.padding(.horizontal, 8)
            }
            if !books.isEmpty { NovelListContent(novels: books, hasMore: false, onLoadMore: nil) }
            ForEach(visible.series) { entry in
                let item = entry.item
                SeriesCard(model: SeriesCardModel(
                    title: item.title, coverUrl: item.coverUrl,
                    countText: language.t(.seriesEpisodeCount, String(item.workCount)),
                    subtitle: language.t(.seriesTotalBookmarks, RankCountFormat.compact(item.totalBookmarks)),
                    subtitleAccent: true, authorName: item.userName, authorAvatarUrl: item.userAvatarUrl, rank: item.rank
                ), onAuthorTap: {
                    if item.userId > 0 { push(.userProfile(item.userId)) }
                }).onTapGesture {
                    push(entry.novel ? .novelSeries(seriesId: entry.id) : .illustSeries(seriesId: entry.id))
                }.padding(.horizontal, 12)
            }
            ForEach(users) { artist in
                ArtistPreviewRow(user: artist.user, illusts: mute.filter(artist.illusts).filter { !mute.isIllustMuted($0.id) },
                                 subtitle: subtitle(artist), requireKnownFollowState: true)
                    .padding(.horizontal, 16)
                    .contextMenu {
                        NavigationLink(copy("corpus_artist_card_menu_open_works"),
                                       value: AppRoute.vaultArtist(id: artist.id, name: artist.user.name ?? ""))
                        NavigationLink(copy("corpus_artist_card_menu_open_profile"), value: AppRoute.userProfile(artist.id))
                    }
            }
            if matched, let error = feed.error {
                InlineError(message: error) { Task { await load(reset: feed.page.count == 0) } }
            } else if !matched || (feed.busy && feed.page.count == 0) {
                WaterfallSkeleton(columns: mute.waterfallColumns)
            } else if visible.count == 0 && feed.page.next == nil {
                ContentUnavailableView(emptyTitle, systemImage: "rectangle.stack")
            }
            if matched {
                RankPreviewFooter(count: feed.page.count, next: feed.page.next != nil || feed.page.preview)
            }
            if matched, !preview.gated, let next = feed.page.next, feed.error == nil {
                ProgressView().padding().task(id: next) { await load(reset: false) }
            }
        }.padding(.vertical, 8)
        .task(id: request) { await feed.start(request) }
    }

    private var request: VaultFeed.Request {
        .init(query: query, r18: r18, gated: preview.gated, uid: RankEntitlements.shared.owner)
    }

    private var emptyTitle: String {
        switch query {
        case .artists(let text, _), .works(let text, _): copy("corpus_search_empty", text)
        case .corpus(.artist, _): copy("corpus_artist_works_empty")
        default: copy("corpus_works_empty")
        }
    }

    private func subtitle(_ artist: ArtistRankItem) -> String {
        if let badge = feed.page.badges[artist.id] { return badge }
        if case .artists(_, true) = query {
            return copy("corpus_search_artist_avg_badge", artlistMetric(artist.avgBookmarks ?? 0), String(artist.workCount))
        }
        return copy("corpus_search_artist_total_badge", artlistMetric(artist.totalBookmarks), String(artist.workCount))
    }

    private func load(reset: Bool) async {
        await feed.load(query, r18: r18, reset: reset, gated: preview.gated)
    }
}

struct VaultHub: View {
    let selector: VaultSelector
    let name: String
    @State private var tab = 0
    @State private var filter: VaultFilters
    @State private var feed = VaultFeed()

    init(selector: VaultSelector = .all, name: String = "") {
        self.selector = selector
        self.name = name
        _filter = State(initialValue: VaultFilters.defaultFilters(for: selector))
    }
    private var cover: URL? {
        let mute = MuteStore.shared
        let works = mute.filter(Array(feed.page.illusts.prefix(preview.limit)))
        return works.first { !mute.isIllustMuted($0.id) }?.imageUrls?.large.flatMap(URL.init(string:))
    }
    @State private var stats: VaultStats?
    @State private var statsFailed = false
    @State private var tags: [CorpusTagSummary] = []
    @State private var tagFilter = ""
    @State private var tagsFailed = false
    @State private var authors: [CorpusTopicAuthor] = []
    @State private var editor: VaultChannel?
    @State private var addingTag: String?
    @State private var channels = VaultChannelStore()
    @State private var collapsed = false
    @Environment(OnboardingStore.self) private var language
    @Environment(\.rankPreview) private var preview
    @Environment(\.pushRoute) private var push
    private var copy: VaultCopy { .init(tag: language.activeTag) }
    private var home: Bool { selector == .all }
    private var title: String {
        switch selector {
        case .artist: name.isEmpty ? copy("corpus_artist_works_title") : name
        case .tag(let tag): "#" + tag
        default: copy("corpus_hub_title")
        }
    }
    private var r18: Int { MuteStore.shared.hideR18 ? 0 : 2 }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                hero
                Section {
                    switch tab {
                    case 0:
                        if case .tag(let tag) = selector, !authors.isEmpty { authorStrip(tag) }
                        VaultResults(query: .corpus(selector, filter), feed: feed)
                    case 1:
                        VaultChannels(store: channels, editor: $editor)
                    case 2: directory
                    default:
                        VaultPanorama(stats: stats, failed: statsFailed, channels: channels.items.count,
                                      tagCount: tags.count, create: { editor = VaultChannel() }, retry: { Task { await loadStats() } })
                    }
                } header: {
                    VStack(spacing: 0) {
                        if home {
                            VaultTabs(titles: ["explore","channels","tags","stats"].map { copy("corpus_hub_tab_" + $0) }, index: $tab, compact: true)
                                .overlay(alignment: .bottom) { Divider() }
                        }
                        if tab == 0 { VaultFilterBar(filter: $filter, selector: selector) }
                    }.background {
                        UnevenRoundedRectangle(topLeadingRadius: collapsed ? 0 : 26, topTrailingRadius: collapsed ? 0 : 26)
                            .fill(Theme.v3Bg).padding(.top, -8)
                    }
                }
            }
        }
        .refreshable {
            switch tab {
            case 0: await feed.refresh()
            case 2: await loadTags()
            case 3: await loadStats()
            default: channels.reload()
            }
        }
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 115 } action: { _, v in collapsed = v }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(collapsed ? title : "")
        .toolbarBackground(collapsed ? .automatic : .hidden, for: .navigationBar)
        .toolbarColorScheme(collapsed ? nil : .dark, for: .navigationBar)
        .background(Theme.v3Bg)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { push(.vaultSearch()) } label: { Image(systemName: "magnifyingglass") }
                    .accessibilityLabel(copy("corpus_search_submit"))
            }
        }
        .overlay(alignment: .bottomTrailing) {
            if tab == 1 && !channels.items.isEmpty {
                Button { editor = VaultChannel() } label: {
                    Label(copy("corpus_channel_new"), systemImage: "plus").font(.headline).padding(6)
                }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule).padding(18)
            }
        }
        .sheet(item: $editor) { channel in
            VaultChannelEditor(store: channels, channel: channel, suggestions: tags.map(\.name))
        }
        .confirmationDialog(copy("corpus_channel_pick_title"), isPresented: Binding(get: { addingTag != nil },
                                    set: { if !$0 { addingTag = nil } }), presenting: addingTag) { tag in
            Button(copy("corpus_channel_pick_create_new")) { editor = VaultChannel(tags: [tag]) }
            ForEach(channels.items.filter { $0.tags.count < 12 && !$0.tags.contains(tag) }) { channel in
                Button(channel.name) {
                    var updated = channel
                    updated.tags.append(tag)
                    channels.save(updated)
                }
            }
        }
        .onAppear { channels.reload() }
        .onChange(of: preview.gated) { _, locked in if locked { filter = VaultFilters.defaultFilters(for: selector) } }
        .task(id: RankEntitlements.shared.owner) { editor = nil; addingTag = nil; channels.reload() }
        .task { if home { await loadStats() } }
        .task(id: [r18, preview.gated ? 1 : 0]) {
            tags = []; authors = []
            if home { await loadTags() }
            if case .tag(let tag) = selector, !preview.gated {
                let response = try? await ShaftApiV2Client.shared.corpusTopicAuthors(tag: tag, r18: r18)
                if !Task.isCancelled { authors = response?.authors ?? [] }
            }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            let headline = PlazaText(value: title, size: 26, weight: 700, color: .white)
                .shadow(color: .black.opacity(0.33), radius: 5, y: 1.5)
            let eyebrow = ArtlistGlassBadge(title: copy(home ? "corpus_hub_eyebrow" :
                (title.hasPrefix("#") ? "corpus_tag_detail_eyebrow" : "corpus_artist_works_eyebrow")))
            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { headline.fixedSize(); eyebrow.fixedSize() }
                VStack(alignment: .leading, spacing: 6) {
                    headline.lineLimit(3).fixedSize(horizontal: false, vertical: true)
                    eyebrow
                }
            }
            if case .tag(let tag) = selector {
                FlowLayout(spacing: 8) {
                    heroLink(copy("tag_constellation_open_from_tag"), "sparkles") { push(.tagConstellation(tag: tag)) }
                    heroLink(copy("corpus_tag_detail_pixiv_search"), "magnifyingglass") { push(.searchResults(word: tag)) }
                    heroLink(copy("corpus_tag_detail_save_channel"), "plus") { channels.reload(); addingTag = tag }
                    heroLink(language.t(.corpusTopicAuthors), "person.2") { openAuthors(tag) }
                }.padding(.top, 16)
            } else {
                PlazaText(value: copy(home ? "corpus_hub_subtitle" : "corpus_artist_works_subtitle"),
                          size: 13, weight: 500, color: .white.opacity(0.85), lineHeight: 18).padding(.top, 6)
                if case .artist(let id) = selector {
                    FlowLayout(spacing: 8) {
                        heroLink(copy("corpus_artist_works_open_profile"), "person") { push(.userProfile(id)) }
                        heroLink(copy("corpus_search_tab_works"), "magnifyingglass") { push(.vaultSearch(query: name)) }
                    }.padding(.top, 16)
                } else {
                    Button { push(.vaultSearch()) } label: {
                        HStack(spacing: 10) {
                            Image(systemName: "magnifyingglass").font(.system(size: 18))
                            PlazaText(value: copy("corpus_hub_search_placeholder"), size: 14, weight: 500, color: .white.opacity(0.9))
                        }.padding(.horizontal, 15).padding(.vertical, 10)
                            .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                            .background(.white.opacity(0.19), in: Capsule())
                            .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.5) }
                    }.padding(.top, 16)
                    FlowLayout(spacing: 8) {
                        Button { push(.tagConstellation()) } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "sparkles").font(.system(size: 13)).foregroundStyle(Color(hex: 0xFEF08A))
                                Text(copy("tag_constellation_entry_pill")).font(.montserratBold(11.5, relativeTo: .caption))
                            }.padding(.horizontal, 12).padding(.vertical, 5)
                                .background(Color(hex: 0x7DD3FC).opacity(0.2), in: Capsule())
                                .overlay { Capsule().strokeBorder(Color(hex: 0x7DD3FC).opacity(0.4), lineWidth: 0.5) }
                                .frame(minHeight: 44).contentShape(Rectangle())
                        }
                        if let week = stats?.windows["week"] {
                            Button { tab = 3 } label: {
                                HStack(spacing: 7) {
                                    Circle().fill(Color(hex: 0x4ADE80)).frame(width: 6, height: 6)
                                    Text(copy("corpus_hub_hero_pulse_line", vaultCount(week.total_events), vaultCount(week.active_clients)))
                                    Image(systemName: "chevron.right")
                                }.font(.caption.weight(.medium)).padding(.horizontal, 11).padding(.vertical, 5)
                                    .background(.white.opacity(0.15), in: Capsule())
                            }.frame(minHeight: 44)
                        }
                    }.padding(.top, 4)
                }
            }
        }.buttonStyle(PlazaPressStyle()).foregroundStyle(.white)
            .padding(.horizontal, 16).padding(.top, 12).padding(.bottom, 44)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                // Extend the same image beneath the native bar, including pull-to-refresh overscroll.
                GeometryReader { geometry in
                    ArtlistStage(url: cover, hero: true)
                        .padding(.top, -max(0, geometry.frame(in: .global).minY))
                }
            }
            .padding(.bottom, -18)
    }

    private func heroLink(_ title: String, _ icon: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(title, systemImage: icon).font(.subheadline.bold()).padding(.horizontal, 12)
                .frame(minHeight: 38).background(.white.opacity(0.17), in: Capsule())
        }
    }

    private var directory: some View {
        LazyVStack(spacing: 14) {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(Theme.v3Text2)
                TextField(copy("corpus_tags_filter_hint"), text: $tagFilter)
                    .textInputAutocapitalization(.never).autocorrectionDisabled()
            }.font(.subheadline).padding(.horizontal, 14).frame(minHeight: 40)
                .background(ArtlistPalette.primary.opacity(0.08), in: Capsule())
                .overlay { Capsule().strokeBorder(ArtlistPalette.hairline) }
                .padding(.bottom, 6)
            let visible = tags.prefix(preview.limit).filter { tagFilter.isEmpty || $0.name.localizedCaseInsensitiveContains(tagFilter) }
            if tagsFailed { InlineError(message: language.t(.corpusTopicUnavailable)) { Task { await loadTags() } } }
            else if visible.isEmpty && !tagFilter.isEmpty {
                ContentUnavailableView(copy("corpus_tags_filter_empty", tagFilter), systemImage: "tag")
            }
            ForEach(visible) { item in
                tagCard(item)
            }
            RankPreviewFooter(count: tags.count, next: tags.count >= preview.limit)
        }.padding(.horizontal, 16).padding(.vertical, 10).frame(maxWidth: 720)
    }

    private func tagCard(_ item: CorpusTagSummary) -> some View {
        NavigationLink(value: AppRoute.corpusTagDetail(tag: item.name)) {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { index in
                        Theme.v3Surface2.aspectRatio(1, contentMode: .fit).overlay {
                            if index < item.previewURLs.count {
                                PixivAsyncImage(url: URL(string: item.previewURLs[index]), showsProgress: false).scaledToFill()
                            }
                        }.clipped()
                    }
                }.overlay(alignment: .bottomTrailing) {
                    Text(language.t(.corpusTagWorkCount, item.count.formatted()))
                        .font(.caption2.bold()).foregroundStyle(.white).padding(.horizontal, 9).padding(.vertical, 4)
                        .background(.black.opacity(0.58), in: Capsule()).padding(10)
                }
                HStack(spacing: 4) {
                    Text("#").foregroundStyle(ArtlistPalette.accent)
                    PlazaText(value: item.name, size: 16, weight: 700).lineLimit(2)
                }.padding(.leading, 16).padding(.trailing, 54).frame(minHeight: 64)
            }.clipShape(.rect(cornerRadius: 22)).vaultCard()
        }.buttonStyle(PressScaleStyle())
            .overlay(alignment: .bottomTrailing) {
                Menu {
                    Button(copy("corpus_tags_action_add_channel")) { channels.reload(); addingTag = item.name }
                    Button(copy("corpus_tags_action_open_corpus")) { push(.corpusTagDetail(tag: item.name)) }
                } label: {
                    Image(systemName: "ellipsis").rotationEffect(.degrees(90))
                        .foregroundStyle(Theme.v3Text2).frame(width: 52, height: 64)
                }
            }
    }

    private func openAuthors(_ tag: String) {
        if preview.gated { preview.open(.topic) } else { push(.corpusTopicAuthors(tag: tag)) }
    }
    private func authorStrip(_ tag: String) -> some View {
        VStack(alignment: .leading) {
            HStack {
                Text(copy("corpus_tag_detail_authors_heading")).font(.headline)
                Spacer()
                Button(copy("corpus_tag_detail_authors_all")) { openAuthors(tag) }
            }
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(authors.filter { !MuteStore.shared.isUserMuted($0.id) }.prefix(8)) { author in
                        NavigationLink(value: AppRoute.vaultArtist(id: author.id, name: author.user.name ?? "")) {
                            VStack {
                                ArtlistAvatar(name: author.user.name ?? "", url: author.user.profileImageUrls?.medium, size: 52)
                                Text(author.user.name ?? "").font(.caption).lineLimit(1)
                            }.frame(width: 78)
                        }
                    }
                }
            }.scrollIndicators(.hidden)
        }.padding(16)
    }

    private func loadStats() async {
        statsFailed = false
        stats = try? await ShaftApiV2Client.shared.vaultStats()
        statsFailed = stats == nil
    }
    private func loadTags() async {
        tagsFailed = false
        do {
            let page = try await ShaftApiV2Client.shared.corpusTags(r18: r18)
            guard !Task.isCancelled else { return }
            tags = page.filter { !MuteStore.shared.isTagNameMuted($0.name) }
        } catch { if !isCancellation(error) { tagsFailed = true } }
    }
}
