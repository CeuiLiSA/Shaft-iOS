import CoreHaptics
import SwiftUI
import UIKit

/// Trackpad-style two-stage "press → release" haptics for bookmark & follow toggles
/// (`f879525a9`, 1:1 with `WitHaptics.pressRelease`).
///
/// - `on == true` (bookmark / follow): crisp `0.80` press → **110ms silence gap** → `0.34` light release.
/// - `on == false` (unbookmark / unfollow): softer `0.36` press → **110ms silence gap** → `0.22` light release.
/// - Rapid taps increment `rhythmSerial`, cancelling any pending release beat so it never
///   truncates the newly triggered press beat.
/// - Controlled by `AppSettingsStore.shared.likeHapticEnable`（「收藏与关注」）.
@MainActor
enum BookmarkHaptics {
    struct RhythmParameters: Equatable, Sendable {
        let pressIntensity: Float
        let releaseIntensity: Float
        let gapMilliseconds: UInt64

        static let activate = RhythmParameters(pressIntensity: 0.80, releaseIntensity: 0.34, gapMilliseconds: 110)
        static let deactivate = RhythmParameters(pressIntensity: 0.36, releaseIntensity: 0.22, gapMilliseconds: 110)
    }

    private static let pressGenerator = UIImpactFeedbackGenerator(style: .rigid)
    private static let releaseGenerator = UIImpactFeedbackGenerator(style: .light)
    private static let notificationGenerator = UINotificationFeedbackGenerator()
    private static var rhythmSerial: UInt64 = 0
    private static var pendingReleaseTask: Task<Void, Never>?

    private static var enabled: Bool { AppSettingsStore.shared.likeHapticEnable }

    static func parameters(for on: Bool) -> RhythmParameters {
        on ? .activate : .deactivate
    }

    /// Warm the Taptic Engine ahead of user interaction.
    static func warmUp() {
        pressGenerator.prepare()
        releaseGenerator.prepare()
    }

    /// Kept for legacy press-down call sites — prepares the engine without
    /// playing a conflicting beat before `pressRelease(on:)` fires on tap commit.
    static func pressDown() {
        guard enabled else { return }
        pressGenerator.prepare()
        releaseGenerator.prepare()
    }

    /// Unified two-stage trackpad rhythm for bookmark and follow toggles (`f879525a9`).
    static func pressRelease(on: Bool) {
        guard enabled else { return }
        let params = parameters(for: on)
        rhythmSerial &+= 1
        let serial = rhythmSerial
        pendingReleaseTask?.cancel()
        pendingReleaseTask = nil

        pressGenerator.impactOccurred(intensity: CGFloat(params.pressIntensity))
        releaseGenerator.prepare()

        pendingReleaseTask = Task { @MainActor in
            do {
                try await Task.sleep(for: .milliseconds(params.gapMilliseconds))
            } catch {
                return
            }
            guard !Task.isCancelled, serial == rhythmSerial, enabled else { return }
            releaseGenerator.impactOccurred(intensity: CGFloat(params.releaseIntensity))
            pressGenerator.prepare()
            notificationGenerator.prepare()
        }
    }

    /// Bookmark / follow toggle entry point.
    static func commit(bookmarking: Bool) {
        pressRelease(on: bookmarking)
    }

    /// The optimistic state was rolled back due to a network error.
    static func failed() {
        guard enabled else { return }
        pendingReleaseTask?.cancel()
        pendingReleaseTask = nil
        rhythmSerial &+= 1
        notificationGenerator.notificationOccurred(.error)
    }
}

/// Button style for bookmark hearts and follow buttons: scales down smoothly while
/// pressed and warms the Taptic Engine; the unified two-stage `pressRelease(on:)`
/// fires on commit so rapid taps stay crisp and cancelled touches never buzz.
struct BookmarkButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        PressTracked(label: configuration.label, isPressed: configuration.isPressed)
    }

    private struct PressTracked<Label: View>: View {
        let label: Label
        let isPressed: Bool

        var body: some View {
            label
                .scaleEffect(isPressed ? 0.84 : 1)
                .animation(.spring(response: 0.22, dampingFraction: 0.55), value: isPressed)
                .onChange(of: isPressed) { _, now in
                    if now { BookmarkHaptics.pressDown() }
                }
                .onAppear { BookmarkHaptics.warmUp() }
        }
    }
}

extension ButtonStyle where Self == BookmarkButtonStyle {
    static var bookmark: BookmarkButtonStyle { BookmarkButtonStyle() }
}

extension View {
    /// SF Symbol bounce on the heart whenever the bookmark state flips —
    /// the visual counterpart of the two-stage click.
    func bookmarkBounce(_ bookmarked: Bool) -> some View {
        symbolEffect(.bounce.up.byLayer, value: bookmarked)
    }
}
