# Pixiv-Shaft → Shaft-iOS 近期大块业务功能移植路线图（2026-12）

> **同步基线**
> - **Shaft-iOS 基线提交**：`fdc4477`（2026-12-16，`feat(port): 移植发现榜单与 Shaft珍藏库 V3、画单分组及白名单标签`）
> - **Pixiv-Shaft 参考 HEAD**：`c07be57b2`（2026-12-31，Android `classic` 分支）
> - **移植原则**：业务逻辑、API 契约、数据结构、交互状态与 UI 排版按 Pixiv-Shaft **1:1 像素级还原**；在导航栏、浮层胶囊、滚动边缘、分段控件等适合发挥 iOS 平台特性的位置保留 **iOS 原生特效**（iOS 26+ 液态玻璃 `glassEffect` / `GlassEffectContainer` / `nativeScrollEdges(.soft)` / 原生触控与系统控件）。
> - **推进方式**：每次会话只完整实现、编译验证并单测验收 **1 个大模块**，完成后勾选下方进度并记录提交/验证结果。

---

## 总览进度

| # | 模块名称 | Android 对应提交 | 预估规模 | 状态 |
|---|---|---|---|---|
| 1 | **画师专区（Artist Hub）+ 珍藏库离散漫游排序与刷新 Seed** | `5416959a2`, `974f62b9c`, `e2d794f25` | 中大（~5k LOC） | ✅ 已完成（2026-12-28） |
| 2 | **3D 拟物化统一自定义文件夹系统（画师 / 画单 / 收藏标签云端分组）** | `633d5e366`, `a3ec50999` | 超大（~11k LOC） | ✅ 已完成（2026-12-29） |
| 3 | **Pixiv V3 插画 / 漫画投稿工作台与一级详情预览** | `68b0fc4d4`, `7e92bf4e5`, `bd8c1b335` | 超大（~11.5k LOC） | ✅ 已完成（2026-12-28） |
| 4 | **首页侧边栏重做与自定义增减 / 固定 / 排序** | `8effa3f29`, `8ffcc07d2` | 中（~2.7k LOC） | ✅ 已完成（2026-12-29） |
| 5 | **一级详情页多风格 Metal Shader 翻页动画（AGSL → Metal）** | `8267a2ada`, `1dcf9e37d`, `1b54a7105` | 中（~2k LOC） | ✅ 已完成（2026-12-29） |
| 6 | **可拖拽交互的 Shaft 3D 开发者工牌页（关于页联动主题色挂绳）** | `8b38986d0`, `367240391` | 中大（~3.8k LOC） | ⏸ 暂缓，未接入应用 |
| 7 | **网页登录两段式校验 + 云历史同步加固与邮箱恢复 + 近期体验细节集群** | `62477ab10..8bbacce69`, `9cc72ac67`, `d6b326f74`, `4ff452591..ea9f5209f`, `e6a92aed4`, `22e168788`, `a975385fa`, `1f69fc5e2`, `f879525a9`, `930cb5f2e`, `70ce8b3f8` | 中大（多点整合） | ✅ 已完成（2026-12-29） |
| 8 | **发现页精选动图、精选连载、精选小说与新锐黑马榜** | `9658519ce`、`ac28e8769`、`b60c6e55c`、`c53cf56a6` | 中 | ✅ 已接入（2026-12-31） |
| 9 | **审美引力星图、迷雾探索与双星融合** | `38018a711`、`a6b2465b8`、`50b5d8c70` | 大 | ✅ 已接入（2026-12-31） |

---

## 模块详细规格清单

### 模块 1：画师专区（Artist Hub）+ 珍藏库离散漫游排序与刷新 Seed（✅ 已完成）
- **Android 提交**：`5416959a2`、`974f62b9c`、`e2d794f25`
- **核心业务与 API**：
  - `GET https://pixshaft.com/v1/artists/stats?r18=`（公开统计、Hero 横幅、热门题材标签、作画工具分桶）
  - `GET https://pixshaft.com/v1/artists/directory`（`tab`/`kind`/`sort`/`tag`/`tool`/`accept_request`/`has_profile`/`r18`/`ai`/`limit=30`/`cursor`，MAX 票据鉴权，首屏默认探索预览限 30 条）
  - `GET https://pixshaft.com/v1/artists/search`（`q`/`accept_request`/`r18`/`ai`/`limit=30`/`cursor`，MAX 票据鉴权，320ms 防抖极速检索）
  - 发现页 `Shaft 榜单 → 画师` 分组第 0 位新增「画师专区」入口卡（接入 `/v1/discover/rank-covers` 的 `artist_hub` 封面 + 专属渐变轨道图标兜底）
  - 珍藏库全库（`VaultSelector.all`）默认接入 `sort=roam`（漫游精选）+ 刷新轮换正 31 位 `seed`（兼容旧后端 400 / 预览 403 自动降级回 `popular`）、漫游刷新同步更新 Hero 封面、频道 `POST /v1/corpus/topic-updates` 接入 `seed` 与起始标签通道轮换
- **1:1 UI 与 iOS 平台特效**：
  - 4 大 Tab：发现（类型/排序/多选筛选+已选筛选条）、约稿广场（翠绿约稿标签胶囊+排序）、题材（热门题材胶囊+约稿筛选）、特色档案（高产大触/连载作者/作画工具分桶）
  - 画师卡片采用 `974f62b9c` 最终形态：顶部 3 张 1:1 精选作品网格（可分别点进插画/小说详情）→ 信息行可选低透明度高斯模糊+垂直渐隐背景底纹（浅色 0.18 / 深色 0.26，顶部 100% → 52% 处 47.8% → 底部 0%）→ 44pt 头像 + 昵称 + 内联翠绿「约稿中」徽章 + `@account` + 实时同步关注/悄悄关注按钮 → 本地化结构指标行 + 2 行简介 + 工具/标签/「站内高赞作品 ›」流式胶囊
  - **iOS 平台特效保留**：顶部悬浮返回/搜索按钮采用 iOS 26+ `GlassEffectContainer` + `nativeToolbarGlassCircle()` 液态玻璃与 `nativeHeroTopBar` 柔和滚动边缘；下拉菜单与筛选使用 iOS 原生 `Menu` / Sheet 交互。
- **验收标准**：
  - [x] 7 语言文案全量由 `scripts/sync-discovery-v3.py` 同步自 Android XML（`discovery-v3.json` 含 55 条新增键 × 7 语言）
  - [x] `xcodebuild test` 全绿（`ArtistHubAndRoamTests` + `DiscoveryV3Tests` 共 16 项全过，0 失败）
  - [x] iOS 26.5 Simulator 渲染截图复核通过（画师专区首屏实时拉数、浅/深色卡片、搜索页与珍藏库漫游默认排序）
- **落地文件**：
  - 新增：`Shaft-iOS/Discover/ArtistHubService.swift`、`Shaft-iOS/Discover/ArtistHubCard.swift`、`Shaft-iOS/Discover/ArtistHubViews.swift`、`Shaft-iOS/Discover/ArtistHubSearchSheet.swift`、`Shaft-iOSTests/ArtistHubAndRoamTests.swift`
  - 更新：`Shaft-iOS/Discover/DiscoveryRanks.swift`、`Shaft-iOS/Discover/VaultService.swift`、`Shaft-iOS/Discover/VaultViews.swift`、`Shaft-iOS/Discover/VaultSearch.swift`、`Shaft-iOS/Discover/DiscoverDestinations.swift`、`Shaft-iOS/Discover/discovery-v3.json`、`Shaft-iOS/Recommend/ShaftApiV2.swift`、`Shaft-iOS/Recommend/RankAccess.swift`、`Shaft-iOS/Routing/AppRoute.swift`、`Shaft-iOS/Routing/RouteHost.swift`、`scripts/sync-discovery-v3.py`、`Shaft-iOSTests/DiscoveryV3Tests.swift`、`Shaft-iOS.xcodeproj/project.pbxproj`

---

### 模块 2：3D 拟物化统一自定义文件夹系统（✅ 已完成）
- **Android 提交**：`633d5e366`、`a3ec50999`
- **核心业务与 API**：
  - 云端真源 `https://pixshaft.com/v1/folders*`（9 个 REST 端点，Auth V2 `ReferralSession` Bearer 鉴权 + 401 自动续签重放 + 每请求 `uid` 防串号），本地 `BookmarkMirrorDatabase` SQLite 镜像（`user_folder_table` / `user_folder_item_table` + `PRAGMA foreign_keys=ON`，父表严格 `INSERT OR IGNORE + UPDATE` 防止误触发级联删除，多账号隔离并在删号时 `purgeOwner` 清理）
  - 统一承载 3 类对象：`artist`（已关注画师，从关注镜像水合 3 作品预览）、`artlist`（画单）、`bookmark_tag`（收藏标签，严格区分 `pixiv` 与 `mirror` 来源路由）
  - 批量增删 150 条分片（先删后增）、幂等创建 `requestId`、404 自动收敛清理本地行、跨文件夹移动保留原始 `addedAt` 与预览快照并在本地缺父目录时补拉全量同步
- **1:1 UI 与 iOS 平台特效**：
  - `SkeuomorphicFolderView` 与 `MiniSkeuomorphicFolderIcon`：224×176+20 经典比例、9 套颜色预设 + 3 种材质（立体 / 磨砂玻璃 / 哑光）、`1/240s` 半隐式欧拉弹簧引擎（`CADisplayLink` 仅运动期驱动，静止 0% 功耗）、-15° 轻按窥视 / -64° 3D 翻盖展开与最多 5 张卡片扇形散开物理动效、闭合延迟与 0° 回弹阻尼、动态光照与 WCAG ≥ 4.58:1 自动对比度标签字色
  - 页面与弹窗：`FoldersView`（单展开协调 + 发光边框 + 浮现「打开文件夹 ›」胶囊、4 种排序、空态交互示范与 4 个一键快捷预设）、`FolderDetailView`（184pt 可互动 3D Hero + 类型分段 + 即时搜索 + 混合卡片 + 底部 Undo 撤销移除条）、`FolderEditorSheet`（实时 3D 预览 + 9 色板 + 3 材质切换）、`ItemFolderPickerSheet`（单对象多选归类 + 内联新建并加入）、`FolderAddContentSheet`（画师/画单/收藏标签三合一批量增删）、`FollowingFolderFilterSheet`
  - 全站入口联动：首页侧边栏「我的」、用户主页菜单（带已入文件夹数量）、关注库顶部横滑 3D 文件夹架 / 创建邀请卡 + 文件夹筛选胶囊 + 画师卡彩色徽章条、原关注列表与收藏库/原始收藏页、画单列表与详情页
  - **iOS 平台特效保留**：磨砂材质前盖叠加 `.ultraThinMaterial` 与斜向高光、顶部圆形返回/排序/新建/更多按钮采用 iOS 26+ `GlassEffectContainer` + `nativeToolbarGlassCircle()` 液态玻璃质感、原生 Sheet / Menu / Alert / Haptics
- **验收标准**：
  - [x] 7 语言文案全量由 `scripts/sync-folders-strings.py` 同步自 Android `strings_folders.xml`（`folders-strings.json` 含 121 条键 × 7 语言，Swift 引用键审计 0 缺失）
  - [x] `xcodebuild test` 全绿（`UserFoldersTests` + `DrawerPortTests` 共 21 项全过，0 失败）
  - [x] iOS 26.5 Simulator 渲染截图逐张视觉复核通过（亮/暗色网格展开态、互动空态与 4 预设、亮/暗色详情页、编辑外观 Sheet、收入文件夹 Sheet、关注库横滑 3D 书架与徽章条）
- **落地文件**：
  - 新增：`Shaft-iOS/Folders/FolderModels.swift`、`Shaft-iOS/Folders/UserFolderAPI.swift`、`Shaft-iOS/Folders/UserFolderDatabase.swift`、`Shaft-iOS/Folders/UserFolderRepository.swift`、`Shaft-iOS/Folders/FolderPhysicsAndGeometry.swift`、`Shaft-iOS/Folders/SkeuomorphicFolderView.swift`、`Shaft-iOS/Folders/FolderNavigation.swift`、`Shaft-iOS/Folders/FolderSheets.swift`、`Shaft-iOS/Folders/FoldersView.swift`、`Shaft-iOS/Folders/FolderDetailView.swift`、`Shaft-iOS/Folders/folders-strings.json`、`Shaft-iOS/Assets.xcassets/Navigation/drawer-folders.imageset/{icon.svg,Contents.json}`、`Shaft-iOS/Assets.xcassets/Navigation/drawer-folder-add.imageset/{icon.svg,Contents.json}`、`scripts/sync-folders-strings.py`、`Shaft-iOSTests/UserFoldersTests.swift`
  - 更新：`Shaft-iOS/BookmarkLibrary/BookmarkMirrorDatabase.swift`、`Shaft-iOS/BookmarkLibrary/BookmarkMirrorQuery.swift`、`Shaft-iOS/BookmarkLibrary/BookmarkLibraryViewModel.swift`、`Shaft-iOS/BookmarkLibrary/BookmarkLibraryView.swift`、`Shaft-iOS/Common/AppFonts.swift`、`Shaft-iOS/ContentView.swift`、`Shaft-iOS/LoginView.swift`、`Shaft-iOS/More/MoreView.swift`、`Shaft-iOS/Detail/UserProfileView.swift`、`Shaft-iOS/Detail/UserListsViews.swift`、`Shaft-iOS/Discover/ArtlistCatalogView.swift`、`Shaft-iOS/Discover/ArtlistDetailView.swift`、`Shaft-iOS/PixivAPI/PixivAPI.swift`、`Shaft-iOS/PixivAPI/PixivModels.swift`、`Shaft-iOS/Routing/AppRoute.swift`、`Shaft-iOS/Routing/RouteHost.swift`、`Shaft-iOS/Search/SearchView.swift`、`Shaft-iOS.xcodeproj/project.pbxproj`

---

### 模块 3：Pixiv V3 插画 / 漫画投稿工作台与一级详情预览（✅ 已完成）
- **Android 提交**：`68b0fc4d4`、`7e92bf4e5`、`bd8c1b335`
- **核心业务与 API**：
  - `GET /v1/illust/tags/recommended`、`GET /v1/illust/tags/suggest`（250ms 防抖双语补全，支持字符串与 `{name, translated_name, work_count}` 混合格式）
  - `POST /v2/upload/illust`（180s 请求 / 270s 资源超时、OAuth 400 自动续签重放、流式进度委托 + 直连 HTTP/3 兼容、multipart 严格字段序：`type`=`illust`/`manga`、`title`、`caption`、`visibility_scope`（跳过 `"2"`）、`x_restrict`、`is_sexual`、`illust_ai_type`、`comment_access_control`、`is_allow_citation_work`、`tag_full_lock`（反向映射）、`is_user_event`、`tags[]`、`files[]`）
  - `POST /v1/upload/status`（2.5s 轮询最多 48 次、3 次瞬时容错、`COMPLETE`/`SUCCESS` 后刷新作品详情写入 `InteractionStore` 并清理草稿与持久化投稿须知确认）
  - 媒体预处理：最多 200 张、单张 ≤ 32MB（转码源 ≤ 64MB）、总计 ≤ 200MB、魔数检测 + 256KB GIF GCE 扫描拦截动图、WebP/HEIC/AVIF/BMP 自动转 PNG（带透明）或 JPEG 95%、EXIF 方向修正、分账号草稿自动保存与恢复、移除单步撤销
- **1:1 UI 与 iOS 平台特效**：
  - 5 大分区：可恢复草稿条 → 作品画布（空态大卡 / 256pt 封面预览 + 86pt 拖拽排序胶片条 + 配额进度条 + 全屏捏合缩放灯箱）→ 标题/说明/双语标签 → 作品种类/分级/性描写联动锁定/AI 声明 → 2×2 可见范围卡 + 折叠高级互动开关 → 非阻塞规范确认卡 + 7 主题说明弹窗
  - 底栏语义（`7e92bf4e5`）：缺项时采用固定 `v3_danger` 语义红提示条与主按钮（点击自动滚动并聚焦首个缺项），校验中为待定态，就绪后切回主题主色；上传态全屏三步进度页与成功态 `PublishSuccessBadgeView`（-8° 不对称翠绿圆角方徽章弹入动效）
  - 零网络全真「一级详情预览」（复用 `IllustDetailView` V3 样式、超 2 张自动折叠与 `bd8c1b335` 整颗收起胶囊、10 张可复制详情卡片、底部液态玻璃操作栏「返回修改 / 确认并发布」）
  - 侧边栏「我的」第 1 项新增「投稿插画」入口（矢量图标 `drawer-publish` + `NEW` 角标）
  - **iOS 平台特效保留**：原生 `PhotosPicker` 多选、iOS 26+ `GlassEffectContainer` / `nativeToolbarGlassCircle()` 返回钮与底部悬浮液态玻璃操作栏、原生 Sheet / ConfirmationDialog
- **验收标准**：
  - [x] 7 语言文案全量由 `scripts/sync-publish-strings.py` 同步自 Android `strings_publish_illust.xml`（`publish-strings.json` 含 195 条键 × 7 语言，全部引用键审计 0 缺失）
  - [x] `xcodebuild test` 全绿（`PublishWorkbenchTests` 7/7 通过，0 失败）
  - [x] iOS 26.5 Simulator 渲染截图逐张视觉复核通过（空态亮色工作台、就绪暗色工作台、完整 5 区长图、投稿须知弹窗、一级详情预览亮/暗色、上传进度页、投稿成功页、侧边栏入口）
- **落地文件**：
  - 新增：`Shaft-iOS/Publish/PublishModels.swift`、`Shaft-iOS/Publish/PublishMediaPreparer.swift`、`Shaft-iOS/Publish/PublishRepository.swift`、`Shaft-iOS/Publish/PublishArtworkStageView.swift`、`Shaft-iOS/Publish/PublishSheets.swift`、`Shaft-iOS/Publish/PublishIllustView.swift`、`Shaft-iOS/Publish/PublishPreviewAndStatusViews.swift`、`Shaft-iOS/Publish/publish-strings.json`、`Shaft-iOS/Assets.xcassets/Navigation/drawer-publish.imageset/{icon.svg,Contents.json}`、`scripts/sync-publish-strings.py`、`Shaft-iOSTests/PublishWorkbenchTests.swift`
  - 更新：`Shaft-iOS/PixivAPI/PixivAPI.swift`、`Shaft-iOS/Routing/AppRoute.swift`、`Shaft-iOS/Routing/RouteHost.swift`、`Shaft-iOS/More/MoreView.swift`、`Shaft-iOS.xcodeproj/project.pbxproj`

---

### 模块 4：首页侧边栏重做与自定义增减 / 固定 / 排序（✅ 已完成）
- **Android 提交**：`8effa3f29`、`8ffcc07d2`
- **核心业务与数据**：
  - 6 个分区 × 32 个完整入口目录（含投稿、文件夹、开发者私聊反馈 `meppoi / 31660292` 等，全部持久化键名与 Android `DrawerSection` / `DrawerEntry` 1:1 契约一致），支持最多固定 8 个「常用入口」（默认：插画收藏 / 浏览记录 / 下载管理 / 设置）
  - 增量 JSON 持久化配置（`quick` / `order` / `hidden`，显式区分 `quick == nil` 默认态与 `quick == []` 用户清空态，改回默认自动归一化为空串），完整接入 `AppSettingsStore`（`st_drawerCustomization`）与 `BackupPreferenceSchema` 跨端备份双向同步；新版本新增入口自动锚定在默认前驱之后保持前向兼容，隐藏或门控态槽位在重排后原位保留
- **1:1 UI 与 iOS 平台特效**：
  - 296pt 侧边栏与 0.32 暗色遮罩；顶部账号卡片 ↔ 编辑态顶栏在 `ZStack` 同格内无缝交叉切换（列表零跳动）、2 列（大字无障碍 1 列）Bento 常用磁贴卡（30pt 异形 `10/10/10/4` 圆角图标块 + `NEW` 圆点 / 红底未读数）、6 大分组连通分段卡片（外圆角 20pt / 内圆角 5pt / 2pt 间距）、编辑态行首隐藏钮 / 行尾图钉与拖动手柄、长按拖拽排序与无障碍上/下移、已隐藏恢复区与恢复默认确认弹窗、上限 8 项提示条
  - 同步接入 设置 → 外观「自定义侧边栏」独立编辑页（`AppRoute.drawerCustomize`）及设置目录全文检索
  - **iOS 平台特效保留**：原生拖拽交互、触感反馈与原生确认弹窗/导航工具栏
- **验收标准**：
  - [x] 7 语言文案全量由 `scripts/sync-drawer-and-transition-strings.py` 同步自 Android `strings_drawer.xml` / `strings.xml`（`drawer-strings.json` 含 25 条键 × 7 语言，Swift 引用键审计 0 缺失）
  - [x] `xcodebuild test` 全绿（`DrawerAndTransitionTests` 19/19 + `OctoberBackupTests` 11/11 + `UserFoldersTests` 13/13 + `DrawerPortTests` 8/8，共 51/51 全过，0 失败）
  - [x] iOS 26.5 Simulator 渲染截图逐张视觉复核通过（侧边栏亮/暗色浏览态、亮/暗色编辑态与顶栏无缝切换、设置独立「自定义侧边栏」页）
- **落地文件**：
  - 新增：`Shaft-iOS/More/DrawerCustomization.swift`、`Shaft-iOS/More/DrawerMenuViews.swift`、`Shaft-iOS/More/drawer-strings.json`、`Shaft-iOS/Assets.xcassets/Navigation/{drawer-customize,drawer-hide,drawer-show}.imageset/{icon.svg,Contents.json}`、`scripts/sync-drawer-and-transition-strings.py`、`Shaft-iOSTests/DrawerAndTransitionTests.swift`
  - 更新：`Shaft-iOS/More/MoreView.swift`、`Shaft-iOS/Home/HomeView.swift`、`Shaft-iOS/More/AppSettingsStore.swift`、`Shaft-iOS/Backup/BackupPreferenceSchema.swift`、`Shaft-iOS/More/SettingsView.swift`、`Shaft-iOS/Routing/AppRoute.swift`、`Shaft-iOS/Routing/RouteHost.swift`、`Shaft-iOS.xcodeproj/project.pbxproj`

---

### 模块 5：一级详情页多风格 Metal Shader 翻页动画（✅ 已完成）
- **Android 提交**：`8267a2ada`、`1dcf9e37d`、`1b54a7105`
- **核心业务与着色器**：
  - 6 种风格（`id` 0..5 与 Android 1:1 契约一致：默认 `0` `MELT` 液态溶变、`1` `PRISM` 棱镜折光、`2` `RIPPLE` 水波涟漪、`3` `PAGE_CURL` 3D 仿真卷页左页居顶、`4` `LUMA_BLOOM` 胶片光融、`5` `NONE` 默认平移），接入 `AppSettingsStore`（`st_detailPageTransformerType`）与 `BackupPreferenceSchema` 跨端备份
  - 将 Android `IllustDetailShaders.kt` 全部 5 套 AGSL 算法 1:1 移植为 SwiftUI `[[ stitchable ]]` Metal 着色器（`IllustDetailShaders.metal`：`illustDetailMelt`、`illustDetailPrism`、`illustDetailRipple`、`illustDetailPageCurl`、`illustDetailLumaBloom`）
  - `DetailTransitionShaderModifier` 实现 `Animatable`（保证松手弹簧结算 60/120fps 连续帧驱动 Metal 着色器），前置 `.compositingGroup()` 整页单次合批着色并按风格收敛 `maxSampleOffset`，静止态完全不挂载 `.layerEffect` 保持零离屏开销与 100% 原图锐度；开启「减少动态效果」时自动切换为原位 `smoothstep` 交叉融解；`IllustDetailPagerView` 支持瀑布流（`IllustWaterfallList`）与收藏库（`BookmarkLibraryView`）左右滑动翻页并自动放行首页左边缘系统返回手势
  - 统一选择弹窗 `DetailTransitionPickerSheet` 内置可折叠 `?` 原理说明、真实 GPU Metal 实时预览舞台与 6 段连通单选列表，同时挂载于一级详情页右上角「更多」菜单（`翻页动画 · 当前风格`）与 设置 → 看图与详情（含设置目录检索）
- **验收标准**：
  - [x] 7 语言文案全量由 `scripts/sync-drawer-and-transition-strings.py` 同步自 Android `strings.xml` 并适配为 iOS Metal 说明（`detail-transition-strings.json` 含 16 条键 × 7 语言，0 缺漏键）
  - [x] `xcodebuild test` 全绿（`DrawerAndTransitionTests` 覆盖 6 风格枚举、亚像素 `restEpsilon`、层叠角色、减少动态效果透明度、确定性相位、`Animatable` 插值及 7 语言核验，51/51 全过）
  - [x] iOS 26.5 Simulator 真实 GPU Metal 渲染截图逐张视觉复核通过（`MELT`、`PRISM`、`RIPPLE`、`PAGE_CURL`、`LUMA_BLOOM` 全部 5 套着色器与 `NONE` 对比网格，以及深/浅色翻页风格选择弹窗）
- **落地文件**：
  - 新增：`Shaft-iOS/Detail/IllustDetailShaders.metal`、`Shaft-iOS/Detail/DetailTransitionStyle.swift`、`Shaft-iOS/Detail/DetailTransitionPickerSheet.swift`、`Shaft-iOS/Detail/IllustDetailPagerView.swift`、`Shaft-iOS/Detail/detail-transition-strings.json`
  - 更新：`Shaft-iOS/Detail/IllustDetailView.swift`、`Shaft-iOS/Common/IllustWaterfallList.swift`、`Shaft-iOS/BookmarkLibrary/BookmarkLibraryView.swift`、`Shaft-iOS/Routing/RouteHost.swift`、`Shaft-iOS/More/SettingsView.swift`、`Shaft-iOS/More/AppSettingsStore.swift`、`Shaft-iOS/Backup/BackupPreferenceSchema.swift`、`Shaft-iOS.xcodeproj/project.pbxproj`、`Shaft-iOSTests/DrawerAndTransitionTests.swift`

---

### 模块 6：可拖拽交互的 Shaft 3D 开发者工牌页
- **Android 提交**：`8b38986d0`、`367240391`
- **核心业务与 3D 物理**：
  - 1:1 移植 `LanyardPhysics`（XPBD 4 节挂绳 + 刚体工牌、1/960s 子步、抛甩抓取与点击翻面）、`LanyardGeometry`（72 采样 Centripetal Catmull-Rom 织带网格 + 圆角带孔工牌 + 金属环与夹扣）
  - Metal / SceneKit 3D 渲染：4 种表面工艺（全息衍射光栅+Voronoi 碎片+微闪粉 / 光泽 / 金属 / 哑光）、1024×1440 正反面工牌纹理与主题色联动编织挂绳纹理
  - 关于页新增「开发者」入口卡片及点击应用图标彩蛋入口，顶部/底部悬浮控制栏保留 iOS 液态玻璃效果

---

### 模块 7：网页登录两段式校验 + 云历史同步加固与邮箱恢复 + 近期体验细节集群（✅ 已完成）
- **网页登录与账号管理**（`62477ab10..8bbacce69`, `9cc72ac67`, `d6b326f74`）：
  - `PixivWebSession.swift` 完整落地 `PixivWebURLs`（按主机名判断 `www.pixiv.net`，避开 `return_to` 误判）、`WebLoginRedirectGuard`（10s 滑动窗口 4 次同 URL / 10 次总跳转检测与 `NSURLErrorHTTPTooManyRedirects` 拦截）、`PixivWebSessionUtils`（已登录 `PHPSESSID` 保护去重、仅按 `PHPSESSID` 判同会话避开 Cloudflare/统计 Cookie 误触发、严格 400/401 特征校验防 WAF 误判）、`PixivWebDataCleaner`（按 `pixiv.net` 域清理 `WKWebsiteDataStore` 保护 FANBOX 等其他站点 + 无限重定向全清兜底）、`PixivWebSessionManager`（按 UID 隔离 1 小时新鲜度缓存 + `markFailedForTesting` 伪失效调试）
  - 升级 `PixivWebLoginSheet`：启动前按域清理、落库前 UID 防串号弹窗、官网 `/ajax/user/{uid}?full=1` 实时核验与「无法确认登录状态」强制继续弹窗（弹窗期间冻结二次核验防代次失效）、可收起两段式液态玻璃浮条（`正在确认登录状态… / 登录似乎已成功…+下一步 / 正在完成登录…` + 顶栏展开钮）、首页 `didFinish` 后自动 JS 3 次重试提取 `__NEXT_DATA__` CSRF Token 收尾
  - 账号管理页（`AccountManagementView`）新增 5 态 Web 登录胶囊（有效 / 未登录 / 已失效 / 检查中 / 检测失败），支持在**有效态与失效态下长按按域清空 Pixiv Web 登录态**；试验性设置 `#if DEBUG` 新增「让 Web 登录态伪失效」调试入口
- **云历史同步加固与邮箱恢复**（`4ff452591`, `fe33da873`, `2cb562212`, `3e5377546..ea9f5209f`）：
  - `HistoryUploadPayload.swift` 与 `HistoryCloud.swift`：多账号 Keychain 隔离 + `logoutAccount` 删号异步注销 `auth/logout` + `rotate` 跨号轮换落盘保活防 `token_reuse_detected` + 快速重登强制重置；入队与准备期 NUL/孤立代理项清洗及重复键死信隔离（`HistoryDeadLetter`）；`v2/history/work-meta/check` 轻量预检（确定性 JS 规范串 SHA-256 8-hex digest）与持久化 `payloadMode = "viewer_state"` 重放模式（已尝试请求原样重放）、独立 `workMetaQueue` 补传与 `Retry-After` 退避
  - `HistoryView.swift` & `HistoryStore.swift`：`HistoryViewportOrder` 冻结在屏排序键，重访已存在历史项时原位更新时间与元数据不闪跳，下拉刷新/结构变更再重排；底部液态玻璃 `HistoryUnavailableBarView` 悬浮条与解释弹窗新增「用邮箱验证码恢复」按钮直达 `AppRoute.historyEmailRecovery` → `HistoryDeviceAccessView(openEmailRecovery: true)`
- **7 项近期体验细节**：
  - 外观设置新增「隐藏底栏文字」（`e6a92aed4`）：`AppSettingsStore.bottomBarHideLabels` + `BackupPreferenceSchema` 跨端备份 + `SettingsCatalog` 检索 + `HomeView` 手机底栏与平板侧栏即时生效并保留无障碍标签
  - 作者关闭评论识别（`22e168788`）：`Illust` / `Novel` / `CommentsResponse` 解析 `comment_access_control`、关闭态剥离 `pixiv事務局`（uid=11）日文占位条、`InteractionStore` 权威合池不被列表 `nil` 覆盖；插画详情（含底部评论 FAB 与静态提示卡）、小说详情、评论页（隐藏输入/回复、关闭态空页与只读底条、ViewModel 硬拦阻）及离线快照生成/查看全面支持
  - 点标题搜同系列/全标题（`a975385fa`）：`ArtworkTitleSearch.swift` 完整移植 `TitleSearchQueryResolver` 4 条正则 3 轮剥离与防误切（避开 `Persona 5`/`FF14`/`2026`/`第1話`），插画详情标题+元信息行搜索按钮、漫画阅读器顶栏标题+溢出菜单接入 `SearchTarget.titleCaption` 与 `IllustContentType.manga` 透传直达搜索页（不影响小说 Tab 独立筛选）与漫画系列直达
  - 下载并发数收敛与 PRO/MAX 会员分档门控（`1f69fc5e2`）：`DownloadConcurrencyPolicy.swift` 收敛为 1/2/3（免费）、8（PRO）、16（MAX），历史超权配置无损向下对齐；`DownloadManager.pump()` 实时读取 `RankEntitlements.shared.effectiveTier()`；设置页升级为带 PRO/MAX 徽章与订阅引导的 `DownloadConcurrencyPickerSheet`
  - 收藏与关注统一「按下 → 松手」两段式触感（`f879525a9`）：`BookmarkHaptics.pressRelease(on:)` 实现 `0.80→0.34 / 110ms` 与 `0.36→0.22 / 110ms` 节奏、单调序号 `rhythmSerial` 防连点截断，统一收藏与关注调用并更新 7 语言触感说明
  - 批量选择页作品卡片补充已下载与部分下载角标（`930cb5f2e`）：`DownloadManager.downloadBadgeState(for:)` 联合 `done` 与 `queue.pagesDone` 计算 `.full`/`.partial`/`.none`，`BulkSelectView` 左下角堆叠 `GIF` 与主题色「已下载 / 部分下载」胶囊，响应式局部刷新不重发缩略图
  - 关注超 5000 位镜像补齐收尾（`70ce8b3f8`）：`BookmarkShelfFetcher` 预检 `offset > 5000` 直接返回 `truncated = true`（兼容旧版越界断点），`BookmarkMirrorDatabase.deleteStaleRowsWithinReach` 仅清理可达区间失联行保护 5000 位之外的早期关注，`BookmarkMirrorService` 截断即开放筛选，原始关注列表同步在 5000 上限收尾
- **验收标准**：
  - [x] 7 语言文案全量由 `scripts/sync-module7-strings.py` 同步自 Android XML（`module7-strings.json` 含 68 条键 × 7 语言，单测校验 0 缺失）
  - [x] `xcodebuild test` 全绿（`Module7Tests` 19/19 + `DrawerAndTransitionTests` 19/19 + `UserFoldersTests` 14/14 + `OctoberBackupTests` 11/11，共 63/63 全过，0 失败）
  - [x] iOS 26.5 Simulator 渲染截图逐张视觉复核通过（浅/深色两段式网页登录浮条与云历史异常条、PRO/MAX 下载并发选择 Sheet、评论关闭横幅/空态与批量选择页 GIF/已下载/部分下载角标卡）
- **落地文件**：
  - 新增：`Shaft-iOS/Account/PixivWebSession.swift`、`Shaft-iOS/History/HistoryUploadPayload.swift`、`Shaft-iOS/Download/DownloadConcurrencyPolicy.swift`、`Shaft-iOS/Detail/ArtworkTitleSearch.swift`、`Shaft-iOS/Localization/Module7Strings.swift`、`Shaft-iOS/Localization/module7-strings.json`、`scripts/sync-module7-strings.py`、`Shaft-iOSTests/Module7Tests.swift`
  - 更新：`Shaft-iOS/Discover/WebDiscoveryView.swift`、`Shaft-iOS/More/MoreView.swift`、`Shaft-iOS/More/SettingsView.swift`、`Shaft-iOS/More/AppSettingsStore.swift`、`Shaft-iOS/Backup/BackupPreferenceSchema.swift`、`Shaft-iOS/Home/HomeView.swift`、`Shaft-iOS/History/HistoryCloud.swift`、`Shaft-iOS/History/HistoryStore.swift`、`Shaft-iOS/History/HistoryView.swift`、`Shaft-iOS/LoginView.swift`、`Shaft-iOS/Routing/AppRoute.swift`、`Shaft-iOS/Routing/RouteHost.swift`、`Shaft-iOS/Search/SearchView.swift`、`Shaft-iOS/PixivAPI/PixivModels.swift`、`Shaft-iOS/Common/InteractionStore.swift`、`Shaft-iOS/Common/BookmarkFeedback.swift`、`Shaft-iOS/Detail/IllustDetailView.swift`、`Shaft-iOS/Detail/NovelDetailView.swift`、`Shaft-iOS/Detail/CommentsView.swift`、`Shaft-iOS/Detail/UserListsViews.swift`、`Shaft-iOS/ComicReader/ComicReaderView.swift`、`Shaft-iOS/Snapshot/ArtworkSnapshotStore.swift`、`Shaft-iOS/Snapshot/ArtworkSnapshotViews.swift`、`Shaft-iOS/Download/DownloadManager.swift`、`Shaft-iOS/Download/BulkSelectView.swift`、`Shaft-iOS/BookmarkLibrary/BookmarkShelfFetcher.swift`、`Shaft-iOS/BookmarkLibrary/BookmarkMirrorDatabase.swift`、`Shaft-iOS/BookmarkLibrary/BookmarkMirrorService.swift`、`Shaft-iOS.xcodeproj/project.pbxproj`

### 模块 8　发现页新增榜单

发现页五栏分别保留 4、5、5、5、3 个入口。「精选」按高收藏率、精选动图、精选连载、精选小说排序。「时间」首项是新锐黑马榜。单图和图集移至「标签」，「作品」中的原榜单继续独立提供。

| 榜单 | 接口 | 筛选 | 排序 |
|---|---|---|---|
| 精选动图 | `/v1/discover/ugoira-works` | `scope=all/recent` | 服务端默认 |
| 精选连载 | `/v1/discover/series-works` | `kind=manga/novel` | `sort=popular/recent` |
| 精选小说 | `/v1/discover/novel-works` | `length=all/short/medium/long` | `sort=popular/recent` |
| 新锐黑马 | `/v1/discover/rising-works` | `window=30d/90d` | 服务端默认 |

- 四榜复用 `VaultFeed` 和 `RankAccessHost`。启用权益限制时默认页可预览，切换非默认筛选、排序和继续翻页需要 MAX。
- 首屏显示总数与安全封面，筛选条随滚动吸顶。连载卡按类型打开漫画或小说系列，头像进入作者页。
- 在 iOS 26.5 模拟器以全年龄条件验证 16 种筛选组合和四榜默认页的第二页，使用 `DiscoveryV3Tests` 覆盖路径、权益、数据类型、系列去重和封面分级。

### 模块 9　审美引力星图

- 从「发现 → 标签」、珍藏库首页或标签详情进入。星图受 MAX 权益控制。`/v1/tags/related` 提供共现关系，`/v1/tags/suggest` 提供双语搜索和缩略图。
- iOS 使用近 30 天的浏览记录、收藏镜像及固定和搜索过的标签计算个人星域。迷雾记录按账号保留。网络不可用时可从本机共现记录生成星图。
- `Discover/Constellation` 使用 MTKView 和 Metal 批量绘制轨道、星体与标签，缓存星云背景、文字和缩略图。拖动、缩放与跃迁时请求屏幕最高刷新率。支持雷达、双星磁吸、翻牌和交集作品流。
- 珍藏库双标签交集与 Pixiv 搜索各自保留翻页位置，合并时过滤和去重。可以保存兴趣频道或进入 Pixiv 深度搜索。
- `ConstellationTests` 覆盖共现图、账号隔离、手势物理、双来源分页、频道保存和界面渲染。以「星空 × 風景」验证真实交集首屏与翻牌。七种语言由 `scripts/sync-discovery-v3.py` 同步。
- `testOrbitFramePacingDuringDrag` 在包含 16 颗卫星的样例星图上回放 3 秒拖动。iPhone 15 Pro Max 真机 Debug 构建通过 Metal `presentedTime` 记录到 343 帧，首尾相隔 2.984 秒，平均 114.6 fps，帧间隔 P95 为 8.34 毫秒，最长 58.35 毫秒。这组数据只覆盖样例星图的拖动，不包含在线加载和缩略图解码。

**2026-12-31 回归记录**　iPhone 17 Pro 模拟器（iOS 26.5）运行 `Shaft-iOSTests`，344 项通过，0 项失败，0 项跳过。两个新增 Android 字符串文件共 78 个键，七种语言均已覆盖。视觉检查使用 iOS 模拟器截图，尚未进行双端截图的逐像素差异比较。
