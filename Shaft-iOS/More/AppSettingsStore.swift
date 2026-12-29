import Foundation
import Observation

/// Backing state for the Settings page — a 1:1 port of Pixiv-Shaft's
/// `Settings.java` fields (classic branch). Every key keeps the upstream
/// SharedPreferences field name with an `st_` prefix where possible.
@MainActor
@Observable
final class AppSettingsStore {
    static let shared = AppSettingsStore()

    @ObservationIgnored private let defaults = UserDefaults.standard
    @ObservationIgnored private var reloading = true

    // MARK: Network (网络)
    var directConnect = false { didSet { save(directConnect, "st_directConnect") } }
    var useSecureDns = true { didSet { save(useSecureDns, "st_useSecureDns") } }
    /// Image CDN route. The raw value is kept in the same order as Android's
    /// `ImageHostManager.Mode`: Pixiv, pixiv.cat, pixiv.re, pixiv.nl, custom.
    var imageHostMode = 0 { didSet { save(imageHostMode, "st_imageHostMode") } }
    /// Full custom image proxy URL prefix, without a trailing slash.
    var customImageHost = "" { didSet { save(customImageHost, "st_customImageHost") } }
    var showLargeThumbnailImage = false { didSet { save(showLargeThumbnailImage, "st_showLargeThumbnailImage") } }
    var showOriginalPreviewImage = false { didSet { save(showOriginalPreviewImage, "st_showOriginalPreviewImage") } }

    // MARK: General (常规)
    var saveViewHistory = true { didSet { save(saveViewHistory, "st_saveViewHistory") } }
    var autoRefreshHomeFeed = true { didSet { save(autoRefreshHomeFeed, "st_autoRefreshHomeFeed") } }
    var cloudHistorySync = true { didSet { save(cloudHistorySync, "st_cloudHistorySync") } }
    var deleteStarIllust = false { didSet { save(deleteStarIllust, "st_deleteStarIllust") } }
    var filterAuthorBookmarked = false { didSet { save(filterAuthorBookmarked, "st_filterAuthorBookmarked") } }
    var filterRankBookmarked = true { didSet { save(filterRankBookmarked, "st_filterRankBookmarked") } }
    var filterInvalidBookmarks = false { didSet { save(filterInvalidBookmarks, "st_filterInvalidBookmarks") } }
    var deleteAIIllust = false { didSet { save(deleteAIIllust, "st_deleteAIIllust") } }
    var translateTargetLanguage = "" { didSet { save(translateTargetLanguage, "st_translateTargetLanguage") } }
    var aiBlockExemptAuthorIds: [Int64] = [] { didSet { save(aiBlockExemptAuthorIds, "st_aiBlockExemptAuthorIds") } }
    var aiBlockExemptDisabledIds: Set<Int64> = [] { didSet { save(aiBlockExemptDisabledIds.sorted(), "st_aiBlockExemptDisabledIds") } }
    var toastDownloadResult = true { didSet { save(toastDownloadResult, "st_toastDownloadResult") } }
    /// 0 = 无限制, 1…9 = 500/1000/2000/5000/7500/10000/20000/50000/100000 人收藏
    var searchFilterIndex = 0 { didSet { save(searchFilterIndex, "st_searchFilter") } }
    /// V3 exact order: popular preview / newest / oldest / popularity / male / female.
    var searchSortIndex = 3 {
        didSet {
            save(searchSortIndex, "st_searchDefaultSortType")
            if SearchDefaults.values.indices.contains(searchSortIndex) {
                SearchDefaults.save(sort: SearchDefaults.values[searchSortIndex])
            }
        }
    }
    /// Permutations of 推荐/发现/动态 — string_343…348
    var bottomBarOrder = 0 { didSet { save(bottomBarOrder, "st_bottomBarOrder") } }
    /// Hide bottom tab bar titles, icon-only (#1491, `e6a92aed4`).
    var bottomBarHideLabels = false { didSet { save(bottomBarHideLabels, "st_bottomBarHideLabels") } }
    var filterComment = false { didSet { save(filterComment, "st_filterComment") } }
    var novelFilterMinTextLength = 0 { didSet { save(novelFilterMinTextLength, "st_novelFilterMinTextLength") } }
    var novelFilterMaxTextLength = 0 { didSet { save(novelFilterMaxTextLength, "st_novelFilterMaxTextLength") } }
    var novelFilterMaxTagNameLength = 0 { didSet { save(novelFilterMaxTagNameLength, "st_novelFilterMaxTagNameLength") } }
    var novelListDirectToReader = false { didSet { save(novelListDirectToReader, "st_novelListDirectToReader") } }
    var novelLimits: NovelLimits {
        NovelLimits(minimumLength: novelFilterMinTextLength, maximumLength: novelFilterMaxTextLength,
                    maximumTagLength: novelFilterMaxTagNameLength)
    }

    // MARK: Interface (界面)
    var showFollowedAuthorBadge = false { didSet { save(showFollowedAuthorBadge, "st_showFollowedAuthorBadge") } }
    var mainViewR18 = false { didSet { save(mainViewR18, "st_mainViewR18") } }
    /// 0 上次关闭位置 / 1 推荐 / 2 发现 / 3 动态 / 4 R — upstream default TUIJIAN
    var navigationInitPosition = 1 { didSet { save(navigationInitPosition, "st_navigationInitPosition") } }
    var useFragmentIllust = true { didSet { save(useFragmentIllust, "st_useFragmentIllust") } }
    var useArtworkV3 = false { didSet { save(useArtworkV3, "st_useArtworkV3") } }
    var artworkV3FabDownloadOnLeft = true { didSet { save(artworkV3FabDownloadOnLeft, "st_artworkV3FabDownloadOnLeft") } }
    /// Upstream `Settings.artworkV3FabPosition` (#1090) — 悬浮「下载 + 收藏」胶囊水平位置。
    /// 0 居中（默认）/ 1 靠左 / 2 靠右；靠边时收藏心固定在外侧，顺序设置只在居中时生效。
    var artworkV3FabPosition = 0 { didSet { save(artworkV3FabPosition, "st_artworkV3FabPosition") } }
    static let fabPositionCenter = 0, fabPositionLeft = 1, fabPositionRight = 2
    /// 越界值回落到居中（upstream `getArtworkV3FabPosition`）。
    var resolvedFabPosition: Int {
        (Self.fabPositionCenter...Self.fabPositionRight).contains(artworkV3FabPosition)
            ? artworkV3FabPosition : Self.fabPositionCenter
    }
    var artworkV3ShowCommentJumpFab = false { didSet { save(artworkV3ShowCommentJumpFab, "st_artworkV3ShowCommentJumpFab") } }
    /// Upstream `Settings.artworkV3AutoExpandMultiPage` (#1090) — V3 详情页多图作品
    /// 进页即展开全部页，默认关闭。
    var artworkV3AutoExpandMultiPage = false { didSet { save(artworkV3AutoExpandMultiPage, "st_artworkV3AutoExpandMultiPage") } }
    /// Upstream `Settings.isDetailPanelCollapsedByDefault` (#1044) — seeds the
    /// V3 detail page's collapsible "artwork details" panel.
    var detailPanelCollapsedByDefault = false { didSet { save(detailPanelCollapsedByDefault, "st_detailPanelCollapsedByDefault") } }
    /// 0 跟随系统 / 1 浅色 / 2 深色
    var usesSnowWhite = false { didSet { save(usesSnowWhite, "st_usesSnowWhite") } }
    var themeType = 0 { didSet { save(themeType, "st_themeType") } }
    /// Upstream `Settings.drawerCustomization` (#1482) — incremental JSON for pinned quick tiles, section order, and hidden entries.
    var drawerCustomization = "" { didSet { save(drawerCustomization, "st_drawerCustomization") } }
    /// Upstream `Settings.detailPageTransformerType` — 0 MELT / 1 PRISM / 2 RIPPLE / 3 PAGE_CURL / 4 LUMA_BLOOM / 5 NONE.
    var detailPageTransformerType = 0 { didSet { save(detailPageTransformerType, "st_detailPageTransformerType") } }
    var useStaggeredLayout = true { didSet { save(useStaggeredLayout, "st_useStaggeredLayout") } }
    var illustListLayout = 0 { didSet { save(illustListLayout, "st_illustListLayout") } }
    var showIllustCardBookmarkButton = true { didSet { save(showIllustCardBookmarkButton, "st_showIllustCardBookmarkButton") } }
    var hapticControlsEnable = true { didSet { save(hapticControlsEnable, "st_hapticControlsEnable") } }
    var hapticGesturesEnable = true { didSet { save(hapticGesturesEnable, "st_hapticGesturesEnable") } }
    var hapticContentSettledEnable = true { didSet { save(hapticContentSettledEnable, "st_hapticContentSettledEnable") } }
    var hapticOutcomesEnable = true { didSet { save(hapticOutcomesEnable, "st_hapticOutcomesEnable") } }
    var scrollEdgeHapticEnable = true { didSet { save(scrollEdgeHapticEnable, "st_scrollEdgeHapticEnable") } }
    var tabletDetailSwapSides = false { didSet { save(tabletDetailSwapSides, "st_tabletDetailSwapSides") } }
    var imageReadTimeoutSeconds = 0 { didSet { save(imageReadTimeoutSeconds, "st_imageReadTimeoutSeconds") } }
    var imageLoadRetryOnStall = false { didSet { save(imageLoadRetryOnStall, "st_imageLoadRetryOnStall") } }
    var mutedDownloadToasts: Set<String> = [] { didSet { save(Array(mutedDownloadToasts).sorted(), "st_mutedDownloadToasts") } }

    // MARK: Download (下载)
    /// 0 Pictures / 1 Downloads / 2 SAF
    var storageChoice = 0 { didSet { save(storageChoice, "st_storageChoice") } }
    /// 0 跳过 / 1 覆盖 / 2 重命名
    var overwritePolicy = 0 { didSet { save(overwritePolicy, "st_overwritePolicy") } }
    /// 0 每次询问 / 1 TXT / 2 Markdown / 3 EPUB / 4 PDF
    var defaultNovelFormatIndex = 0 { didSet { save(defaultNovelFormatIndex, "st_defaultNovelExportFormat") } }
    /// 0 原图 / 1 大图 / 2 中图 / 3 小图
    var defaultImageResolutionIndex = 0 { didSet { save(defaultImageResolutionIndex, "st_defaultImageResolution") } }
    var pageIndexFrom1 = false { didSet { save(pageIndexFrom1, "st_pageIndexFrom1") } }
    var illustLongPressDownload = false { didSet { save(illustLongPressDownload, "st_illustLongPressDownload") } }
    /// 0 无限制 / 1 仅 Wi-Fi / 2 不自动下载
    var downloadLimitType = 0 { didSet {
        save(downloadLimitType, "st_downloadLimitType")
        if !reloading { DownloadManager.shared.preferencesChanged() }
    } }
    var maxConcurrentDownloads = 1 { didSet {
        save(maxConcurrentDownloads, "st_maxConcurrentDownloads")
        if !reloading { DownloadManager.shared.preferencesChanged() }
    } }

    // MARK: Personalization (个性化)
    var privateStar = false { didSet { save(privateStar, "st_privateStar") } }
    var privateFollow = false { didSet { save(privateFollow, "st_privateFollow") } }
    var showNovelCardTags = true { didSet { save(showNovelCardTags, "st_showNovelCardTags") } }
    var collapseNovelCardTags = true { didSet { save(collapseNovelCardTags, "st_collapseNovelCardTags") } }
    var hideStarButtonAtMyCollection = false { didSet { save(hideStarButtonAtMyCollection, "st_hideStarButtonAtMyCollection") } }
    /// 收藏库本地镜像（upstream `Settings.bookmarkMirrorEnabled`，默认开）。关掉是立即生效的：
    /// 引擎每次 tick 都现读这个开关（正在飞的那一页会跑完，之后不再发新请求）。
    var bookmarkMirrorEnabled = true { didSet { save(bookmarkMirrorEnabled, "st_bookmarkMirrorEnabled") } }
    /// 收藏按钮振动反馈（upstream `Settings.likeHapticEnable`，默认开，与开关引入前的行为一致）。
    var likeHapticEnable = true { didSet { save(likeHapticEnable, "st_likeHapticEnable") } }
    var starWithTagSelectAll = false { didSet { save(starWithTagSelectAll, "st_starWithTagSelectAll") } }
    var keepStatusBarWhenViewImage = false { didSet { save(keepStatusBarWhenViewImage, "st_keepStatusBarWhenViewImage") } }
    var immersiveWhenViewImage = false { didSet { save(immersiveWhenViewImage, "st_immersiveWhenViewImage") } }
    var autoPlayUgoira = true { didSet { save(autoPlayUgoira, "st_autoPlayUgoira") } }
    var ugoiraPlayButtonPosition = 0 { didSet { save(ugoiraPlayButtonPosition, "st_ugoiraPlayButtonPosition") } }
    var synonymDictEnabled = false { didSet { save(synonymDictEnabled, "st_synonymDictEnabled") } }
    /// Index into `Self.transformerNames` — upstream default 5 (CubeOut, "3D盒子")
    var transformerIndex = 5 { didSet { save(transformerIndex, "st_transformerType") } }
    var showRelatedWhenStar = true { didSet { save(showRelatedWhenStar, "st_showRelatedWhenStar") } }
    var autoPostLikeWhenDownload = false { didSet { save(autoPostLikeWhenDownload, "st_autoPostLikeWhenDownload") } }
    var autoFollowAfterStar = false { didSet { save(autoFollowAfterStar, "st_autoFollowAfterStar") } }
    var autoDownloadAfterStar = false { didSet { save(autoDownloadAfterStar, "st_autoDownloadAfterStar") } }
    var illustDetailKeepScreenOn = false { didSet { save(illustDetailKeepScreenOn, "st_illustDetailKeepScreenOn") } }
    var useCustomDoubleTapZoom = false { didSet { save(useCustomDoubleTapZoom, "st_useCustomDoubleTapZoom") } }
    var customZoomAddScale = 1.8 { didSet { save(customZoomAddScale, "st_customZoomAddScale") } }
    var useThreeLevelZoom = false { didSet { save(useThreeLevelZoom, "st_useThreeLevelZoo") } }
    var useCustomLongPressReset = false { didSet { save(useCustomLongPressReset, "st_useCustomLongPressReset") } }
    var isFirebaseEnable = true { didSet { save(isFirebaseEnable, "st_isFirebaseEnable") } }

    // MARK: Experimental (试验性)
    var showChatRoomPushBanner = false { didSet { save(showChatRoomPushBanner, "st_showChatRoomPushBanner") } }

    /// Upstream `PageTransformerHelper` derives these from the transformer
    /// class names — they are shown untranslated on Android too.
    static let transformerNames = [
        "Default", "Accordion", "BackgroundToForeground", "ForegroundToBackground",
        "CubeIn", "CubeOut", "DepthPage", "FlipHorizontal", "FlipVertical",
        "RotateDown", "RotateUp", "ScaleInOut", "ZoomOutSlide", "ZoomIn",
        "ZoomOut", "Stack", "Tablet", "Drawer",
    ]

    @ObservationIgnored private var didFinishInit = false

    private init() {
        reload()
        didFinishInit = true
    }

    /// Rehydrate the observed singleton after restoring a backup.
    func reload() {
        reloading = true
        defer { reloading = false }
        directConnect = bool("st_directConnect", false)
        useSecureDns = bool("st_useSecureDns", true)
        imageHostMode = int("st_imageHostMode", 0)
        customImageHost = string("st_customImageHost", "")
        showLargeThumbnailImage = bool("st_showLargeThumbnailImage", false)
        showOriginalPreviewImage = bool("st_showOriginalPreviewImage", false)
        saveViewHistory = bool("st_saveViewHistory", true)
        autoRefreshHomeFeed = bool("st_autoRefreshHomeFeed", true)
        cloudHistorySync = bool("st_cloudHistorySync", true)
        deleteStarIllust = bool("st_deleteStarIllust", false)
        filterAuthorBookmarked = bool("st_filterAuthorBookmarked", false)
        filterRankBookmarked = bool("st_filterRankBookmarked", true)
        filterInvalidBookmarks = bool("st_filterInvalidBookmarks", false)
        deleteAIIllust = bool("st_deleteAIIllust", false)
        aiBlockExemptAuthorIds = AIExemptAuthors.normalized(defaults.array(forKey: "st_aiBlockExemptAuthorIds") as? [Int64] ?? [])
        aiBlockExemptDisabledIds = Set(defaults.array(forKey: "st_aiBlockExemptDisabledIds") as? [Int64] ?? []).intersection(aiBlockExemptAuthorIds)
        toastDownloadResult = bool("st_toastDownloadResult", true)
        searchFilterIndex = int("st_searchFilter", 0)
        searchSortIndex = SearchDefaults.index(of: SearchDefaults.sort)
        bottomBarOrder = int("st_bottomBarOrder", 0)
        bottomBarHideLabels = bool("st_bottomBarHideLabels", false)
        filterComment = bool("st_filterComment", false)
        let restoredLimits = NovelLimits(minimumLength: int("st_novelFilterMinTextLength", 0),
                                         maximumLength: int("st_novelFilterMaxTextLength", 0),
                                         maximumTagLength: int("st_novelFilterMaxTagNameLength", 0))
        novelFilterMinTextLength = restoredLimits.minimumLength
        novelFilterMaxTextLength = restoredLimits.maximumLength
        novelFilterMaxTagNameLength = restoredLimits.maximumTagLength
        // The backup exporter reads UserDefaults directly. Repair invalid input
        // here so re-exporting does not forward an integer Android cannot read.
        for (key, normalized) in [
            ("st_novelFilterMinTextLength", restoredLimits.minimumLength),
            ("st_novelFilterMaxTextLength", restoredLimits.maximumLength),
            ("st_novelFilterMaxTagNameLength", restoredLimits.maximumTagLength),
        ] where int(key, 0) != normalized {
            defaults.set(normalized, forKey: key)
        }
        novelListDirectToReader = bool("st_novelListDirectToReader", false)
        showFollowedAuthorBadge = bool("st_showFollowedAuthorBadge", false)
        mainViewR18 = bool("st_mainViewR18", false)
        navigationInitPosition = int("st_navigationInitPosition", 1)
        useFragmentIllust = bool("st_useFragmentIllust", true)
        useArtworkV3 = bool("st_useArtworkV3", false)
        artworkV3FabDownloadOnLeft = bool("st_artworkV3FabDownloadOnLeft", true)
        artworkV3FabPosition = int("st_artworkV3FabPosition", 0)
        artworkV3ShowCommentJumpFab = bool("st_artworkV3ShowCommentJumpFab", false)
        artworkV3AutoExpandMultiPage = bool("st_artworkV3AutoExpandMultiPage", false)
        detailPanelCollapsedByDefault = bool("st_detailPanelCollapsedByDefault", false)
        usesSnowWhite = bool("st_usesSnowWhite", false)
        themeType = int("st_themeType", 0)
        drawerCustomization = string("st_drawerCustomization", "")
        detailPageTransformerType = int("st_detailPageTransformerType", 0)
        if didFinishInit {
            DrawerMenuStore.shared.reload()
        }
        useStaggeredLayout = bool("st_useStaggeredLayout", true)
        illustListLayout = int("st_illustListLayout", 0)
        showIllustCardBookmarkButton = bool("st_showIllustCardBookmarkButton", true)
        hapticControlsEnable = bool("st_hapticControlsEnable", true)
        hapticGesturesEnable = bool("st_hapticGesturesEnable", true)
        hapticContentSettledEnable = bool("st_hapticContentSettledEnable", true)
        hapticOutcomesEnable = bool("st_hapticOutcomesEnable", true)
        scrollEdgeHapticEnable = bool("st_scrollEdgeHapticEnable", true)
        tabletDetailSwapSides = bool("st_tabletDetailSwapSides", false)
        imageReadTimeoutSeconds = int("st_imageReadTimeoutSeconds", 0)
        imageLoadRetryOnStall = bool("st_imageLoadRetryOnStall", false)
        mutedDownloadToasts = Set(defaults.stringArray(forKey: "st_mutedDownloadToasts") ?? [])
        if !bool("st_downloadToastsMigrated", false) {
            mutedDownloadToasts = DownloadNoticeKind.migratedMuted(mutedDownloadToasts, legacyEnabled: bool("st_toastDownloadResult", true), migrated: false)
            defaults.set(true, forKey: "st_downloadToastsMigrated")
        }
        storageChoice = int("st_storageChoice", 0)
        overwritePolicy = int("st_overwritePolicy", 0)
        defaultNovelFormatIndex = int("st_defaultNovelExportFormat", 0)
        defaultImageResolutionIndex = int("st_defaultImageResolution", 0)
        pageIndexFrom1 = bool("st_pageIndexFrom1", false)
        illustLongPressDownload = bool("st_illustLongPressDownload", false)
        downloadLimitType = int("st_downloadLimitType", 0)
        maxConcurrentDownloads = int("st_maxConcurrentDownloads", 1)
        privateStar = bool("st_privateStar", false)
        privateFollow = bool("st_privateFollow", false)
        showNovelCardTags = bool("st_showNovelCardTags", true)
        collapseNovelCardTags = bool("st_collapseNovelCardTags", true)
        hideStarButtonAtMyCollection = bool("st_hideStarButtonAtMyCollection", false)
        bookmarkMirrorEnabled = bool("st_bookmarkMirrorEnabled", true)
        likeHapticEnable = bool("st_likeHapticEnable", true)
        starWithTagSelectAll = bool("st_starWithTagSelectAll", false)
        keepStatusBarWhenViewImage = bool("st_keepStatusBarWhenViewImage", false)
        immersiveWhenViewImage = bool("st_immersiveWhenViewImage", false)
        autoPlayUgoira = bool("st_autoPlayUgoira", true)
        ugoiraPlayButtonPosition = int("st_ugoiraPlayButtonPosition", 0) == 1 ? 1 : 0
        synonymDictEnabled = bool("st_synonymDictEnabled", false)
        transformerIndex = int("st_transformerType", 5)
        showRelatedWhenStar = bool("st_showRelatedWhenStar", true)
        autoPostLikeWhenDownload = bool("st_autoPostLikeWhenDownload", false)
        autoFollowAfterStar = bool("st_autoFollowAfterStar", false)
        autoDownloadAfterStar = bool("st_autoDownloadAfterStar", false)
        illustDetailKeepScreenOn = bool("st_illustDetailKeepScreenOn", false)
        useCustomDoubleTapZoom = bool("st_useCustomDoubleTapZoom", false)
        customZoomAddScale = double("st_customZoomAddScale", 1.8)
        useThreeLevelZoom = bool("st_useThreeLevelZoo", false)
        useCustomLongPressReset = bool("st_useCustomLongPressReset", false)
        isFirebaseEnable = bool("st_isFirebaseEnable", true)
        showChatRoomPushBanner = bool("st_showChatRoomPushBanner", false)
        translateTargetLanguage = normalizedTranslationTarget(string("st_translateTargetLanguage", "")) ?? ""
    }

    private func bool(_ key: String, _ fallback: Bool) -> Bool {
        defaults.object(forKey: key) == nil ? fallback : defaults.bool(forKey: key)
    }

    private func int(_ key: String, _ fallback: Int) -> Int {
        defaults.object(forKey: key) == nil ? fallback : defaults.integer(forKey: key)
    }

    private func double(_ key: String, _ fallback: Double) -> Double {
        defaults.object(forKey: key) == nil ? fallback : defaults.double(forKey: key)
    }

    private func string(_ key: String, _ fallback: String) -> String {
        defaults.string(forKey: key) ?? fallback
    }

    private func save(_ value: Any, _ key: String) {
        defaults.set(value, forKey: key)
        guard !reloading else { return }
        switch key {
        case "st_aiBlockExemptAuthorIds", "st_aiBlockExemptDisabledIds":
            CloudSyncManager.shared.notifyLocalChange(.mutes)
        case "st_deleteAIIllust", "st_novelFilterMinTextLength", "st_novelFilterMaxTextLength",
             "st_novelFilterMaxTagNameLength", "st_translateTargetLanguage", "st_showIllustCardBookmarkButton":
            CloudSyncManager.shared.notifyLocalChange(.preferences)
        default:
            break
        }
    }
}
