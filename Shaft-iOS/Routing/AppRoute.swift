import Foundation

/// All in-app navigation destinations. One enum, one place to add a new
/// route — see `RouteHost` for the destination registration.
enum AppRoute: Hashable, Codable, Sendable {
    case illustDetail(Int64)
    case profileArtwork(Illust, profileID: Int64)
    case novelDetail(Int64)
    case novelReader(Int64)
    case userProfile(Int64)
    /// `kind` = "illust" / "manga" / "novel" — which ranking board opens
    /// (upstream `RankActivity` `dataType` 插画/漫画/小说). Mode strings overlap
    /// between illust and novel boards ("day"), so the kind must be explicit.
    case ranking(initialMode: String, kind: String = "illust")
    case search
    /// `section` = "illust" / "novel" / "user" — the tab shown first (upstream
    /// `SearchActivity` `Params.INDEX`). Optional `searchTargetRaw` and `contentTypeRaw`
    /// seed the initial illustration filter (used by title search, `a975385fa`).
    case searchResults(
        word: String,
        section: String = "illust",
        searchTargetRaw: String? = nil,
        contentTypeRaw: String? = nil
    )
    case tagResults(tag: String)
    case relatedIllusts(illustId: Int64)
    case userIllusts(userId: Int64, type: String)
    /// Works of one author filtered by a tag. `category` is the upstream web
    /// ajax path segment — "illusts" / "manga" / "novels" (`UserTagSearchSheet`).
    case userIllustTag(userId: Int64, tag: String, category: String)
    /// A user's illust/manga/novel list opened at an arbitrary page offset —
    /// the 「跳转到…」 entry (upstream `UserIllustJumpHelper`).
    case userWorksJump(userId: Int64, type: String, offset: Int, targetDate: String?)
    /// `classic == true` forces the server-order list even when the local bookmark
    /// mirror is complete (the 「原始收藏列表」 escape hatch inside the library page —
    /// upstream `Params.FLAG` on `MY_ILLUST_COLLECTION`).
    case userBookmarks(userId: Int64, classic: Bool = false, restrict: String = "public", tag: String? = nil)
    case userNovelBookmarks(userId: Int64, classic: Bool = false, restrict: String = "public", tag: String? = nil)
    /// 收藏库 — the local bookmark-mirror browser (upstream `TemplateRoute.BOOKMARK_LIBRARY`).
    /// `contentType` is `MirrorContentType.code` (0 illust / 1 novel / 2 user), `restrict`
    /// "public" / "private" picks which shelf opens first.
    case bookmarkLibrary(contentType: Int, restrict: String, initialTag: String? = nil, initialFolderId: Int64? = nil, initialUnfiled: Bool = false)
    case userNovels(userId: Int64)
    case illustSeries(seriesId: Int64)
    case novelSeries(seriesId: Int64)
    /// `classic == true` forces the server-order list even when the local
    /// following mirror is complete (the 「原始关注列表」 escape hatch).
    case userFollowing(userId: Int64, classic: Bool = false)
    case userFollower(userId: Int64)
    case userMyPixiv(userId: Int64)
    case userRelated(userId: Int64)
    case userIllustSeriesList(userId: Int64)
    case userNovelSeriesList(userId: Int64)
    case comments(target: CommentTarget)
    case spotlight
    case walkthrough
    case recommendUsers
    case latestWorks
    case mangaRecommend
    case novelRecommend
    case accountManagement
    case qrLoginScan
    case editAccount, emailAccountBackup, editPixivProfile, editPixivWorkspace, deviceTransfer
    case searchUsage
    case referral(code: String? = nil)
    case history
    case historyDeviceAccess
    case historyEmailRecovery
    case downloads
    case localManga
    case artworkSnapshots
    case artworkSnapshot(String)
    case highlights
    case reverseImageSearch
    case imageEnhance
    case localNovels
    case localNovel(Int64)
    case networkTest
    case nativeGlassPreview
    case mute
    case settings
    case drawerCustomize
    case settingsSub(title: String)
    case about
    case notifications
    case notificationViewMore(notificationId: Int64, title: String)
    case infoCategory(categoryId: Int, title: String)
    case watchlist
    case novelMarkers
    case primeTags
    case primeTagDetail(file: String, title: String)
    case pinnedTags
    case pinnedHistory
    case watchLater
    // shaft-api-v2 self-hosted feeds
    case currentHot
    case siteRecommend
    case eventHistory
    /// Discover tab (FragmentCenter) destinations, including every XML chip.
    case webArticle(url: String)
    /// Discover content pages that are web-backed on Android as well.
    case webHome
    case webDiscovery
    case fanboxHome
    case pixivComic
    case niceFriendWorks
    case followingNovels
    case vaultSearch(query: String = "", artists: Bool = false)
    case vaultArtist(id: Int64, name: String)
    case vaultChannel(VaultChannel)
    case discoveryRank(DiscoveryRank)
    case artistHub(initialTab: String? = nil, initialTag: String? = nil, initialTool: String? = nil)
    case publishIllust
    case folders
    case folderDetail(Int64)
    case corpusLibrary
    case artlists(mine: Bool)
    case artlistCatalog(ArtlistScope)
    case artlistDetail(Int64)
    case tagConstellation(tag: String? = nil)
    case corpusTagDetail(tag: String)
    case corpusTopicAuthors(tag: String)
    case corpusTopicUpdates(tags: [String])
    case dailyRecommendations
    case artistRank(mode: String)        // "total" 画师榜 / "avg" 画师均分榜
    case viewRank
    case bookmarkRank(aiOnly: Bool)      // 收藏榜 / AI榜
    case yearRank
    case tagRank
    case wallpaperRank
    /// 2026-08-28 新增(与 Android fragment_new_center 同序)
    case seriesRank
    case monthRank
    case novelLengthRank
    case sfwRank                         // 全年龄榜 = bookmarkRank + restrict=sfw
    case trendingArtists
    case ugoiraRank
    case discoveryFeed
    // 聊天室 (shaft-api-v2 chat)
    /// Conversation list — the 聊天室 drawer entry.
    case chatRoomList
    /// Discover's community entry; the native plaza will replace its pending page.
    case plaza
    case plazaFeed(PlazaFeedFilter)
    case plazaPost(Int64)
    case yearInReview
    case myLoginInvite
    case communityInbox
    case communityFollows(CommunityFollowKind)
    case authorArtlists(Int64)
    case workArtlists(Int64)
    /// One thread's message list. `peerUid == nil` is the public 公屏闲聊 room;
    /// non-nil is a 1v1 DM with that pixiv uid.
    case chatThread(peerUid: Int64?, title: String?)

    enum CommentTarget: Hashable, Codable, Sendable {
        case illust(Int64, authorID: Int64? = nil)
        case novel(Int64, authorID: Int64? = nil)

        var authorID: Int64? {
            switch self {
            case .illust(_, let authorID), .novel(_, let authorID): return authorID
            }
        }
    }
}

extension AppRoute {
    @MainActor
    var novelListDestination: AppRoute {
        if case .novelDetail(let id) = self, AppSettingsStore.shared.novelListDirectToReader {
            return .novelReader(id)
        }
        return self
    }
}

/// Strict `pixiv://` deep-link resolver — only the three types upstream
/// `NotificationTargetRouter` handles (illusts/novels/users); anything else
/// returns nil so the caller stays inert instead of guessing. The search box
/// keeps using `PixivLinkParser`, which is intentionally fuzzier.
enum PixivDeepLink {
    static func route(for url: String?) -> AppRoute? {
        guard let url else { return nil }
        let pattern = #"^pixiv://(illusts|novels|users)/(\d+)"#
        guard let regex = try? NSRegularExpression(pattern: pattern, options: [.caseInsensitive]),
              let m = regex.firstMatch(in: url, range: NSRange(url.startIndex..<url.endIndex, in: url)),
              let typeRange = Range(m.range(at: 1), in: url),
              let idRange = Range(m.range(at: 2), in: url),
              let id = Int64(url[idRange]) else { return nil }
        switch url[typeRange].lowercased() {
        case "illusts": return .illustDetail(id)
        case "novels": return .novelDetail(id)
        case "users": return .userProfile(id)
        default: return nil
        }
    }
}
