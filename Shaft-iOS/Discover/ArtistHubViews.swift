import SwiftUI

// MARK: - Artist Hub Screen (1:1 ArtistHubFragment.kt + ArtistHubTabs.kt + iOS Liquid Glass Chrome)

struct ArtistHubView: View {
    let initialTab: String?
    let initialTag: String?
    let initialTool: String?

    @State private var tab: ArtistHubTab
    @State private var stats: ArtistHubStatsResponse?
    @State private var statsLoading = false
    @State private var statsFailed = false

    // Tab 0: Explore
    @State private var exploreKind: ArtistHubKind = .all
    @State private var exploreSort: ArtistHubSort = .popular
    @State private var exploreRequestOnly = false
    @State private var exploreProfileOnly = false
    @State private var exploreExcludeAI = false

    // Tab 1: Request Plaza
    @State private var requestTag: String?
    @State private var requestSort: ArtistHubSort = .popular

    // Tab 2: Tags
    @State private var selectedTag: String?
    @State private var tagRequestOnly = false

    // Tab 3: Spotlight / Archive
    @State private var archiveLens: ArtistHubArchiveLens

    // Per-tab feed models so switching tabs preserves loaded items & pagination.
    @State private var exploreFeed = ArtistHubFeedModel()
    @State private var requestFeed = ArtistHubFeedModel()
    @State private var tagsFeed = ArtistHubFeedModel()
    @State private var archiveFeed = ArtistHubFeedModel()

    @State private var previousR18: Int?
    @State private var showSearch = false
    @State private var collapsed = false
    @State private var scrollPosition = ScrollPosition()
    @State private var mute = MuteStore.shared

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.rankPreview) private var preview

    init(initialTab: String? = nil, initialTag: String? = nil, initialTool: String? = nil) {
        self.initialTab = initialTab
        self.initialTag = initialTag
        self.initialTool = initialTool
        let cleanTag = initialTag?.trimmingCharacters(in: .whitespacesAndNewlines)
        let cleanTool = initialTool?.trimmingCharacters(in: .whitespacesAndNewlines)
        let resolvedTab: ArtistHubTab
        if let cleanTag, !cleanTag.isEmpty, initialTab == nil {
            resolvedTab = .tags
        } else if let cleanTool, !cleanTool.isEmpty, initialTab == nil {
            resolvedTab = .archive
        } else {
            resolvedTab = ArtistHubTab.fromArg(initialTab)
        }
        _tab = State(initialValue: resolvedTab)
        _selectedTag = State(initialValue: (cleanTag?.isEmpty == false) ? cleanTag : nil)
        _archiveLens = State(initialValue: (cleanTool?.isEmpty == false) ? .tool(cleanTool!) : .prolific)
    }

    private var copy: VaultCopy { .init(tag: l10n.activeTag) }
    private var r18: Int { mute.hideR18 ? 0 : 2 }
    private var uid: Int64 { RankEntitlements.shared.owner }

    private var exploreQuery: ArtistHubQuery {
        ArtistHubQuery(
            apiTab: "all",
            kind: exploreKind,
            sort: exploreSort,
            acceptRequest: exploreRequestOnly,
            hasProfile: exploreProfileOnly,
            excludeAI: exploreExcludeAI
        )
    }

    private var requestQuery: ArtistHubQuery {
        ArtistHubQuery(
            apiTab: "request",
            kind: .all,
            sort: requestSort,
            tag: requestTag,
            acceptRequest: true
        )
    }

    private var tagsQuery: ArtistHubQuery? {
        guard let tag = selectedTag?.trimmingCharacters(in: .whitespacesAndNewlines), !tag.isEmpty else {
            return nil
        }
        return ArtistHubQuery(
            apiTab: "all",
            kind: .all,
            sort: .popular,
            tag: tag,
            acceptRequest: tagRequestOnly
        )
    }

    private var archiveQuery: ArtistHubQuery {
        switch archiveLens {
        case .prolific:
            return ArtistHubQuery(apiTab: "prolific", kind: .all, sort: .prolific)
        case .series:
            return ArtistHubQuery(apiTab: "series", kind: .all, sort: .popular)
        case .tool(let key):
            return ArtistHubQuery(apiTab: "all", kind: .all, sort: .popular, tool: key, hasProfile: true)
        }
    }

    private var heroCoverURL: URL? {
        if let raw = stats?.heroBanners.first(where: { $0.hasPrefix("https://") }), let url = URL(string: raw) {
            return url
        }
        let candidates = exploreFeed.items + requestFeed.items + tagsFeed.items + archiveFeed.items
        for item in candidates where !mute.isUserMuted(item.id) {
            if let url = item.heroFallbackURL() { return url }
        }
        return nil
    }

    private var activeTabIndex: Binding<Int> {
        Binding(
            get: { ArtistHubTab.allCases.firstIndex(of: tab) ?? 0 },
            set: { nextIndex in
                let target = ArtistHubTab.allCases[nextIndex]
                if preview.gated, target != .explore {
                    preview.open(.picker)
                    return
                }
                if target == tab {
                    withAnimation(.spring(duration: 0.3)) { scrollPosition.scrollTo(edge: .top) }
                } else {
                    tab = target
                }
            }
        )
    }

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0, pinnedViews: [.sectionHeaders]) {
                hero
                Section {
                    tabFeedBody
                } header: {
                    VStack(spacing: 0) {
                        VaultTabs(
                            titles: ArtistHubTab.allCases.map { copy("artist_hub_tab_" + $0.rawValue) },
                            index: activeTabIndex,
                            compact: true
                        )
                        .overlay(alignment: .bottom) { Divider() }
                        tabControlsBar
                    }
                    .background {
                        UnevenRoundedRectangle(
                            topLeadingRadius: collapsed ? 0 : 26,
                            topTrailingRadius: collapsed ? 0 : 26
                        )
                        .fill(Theme.v3Bg)
                        .padding(.top, -8)
                    }
                }
            }
        }
        .scrollPosition($scrollPosition)
        .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 115 } action: { _, isCollapsed in
            collapsed = isCollapsed
        }
        .navigationBarTitleDisplayMode(.inline)
        .navigationTitle(collapsed ? copy("artist_hub_title") : "")
        .toolbarBackground(collapsed ? .automatic : .hidden, for: .navigationBar)
        .toolbarColorScheme(collapsed ? nil : .dark, for: .navigationBar)
        .toolbar {
            if collapsed {
                ToolbarItem(placement: .principal) {
                    VStack(spacing: 0) {
                        PlazaText(value: copy("artist_hub_title"), size: 15.5, weight: 700).lineLimit(1)
                        if let stats, stats.totalArtists > 0 {
                            Text(copy(
                                "artist_hub_hero_pulse_simple",
                                vaultCount(Int64(stats.totalArtists)),
                                vaultCount(Int64(stats.acceptRequestArtists))
                            ))
                            .font(.custom("Montserrat-Medium", size: 11, relativeTo: .caption2))
                            .monospacedDigit()
                            .foregroundStyle(Theme.v3Text2)
                            .lineLimit(1)
                        }
                    }
                }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { openSearchOrGate() } label: {
                    Image(systemName: "magnifyingglass")
                }
                .accessibilityLabel(l10n.t(.searchTitle))
            }
        }
        .background(Theme.v3Bg.ignoresSafeArea())
        .refreshable {
            await loadStats(force: true)
            await activeFeedModel.refresh()
        }
        .sheet(isPresented: $showSearch) {
            ArtistHubSearchSheet(r18: r18) { tag in
                showSearch = false
                selectTagFromCard(tag)
            }
        }
        .task(id: r18) {
            if let prev = previousR18, ArtistHubRules.shouldResetTagsOnRatingChange(previousR18: prev, nextR18: r18) {
                selectedTag = nil
                requestTag = nil
            }
            previousR18 = r18
            await loadStats(force: true)
        }
        .onChange(of: preview.gated, initial: true) { _, locked in
            if locked {
                tab = .explore
                if !exploreQuery.allowsFirstPagePreview {
                    resetExploreFilters(includeKindAndSort: true)
                }
            }
        }
    }

    // MARK: - Atmospheric Collapsible Hero

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            let headline = PlazaText(value: copy("artist_hub_title"), size: 26, weight: 700, color: .white)
                .shadow(color: .black.opacity(0.33), radius: 5, y: 1.5)
            let eyebrow = PlazaText(value: copy("artist_hub_eyebrow"), size: 10.5, weight: 700, color: .white.opacity(0.90))
                .tracking(1.05)
                .padding(.horizontal, 9)
                .padding(.vertical, 3)
                .background(.white.opacity(0.15), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.5) }

            ViewThatFits(in: .horizontal) {
                HStack(spacing: 10) { headline.fixedSize(); eyebrow.fixedSize() }
                VStack(alignment: .leading, spacing: 6) {
                    headline.lineLimit(2).fixedSize(horizontal: false, vertical: true)
                    eyebrow
                }
            }

            PlazaText(
                value: copy("artist_hub_subtitle"),
                size: 13,
                weight: 500,
                color: .white.opacity(0.85),
                lineHeight: 18
            )
            .lineLimit(2)
            .padding(.top, 6)

            Button { openSearchOrGate() } label: {
                HStack(spacing: 10) {
                    Image(systemName: "magnifyingglass").font(.system(size: 17, weight: .medium))
                    PlazaText(
                        value: copy("artist_hub_search_placeholder"),
                        size: 13.5,
                        weight: 500,
                        color: .white.opacity(0.92)
                    )
                    .lineLimit(1)
                }
                .padding(.horizontal, 15)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity, minHeight: 46, alignment: .leading)
                .background(.white.opacity(0.19), in: Capsule())
                .overlay { Capsule().strokeBorder(.white.opacity(0.28), lineWidth: 0.5) }
            }
            .buttonStyle(PlazaPressStyle())
            .padding(.top, 16)

            if let stats, stats.totalArtists > 0 {
                Button {
                    if preview.gated { preview.open(.picker) } else { tab = .request }
                } label: {
                    HStack(spacing: 7) {
                        Circle().fill(Color(hex: 0x34D399)).frame(width: 6, height: 6)
                        Text(copy(
                            "artist_hub_hero_pulse_line",
                            vaultCount(Int64(stats.totalArtists)),
                            vaultCount(Int64(stats.profiledArtists)),
                            vaultCount(Int64(stats.acceptRequestArtists))
                        ))
                        .font(.custom("Montserrat-SemiBold", size: 11.5, relativeTo: .caption2))
                        .monospacedDigit()
                        .lineLimit(1)
                        Image(systemName: "chevron.right")
                            .font(.system(size: 10, weight: .semibold))
                            .foregroundStyle(.white.opacity(0.80))
                    }
                    .padding(.horizontal, 11)
                    .padding(.vertical, 5)
                    .background(.white.opacity(0.15), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
                }
                .buttonStyle(PlazaPressStyle())
                .padding(.top, 12)
            }
        }
        .foregroundStyle(.white)
        .frame(maxWidth: 720, alignment: .leading)
        .padding(.horizontal, 16)
        .padding(.top, 12)
        .padding(.bottom, 44)
        .frame(maxWidth: .infinity)
        .background {
            GeometryReader { geometry in
                ArtlistStage(url: heroCoverURL, hero: true)
                    .padding(.top, -max(0, geometry.frame(in: .global).minY))
            }
        }
        .padding(.bottom, -18)
    }

    // MARK: - Per-Tab Filter Toolbars

    @ViewBuilder
    private var tabControlsBar: some View {
        switch tab {
        case .explore: exploreControls
        case .request: requestControls
        case .tags: tagsControls
        case .archive: archiveControls
        }
    }

    private var exploreControls: some View {
        VStack(spacing: 0) {
            HStack(spacing: 6) {
                Menu {
                    ForEach(ArtistHubKind.allCases) { kind in
                        Button {
                            applyExploreChange { exploreKind = kind }
                        } label: {
                            Label(
                                copy("artist_hub_kind_" + kind.rawValue),
                                systemImage: exploreKind == kind ? "checkmark" : "square.grid.2x2"
                            )
                        }
                    }
                } label: {
                    dropdownPill(
                        title: copy("artist_hub_kind_" + exploreKind.rawValue),
                        icon: nil,
                        accented: exploreKind != .all
                    )
                }

                Spacer(minLength: 4)

                Menu {
                    ForEach(ArtistHubSort.allCases) { sort in
                        Button {
                            applyExploreChange { exploreSort = sort }
                        } label: {
                            Label(
                                copy("artist_hub_sort_" + sort.rawValue),
                                systemImage: exploreSort == sort ? "checkmark" : "arrow.up.arrow.down"
                            )
                        }
                    }
                } label: {
                    dropdownPill(
                        title: copy("artist_hub_sort_short_" + exploreSort.rawValue),
                        icon: "arrow.up.arrow.down",
                        accented: exploreSort != .popular
                    )
                }

                let activeFilterCount = (exploreRequestOnly ? 1 : 0) + (exploreProfileOnly ? 1 : 0) + (exploreExcludeAI ? 1 : 0)
                Menu {
                    Toggle(
                        copy("artist_hub_filter_request_only"),
                        isOn: Binding(get: { exploreRequestOnly }, set: { v in applyExploreChange { exploreRequestOnly = v } })
                    )
                    Toggle(
                        copy("artist_hub_filter_profile_only"),
                        isOn: Binding(get: { exploreProfileOnly }, set: { v in applyExploreChange { exploreProfileOnly = v } })
                    )
                    Toggle(
                        copy("artist_hub_filter_exclude_ai"),
                        isOn: Binding(get: { exploreExcludeAI }, set: { v in applyExploreChange { exploreExcludeAI = v } })
                    )
                    if activeFilterCount > 0 {
                        Divider()
                        Button(copy("artist_hub_filter_reset")) { resetExploreFilters(includeKindAndSort: false) }
                    }
                } label: {
                    dropdownPill(
                        title: activeFilterCount == 0
                            ? copy("artist_hub_filter_title")
                            : copy("artist_hub_filter_count", String(activeFilterCount)),
                        icon: "line.3.horizontal.decrease",
                        accented: activeFilterCount > 0
                    )
                }
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)

            if exploreQuery.hasActiveExploreFilters {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if exploreRequestOnly {
                            removableFilterChip(copy("artist_hub_filter_request_only")) { exploreRequestOnly = false }
                        }
                        if exploreProfileOnly {
                            removableFilterChip(copy("artist_hub_filter_profile_only")) { exploreProfileOnly = false }
                        }
                        if exploreExcludeAI {
                            removableFilterChip(copy("artist_hub_filter_exclude_ai")) { exploreExcludeAI = false }
                        }
                        Button { resetExploreFilters(includeKindAndSort: false) } label: {
                            Text(copy("artist_hub_filter_reset"))
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(ArtlistPalette.accent)
                                .padding(.horizontal, 8)
                                .frame(minHeight: 30)
                        }
                        .buttonStyle(.plain)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 8)
                }
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            Divider()
        }
    }

    private var requestControls: some View {
        let requestTags = (stats?.hotTags ?? []).filter { $0.requestCount > 0 && !mute.isTagNameMuted($0.name) }.prefix(20)
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        ArtistFilterPill(
                            title: copy("artist_hub_request_all_tags"),
                            selected: requestTag == nil,
                            emerald: true
                        ) { requestTag = nil }

                        ForEach(Array(requestTags)) { item in
                            ArtistFilterPill(
                                title: "#\(item.name) · \(item.requestCount)",
                                selected: requestTag == item.name,
                                emerald: true
                            ) { requestTag = item.name }
                        }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 4)
                }

                Menu {
                    ForEach([ArtistHubSort.popular, .p50, .recent]) { sort in
                        Button { requestSort = sort } label: {
                            Label(
                                copy("artist_hub_sort_" + sort.rawValue),
                                systemImage: requestSort == sort ? "checkmark" : "arrow.up.arrow.down"
                            )
                        }
                    }
                } label: {
                    dropdownPill(
                        title: copy("artist_hub_sort_short_" + requestSort.rawValue),
                        icon: "arrow.up.arrow.down",
                        accented: requestSort != .popular
                    )
                }
                .padding(.trailing, 12)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
            Divider()
        }
    }

    private var tagsControls: some View {
        let hotTags = (stats?.hotTags ?? []).filter { !mute.isTagNameMuted($0.name) }
        let pinnedCustom = selectedTag.flatMap { tag in
            hotTags.contains(where: { $0.name == tag }) ? nil : tag
        }
        return VStack(spacing: 0) {
            HStack(spacing: 6) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) {
                        if let pinnedCustom {
                            ArtistFilterPill(title: "#\(pinnedCustom)", selected: true, emerald: false) {
                                selectedTag = pinnedCustom
                            }
                        }
                        ForEach(hotTags) { item in
                            ArtistFilterPill(
                                title: "#\(item.name) · \(item.artistCount)",
                                selected: selectedTag == item.name,
                                emerald: false
                            ) { selectedTag = item.name }
                        }
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 4)
                }

                ArtistFilterPill(
                    title: copy("artist_hub_badge_request"),
                    selected: tagRequestOnly,
                    emerald: true
                ) { tagRequestOnly.toggle() }
                .padding(.trailing, 12)
            }
            .padding(.vertical, 8)
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
            Divider()
        }
    }

    private var archiveControls: some View {
        let tools = stats?.toolBuckets ?? []
        return VStack(spacing: 0) {
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ArtistFilterPill(
                        title: copy("artist_hub_lens_prolific"),
                        selected: archiveLens == .prolific,
                        emerald: false
                    ) { archiveLens = .prolific }

                    ArtistFilterPill(
                        title: copy("artist_hub_lens_series"),
                        selected: archiveLens == .series,
                        emerald: false
                    ) { archiveLens = .series }

                    ForEach(tools) { bucket in
                        ArtistFilterPill(
                            title: "\(bucket.label) · \(bucket.count)",
                            selected: archiveLens == .tool(bucket.key),
                            emerald: false
                        ) { archiveLens = .tool(bucket.key) }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .frame(maxWidth: 720)
            .frame(maxWidth: .infinity)
            Divider()
        }
    }

    // MARK: - Active Tab Feed

    @ViewBuilder
    private var tabFeedBody: some View {
        switch tab {
        case .explore:
            ArtistHubFeedList(
                source: .directory(exploreQuery),
                r18: r18,
                uid: uid,
                feed: exploreFeed,
                emptyTitle: copy("artist_hub_directory_empty"),
                onSelectTag: selectTagFromCard
            )
        case .request:
            ArtistHubFeedList(
                source: .directory(requestQuery),
                r18: r18,
                uid: uid,
                feed: requestFeed,
                emptyTitle: copy("artist_hub_directory_empty"),
                onSelectTag: selectTagFromCard
            )
        case .tags:
            if let tagsQuery {
                ArtistHubFeedList(
                    source: .directory(tagsQuery),
                    r18: r18,
                    uid: uid,
                    feed: tagsFeed,
                    emptyTitle: copy("artist_hub_directory_empty"),
                    onSelectTag: selectTagFromCard
                )
            } else {
                tagsPendingState
            }
        case .archive:
            ArtistHubFeedList(
                source: .directory(archiveQuery),
                r18: r18,
                uid: uid,
                feed: archiveFeed,
                emptyTitle: copy("artist_hub_directory_empty"),
                onSelectTag: selectTagFromCard
            )
        }
    }

    private var tagsPendingState: some View {
        VStack(spacing: 14) {
            if statsLoading {
                ProgressView().controlSize(.regular)
            } else {
                PlazaText(value: copy("artist_hub_unavailable"), size: 13.5, weight: 500, color: Theme.v3Text2)
                    .multilineTextAlignment(.center)
                if statsFailed {
                    Button(copy("corpus_stats_retry")) {
                        Task { await loadStats(force: true) }
                    }
                    .buttonStyle(.borderedProminent)
                    .buttonBorderShape(.capsule)
                }
            }
        }
        .padding(.horizontal, 32)
        .padding(.top, 56)
        .padding(.bottom, 32)
        .frame(maxWidth: .infinity)
    }

    private var activeFeedModel: ArtistHubFeedModel {
        switch tab {
        case .explore: exploreFeed
        case .request: requestFeed
        case .tags: tagsFeed
        case .archive: archiveFeed
        }
    }

    // MARK: - Helpers

    private func dropdownPill(title: String, icon: String?, accented: Bool) -> some View {
        HStack(spacing: 4) {
            if let icon {
                Image(systemName: icon)
                    .font(.system(size: 11, weight: .semibold))
                    .foregroundStyle(accented ? ArtlistPalette.accent : Theme.v3Text2)
            }
            Text(title)
                .font(.system(size: 12.5, weight: .semibold))
                .monospacedDigit()
                .foregroundStyle(accented ? ArtlistPalette.accent : Theme.v3Text1)
            Image(systemName: "chevron.down")
                .font(.system(size: 10, weight: .semibold))
                .foregroundStyle(accented ? ArtlistPalette.accent : Theme.v3Text2)
        }
        .fixedSize()
        .padding(.horizontal, 10)
        .frame(minHeight: 32)
        .background(ArtlistPalette.primary.opacity(accented ? 0.15 : 0.08), in: Capsule())
        .overlay {
            Capsule().strokeBorder(accented ? ArtlistPalette.primary.opacity(0.30) : ArtlistPalette.hairline, lineWidth: 0.5)
        }
        .frame(minHeight: 40)
        .contentShape(Rectangle())
    }

    private func removableFilterChip(_ title: String, remove: @escaping () -> Void) -> some View {
        Button(action: remove) {
            HStack(spacing: 5) {
                Text(title).font(.system(size: 11.5, weight: .semibold))
                Image(systemName: "xmark").font(.system(size: 9.5, weight: .bold))
            }
            .foregroundStyle(ArtlistPalette.accent)
            .padding(.horizontal, 10)
            .padding(.vertical, 5)
            .background(ArtlistPalette.primary.opacity(0.15), in: Capsule())
            .overlay { Capsule().strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5) }
        }
        .buttonStyle(PressScaleStyle())
    }

    private func applyExploreChange(_ mutate: () -> Void) {
        if preview.gated {
            preview.open(.picker)
            return
        }
        mutate()
    }

    private func resetExploreFilters(includeKindAndSort: Bool) {
        if includeKindAndSort {
            exploreKind = .all
            exploreSort = .popular
        }
        exploreRequestOnly = false
        exploreProfileOnly = false
        exploreExcludeAI = false
    }

    private func openSearchOrGate() {
        if preview.gated {
            preview.open(.picker)
        } else {
            showSearch = true
        }
    }

    private func selectTagFromCard(_ tag: String) {
        let clean = tag.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !clean.isEmpty else { return }
        if preview.gated {
            preview.open(.picker)
            return
        }
        selectedTag = clean
        tab = .tags
    }

    private func loadStats(force: Bool) async {
        guard force || stats == nil else { return }
        statsLoading = true
        statsFailed = false
        defer { statsLoading = false }
        do {
            let fetched = try await ShaftApiV2Client.shared.artistHubStats(r18: r18)
            guard !Task.isCancelled else { return }
            stats = fetched
            if selectedTag == nil,
               let firstTag = fetched.hotTags.first(where: { !mute.isTagNameMuted($0.name) })?.name {
                selectedTag = firstTag
            }
        } catch {
            if !isCancellation(error) {
                statsFailed = true
            }
        }
    }
}

// MARK: - Shared Filter Pill & Feed List

struct ArtistFilterPill: View {
    let title: String
    let selected: Bool
    let emerald: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 12.5, weight: selected ? .bold : .medium))
                .monospacedDigit()
                .foregroundStyle(selected ? .white : Theme.v3Text1)
                .lineLimit(1)
                .fixedSize()
                .padding(.horizontal, 12)
                .frame(minHeight: 34)
                .background(selected ? (emerald ? Color(hex: 0x059669) : ArtlistPalette.primary) : ArtlistPalette.card, in: Capsule())
                .overlay {
                    if !selected {
                        Capsule().strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5)
                    }
                }
        }
        .buttonStyle(PressScaleStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ArtistHubFeedList: View {
    let source: ArtistHubFeedModel.Source
    let r18: Int
    let uid: Int64
    let feed: ArtistHubFeedModel
    let emptyTitle: String
    let onSelectTag: (String) -> Void

    @Environment(\.rankPreview) private var preview
    @State private var mute = MuteStore.shared

    private var request: ArtistHubFeedModel.Request {
        .init(source: source, r18: r18, gated: preview.gated, uid: uid)
    }

    private var visibleArtists: [ArtistHubItem] {
        guard feed.matches(request) else { return [] }
        return Array(feed.items.prefix(preview.limit)).filter { !mute.isUserMuted($0.id) }
    }

    var body: some View {
        let matched = feed.matches(request)
        let artists = visibleArtists
        LazyVStack(spacing: 12) {
            if !matched || (feed.busy && feed.items.isEmpty) {
                ForEach(0..<3, id: \.self) { _ in
                    ArtistHubCardSkeleton()
                }
            } else if let error = feed.error, artists.isEmpty {
                InlineError(message: error) { Task { await feed.refresh() } }
                    .padding(.top, 24)
            } else if artists.isEmpty {
                ContentUnavailableView(emptyTitle, systemImage: "person.2.slash")
                    .padding(.top, 36)
            } else {
                ForEach(artists) { artist in
                    let mirrored = feed.mirroredOwner == InteractionStore.shared.ownerUid &&
                        feed.mirroredFollowed.contains(artist.id)
                    ArtistHubCard(
                        item: artist,
                        mirroredFollow: mirrored,
                        onSelectTag: onSelectTag
                    )
                }
                if let error = feed.error {
                    InlineError(message: error) { Task { await feed.loadMore() } }
                }
                RankPreviewFooter(count: feed.items.count, next: feed.nextCursor != nil || feed.preview)
                if !preview.gated, let cursor = feed.nextCursor, feed.error == nil {
                    ProgressView()
                        .padding(14)
                        .task(id: cursor) { await feed.loadMore() }
                }
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 16)
        .padding(.bottom, 24)
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
        .task(id: request) { await feed.start(request) }
    }
}
