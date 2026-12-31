import SwiftUI

struct RankCover: Decodable, Sendable {
    let id: Int64
    let user_id: Int64?
    let ai_type: Int?
    let square_medium: String?

    var url: URL? {
        guard let text = square_medium?.trimmingCharacters(in: .whitespacesAndNewlines),
              let url = URL(string: text), url.scheme == "https", url.host != nil,
              !text.lowercased().contains("limit_"), !text.lowercased().contains("no_profile") else { return nil }
        return url
    }

    static func resolve(_ candidates: [String: [Self]], order: [String], allowed: (String, Self) -> Bool) -> [String: URL] {
        var seen = Set<Int64>()
        var results: [String: URL] = [:]
        for key in order where results[key] == nil {
            let available = (candidates[key] ?? []).filter { $0.url != nil && allowed(key, $0) }
            if let candidate = available.first(where: { !seen.contains($0.id) }) ?? available.first {
                results[key] = candidate.url
                seen.insert(candidate.id)
            }
        }
        return results
    }
}

extension ShaftApiV2Client {
    func rankCovers(v2: Bool) async -> [String: [RankCover]] {
        struct Response: Decodable { let covers: [String: [RankCover?]?] }
        do {
            let data = v2 ? try await getData(path: "/api/v1/discover/rank-covers", query: [])
                          : try await getCorpusData(path: "/v1/discover/rank-covers", query: [])
            return try JSONDecoder().decode(Response.self, from: data).covers.mapValues { ($0 ?? []).compactMap { $0 } }
        } catch { return [:] }
    }
}

struct DiscoveryRanks: View {
    let artworks: [Illust]
    let refresh: Int
    @State private var category = 0
    @State private var candidates: [String: [RankCover]] = [:]
    @Environment(OnboardingStore.self) private var language
    @Environment(\.dynamicTypeSize) private var typeSize
    @Environment(\.colorScheme) private var scheme
    private var copy: VaultCopy { .init(tag: language.activeTag) }

    struct Entry: Identifiable {
        let id: String
        let title: LocalizedKey?
        let subtitle: String
        let icon: String
        let route: AppRoute

        init(_ id: String, _ title: LocalizedKey?, _ subtitle: String, _ icon: String, _ route: AppRoute) {
            self.id = id
            self.title = title
            self.subtitle = subtitle
            self.icon = icon
            self.route = route
        }
    }

    static let categories = ["featured", "works", "artists", "tags", "time"]
    private static let consistent = Entry("consistent_artists", nil, "consistent_artists", "person.badge.shield.checkmark", .discoveryRank(.consistent))
    static let catalog: [[Entry]] = [
        [.init("conversion_works", nil, "conversion", "sparkles", .discoveryRank(.conversion)),
         .init("ugoira_works", nil, "ugoira_works", "play.fill", .discoveryRank(.ugoira)),
         .init("series_works", nil, "series_works", "list.bullet", .discoveryRank(.series)),
         .init("novel_works", nil, "novel_works", "book.fill", .discoveryRank(.novel))],
        [.init("wallpaper_rank", .wallpaperRank, "wallpaper", "iphone", .wallpaperRank),
         .init("ugoira_rank", .ugoiraRank, "ugoira", "play.fill", .ugoiraRank),
         .init("series_rank", .seriesRank, "series", "books.vertical.fill", .seriesRank),
         .init("novel_length_rank", .novelLengthRank, "novel_length", "book.fill", .novelLengthRank),
         .init("ai_rank", .aiRank, "ai", "sparkles", .bookmarkRank(aiOnly: true))],
        [.init("artist_hub", nil, "artist_hub", "sparkles", .artistHub()),
         .init("artist_rank", .artistRank, "artist", "person.fill", .artistRank(mode: "total")),
         .init("trending_artists", .trendingArtists, "trending_artists", "flame.fill", .trendingArtists),
         .init("artist_avg_rank", .artistAvgRank, "artist_avg", "star.fill", .artistRank(mode: "avg")), consistent],
        [.init("tag_constellation", nil, "tag_constellation", "sparkles", .tagConstellation()),
         .init("tag_rank", .tagRank, "tag", "tag.fill", .tagRank),
         .init("corpus_library", .corpusLibrary, "corpus", "magnifyingglass", .corpusLibrary),
         .init("single_works", nil, "single", "photo", .discoveryRank(.single)),
         .init("gallery_works", nil, "gallery", "square.grid.2x2.fill", .discoveryRank(.gallery))],
        [.init("rising_works", nil, "rising_works", "flame.fill", .discoveryRank(.rising)),
         .init("month_rank", .monthRank, "month", "calendar", .monthRank),
         .init("year_rank", .yearRank, "year", "calendar.circle", .yearRank)]
    ]

    private var covers: [String: URL] {
        let mute = MuteStore.shared
        return RankCover.resolve(candidates, order: Self.catalog.flatMap { $0.map(\.id) }) { key, item in
            !mute.isIllustMuted(item.id) && !mute.isUserMuted(item.user_id ?? 0) &&
                (key == "ai_rank" || item.ai_type != 2 || !AppSettingsStore.shared.deleteAIIllust)
        }
    }

    private var heroURL: URL? {
        let mute = MuteStore.shared
        return mute.filter(artworks).first { work in
            work.xRestrict == 0 && !mute.isIllustMuted(work.id) && work.imageUrls?.large != nil
        }?.imageUrls?.large.flatMap(URL.init(string:))
    }

    var body: some View {
        let resolved = covers
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 9) {
                Capsule().fill(LinearGradient(colors: [ArtlistPalette.accent, .purple], startPoint: .top, endPoint: .bottom))
                    .frame(width: 4, height: 18)
                PlazaText(value: language.t(.shaftRankings), size: 19, weight: 700, lineHeight: 25.65).accessibilityAddTraits(.isHeader)
            }.padding(.horizontal, 20).padding(.bottom, 14)
            NavigationLink(value: AppRoute.dailyRecommendations) { hero }.buttonStyle(PlazaPressStyle()).padding(.horizontal, 20)
            ViewThatFits(in: .horizontal) {
                if typeSize < .accessibility1 { quickGrid(4).frame(minWidth: 318) }
                quickGrid(2)
            }.padding(.horizontal, 20).padding(.top, 16)
            VaultTabs(titles: Self.categories.map { copy("discover_rank_tab_" + $0) }, index: $category).padding(.top, 14)
            ViewThatFits(in: .horizontal) {
                if typeSize < .accessibility1 { grid(2, resolved).frame(minWidth: 560) }
                grid(1, resolved)
            }.id(category).transition(.opacity).padding(.top, 10).padding(.horizontal, 20)
        }.padding(.top, 24)
        .task(id: refresh) {
            let client = ShaftApiV2Client.shared
            async let primary = client.rankCovers(v2: false)
            async let secondary = client.rankCovers(v2: true)
            let merged = await primary.merging(secondary, uniquingKeysWith: +)
            if !Task.isCancelled { candidates = merged }
        }
    }

    private var hero: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 6) {
                Image(systemName: "sparkles").font(.system(size: 14))
                PlazaText(value: copy("discover_rank_hero_daily_badge"), size: 11, weight: 700, color: Color(hex: 0x7CF4EA))
            }.foregroundStyle(Color(hex: 0x7CF4EA))
            HStack(spacing: 4) {
                PlazaText(value: language.t(.dailyRecommendations), size: 23, weight: 700, color: .white, lineHeight: 29.44)
                Image(systemName: "arrow.right").font(.system(size: 17)).foregroundStyle(.white)
            }.padding(.top, 10)
            PlazaText(value: copy("discover_rank_desc_daily"), size: 13, color: .white.opacity(0.88), lineHeight: 19.24)
                .padding(.top, 6)
        }.padding(20).frame(maxWidth: .infinity, minHeight: 146, alignment: .leading)
            .background {
                ZStack {
                    DailyRankBackdrop()
                    if let heroURL {
                        Color.clear.overlay { PixivAsyncImage(url: heroURL, showsProgress: false).scaledToFill() }.clipped()
                    }
                    let tint = Color(hex: 0x101328)
                    LinearGradient(stops: [.init(color: tint.opacity(0.88), location: 0),
                                           .init(color: tint.opacity(0.72), location: 0.44),
                                           .init(color: tint.opacity(0.34), location: 0.74),
                                           .init(color: tint.opacity(0.08), location: 1)],
                                   startPoint: .leading, endPoint: .trailing)
                    LinearGradient(colors: [.clear, tint.opacity(0.30)], startPoint: UnitPoint(x: 0.5, y: 0.58), endPoint: .bottom)
                }
            }.clipShape(.rect(cornerRadius: 26))
            .overlay { RoundedRectangle(cornerRadius: 26).strokeBorder(.primary.opacity(0.12), lineWidth: 0.5) }
    }

    private func quickGrid(_ count: Int) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: count), spacing: 10) {
            tile(.bookmarkRank(aiOnly: false), copy("discover_rank_quick_bookmark"), "heart.fill",
                 Color(light: 0xFDE8F0, dark: 0x391F29), Color(light: 0xC22D65, dark: 0xFF7AA8))
            tile(.viewRank, copy("discover_rank_quick_view"), "eye.fill",
                 Color(light: 0xE6F2FF, dark: 0x1A2C40), Color(light: 0x1766B8, dark: 0x69BAFF))
            tile(.artistRank(mode: "total"), copy("discover_rank_quick_artist"), "person.fill",
                 Color(light: 0xEFE8FF, dark: 0x2B2042), Color(light: 0x6340C2, dark: 0xB89CFF))
            tile(.sfwRank, language.t(.sfwRank), "checkmark.circle.fill",
                 Color(light: 0xE5F7EF, dark: 0x18352A), Color(light: 0x127850, dark: 0x5AE2B0))
        }
    }

    private func tile(_ route: AppRoute, _ title: String, _ icon: String, _ fill: Color, _ ink: Color) -> some View {
        NavigationLink(value: route) {
            VStack(spacing: 11) {
                Image(systemName: icon).font(.system(size: 19)).foregroundStyle(ink)
                    .frame(width: 54, height: 54).background(fill, in: .rect(cornerRadius: 17))
                    .overlay { RoundedRectangle(cornerRadius: 17).strokeBorder(ink.opacity(scheme == .dark ? 0.24 : 0.2), lineWidth: 0.5) }
                PlazaText(value: title, size: 12, weight: 500).fixedSize(horizontal: false, vertical: true)
            }.padding(.vertical, 6).padding(.horizontal, 4)
        }.buttonStyle(PlazaPressStyle())
    }

    private func grid(_ count: Int, _ covers: [String: URL]) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: count), spacing: 10) {
            ForEach(Self.catalog[category]) { item in
                NavigationLink(value: item.route) {
                    HStack(spacing: 0) {
                        ZStack {
                            RankBadgeArt(style: item.subtitle, icon: item.icon)
                            if let url = covers[item.id] {
                                PixivAsyncImage(url: url, showsProgress: false, placeholder: .clear).scaledToFill()
                            }
                        }.frame(width: 60, height: 60).clipShape(.rect(cornerRadius: 14))
                        VStack(alignment: .leading, spacing: 4) {
                            let heading = item.title.map { language.t($0) }
                                ?? copy(item.id + (["artist_hub", "tag_constellation"].contains(item.id) ? "_title" : "_rank"))
                            PlazaText(value: heading, size: 16, weight: 600)
                            PlazaText(value: copy("discover_rank_desc_" + item.subtitle), size: 12.5, color: Theme.v3Text2)
                        }.padding(.leading, 14).padding(.trailing, 10).frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.right").foregroundStyle(.secondary).font(.subheadline).frame(width: 20)
                    }.padding(.leading, 12).padding(.trailing, 14).padding(.vertical, 12)
                        .frame(minHeight: 84).vaultCard()
                }.buttonStyle(PlazaPressStyle()).accessibilityIdentifier("discovery-rank-" + item.id)
            }
        }
    }
}

struct DiscoveryRankPage: View {
    let rank: DiscoveryRank
    @State private var feed = VaultFeed()
    @State private var index = 0
    @State private var sort = "popular"
    @State private var collapsed = false
    @Environment(\.rankPreview) private var preview
    @Environment(OnboardingStore.self) private var language
    private var copy: VaultCopy { .init(tag: language.activeTag) }
    private var title: String { copy(rank.rawValue + "_rank_title") }
    private var query: VaultQuery {
        .rank(rank, rank.options[preview.gated ? 0 : index], sort: preview.gated ? "popular" : sort)
    }
    private var titles: [String] { rank.options.map { copy(rank.rawValue + "_tab_" + $0) } }

    var body: some View {
        Group {
            if rank.hasHero {
                ScrollView {
                    LazyVStack(spacing: 0, pinnedViews: .sectionHeaders) {
                        header
                        Section {
                            VaultResults(query: query, feed: feed)
                        } header: {
                            filters
                        }
                    }
                }
                .nativeScrollEdges()
                .refreshable { await feed.refresh() }
                .onScrollGeometryChange(for: Bool.self) { $0.contentOffset.y + $0.contentInsets.top > 104 }
                    action: { _, flag in collapsed = flag }
                .navigationTitle(collapsed ? title : "")
                .toolbarBackground(collapsed ? .automatic : .hidden, for: .navigationBar)
                .toolbarColorScheme(collapsed ? nil : .dark, for: .navigationBar)
            } else {
                VStack(spacing: 0) {
                    VaultTabs(titles: titles, index: Binding(get: { index }, set: choose))
                    ScrollView { VaultResults(query: query, feed: feed) }
                        .refreshable { await feed.refresh() }
                }.navigationTitle(title)
            }
        }
        .background(Theme.v3Bg).navigationBarTitleDisplayMode(.inline)
        .onChange(of: preview.gated) { _, locked in
            if locked { index = 0; sort = "popular" }
        }
    }

    private func choose(_ value: Int) {
        if preview.gated && value != 0 { preview.open(.picker) } else { index = value }
    }

    private var header: some View {
        let current = feed.matches(.init(query: query, r18: MuteStore.shared.hideR18 ? 0 : 2,
                                         gated: preview.gated, uid: RankEntitlements.shared.owner))
        let page = current ? feed.page.visible(limit: preview.limit) : VaultPage()
        return VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 8) {
                eyebrow(copy("harvest_rank_eyebrow_max"), brand: true)
                if let total = page.total, total > 0 {
                    eyebrow(copy("harvest_rank_total_count", total.formatted())).transition(.opacity)
                }
            }.animation(.easeInOut(duration: 0.22), value: page.total)
            PlazaText(value: title, size: 24, weight: 700, color: .white).shadow(radius: 3, y: 1).padding(.top, 8)
            PlazaText(value: copy("discover_rank_desc_" + rank.rawValue), size: 13, weight: 500, color: .white.opacity(0.87))
                .fixedSize(horizontal: false, vertical: true).padding(.top, 5)
        }.padding(.horizontal, 20).padding(.top, 12).padding(.bottom, 38)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background {
                GeometryReader { geometry in
                    ArtlistStage(url: page.safeCover, hero: true)
                        .padding(.top, -max(0, geometry.frame(in: .global).minY))
                }
            }.padding(.bottom, -18)
    }

    private func eyebrow(_ text: String, brand: Bool = false) -> some View {
        PlazaText(value: text, size: 10.5, weight: 700, color: .white.opacity(0.94))
            .tracking(brand ? 0.84 : 0).padding(.horizontal, 9).padding(.vertical, 3)
            .background(.white.opacity(brand ? 0.2 : 0.15), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(brand ? 0.30 : 0.24), lineWidth: 0.5) }
    }

    private var filters: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                ScrollView(.horizontal) { options }.scrollIndicators(.hidden)
                    .frame(minWidth: 114, idealWidth: 114, maxWidth: .infinity)
                sorting
            }
            VStack(alignment: .trailing, spacing: 0) {
                ScrollView(.horizontal) { options }.scrollIndicators(.hidden)
                ScrollView(.horizontal) { sorting }.scrollIndicators(.hidden)
            }
        }
        .padding(.horizontal, 14).padding(.top, 7).padding(.bottom, 5)
        .background(Theme.v3Bg, in: .rect(topLeadingRadius: 18, topTrailingRadius: 18))
        .overlay(alignment: .bottom) { Divider() }
        .sensoryFeedback(.selection, trigger: query) { _, _ in AppSettingsStore.shared.hapticControlsEnable }
    }

    private var options: some View {
        HStack(spacing: 8) {
            ForEach(rank.options.indices, id: \.self) { i in
                let selected = i == index
                Button { choose(i) } label: {
                    PlazaText(value: titles[i], size: 12.5, weight: 600, color: selected ? .white : Theme.v3Text2)
                        .fixedSize().padding(.horizontal, 14).padding(.vertical, 6).frame(minHeight: 34)
                        .background(selected ? Theme.brand : Theme.v3Surface2, in: Capsule())
                        .overlay { Capsule().strokeBorder(selected ? .clear : ArtlistPalette.hairline, lineWidth: 0.5) }
                        .frame(minHeight: 44).contentShape(Rectangle())
                }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
            }
        }.fixedSize()
    }

    @ViewBuilder private var sorting: some View {
        if rank.supportsSort {
            HStack(spacing: 0) {
                ForEach(["popular", "recent"], id: \.self) { key in
                    let selected = sort == key
                    Button {
                        if preview.gated && key != "popular" { preview.open(.picker) } else { sort = key }
                    } label: {
                        PlazaText(value: copy("series_works_sort_" + key), size: 11.5, weight: 600,
                                  color: selected ? Theme.brand : Theme.v3Text2)
                            .fixedSize().padding(.horizontal, 10).padding(.vertical, 4).frame(minHeight: 28)
                            .background(selected ? Theme.v3Bg : .clear, in: Capsule())
                            .contentShape(Rectangle().inset(by: -5))
                    }.buttonStyle(.plain).accessibilityAddTraits(selected ? .isSelected : [])
                }
            }.fixedSize().padding(3).background(Theme.v3Surface2, in: Capsule())
                .overlay { Capsule().strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5) }.frame(minHeight: 44)
        }
    }
}

private struct RankBadgeArt: View {
    let style: String
    let icon: String
    private var colors: (Color, Color, Color) {
        switch style {
        case "conversion": (Color(light: 0x1E56D9, dark: 0x224DB3), Color(light: 0x00B4D8, dark: 0x1190A9), Color(hex: 0x90E0EF))
        case "single": (Color(light: 0xD94862, dark: 0xC6334D), Color(light: 0xF59E42, dark: 0xE78218), Color(hex: 0xFFD8A8))
        case "gallery": (Color(light: 0x6C4CE0, dark: 0x522FD0), Color(light: 0xA855F7, dark: 0x8217E8), Color(hex: 0xE9D5FF))
        case "consistent_artists": (Color(light: 0x0F766E, dark: 0x136861), Color(light: 0x10B981, dark: 0x15986C), Color(hex: 0xA7F3D0))
        case "wallpaper": (Color(light: 0x1D4ED8, dark: 0x2147B2), Color(light: 0x0EA5E9, dark: 0x158ABF), Color(hex: 0xBAE6FD))
        case "ugoira", "ugoira_works": (Color(light: 0x9333EA, dark: 0x7F21D4), Color(light: 0xEC4899, dark: 0xDD227E), Color(hex: 0xFBCFE8))
        case "series", "series_works": (Color(light: 0xD97706, dark: 0xAF6511), Color(light: 0xEA580C, dark: 0xC04F14), Color(hex: 0xFDE68A))
        case "novel_length", "novel_works": (Color(light: 0x3730A3, dark: 0x342E87), Color(light: 0x4F46E5, dark: 0x3329D6), Color(hex: 0xC7D2FE))
        case "ai": (Color(light: 0x4338CA, dark: 0x3E35A9), Color(light: 0x06B6D4, dark: 0x1194AB), Color(hex: 0xA5F3FC))
        case "artist_hub": (Color(light: 0x9D174D, dark: 0x8A1E4A), Color(light: 0x7C3AED, dark: 0x6A34CC), Color(hex: 0xFBCFE8))
        case "artist": (Color(light: 0x6D28D9, dark: 0x5F29B4), Color(light: 0x8B5CF6, dark: 0x5719E6), Color(hex: 0xDDD6FE))
        case "rising_works": (Color(hex: 0xE11D48), Color(hex: 0xF97316), Color(hex: 0xFDE68A))
        case "trending_artists": (Color(light: 0xDC2626, dark: 0xB72727), Color(light: 0xF97316, dark: 0xD46315), Color(hex: 0xFED7AA))
        case "artist_avg": (Color(light: 0xB45309, dark: 0x93480F), Color(light: 0xEAB308, dark: 0xBD9413), Color(hex: 0xFEF08A))
        case "tag_constellation": (Color(hex: 0x1E1B4B), Color(hex: 0x4F46E5), Color(hex: 0x7DD3FC))
        case "tag": (Color(light: 0x0E7490, dark: 0x126176), Color(light: 0x14B8A6, dark: 0x189789), Color(hex: 0x99F6E4))
        case "corpus": (Color(light: 0xBE185D, dark: 0x9C1C51), Color(light: 0xF43F5E, dark: 0xE6193C), Color(hex: 0xFECDD3))
        case "month": (Color(light: 0x047857, dark: 0x0B6F53), Color(light: 0x34D399, dark: 0x30B383), Color(hex: 0xA7F3D0))
        case "year": (Color(light: 0x78350F, dark: 0x683112), Color(light: 0xD97706, dark: 0xAF6511), Color(hex: 0xFDE68A))
        default: (ArtlistPalette.primary, ArtlistPalette.accent, .white)
        }
    }
    var body: some View {
        let (start, end, glow) = colors
        ZStack {
            LinearGradient(colors: [start, end], startPoint: .topLeading, endPoint: .bottomTrailing)
            RadialGradient(colors: [glow.opacity(0.56), .clear], center: UnitPoint(x: 0.24, y: 0.22), startRadius: 0, endRadius: 51)
            switch style {
            case "single", "wallpaper":
                Image(systemName: "viewfinder").font(.system(size: 46, weight: .thin)).opacity(0.4)
            case "gallery", "series", "series_works":
                RoundedRectangle(cornerRadius: 7).frame(width: 34, height: 36).offset(x: -3, y: -4).rotationEffect(.degrees(-10)).opacity(0.1)
                RoundedRectangle(cornerRadius: 7).frame(width: 36, height: 38).offset(x: 4, y: 3).rotationEffect(.degrees(8)).opacity(0.1)
            case "consistent_artists", "trending_artists", "rising_works":
                HStack(alignment: .bottom, spacing: 5) {
                    ForEach([14,22,28,36], id: \.self) { h in Capsule().frame(width: 6, height: CGFloat(h + 4)) }
                }.offset(y: 14).opacity(0.11)
            case "tag_constellation":
                Canvas { context, size in
                    let points = [CGPoint(x: 13.2, y: 43.2), CGPoint(x: 28.8, y: 27.6),
                                  CGPoint(x: 46.8, y: 15.6), CGPoint(x: 45.6, y: 42)]
                    let ink = GraphicsContext.Shading.color(Color(hex: 0xBAE6FD).opacity(0.6))
                    for (point, radius) in zip(points, [2.2, 3.2, 2.6, 2.0] as [CGFloat]) {
                        var line = Path()
                        line.move(to: points[1])
                        line.addLine(to: point)
                        context.stroke(line, with: ink, lineWidth: 1)
                        context.fill(Path(ellipseIn: CGRect(origin: point, size: .zero).insetBy(dx: -radius, dy: -radius)), with: ink)
                    }
                }
            case "artist_hub":
                Ellipse().stroke(.white.opacity(0.16), lineWidth: 1.2).frame(width: 52, height: 28).rotationEffect(.degrees(-24))
                Circle().frame(width: 4.5, height: 4.5).offset(x: 18, y: -17)
            default:
                Circle().stroke(.white.opacity(0.25)).frame(width: 48, height: 48)
                Circle().stroke(.white.opacity(0.12)).frame(width: 62, height: 62)
                Circle().frame(width: 4, height: 4).offset(x: 19, y: -17)
            }
            Circle().fill(.white.opacity(0.125)).frame(width: 36, height: 36)
            Image(systemName: icon).resizable().scaledToFit().frame(width: 26, height: 26)
        }.foregroundStyle(.white).frame(width: 60, height: 60).accessibilityHidden(true)
    }
}

private struct DailyRankBackdrop: View {
    var body: some View {
        Canvas { context, size in
            let w = size.width, h = size.height
            let rect = Path(CGRect(origin: .zero, size: size))
            context.fill(rect, with: .linearGradient(Gradient(colors: [Color(hex: 0x19233A), Color(hex: 0x31204B), Color(hex: 0x5D256C)]),
                                                     startPoint: .zero, endPoint: CGPoint(x: w, y: h)))
            context.fill(rect, with: .radialGradient(Gradient(colors: [ArtlistPalette.primary.opacity(0.42), .orange.opacity(0.16), .clear]),
                                                     center: CGPoint(x: w * 0.82, y: h * 0.24), startRadius: 0, endRadius: w * 0.58))
            var path = Path()
            let start = CGPoint(x: w * 0.54, y: h * 0.56)
            let end = CGPoint(x: w * 0.96, y: h * 0.10)
            path.move(to: start)
            path.addQuadCurve(to: end, control: CGPoint(x: w * 0.76, y: h * 0.24))
            context.stroke(path, with: .linearGradient(Gradient(colors: [.clear, .white.opacity(0.43), .white.opacity(0.92)]),
                                                       startPoint: start, endPoint: end), lineWidth: 2.2)
            path = Path()
            path.move(to: CGPoint(x: w * 0.42, y: h * 0.92))
            path.addQuadCurve(to: CGPoint(x: w * 1.02, y: h * 0.74), control: CGPoint(x: w * 0.72, y: h * 0.62))
            context.stroke(path, with: .color(.white.opacity(0.18)), lineWidth: 1.2)
            for (x, y, r) in [(0.61,0.48,5.5),(0.85,0.28,4.0),(0.73,0.20,1.4),(0.90,0.52,1.6),(0.52,0.24,1.2)] {
                let point = CGPoint(x: x * w, y: y * h)
                if r > 2 {
                    let star = context.resolve(Image(systemName: "sparkle").symbolRenderingMode(.monochrome))
                    context.draw(star, in: CGRect(x: point.x-r, y: point.y-r, width: r*2, height: r*2))
                } else {
                    context.fill(Path(ellipseIn: CGRect(x: point.x-r, y: point.y-r, width: r*2, height: r*2)), with: .color(.white.opacity(0.55)))
                }
            }
        }.foregroundStyle(.white).accessibilityHidden(true)
    }
}
