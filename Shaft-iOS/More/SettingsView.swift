import SwiftUI

// MARK: - Two-level settings catalog

/// The ten categories and order used by Pixiv-Shaft's redesigned
/// `FragmentSettingsHub` / `SettingsCatalog`.
private enum SettingsCategory: String, CaseIterable, Identifiable, Hashable {
    case account, network, appearance, browsing, viewing
    case bookmarks, download, ai, data, experimental

    var id: String { rawValue }

    var titleKey: LocalizedKey {
        switch self {
        case .account:      return .stSectionAccount
        case .network:      return .settingsNetwork
        case .appearance:   return .stSectionUI
        case .browsing:     return .settingsCatBrowsing
        case .viewing:      return .settingsCatViewing
        case .bookmarks:    return .settingsCatBookmarks
        case .download:     return .downloadsTitle
        case .ai:           return .settingsCatAI
        case .data:         return .settingsCatData
        case .experimental: return .stSectionExperimental
        }
    }

    var icon: String {
        switch self {
        case .account:      return "settings-person"
        case .network:      return "settings-globe"
        case .appearance:   return "settings-palette"
        case .browsing:     return "settings-search"
        case .viewing:      return "settings-photo"
        case .bookmarks:    return "settings-heart"
        case .download:     return "settings-download"
        case .ai:           return "settings-sparkle"
        case .data:         return "settings-backup"
        case .experimental: return "settings-science"
        }
    }
}

private struct SettingsCatalogEntry: Identifiable {
    let id: String
    let category: SettingsCategory
    let title: LocalizedKey
    var customTitle: ((String) -> String)? = nil
    var description: LocalizedKey? = nil
    var keywords = ""

    func resolvedTitle(tag: String, localized: (LocalizedKey) -> String) -> String {
        customTitle?(tag) ?? localized(title)
    }
}

/// Search index kept separate from the view hierarchy, matching Android's
/// catalog: the hub preview, search ordering and category destinations all
/// derive from this one ordered list.
private enum SettingsCatalog {
    static let entries: [SettingsCatalogEntry] = [
        // Account
        .init(id: "accountManage", category: .account, title: .stAccountManage, keywords: "account switch 多账号 切换账号"),
        .init(id: "qrLoginOtherDevice", category: .account, title: .qrLoginSettingsEntry, description: .qrLoginSettingsDesc, keywords: "扫码登录 扫一扫 二维码 pin 码 跨端 登录其他设备 scan qr login pin code"),
        .init(id: "editAccount", category: .account, title: .stEditAccount, keywords: "email password 邮箱 密码"),
        .init(id: "emailBackup", category: .account, title: .stEmailBackup, keywords: "email backup restore 邮箱 备份 恢复"),
        .init(id: "editProfile", category: .account, title: .stEditProfile, keywords: "profile avatar 资料 头像 昵称"),
        .init(id: "workspace", category: .account, title: .stWorkspace, keywords: "workspace 作业环境 电脑 手绘板"),
        .init(id: "r18Setting", category: .account, title: .stR18Setting, keywords: "adult r18 r18g 成人 限制级"),
        .init(id: "premium", category: .account, title: .stPremiumSetting, keywords: "premium member 会员 订阅"),
        .init(id: "appLock", category: .account, title: .appLockTitle, description: .appLockDesc, keywords: "lock biometric faceid touchid 锁 生物识别 隐私"),
        .init(id: "appLockTimeout", category: .account, title: .appLockTimeoutTitle, description: .appLockTimeoutDesc, keywords: "lock timeout 锁 超时"),
        .init(id: "logout", category: .account, title: .actionLogOut, keywords: "logout sign out 退出 登出"),

        // Network
        .init(id: "directConnect", category: .network, title: .stDirectConnect, description: .stSeePixEz, keywords: "direct proxy vpn 直连 代理 梯子"),
        .init(id: "secureDNS", category: .network, title: .stSecureDns, description: .stSecureDnsHint, keywords: "dns doh cloudflare 域名 解析"),
        .init(id: "imageHost", category: .network, title: .stImageHost, keywords: "image host proxy domain 图片 图床 代理 域名"),
        .init(id: "largeThumbnail", category: .network, title: .stLargeThumbnail, description: .stOriginalHint, keywords: "thumbnail image quality 缩略图 大图 画质"),
        .init(id: "originalPreview", category: .network, title: .stShowOriginalPreview, description: .stOriginalHint, keywords: "original detail image 原图 高清 详情"),

        .init(id: "readTimeout", category: .network, title: .settingReadTimeoutTitle, keywords: "stall timeout retry 断流 超时 重试"),
        .init(id: "imageStallRetry", category: .network, title: .settingReadTimeoutStallRetry, keywords: "image retry 图片 重试"),
        // Appearance
        .init(id: "themeMode", category: .appearance, title: .stThemeMode, keywords: "theme dark light system 主题 深色 浅色"),
        .init(id: "themeColor", category: .appearance, title: .stThemeColor, keywords: "accent palette color 主题色 配色"),
        .init(id: "tagLegibility", category: .appearance, title: .tagLegibilityBoost, keywords: "亮暗度 标签原文 正文 标签 辨识度 明暗 亮度 对比度 可读性 清晰 胶囊 增强 无障碍 白天 黑暗 brightness lightness contrast readability tag text"),
        .init(id: "language", category: .appearance, title: .settingsLanguage, keywords: "language 中文 english 日本語 한국어 语言"),
        .init(id: "startPage", category: .appearance, title: .stNavInitPosition, keywords: "start home initial 启动页 默认页 首页"),
        .init(id: "tabOrder", category: .appearance, title: .stBottomBarOrder, keywords: "bottom bar tab order 底部 导航 顺序"),
        .init(id: "bottomBarHideLabels", category: .appearance, title: .stBottomBarOrder, customTitle: { Module7Copy(tag: $0)("bottom_bar_hide_labels") }, keywords: "底栏 底部导航 导航栏 文字 文本 标签 名称 标题 隐藏 隐藏文字 隐藏底栏文字 仅图标 纯图标 图标 bottom bar navigation label labels text name hide icon only"),
        .init(id: "drawerCustomize", category: .appearance, title: .drawerMine, customTitle: { DrawerCopy(tag: $0)("drawer_customize_title") }, keywords: "drawer sidebar customize pin hide reorder 侧边栏 抽屉 自定义 固定 隐藏 排序"),
        .init(id: "homeR18", category: .appearance, title: .stMainViewR18, keywords: "home r18 首页"),
        .init(id: "columns", category: .appearance, title: .stLineCount, keywords: "columns grid 列数 网格 瀑布流"),
        .init(id: "layoutMode", category: .appearance, title: .illustListLayout, keywords: "layout staggered linear 布局 瀑布流 列表"),
        .init(id: "cardBookmarkButton", category: .appearance, title: .showIllustCardBookmarkButtonSetting, keywords: "heart bookmark 卡片 收藏 爱心"),
        .init(id: "tabletDetailSwapSides", category: .appearance, title: .tabletDetailSwapSides, keywords: "iPad tablet artwork right left 平板 详情 左右 互换"),
        .init(id: "novelTags", category: .appearance, title: .stShowNovelTags, keywords: "novel tags 小说 标签 卡片"),
        .init(id: "widgetRefresh", category: .appearance, title: .stWidgetRefreshInterval, keywords: "widget refresh interval 小组件 刷新 间隔"),

        // Browsing & search
        .init(id: "autoRefreshHome", category: .browsing, title: .stAutoRefreshHome, description: .stAutoRefreshHomeHint, keywords: "home recommendation refresh launch 首页 推荐 自动刷新 启动"),
        .init(id: "saveHistory", category: .browsing, title: .stSaveViewHistory, keywords: "history 浏览历史 足迹"),
        .init(id: "cloudHistory", category: .browsing, title: .stCloudHistorySync, keywords: "cloud history sync 云同步 历史"),
        .init(id: "clearCloudHistory", category: .browsing, title: .stClearCloudHistory, keywords: "clear delete cloud history 清除 云端 历史"),
        .init(id: "filterComments", category: .browsing, title: .stFilterComment, keywords: "spam comments 垃圾 评论 广告"),
        .init(id: "filterR18", category: .browsing, title: .stR18DefaultFilter, description: .stR18DefaultFilterHint, keywords: "r18 safe filter 成人 屏蔽"),
        .init(id: "aiExemptAuthors", category: .browsing, title: .aiBlockExemptAuthors, keywords: "AI exempt authors whitelist 豁免 作者 白名单"),
        .init(id: "hideAI", category: .browsing, title: .stDeleteAIIllust, keywords: "ai aigc filter 屏蔽 生成"),
        .init(id: "rankBookmarked", category: .browsing, title: .stFilterRankBookmarked, keywords: "ranking bookmark 排行榜 已收藏"),
        .init(id: "novelMinLength", category: .browsing, title: .stNovelMinLength, description: .stNovelMinLengthHint, keywords: "novel minimum length filter 小说 最小 字数 过滤"),
        .init(id: "novelMaxLength", category: .browsing, title: .stNovelMaxLength, description: .stNovelMaxLengthHint, keywords: "novel maximum length filter 小说 最大 字数 过滤"),
        .init(id: "novelMaxTagLength", category: .browsing, title: .stNovelMaxTagLength, description: .stNovelMaxTagLengthHint, keywords: "novel tag maximum length filter 小说 标签 长度 过滤"),
        .init(id: "searchFilter", category: .browsing, title: .stSearchFilter, keywords: "search bookmarks filter 搜索 收藏量 筛选"),
        .init(id: "searchSort", category: .browsing, title: .stSearchSort, keywords: "search sort popular date 搜索 排序 热门 时间"),
        .init(id: "searchExitConfirm", category: .browsing, title: .stSearchExitConfirm, description: .stSearchExitConfirmHint, keywords: "search exit back confirm 搜索 退出 返回 确认"),
        .init(id: "scrollEdgeHaptic", category: .browsing, title: .settingsScrollEdgeHaptic, description: .settingsScrollEdgeHapticDesc, keywords: "scroll edge haptic 滚动 边缘 振动"),
        .init(id: "searchBookmarked", category: .browsing, title: .stDeleteStarFeed, keywords: "following feed bookmarked hide 动态 已收藏 过滤 去重"),
        .init(id: "synonymEnable", category: .browsing, title: .stSynonymEnable, keywords: "synonym dictionary 同义词 词典 别名"),
        .init(id: "synonymDictionary", category: .browsing, title: .stSynonymDict, keywords: "synonym dictionary import export 同义词 词典 管理"),

        // Viewer & details
        .init(id: "detailV3", category: .viewing, title: .stIllustDetailV3, keywords: "v3 immersive detail 新版 沉浸 详情"),
        .init(id: "fabPosition", category: .viewing, title: .artworkV3FabPositionTitle, description: .artworkV3FabPositionDesc, keywords: "悬浮按钮 胶囊 位置 靠左 靠右 居中 单手 fab position left right"),
        .init(id: "fabOrder", category: .viewing, title: .stFabOrder, keywords: "fab download bookmark order 按钮 下载 收藏 顺序"),
        .init(id: "autoExpand", category: .viewing, title: .artworkV3AutoExpandTitle, description: .artworkV3AutoExpandDesc, keywords: "多图 多P 多页 自动展开 展开剩余 第一页 多张 expand multi page"),
        .init(id: "novelDirectReader", category: .viewing, title: .stNovelDirectReader, description: .stNovelDirectReaderHint, keywords: "novel direct reader detail 小说 直接 阅读器 详情"),
        .init(id: "detailPageTransform", category: .viewing, title: .stTransformMode, customTitle: { DetailTransitionCopy(tag: $0)("detail_page_transform_title") }, keywords: "detail shader metal melt prism ripple page curl luma bloom 详情页 翻页 动画 液态 棱镜 涟漪 卷页 胶片"),
        .init(id: "transition", category: .viewing, title: .stTransformMode, keywords: "page transition animation 翻页 动画 过渡"),
        .init(id: "ugoiraRife", category: .viewing, title: .stUgoiraRife, description: .stUgoiraRifeHint, keywords: "ugoira rife ai frame interpolation 动图 插帧 补帧"),
        .init(id: "ugoiraAutoPlay", category: .viewing, title: .stUgoiraAutoPlay, keywords: "ugoira autoplay animated 动图 自动播放"),
        .init(id: "ugoiraPlayPosition", category: .viewing, title: .settingsUgoiraPlayPosition, keywords: "ugoira play position 动图 播放 按钮 位置"),
        .init(id: "statusBar", category: .viewing, title: .stKeepStatusBar, keywords: "status bar fullscreen 状态栏 全屏 沉浸"),
        .init(id: "immersiveImage", category: .viewing, title: .settingsImmersiveImage, keywords: "immersive fullscreen 沉浸 全屏 大图 看图"),
        .init(id: "keepScreenOn", category: .viewing, title: .stKeepScreenOn, keywords: "screen awake 常亮 息屏"),
        .init(id: "customZoom", category: .viewing, title: .stCustomDoubleTapZoom, keywords: "double tap zoom 双击 放大 缩放"),
        .init(id: "zoomScale", category: .viewing, title: .stZoomScale, description: .stZoomScaleHint, keywords: "zoom scale 倍率 缩放 增量"),
        .init(id: "threeZoom", category: .viewing, title: .stThreeLevelZoom, description: .stThreeLevelZoomHint, keywords: "three level zoom 三级 缩放"),
        .init(id: "longPressReset", category: .viewing, title: .stLongPressReset, description: .stLongPressResetHint, keywords: "long press reset zoom 长按 复位 缩放"),

        // Bookmarks & actions
        .init(id: "privateBookmark", category: .bookmarks, title: .stPrivateStar, keywords: "private bookmark 私密 收藏 非公开"),
        .init(id: "privateFollow", category: .bookmarks, title: .stPrivateFollow, keywords: "private follow 私密 关注 悄悄关注"),
        .init(id: "hideBookmarkButton", category: .bookmarks, title: .stHideStarButton, keywords: "hide bookmark button 隐藏 收藏 按钮"),
        .init(id: "likeHaptic", category: .bookmarks, title: .settingsLikeHaptic, description: .settingsLikeHapticDesc, keywords: "振动 震动 触感反馈 震动反馈 收藏振动 收藏震动 关掉振动 haptic vibration"),
        .init(id: "invalidBookmarks", category: .bookmarks, title: .stFilterInvalidBookmarks, keywords: "invalid deleted bookmark 失效 无效 收藏"),
        .init(id: "bookmarkMirror", category: .bookmarks, title: .settingsBookmarkMirror, keywords: "bookmark mirror library local offline 收藏库 镜像 本地 筛选"),
        .init(id: "selectAllTags", category: .bookmarks, title: .stSelectAllTags, keywords: "select all tags 全选 标签 收藏"),
        .init(id: "relatedAfterBookmark", category: .bookmarks, title: .stShowRelatedWhenStar, keywords: "related recommendation 相关 推荐 收藏"),
        .init(id: "followAfterBookmark", category: .bookmarks, title: .stAutoFollowAfterStar, keywords: "auto follow bookmark 自动关注 收藏"),
        .init(id: "downloadAfterBookmark", category: .bookmarks, title: .stAutoDownloadAfterStar, keywords: "auto download bookmark 自动下载 收藏"),
        .init(id: "bookmarkAfterDownload", category: .bookmarks, title: .stAutoLikeWhenDownload, keywords: "auto bookmark download 自动收藏 下载"),

        // Download
        .init(id: "storage", category: .download, title: .stStorageChoice, keywords: "storage folder pictures downloads 存储 保存 目录"),
        .init(id: "filename", category: .download, title: .stCustomFileName, description: .stTapToSet, keywords: "filename path template 文件名 路径 模板"),
        .init(id: "overwrite", category: .download, title: .stOverwritePolicy, keywords: "duplicate overwrite rename 同名 覆盖 重命名"),
        .init(id: "pageIndex", category: .download, title: .stPageIndex, keywords: "page index p0 p1 页码 序号"),
        .init(id: "imageResolution", category: .download, title: .stImageResolution, keywords: "resolution original image 清晰度 原图 画质"),
        .init(id: "writeExif", category: .download, title: .stWriteExif, description: .stWriteExifHint, keywords: "exif xmp jpeg tag metadata 图片 标签 元数据"),
        .init(id: "novelFormat", category: .download, title: .stNovelFormat, keywords: "novel txt markdown epub pdf 小说 格式 导出"),
        .init(id: "novelHeader", category: .download, title: .stNovelHeader, description: .stNovelHeaderDesc, keywords: "novel metadata header 小说 信息头 作者"),
        .init(id: "downloadLimit", category: .download, title: .stDownloadLimitType, keywords: "wifi cellular network limit 流量 网络 限制"),
        .init(id: "concurrency", category: .download, title: .stMaxConcurrent, keywords: "concurrent parallel download 并发 同时 下载"),
        .init(id: "longPressDownload", category: .download, title: .stLongPressDownload, keywords: "long press download 长按 下载"),
        .init(id: "downloadNotice", category: .download, title: .downloadToastEntryTitle, keywords: "download complete notice 下载 完成 提示"),
        .init(id: "silentDownload", category: .download, title: .stSilentDownload, description: .stSilentDownloadHint, keywords: "silent download photo date gallery 静默 下载 相册 日期"),
        .init(id: "aria2", category: .download, title: .stAria2Title, description: .stAria2Desc, keywords: "aria2 rpc nas remote 远程 下载"),

        // AI
        .init(id: "upscale", category: .ai, title: .stUpscaleModel, keywords: "upscale waifu2x esrgan 超分 放大 修复"),
        .init(id: "removeBackground", category: .ai, title: .stRembgModel, keywords: "remove background rembg 抠图 去背景"),
        .init(id: "rifeModel", category: .ai, title: .stRifeModel, keywords: "rife model frame interpolation 插帧 模型"),
        .init(id: "bubbleDetector", category: .ai, title: .stBubbleModel, keywords: "bubble detector manga 气泡 检测 漫画"),
        .init(id: "ocr", category: .ai, title: .stOcrModel, keywords: "ocr text recognition 文字 识别 漫画"),
        .init(id: "aiTranslate", category: .ai, title: .stAITranslate, description: .stAITranslateHint, keywords: "openai translation api comment manga AI 翻译 评论 漫画"),
        .init(id: "translateTargetLanguage", category: .ai, title: .translateTargetLanguageTitle, keywords: "target translation language 翻译 目标 语言"),

        // Data
        .init(id: "cloudSyncV2", category: .data, title: .cloudSyncTitle, description: .cloudSyncEntryDesc, keywords: "cloud sync android ios 跨端 云同步 增量 屏蔽 置顶 稍后再看 阅读进度"),
        .init(id: "webdav", category: .data, title: .webdavSettingsTitle, description: .webdavSettingsEntryDesc, keywords: "webdav 坚果云 nextcloud pcloud NAS backup 备份 同步 自动备份"),
        .init(id: "deviceTransfer", category: .data, title: .deviceTransfer, keywords: "device transfer migration QR Android iOS 换机 迁移 扫码"),
        .init(id: "backup", category: .data, title: .stBackup, keywords: "backup export 备份 导出"),
        .init(id: "restore", category: .data, title: .stRestore, keywords: "restore import 恢复 还原 导入"),
        .init(id: "cloudUpload", category: .data, title: .stMoonUpload, keywords: "cloud upload sync 云端 上传 同步"),
        .init(id: "cloudSync", category: .data, title: .stMoonSync, keywords: "cloud download sync 云端 下载 同步"),
        .init(id: "imageCache", category: .data, title: .stClearImageCache, keywords: "image cache storage 图片 缓存 清理"),
        .init(id: "gifCache", category: .data, title: .stClearGifCache, keywords: "gif ugoira cache 动图 缓存 清理"),
        .init(id: "bulkCache", category: .data, title: .stClearBulkData, keywords: "bulk download cache 批量 下载 缓存"),

        // Experimental
        .init(id: "chatBanner", category: .experimental, title: .stChatRoomPushBanner, keywords: "chat push banner 聊天 消息 横幅"),
        .init(id: "analytics", category: .experimental, title: .stFirebase, keywords: "firebase analytics telemetry privacy 分析 统计 隐私"),
    ]

    static func entries(in category: SettingsCategory) -> [SettingsCatalogEntry] {
        entries.filter { $0.category == category }
    }

    static func search(
        _ query: String,
        tag: String,
        localized: (LocalizedKey) -> String
    ) -> [SettingsCatalogEntry] {
        let tokens = query.split(whereSeparator: { $0.isWhitespace }).map(String.init)
        guard !tokens.isEmpty else { return [] }
        return entries.enumerated().compactMap { index, entry -> (SettingsCatalogEntry, Int, Int)? in
            let title = entry.resolvedTitle(tag: tag, localized: localized)
            let description = entry.description.map(localized) ?? ""
            let category = localized(entry.category.titleKey)
            let haystack = "\(title) \(description) \(category) \(entry.keywords)"
            guard tokens.allSatisfy({ haystack.localizedCaseInsensitiveContains($0) }) else { return nil }
            let rank: Int
            if tokens.allSatisfy({ title.localizedCaseInsensitiveContains($0) }) {
                rank = 0
            } else if tokens.allSatisfy({
                title.localizedCaseInsensitiveContains($0) || description.localizedCaseInsensitiveContains($0)
            }) {
                rank = 1
            } else {
                rank = 2
            }
            return (entry, rank, index)
        }
        .sorted { lhs, rhs in lhs.1 == rhs.1 ? lhs.2 < rhs.2 : lhs.1 < rhs.1 }
        .prefix(30)
        .map(\.0)
    }
}

// MARK: - Settings hub

/// Port of Android's redesigned settings hub: ten category cards, item
/// previews and full-catalog search. Search results open the right category,
/// scroll to the matched row and briefly tint it.
struct SettingsView: View {
    let auth: AuthViewModel
    @Environment(OnboardingStore.self) private var l10n
    @State private var query = ""

    var body: some View {
        // Cache the search once per render. Referencing a computed result from
        // every row would otherwise rescan/localize all 92 entries repeatedly.
        let trimmedQuery = query.trimmingCharacters(in: .whitespacesAndNewlines)
        let searchResults: [SettingsCatalogEntry] = trimmedQuery.isEmpty
            ? []
            : SettingsCatalog.search(trimmedQuery, tag: l10n.activeTag) { l10n.t($0) }

        ScrollView {
            VStack(spacing: 12) {
                SettingsSearchField(text: $query, placeholder: l10n.t(.settingsSearchHint))

                if trimmedQuery.isEmpty {
                    VStack(spacing: 2) {
                        ForEach(Array(SettingsCategory.allCases.enumerated()), id: \.element) { index, category in
                            NavigationLink {
                                SettingsCategoryView(category: category, auth: auth)
                            } label: {
                                SettingsCategoryRow(icon: category.icon, title: l10n.t(category.titleKey),
                                                    subtitle: subtitle(for: category))
                            }
                            .buttonStyle(.plain)
                            .settingsSegment(index, of: SettingsCategory.allCases.count)
                            .accessibilityIdentifier("settings-category-\(category.rawValue)")
                        }
                    }
                } else if searchResults.isEmpty {
                    Text(l10n.t(.settingsSearchEmpty))
                        .font(.subheadline)
                        .foregroundStyle(Theme.v3Text2)
                        .frame(maxWidth: .infinity)
                        .padding(.top, 20)
                } else {
                    VStack(spacing: 2) {
                        ForEach(Array(searchResults.enumerated()), id: \.element.id) { index, entry in
                            NavigationLink {
                                SettingsCategoryView(category: entry.category, auth: auth, highlightID: entry.id)
                            } label: {
                                SettingsSearchResultRow(
                                    title: entry.resolvedTitle(tag: l10n.activeTag) { l10n.t($0) },
                                    path: searchPath(for: entry)
                                )
                            }
                            .buttonStyle(.plain)
                            .settingsSegment(index, of: searchResults.count)
                            .accessibilityIdentifier("settings-result-\(entry.id)")
                        }
                    }
                }
            }
            .frame(maxWidth: 688)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollIndicators(.hidden)
        .background(Theme.v3Bg)
        .accessibilityIdentifier("settings-hub")
        .settingsToolbar(l10n.t(.settingsTitle))
    }

    private func subtitle(for category: SettingsCategory) -> String {
        let separator = ["zh", "ja"].contains { l10n.activeTag.hasPrefix($0) } ? "、" : ", "
        return SettingsCatalog.entries(in: category)
            .prefix(4)
            .map { $0.resolvedTitle(tag: l10n.activeTag) { l10n.t($0) } }
            .joined(separator: separator)
    }

    private func searchPath(for entry: SettingsCatalogEntry) -> String {
        var path = l10n.t(entry.category.titleKey)
        if let description = entry.description {
            path += " · \(l10n.t(description))"
        }
        return path
    }
}

private struct SettingsSearchField: View {
    @Binding var text: String
    let placeholder: String
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        HStack(spacing: 10) {
            Image("settings-search").renderingMode(.template).resizable()
                .frame(width: 20, height: 20)
                .foregroundStyle(Theme.v3Text2)
                .accessibilityHidden(true)
            TextField(placeholder, text: $text, prompt: Text(placeholder).foregroundStyle(Theme.v3Text2))
                .font(.system(.subheadline))
                .foregroundStyle(Theme.v3Text1)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.search)
                .accessibilityIdentifier("settings-search")
            if !text.isEmpty {
                Button { text = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Theme.v3Text2)
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel(l10n.t(.actionClear))
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .frame(minHeight: 46)
        .background(Theme.v3CardFill, in: .capsule)
    }
}

private struct SettingsCategoryRow: View {
    let icon: String
    let title: String
    let subtitle: String

    @Environment(\.colorScheme) private var colorScheme
    @ScaledMetric(relativeTo: .body) private var titleSize = 16.0
    @ScaledMetric(relativeTo: .footnote) private var subtitleSize = 13.0

    var body: some View {
        HStack(spacing: 15) {
            Image(icon).renderingMode(.template).resizable()
                .frame(width: 22, height: 22)
                .foregroundStyle(Theme.brand)
                .frame(width: 42, height: 42)
                .background(Theme.brand.opacity(colorScheme == .dark ? 0.16 : 0.14), in: .circle)
                .accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: titleSize)).foregroundStyle(Theme.v3Text1)
                Text(subtitle).font(.system(size: subtitleSize)).foregroundStyle(Theme.v3Text2).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            settingsChevron
        }
        .padding(.leading, 14)
        .padding(.trailing, 18)
        .padding(.vertical, 13)
        .frame(minHeight: 72)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

private struct SettingsSearchResultRow: View {
    let title: String
    let path: String

    @ScaledMetric(relativeTo: .subheadline) private var titleSize = 15.0
    @ScaledMetric(relativeTo: .footnote) private var pathSize = 12.5

    var body: some View {
        HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.system(size: titleSize)).foregroundStyle(Theme.v3Text1)
                Text(path).font(.system(size: pathSize)).foregroundStyle(Theme.v3Text2).lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            settingsChevron
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(minHeight: 60)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

@MainActor
private var settingsChevron: some View {
    Image("settings-chevron").renderingMode(.template).resizable()
        .frame(width: 24, height: 24)
        .foregroundStyle(Theme.v3Text3)
        .flipsForRightToLeftLayoutDirection(true)
        .accessibilityHidden(true)
}

private struct SettingsToolbar: ViewModifier {
    let title: String

    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var l10n
    @ScaledMetric(relativeTo: .headline) private var titleSize = 18.0

    func body(content: Content) -> some View {
        content
            .navigationTitle(title)
            .toolbar(.hidden, for: .navigationBar)
            .background(SwipeBackEnabler())
            .safeAreaInset(edge: .top, spacing: 0) {
                Text(title)
                    .font(.system(size: titleSize))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 56)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, minHeight: 56)
                    .accessibilityAddTraits(.isHeader)
                    .background(alignment: .leading) {
                        Button { dismiss() } label: {
                            Image(systemName: "arrow.left")
                                .font(.system(size: 22))
                                .foregroundStyle(.white)
                                .flipsForRightToLeftLayoutDirection(true)
                                .frame(width: 56, height: 56)
                                .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(l10n.t(.chatActionBack))
                        .accessibilityIdentifier("settings-back")
                    }
                    .background(Theme.brand.ignoresSafeArea(edges: .top))
            }
    }
}

extension View {
    func settingsToolbar(_ title: String) -> some View { modifier(SettingsToolbar(title: title)) }
}

private extension View {
    func settingsSegment(_ index: Int, of count: Int, highlighted: Bool = false) -> some View {
        let top: CGFloat = index == 0 ? 20 : 5
        let bottom: CGFloat = index == count - 1 ? 20 : 5
        let shape = UnevenRoundedRectangle(topLeadingRadius: top, bottomLeadingRadius: bottom,
                                           bottomTrailingRadius: bottom, topTrailingRadius: top)
        return background {
            shape.fill(Theme.v3CardFill)
                .overlay { shape.fill(Theme.brand.opacity(highlighted ? 0.20 : 0)) }
                .overlay { shape.strokeBorder(Theme.v3CardHairline, lineWidth: 0.5) }
        }
    }
}

// MARK: - Category pages

private struct SettingsCategoryView: View {
    let category: SettingsCategory
    let auth: AuthViewModel
    let requestedHighlightID: String?

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.openURL) private var openURL
    @Environment(\.pushRoute) private var pushRoute
    @State private var st = AppSettingsStore.shared
    @State private var mute = MuteStore.shared
    @State private var entitlements = RankEntitlements.shared
    @State private var showLogoutDialog = false
    @State private var showNotAvailable = false
    @State private var showImageHostPicker = false
    @State private var showTagLegibility = false
    @State private var showHaptics = false
    @State private var tagLegibility = TagLegibility.shared
    @State private var showCustomImageHost = false
    @State private var showImageHostEmpty = false
    @State private var showImageHostRestart = false
    @State private var customImageHostDraft = ""
    @State private var highlightID: String?
    @State private var showIllustLayoutPicker = false
    @State private var showDetailTransitionPicker = false
    @State private var showConcurrencyPicker = false
    @State private var showDownloadNotices = false
    @State private var showAIExemptAuthors = false
    @State private var settingsToast: String?
    @State private var appLock = AppLockController.shared
    @State private var novelFilter: NovelFilter?
    @State private var novelFilterDraft = ""

    private static let r18SettingURL = URL(string: "https://www.pixiv.net/settings/viewing")!
    private static let premiumSettingURL = URL(string: "https://www.pixiv.net/premium.php#premium-payment")!
    private static let pixEzURL = URL(string: "https://github.com/Notsfsssf/Pix-EzViewer")!

    init(category: SettingsCategory, auth: AuthViewModel, highlightID: String? = nil) {
        self.category = category
        self.auth = auth
        self.requestedHighlightID = highlightID
    }

    var body: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(spacing: 16) {
                    ForEach(sections: categoryContent) { section in
                        VStack(spacing: 2) {
                            ForEach(Array(section.content.enumerated()), id: \.element.id) { index, row in
                                let id = row.containerValues.settingsRowID
                                row
                                    .padding(.horizontal, 16)
                                    .padding(.vertical, 6)
                                    .frame(maxWidth: .infinity, minHeight: 56, alignment: .leading)
                                    .settingsSegment(index, of: section.content.count,
                                                     highlighted: id != nil && id == highlightID)
                                    .id(id.map(SettingsScrollTarget.setting) ?? .row(row.id))
                            }
                        }
                    }
                }
                .frame(maxWidth: 688)
                .padding(.horizontal, 16)
                .padding(.top, 12)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity)
            }
                .foregroundStyle(Theme.v3Text1)
                .tint(Theme.brand)
                .scrollIndicators(.hidden)
                .scrollEdgeFeedback()
                .background(Theme.v3Bg)
                .task(id: requestedHighlightID) {
                    highlightID = nil
                    guard let id = requestedHighlightID, isInitiallyVisible(id) else { return }
                    // Wait for Form/List to materialize and measure its rows. The
                    // structured task is cancelled if the user backs out first.
                    try? await Task.sleep(for: .milliseconds(220))
                    guard !Task.isCancelled else { return }
                    highlightID = id
                    withAnimation(.easeInOut(duration: 0.35)) {
                        proxy.scrollTo(SettingsScrollTarget.setting(id), anchor: .center)
                    }
                    try? await Task.sleep(for: .seconds(1.4))
                    guard !Task.isCancelled else { return }
                    withAnimation(.easeOut(duration: 0.35)) { highlightID = nil }
                }
        }
        .accessibilityIdentifier("settings-page-\(category.rawValue)")
        .settingsToolbar(l10n.t(category.titleKey))
        .sheet(isPresented: $showIllustLayoutPicker) { IllustListLayoutPicker() }
        .sheet(isPresented: $showDetailTransitionPicker) { DetailTransitionPickerSheet() }
        .sheet(isPresented: $showConcurrencyPicker) {
            DownloadConcurrencyPickerSheet(
                configuredConcurrency: $st.maxConcurrentDownloads,
                currentTier: entitlements.effectiveTier(),
                onUpgradeRequested: { pushRoute(.searchUsage) },
                onChanged: { chosen in
                    let msg = Module7Copy(tag: l10n.activeTag).format("setting_max_concurrent_downloads_changed", chosen)
                    flashToast(msg)
                }
            )
        }
        .sheet(isPresented: $showAIExemptAuthors) { AIExemptAuthorsView() }
        .overlay(alignment: .bottom) {
            if let settingsToast {
                Text(settingsToast)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 9)
                    .background(.black.opacity(0.82), in: .capsule)
                    .padding(.bottom, 24)
                    .transition(.opacity)
                    .allowsHitTesting(false)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: settingsToast)
        .task(id: category == .download) {
            if category == .download {
                await entitlements.refresh(plazaCurrentUID())
            }
        }
        .sheet(isPresented: $showDownloadNotices) { DownloadNoticeSettingsView() }
        .alert(novelFilter.map { l10n.t($0.title) } ?? "", isPresented: Binding(
            get: { novelFilter != nil }, set: { if !$0 { novelFilter = nil } }
        ), presenting: novelFilter) { filter in
            TextField(l10n.t(.settingsNovelFilterInput), text: $novelFilterDraft)
                .keyboardType(.numberPad)
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(l10n.t(.stSure)) { st[keyPath: filter.preference] = novelFilterValue }
                .disabled(!validNovelFilter(filter, value: novelFilterValue))
        } message: { filter in
            Text(l10n.t(validNovelFilter(filter, value: novelFilterValue)
                        ? .settingsNovelFilterInput : .settingsNovelFilterInvalid))
        }
        .sheet(isPresented: $showHaptics) { HapticSettingsSheet() }
        .sheet(isPresented: $showTagLegibility) {
            TagLegibilitySheet().presentationDetents([.medium, .large])
        }
        .confirmationDialog(l10n.t(.stLogoutConfirmTitle), isPresented: $showLogoutDialog, titleVisibility: .visible) {
            // iOS currently has one keychain-backed account, so both upstream
            // choices converge on clearing that account and returning to login.
            Button(l10n.t(.stDeleteAccountInfo), role: .destructive) { auth.logout() }
            Button(l10n.t(.actionLogOut), role: .destructive) { auth.logout() }
            Button(l10n.t(.actionCancel), role: .cancel) {}
        }
        .alert(l10n.t(.stNotAvailable), isPresented: $showNotAvailable) {
            Button(l10n.t(.stSure), role: .cancel) {}
        }
        .confirmationDialog(l10n.t(.stImageHost), isPresented: $showImageHostPicker,
                            titleVisibility: .visible) {
            ForEach(ImageHostMode.allCases, id: \.rawValue) { mode in
                Button(imageHostOptionTitle(mode)) {
                    if mode == .custom {
                        customImageHostDraft = st.customImageHost
                        showCustomImageHost = true
                    } else {
                        applyImageHostMode(mode)
                    }
                }
            }
            Button(l10n.t(.actionCancel), role: .cancel) {}
        } message: {
            let copy = PlazaCopy(tag: l10n.activeTag)
            Text(copy.format("image_host_recommendation", copy.text("image_host_pixiv_official")))
        }
        .alert(l10n.t(.stImageHostCustom), isPresented: $showCustomImageHost) {
            TextField(l10n.t(.stImageHostCustomHint), text: $customImageHostDraft)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .keyboardType(.URL)
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(l10n.t(.stSure)) { applyCustomImageHost() }
        } message: {
            Text(l10n.t(.stImageHostCustomHint))
        }
        .alert(l10n.t(.stImageHostCustom), isPresented: $showImageHostEmpty) {
            Button(l10n.t(.stSure), role: .cancel) {}
        } message: {
            Text(l10n.t(.stImageHostCustomEmpty))
        }
        .alert(l10n.t(.stImageHost), isPresented: $showImageHostRestart) {
            Button(l10n.t(.stSure), role: .cancel) {}
        } message: {
            Text(l10n.t(.stImageHostRestartHint))
        }
    }

    /// Mirrors Android `maybeHighlight`: a search result whose row is hidden
    /// by a parent switch opens the category normally and is not highlighted.
    /// Consuming this decision once also prevents a later toggle/scroll from
    /// replaying the flash.
    private func isInitiallyVisible(_ id: String) -> Bool {
        switch id {
        case "secureDNS": return st.directConnect
        case "aiExemptAuthors": return st.deleteAIIllust
        case "appLockTimeout": return appLock.enabled
        case "ugoiraPlayPosition": return !st.autoPlayUgoira
        case "synonymDictionary": return st.synonymDictEnabled
        case "fabPosition", "autoExpand": return st.useArtworkV3
        case "fabOrder": return st.useArtworkV3 && st.resolvedFabPosition == AppSettingsStore.fabPositionCenter
        case "zoomScale", "threeZoom", "longPressReset": return st.useCustomDoubleTapZoom
        default: return true
        }
    }

    @ViewBuilder
    private var categoryContent: some View {
        switch category {
        case .account: accountContent
        case .network: networkContent
        case .appearance: appearanceContent
        case .browsing: browsingContent
        case .viewing: viewingContent
        case .bookmarks: bookmarksContent
        case .download: downloadContent
        case .ai: aiContent
        case .data: dataContent
        case .experimental: experimentalContent
        }
    }

    @ViewBuilder private var accountContent: some View {
        Section {
            NavigationLink(value: AppRoute.accountManagement) {
                HStack {
                    Text(l10n.t(.stAccountManage))
                        .frame(maxWidth: .infinity, alignment: .leading)
                    settingsChevron
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .settingRow("accountManage")
            destinationRow(l10n.t(.qrLoginSettingsEntry), route: .qrLoginScan, hint: l10n.t(.qrLoginSettingsDesc)).settingRow("qrLoginOtherDevice")
            destinationRow(l10n.t(.stEditAccount), route: .editAccount).settingRow("editAccount")
            destinationRow(l10n.t(.stEmailBackup), route: .emailAccountBackup).settingRow("emailBackup")
            destinationRow(l10n.t(.stEditProfile), route: .editPixivProfile).settingRow("editProfile")
            destinationRow(l10n.t(.stWorkspace), route: .editPixivWorkspace).settingRow("workspace")
            actionRow(l10n.t(.stR18Setting)) { openURL(Self.r18SettingURL) }.settingRow("r18Setting")
            actionRow(l10n.t(.stPremiumSetting)) { openURL(Self.premiumSettingURL) }.settingRow("premium")
        }
        Section {
            Toggle(isOn: Binding(get: { appLock.enabled }, set: { value in
                Task { await appLock.setEnabled(value, reason: l10n.t(.applockEnablePromptSubtitle)) }
            })) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l10n.t(.appLockTitle))
                    Text(l10n.t(.appLockDesc)).font(.caption).foregroundStyle(Theme.v3Text2)
                }
            }.disabled(appLock.authenticating).settingRow("appLock")
            if appLock.enabled {
                pickerRow(l10n.t(.appLockTimeoutTitle),
                          selection: Binding(get: { appLock.timeout }, set: { appLock.timeout = $0 }),
                          choices: AppLockTimeout.allCases.map { ($0, l10n.t($0.label)) })
                    .settingRow("appLockTimeout")
            }
            if let error = appLock.errorMessage { Text(error).font(.caption).foregroundStyle(Theme.v3Text2) }
        }
        Section {
            actionRow(l10n.t(.actionLogOut)) { showLogoutDialog = true }.settingRow("logout")
        }
    }

    @ViewBuilder private var networkContent: some View {
        Section {
            Toggle(isOn: Binding(get: { st.directConnect }, set: { value in
                if st.directConnect != value { st.directConnect = value; st.imageReadTimeoutSeconds = 0 }
            })) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(l10n.t(.stDirectConnect))
                    Button { openURL(Self.pixEzURL) } label: {
                        Text(l10n.t(.stSeePixEz)).font(.caption).foregroundStyle(Theme.brand)
                    }
                    .buttonStyle(.plain)
                }
            }
            .settingRow("directConnect")
            if st.directConnect {
                hintToggle(l10n.t(.stSecureDns), l10n.t(.stSecureDnsHint), isOn: $st.useSecureDns)
                    .settingRow("secureDNS")
                if st.useSecureDns {
                    NavigationLink {
                        SecureDNSView()
                    } label: {
                        Text(PlazaCopy(tag: l10n.activeTag).text("manage_secure_dns_title"))
                    }
                }
                NavigationLink {
                    PreferredCloudflareEdgeView()
                } label: {
                    Text(PlazaCopy(tag: l10n.activeTag).text("cf_preferred_edge_title"))
                }
            }
            actionRow(l10n.t(.stImageHost), value: imageHostSummary) { showImageHostPicker = true }
                .settingRow("imageHost")
        }
        Section {
            let maximum = st.directConnect ? 30 : 10
            pickerRow(l10n.t(.settingReadTimeoutTitle), hint: l10n.t(.settingReadTimeoutDialogHint),
                      selection: Binding(get: {
                          (1..<maximum).contains(st.imageReadTimeoutSeconds) ? st.imageReadTimeoutSeconds : 0
                      }, set: { st.imageReadTimeoutSeconds = $0 }),
                      options: [String(format: l10n.t(.settingReadTimeoutDefaultValue), maximum)]
                          + (1..<maximum).map { String(format: l10n.t(.settingReadTimeoutSeconds), $0) })
                .settingRow("readTimeout")
            Toggle(l10n.t(.settingReadTimeoutStallRetry), isOn: $st.imageLoadRetryOnStall)
                .settingRow("imageStallRetry")
        }
        Section {
            hintToggle(l10n.t(.stLargeThumbnail), l10n.t(.stOriginalHint), isOn: $st.showLargeThumbnailImage)
                .settingRow("largeThumbnail")
            hintToggle(l10n.t(.stShowOriginalPreview), l10n.t(.stOriginalHint), isOn: $st.showOriginalPreviewImage)
                .settingRow("originalPreview")
        }
    }

    @ViewBuilder private var appearanceContent: some View {
        Section {
            pickerRow(l10n.t(.stThemeMode), selection: $st.themeType, options: [
                l10n.t(.stOptThemeSystem), l10n.t(.stOptThemeLight), l10n.t(.stOptThemeDark),
            ]).settingRow("themeMode")
            Picker(l10n.t(.stThemeColor), selection: $st.usesSnowWhite) {
                Text(l10n.t(.stOptFollowSystem)).tag(false)
                Text(PlazaCopy(tag: l10n.activeTag).text("color_snowWhite")).tag(true)
            }.settingRow("themeColor")
            let copy = PlazaCopy(tag: l10n.activeTag)
            hintToggle(copy.text("show_followed_author_badge_setting"), copy.text("show_followed_author_badge_desc"),
                       isOn: $st.showFollowedAuthorBadge)
            let haptic = VaultCopy(tag: l10n.activeTag)
            let enabled = [st.hapticControlsEnable, st.hapticGesturesEnable, st.hapticContentSettledEnable,
                           st.hapticOutcomesEnable, st.scrollEdgeHapticEnable, st.likeHapticEnable].filter { $0 }.count
            actionRow(haptic("setting_haptic_feedback"), hint: haptic("setting_haptic_feedback_desc"),
                      value: enabled == 0 ? haptic("setting_haptic_feedback_summary_off") : "\(enabled) / 6") {
                showHaptics = true
            }.settingRow("haptics")
            // 标签原文亮暗度：白天 / 黑暗各一条，右侧同时显示两条（白天「压暗」、黑暗「提亮」）
            actionRow(l10n.t(.tagLegibilityBoost), value: String(format: "%@ · %@",
                TagLegibilitySheet.label(dark: false, value: tagLegibility.light, l10n: l10n),
                TagLegibilitySheet.label(dark: true, value: tagLegibility.dark, l10n: l10n))) { showTagLegibility = true }
                .settingRow("tagLegibility")
            pickerRow(l10n.t(.settingsLanguage), selection: Binding(
                get: { l10n.chosenTag ?? "system" },
                set: { tag in
                    if tag == "system" { l10n.chosenTag = nil }
                    else { l10n.apply(tag: tag) }
                }
            ), choices: [("system", l10n.t(.stOptFollowSystem))] + AppLocales.supportedTags.map {
                ($0, AppLocales.displayName($0))
            })
            .settingRow("language")
        }
        Section {
            pickerRow(l10n.t(.stNavInitPosition), selection: $st.navigationInitPosition, options: navInitOptions)
                .settingRow("startPage")
            pickerRow(l10n.t(.stBottomBarOrder), selection: $st.bottomBarOrder, options: bottomOrderOptions)
                .settingRow("tabOrder")
            let m7Copy = Module7Copy(tag: l10n.activeTag)
            hintToggle(m7Copy("bottom_bar_hide_labels"), m7Copy("bottom_bar_hide_labels_desc"), isOn: $st.bottomBarHideLabels)
                .settingRow("bottomBarHideLabels")
            let drawerCopy = DrawerCopy(tag: l10n.activeTag)
            NavigationLink(value: AppRoute.drawerCustomize) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(drawerCopy("drawer_customize_title"))
                    Text(drawerCopy("drawer_customize_desc"))
                        .font(.caption)
                        .foregroundStyle(Theme.v3Text2)
                }
            }
            .settingRow("drawerCustomize")
            Toggle(l10n.t(.stMainViewR18), isOn: $st.mainViewR18).settingRow("homeR18")
        }
        Section {
            pickerRow(l10n.t(.stLineCount), selection: Binding(
                get: { mute.waterfallColumns }, set: { mute.setWaterfallColumns($0) }
            ), choices: (1...4).map { ($0, l10n.t(.stOptColumnsFmt, "\($0)")) })
            .settingRow("columns")
            actionRow(l10n.t(.illustListLayout), value: l10n.t(IllustListLayout.current.title)) { showIllustLayoutPicker = true }
            .settingRow("layoutMode")
            Toggle(l10n.t(.showIllustCardBookmarkButtonSetting), isOn: $st.showIllustCardBookmarkButton)
                .settingRow("cardBookmarkButton")
            hintToggle(l10n.t(.tabletDetailSwapSides), l10n.t(.tabletDetailSwapSidesDescription), isOn: $st.tabletDetailSwapSides)
                .settingRow("tabletDetailSwapSides")
            Toggle(l10n.t(.stShowNovelTags), isOn: $st.showNovelCardTags).settingRow("novelTags")
            // Present on Android's category page but intentionally absent from
            // its SettingsCatalog, so it is likewise not searchable here.
            Toggle(l10n.t(.stCollapseNovelTags), isOn: $st.collapseNovelCardTags)
        }
        Section {
            actionRow(l10n.t(.stWidgetRefreshInterval), value: l10n.t(.stNotAvailable)) { showNotAvailable = true }
                .settingRow("widgetRefresh")
        }
    }

    @ViewBuilder private var browsingContent: some View {
        Section {
            NavigationLink(value: AppRoute.historyDeviceAccess) {
                Text(PlazaCopy(tag: l10n.activeTag).text("history_device_access"))
            }
            hintToggle(l10n.t(.stAutoRefreshHome), l10n.t(.stAutoRefreshHomeHint), isOn: $st.autoRefreshHomeFeed)
            .settingRow("autoRefreshHome")
        }
        Section {
            Toggle(l10n.t(.stSaveViewHistory), isOn: $st.saveViewHistory).settingRow("saveHistory")
            Toggle(l10n.t(.stCloudHistorySync), isOn: $st.cloudHistorySync).settingRow("cloudHistory")
            actionRow(l10n.t(.stClearCloudHistory)) { showNotAvailable = true }.settingRow("clearCloudHistory")
        }
        Section {
            Toggle(l10n.t(.stFilterComment), isOn: $st.filterComment).settingRow("filterComments")
            hintToggle(l10n.t(.stR18DefaultFilter), l10n.t(.stR18DefaultFilterHint), isOn: Binding(
                get: { mute.defaultHideR18 }, set: { mute.setHideR18($0) }
            )).settingRow("filterR18")
            Toggle(l10n.t(.stDeleteAIIllust), isOn: $st.deleteAIIllust).settingRow("hideAI")
            if st.deleteAIIllust {
                actionRow(l10n.t(.aiBlockExemptAuthors), value: String(format: l10n.t(.aiBlockExemptCountPartial), st.aiBlockExemptAuthorIds.count,
                    AIExemptAuthors.enabled(ids: st.aiBlockExemptAuthorIds, disabled: st.aiBlockExemptDisabledIds).count)) { showAIExemptAuthors = true }
                    .settingRow("aiExemptAuthors")
            }
            Toggle(l10n.t(.stFilterRankBookmarked), isOn: $st.filterRankBookmarked).settingRow("rankBookmarked")
            Toggle(PlazaCopy(tag: l10n.activeTag).text("filter_bookmarked_user_works"), isOn: $st.filterAuthorBookmarked)
                .settingRow("authorBookmarked")
        }
        Section {
            ForEach(NovelFilter.allCases) { filter in
                let value = st[keyPath: filter.preference]
                actionRow(l10n.t(filter.title), hint: l10n.t(filter.hint),
                          value: value > 0 ? String(format: l10n.t(.settingsNovelFilterChars), value) : l10n.t(.settingsNovelFilterOff)) {
                    novelFilterDraft = value > 0 ? String(value) : filter.suggested
                    novelFilter = filter
                }
                .settingRow(filter.rawValue)
            }
        }
        Section {
            pickerRow(l10n.t(.stSearchFilter), selection: $st.searchFilterIndex, options: searchFilterOptions)
                .settingRow("searchFilter")
            pickerRow(l10n.t(.stSearchSort), selection: $st.searchSortIndex, options: searchSortOptions)
                .settingRow("searchSort")
            actionRow(l10n.t(.stSearchExitConfirm), hint: l10n.t(.stSearchExitConfirmHint), value: l10n.t(.stNotAvailable)) { showNotAvailable = true }
                .settingRow("searchExitConfirm")
            Toggle(l10n.t(.stDeleteStarFeed), isOn: $st.deleteStarIllust).settingRow("searchBookmarked")
            hintToggle(l10n.t(.settingsScrollEdgeHaptic), l10n.t(.settingsScrollEdgeHapticDesc), isOn: $st.scrollEdgeHapticEnable)
                .settingRow("scrollEdgeHaptic")
        }
        Section {
            Toggle(l10n.t(.stSynonymEnable), isOn: $st.synonymDictEnabled).settingRow("synonymEnable")
            if st.synonymDictEnabled {
                subPageRow(l10n.t(.stSynonymDict)).settingRow("synonymDictionary")
            }
        }
    }

    @ViewBuilder private var viewingContent: some View {
        Section {
            Toggle(l10n.t(.stIllustDetailV3), isOn: $st.useArtworkV3).settingRow("detailV3")
            if st.useArtworkV3 {
                // V3详情页 悬浮胶囊位置（issue #1090）：居中 / 靠左 / 靠右
                pickerRow(l10n.t(.artworkV3FabPositionTitle), hint: l10n.t(.artworkV3FabPositionDesc), selection: Binding(
                    get: { st.resolvedFabPosition },
                    set: { st.artworkV3FabPosition = $0 }
                ), options: [
                    l10n.t(.artworkV3FabPositionCenter), l10n.t(.artworkV3FabPositionLeft), l10n.t(.artworkV3FabPositionRight),
                ])
                .settingRow("fabPosition")
                // 胶囊靠边时收藏心固定在外侧，顺序设置不生效，只在居中时露出（#1090）
                if st.resolvedFabPosition == AppSettingsStore.fabPositionCenter {
                    pickerRow(l10n.t(.stFabOrder), selection: Binding(
                        get: { st.artworkV3FabDownloadOnLeft ? 0 : 1 },
                        set: { st.artworkV3FabDownloadOnLeft = $0 == 0 }
                    ), options: [l10n.t(.stOptFabDownloadLeft), l10n.t(.stOptFabBookmarkLeft)])
                    .settingRow("fabOrder")
                }
                Toggle(l10n.t(.stCommentJumpButton), isOn: $st.artworkV3ShowCommentJumpFab)
                    // V3详情页 多图作品自动展开剩余页（issue #1090），默认关闭
                hintToggle(l10n.t(.artworkV3AutoExpandTitle), l10n.t(.artworkV3AutoExpandDesc),
                           isOn: $st.artworkV3AutoExpandMultiPage, hintColor: Theme.v3Text2)
                    .settingRow("autoExpand")
                Toggle(l10n.t(.artworkV3DetailPanelCollapsed), isOn: $st.detailPanelCollapsedByDefault)
                }
            hintToggle(l10n.t(.stNovelDirectReader), l10n.t(.stNovelDirectReaderHint), isOn: $st.novelListDirectToReader)
                .settingRow("novelDirectReader")
            let transitionCopy = DetailTransitionCopy(tag: l10n.activeTag)
            let activeTransition = IllustDetailTransitionStyle.fromId(st.detailPageTransformerType)
            actionRow(transitionCopy("detail_page_transform_title"), value: transitionCopy(activeTransition.titleKey)) {
                showDetailTransitionPicker = true
            }
            .settingRow("detailPageTransform")
            pickerRow(l10n.t(.stTransformMode), selection: $st.transformerIndex, options: AppSettingsStore.transformerNames)
                .settingRow("transition")
            actionRow(l10n.t(.stUgoiraRife), hint: l10n.t(.stUgoiraRifeHint), value: l10n.t(.stNotAvailable)) { showNotAvailable = true }
                .settingRow("ugoiraRife")
            Toggle(l10n.t(.stUgoiraAutoPlay), isOn: $st.autoPlayUgoira).settingRow("ugoiraAutoPlay")
            if !st.autoPlayUgoira {
                pickerRow(l10n.t(.settingsUgoiraPlayPosition), selection: $st.ugoiraPlayButtonPosition,
                          options: [l10n.t(.settingsUgoiraPlayCenter), l10n.t(.settingsUgoiraPlayBottom)])
                    .settingRow("ugoiraPlayPosition")
            }
            Toggle(l10n.t(.stKeepStatusBar), isOn: $st.keepStatusBarWhenViewImage).settingRow("statusBar")
            Toggle(l10n.t(.settingsImmersiveImage), isOn: $st.immersiveWhenViewImage).settingRow("immersiveImage")
            Toggle(l10n.t(.stKeepScreenOn), isOn: $st.illustDetailKeepScreenOn).settingRow("keepScreenOn")
            Toggle(l10n.t(.stCustomDoubleTapZoom), isOn: $st.useCustomDoubleTapZoom).settingRow("customZoom")
        }
        if st.useCustomDoubleTapZoom {
            Section {
                zoomScaleRow.settingRow("zoomScale")
                hintToggle(l10n.t(.stThreeLevelZoom), l10n.t(.stThreeLevelZoomHint), isOn: $st.useThreeLevelZoom)
                    .settingRow("threeZoom")
                hintToggle(l10n.t(.stLongPressReset), l10n.t(.stLongPressResetHint), isOn: $st.useCustomLongPressReset)
                    .settingRow("longPressReset")
            }
        }
    }

    private var bookmarksContent: some View {
        Section {
            Toggle(l10n.t(.stPrivateStar), isOn: $st.privateStar).settingRow("privateBookmark")
            Toggle(l10n.t(.stPrivateFollow), isOn: $st.privateFollow).settingRow("privateFollow")
            Toggle(l10n.t(.stHideStarButton), isOn: $st.hideStarButtonAtMyCollection).settingRow("hideBookmarkButton")
            // 收藏和取消收藏共用的触感反馈开关。
            hintToggle(l10n.t(.settingsLikeHaptic), l10n.t(.settingsLikeHapticDesc), isOn: $st.likeHapticEnable, hintColor: Theme.v3Text2)
                .settingRow("likeHaptic")
            Toggle(l10n.t(.stFilterInvalidBookmarks), isOn: $st.filterInvalidBookmarks).settingRow("invalidBookmarks")
            // 收藏库本地镜像。开回来时主动踢一脚引擎，用户不用等下一个空闲心跳。
            Toggle(l10n.t(.settingsBookmarkMirror), isOn: $st.bookmarkMirrorEnabled)
                .settingRow("bookmarkMirror")
                .onChange(of: st.bookmarkMirrorEnabled) { _, enabled in
                    if enabled { BookmarkMirrorService.shared.kick("settings toggled on") }
                }
            Toggle(l10n.t(.stSelectAllTags), isOn: $st.starWithTagSelectAll).settingRow("selectAllTags")
            Toggle(l10n.t(.stShowRelatedWhenStar), isOn: $st.showRelatedWhenStar).settingRow("relatedAfterBookmark")
            Toggle(l10n.t(.stAutoFollowAfterStar), isOn: $st.autoFollowAfterStar).settingRow("followAfterBookmark")
            Toggle(l10n.t(.stAutoDownloadAfterStar), isOn: $st.autoDownloadAfterStar).settingRow("downloadAfterBookmark")
            Toggle(l10n.t(.stAutoLikeWhenDownload), isOn: $st.autoPostLikeWhenDownload).settingRow("bookmarkAfterDownload")
        }
    }

    @AppStorage("st_autoSnapshotOnBookmark") private var createsAutomaticSnapshots = false
    @AppStorage("st_autoSnapshotLimitMB") private var automaticSnapshotLimit = 200

    @ViewBuilder private var downloadContent: some View {
        Section {
            pickerRow(l10n.t(.stStorageChoice), selection: $st.storageChoice, options: [
                l10n.t(.stOptStoragePictures), l10n.t(.stOptStorageDownloads), l10n.t(.stOptStorageSaf),
            ]).settingRow("storage")
            subPageRow(l10n.t(.stCustomFileName), hint: l10n.t(.stTapToSet)).settingRow("filename")
            pickerRow(l10n.t(.stOverwritePolicy), selection: $st.overwritePolicy, options: [
                l10n.t(.stOptPolicySkip), l10n.t(.stOptPolicyReplace), l10n.t(.stOptPolicyRename),
            ]).settingRow("overwrite")
            pickerRow(l10n.t(.stPageIndex), selection: Binding(
                get: { st.pageIndexFrom1 ? 1 : 0 }, set: { st.pageIndexFrom1 = $0 == 1 }
            ), options: [l10n.t(.stOptPageFrom0), l10n.t(.stOptPageFrom1)])
            .settingRow("pageIndex")
        }
        Section {
            pickerRow(l10n.t(.stImageResolution), selection: $st.defaultImageResolutionIndex, options: [
                l10n.t(.stOptResOriginal), l10n.t(.stOptResLarge), l10n.t(.stOptResMedium), l10n.t(.stOptResSquareMedium),
            ]).settingRow("imageResolution")
            actionRow(l10n.t(.stWriteExif), hint: l10n.t(.stWriteExifHint), value: l10n.t(.stNotAvailable)) { showNotAvailable = true }
                .settingRow("writeExif")
            pickerRow(l10n.t(.stNovelFormat), selection: $st.defaultNovelFormatIndex, options: [
                l10n.t(.stOptAlwaysAsk), l10n.t(.stOptFormatTxt), "Markdown", l10n.t(.stOptFormatEpub), "PDF",
            ]).settingRow("novelFormat")
            subPageRow(l10n.t(.stNovelHeader), hint: l10n.t(.stNovelHeaderDesc)).settingRow("novelHeader")
        }
        Section {
            pickerRow(l10n.t(.stDownloadLimitType), selection: $st.downloadLimitType, options: [
                l10n.t(.stOptNoLimit), l10n.t(.stOptWifiOnly), l10n.t(.stOptNoAutoDownload),
            ]).settingRow("downloadLimit")
            let m7DownloadCopy = Module7Copy(tag: l10n.activeTag)
            actionRow(
                m7DownloadCopy("setting_max_concurrent_downloads"),
                value: DownloadConcurrencyPolicy.formatSummary(
                    configured: st.maxConcurrentDownloads,
                    currentTier: entitlements.effectiveTier(),
                    copy: m7DownloadCopy
                )
            ) {
                showConcurrencyPicker = true
            }
            .settingRow("concurrency")
            Toggle(l10n.t(.stLongPressDownload), isOn: $st.illustLongPressDownload).settingRow("longPressDownload")
            actionRow(l10n.t(.downloadToastEntryTitle), value: String(format: l10n.t(.downloadToastEntrySummary), st.mutedDownloadToasts.count)) {
                showDownloadNotices = true
            }.settingRow("downloadNotice")
            actionRow(l10n.t(.stSilentDownload), hint: l10n.t(.stSilentDownloadHint), value: l10n.t(.stNotAvailable)) { showNotAvailable = true }
                .settingRow("silentDownload")
        }
        Section(l10n.t(.snapshotTitle)) {
            Toggle(l10n.t(.snapshotAuto), isOn: $createsAutomaticSnapshots)
            if createsAutomaticSnapshots {
                Picker(l10n.t(.snapshotAutoQuota), selection: $automaticSnapshotLimit) {
                    ForEach([50, 100, 200, 500, 1000, 2000, 5000], id: \.self) { megabytes in
                        Text(Measurement(value: Double(megabytes), unit: UnitInformationStorage.megabytes)
                            .formatted(.measurement(width: .abbreviated, usage: .asProvided))).tag(megabytes)
                    }
                }
            }
        }
        Section {
            subPageRow(l10n.t(.stAria2Title), hint: l10n.t(.stAria2Desc)).settingRow("aria2")
        }
    }

    private var aiContent: some View {
        Section {
            actionRow(l10n.t(.stUpscaleModel), value: l10n.t(.stNotSet)) { showNotAvailable = true }
                .settingRow("upscale")
            actionRow(l10n.t(.stRembgModel), value: l10n.t(.stNotSet)) { showNotAvailable = true }
                .settingRow("removeBackground")
            actionRow(l10n.t(.stRifeModel), value: l10n.t(.stNotAvailable)) { showNotAvailable = true }
                .settingRow("rifeModel")
            actionRow(l10n.t(.stBubbleModel), value: l10n.t(.stModelNotReadyFmt, "57MB")) { showNotAvailable = true }
                .settingRow("bubbleDetector")
            actionRow(l10n.t(.stOcrModel), value: l10n.t(.stModelNotReadyFmt, "91MB")) { showNotAvailable = true }
                .settingRow("ocr")
            actionRow(l10n.t(.stAITranslate), hint: l10n.t(.stAITranslateHint), value: l10n.t(.stNotAvailable)) { showNotAvailable = true }
                .settingRow("aiTranslate")
            pickerRow(l10n.t(.translateTargetLanguageTitle), selection: Bindable(st).translateTargetLanguage,
                      choices: [("", l10n.t(.translateTargetLanguageFollowApp))] + (AppLocales.supportedTags + ["id"]).map { tag in
                          (translateTargetLang(appTag: tag), tag == "id" ? "Bahasa Indonesia" : AppLocales.displayName(tag))
                      })
            .settingRow("translateTargetLanguage")
        }
    }

    @ViewBuilder private var dataContent: some View {
        Section {
            NavigationLink { CloudSyncSettingsView() } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l10n.t(.cloudSyncTitle))
                    Text(l10n.t(.cloudSyncEntryDesc)).font(.caption).foregroundStyle(Theme.v3Text2)
                }
            }.settingRow("cloudSyncV2")
            destinationRow(l10n.t(.deviceTransfer), route: .deviceTransfer).settingRow("deviceTransfer")
            NavigationLink { LocalBackupSettingsView() } label: { Text(l10n.t(.stBackup)) }.settingRow("backup")
            NavigationLink { LocalBackupSettingsView(startRestoring: true) } label: { Text(l10n.t(.stRestore)) }.settingRow("restore")
            NavigationLink { WebDAVSettingsView() } label: {
                VStack(alignment: .leading, spacing: 4) {
                    Text(l10n.t(.webdavSettingsTitle))
                    Text(l10n.t(.webdavSettingsEntryDesc)).font(.caption).foregroundStyle(Theme.v3Text2)
                }
            }.settingRow("webdav")
            NavigationLink { MoonSettingsView(mode: .upload) } label: { Text(l10n.t(.stMoonUpload)) }.settingRow("cloudUpload")
            NavigationLink { MoonSettingsView(mode: .download) } label: { Text(l10n.t(.stMoonSync)) }.settingRow("cloudSync")
        }
        Section {
            actionRow(l10n.t(.stClearImageCache), value: "0.00MB") { showNotAvailable = true }
                .settingRow("imageCache")
            actionRow(l10n.t(.stClearGifCache), value: "0.00MB") { showNotAvailable = true }
                .settingRow("gifCache")
            actionRow(l10n.t(.stClearBulkData), value: "0.00MB") { showNotAvailable = true }
                .settingRow("bulkCache")
        }
    }

    @ViewBuilder private var experimentalContent: some View {
        Section {
            Toggle(l10n.t(.stChatRoomPushBanner), isOn: $st.showChatRoomPushBanner)
                .settingRow("chatBanner")
        }
        Section {
            Toggle(l10n.t(.stFirebase), isOn: $st.isFirebaseEnable).settingRow("analytics")
        }
        #if DEBUG
        Section {
            let debugCopy = Module7Copy(tag: l10n.activeTag)
            actionRow(debugCopy("debug_web_login_expired_title"), hint: debugCopy("debug_web_login_expired_desc")) {
                let uid = KeychainTokenStore.shared.load()?.user?.id ?? 0
                PixivWebSessionManager.shared.markFailedForTesting(uid: uid)
                flashToast(debugCopy("debug_web_login_expired_toast"))
            }
            .settingRow("debugWebLoginExpired")
        }
        #endif
    }

    private func flashToast(_ message: String) {
        settingsToast = message
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(2))
            if settingsToast == message { settingsToast = nil }
        }
    }

    private var zoomScaleRow: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text(l10n.t(.stZoomScale))
                Spacer()
                Button { st.customZoomAddScale = max(1.1, (st.customZoomAddScale * 10 - 1).rounded() / 10) } label: {
                    Image(systemName: "minus.circle")
                }
                .buttonStyle(.borderless)
                Text(String(format: "%.1f", st.customZoomAddScale))
                    .font(.headline).foregroundStyle(Theme.brand).frame(minWidth: 36)
                Button { st.customZoomAddScale = min(3.0, (st.customZoomAddScale * 10 + 1).rounded() / 10) } label: {
                    Image(systemName: "plus.circle")
                }
                .buttonStyle(.borderless)
            }
            Text(l10n.t(.stZoomScaleHint)).font(.caption).foregroundStyle(Theme.brand)
        }
    }

    private var searchFilterOptions: [String] {
        [l10n.t(.stOptNoLimit)] + ["500", "1000", "2000", "5000", "7500", "10000", "20000", "50000", "100000"]
            .map { l10n.t(.stOptBookmarksOverFmt, $0) }
    }

    private var searchSortOptions: [String] {
        [
            l10n.t(.sortPopularPreview),
            l10n.t(.searchSortDateDesc),
            l10n.t(.searchSortDateAsc),
            l10n.t(.searchSortPopular),
            l10n.t(.sortPopularMale),
            l10n.t(.sortPopularFemale),
        ]
    }

    private var bottomOrderOptions: [String] {
        HomeTab.orders.map { $0.map { l10n.t($0.titleKey) }.joined(separator: " - ") }
    }

    private var navInitOptions: [String] {
        [l10n.t(.stOptNavLastClosed)] + HomeTab.allCases.map { l10n.t($0.titleKey) }
    }

    private func pickerRow(_ title: String, hint: String? = nil, selection: Binding<Int>, options: [String]) -> some View {
        pickerRow(title, hint: hint, selection: selection, choices: options.enumerated().map { ($0.offset, $0.element) })
    }

    private func pickerRow<Value: Hashable>(
        _ title: String, hint: String? = nil, selection: Binding<Value>, choices: [(value: Value, label: String)]
    ) -> some View {
        let label = choices.first { $0.value == selection.wrappedValue }?.label
        return Menu {
            ForEach(choices, id: \.value) { choice in
                Button { selection.wrappedValue = choice.value } label: {
                    if choice.value == selection.wrappedValue {
                        Label(choice.label, systemImage: "checkmark")
                    } else {
                        Text(choice.label)
                    }
                }
            }
        } label: {
            rowLabel(title, hint: hint, value: label)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(label ?? "")
    }

    private func hintToggle(
        _ title: String,
        _ hint: String,
        isOn: Binding<Bool>,
        hintColor: Color = Theme.v3Text2
    ) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                Text(hint).font(.footnote).foregroundStyle(hintColor)
            }
        }
    }

    private func subPageRow(_ title: String, hint: String? = nil) -> some View {
        destinationRow(title, route: .settingsSub(title: title), hint: hint)
    }

    private func destinationRow(_ title: String, route: AppRoute, hint: String? = nil) -> some View {
        NavigationLink(value: route) { rowLabel(title, hint: hint) }
        .buttonStyle(.plain)
    }

    private func actionRow(
        _ title: String,
        hint: String? = nil,
        value: String? = nil,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            rowLabel(title, hint: hint, value: value)
        }
        .buttonStyle(.plain)
    }

    private func rowLabel(_ title: String, hint: String? = nil, value: String? = nil) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title).foregroundStyle(Theme.v3Text1)
                if let hint { Text(hint).font(.footnote).foregroundStyle(Theme.v3Text2) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            if let value {
                Text(value)
                    .font(.footnote)
                    .foregroundStyle(Theme.v3TextAccent)
                    .lineLimit(2)
                    .multilineTextAlignment(.trailing)
                    .frame(maxWidth: 150, alignment: .trailing)
                    .fixedSize(horizontal: true, vertical: false)
            }
            settingsChevron
        }
        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
        .contentShape(.rect)
    }

    private var imageHostSummary: String {
        switch ImageHostMode(rawValue: st.imageHostMode) ?? .pixiv {
        case .pixiv: return l10n.t(.stImageHostOfficial)
        case .pixivCat: return l10n.t(.stImageHostPixivCat)
        case .pixivRe: return l10n.t(.stImageHostPixivRe)
        case .pixivNl: return l10n.t(.stImageHostPixivNl)
        case .custom:
            return st.customImageHost.isEmpty ? l10n.t(.stImageHostCustom) : st.customImageHost
        }
    }

    private func imageHostOptionTitle(_ mode: ImageHostMode) -> String {
        let title: String
        switch mode {
        case .pixiv: title = l10n.t(.stImageHostOfficial)
        case .pixivCat: title = l10n.t(.stImageHostPixivCat)
        case .pixivRe: title = l10n.t(.stImageHostPixivRe)
        case .pixivNl: title = l10n.t(.stImageHostPixivNl)
        case .custom: title = l10n.t(.stImageHostCustom)
        }
        return mode.rawValue == st.imageHostMode ? "✓ \(title)" : title
    }

    private func applyImageHostMode(_ mode: ImageHostMode) {
        st.imageHostMode = mode.rawValue
        showImageHostRestart = true
    }

    private func applyCustomImageHost() {
        let host = ImageHostManager.normalizeCustomHost(customImageHostDraft)
        guard !host.isEmpty else {
            showImageHostEmpty = true
            return
        }
        st.customImageHost = host
        st.imageHostMode = ImageHostMode.custom.rawValue
        showImageHostRestart = true
    }

    private var novelFilterValue: Int {
        Int(max(0, Int32(novelFilterDraft.trimmingCharacters(in: .whitespacesAndNewlines)) ?? 0))
    }

    private func validNovelFilter(_ filter: NovelFilter, value: Int) -> Bool {
        guard value > 0 else { return true }
        switch filter {
        case .novelMinLength:
            return st.novelFilterMaxTextLength == 0 || value <= st.novelFilterMaxTextLength
        case .novelMaxLength:
            return st.novelFilterMinTextLength == 0 || value >= st.novelFilterMinTextLength
        case .novelMaxTagLength:
            return true
        }
    }
}

private enum NovelFilter: String, CaseIterable, Identifiable {
    case novelMinLength, novelMaxLength, novelMaxTagLength

    var id: String { rawValue }

    var title: LocalizedKey {
        switch self {
        case .novelMinLength: return .stNovelMinLength
        case .novelMaxLength: return .stNovelMaxLength
        case .novelMaxTagLength: return .stNovelMaxTagLength
        }
    }

    var hint: LocalizedKey {
        switch self {
        case .novelMinLength: return .stNovelMinLengthHint
        case .novelMaxLength: return .stNovelMaxLengthHint
        case .novelMaxTagLength: return .stNovelMaxTagLengthHint
        }
    }

    var suggested: String {
        switch self {
        case .novelMinLength: return "500"
        case .novelMaxLength: return ""
        case .novelMaxTagLength: return "16"
        }
    }

    @MainActor var preference: ReferenceWritableKeyPath<AppSettingsStore, Int> {
        switch self {
        case .novelMinLength: return \.novelFilterMinTextLength
        case .novelMaxLength: return \.novelFilterMaxTextLength
        case .novelMaxTagLength: return \.novelFilterMaxTagNameLength
        }
    }
}

private enum SettingsScrollTarget: Hashable {
    case setting(String)
    case row(Subview.ID)
}

private extension ContainerValues {
    @Entry var settingsRowID: String? = nil
}

private extension View {
    func settingRow(_ id: String) -> some View {
        containerValue(\.settingsRowID, id)
            .accessibilityIdentifier("setting-\(id)")
    }
}

private struct HapticSettingsSheet: View {
    @State private var settings = AppSettingsStore.shared
    @Environment(OnboardingStore.self) private var language
    @Environment(\.dismiss) private var dismiss
    private var copy: VaultCopy { .init(tag: language.activeTag) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(copy("setting_haptic_feedback_dialog_hint")).font(.footnote).foregroundStyle(.secondary)
                    HStack {
                        Button(copy("setting_haptic_all_off")) { setAll(false) }
                        Spacer()
                        Button(copy("setting_haptic_all_on")) { setAll(true) }
                    }.buttonStyle(.borderless)
                }
                Section(copy("setting_haptic_group_basic")) {
                    row("controls", $settings.hapticControlsEnable)
                    row("gestures", $settings.hapticGesturesEnable)
                }
                Section(copy("setting_haptic_group_content")) {
                    row("content_settled", $settings.hapticContentSettledEnable)
                    row("outcomes", $settings.hapticOutcomesEnable)
                }
                Section(copy("setting_haptic_group_linked")) {
                    row("scroll_edge", $settings.scrollEdgeHapticEnable)
                    row("like", $settings.likeHapticEnable)
                }
            }.navigationTitle(copy("setting_haptic_feedback")).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .confirmationAction) {
                        Button { dismiss() } label: { Image(systemName: "checkmark") }
                    }
                }
        }
    }

    private func row(_ key: String, _ value: Binding<Bool>) -> some View {
        let desc: String = key == "like"
            ? Module7Copy(tag: language.activeTag)("setting_haptic_item_like_desc")
            : copy("setting_haptic_item_" + key + "_desc")
        return Toggle(isOn: value) {
            VStack(alignment: .leading, spacing: 4) {
                Text(copy("setting_haptic_item_" + key))
                Text(desc).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func setAll(_ enabled: Bool) {
        settings.hapticControlsEnable = enabled
        settings.hapticGesturesEnable = enabled
        settings.hapticContentSettledEnable = enabled
        settings.hapticOutcomesEnable = enabled
        settings.scrollEdgeHapticEnable = enabled
        settings.likeHapticEnable = enabled
    }
}
