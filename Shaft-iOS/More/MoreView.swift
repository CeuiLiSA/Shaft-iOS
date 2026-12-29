import SwiftUI

struct HomeDrawer: View {
    let user: PixivOAuthUser?
    let accountInfo: BorrowedRemoteConfig?
    let onSelect: (AppRoute) -> Void
    let onDismiss: () -> Void
    let store: DrawerMenuStore
    let initialEditing: Bool

    @Environment(OnboardingStore.self) private var l10n
    @State private var mute = MuteStore.shared
    @State private var community = CommunityState.shared
    @State private var discoveryReady = false
    @State private var editing: Bool

    init(
        user: PixivOAuthUser?,
        accountInfo: BorrowedRemoteConfig?,
        onSelect: @escaping (AppRoute) -> Void,
        onDismiss: @escaping () -> Void,
        store: DrawerMenuStore = .shared,
        initialEditing: Bool = false
    ) {
        self.user = user
        self.accountInfo = accountInfo
        self.onSelect = onSelect
        self.onDismiss = onDismiss
        self.store = store
        self.initialEditing = initialEditing
        self._editing = State(initialValue: initialEditing)
    }

    private var copy: DrawerCopy { DrawerCopy(tag: l10n.activeTag) }

    var body: some View {
        let uid = user?.id ?? 0
        let gates = DrawerGates(
            loggedIn: user != nil,
            isLite: false,
            isDebug: false,
            discoveryReady: discoveryReady,
            referralEnabled: accountInfo?.referralEnabled == true,
            feedbackEnabled: uid > 0 && uid != 31_660_292
        )
        let unread = (user != nil && community.owner == uid) ? (community.unread?.count(.all) ?? 0) : 0

        VStack(spacing: 0) {
            if user != nil || editing {
                headerHost
                    .padding(.horizontal, 12)
                    .padding(.top, 12)
                    .padding(.bottom, 8)
            }

            DrawerMenuListContent(
                user: user,
                gates: gates,
                unreadCount: unread,
                editing: $editing,
                store: store,
                showCustomizeEntry: true
            ) { entry in
                if let route = entry.route(userId: user?.id, hasCommunityUnread: unread > 0) {
                    onSelect(route)
                }
            }
        }
        .accessibilityIdentifier("home-drawer")
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) {
            if editing {
                withAnimation(.spring(duration: 0.25)) { editing = false }
            } else {
                onDismiss()
            }
        }
        .onAppear {
            if initialEditing { editing = true }
            store.reload()
        }
        .task(id: user?.id) { await community.refreshUnread(user?.id ?? 0) }
        .task(id: user?.id) {
            discoveryReady = false
            if let uid = user?.id, uid > 0 {
                let profile = await LocalDiscoveryProfile.load(owner: uid)
                if !Task.isCancelled { discoveryReady = profile.ready }
            }
        }
    }

    /// 账号卡 ↔ 编辑顶栏叠在同一格内无缝切换，列表位置零跳动（1:1 对应 `HomeDrawerMenu.swapHeader`）。
    private var headerHost: some View {
        ZStack {
            if let user {
                accountHeader(user)
                    .opacity(editing ? 0 : 1)
                    .offset(y: editing ? -10 : 0)
                    .allowsHitTesting(!editing)
                    .accessibilityHidden(editing)
            }
            editBarHeader
                .opacity(editing ? 1 : 0)
                .offset(y: editing ? 0 : 10)
                .allowsHitTesting(editing)
                .accessibilityHidden(!editing)
        }
        .animation(.easeOut(duration: 0.22), value: editing)
    }

    private var editBarHeader: some View {
        HStack(spacing: 10) {
            VStack(alignment: .leading, spacing: 3) {
                Text(copy("drawer_customize_title"))
                    .font(.montserratExtraBold(18))
                    .foregroundStyle(Theme.v3Text1)
                    .lineLimit(1)
                Text(copy("drawer_customize_hint"))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.v3Text2)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Button {
                UISelectionFeedbackGenerator().selectionChanged()
                withAnimation(.spring(duration: 0.25)) { editing = false }
            } label: {
                Text(copy("drawer_customize_done"))
                    .font(.montserratBold(13.5))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .frame(height: 36)
                    .background(Theme.brand, in: Capsule())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 14)
        .frame(minHeight: 80)
        .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
        )
    }

    private func accountHeader(_ user: PixivOAuthUser) -> some View {
        HStack(spacing: 2) {
            MyAvatarView(userId: user.id, size: 52, borderWidth: 1.5)
                .onTapGesture { onSelect(.userProfile(user.id)) }
                .onLongPressGesture(perform: toggleTemporaryR18)
                .accessibilityHidden(true)
                .padding(.trailing, 10)

            Button { onSelect(.userProfile(user.id)) } label: {
                VStack(alignment: .leading, spacing: 2) {
                    HStack(spacing: 6) {
                        Text(user.name)
                            .font(.montserratBold(17))
                            .foregroundStyle(Theme.v3Text1)
                        Spacer(minLength: 0)
                        if let badge = accountInfo?.plan?.badge {
                            Text(badge)
                                .font(.montserratBold(10, relativeTo: .caption2))
                                .foregroundStyle(Theme.v3TextAccent)
                                .padding(.horizontal, 7)
                                .padding(.vertical, 2)
                                .overlay(Capsule().strokeBorder(Theme.brand.opacity(0.5)))
                                .fixedSize()
                        }
                    }
                    Text("@\(user.account)")
                        .font(.custom("Montserrat-Medium", size: 12, relativeTo: .caption))
                        .foregroundStyle(Theme.v3Text2)
                }
                .lineLimit(1)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityIdentifier("drawer-profile")
            .accessibilityAction(named: l10n.t(.stR18DefaultFilter), toggleTemporaryR18)

            Button { onSelect(.accountManagement) } label: {
                Image("drawer-account")
                    .renderingMode(.template)
                    .resizable()
                    .frame(width: 22, height: 22)
                    .foregroundStyle(Theme.v3Text2)
                    .frame(width: 40, height: 40)
                    .contentShape(.circle)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l10n.t(.stAccountManage))
            .accessibilityIdentifier("drawer-account")
        }
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 14)
        .frame(minHeight: 80)
        .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
        )
    }

    private func toggleTemporaryR18() {
        mute.toggleTemporaryR18()
        UIAccessibility.post(notification: .announcement,
                             argument: l10n.t(mute.hideR18 ? .filterSafeOnly : .filterAll))
    }
}

struct SearchUsageView: View {
    let user: PixivOAuthUser?

    @Environment(OnboardingStore.self) private var l10n
    @State private var usage: BorrowedSearchUsage?
    @State private var receivedAt = ContinuousClock.now
    @State private var loading = false
    @State private var failed = false
    @State private var retry = 0

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                Text(l10n.t(.drawerUsageSection))
                    .font(.montserratBold(20))
                    .foregroundStyle(Theme.v3Text1)
                    .accessibilityAddTraits(.isHeader)
                if (user?.id ?? 0) <= 0 {
                    Text(l10n.t(.drawerUsageLoginRequired)).foregroundStyle(Theme.v3Text2)
                } else if user?.isPremium == true {
                    usageCard(title: l10n.t(.drawerUsagePremium), detail: l10n.t(.drawerUsagePremiumHint), percent: nil)
                } else if let usage {
                    TimelineView(.periodic(from: .now, by: 30)) { _ in
                        VStack(spacing: 2) {
                            ForEach(Array(usage.quotas.enumerated()), id: \.offset) { _, window in
                                usageCard(title: title(for: window), detail: resetDescription(window, usage: usage), percent: window.percent)
                            }
                        }
                        .clipShape(.rect(cornerRadius: 20))
                    }
                }
                if !failed && usage == nil && (user?.id ?? 0) > 0 && user?.isPremium != true {
                    ProgressView().frame(maxWidth: .infinity, minHeight: 120)
                }
                if failed {
                    Text(l10n.t(.drawerUsageError)).foregroundStyle(Theme.v3Text2)
                    Button(l10n.t(.drawerUsageRetry)) { retry += 1 }.buttonStyle(.bordered)
                }
            }
            .frame(maxWidth: 680, alignment: .leading)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.v3Bg)
        .settingsToolbar(l10n.t(.drawerUsageTitle))
        .refreshable { await load() }
        .task(id: retry) { await load() }
    }

    private func load() async {
        guard let user, user.id > 0, user.isPremium != true else { return }
        guard !loading else { return }
        loading = true
        failed = false
        defer { loading = false }
        do {
            let result = try await PixshaftAccountClient.shared.usage(uid: user.id)
            try Task.checkCancellation()
            receivedAt = .now
            usage = result
        } catch {
            if !Task.isCancelled { failed = true }
        }
    }

    private func title(for window: BorrowedSearchUsage.Window) -> String {
        switch window.key {
        case "session": return l10n.t(.drawerUsageSession)
        case "weekly": return l10n.t(.drawerUsageWeekly)
        default: return String(format: l10n.t(.drawerUsageWindow), window.windowHours)
        }
    }

    private func resetDescription(_ window: BorrowedSearchUsage.Window, usage: BorrowedSearchUsage) -> String {
        guard let resetsAt = window.resetsAt else { return l10n.t(.drawerUsageIdle) }
        let elapsed = receivedAt.duration(to: .now).components.seconds
        let serverTime = usage.serverTime.map { Double($0) / 1000 + Double(elapsed) } ?? Date.now.timeIntervalSince1970
        let seconds = Double(resetsAt) / 1000 - serverTime
        guard seconds >= 60 else { return l10n.t(.drawerUsageResetting) }
        let formatter = DateComponentsFormatter()
        var calendar = Calendar(identifier: .gregorian)
        calendar.locale = l10n.currentLocale
        formatter.calendar = calendar
        formatter.allowedUnits = seconds >= 86_400 ? [.day, .hour] : [.hour, .minute]
        formatter.unitsStyle = .abbreviated
        let duration = formatter.string(from: seconds) ?? ""
        return l10n.t(.drawerUsageResets, duration)
    }

    private func usageCard(title: String, detail: String, percent: Int?) -> some View {
        let accent = percent.map { $0 >= 95 ? Color.red : $0 >= 80 ? Color.orange : Theme.v3TextAccent } ?? Theme.v3Text2
        return VStack(alignment: .leading, spacing: 8) {
            HStack(alignment: .firstTextBaseline) {
                Text(title).font(.system(.body, weight: .semibold))
                Spacer(minLength: 12)
                if let percent {
                    Text(l10n.t(.drawerUsageUsed)).font(.caption).foregroundStyle(Theme.v3Text2)
                    Text(percent, format: .percent.scale(1)).font(.montserratBold(24))
                        .foregroundStyle(accent)
                } else {
                    Text(l10n.t(.drawerUsageUnlimited)).foregroundStyle(Theme.v3Text2)
                }
            }
            Text(detail).font(.footnote).foregroundStyle(Theme.v3Text2)
            if let percent {
                ProgressView(value: Double(percent), total: 100).tint(accent)
                    .accessibilityHidden(true)
            }
        }
        .foregroundStyle(Theme.v3Text1)
        .padding(16)
        .background(Theme.v3CardFill)
        .accessibilityElement(children: .combine)
    }
}

struct AccountManagementView: View {
    let auth: AuthViewModel

    @Environment(OnboardingStore.self) private var l10n
    @State private var removal: PixivOAuthUser?
    @State private var adding = false
    @State private var addInvite = false
    @State private var shouldLogin = false
    @State private var addInviteCode: String?
    @State private var showWebLogin = false
    @State private var webToast: String?

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                if let user = auth.token?.user { accountCard(user, current: true) }
                ForEach(auth.savedUsers.filter { $0.id != auth.token?.user?.id }, id: \.id) { user in
                    accountCard(user, current: false)
                }
                Button {
                    adding = true
                } label: {
                    Label(l10n.t(.accountAdd), systemImage: "person.badge.plus")
                        .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(.borderedProminent)
                .disabled(auth.isLoading)
                NavigationLink(value: AppRoute.qrLoginScan) {
                    Label(l10n.t(.qrLoginEntry), systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(.bordered)
                NavigationLink(value: AppRoute.deviceTransfer) {
                    Label(l10n.t(.deviceTransfer), systemImage: "qrcode.viewfinder")
                        .frame(maxWidth: .infinity, minHeight: 42)
                }
                .buttonStyle(.bordered)
                if auth.isLoading { ProgressView() }
                if let error = auth.errorMessage {
                    Text(error).font(.footnote).foregroundStyle(.red)
                }
            }
            .frame(maxWidth: 688)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.v3Bg)
        .settingsToolbar(l10n.t(.stAccountManage))
        .confirmationDialog(l10n.t(.accountAdd), isPresented: $adding, titleVisibility: .visible) {
            Button(l10n.t(.loginNow)) { addInvite = true }
            Button(l10n.t(.loginRestoreEmail)) { restoring = true }
            Button(l10n.t(.actionCancel), role: .cancel) {}
        }
        .sheet(isPresented: $addInvite, onDismiss: {
            guard shouldLogin else { return }
            let code = addInviteCode
            addInviteCode = nil
            shouldLogin = false
            Task { await auth.login(inviteCode: code) }
        }) {
            LoginInviteSheet { code in
                addInviteCode = code
                shouldLogin = true
                addInvite = false
            }
        }
        .sheet(isPresented: $restoring) {
            NavigationStack { EmailAccountView(auth: auth, mode: .restore) }
        }
        .sheet(isPresented: $showWebLogin) {
            PixivWebLoginSheet(url: PixivWebURLs.loginURL)
        }
        .overlay(alignment: .bottom) {
            if let webToast {
                Text(webToast)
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
        .animation(.easeInOut(duration: 0.2), value: webToast)
        .confirmationDialog(l10n.t(.accountRemoveConfirm), isPresented: Binding(
            get: { removal != nil }, set: { if !$0 { removal = nil } }
        ), titleVisibility: .visible, presenting: removal) { user in
            Button(l10n.t(.accountRemove), role: .destructive) { auth.remove(user.id) }
            Button(l10n.t(.actionCancel), role: .cancel) {}
        }
    }

    @State private var restoring = false

    private func accountCard(_ user: PixivOAuthUser, current: Bool) -> some View {
        VStack(alignment: .leading, spacing: current ? 12 : 0) {
            HStack(spacing: 12) {
                Group {
                    if current {
                        NavigationLink(value: AppRoute.userProfile(user.id)) { identity(user, current: current) }
                    } else {
                        Button { auth.select(user.id) } label: { identity(user, current: current) }
                            .accessibilityHint(l10n.t(.accountSwitch))
                    }
                }
                .buttonStyle(.plain)
                .disabled(auth.isLoading)
                Menu {
                    Button(l10n.t(.actionCopy)) { UIPasteboard.general.string = user.account }
                    Button(l10n.t(.accountRemove), role: .destructive) { removal = user }
                } label: {
                    Image(systemName: "ellipsis")
                        .foregroundStyle(Theme.v3Text2)
                        .frame(width: 44, height: 44)
                        .contentShape(.circle)
                }
                .accessibilityLabel(l10n.t(.chatActionMore))
                .disabled(auth.isLoading)
            }
            if current {
                AccountWebLoginBadgeView(
                    uid: user.id,
                    onOpenLogin: { showWebLogin = true },
                    onClearedToast: { message in
                        webToast = message
                        Task { @MainActor in
                            try? await Task.sleep(for: .seconds(2))
                            if webToast == message { webToast = nil }
                        }
                    }
                )
            }
        }
        .padding(18)
        .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
        .overlay(RoundedRectangle(cornerRadius: 22).strokeBorder(Theme.v3CardHairline, lineWidth: 0.5))
    }

    private func identity(_ user: PixivOAuthUser, current: Bool) -> some View {
        HStack(spacing: 14) {
            MyAvatarView(userId: user.id, size: current ? 64 : 46)
                .overlay(alignment: .bottomTrailing) {
                    if user.isPremium == true {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 22, height: 22)
                            .background(Theme.v3Gold, in: .circle)
                            .accessibilityLabel("Premium")
                    }
                }
            VStack(alignment: .leading, spacing: 5) {
                Text(user.name.isEmpty ? String(user.id) : user.name)
                    .font(.montserratBold(current ? 19 : 15))
                    .foregroundStyle(Theme.v3Text1)
                if !user.account.isEmpty {
                    Text("@\(user.account)")
                        .font(.custom("Montserrat-Medium", size: 12, relativeTo: .caption))
                        .foregroundStyle(Theme.v3Text2)
                }
            }
            Spacer(minLength: 0)
            Image(systemName: current ? "checkmark.circle.fill" : "arrow.left.arrow.right")
                .foregroundStyle(current ? Color.accentColor : Theme.v3Text2)
                .accessibilityLabel(current ? l10n.t(.accountCurrent) : l10n.t(.accountSwitch))
        }
        .contentShape(.rect)
    }
}

/// The logged-in user's avatar. The OAuth token only carries id/name/account,
/// so the image URL comes from `userDetail` — fetched once per user and cached
/// in UserDefaults so it paints instantly on later launches.
@MainActor
@Observable
final class MyAvatarStore {
    static let shared = MyAvatarStore()

    private var urls: [Int64: URL] = [:]
    @ObservationIgnored private var loading: Set<Int64> = []
    @ObservationIgnored private let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)

    private init() {}

    private func cacheKey(_ userId: Int64) -> String { "my_avatar_url_v2_\(userId)" }

    func url(for userId: Int64?) -> URL? {
        guard let userId else { return nil }
        return urls[userId] ?? UserDefaults.standard.string(forKey: cacheKey(userId)).flatMap(URL.init(string:))
    }

    func loadIfNeeded(userId: Int64) {
        guard urls[userId] == nil else { return }
        Task { await refresh(userId: userId) }
    }

    func refresh(userId: Int64) async {
        guard KeychainTokenStore.shared.load()?.user?.id == userId,
              loading.insert(userId).inserted else { return }
        defer { loading.remove(userId) }
        guard let detail = try? await api.userDetail(userId),
              KeychainTokenStore.shared.load()?.user?.id == userId else { return }
        let images = detail.user.profileImageUrls
        guard let raw = images?.medium ?? images?.px170x170 ?? images?.px50x50,
              let parsed = URL(string: raw) else { return }
        urls[userId] = parsed
        UserDefaults.standard.set(raw, forKey: cacheKey(userId))
    }
}

/// Circular self-avatar with a brand-colored border; falls back to the
/// generic person glyph until the real image URL is known.
struct MyAvatarView: View {
    let userId: Int64?
    let size: CGFloat
    var borderWidth: CGFloat? = nil

    @State private var store = MyAvatarStore.shared

    var body: some View {
        Group {
            if let url = store.url(for: userId) {
                PixivAsyncImage(url: url, showsProgress: false)
            } else {
                Image(systemName: "person.crop.circle.fill")
                    .resizable()
                    .foregroundStyle(.tint)
            }
        }
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay(Circle().strokeBorder(Theme.brand, lineWidth: borderWidth ?? (size >= 40 ? 2 : 1.5)))
        .task(id: userId) {
            if let userId {
                store.loadIfNeeded(userId: userId)
            }
        }
    }
}
