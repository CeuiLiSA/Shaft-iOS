# Pixiv-Shaft → Shaft-iOS 近期大块业务功能移植路线图（2026-12）

> **同步基线**
> - **Shaft-iOS 基线提交**：`fdc4477`（2026-12-16，`feat(port): 移植发现榜单与 Shaft珍藏库 V3、画单分组及白名单标签`）
> - **Pixiv-Shaft 参考 HEAD**：`cba3661c6`（2026-12-28，Android `classic` 分支）
> - **移植原则**：业务逻辑、API 契约、数据结构、交互状态与 UI 排版按 Pixiv-Shaft **1:1 像素级还原**；在导航栏、浮层胶囊、滚动边缘、分段控件等适合发挥 iOS 平台特性的位置保留 **iOS 原生特效**（iOS 26+ 液态玻璃 `glassEffect` / `GlassEffectContainer` / `nativeScrollEdges(.soft)` / 原生触控与系统控件）。
> - **推进方式**：每次会话只完整实现、编译验证并单测验收 **1 个大模块**，完成后勾选下方进度并记录提交/验证结果。

---

## 总览进度

| # | 模块名称 | Android 对应提交 | 预估规模 | 状态 |
|---|---|---|---|---|
| 1 | **画师专区（Artist Hub）+ 珍藏库离散漫游排序与刷新 Seed** | `5416959a2`, `974f62b9c`, `e2d794f25` | 中大（~5k LOC） | ✅ 已完成（2026-12-28） |
| 2 | **3D 拟物化统一自定义文件夹系统（画师 / 画单 / 收藏标签云端分组）** | `633d5e366`, `a3ec50999` | 超大（~11k LOC） | ⬜ 待开始 |
| 3 | **Pixiv V3 插画 / 漫画投稿工作台与一级详情预览** | `68b0fc4d4`, `7e92bf4e5`, `bd8c1b335` | 超大（~11.5k LOC） | ✅ 已完成（2026-12-28） |
| 4 | **首页侧边栏重做与自定义增减 / 固定 / 排序** | `8effa3f29`, `8ffcc07d2` | 中（~2.7k LOC） | ⬜ 待开始 |
| 5 | **一级详情页多风格 Metal Shader 翻页动画（AGSL → Metal）** | `8267a2ada`, `1dcf9e37d`, `1b54a7105` | 中（~2k LOC） | ⬜ 待开始 |
| 6 | **可拖拽交互的 Shaft 3D 开发者工牌页（关于页联动主题色挂绳）** | `8b38986d0`, `367240391` | 中大（~3.8k LOC） | ⬜ 待开始 |
| 7 | **网页登录两段式校验 + 云历史同步加固与邮箱恢复 + 近期体验细节集群** | `62477ab10..8bbacce69`, `9cc72ac67`, `3e5377546..ea9f5209f`, `e6a92aed4`, `22e168788`, `a975385fa`, `1f69fc5e2`, `f879525a9`, `930cb5f2e`, `70ce8b3f8` | 中大（多点整合） | ⬜ 待开始 |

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

### 模块 2：3D 拟物化统一自定义文件夹系统
- **Android 提交**：`633d5e366`、`a3ec50999`
- **核心业务与 API**：
  - 云端真源 `https://pixshaft.com/v1/folders*`（9 个 REST 端点，Auth V2 Bearer 鉴权 + 每请求 `uid` 防串号），本地 SQLite 只读镜像缓存（多账号严格隔离，退号/删号同步清理）
  - 统一承载 3 类对象：`artist`（已关注画师）、`artlist`（画单）、`bookmark_tag`（收藏标签，区分 `pixiv` 与 `mirror` 来源路由）
  - 批量增删 150 条分片（先删后增）、幂等创建 `requestId`、404 自动收敛、换文件夹保留原始 `addedAt` 与预览快照
- **1:1 UI 与 iOS 平台特效**：
  - `SkeuomorphicFolderView` 与 `MiniSkeuomorphicFolderIcon`：224×176+20 经典比例、9 套颜色预设 + 3 种材质（实色 / 磨砂玻璃 / 哑光）、1/240s 半隐式欧拉弹簧引擎、-15° 轻按窥视 / -64° 3D 翻盖展开与 5 张封面卡片扇形散开物理动效、0° 回弹碰撞、动态光照与 WCAG ≥ 4.5:1 自动对比度文字
  - 页面与弹窗：`FoldersView`（单展开协调、4 种排序、空态交互演示与 4 个快捷预设）、`FolderDetailView`（顶部 3D Hero + 类型分段 + 搜索 + 撤销移除）、创建/编辑外观 Sheet（实时 3D 预览）、单条目加入多文件夹 Sheet、文件夹批量添加内容 Sheet、关注库文件夹筛选 Sheet
  - 全站入口联动：侧边栏、个人主页、关注库 3D 书架与卡片标签徽章、收藏库/收藏标签页、画单列表与详情
  - **iOS 平台特效保留**：磨砂材质文件夹与悬浮工具条结合 iOS 液态玻璃质感、原生 Sheet 过渡与 Haptics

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

### 模块 4：首页侧边栏重做与自定义增减 / 固定 / 排序
- **Android 提交**：`8effa3f29`、`8ffcc07d2`
- **核心业务与数据**：
  - 6 个分区 × 完整入口目录（含投稿、文件夹、开发者私聊反馈等），支持最多固定 8 个「常用入口」（默认：插画收藏 / 浏览记录 / 下载管理 / 设置）
  - 增量 JSON 持久化配置（`quick` / `order` / `hidden`），与设置备份兼容，新版本新增入口自动保持前向兼容插位
- **1:1 UI 与 iOS 平台特效**：
  - 顶部账号卡片 ↔ 编辑态顶栏无缝切换（无跳动）、4 列（窄屏/大字 2 列）非对称圆角（17/17/17/7）快捷磁贴网格、分组相连分段卡片（外圆角 20 / 内圆角 5）、编辑态隐藏区与重置恢复默认、长按拖拽排序与滑入级联揭幕动效
  - 同步接入设置 → 外观「自定义侧边栏」独立页面与 iPad 侧边栏联动
  - **iOS 平台特效保留**：侧栏容器与悬浮编辑顶栏结合 iOS 原生材质 / 液态玻璃与原生触感反馈

---

### 模块 5：一级详情页多风格 Metal Shader 翻页动画
- **Android 提交**：`8267a2ada`、`1dcf9e37d`、`1b54a7105`
- **核心业务与着色器**：
  - 6 种风格（默认 `MELT` 液态溶变、`PRISM` 棱镜折光、`RIPPLE` 水波涟漪、`PAGE_CURL` 3D 仿真卷页、`LUMA_BLOOM` 胶片光融、`NONE` 默认平移）
  - 将 Android `IllustDetailShaders.kt` 的 5 套 AGSL 着色器算法 1:1 移植为 iOS **Metal `.metal` Shader**（通过 SwiftUI `ShaderLibrary` / `.layerEffect` + 交互式水平翻页容器驱动，并遵循 `accessibilityReduceMotion` 降级）
  - 入口置于一级详情页右上角「更多」菜单（`翻页动画 · 当前风格`，即时热切换）以及 设置 → 浏览与查看

---

### 模块 6：可拖拽交互的 Shaft 3D 开发者工牌页
- **Android 提交**：`8b38986d0`、`367240391`
- **核心业务与 3D 物理**：
  - 1:1 移植 `LanyardPhysics`（XPBD 4 节挂绳 + 刚体工牌、1/960s 子步、抛甩抓取与点击翻面）、`LanyardGeometry`（72 采样 Centripetal Catmull-Rom 织带网格 + 圆角带孔工牌 + 金属环与夹扣）
  - Metal / SceneKit 3D 渲染：4 种表面工艺（全息衍射光栅+Voronoi 碎片+微闪粉 / 光泽 / 金属 / 哑光）、1024×1440 正反面工牌纹理与主题色联动编织挂绳纹理
  - 关于页新增「开发者」入口卡片及点击应用图标彩蛋入口，顶部/底部悬浮控制栏保留 iOS 液态玻璃效果

---

### 模块 7：网页登录两段式校验 + 云历史同步加固与邮箱恢复 + 近期体验细节集群
- **网页登录与账号管理**（`62477ab10..8bbacce69`, `9cc72ac67`, `d6b326f74`）：
  - `PixivWebLoginSheet` 升级为可收起两段式校验与完成浮条、落库前 UID/会话有效性校验拦截串号、自动提取 CSRF、无限重定向检测与按域清理 `WKWebsiteDataStore`、账号管理长按失效胶囊按域清空 Web 登录态、试验性设置伪失效调试入口
- **云历史同步加固与邮箱恢复**（`3e5377546..ea9f5209f`）：
  - 多账号云历史会话严格隔离、入队快照清洗与死信隔离、`work-meta` 轻量核验补传、持久化 `viewer_state` 重放模式、同步异常弹窗新增「用邮箱验证码恢复」入口、重访原位更新时间暂缓重排防闪跳
- **近期体验与业务细节**：
  - 外观设置新增「隐藏底栏文字」开关（`e6a92aed4`）
  - 识别作者关闭评论状态并隐藏评论输入与回复入口（`22e168788`）
  - 作品详情与漫画阅读器支持点击标题搜同系列/全标题（`a975385fa`）
  - 同时下载并发数收敛并接入 PRO/MAX 会员分档门控（`1f69fc5e2`）
  - 收藏与关注全面统一「按下 → 松手」两段式触感（`f879525a9`）
  - 批量选择页作品卡片补充已下载与部分下载角标（`930cb5f2e`）
  - 关注超过 5000 位时镜像不再永远停在「补齐中」（`70ce8b3f8`）
