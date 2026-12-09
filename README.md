<div align="center">

<picture>
  <source media="(prefers-color-scheme: dark)" srcset="Shaft-iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-Dark.png">
  <img src="Shaft-iOS/Assets.xcassets/AppIcon.appiconset/AppIcon-Light.png" alt="Shaft" width="112">
</picture>

# Shaft for iOS

**[Pixiv-Shaft](https://github.com/CeuiLiSA/Pixiv-Shaft) 的原生 iOS / iPadOS 版本**<br>
插画、漫画、小说、榜单、本地收藏库，用 SwiftUI 一比一移植

<br>

[![iOS 18+](https://img.shields.io/badge/iOS-18.0%2B-000000?style=for-the-badge&logo=apple&logoColor=white)](#构建)
[![Swift](https://img.shields.io/badge/Swift-SwiftUI-F05138?style=for-the-badge&logo=swift&logoColor=white)](#技术栈)
[![iPhone | iPad](https://img.shields.io/badge/iPhone%20%7C%20iPad-0395FF?style=for-the-badge&logo=apple&logoColor=white)](#平板)

[![Last Commit](https://img.shields.io/github/last-commit/CeuiLiSA/Shaft-iOS?style=flat-square)](https://github.com/CeuiLiSA/Shaft-iOS/commits/main)
[![Code Size](https://img.shields.io/github/languages/code-size/CeuiLiSA/Shaft-iOS?style=flat-square)](https://github.com/CeuiLiSA/Shaft-iOS)
![Languages](https://img.shields.io/badge/i18n-7%20languages-8e7cff?style=flat-square)
![Image enhancement](https://img.shields.io/badge/image%20enhancement-ncnn-3ddc84?style=flat-square)

<sub>简体中文 · 繁體中文 · English · 日本語 · 한국어 · Русский · Türkçe</sub>

</div>

> [!NOTE]
> 本项目是 [Pixiv](https://www.pixiv.net) 的非官方第三方客户端，与 pixiv Inc. 无关。站内插画、漫画与小说的版权归各自作者或 Pixiv 所有。

## 界面截图

以下截图来自 iPhone 15 Pro Max 真机的白天模式。

<table>
<tr>
<td width="33%" align="center" valign="top"><img src="docs/screenshots/iphone15-pro-max-recommend.webp" alt="首页的插画推荐流和今日排行榜入口" width="240"><br><sub>插画推荐</sub></td>
<td width="33%" align="center" valign="top"><img src="docs/screenshots/iphone15-pro-max-discover.webp" alt="发现页中的漫画、小说、Pixivision 与热度标签" width="240"><br><sub>发现</sub></td>
<td width="33%" align="center" valign="top"><img src="docs/screenshots/iphone15-pro-max-ranking.webp" alt="可切换插画、漫画和小说的排行榜" width="240"><br><sub>排行榜</sub></td>
</tr>
<tr>
<td align="center" valign="top"><img src="docs/screenshots/iphone15-pro-max-search.webp" alt="风景关键词的插画搜索结果" width="240"><br><sub>搜索结果</sub></td>
<td align="center" valign="top"><img src="docs/screenshots/iphone15-pro-max-search-filter.webp" alt="插画搜索的匹配方式、排序、投稿时间和分辨率筛选" width="240"><br><sub>搜索筛选器</sub></td>
<td align="center" valign="top"><img src="docs/plaza/screenshots/iphone15-pro-max-plaza.webp" alt="广场里的话题栏、帖子与发帖按钮" width="240"><br><sub>广场</sub></td>
</tr>
<tr>
<td align="center" valign="top"><img src="docs/screenshots/iphone15-pro-max-detail.webp" alt="插画详情页中的作品、作者以及下载与收藏按钮" width="240"><br><sub>插画详情</sub></td>
<td align="center" valign="top"><img src="docs/screenshots/iphone15-pro-max-novel-detail.webp" alt="小说详情页中的封面、作者、简介与阅读入口" width="240"><br><sub>小说详情</sub></td>
<td align="center" valign="top"><img src="docs/screenshots/iphone15-pro-max-user-profile.webp" alt="用户主页中的头像、关注按钮和作品标签栏" width="240"><br><sub>用户主页</sub></td>
</tr>
</table>

## 功能

<table>
<tr>
<td width="50%" valign="top">

#### 🎯 浏览与发现
推荐流（插画 / 漫画 / 小说）、官网 R-18 推荐补充、今日榜单、热门标签，发现页的各类榜单与标签货架，以及原生版的「官网发现」（全部 / 全年龄 / R-18）。

#### 🔍 搜索
多种排序与筛选，搜索历史，一键置顶标签组合。没有 Premium 的账号可以借用会话按热度排序。

#### 🖼️ 作品详情与看图
多页作品可以折叠或展开，动图直接播放，全屏看图自动加载原图并支持双指缩放；作品卡片菜单和「稍后再看」可以开幻灯片播放。标签原文的亮度可以单独调。插画列表支持瀑布流、方格、齐行和单列，卡片爱心可随时显示或隐藏。

#### 📥 下载
按「默认图片清晰度」存入相册。动图导出为 GIF。批量队列与详情按钮共用进度，可按作品暂停、继续和重试；已保存页不会重复下载。图片断流阈值可设置，静默重试最多一次，提示消息可分类关闭。剩余空间不足时整体暂停。

</td>
<td width="50%" valign="top">

#### 📚 本地收藏库
插画、小说收藏和关注都镜像到本地 SQLite：倒序、按标签 / 作者 / 年份筛选、多关键词检索（纯数字可直接查作品或画师 ID）。首次同步期间就能进库浏览。

#### 📖 小说与漫画阅读器
翻页 / 滚动两种模式，7 套配色，每套配色的字色独立记忆，可跟随系统暗色，单手翻页。**朗读**支持高亮跟读、自动翻页、锁屏控制。漫画支持翻页和条漫两种模式。

#### 💬 交流
聊天室（公屏 / 私信）、广场（发帖、评论、表情与贴纸回应、九宫格图片直传），以及共享贴纸系统。

#### 🛡️ 其他
屏蔽标签 / 画师 / 作品，AI 作者豁免及逐条启停，应用锁，WebDAV 与本地文件备份恢复，稍后再看，浏览历史，App 推荐计划，图片代理，七种界面语言，深浅主题。

</td>
</tr>
</table>

### 平板

窗口宽度 ≥ 600pt 时切换到平板排版。分屏或台前调度把窗口缩窄后，会自动回到手机排版。

- **侧边导航栏**：88pt 宽，取代底部标签栏，并提供「收藏 / 下载」快捷入口。
- **自适应瀑布流**：保持卡片的物理尺寸，按内容宽度增加列数。
- **作品舞台**：横屏时作品固定在左侧，右侧信息栏单独滚动；竖屏时上下排布；背景使用作品的模糊色。

## 与 Android 版的关系

Shaft for iOS 跟随 [Pixiv-Shaft](https://github.com/CeuiLiSA/Pixiv-Shaft) 的功能演进，逐个功能**像素级移植**：

- 以 Android 当前源码为基准：dp → pt、sp → 默认字号下的 pt，对齐布局数值、字重、行高与动效时长。
- 复用 Montserrat 400–800 真实字重与原始矢量路径，中文走系统字体回退。
- 七种语言的文案直接从 Android `values-*` 同步，不另写翻译。
- 源码里的注释标注了对应的上游类与 issue 编号（如 `#1087`、`pixez#1361`），方便对照。
- 仅 Android 才有的能力（预测性返回、抽屉、Glide / WebView 相关修复等）不移植；iOS 没有对应能力的功能会注明跳过原因。

各模块的移植基准、尺寸对照和验收截图见 [专题文档](#专题文档)。

## 构建

**环境**：Xcode 27（最低部署目标 iOS 18.0）。AI 图片增强使用工程内附带的 ncnn 静态库和 Android 模型，构建无需安装 SPM 或 CocoaPods 依赖。

```sh
git clone https://github.com/CeuiLiSA/Shaft-iOS.git
cd Shaft-iOS
open Shaft-iOS.xcodeproj    # 选择 Shaft-iOS scheme，运行到模拟器或真机
```

语言引导页的背景动画用到 Metal 着色器。如果首次编译报缺少 Metal 工具链，执行：

```sh
xcodebuild -downloadComponent MetalToolchain
```

命令行编译与单元测试：

```sh
xcodebuild -project Shaft-iOS.xcodeproj -scheme Shaft-iOS \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' build

xcodebuild test -project Shaft-iOS.xcodeproj -scheme Shaft-iOS \
  -destination 'platform=iOS Simulator,name=iPhone 17 Pro' \
  -only-testing:Shaft-iOSTests
```

真机运行需要在 *Signing & Capabilities* 里换成自己的 Team 和 Bundle Identifier。

## 技术栈

| | |
|---|---|
| UI | SwiftUI 为主；小说阅读器排版用 UIKit + TextKit 1 |
| 状态 | Observation（`@Observable`、`@MainActor`） |
| 本地库 | SQLite actor（收藏 / 关注镜像，keyset 分页） |
| 网络 | URLSession，Pixiv OAuth 2.0 (PKCE)，Keychain 存令牌 |
| 媒体 | AVSpeechSynthesizer 朗读、Now Playing / 远程控制，Photos 保存，动图 GIF 编码 |
| 本地化 | 自有 `LocalizedKey` + `LocalizedStrings`，运行时可切换语言 |

## 项目结构

```
Shaft-iOS/
├── Home/  Recommend/  Discover/  Ranking/  WhatsNew/   首页各 tab、榜单、发现页
├── Detail/                                            作品 / 小说 / 用户详情，看图，平板作品舞台
├── Search/  Prime/                                    搜索、置顶标签、热度标签
├── BookmarkLibrary/                                   本地收藏库与关注库（SQLite 镜像）
├── NovelReader/  ComicReader/  Slideshow/             阅读器、朗读、幻灯片
├── Download/  History/  WatchLater/  Mute/            下载队列、历史、稍后再看、屏蔽
├── Chat/  Plaza/  Sticker/  Referral/                 聊天室、广场、贴纸、推荐计划
├── PixivAPI/  PixivOAuth/  Routing/                   接口、登录、路由
├── Onboarding/  Localization/  More/  Common/         引导、七语言文案、设置、通用组件
Shaft-iOSTests/                                        单元测试与渲染测试
docs/                                                  各模块的移植说明与验收截图
scripts/                                               资源 / 文案同步与工程文件注册脚本
```

## 开发约定

- **新文件要注册进工程**：工程文件由人工维护，新增的 Swift 文件需要登记到 `project.pbxproj`，可参考 `scripts/register-*.py`。
- **文案**：在 `LocalizedKey` 加 case，并在 `LocalizedStrings` 七种语言里都补上；优先从 Android 资源同步（参考 `scripts/sync-*-strings.py`）。
- **视觉**：以 Android V3 设计规范为准。验收要覆盖深浅主题、320pt 窄屏、长文案和系统大字体，触控区域不小于 44pt。
- **滚动边缘**使用 [NativeScrollEdges.swift](Shaft-iOS/Common/NativeScrollEdges.swift) 统一指定系统 `.soft`。系统导航栏沿用 SwiftUI 导航栈，自定义栏通过 `safeAreaBar` 让内容滚到栏后。直接持有 UIKit 滚动视图的页面用公开的 Scroll Edge API 绑定实际滚动视图。首项和末项的避让由安全区与滚动内容边距承担。iOS 18 使用原生安全区布局。 [Apple 滚动视图规范](https://developer.apple.com/design/human-interface-guidelines/scroll-views)
- **提交信息**：`feat(scope): 中文描述`，与上游保持一致。

## 专题文档

| 模块 | 说明 |
|---|---|
| [发现页 · 交流与分享](docs/discover-social/README.md) | 入口卡片的布局断点、插图复现、配色推导 |
| [广场](docs/plaza/README.md) | 发帖、图片直传、回应，与 Android 渲染基准的逐项对照 |
| [贴纸系统](docs/stickers/README.md) | 共享贴纸仓库、选择器尺寸、聊天与广场两条链路 |
| [2026-10 Android 功能同步](docs/android-sync-2026-10/README.md) | 近一周功能、备份互通范围、平台差异与验证记录 |
| [App 推荐计划](docs/referral/README.md) | 页面结构、弹窗、服务端状态与验证边界 |

<br>

<div align="center">
<sub>Android 版 → <a href="https://github.com/CeuiLiSA/Pixiv-Shaft">CeuiLiSA/Pixiv-Shaft</a> · 官网 → <a href="https://pixshaft.com">pixshaft.com</a></sub>
</div>
