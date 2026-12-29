import SwiftUI

struct ContentView: View {
    @State private var onboarding = OnboardingStore()
    @State private var auth = AuthViewModel()
    @State private var appLock = AppLockController.shared
    @State private var network = NetworkState.shared
    @State private var settings = AppSettingsStore.shared
    @State private var invites = LoginInviteRedemption.shared
    @State private var mirror = BookmarkMirrorObserved.shared
    @State private var moonOffer: (MoonSettingsRevision, ShaftBackupBridge.Prepared)?
    @State private var moonFailure = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        Group {
            if !onboarding.hasUserConfigured {
                LanguageOnboardingView(store: onboarding) {
                    // language chosen — flow falls through to login
                }
                .transition(.opacity)
            } else if auth.token == nil {
                LoginView(auth: auth)
                    .transition(.opacity)
            } else {
                HomeView(auth: auth)
                    .id(auth.token?.user?.id)
                    .transition(.opacity)
            }
        }
        .allowsHitTesting(!appLock.isLocked && !appLock.privacyShield)
        .accessibilityHidden(appLock.isLocked || appLock.privacyShield)
        .appLockPresentation(controller: appLock)
        .environment(onboarding)
        .environment(\.locale, onboarding.currentLocale)
        .preferredColorScheme(settings.preferredColorScheme)
        .tint(settings.usesSnowWhite ? Theme.brand : nil)
        .onOpenURL { url in
            if let id = ArtlistChanges.linkID(url) { ArtlistChanges.shared.pendingLink = id }
            else { ReferralLinkStore.shared.receive(url) }
        }
        .task { await ReaderProgressStore.shared.warmUp() }
        .task(id: [auth.token?.user?.id ?? 0, Int64(mirror.ownerCount), settings.showFollowedAuthorBadge ? 1 : 0]) {
            await FollowedAuthorSnapshot.shared.refresh(owner: auth.token?.user?.id ?? 0, enabled: settings.showFollowedAuthorBadge)
        }
        .onChange(of: auth.token?.user?.id, initial: true) { _, uid in
            MuteStore.shared.resetTemporaryR18()
            MirrorCleanupQueue.shared.useAccount(uid)
            ArtlistChanges.shared.viewerUID = uid ?? 0
            CommunityState.shared.activate(uid ?? 0)
            HistoryStore.shared.useAccount(uid ?? 0)
            HistoryCloud.shared.activate(uid ?? 0)
            RankEntitlements.shared.activate(uid ?? 0)
            invites.useAccount(uid ?? 0)
            CloudSyncManager.shared.activate(uid ?? 0)
            UserFolderStore.shared.activate(uid ?? 0)
        }
        .task(id: phase == .active && network.isUnmetered) {
            guard phase == .active, network.isUnmetered else { return }
            await WebDAVBackupScheduler.shared.runIfDue()
        }
        .task(id: phase == .active ? auth.token?.user?.id : nil) {
            guard phase == .active, let uid = auth.token?.user?.id else { return }
            async let activity: Void = ReferralActivityReporter.shared.active(uid: uid)
            async let community: Void = CommunityState.shared.refreshUnread(uid)
            async let rank: Void = RankEntitlements.shared.refresh(uid)
            async let history: Void = HistoryCloud.shared.prepare(uid)
            _ = await (activity, community, rank, history)
        }
        .task(id: phase == .active && invites.pending?.owner == auth.token?.user?.id ? invites.pending?.created : nil) {
            guard phase == .active, let uid = auth.token?.user?.id else { return }
            await invites.retry(owner: uid, copy: PlazaCopy(tag: onboarding.activeTag))
        }
        .task(id: auth.token?.user?.id) {
            moonOffer = nil
            // When Cloud Sync V2 is enabled (including auto-enabled via QR / PIN login), skip the legacy MoonSync modal prompt.
            guard !CloudSyncManager.shared.enabled,
                  let uid = auth.token?.user?.id, uid > 0,
                  let item = try? await MoonSettingsService.shared.prepare(owner: uid) else { return }
            let saved = await MoonSettingsService.shared.current(owner: uid)
            guard !Task.isCancelled, !CloudSyncManager.shared.enabled,
                  auth.token?.user?.id == uid, item.0.isNewer(than: saved) else { return }
            moonOffer = item
        }
        .alert(PlazaCopy(tag: onboarding.activeTag).text("moon_sync_title"),
               isPresented: Binding(
                get: { moonOffer != nil && invites.notice == nil && !appLock.isLocked },
                set: { if !$0 && invites.notice == nil && !appLock.isLocked { moonOffer = nil } }
               ), presenting: moonOffer) { item in
            Button(PlazaCopy(tag: onboarding.activeTag).text("moon_sync_ignore"), role: .cancel) {}
            Button(PlazaCopy(tag: onboarding.activeTag).text("moon_sync_apply_action")) {
                Task {
                    do { try await MoonSettingsService.shared.apply(item.1, revision: item.0) }
                    catch { moonFailure = !isCancellation(error) }
                }
            }
        } message: { item in
            Text("v\(item.0.version) · \(Date(timeIntervalSince1970: Double(item.0.updatedAt) / 1000).formatted())")
        }
        .alert(PlazaCopy(tag: onboarding.activeTag).text("moon_sync_apply_failed"), isPresented: $moonFailure) {}
        .alert(invites.reward != nil ? PlazaCopy(tag: onboarding.activeTag).text("login_invite_redeem_dialog_title")
                                      : PlazaCopy(tag: onboarding.activeTag).text("login_invite_title"),
               isPresented: Binding(get: { invites.notice != nil }, set: { if !$0 { invites.dismiss() } })) {
            Button(onboarding.t(.actionDone), role: .cancel) {}
            if invites.retryable, let owner = auth.token?.user?.id {
                Button(PlazaCopy(tag: onboarding.activeTag).text("my_invite_retry")) {
                    Task { await invites.retry(owner: owner, copy: PlazaCopy(tag: onboarding.activeTag)) }
                }
            }
        } message: {
            let copy = PlazaCopy(tag: onboarding.activeTag)
            if let reward = invites.reward {
                let summary = copy.format("login_invite_redeem_dialog_reward", String(reward.days ?? 7),
                                          (reward.grantedPlan ?? "pro").uppercased())
                Text([invites.notice, summary, reward.grantedUntil.map {
                    copy.text("login_invite_redeem_dialog_expires") + " " + Date(timeIntervalSince1970: $0 / 1000).formatted(date: .abbreviated, time: .omitted)
                }, copy.text("login_invite_redeem_dialog_hint")].compactMap { $0 }.joined(separator: "\n"))
            } else {
                Text(invites.notice ?? "")
            }
        }
        // Upstream crossFadeLanguagePageToLoginPage runs 380ms; the tunnel
        // keeps rendering behind both pages so only the content fades.
        .animation(.easeInOut(duration: 0.38), value: onboarding.hasUserConfigured)
        .animation(.easeInOut(duration: 0.38), value: auth.token != nil)
    }

}

extension AppSettingsStore {
    var preferredColorScheme: ColorScheme? {
        switch themeType {
        case 1: return .light
        case 2: return .dark
        default: return nil
        }
    }
}

#Preview { ContentView() }
