import SwiftUI

struct ContentView: View {
    @State private var onboarding = OnboardingStore()
    @State private var auth = AuthViewModel()
    @State private var appLock = AppLockController.shared
    @State private var network = NetworkState.shared
    @State private var settings = AppSettingsStore.shared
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
        .onOpenURL { url in
            if let id = ArtlistChanges.linkID(url) { ArtlistChanges.shared.pendingLink = id }
            else { ReferralLinkStore.shared.receive(url) }
        }
        .task { await ReaderProgressStore.shared.warmUp() }
        .onChange(of: auth.token?.user?.id, initial: true) { _, uid in
            MuteStore.shared.resetTemporaryR18()
            MirrorCleanupQueue.shared.useAccount(uid)
            ArtlistChanges.shared.viewerUID = uid ?? 0
        }
        .task(id: phase == .active && network.isUnmetered) {
            guard phase == .active, network.isUnmetered else { return }
            await WebDAVBackupScheduler.shared.runIfDue()
        }
        .task(id: phase == .active ? auth.token?.user?.id : nil) {
            guard phase == .active, let uid = auth.token?.user?.id else { return }
            await ReferralActivityReporter.shared.active(uid: uid)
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
