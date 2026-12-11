import SwiftUI

extension Artlist.Insights {
    static func from(works: [Illust]) -> Self {
        let byType = Dictionary(grouping: works, by: { $0.type ?? "illust" })
        let artists = Dictionary(grouping: works.filter { $0.user?.id != nil }, by: { $0.user?.id ?? 0 })
            .compactMap { uid, entries -> Artist? in
                guard let user = entries.first?.user else { return nil }
                return Artist(uid: uid, name: user.name ?? "", avatarUrl: user.profileImageUrls?.medium,
                              workCount: entries.count, totalBookmarks: entries.reduce(0) { $0 + Int64($1.totalBookmarks ?? 0) },
                              previewUrls: Array(entries.compactMap { $0.imageUrls?.squareMedium ?? $0.imageUrls?.medium }.prefix(3)))
            }
            .sorted { ($0.workCount, $0.totalBookmarks, -$0.uid) > ($1.workCount, $1.totalBookmarks, -$1.uid) }
        var tags: [String: Tag] = [:]
        for work in works {
            var seen = Set<String>()
            for tag in work.tags ?? [] {
                guard let name = tag.name, !name.isEmpty, seen.insert(name).inserted,
                      name != "R-18", name != "R-18G" else { continue }
                let previous = tags[name]
                tags[name] = Tag(name: name, translatedName: previous?.translatedName ?? tag.translatedName,
                                 count: (previous?.count ?? 0) + 1)
            }
        }
        return Self(totalWorks: works.count, illustCount: byType["illust"]?.count ?? 0, mangaCount: byType["manga"]?.count ?? 0,
                    ugoiraCount: byType["ugoira"]?.count ?? 0, distinctArtistCount: artists.count,
                    totalPages: works.reduce(0) { $0 + max(1, $1.pageCount ?? 1) },
                    totalBookmarks: works.reduce(0) { $0 + Int64($1.totalBookmarks ?? 0) }, artists: Array(artists.prefix(12)),
                    topTags: Array(tags.values.sorted { $0.count == $1.count ? $0.name < $1.name : $0.count > $1.count }.prefix(20)))
    }
}

struct ArtlistSectionTitle: View {
    let title: String
    var count: String? = nil
    var trailing: String? = nil
    var action: (() -> Void)? = nil

    var body: some View {
        HStack(spacing: 8) {
            Capsule().fill(ArtlistPalette.primary.gradient).frame(width: 4, height: 17)
            PlazaText(value: title, size: 17, weight: 700).lineLimit(2).accessibilityAddTraits(.isHeader)
            if let count {
                PlazaText(value: count, size: 11, weight: 700, color: ArtlistPalette.accent)
                    .lineLimit(1).padding(.horizontal, 7).padding(.vertical, 2)
                    .background(ArtlistPalette.primary.opacity(0.12), in: Capsule())
            }
            Spacer(minLength: 0)
            if let trailing, let action {
                Button(action: action) {
                    HStack(spacing: 2) {
                        PlazaText(value: trailing, size: 12.5, weight: 600, color: ArtlistPalette.accent)
                        Image(systemName: "chevron.right").font(.system(size: 10, weight: .semibold)).frame(width: 16)
                    }.foregroundStyle(ArtlistPalette.accent).frame(minHeight: 36).contentShape(Rectangle())
                }.buttonStyle(PlazaPressStyle())
            }
        }.frame(minHeight: 30)
    }
}

struct ArtlistTagPill: View {
    let tag: Artlist.Insights.Tag
    let index: Int
    var selected = false
    let action: () -> Void
    @Environment(OnboardingStore.self) private var language
    @Environment(\.pushRoute) private var push
    @Environment(\.colorScheme) private var scheme

    private var hue: Double {
        var base: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        UIColor(ArtlistPalette.primary).getHue(&base, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let offsets: [Double] = [0, 44, 152, 206, 308, 92]
        let angle = saturation < 0.12 ? 210 : Double(base) * 360
        return ((angle + offsets[index % offsets.count]).truncatingRemainder(dividingBy: 360)) / 360
    }

    var body: some View {
        let dark = scheme == .dark
        let seed = Color(hue: hue, saturation: 0.80, brightness: 0.86)
        let accent = Color(hue: hue, saturation: dark ? 0.31 : 0.58, brightness: dark ? 0.98 : 0.37)
        let selectedFill = Color(hue: hue, saturation: 0.76, brightness: dark ? 0.85 : 0.49)
        Button(action: action) {
            HStack(spacing: 6) {
                PlazaText(value: "# " + (tag.translatedName?.isEmpty == false ? tag.translatedName! : tag.name),
                          size: 12.5, weight: 600, color: selected ? .white : accent).lineLimit(1)
                PlazaText(value: String(tag.count), size: 10.5, weight: 700, color: selected ? .white.opacity(0.85) : accent)
                    .padding(.horizontal, 5).padding(.vertical, 2)
                    .background(selected ? .white.opacity(0.16) : accent.opacity(0.10), in: Capsule())
            }
            .padding(.horizontal, 12).frame(minHeight: 32)
            .background(selected ? selectedFill : seed.opacity(dark ? 0.16 : 0.11), in: Capsule())
            .overlay { Capsule().strokeBorder(seed.opacity(dark ? 0.36 : 0.28), lineWidth: 0.5) }
            .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(PlazaPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
        .contextMenu {
            Button(ArtlistCopy(tag: language.activeTag).text("artlist_detail_search_tag")) { push(.tagResults(tag: tag.name)) }
        }
    }
}

struct ArtlistOverview: View {
    let list: Artlist
    let insights: Artlist.Insights
    let loadedWorks: [Illust]
    let related: [Artlist]
    let canEdit: Bool
    let edit: () -> Void
    let workRoute: (Illust) -> ArtlistArtworkRoute
    let filterArtist: (Int64) -> Void
    let filterTag: (String) -> Void
    @Environment(OnboardingStore.self) private var language
    @State private var spotlightID: Int64?
    private var copy: ArtlistCopy { .init(tag: language.activeTag) }
    private var spotlight: [Illust] {
        Array(loadedWorks.filter { !MuteStore.shared.isIllustMuted($0.id) }
            .filter { ($0.imageUrls?.large ?? $0.imageUrls?.medium) != nil }
            .sorted { ($0.totalBookmarks ?? 0, $0.totalView ?? 0) > ($1.totalBookmarks ?? 0, $1.totalView ?? 0) }.prefix(6))
    }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 18) {
            if !spotlight.isEmpty { featured }
            section("artlist_detail_section_insights") { stats }
            section("artlist_detail_section_description") { description }
            if !insights.topTags.isEmpty { section("artlist_detail_section_tags") { tags } }
            if !insights.artists.isEmpty { section("artlist_detail_section_artists") { artists } }
            section("artlist_detail_section_archive") { archive }
            if !related.isEmpty { ArtlistRelatedRail(lists: related) }
        }
        .padding(.top, 10)
    }

    private var featured: some View {
        VStack(alignment: .leading, spacing: 6) {
            ArtlistSectionTitle(title: copy.text("artlist_detail_section_spotlight"), count: "TOP \(spotlight.count)")
                .padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(spacing: 12) {
                    ForEach(Array(spotlight.enumerated()), id: \.element.id) { index, work in
                        NavigationLink(value: workRoute(work)) { spotlightCard(work, index: index) }
                            .buttonStyle(PlazaPressStyle())
                    }
                }.scrollTargetLayout().padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden).artlistHorizontalRail().scrollTargetBehavior(.viewAligned).scrollPosition(id: $spotlightID)
            HStack(spacing: 4) {
                ForEach(spotlight) { work in
                    let active = work.id == (spotlightID ?? spotlight.first?.id)
                    Capsule().fill(ArtlistPalette.primary.opacity(active ? 1 : 0.3)).frame(width: active ? 18 : 6, height: 6)
                }
            }.frame(maxWidth: .infinity)
        }
    }

    private func spotlightCard(_ work: Illust, index: Int) -> some View {
        ZStack(alignment: .bottomLeading) {
            PixivAsyncImage(url: (work.imageUrls?.large ?? work.imageUrls?.medium).flatMap(URL.init(string:)),
                            showsProgress: false, placeholder: Theme.v3Surface2)
            LinearGradient(colors: [.clear, .black.opacity(0.83)], startPoint: .center, endPoint: .bottom)
            VStack(alignment: .leading, spacing: 4) {
                PlazaText(value: work.title ?? "", size: 15, weight: 700, color: .white).lineLimit(1)
                HStack(spacing: 6) {
                    ArtlistAvatar(name: work.user?.name ?? "", url: work.user?.profileImageUrls?.medium, size: 18, glass: true)
                    PlazaText(value: work.user?.name ?? "", size: 12, weight: 500, color: .white.opacity(0.85)).lineLimit(1)
                }
            }.padding(.horizontal, 12).padding(.bottom, 12)
        }
        .overlay(alignment: .topLeading) {
            let likes = work.totalBookmarks ?? 0
            spotlightBadge(likes > 0 ? "#\(index + 1) · ♥ \(metric(likes))" : "#\(index + 1)")
        }
        .overlay(alignment: .topTrailing) {
            if let pages = work.pageCount, pages > 1 { spotlightBadge("\(pages)P") }
        }
        .frame(width: 276, height: 168).clipShape(.rect(cornerRadius: 20))
    }

    private func spotlightBadge(_ label: String) -> some View {
        PlazaText(value: label, size: 11, weight: 700, color: .white)
            .lineLimit(1).padding(.horizontal, 9).padding(.vertical, 4)
            .background(Color(hex: 0x090D16).opacity(0.65), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.5) }
            .padding(10)
    }

    private var stats: some View {
        VStack(spacing: 10) {
            Grid(horizontalSpacing: 10, verticalSpacing: 10) {
                GridRow {
                    tile(String(list.workCount), "artlist_detail_stat_works",
                         copy.format("artlist_detail_stat_capacity", String(list.workCount), "1000"),
                         fraction: Double(list.workCount) / 1000)
                    tile(metric(list.saveCount), "artlist_detail_stat_saves", copy.text("artlist_detail_public_sync_short"))
                }
                GridRow {
                    tile(insights.distinctArtistCount > 0 ? String(insights.distinctArtistCount) : "—", "artlist_detail_stat_artists",
                         insights.totalWorks > 0 ? copy.format(list.insights == nil ? "artlist_detail_stat_loaded_basis" : "artlist_detail_stat_full_basis", String(insights.totalWorks))
                         : copy.text("artlist_detail_stat_no_works_sub"))
                    if insights.totalBookmarks > 0 {
                        tile(metric(insights.totalBookmarks), "artlist_detail_stat_bookmarks",
                             copy.format("artlist_detail_stat_pages_sub", String(insights.totalPages)))
                    } else {
                        tile(insights.totalPages > 0 ? String(insights.totalPages) : "—", "artlist_detail_stat_pages",
                             copy.text("artlist_detail_stat_pages_hint"))
                    }
                }
            }
            if insights.totalWorks > 0 { composition.padding(.top, 2) }
        }
        .padding(14).background(ArtlistPalette.card, in: .rect(cornerRadius: 22))
    }

    private func tile(_ value: String, _ label: String, _ subtitle: String, fraction: Double? = nil) -> some View {
        VStack(alignment: .leading, spacing: 4) {
            PlazaText(value: copy.text(label), size: 12, weight: 600, color: Theme.v3Text2).lineLimit(1)
            PlazaText(value: value, size: 22, weight: 700).lineLimit(1)
            PlazaText(value: subtitle, size: 11.5, weight: 500, color: Theme.v3Text2).lineLimit(1)
            if let fraction {
                GeometryReader { geometry in
                    Capsule().fill(ArtlistPalette.primary.opacity(0.15))
                        .overlay(alignment: .leading) {
                            Capsule().fill(LinearGradient(colors: [ArtlistPalette.primary, Theme.glow], startPoint: .leading, endPoint: .trailing))
                                .frame(width: geometry.size.width * max(0.02, min(1, fraction)))
                        }
                }.frame(height: 4).padding(.top, 4)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, minHeight: 100, maxHeight: .infinity, alignment: .topLeading)
        .background(ArtlistPalette.primary.opacity(0.08), in: .rect(cornerRadius: 16))
        .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5) }
    }

    private var composition: some View {
        let entries: [(kind: String, count: Int, color: Color)] = [
            ("illust", insights.illustCount, ArtlistPalette.primary), ("manga", insights.mangaCount, Color(hex: 0xE2608E)),
            ("ugoira", insights.ugoiraCount, Color(hex: 0x2B9CA1))
        ].filter { $0.1 > 0 }
        return VStack(alignment: .leading, spacing: 10) {
            PlazaText(value: copy.text("artlist_detail_composition_title"), size: 13, weight: 700)
            GeometryReader { geometry in
                HStack(spacing: 2) {
                    ForEach(entries, id: \.kind) { entry in
                        Capsule().fill(entry.color)
                            .frame(width: max(0, (geometry.size.width - 2 * CGFloat(entries.count - 1)) * CGFloat(entry.count) / CGFloat(max(1, insights.totalWorks))))
                    }
                }
            }.frame(height: 8)
            FlowLayout(spacing: 10) {
                ForEach(entries, id: \.kind) { entry in
                    HStack(spacing: 5) {
                        Circle().fill(entry.color).frame(width: 7, height: 7)
                        PlazaText(value: copy.format("artlist_detail_type_" + entry.kind, String(entry.count)), size: 11.5, color: Theme.v3Text2)
                    }
                }
            }
        }
    }

    private var description: some View {
        VStack(alignment: .leading, spacing: 12) {
            if list.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                PlazaText(value: copy.text("artlist_detail_description_empty"), size: 14, color: Theme.v3Text2)
                if canEdit {
                    Button(copy.text("artlist_detail_add_description"), action: edit).buttonStyle(ArtlistDockButtonStyle())
                }
            } else {
                ArtlistNote(text: list.description, limit: nil, size: 14).textSelection(.enabled)
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(ArtlistPalette.card, in: .rect(cornerRadius: 22))
    }

    private var tags: some View {
        VStack(alignment: .leading, spacing: 7) {
            FlowLayout(spacing: 8) {
                ForEach(Array(insights.topTags.enumerated()), id: \.element.id) { index, tag in
                    ArtlistTagPill(tag: tag, index: index) { filterTag(tag.name) }
                }
            }
            PlazaText(value: copy.text("artlist_detail_tags_hint"), size: 11.5, color: Theme.v3Text2)
        }
        .frame(maxWidth: .infinity, alignment: .leading).padding(14)
        .background(ArtlistPalette.card, in: .rect(cornerRadius: 22))
    }

    private var artists: some View {
        VStack(spacing: 0) {
            ForEach(insights.artists) { artist in
                HStack(spacing: 8) {
                    NavigationLink(value: AppRoute.userProfile(artist.uid)) {
                        HStack(spacing: 10) {
                            ArtlistAvatar(name: artist.name, url: artist.avatarUrl, size: 42)
                            VStack(alignment: .leading, spacing: 3) {
                                PlazaText(value: artist.name, size: 14, weight: 700).lineLimit(1)
                                PlazaText(value: artist.totalBookmarks > 0
                                          ? copy.format("artlist_detail_artist_row_sub_with_likes", String(artist.workCount), metric(artist.totalBookmarks))
                                          : copy.format("artlist_detail_artist_row_sub", String(artist.workCount)),
                                          size: 11.5, color: Theme.v3Text2).lineLimit(1)
                            }
                            Spacer(minLength: 0)
                            HStack(spacing: 2) {
                                ForEach(Array(artist.previewUrls.prefix(3).enumerated()), id: \.offset) { _, url in
                                    PixivAsyncImage(url: URL(string: url), showsProgress: false, placeholder: Theme.v3Surface2)
                                        .frame(width: 26, height: 32).clipShape(.rect(cornerRadius: 5))
                                }
                            }.accessibilityHidden(true)
                        }.contentShape(Rectangle())
                    }.buttonStyle(PlazaPressStyle())
                    Button(copy.text("artlist_detail_artist_filter_btn")) { filterArtist(artist.uid) }
                        .buttonStyle(ArtlistDockButtonStyle())
                }.padding(.vertical, 8)
                if artist.id != insights.artists.last?.id { Divider() }
            }
        }.padding(.horizontal, 12).background(ArtlistPalette.card, in: .rect(cornerRadius: 22))
    }

    private var archive: some View {
        VStack(alignment: .leading, spacing: 0) {
            archiveRow("artlist_detail_info_id", "#\(list.id)")
            if let date = list.createdAt, date > 0 { archiveRow("artlist_detail_info_created", dateText(date)) }
            if let date = list.updatedAt, date > 0 { archiveRow("artlist_detail_info_updated", dateText(date)) }
            archiveRow("artlist_detail_info_visibility", copy.text("artlist_detail_info_visibility_public"))
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 4) {
                    PlazaText(value: copy.text("artlist_detail_info_link"), size: 12, weight: 600, color: Theme.v3Text2)
                    PlazaText(value: list.shareURL.absoluteString, size: 12, weight: 600, color: ArtlistPalette.accent)
                        .lineLimit(1).truncationMode(.middle)
                }.frame(maxWidth: .infinity, alignment: .leading)
                Button(copy.text("artlist_detail_copy")) { UIPasteboard.general.url = list.shareURL }.buttonStyle(ArtlistDockButtonStyle())
                ShareLink(item: list.shareURL) { Text(copy.text("artlist_detail_share_short")) }.buttonStyle(ArtlistDockButtonStyle())
            }.padding(.vertical, 8)
            Divider()
            NavigationLink(value: AppRoute.userProfile(list.uid)) {
                HStack(spacing: 10) {
                    ArtlistAvatar(name: list.ownerName, url: list.ownerAvatarUrl, size: 40)
                    VStack(alignment: .leading, spacing: 3) {
                        PlazaText(value: list.ownerName, size: 14, weight: 700)
                        PlazaText(value: copy.text("artlist_detail_curator_profile_hint"), size: 12, color: Theme.v3Text2)
                    }
                    Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(ArtlistPalette.accent)
                }.padding(.vertical, 10).contentShape(Rectangle())
            }.buttonStyle(PlazaPressStyle())
        }
        .padding(.horizontal, 14).padding(.vertical, 4)
        .background(ArtlistPalette.card, in: .rect(cornerRadius: 22))
    }

    private func archiveRow(_ key: String, _ value: String) -> some View {
        VStack(spacing: 0) {
            HStack {
                PlazaText(value: copy.text(key), size: 12.5, weight: 600, color: Theme.v3Text2)
                Spacer(minLength: 8)
                PlazaText(value: value, size: 13, weight: 600).multilineTextAlignment(.trailing)
            }.frame(minHeight: 42)
            Divider()
        }
    }

    private func section<Content: View>(_ key: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            ArtlistSectionTitle(title: copy.text(key))
            content()
        }.padding(.horizontal, 16)
    }

    private func dateText(_ value: Double) -> String {
        Date(timeIntervalSince1970: value / 1000).formatted(.dateTime.year().month().day().locale(language.currentLocale))
    }

    private func metric(_ value: some BinaryInteger) -> String { artlistMetric(value) }
}

struct ArtlistRelatedRail: View {
    let lists: [Artlist]
    @Environment(OnboardingStore.self) private var language
    @State private var changes = ArtlistChanges.shared

    var body: some View {
        let copy = ArtlistCopy(tag: language.activeTag)
        VStack(alignment: .leading, spacing: 8) {
            ArtlistSectionTitle(title: copy.text("artlist_related_title")).padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 10) {
                    ForEach(lists) { raw in
                        let list = changes.applyingSave(to: raw)
                        NavigationLink(value: AppRoute.artlistDetail(list.id)) {
                            VStack(alignment: .leading, spacing: 0) {
                                PixivAsyncImage(url: artlistCoverURL(list), showsProgress: false, placeholder: Theme.v3Surface2)
                                    .frame(height: 108).clipShape(.rect(cornerRadius: 14)).accessibilityHidden(true)
                                if let overlap = list.overlapCount, overlap > 0 {
                                    PlazaText(value: copy.format("artlist_overlap_badge", String(overlap)), size: 11,
                                              weight: 600, color: ArtlistPalette.accent)
                                        .lineLimit(1).padding(.horizontal, 8).padding(.vertical, 3)
                                        .background(ArtlistPalette.primary.opacity(0.10), in: Capsule()).padding(.top, 8)
                                }
                                PlazaText(value: list.name, size: 14, weight: 600).lineLimit(1).padding(.top, 6)
                                let count = String(format: language.t(.artlistCounts), list.workCount, list.saveCount)
                                let name = list.ownerName.isEmpty ? language.t(.artlistCreatorUID, String(list.uid)) : list.ownerName
                                PlazaText(value: name + " · " + count, size: 12, weight: 500, color: Theme.v3Text2)
                                    .lineLimit(1).padding(.top, 3)
                            }
                            .padding(10).padding(.bottom, 2).frame(width: 216, alignment: .leading)
                            .background(ArtlistPalette.card, in: .rect(cornerRadius: 20))
                            .overlay { RoundedRectangle(cornerRadius: 20).strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5) }
                        }.buttonStyle(PlazaPressStyle())
                    }
                }.padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 20)
            }.scrollIndicators(.hidden).artlistHorizontalRail()
        }.padding(.top, 18).padding(.bottom, 10)
    }
}

struct ArtlistDetailSkeleton: View {
    var body: some View {
        VStack(spacing: 0) {
            VStack(spacing: 14) {
                HStack(alignment: .top, spacing: 14) {
                    RoundedRectangle(cornerRadius: 20).frame(width: 96, height: 96)
                    VStack(alignment: .leading, spacing: 9) {
                        RoundedRectangle(cornerRadius: 5).frame(height: 20).padding(.trailing, 12)
                        Capsule().frame(width: 80, height: 18)
                        RoundedRectangle(cornerRadius: 4).frame(height: 13).padding(.trailing, 32)
                    }.padding(.top, 8)
                }
                RoundedRectangle(cornerRadius: 18).frame(height: 54)
            }
            .foregroundStyle(Theme.v3Surface2)
            .padding(.horizontal, 16).padding(.top, 60).padding(.bottom, 18)
            HStack(spacing: 12) {
                ForEach(0..<3) { _ in Capsule().frame(width: 56, height: 14).frame(maxWidth: .infinity) }
            }.padding(.horizontal, 16).frame(height: 54)
            RoundedRectangle(cornerRadius: 16).frame(height: 62).padding(16)
            HStack(spacing: 4) {
                RoundedRectangle(cornerRadius: 6).aspectRatio(0.75, contentMode: .fit)
                RoundedRectangle(cornerRadius: 6).aspectRatio(0.82, contentMode: .fit)
            }
        }.foregroundStyle(Theme.v3Surface2).frame(maxWidth: 720).frame(maxWidth: .infinity)
            .accessibilityHidden(true)
    }
}
