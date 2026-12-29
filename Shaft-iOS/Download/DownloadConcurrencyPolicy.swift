import SwiftUI

/// Single download concurrency tier option (1:1 port of `DownloadConcurrencyOption`).
struct DownloadConcurrencyOption: Identifiable, Equatable, Sendable {
    let count: Int
    let requiredTier: RankMembership

    var id: Int { count }
}

/// Single source of truth for concurrent download options and PRO/MAX gating
/// (`1f69fc5e2`, 1:1 port of `DownloadConcurrencyPolicy.kt`).
///
/// - Free: 1 (serial · default), 2, 3
/// - PRO: unlocks 8
/// - MAX: unlocks 16 (and 8)
///
/// Legacy stored values (e.g. 4, 5, 12, 20, 32) or values exceeding an expired
/// subscription are clamped downward to the highest unlocked discrete option at
/// runtime/display without destructively overwriting the saved preference.
enum DownloadConcurrencyPolicy {
    static let freeMaxConcurrentDownloads = 3
    static let proMaxConcurrentDownloads = 8
    static let maxConcurrentDownloads = 16

    static let allOptions: [DownloadConcurrencyOption] = [
        DownloadConcurrencyOption(count: 1, requiredTier: .free),
        DownloadConcurrencyOption(count: 2, requiredTier: .free),
        DownloadConcurrencyOption(count: 3, requiredTier: .free),
        DownloadConcurrencyOption(count: 8, requiredTier: .pro),
        DownloadConcurrencyOption(count: 16, requiredTier: .max),
    ]

    static func requiredTier(for count: Int) -> RankMembership {
        if count <= freeMaxConcurrentDownloads { return .free }
        if count <= proMaxConcurrentDownloads { return .pro }
        return .max
    }

    static func isUnlocked(_ option: DownloadConcurrencyOption, currentTier: RankMembership) -> Bool {
        if option.requiredTier == .free { return true }
        return currentTier >= option.requiredTier
    }

    static func maxAllowed(for currentTier: RankMembership) -> Int {
        switch currentTier {
        case .free: return freeMaxConcurrentDownloads
        case .pro: return proMaxConcurrentDownloads
        case .max: return maxConcurrentDownloads
        }
    }

    /// Maps a stored `configured` concurrency to the largest unlocked discrete
    /// option `<= configured`, falling back to 1.
    static func effectiveConcurrency(configured: Int, currentTier: RankMembership) -> Int {
        var resolved = 1
        for option in allOptions {
            if option.count <= configured && isUnlocked(option, currentTier: currentTier) {
                resolved = option.count
            }
        }
        return resolved
    }

    static func formatBaseLabel(count: Int, copy: Module7Copy) -> String {
        if count == 1 {
            return copy("setting_max_concurrent_downloads_one")
        }
        return copy.format("setting_max_concurrent_downloads_n", count)
    }

    static func formatSummary(configured: Int, currentTier: RankMembership, copy: Module7Copy) -> String {
        let effective = effectiveConcurrency(configured: configured, currentTier: currentTier)
        return formatBaseLabel(count: effective, copy: copy)
    }
}

/// Interactive single-choice sheet with PRO/MAX badges & upgrade alert (`DownloadConcurrencyDialog` parity).
struct DownloadConcurrencyPickerSheet: View {
    @Binding var configuredConcurrency: Int
    let currentTier: RankMembership
    let onUpgradeRequested: () -> Void
    let onChanged: (Int) -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var l10n
    @State private var upgradeOption: DownloadConcurrencyOption?

    private var copy: Module7Copy { Module7Copy(tag: l10n.activeTag) }

    private var effective: Int {
        DownloadConcurrencyPolicy.effectiveConcurrency(
            configured: configuredConcurrency,
            currentTier: currentTier
        )
    }

    var body: some View {
        NavigationStack {
            List {
                ForEach(DownloadConcurrencyPolicy.allOptions) { option in
                    let unlocked = DownloadConcurrencyPolicy.isUnlocked(option, currentTier: currentTier)
                    let selected = option.count == effective
                    Button {
                        if !unlocked {
                            upgradeOption = option
                            return
                        }
                        if option.count != configuredConcurrency {
                            configuredConcurrency = option.count
                        }
                        if option.count != effective {
                            onChanged(option.count)
                        }
                        dismiss()
                    } label: {
                        HStack(spacing: 10) {
                            Text(DownloadConcurrencyPolicy.formatBaseLabel(count: option.count, copy: copy))
                                .font(.body)
                                .foregroundStyle(unlocked ? Theme.v3Text1 : Theme.v3Text2)
                            if option.requiredTier != .free {
                                tierBadge(option.requiredTier, unlocked: unlocked)
                            }
                            Spacer(minLength: 8)
                            if selected {
                                Image(systemName: "checkmark")
                                    .font(.body.weight(.semibold))
                                    .foregroundStyle(Theme.brand)
                            } else if !unlocked {
                                Image(systemName: "lock.fill")
                                    .font(.caption)
                                    .foregroundStyle(Theme.v3Text3)
                            }
                        }
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
            .navigationTitle(copy("setting_max_concurrent_downloads"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.t(.actionCancel)) { dismiss() }
                }
            }
            .alert(
                upgradeOption.map {
                    copy.format("setting_max_concurrent_downloads_tier_title", $0.count, $0.requiredTier.label)
                } ?? "",
                isPresented: Binding(
                    get: { upgradeOption != nil },
                    set: { if !$0 { upgradeOption = nil } }
                ),
                presenting: upgradeOption
            ) { option in
                Button(l10n.t(.actionCancel), role: .cancel) {}
                Button(copy.format("setting_max_concurrent_downloads_tier_cta", option.requiredTier.label)) {
                    dismiss()
                    onUpgradeRequested()
                }
            } message: { option in
                let msgKey: String = {
                    if option.requiredTier == .pro {
                        return "setting_max_concurrent_downloads_tier_msg_pro"
                    }
                    return currentTier == .pro
                        ? "setting_max_concurrent_downloads_tier_msg_max_from_pro"
                        : "setting_max_concurrent_downloads_tier_msg_max"
                }()
                Text(copy(msgKey))
            }
        }
        .presentationDetents([.medium])
    }

    private func tierBadge(_ tier: RankMembership, unlocked: Bool) -> some View {
        let accent: Color = tier == .max ? Color(hex: 0xD97706) : Theme.brand
        return Text(tier.label)
            .font(.montserratBold(10))
            .tracking(0.6)
            .foregroundStyle(unlocked ? .white : accent)
            .padding(.horizontal, 7)
            .padding(.vertical, 2.5)
            .background(unlocked ? accent : accent.opacity(0.14), in: .capsule)
    }
}
