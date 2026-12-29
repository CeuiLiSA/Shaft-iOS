import SwiftUI

struct ArtlistDetailView: View {
    let id: Int64
    @State private var changes = ArtlistChanges.shared

    var body: some View {
        ArtlistDetailScreen(id: id, uid: changes.viewerUID)
            .id(changes.viewerUID)
    }
}

private struct ArtlistDetailScreen: View {
    enum Tab: String, CaseIterable {
        case works, overview, comments
        var title: String { "artlist_detail_tab_" + rawValue }
    }

    private struct LoadKey: Equatable {
        let parameters: ArtlistDetailModel.Parameters
        let revision: Int
    }

    let id: Int64
    let uid: Int64
    @State private var model = ArtlistDetailModel()
    @State private var comments: ArtlistCommentsModel
    @State private var changes = ArtlistChanges.shared
    @State private var mute = MuteStore.shared
    @State private var tab: Tab = .works
    @State private var filter = ArtlistWorkFilter()
    @State private var descriptionExpanded = false
    @State private var scrollPosition = ScrollPosition()
    @State private var scroll: CGFloat = 0
    @State private var heroHeight: CGFloat = 250
    @State private var dockHidden = false
    @State private var horizontalRails: [CGRect] = []
    @State private var editing: Artlist?
    @State private var removing: Illust?
    @State private var pickingBookmarks = false
    @State private var assigningGroup = false
    @State private var folderPickerSnapshot: FolderItemSnapshot?
    @State private var deleting = false
    @State private var slideshow: SlideshowSeed?
    @State private var viewerIndex = 0
    @FocusState private var commentFocused: Bool
    @Environment(OnboardingStore.self) private var language
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pushRoute) private var push

    init(id: Int64, uid: Int64) {
        self.id = id
        self.uid = uid
        _comments = State(initialValue: ArtlistCommentsModel(listID: id))
    }

    private var copy: ArtlistCopy { .init(tag: language.activeTag) }
    private var plaza: PlazaCopy { .init(tag: language.activeTag) }
    private var restriction: Int { mute.hideR18 ? 0 : 2 }
    private var params: ArtlistDetailModel.Parameters { .init(id: id, uid: uid, restriction: restriction) }
    private var list: Artlist? { model.list.map(changes.applyingSave) }
    private var baseWorks: [Illust] {
        model.base.matches(params, filter: .init()) ? mute.filter(model.base.items, hideAI: false) : []
    }
    private var works: [Illust] {
        feed.matches(params, filter: filter) ? mute.filter(feed.items, hideAI: false) : []
    }
    private var feed: ArtlistWorksFeed { filter.isActive ? model.filtered : model.base }
    private var insights: Artlist.Insights { list?.insights ?? .from(works: baseWorks) }
    private var commentCount: Int { comments.total ?? model.commentCount ?? list?.commentCount ?? 0 }
    private var collapseOffset: CGFloat { max(0, heroHeight - 20 - 52) }
    private var pinned: Bool { scroll >= collapseOffset }
    private var compactOpacity: Double { Double(min(1, max(0, (scroll - collapseOffset + 45) / 45))) }

    var body: some View {
        GeometryReader { geometry in
            let topInset = geometry.safeAreaInsets.top
            ScrollView {
                if let list {
                    VStack(spacing: 0) {
                        hero(list, topInset: topInset)
                            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: {
                                heroHeight = $0 - topInset
                            }
                        tabs(list, pinned: false)
                            .opacity(pinned ? 0 : 1)
                            .accessibilityHidden(pinned)
                            .padding(.top, -20)
                        tabContent(list)
                            .frame(minHeight: max(0, geometry.size.height - 106), alignment: .top)
                            .padding(.bottom, tab == .comments ? 12 : 84)
                    }
                } else if let error = model.error {
                    PlazaStateView(text: language.t(error), error: true, actionTitle: language.t(.actionRetry)) {
                        Task { await reload() }
                    }
                    .frame(minHeight: max(300, geometry.size.height - 52))
                    .padding(.top, topInset + 52)
                } else {
                    ArtlistDetailSkeleton()
                        .padding(.top, topInset)
                }
            }
            .scrollPosition($scrollPosition)
            .scrollDismissesKeyboard(.interactively)
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y + $0.contentInsets.top } action: { old, new in
                scroll = min(new, collapseOffset)
                if new <= 3 { dockHidden = false }
                else if abs(new - old) > 1 { dockHidden = new > old }
            }
            .ignoresSafeArea(.container, edges: .top)
            .nativeHeroTopBar(showsEdgeEffect: list == nil || compactOpacity > 0) {
                VStack(spacing: 0) {
                    toolbar(list)
                    if pinned, let list { tabs(list, pinned: true) }
                }
            }
            .overlay(alignment: .bottom) {
                if let list, tab != .comments, !dockHidden { dock(list) }
            }
            .safeAreaInset(edge: .bottom, spacing: 0) {
                if tab == .comments, uid > 0, list != nil {
                    ArtlistCommentComposer(model: comments, focused: $commentFocused)
                }
            }
            .onChange(of: tab) { _, value in
                commentFocused = false
                dockHidden = false
                if pinned { scrollPosition.scrollTo(y: collapseOffset) }
                if value == .comments, !comments.loaded { model.commentCount = nil }
            }
            .onChange(of: filter) { _, _ in
                if pinned { scrollPosition.scrollTo(y: collapseOffset) }
            }
        }
        .background(Theme.v3Bg.ignoresSafeArea())
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .sheet(isPresented: $pickingBookmarks) {
            if let list { ArtlistBookmarkPicker(list: list, uid: uid) }
        }
        .sheet(isPresented: $assigningGroup) {
            if let list { ArtlistGroupAssignment(list: list, uid: uid) }
        }
        .sheet(item: $folderPickerSnapshot) { snap in
            ItemFolderPickerSheet(snapshot: snap)
        }
        .task(id: LoadKey(parameters: params, revision: changes.revision)) { await reload() }
        .task(id: filter) {
            if filter.isActive { await model.loadFiltered(params, filter: filter) }
        }
        .refreshable { await reload() }
        .cardMenuHost()
        .sheet(item: $editing, onDismiss: { model.editorWork = nil }) { ArtlistEditor(list: $0, initialCoverWork: model.editorWork) { _ in } }
        .fullScreenCover(item: $slideshow) { SlideshowView(seed: $0) }
        .fullScreenCover(isPresented: $model.showCoverPreview) {
            if let url = model.coverPreviewURL {
                ImageViewerView(pages: [IllustPageURLs(large: url, original: url)], index: $viewerIndex)
            }
        }
        .alert(language.t(.artlistDelete), isPresented: $deleting) {
            Button(language.t(.actionCancel), role: .cancel) {}
            Button(language.t(.artlistDelete), role: .destructive) {
                Task {
                    if await model.mutate({ try await ArtlistAPI().delete(uid: uid, id: id); return nil }) {
                        dismiss()
                    }
                }
            }
        } message: {
            Text(language.t(.artlistDeleteConfirm, list?.name ?? ""))
        }
        .alert(language.t(.artlistRemove), isPresented: Binding(get: { removing != nil }, set: { if !$0 { removing = nil } }),
               presenting: removing) { work in
            Button(language.t(.actionCancel), role: .cancel) {}
            Button(language.t(.artlistRemove), role: .destructive) {
                Task { await model.mutate { try await ArtlistAPI().remove(work.id, uid: uid, id: id, restriction: restriction) } }
            }
        } message: { work in
            Text(language.t(.artlistRemoveConfirm, work.title ?? ""))
        }
        .alert(language.t(.artlistTitle), isPresented: Binding(get: { model.mutationError != nil }, set: { if !$0 { model.mutationError = nil } })) {
            Button(language.t(.actionCancel), role: .cancel) {}
        } message: {
            if let error = model.mutationError { Text(language.t(error)) }
        }
    }

    private func toolbar(_ list: Artlist?) -> some View {
        ZStack {
            if let list {
                VStack(spacing: 0) {
                    PlazaText(value: list.name, size: 15.5, weight: 700).lineLimit(1)
                    PlazaText(value: metrics(list), size: 11, weight: 500, color: Theme.v3Text2).lineLimit(1)
                }
                .padding(.leading, 62).padding(.trailing, 104).opacity(compactOpacity)
                .accessibilityHidden(!pinned)
            }
            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: 4) {
                    toolbarControls(list)
                }
            } else {
                toolbarControls(list)
            }
        }
        .frame(height: 52)
    }

    private func toolbarControls(_ list: Artlist?) -> some View {
        HStack(spacing: 2) {
            Button { dismiss() } label: {
                toolbarIcon {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 17, weight: .semibold))
                }
            }
            .accessibilityLabel(copy.text("artlist_detail_back"))
            .accessibilityIdentifier("artlist-detail-back")

            Spacer()

            if let list {
                ShareLink(item: list.shareURL, message: Text(language.t(.artlistTitle) + " · " + list.name)) {
                    toolbarIcon {
                        Image(systemName: "square.and.arrow.up")
                            .font(.system(size: 17, weight: .medium))
                    }
                }
                .accessibilityLabel(language.t(.artlistShare))
                Menu { menu(list) } label: {
                    toolbarIcon {
                        Image(systemName: "ellipsis")
                            .font(.system(size: 17, weight: .semibold))
                    }
                }
                .accessibilityLabel(plaza.text("more_menu"))
            }
        }
        .padding(.horizontal, 12)
        .foregroundStyle(list != nil && compactOpacity < 0.5 ? .white : Theme.v3Text1)
        .buttonStyle(.plain)
    }

    private func toolbarIcon<Icon: View>(@ViewBuilder icon: () -> Icon) -> some View {
        icon()
            .frame(width: 40, height: 40)
            .nativeToolbarGlassCircle()
            .frame(width: 44, height: 48)
            .contentShape(Rectangle())
    }

    @ViewBuilder
    private func menu(_ list: Artlist) -> some View {
        Button { UIPasteboard.general.url = list.shareURL } label: {
            Label(copy.text("artlist_detail_copy_link"), systemImage: "link")
        }
        if !works.isEmpty {
            Button(action: startSlideshow) { Label(copy.text("artlist_detail_slideshow"), systemImage: "play.rectangle") }
        }
        if uid > 0 && (list.uid == uid || list.saved) {
            Button { assigningGroup = true } label: { Label(copy.text("artlist_group_assign_title"), systemImage: "folder") }
        }
        if uid > 0 {
            Button {
                folderPickerSnapshot = FolderItemSnapshot.fromArtlist(list, currentUid: uid)
            } label: {
                Label(FolderCopy(tag: language.activeTag)("folders_add_to_folder"), systemImage: "folder.badge.plus")
            }
        }
        if list.uid == uid {
            Button { pickingBookmarks = true } label: { Label(copy.text("artlist_quick_add_bookmarks"), systemImage: "heart") }
            Button { editing = list } label: { Label(language.t(.artlistEdit), systemImage: "pencil") }
            Button { push(.search) } label: { Label(language.t(.artlistMoreAdd), systemImage: "plus") }
            Button(role: .destructive) { deleting = true } label: { Label(language.t(.artlistDelete), systemImage: "trash") }
        }
    }

    private func hero(_ list: Artlist, topInset: CGFloat) -> some View {
        VStack(spacing: 14) {
            HStack(alignment: .top, spacing: 14) {
                Button { openCover(list) } label: {
                    ArtlistCoverDeck(list: list, size: 96, corner: 20)
                }
                .buttonStyle(PlazaPressStyle()).disabled(artlistCoverURL(list) == nil)
                .accessibilityLabel(copy.text("artlist_cover"))
                VStack(alignment: .leading, spacing: 0) {
                    PlazaText(value: list.name, size: 20, weight: 700, color: .white, lineHeight: 24.8)
                        .lineLimit(3).shadow(color: .black.opacity(0.33), radius: 4, y: 1.5)
                    HStack(spacing: 8) {
                        Button { UIPasteboard.general.url = list.shareURL } label: {
                            ArtlistGlassBadge(title: copy.format("artlist_detail_id_badge", String(list.id)),
                                              size: 11, stronger: true, copyIcon: true)
                        }
                        .buttonStyle(PlazaPressStyle())
                        .accessibilityHint(copy.text("artlist_detail_copy_link"))
                        if let date = list.updatedAt ?? list.createdAt, date > 0 {
                            PlazaText(value: copy.format("artlist_detail_updated_ago", relative(date)), size: 11.5, weight: 500,
                                      color: .white.opacity(0.85)).lineLimit(1)
                        }
                    }.padding(.top, 8)
                    HStack(spacing: 6) {
                        PlazaText(value: metrics(list), size: 13, weight: 500, color: .white.opacity(0.90), lineHeight: 17.55)
                            .lineLimit(2).frame(maxWidth: .infinity, alignment: .leading)
                        ArtlistQuickAction(owned: uid == list.uid, saved: list.saved, busy: changes.saving.contains(id), size: 40) {
                            quickAction(list)
                        }
                    }.padding(.top, 4)
                }.padding(.top, 4)
            }
            curator(list)
        }
        .frame(maxWidth: 720)
        .padding(.horizontal, 16).padding(.top, topInset + 60).padding(.bottom, 38)
        .frame(maxWidth: .infinity)
        .background { ArtlistStage(url: artlistCoverURL(list), hero: true) }
    }

    private func curator(_ list: Artlist) -> some View {
        let author = list.ownerName.isEmpty ? language.t(.artlistCreatorUID, String(list.uid)) : list.ownerName
        return HStack(spacing: 6) {
            NavigationLink(value: AppRoute.userProfile(list.uid)) {
                HStack(spacing: 10) {
                    ArtlistAvatar(name: author, url: list.ownerAvatarUrl ?? model.ownerAvatar, size: 36, glass: true)
                    VStack(alignment: .leading, spacing: 2) {
                        PlazaText(value: author, size: 13.5, weight: 600, color: .white).lineLimit(1)
                        PlazaText(value: curatorSubtitle, size: 11.5, weight: 500, color: .white.opacity(0.8)).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    ArtlistGlassBadge(title: copy.text("artlist_detail_curator_badge"), size: 10)
                }.frame(minHeight: 50).contentShape(Rectangle())
            }.buttonStyle(PlazaPressStyle())
            if uid > 0, uid != list.uid, let following = model.owner?.following {
                CommunityFollowButton(target: list.uid, initial: following, glass: true)
            } else {
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold)).foregroundStyle(.white.opacity(0.76))
                    .frame(width: 18).accessibilityHidden(true)
            }
        }
        .padding(.leading, 12).padding(.trailing, 10)
        .frame(minHeight: 54)
        .background(.white.opacity(0.14), in: .rect(cornerRadius: 18))
        .overlay { RoundedRectangle(cornerRadius: 18).strokeBorder(.white.opacity(0.2), lineWidth: 0.5) }
    }

    private var curatorSubtitle: String {
        var metrics: [String] = []
        if let count = model.owner?.artlistCount, count > 0 { metrics.append(copy.format("artlist_detail_curator_lists_count", String(count))) }
        if let count = model.owner?.artlistSaveTotal, count > 0 { metrics.append(copy.format("artlist_detail_curator_saves_count", metric(count))) }
        if let count = model.owner?.followerCount, count > 0 { metrics.append(copy.format("artlist_detail_curator_followers_count", metric(count))) }
        return metrics.isEmpty ? copy.text("artlist_detail_curator_profile_hint") : metrics.joined(separator: " · ")
    }

    private func tabs(_ list: Artlist, pinned: Bool) -> some View {
        HStack(spacing: 6) {
            ScrollView(.horizontal) {
                HStack(spacing: 0) {
                    ForEach(Tab.allCases, id: \.self) { item in
                        let selected = item == tab
                        let count = item == .works ? list.workCount : item == .comments ? commentCount : 0
                        Button { tab = item } label: {
                            HStack(spacing: 6) {
                                PlazaText(value: copy.text(item.title), size: 15, weight: selected ? 700 : 500,
                                          color: selected ? Theme.v3Text1 : Theme.v3Text2)
                                    .lineLimit(1)
                                if count > 0 {
                                    PlazaText(value: metric(count), size: 11, weight: 700,
                                              color: selected ? ArtlistPalette.accent : Theme.v3Text2)
                                        .lineLimit(1).padding(.horizontal, 6).padding(.vertical, 2)
                                        .background(ArtlistPalette.primary.opacity(0.15), in: Capsule())
                                }
                            }
                            .fixedSize(horizontal: true, vertical: false)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 48).contentShape(Rectangle())
                            .overlay(alignment: .bottom) {
                                if selected {
                                    Capsule().fill(LinearGradient(colors: [ArtlistPalette.primary, Theme.glow], startPoint: .leading, endPoint: .trailing))
                                        .frame(height: 3).padding(.horizontal, 8)
                                }
                            }
                        }
                        .buttonStyle(PlazaPressStyle())
                        .accessibilityAddTraits(selected ? .isSelected : [])
                        .accessibilityIdentifier("artlist-tab-\(item.rawValue)")
                    }
                }
            }
            .scrollIndicators(.hidden)
            if tab == .works, !(works.isEmpty && baseWorks.isEmpty) {
                Button(action: startSlideshow) {
                    HStack(spacing: 3) {
                        Image(systemName: "play.fill").font(.system(size: 11))
                        PlazaText(value: copy.text("artlist_detail_slideshow"), size: 12, weight: 600, color: ArtlistPalette.accent)
                            .lineLimit(1)
                    }
                    .foregroundStyle(ArtlistPalette.accent)
                    .padding(.horizontal, 12)
                    .frame(minHeight: 32)
                    .background(ArtlistPalette.primary.opacity(0.20), in: Capsule())
                    .overlay { Capsule().strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5) }
                    .frame(minHeight: 48).contentShape(Rectangle())
                }.buttonStyle(PlazaPressStyle())
            }
        }
        .padding(.leading, 6).padding(.trailing, 12).padding(.top, 6)
        .frame(maxWidth: 752)
        .frame(maxWidth: .infinity)
        .background(Theme.v3Bg, in: UnevenRoundedRectangle(topLeadingRadius: pinned ? 0 : 26, topTrailingRadius: pinned ? 0 : 26))
        .overlay(alignment: .bottom) { Rectangle().fill(ArtlistPalette.hairline).frame(height: 0.5) }
    }

    private func tabContent(_ list: Artlist) -> some View {
        Group {
            switch tab {
            case .works: workTab(list)
            case .overview:
                ArtlistOverview(list: list, insights: insights, loadedWorks: baseWorks,
                                related: model.related, canEdit: list.uid == uid,
                                edit: { editing = list }, workRoute: { artworkRoute($0, fromOverview: true) },
                                filterArtist: { selectArtist($0, fromOverview: true) },
                                filterTag: { selectTag($0, fromOverview: true) })
                    .task(id: params) { await model.loadRelated(params) }
            case .comments:
                ArtlistCommentThreads(model: comments, owner: list.uid, initialCount: commentCount) { reply in
                    guard uid > 0 else { return }
                    comments.target = reply
                    commentFocused = true
                }
            }
        }
        .frame(maxWidth: 720).frame(maxWidth: .infinity)
        .coordinateSpace(name: ArtlistHorizontalRails.space)
        .onPreferenceChange(ArtlistHorizontalRails.self) { horizontalRails = $0 }
        .simultaneousGesture(DragGesture(minimumDistance: 26, coordinateSpace: .named(ArtlistHorizontalRails.space)).onEnded { value in
            guard abs(value.translation.width) > abs(value.translation.height) * 2.2, abs(value.translation.width) > 82,
                  !horizontalRails.contains(where: { $0.contains(value.startLocation) }),
                  let index = Tab.allCases.firstIndex(of: tab) else { return }
            let next = index + (value.translation.width < 0 ? 1 : -1)
            if Tab.allCases.indices.contains(next) { tab = Tab.allCases[next] }
        })
    }

    private func workTab(_ list: Artlist) -> some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            if !list.description.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                Button {
                    if list.description.count > 72 || list.description.filter({ $0.isNewline }).count >= 2 { descriptionExpanded.toggle() }
                    else { tab = .overview }
                } label: {
                    VStack(alignment: .leading, spacing: 6) {
                        ArtlistNote(text: list.description, limit: descriptionExpanded ? nil : 3, size: 14)
                        if list.description.count > 72 || list.description.filter({ $0.isNewline }).count >= 2 {
                            PlazaText(value: copy.text(descriptionExpanded ? "artlist_detail_collapse" : "artlist_detail_expand"),
                                      size: 12, weight: 600, color: ArtlistPalette.accent).padding(.leading, 13)
                        }
                    }
                    .padding(.horizontal, 14).padding(.vertical, 12)
                    .background(ArtlistPalette.card, in: .rect(cornerRadius: 16))
                    .overlay { RoundedRectangle(cornerRadius: 16).strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5) }
                }.buttonStyle(PlazaPressStyle()).padding(.horizontal, 16).padding(.top, 14)
            }
            if !insights.artists.isEmpty {
                overviewHeading("artlist_detail_section_artists", count: copy.format("artlist_detail_artists_count_pill", String(insights.distinctArtistCount)))
                    .padding(.top, 10)
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(insights.artists) { artist in
                            Button { selectArtist(artist.uid) } label: {
                                VStack(spacing: 5) {
                                    ArtlistAvatar(name: artist.name, url: artist.avatarUrl, size: 54)
                                        .overlay { Circle().strokeBorder(filter.artist == artist.uid ? ArtlistPalette.primary : ArtlistPalette.hairline,
                                                                         lineWidth: filter.artist == artist.uid ? 2 : 1) }
                                        .overlay(alignment: .bottomTrailing) {
                                            if artist.workCount > 1 {
                                                PlazaText(value: "×\(artist.workCount)", size: 9.5, weight: 700, color: .white)
                                                    .padding(.horizontal, 5).padding(.vertical, 1)
                                                    .background(ArtlistPalette.primary, in: Capsule())
                                                    .offset(x: 1, y: 2)
                                            }
                                        }
                                    PlazaText(value: artist.name, size: 11, weight: 600, color: Theme.v3Text2).lineLimit(1)
                                }
                                .frame(width: 66).padding(.vertical, 4)
                            }
                            .buttonStyle(PlazaPressStyle())
                            .contextMenu {
                                Button(copy.text("artlist_detail_open_artist")) { push(.userProfile(artist.uid)) }
                            }
                        }
                    }.padding(.horizontal, 16)
                }.scrollIndicators(.hidden).artlistHorizontalRail()
            }
            if !insights.topTags.isEmpty {
                overviewHeading("artlist_detail_section_tags").padding(.top, 8)
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(Array(insights.topTags.prefix(12).enumerated()), id: \.element.id) { index, tag in
                            ArtlistTagPill(tag: tag, index: index, selected: filter.tag == tag.name) { selectTag(tag.name) }
                        }
                    }.padding(.horizontal, 16)
                }.scrollIndicators(.hidden).artlistHorizontalRail()
            }
            if list.workCount > 0 {
                ArtlistSectionTitle(title: copy.text("artlist_detail_section_works"),
                                   count: filter.isActive ? "\(works.count) / \(list.workCount)" : String(list.workCount))
                    .padding(.horizontal, 16).padding(.top, 10).padding(.bottom, 4)
                if ArtlistWorkFilter.Kind.allCases.dropFirst().filter({ count(of: $0) > 0 }).count > 1 || filter.kind != .all {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(ArtlistWorkFilter.Kind.allCases.filter { $0 == .all || count(of: $0) > 0 }, id: \.self) { kind in
                                ArtlistFilterPill(title: kind == .all ? copy.text("artlist_detail_type_all")
                                                  : copy.format("artlist_detail_type_" + kind.rawValue, String(count(of: kind))),
                                                  selected: filter.kind == kind) { filter.kind = kind }
                            }
                        }.padding(.horizontal, 16)
                    }.scrollIndicators(.hidden).artlistHorizontalRail()
                }
                if filter.isActive { activeFilters }
            }
            if !works.isEmpty { grid(list) }
            if !feed.matches(params, filter: filter) {
                ProgressView().frame(maxWidth: .infinity).padding(24)
            } else if let error = feed.error {
                InlineError(message: language.t(error)) { Task { await loadMore(retry: true) } }
                    .padding(.horizontal, 16)
            } else if let next = feed.next {
                ProgressView().frame(maxWidth: .infinity).padding(12)
                    .task(id: next) { await loadMore() }
            } else if feed.loading || !feed.loaded {
                ProgressView().frame(maxWidth: .infinity).padding(24)
            } else if works.isEmpty {
                PlazaStateView(text: filter.isActive ? copy.text("artlist_detail_local_filter_empty")
                               : language.t(list.workCount == 0 ? .artlistWorksEmpty : .artlistFilteredEmpty),
                               actionTitle: filter.isActive ? copy.text("artlist_detail_filter_reset") : nil) {
                    filter = .init()
                }
            }
            if !filter.isActive, feed.loaded, feed.next == nil, feed.error == nil {
                if model.related.isEmpty {
                    Color.clear.frame(height: 1).task(id: params) { await model.loadRelated(params) }
                } else {
                    ArtlistRelatedRail(lists: model.related)
                }
            }
        }
    }

    private func grid(_ list: Artlist) -> some View {
        WaterfallGrid(items: works, columns: mute.waterfallColumns, spacing: 4,
                      estimatedRelativeHeight: { $0.waterfallImageHeightRatio }, aspectRatio: { $0.imageAspectRatio }) { work in
            NavigationLink(value: artworkRoute(work)) { IllustWaterfallCell(illust: work) }
                .buttonStyle(.plain)
                .contextMenu {
                    if list.uid == uid {
                        Button { editing = list; model.editorWork = work } label: {
                            Label(language.t(.artlistSetCover), systemImage: "photo")
                        }
                        Button(role: .destructive) { removing = work } label: {
                            Label(language.t(.artlistRemove), systemImage: "trash")
                        }
                        Divider()
                    }
                    IllustCardMenuItems(illust: work) { works }
                }
        }
        .environment(\.trustWorkFollowField, false)
    }

    private var activeFilters: some View {
        let artist = insights.artists.first { $0.uid == filter.artist }?.name
        let kind = filter.kind == .all ? nil : copy.text("artlist_detail_type_\(filter.kind.rawValue)_short")
        let labels = [kind, filter.tag, artist].compactMap { $0 }.joined(separator: " · ")
        return HStack {
            PlazaText(value: copy.format("artlist_detail_filter_summary", labels), size: 12, weight: 500, color: Theme.v3Text2)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let id = filter.artist {
                Button(copy.text("artlist_detail_open_artist")) { push(.userProfile(id)) }
                    .font(.montserratSemiBold(11))
            } else if let tag = filter.tag {
                Button(copy.text("artlist_detail_search_tag")) { push(.tagResults(tag: tag)) }
                    .font(.montserratSemiBold(11))
            }
            Button(copy.text("artlist_detail_filter_clear")) { filter = .init() }.font(.montserratSemiBold(11))
        }
        .foregroundStyle(ArtlistPalette.accent)
        .padding(.horizontal, 12).frame(minHeight: 44)
        .background(ArtlistPalette.primary.opacity(0.08), in: .rect(cornerRadius: 14))
        .padding(.horizontal, 16).padding(.bottom, 8)
    }

    private func overviewHeading(_ title: String, count: String? = nil) -> some View {
        ArtlistSectionTitle(title: copy.text(title), count: count, trailing: copy.text("artlist_detail_see_all")) { tab = .overview }
            .padding(.horizontal, 16).padding(.bottom, 2)
    }

    private func dock(_ list: Artlist) -> some View {
        HStack(spacing: 6) {
            if let first = works.first ?? baseWorks.first {
                NavigationLink(value: artworkRoute(first)) {
                    HStack(spacing: 4) {
                        Text(language.t(.artlistBrowse))
                        Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                    }
                }
                .buttonStyle(ArtlistDockButtonStyle(primary: true))
            }
            Button {
                if list.uid == uid { pickingBookmarks = true } else { quickAction(list) }
            } label: {
                if list.uid == uid { Label(copy.text("artlist_quick_add_short"), systemImage: "plus") }
                else {
                    Label(copy.text(list.saved ? "artlist_detail_dock_saved" : "artlist_detail_dock_save"),
                          systemImage: list.saved ? "heart.fill" : "heart")
                }
            }
            .buttonStyle(ArtlistDockButtonStyle(primary: works.isEmpty && baseWorks.isEmpty && !list.saved))
            .disabled(changes.saving.contains(list.id))
        }
        .padding(6)
        .background(.regularMaterial, in: Capsule())
        .padding(.horizontal, 16).padding(.bottom, 16)
    }

    private func artworkRoute(_ work: Illust, fromOverview: Bool = false) -> ArtlistArtworkRoute {
        let useBase = fromOverview || works.isEmpty
        return ArtlistArtworkRoute(first: work, feed: useBase ? model.base : feed, parameters: params,
                                   filter: useBase ? .init() : filter)
    }

    private func quickAction(_ list: Artlist) {
        if list.uid == uid { editing = list; return }
        Task {
            do { try await changes.toggleSave(list, restriction: restriction) }
            catch { if !Task.isCancelled { model.mutationError = (error as? ArtlistFailure)?.message ?? .artlistNetworkError } }
        }
    }

    private func openCover(_ list: Artlist) {
        guard let url = artlistCoverURL(list) else { return }
        viewerIndex = 0
        model.coverPreviewURL = url
        model.showCoverPreview = true
    }

    private func startSlideshow() {
        let source = works.isEmpty ? baseWorks : works
        guard let first = source.first else { return }
        slideshow = SlideshowBuilder.seed(from: source, tapped: first, random: false)
    }

    private func selectArtist(_ id: Int64, fromOverview: Bool = false) {
        filter.artist = !fromOverview && filter.artist == id ? nil : id
        if fromOverview { tab = .works }
    }

    private func selectTag(_ tag: String, fromOverview: Bool = false) {
        filter.tag = !fromOverview && filter.tag == tag ? nil : tag
        if fromOverview { tab = .works }
    }

    private func reload() async {
        let request = params
        let activeFilter = filter
        let refreshComments = tab == .comments && comments.loaded
        let needsCommentSummary = tab != .comments && !comments.loaded
        async let header: Void = model.load(request, needsCommentSummary: needsCommentSummary)
        async let filterResult: Void = activeFilter.isActive ? model.loadFiltered(request, filter: activeFilter) : ()
        async let commentResult: Void = refreshComments ? comments.load(reset: true) : ()
        _ = await (header, filterResult, commentResult)
    }

    private func loadMore(retry: Bool = false) async {
        await model.loadMore(params, filter: filter, retry: retry)
    }

    private func count(of kind: ArtlistWorkFilter.Kind) -> Int {
        switch kind {
        case .all: insights.totalWorks
        case .illust: insights.illustCount
        case .manga: insights.mangaCount
        case .ugoira: insights.ugoiraCount
        }
    }

    private func relative(_ millis: Double) -> String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = language.currentLocale
        formatter.unitsStyle = .short
        return formatter.localizedString(for: Date(timeIntervalSince1970: millis / 1000), relativeTo: .now)
    }

    private func metric(_ count: Int) -> String { artlistMetric(count) }

    private func metrics(_ list: Artlist) -> String {
        var pieces = [
            "\(metric(list.workCount)) \(copy.text("artlist_detail_unit_works"))",
            "\(metric(list.saveCount)) \(copy.text("artlist_detail_unit_saves"))"
        ]
        if insights.distinctArtistCount > 0 {
            pieces.append("\(metric(insights.distinctArtistCount)) \(copy.text("artlist_detail_unit_artists"))")
        }
        return pieces.joined(separator: "  ·  ")
    }
}

@MainActor @Observable
private final class ArtlistDetailModel {
    struct Parameters: Hashable {
        let id: Int64
        let uid: Int64
        let restriction: Int
    }

    var list: Artlist?
    var owner: CommunitySummary?
    var ownerAvatar: String?
    var related: [Artlist] = []
    var commentCount: Int?
    var base = ArtlistWorksFeed()
    var filtered = ArtlistWorksFeed()
    var error: LocalizedKey?
    var mutationError: LocalizedKey?
    var mutating = false
    var editorWork: Illust?
    var coverPreviewURL: URL?
    var showCoverPreview = false
    private var current: Parameters?
    private var generation = UUID()
    private var relatedRequest: Parameters?

    func load(_ parameters: Parameters, needsCommentSummary: Bool) async {
        if current != parameters {
            list = nil
            owner = nil
            ownerAvatar = nil
            related = []
            relatedRequest = nil
            commentCount = nil
        }
        current = parameters
        let token = UUID()
        generation = token
        error = nil
        async let works: Void = base.load(parameters, filter: .init(), reset: true)
        do {
            let item = try await ArtlistAPI().detail(uid: parameters.uid, id: parameters.id, restriction: parameters.restriction)
            guard token == generation, !Task.isCancelled else { return }
            list = item
            let needsOwner = parameters.uid > 0 && owner == nil
            let needsAvatar = parameters.uid > 0 && item.ownerAvatarUrl?.isEmpty != false && ownerAvatar == nil
            let needsCount = parameters.uid > 0 && needsCommentSummary && (item.commentCount ?? 0) == 0 && commentCount == nil
            async let summary = needsOwner ? try? ArtlistAPI().communitySummary(owner: parameters.uid, target: item.uid) : nil
            async let count = needsCount ? try? PlazaAPI.shared.artlistCommentCount(uid: parameters.uid, list: parameters.id) : nil
            async let avatar = needsAvatar ? try? PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
                .userDetail(item.uid).user.profileImageUrls?.medium : nil
            let (ownerSummary, liveCount, avatarURL) = await (summary, count, avatar)
            if token == generation, !Task.isCancelled {
                if let ownerSummary { owner = ownerSummary }
                if let avatarURL { ownerAvatar = avatarURL }
                if let liveCount { commentCount = liveCount }
                if let count = item.commentCount, count > 0 { commentCount = count }
            }
        } catch {
            if token == generation, !Task.isCancelled { self.error = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
        }
        await works
    }

    func loadRelated(_ parameters: Parameters) async {
        guard current == parameters, relatedRequest != parameters else { return }
        relatedRequest = parameters
        do {
            let result = try await ArtlistAPI().related(uid: parameters.uid, id: parameters.id, restriction: parameters.restriction)
            try Task.checkCancellation()
            if current == parameters { related = result }
        } catch {
            if current == parameters { relatedRequest = nil }
        }
    }

    func loadFiltered(_ parameters: Parameters, filter: ArtlistWorkFilter) async {
        await filtered.load(parameters, filter: filter, reset: true)
    }

    func loadMore(_ parameters: Parameters, filter: ArtlistWorkFilter, retry: Bool) async {
        let feed = filter.isActive ? filtered : base
        await feed.load(parameters, filter: filter, reset: retry && !feed.loaded)
    }

    @discardableResult
    func mutate(_ action: () async throws -> Artlist?) async -> Bool {
        guard !mutating else { return false }
        mutating = true
        mutationError = nil
        defer { mutating = false }
        do {
            if let updated = try await action() { list = updated }
            ArtlistChanges.shared.revision += 1
            return true
        } catch {
            if !Task.isCancelled { mutationError = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
            return false
        }
    }
}

@MainActor @Observable
private final class ArtlistWorksFeed {
    private(set) var items: [Illust] = []
    private(set) var next: String?
    private(set) var loading = false
    private(set) var loaded = false
    private(set) var error: LocalizedKey?
    private var current: ArtlistDetailModel.Parameters?
    private var filter = ArtlistWorkFilter()
    private var generation = UUID()

    func matches(_ parameters: ArtlistDetailModel.Parameters, filter: ArtlistWorkFilter) -> Bool {
        current == parameters && self.filter == filter
    }

    func load(_ parameters: ArtlistDetailModel.Parameters, filter: ArtlistWorkFilter, reset: Bool) async {
        let same = matches(parameters, filter: filter)
        guard reset || (same && !loading && next != nil) else { return }
        if !same { items = []; next = nil; loaded = false }
        current = parameters
        self.filter = filter
        let cursor = reset ? nil : next
        let token = UUID()
        generation = token
        error = nil
        loading = true
        defer { if generation == token { loading = false } }
        do {
            let page = try await ArtlistAPI().works(uid: parameters.uid, id: parameters.id, restriction: parameters.restriction,
                                                   cursor: cursor, filter: filter)
            let mirrored = await BookmarkMirrorService.shared.bookmarkedAmong(contentType: .illust, targetIds: page.illusts.map(\.id))
            guard generation == token, !Task.isCancelled else { return }
            if reset { items = [] }
            var known = Set(items.map(\.id))
            items += page.illusts.filter { known.insert($0.id).inserted }.map {
                BookmarkMirrorMapper.withBookmarkedState($0, mirrored.contains($0.id) ? true : nil)
            }
            next = page.nextUrl.flatMap {
                $0 != cursor && ArtlistAPI.worksQuery($0, id: parameters.id) != nil ? $0 : nil
            }
            loaded = true
        } catch {
            if generation == token, !Task.isCancelled { self.error = (error as? ArtlistFailure)?.message ?? .artlistNetworkError }
        }
    }
}

struct ArtlistArtworkRoute: Hashable {
    fileprivate let first: Illust
    fileprivate let feed: ArtlistWorksFeed
    fileprivate let parameters: ArtlistDetailModel.Parameters
    fileprivate let filter: ArtlistWorkFilter

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.first.id == rhs.first.id && lhs.feed === rhs.feed
            && lhs.parameters == rhs.parameters && lhs.filter == rhs.filter
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(first.id)
        hasher.combine(ObjectIdentifier(feed))
        hasher.combine(parameters)
        hasher.combine(filter)
    }

    @MainActor
    func destination(openAuthor: @escaping (Int64) -> Void) -> some View {
        ArtlistArtworkPager(first: first, feed: feed, parameters: parameters, filter: filter, openAuthor: openAuthor)
    }
}

private struct ArtlistArtworkPager: View {
    let first: Illust
    let feed: ArtlistWorksFeed
    let parameters: ArtlistDetailModel.Parameters
    let filter: ArtlistWorkFilter
    let openAuthor: (Int64) -> Void
    @State private var selected: Int64
    @State private var mute = MuteStore.shared

    init(first: Illust, feed: ArtlistWorksFeed, parameters: ArtlistDetailModel.Parameters, filter: ArtlistWorkFilter,
         openAuthor: @escaping (Int64) -> Void) {
        self.first = first
        self.feed = feed
        self.parameters = parameters
        self.filter = filter
        self.openAuthor = openAuthor
        _selected = State(initialValue: first.id)
    }

    private var works: [Illust] {
        guard feed.matches(parameters, filter: filter) else { return [first] }
        let visible = mute.filter(feed.items, hideAI: false)
        return visible.contains { $0.id == first.id } ? visible : [first] + visible
    }

    private struct PageRequest: Hashable {
        let selected: Int64
        let cursor: String?
    }

    var body: some View {
        let items = works
        let position = items.firstIndex { $0.id == selected } ?? 0
        TabView(selection: $selected) {
            ForEach(Array(items.enumerated()), id: \.element.id) { index, work in
                Group {
                    if abs(position - index) <= 1 {
                        IllustDetailView(illust: work, onOpenAuthor: openAuthor)
                    } else {
                        Theme.v3Bg
                    }
                }
                .tag(work.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea(.container, edges: .top)
        .environment(\.trustWorkFollowField, false)
        .environment(\.rankPreview, RankPreview())
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .background(SwipeBackEnabler())
        .task(id: PageRequest(selected: selected, cursor: feed.next)) {
            guard position >= max(0, items.count - 3), feed.error == nil else { return }
            await feed.load(parameters, filter: filter, reset: false)
        }
    }
}
