import SwiftUI

struct HomeView: View {
    @Bindable var auth: AuthViewModel
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection
#if DEBUG
    @Environment(\.homeShellPreview) private var isPreview
    @Environment(\.homeRankingPreview) private var rankingPreview
#endif
    @AppStorage("home_last_tab") private var lastTab: HomeTab = .recommend
    @State private var settings = AppSettingsStore.shared
    @State private var selection: HomeTab
    @State private var drawerOpen = false
    @State private var drawerAccountInfo: BorrowedRemoteConfig?
    @State private var recommendPath = NavigationPath()
    @State private var discoverPath = NavigationPath()
    @State private var whatsNewPath = NavigationPath()
    @State private var referralLink = ReferralLinkStore.shared
    @State private var artlistLinks = ArtlistChanges.shared
    @State private var downloads = DownloadManager.shared
    /// Tabs the tablet rail has shown at least once. Stacks are built on first
    /// visit (like TabView / upstream lazyData) and then kept alive for their state.
    @State private var visitedTabs: Set<HomeTab> = []

    init(auth: AuthViewModel) {
        self.auth = auth
        let last = UserDefaults.standard.string(forKey: "home_last_tab").flatMap(HomeTab.init(rawValue:))
        _selection = State(initialValue: HomeTab.starting(at: AppSettingsStore.shared.navigationInitPosition,
                                                         last: last ?? .recommend))
    }

    var body: some View {
        GeometryReader { geo in
            // 平板（设备最小边 ≥ 600）且窗口可用宽度 ≥ 600：88pt 侧边导航栏代替底栏（#1087）。
            // 分屏 / 台前调度窄窗口时回到手机排版。
            let rail = AdaptiveStaggerColumns.isTablet && geo.size.width >= 600
            Group {
                if rail {
                    railShell
                } else {
                    TabView(selection: $selection) {
                        ForEach(tabs) { tab in
                            navStack(tab, rail: false)
                                .tabItem {
                                    if settings.bottomBarHideLabels {
                                        Image(systemName: tab.systemImage)
                                            .accessibilityLabel(title(for: tab))
                                    } else {
                                        Label(title(for: tab), systemImage: tab.systemImage)
                                    }
                                }
                                .tag(tab)
                        }
                    }
                    .nativeScrollEdges(.bottom)
                }
            }
            .allowsHitTesting(!drawerOpen)
            .accessibilityHidden(drawerOpen)
            .simultaneousGesture(edgeOpenGesture(width: geo.size.width),
                                 including: currentPathIsEmpty ? .all : .none)
            .overlay {
                if drawerOpen {
                    drawer(in: geo)
                }
            }
        }
        // 「收藏库已就绪」的一次性引导卡片：点「去看看」推到当前 tab 的栈上。
        .bookmarkMirrorReadyBanner { route in pushOnSelectedTab(route) }
        // 收藏镜像引擎跟着登录态活着：已注册的书架会从上次落盘的断点续上（幂等）。
        .task {
            if !usesPreviewData { await BookmarkMirrorService.shared.start() }
        }
        // 下载因剩余空间不足整体暂停时的一次性提示（pixez#1361），任何页面都能看到。
        .overlay(alignment: .bottom) {
            if let notice = downloads.lowStorageNotice {
                Text(String(format: l10n.t(.downloadPausedLowStorage),
                            ByteCountFormatter.string(fromByteCount: notice.freeBytes, countStyle: .file)))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .multilineTextAlignment(.center)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(.black.opacity(0.80), in: .rect(cornerRadius: 16))
                    .padding(.horizontal, 24)
                    .padding(.bottom, 96)
                    .transition(.opacity)
                    .allowsHitTesting(false)
                    .task(id: notice.id) {
                        // Toaster.showLong
                        do { try await Task.sleep(for: .seconds(3.5)) } catch { return }
                        withAnimation { downloads.consumeLowStorageNotice(notice.id) }
                    }
            }
        }
        .animation(.easeInOut(duration: 0.2), value: downloads.lowStorageNotice)
        .onChange(of: selection, initial: true) { _, tab in lastTab = tab }
        .onChange(of: auth.token?.user?.id) { _, _ in drawerAccountInfo = nil }
        .onAppear { openPendingReferral() }
        .onChange(of: referralLink.pendingCode) { _, _ in openPendingReferral() }
        .onChange(of: artlistLinks.pendingLink, initial: true) { _, id in
            if let id {
                artlistLinks.pendingLink = nil
                pushOnSelectedTab(.artlistDetail(id))
            }
        }
    }

    private func pushOnSelectedTab(_ route: AppRoute) {
        if drawerOpen { setDrawer(false) }
        switch selection {
        case .recommend: recommendPath.append(route)
        case .discover: discoverPath.append(route)
        case .whatsNew: whatsNewPath.append(route)
        }
    }

    private var tabs: [HomeTab] { HomeTab.ordered(settings.bottomBarOrder) }

    private var usesPreviewData: Bool {
#if DEBUG
        isPreview
#else
        false
#endif
    }

    private var drawerAnimation: Animation {
        reduceMotion ? .easeOut(duration: 0.12) : .easeOut(duration: 0.25)
    }

    private func setDrawer(_ open: Bool) {
        withAnimation(drawerAnimation) { drawerOpen = open }
    }

    private func drawer(in geo: GeometryProxy) -> some View {
        let shape = UnevenRoundedRectangle(bottomTrailingRadius: 28, topTrailingRadius: 28)
        return ZStack(alignment: .leading) {
            Color.black.opacity(0.32)
                .contentShape(.rect)
                .onTapGesture { setDrawer(false) }
                .transition(.opacity)
                .accessibilityHidden(true)

            HomeDrawer(user: auth.token?.user, accountInfo: drawerAccountInfo, onSelect: { route in
                guard drawerOpen else { return }
                withAnimation(drawerAnimation, completionCriteria: .logicallyComplete) {
                    drawerOpen = false
                } completion: {
                    guard !drawerOpen, currentPathIsEmpty else { return }
                    pushOnSelectedTab(route)
                }
            }, onDismiss: { setDrawer(false) })
            .task(id: auth.token?.user?.id) {
                guard !usesPreviewData, let uid = auth.token?.user?.id else { return }
                let info = await BorrowedSearchRemoteConfig.shared.accountInfo(uid: uid)
                guard !Task.isCancelled, auth.token?.user?.id == uid else { return }
                drawerAccountInfo = info
            }
            .padding(.top, geo.safeAreaInsets.top)
            .padding(.bottom, geo.safeAreaInsets.bottom)
            .padding(.leading, geo.safeAreaInsets.leading)
            .frame(width: min(296 + geo.safeAreaInsets.leading, geo.size.width - 24))
            .frame(maxHeight: .infinity)
            .background(Theme.v3Bg)
            .clipShape(shape)
            .shadow(color: .black.opacity(0.18), radius: 12, x: layoutDirection == .leftToRight ? 4 : -4)
            .simultaneousGesture(DragGesture().onEnded { value in
                let horizontal = leadingTranslation(value.translation.width)
                if horizontal < -45, -horizontal > abs(value.translation.height) {
                    if AppSettingsStore.shared.hapticGesturesEnable { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
                    setDrawer(false)
                }
            })
            .transition(reduceMotion ? .opacity : .move(edge: .leading))
        }
        .ignoresSafeArea()
    }

    private func edgeOpenGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 18).onEnded { value in
            let horizontal = leadingTranslation(value.translation.width)
            let edgeDistance = layoutDirection == .leftToRight ? value.startLocation.x : width - value.startLocation.x
            if currentPathIsEmpty, edgeDistance <= 24, horizontal > 45,
               horizontal > abs(value.translation.height) {
                if AppSettingsStore.shared.hapticGesturesEnable { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
                setDrawer(true)
            }
        }
    }

    private func leadingTranslation(_ distance: CGFloat) -> CGFloat {
        layoutDirection == .leftToRight ? distance : -distance
    }

    private func openPendingReferral() {
        if let code = referralLink.consume() { pushOnSelectedTab(.referral(code: code)) }
    }

    /// Tablet shell: rail + the three tab stacks kept alive side by side (only the
    /// selected one is visible), so switching tabs keeps each stack's state.
    private var railShell: some View {
        HStack(spacing: 0) {
            // The rail belongs to the home shell only: pushed pages (a work, a
            // profile…) take the whole window, like upstream's separate activities.
            if currentPathIsEmpty {
            HomeNavigationRail(
                selection: selection,
                tabs: tabs,
                hideLabels: settings.bottomBarHideLabels,
                onMenu: { setDrawer(true) },
                onSelect: { selection = $0 },
                onBookmarks: {
                    let uid = BookmarkMirrorService.loggedInUid()
                    if uid > 0 { pushOnSelectedTab(.userBookmarks(userId: uid)) }
                },
                onDownloads: { pushOnSelectedTab(.downloads) }
            )
            .transition(.move(edge: .leading).combined(with: .opacity))
            }
            ZStack {
                ForEach(tabs.filter { visitedTabs.contains($0) || $0 == selection }) { tab in
                    navStack(tab, rail: true)
                    .opacity(selection == tab ? 1 : 0)
                    .allowsHitTesting(selection == tab)
                    .accessibilityHidden(selection != tab)
                }
            }
        }
        .environment(\.homeRailMode, true)
        .animation(.easeInOut(duration: 0.2), value: currentPathIsEmpty)
        .onAppear { visitedTabs.insert(selection) }
        .onChange(of: selection) { _, tab in visitedTabs.insert(tab) }
    }

    private var currentPathIsEmpty: Bool {
        switch selection {
        case .recommend: return recommendPath.isEmpty
        case .discover: return discoverPath.isEmpty
        case .whatsNew: return whatsNewPath.isEmpty
        }
    }

    @ViewBuilder
    private func navStack(_ tab: HomeTab, rail: Bool) -> some View {
        switch tab {
        case .recommend: navStack(tab, path: $recommendPath, rail: rail) { RecommendView() }
        case .discover: navStack(tab, path: $discoverPath, rail: rail) { DiscoverView() }
        case .whatsNew: navStack(tab, path: $whatsNewPath, rail: rail) { WhatsNewView() }
        }
    }

    @ViewBuilder
    private func navStack<Content: View>(
        _ tab: HomeTab,
        path: Binding<NavigationPath>,
        rail: Bool,
        @ViewBuilder content: @escaping () -> Content
    ) -> some View {
        NavigationStack(path: path) {
            Group {
#if DEBUG
                if rankingPreview, tab == .recommend {
                    RecommendedWorksView(vm: Self.previewRanking, loadsOnAppearance: false)
                } else if usesPreviewData {
                    Theme.v3Bg
                } else {
                    content()
                }
#else
                content()
#endif
            }
                .navigationTitle(navTitle(for: tab))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    // 宽窗口：菜单入口在侧栏里，标题行不再放它。
                    if !rail {
                        ToolbarItem(placement: .topBarLeading) {
                            Button { setDrawer(true) } label: {
                                MyAvatarView(userId: auth.token?.user?.id, size: 30)
                            }
                            .accessibilityLabel(l10n.t(.railOpenMenu))
                            .accessibilityIdentifier("home-open-drawer")
                        }
                    }
                    ToolbarItem(placement: .topBarTrailing) {
                        NavigationLink(value: AppRoute.search) {
                            Image(systemName: "magnifyingglass")
                        }
                        .accessibilityLabel(l10n.t(.searchTitle))
                    }
                }
                .registerRoutes(auth: auth)
        }
        .environment(\.pushRoute, RoutePusher { path.wrappedValue.append($0) })
    }

#if DEBUG
    private static var previewRanking: RecommendViewModel {
        let model = RecommendViewModel()
        model.rankingIllusts = (1...6).compactMap { id in
            try? JSONDecoder().decode(Illust.self, from: Data("""
                {"id":\(id),"title":"Ranking work \(id)","type":"illust"}
                """.utf8))
        }
        return model
    }
#endif

    private func title(for tab: HomeTab) -> String {
        switch tab {
        case .recommend: return l10n.t(.tabRecommend)
        case .discover:  return l10n.t(.tabDiscover)
        case .whatsNew:  return l10n.t(.tabWhatsNew)
        }
    }

    private func navTitle(for tab: HomeTab) -> String {
        // Recommend tab toolbar shows "Home" (Shaft string_207); other tabs
        // reuse their bottom-bar label.
        tab == .recommend ? l10n.t(.homeNavTitle) : title(for: tab)
    }
}

#if DEBUG
private extension EnvironmentValues {
    @Entry var homeShellPreview = false
    @Entry var homeRankingPreview = false
}

struct HomeShellPreview: View {
    @State private var l10n = OnboardingStore()
    @State private var auth = AuthViewModel(restoresSession: false)

    var body: some View {
        HomeView(auth: auth)
            .environment(\.homeShellPreview, true)
            .environment(\.homeRankingPreview, ProcessInfo.processInfo.arguments.contains("--home-ranking-preview"))
            .environment(l10n)
            .environment(\.locale, l10n.currentLocale)
            .onAppear {
                auth.token = PixivOAuthResponse(accessToken: "", refreshToken: "", expiresIn: 0, tokenType: "", scope: "",
                                                user: .init(id: 0, name: "Shaft Preview", account: "shaft", isPremium: false),
                                                issuedAt: .now)
            }
    }
}
#endif

enum HomeTab: String, CaseIterable, Identifiable {
    case recommend, discover, whatsNew

    var id: String { rawValue }

    static let orders: [[HomeTab]] = [
        [.recommend, .discover, .whatsNew], [.recommend, .whatsNew, .discover],
        [.discover, .recommend, .whatsNew], [.discover, .whatsNew, .recommend],
        [.whatsNew, .recommend, .discover], [.whatsNew, .discover, .recommend],
    ]

    static func ordered(_ index: Int) -> [HomeTab] {
        orders.indices.contains(index) ? orders[index] : allCases
    }

    static func starting(at index: Int, last: HomeTab) -> HomeTab {
        if index == 0 { return last }
        guard (1...allCases.count).contains(index) else { return .recommend }
        return allCases[index - 1]
    }

    var titleKey: LocalizedKey {
        switch self {
        case .recommend: return .tabRecommend
        case .discover: return .tabDiscover
        case .whatsNew: return .tabWhatsNew
        }
    }

    var systemImage: String {
        switch self {
        case .recommend: return "sparkles"
        case .discover:  return "safari"
        case .whatsNew:  return "bell"
        }
    }
}

// MARK: - Tablet rail (HomeNavigationRail, #1087)

private struct HomeRailModeKey: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    /// The tablet side rail is showing — tab pages swap their phone chrome for the
    /// wide-window V3 header.
    var homeRailMode: Bool {
        get { self[HomeRailModeKey.self] }
        set { self[HomeRailModeKey.self] = newValue }
    }
}

/// 88pt side rail (upstream `HomeNavigationRail`): menu button on top → the same
/// tabs as the bottom bar → a divider → 「收藏 / 下载」 shortcuts (they jump, never
/// select). Selected: theme `alpha15` fill + `textAccent`, 22pt corners, items
/// 68pt wide with ≥ 64pt hit height; scrolls when taller than the window; a
/// hairline separates it from the content.
private struct HomeNavigationRail: View {
    let selection: HomeTab
    let tabs: [HomeTab]
    var hideLabels: Bool = false
    let onMenu: () -> Void
    let onSelect: (HomeTab) -> Void
    let onBookmarks: () -> Void
    let onDownloads: () -> Void
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        HStack(spacing: 0) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 0) {
                    Button(action: onMenu) {
                        Image(systemName: "line.3.horizontal")
                            .font(.system(size: 20, weight: .medium))
                            .foregroundStyle(Theme.v3Text1)
                            .frame(width: 48, height: 48)
                            .contentShape(.circle)
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(l10n.t(.railOpenMenu))
                    .accessibilityIdentifier("home-open-drawer")
                    .padding(.bottom, 24)

                    VStack(spacing: 8) {
                        ForEach(tabs) { tab in
                            item(title(for: tab), systemImage: tab.systemImage, selected: tab == selection) {
                                onSelect(tab)
                            }
                        }
                    }
                    .frame(width: 68)

                    Theme.v3Border2.frame(width: 44, height: 0.5)
                        .padding(.top, 12)
                        .padding(.bottom, 20)

                    VStack(spacing: 8) {
                        item(l10n.t(.railBookmarks), systemImage: "heart", selected: false, action: onBookmarks)
                        item(l10n.t(.railDownloads), systemImage: "arrow.down.circle", selected: false, action: onDownloads)
                    }
                    .frame(width: 68)
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 16)
            }
            Theme.v3Border2.frame(width: 0.5).ignoresSafeArea()
        }
        .background(Theme.v3Bg.ignoresSafeArea())
    }

    private func title(for tab: HomeTab) -> String {
        switch tab {
        case .recommend: return l10n.t(.tabRecommend)
        case .discover: return l10n.t(.tabDiscover)
        case .whatsNew: return l10n.t(.tabWhatsNew)
        }
    }

    private func item(_ title: String, systemImage: String, selected: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: hideLabels ? 0 : 6) {
                Image(systemName: systemImage)
                    .font(.system(size: 20))
                    .frame(width: 24, height: 24)
                if !hideLabels {
                    Text(title)
                        .font(.system(size: 12, weight: selected ? .semibold : .medium))
                        .lineLimit(2)
                        .multilineTextAlignment(.center)
                }
            }
            .foregroundStyle(selected ? Theme.v3TextAccent : Theme.v3Text2)
            .padding(.horizontal, 4)
            .padding(.vertical, 10)
            .frame(maxWidth: .infinity, minHeight: hideLabels ? 52 : 64)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(selected ? Theme.brand.opacity(0.15) : .clear))
            .contentShape(.rect(cornerRadius: 22))
        }
        .buttonStyle(RailPressStyle())
        .accessibilityLabel(title)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct RailPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.96 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }
}
