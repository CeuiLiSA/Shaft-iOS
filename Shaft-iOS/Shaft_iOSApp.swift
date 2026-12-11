import SwiftUI

@main
struct Shaft_iOSApp: App {
    @Environment(\.scenePhase) private var phase
    init() {
        AppFonts.register()
        // Load the image route before PixivImageCache/URLSession can be built.
        // Settings changes are persisted and intentionally apply on next launch.
        ImageHostManager.hydrate()
        _ = ImageTransferPolicy.active
        WebDAVBackupScheduler.shared.register()
    }

    var body: some Scene {
        WindowGroup {
            Group {
                #if DEBUG
                if ProcessInfo.processInfo.arguments.contains("--referral-preview") {
                    ReferralPreviewScreen()
                } else if ProcessInfo.processInfo.arguments.contains("--discover-social-preview") {
                    DiscoverSocialPreview()
                } else if ProcessInfo.processInfo.arguments.contains("--image-filter-preview") {
                    ImageFilterPreview()
                } else if ProcessInfo.processInfo.arguments.contains("--scroll-edge-preview") {
                    ScrollEdgePreview()
                } else if ProcessInfo.processInfo.arguments.contains("--home-shell-preview") {
                    HomeShellPreview()
                } else { RootView() }
                #else
                RootView()
                #endif
            }
            .nativeScrollEdges()
        }
        .onChange(of: phase, initial: true) { _, value in
            AppLockController.shared.update(value)
            if value == .active {
                unlockAutomatically()
                CloudSyncManager.shared.onAppBecameActive()
            }
            if value == .background { WebDAVBackupScheduler.shared.sync() }
        }
        .onChange(of: AppLockController.shared.authenticating) { _, authenticating in
            if !authenticating, phase == .active { unlockAutomatically() }
        }
    }
    private func unlockAutomatically() {
        // An authentication dialog makes the app inactive. Its task must
        // survive that transition; only entering the background invalidates it.
        let reason = OnboardingStore().t(.applockPromptTitle, "Pixiv-Shaft")
        Task { await AppLockController.shared.unlockAutomatically(reason: reason) }
    }
}

/// Holds the system launch screen's exact visual (LaunchBackground + centered
/// LaunchLogo) on screen briefly after first frame, then fades into the app.
private struct RootView: View {
    private static let splashHold: Duration = .seconds(0.8)
    private static let splashFade: TimeInterval = 0.3

    @State private var splashVisible = true
    @State private var splashRemoved = false

    var body: some View {
        ContentView()
            .overlay {
                if !splashRemoved {
                    ZStack {
                        Color(.launchBackground)
                            .ignoresSafeArea()
                        Image(.launchLogo)
                    }
                    .opacity(splashVisible ? 1 : 0)
                    .allowsHitTesting(splashVisible)
                    .accessibilityHidden(true)
                }
            }
            .task {
                try? await Task.sleep(for: Self.splashHold)
                withAnimation(.easeOut(duration: Self.splashFade)) {
                    splashVisible = false
                }
                try? await Task.sleep(for: .seconds(Self.splashFade))
                splashRemoved = true
            }
            .task {
                // Retry durable account handoffs left by a rotated borrowed
                // refresh token before the next search needs that account.
                await BorrowedAccountReportOutbox.shared.flush()
                // Prime the per-account kill switch during cold start. Reads
                // remain non-blocking in the search path and use the cached
                // value while this refresh runs in the background.
                let uid = KeychainTokenStore.shared.load()?.user?.id ?? 0
                if uid > 0 {
                    _ = await BorrowedSearchRemoteConfig.shared.enabled(uid: uid)
                }
                CloudSyncManager.shared.start()
            }
    }
}
