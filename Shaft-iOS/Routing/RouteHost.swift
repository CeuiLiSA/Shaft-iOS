import SwiftUI

/// Single source of truth for the `.navigationDestination` registration.
/// Apply once at the top-level NavigationStack of every tab so any route
/// pushed onto its `path` resolves to the right view.
struct RouteHost: ViewModifier {
    let auth: AuthViewModel
    @Environment(\.pushRoute) private var pushRoute
    @State private var mirror = BookmarkMirrorObserved.shared

    func body(content: Content) -> some View {
        content
            // Pushed pages hide the bottom tab bar — it belongs only to the tab
            // roots (推荐 / 发现 / 动态). It slides back in when you pop to a root.
            .navigationDestination(for: AppRoute.self) { route in
                destination(for: route)
                    .modifier(RankAccessHost(route: route))
                    .toolbar(.hidden, for: .tabBar)
                    // Pages that hide the nav bar (detail/profile) lose UIKit's
                    // edge-swipe-back; this re-enables it. Inert elsewhere.
                    .background(SwipeBackEnabler())
            }
            .navigationDestination(for: ArtlistArtworkRoute.self) { route in
                route.destination { pushRoute(.userProfile($0)) }
            }
            // Value-based navigation: pushing a full `Illust` (from a waterfall /
            // ranking cell) seeds the detail view so it paints instantly. ID-only
            // entry points (links, history) still use `AppRoute.illustDetail`.
            .navigationDestination(for: Illust.self) { illust in
                IllustDetailView(illust: illust)
                    .environment(\.rankPreview, RankPreview())
                    .toolbar(.hidden, for: .tabBar)
                    .background(SwipeBackEnabler())
            }
            .navigationDestination(for: IllustDetailPagerRoute.self) { pager in
                IllustDetailPagerView(illusts: pager.illusts, initialIndex: pager.initialIndex)
                    .environment(\.rankPreview, RankPreview())
                    .toolbar(.hidden, for: .tabBar)
                    .background(SwipeBackEnabler())
            }
    }

    @ViewBuilder
    private func destination(for route: AppRoute) -> some View {
        switch route {
            case .illustDetail(let id):
                IllustDetailView(illustId: id)
            case .profileArtwork(let illust, let profileID):
                IllustDetailView(illust: illust, returningToProfileID: profileID)
                    .environment(\.rankPreview, RankPreview())
            case .novelDetail(let id):
                NovelDetailView(novelId: id)
            case .novelReader(let id):
                NovelReaderV3View(novelId: id, showDetails: { pushRoute(.novelDetail($0)) })
                    .toolbar(.hidden, for: .navigationBar)
            case .userProfile(let id):
                UserProfileView(userId: id)
            case .ranking(let mode, let kind):
                RankingDetailView(initialMode: mode, kind: kind)
            case .search:
                SearchView()
            case .searchResults(let word, let section, let searchTargetRaw, let contentTypeRaw):
                SearchResultsView(
                    word: word,
                    initialSection: section,
                    initialSearchTarget: searchTargetRaw.flatMap(SearchTarget.init(rawValue:)),
                    initialContentType: contentTypeRaw.flatMap(IllustContentType.init(rawValue:))
                )
            case .tagResults(let tag):
                SearchResultsView(word: tag)
            case .relatedIllusts(let id):
                RelatedIllustsView(illustId: id)
            case .userIllusts(let userId, let type):
                UserIllustsView(userId: userId, type: type)
            case .userIllustTag(let userId, let tag, let category):
                UserIllustTagView(userId: userId, tag: tag, category: category)
            case .userWorksJump(let userId, let type, let offset, let targetDate):
                UserWorksJumpListView(userId: userId, type: type, offset: offset, targetDate: targetDate)
            // 「我的插画收藏」有两种落点：书架已注册或首次在线访问 → 进本地库，边回填边浏览，
            // 全量完成后再开放筛选（#1109）；离线且从未注册 → 原始列表。
            // `classic` 是本地库自己的「原始收藏列表」入口发来的，必须原样给老页面，
            // 否则用户从库里点进去会被立刻重定向回来，两个页面互相踢皮球。
            case .userBookmarks(let userId, let classic, let restrict, let tag):
                if !classic, tag == nil, userId == BookmarkMirrorService.loggedInUid(), mirror.canOpenLibrary(contentType: .illust) {
                    BookmarkLibraryView(contentType: .illust, restrict: MirrorRestrict.ofApiValue(restrict))
                } else {
                    UserBookmarksView(userId: userId, restrict: restrict, tag: tag)
                }
            case .userNovelBookmarks(let userId, let classic, let restrict, let tag):
                Group {
                    if !classic, tag == nil, userId == BookmarkMirrorService.loggedInUid(), mirror.canOpenLibrary(contentType: .novel) {
                        BookmarkLibraryView(contentType: .novel, restrict: MirrorRestrict.ofApiValue(restrict))
                    } else {
                        UserNovelBookmarksView(userId: userId, restrict: restrict, tag: tag)
                    }
                }
                .environment(\.filtersNovelSpam, false)
            case .bookmarkLibrary(let contentType, let restrict, let initialTag, let initialFolderId, let initialUnfiled):
                BookmarkLibraryView(
                    contentType: MirrorContentType.of(contentType) ?? .illust,
                    restrict: MirrorRestrict.ofApiValue(restrict),
                    initialTag: initialTag,
                    initialFolderId: initialFolderId,
                    initialUnfiled: initialUnfiled
                )
                .environment(\.filtersNovelSpam, false)
            case .userNovels(let userId):
                UserNovelsView(userId: userId)
            case .illustSeries(let seriesId):
                IllustSeriesView(seriesId: seriesId)
            case .novelSeries(let seriesId):
                NovelSeriesView(seriesId: seriesId)
            // 关注入口与收藏入口同一条规则：自己的关注已完整镜像过一次 → 关注库；否则原列表。
            case .userFollowing(let userId, let classic):
                if !classic, userId == BookmarkMirrorService.loggedInUid(), mirror.canOpenLibrary(contentType: .user) {
                    BookmarkLibraryView(contentType: .user, restrict: .public)
                } else {
                    UserFollowingView(userId: userId)
                }
            case .userFollower(let userId):
                UserFollowerView(userId: userId)
            case .userMyPixiv(let userId):
                UserMyPixivView(userId: userId)
            case .userRelated(let userId):
                UserRelatedView(userId: userId)
            case .userIllustSeriesList(let userId):
                UserIllustSeriesListView(userId: userId)
            case .userNovelSeriesList(let userId):
                UserNovelSeriesListView(userId: userId)
            case .comments(let target):
                CommentsView(target: target)
            case .spotlight:
                SpotlightView()
            case .walkthrough:
                WalkthroughView()
            case .recommendUsers:
                RecommendUsersView()
            case .latestWorks:
                LatestWorksView()
            case .mangaRecommend:
                MangaRecommendView()
            case .novelRecommend:
                NovelRecommendView()
            case .accountManagement:
                AccountManagementView(auth: auth)
            case .qrLoginScan:
                QrLoginScannerView(auth: auth)
            case .editAccount:
                if let uid = auth.token?.user?.id { AccountCredentialsView(auth: auth, uid: uid) }
            case .emailAccountBackup:
                EmailAccountView(auth: auth, mode: .backup)
            case .editPixivProfile:
                if let uid = auth.token?.user?.id { PixivProfileEditor(auth: auth, uid: uid, mode: .profile) }
            case .editPixivWorkspace:
                if let uid = auth.token?.user?.id { PixivProfileEditor(auth: auth, uid: uid, mode: .workspace) }
            case .deviceTransfer:
                if let uid = auth.token?.user?.id { DeviceTransferView(uid: uid, onRestore: auth.reloadAccounts) }
            case .searchUsage:
                SearchUsageView(user: auth.token?.user)
            case .referral(let code):
                ReferralPlanView(initialCode: code)
            case .plaza:
                PlazaView()
            case .plazaFeed(let filter):
                PlazaView(filter: filter)
            case .plazaPost(let id):
                PlazaDetailView(postID: id, store: PlazaStore())
            case .yearInReview:
                YearInReviewView()
            case .myLoginInvite:
                MyLoginInviteView()
            case .communityInbox:
                NotificationsView(showCommunity: true)
            case .communityFollows(let kind):
                CommunityFollowsView(kind: kind)
            case .authorArtlists(let uid):
                ArtlistCatalogView(isMine: false, author: uid)
            case .workArtlists(let id):
                ArtlistCatalogView(isMine: false, workID: id)
            case .history:
                HistoryView()
            case .historyDeviceAccess:
                HistoryDeviceAccessView()
            case .historyEmailRecovery:
                HistoryDeviceAccessView(openEmailRecovery: true)
            case .downloads:
                DownloadManagerView()
            case .localManga:
                LocalMangaView()
            case .artworkSnapshots:
                ArtworkSnapshotLibrary()
            case .artworkSnapshot(let id):
                ArtworkSnapshotDetail(id: id)
            case .highlights:
                HighlightsView(owner: auth.token?.user?.id ?? 0)
            case .reverseImageSearch:
                ReverseImageSearchView()
            case .imageEnhance:
                ImageEnhanceView()
            case .localNovels:
                LocalNovelLibraryView()
            case .localNovel(let id):
                NovelReaderV3View(novelId: id)
                    .toolbar(.hidden, for: .navigationBar)
            case .networkTest:
                DrawerNetworkTestView()
            case .nativeGlassPreview:
#if DEBUG
                DrawerGlassPreview()
#else
                EmptyView()
#endif
            case .mute:
                MutedView()
            case .settings:
                SettingsView(auth: auth)
            case .drawerCustomize:
                DrawerCustomizeView(user: auth.token?.user)
            case .settingsSub(let title):
                PlaceholderView(title: title, systemImage: "wrench.and.screwdriver")
                    .navigationTitle(title)
                    .navigationBarTitleDisplayMode(.inline)
            case .about:
                AboutView()
            case .notifications:
                NotificationsView()
            case .notificationViewMore(let id, let title):
                NotificationViewMoreView(notificationId: id, title: title)
            case .infoCategory(let cid, let title):
                InfoCategoryView(categoryId: cid, title: title)
            case .watchlist:
                WatchlistView()
            case .novelMarkers:
                NovelMarkersView()
            case .primeTags:
                PrimeTagsView()
            case .primeTagDetail(let file, let title):
                PrimeTagDetailView(file: file, title: title)
            case .pinnedTags:
                PinnedTagsView()
            case .pinnedHistory:
                PinnedTagsView(initialSection: .history)
            case .watchLater:
                WatchLaterView()
            case .currentHot:
                RecentRecommendView()
            case .siteRecommend:
                SiteRecommendView()
            case .eventHistory:
                EventHistoryView()
            case .webArticle(let urlString):
                if let url = URL(string: urlString) {
                    WebArticleView(url: url)
                } else {
                    PlaceholderView(title: urlString, systemImage: "link")
                }
            case .webHome:
                DiscoverWebDestinationView(
                    titleKey: .webHome,
                    url: URL(string: "https://www.pixiv.net/")!
                )
            case .webDiscovery:
                // 官网发现 is a native feed on Android too (#1121).
                WebDiscoveryView()
            case .fanboxHome:
                DiscoverWebDestinationView(
                    titleKey: .fanboxEntry,
                    url: URL(string: "https://www.fanbox.cc/")!
                )
            case .pixivComic:
                PixivComicView()
            case .niceFriendWorks:
                NiceFriendIllustsView()
            case .followingNovels:
                FollowingNovelsView()
            case .corpusLibrary:
                VaultHub()
                    .environment(\.trustWorkFollowField, false)
            case .vaultSearch(let query, let artists):
                VaultSearch(initial: query, artists: artists)
                    .environment(\.trustWorkFollowField, false)
            case .vaultArtist(let id, let name):
                VaultHub(selector: .artist(id), name: name)
                    .environment(\.trustWorkFollowField, false)
            case .vaultChannel(let channel):
                CorpusTopicUpdatesView(tags: channel.tags, channel: channel)
                    .environment(\.trustWorkFollowField, false)
            case .discoveryRank(let rank):
                DiscoveryRankPage(rank: rank)
                    .environment(\.trustWorkFollowField, false)
            case .artistHub(let initialTab, let initialTag, let initialTool):
                ArtistHubView(initialTab: initialTab, initialTag: initialTag, initialTool: initialTool)
                    .environment(\.trustWorkFollowField, false)
            case .publishIllust:
                if let uid = auth.token?.user?.id, uid > 0 {
                    PublishIllustView(uid: uid)
                }
            case .folders:
                FoldersView()
            case .folderDetail(let folderId):
                FolderDetailView(folderId: folderId)
            case .artlists(let mine):
                ArtlistCatalogView(isMine: mine)
            case .artlistCatalog(let scope):
                ArtlistCatalogView(isMine: false, initialScope: scope)
            case .artlistDetail(let id):
                ArtlistDetailView(id: id)
            case .tagConstellation(let tag):
                TagConstellationView(initialTag: tag)
                    .environment(\.trustWorkFollowField, false)
            case .corpusTagDetail(let tag):
                VaultHub(selector: .tag(tag))
                    .environment(\.trustWorkFollowField, false)
            case .corpusTopicAuthors(let tag):
                CorpusTopicAuthorsView(tag: tag)
            case .corpusTopicUpdates(let tags):
                CorpusTopicUpdatesView(tags: tags)
                    .environment(\.trustWorkFollowField, false)
            case .dailyRecommendations:
                DailyRecommendationsView()
                    .environment(\.trustWorkFollowField, false)
            // Discover "其他分类" entries whose upstream pages are backed by
            // shaft-api-v2 feeds.
            case .artistRank(let mode):
                ArtistRankView(mode: mode)
            case .viewRank:
                ViewRankView()
                    .environment(\.trustWorkFollowField, false)
            case .bookmarkRank(let aiOnly):
                BookmarkRankView(ai: aiOnly ? "only" : nil)
                    .environment(\.trustWorkFollowField, false)
            case .yearRank:
                YearRankView()
                    .environment(\.trustWorkFollowField, false)
            case .tagRank:
                TagRankView()
            case .wallpaperRank:
                WallpaperRankView()
                    .environment(\.trustWorkFollowField, false)
            case .seriesRank:
                SeriesRankView()
            case .monthRank:
                MonthRankView()
                    .environment(\.trustWorkFollowField, false)
            case .novelLengthRank:
                NovelLengthRankView()
                    .environment(\.trustWorkFollowField, false)
            case .sfwRank:
                BookmarkRankView(restrict: "sfw")
                    .environment(\.trustWorkFollowField, false)
            case .trendingArtists:
                TrendingArtistsView()
            case .ugoiraRank:
                UgoiraRankView()
                    .environment(\.trustWorkFollowField, false)
            case .discoveryFeed:
                DiscoveryFeedView()
            case .chatRoomList:
                ChatRoomListView()
            case .chatThread(let peerUid, let title):
                ChatThreadView(peerUid: peerUid, peerTitle: title)
        }
    }
}

extension View {
    func registerRoutes(auth: AuthViewModel) -> some View {
        modifier(RouteHost(auth: auth))
            .environment(auth)
    }
}
