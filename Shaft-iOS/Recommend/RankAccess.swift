import SwiftUI

enum RankMembership: Int, Comparable {
    case free, pro, max
    var label: String { self == .max ? "MAX" : self == .pro ? "PRO" : "FREE" }
    static func < (lhs: Self, rhs: Self) -> Bool { lhs.rawValue < rhs.rawValue }
}

struct RankAccessSpec: Equatable {
    let title: LocalizedKey
    let tier: RankMembership
    let benefit: String
    var limit = 30

    init?(_ route: AppRoute) {
        switch route {
        case .monthRank: self.init(.monthRankTitle, .pro, "month")
        case .seriesRank: self.init(.seriesRank, .pro, "series")
        case .wallpaperRank: self.init(.wallpaperRank, .pro, "wallpaper")
        case .ugoiraRank: self.init(.ugoiraRank, .pro, "ugoira")
        case .novelLengthRank: self.init(.novelLengthRank, .pro, "novel_length")
        case .trendingArtists: self.init(.trendingArtistsTitle, .pro, "trending_artists")
        case .tagConstellation: self.init(.tagRank, .max, "tag_constellation")
        case .tagRank: self.init(.tagRank, .max, "tag")
        case .vaultSearch: self.init(.corpusLibrary, .pro, "corpus_search")
        case .artistHub: self.init(.artistRank, .max, "artist_hub")
        case .discoveryRank(let rank): self.init(.shaftRankings, .max, rank.rawValue)
        case .vaultArtist, .vaultChannel, .corpusTopicUpdates, .corpusTopicAuthors, .corpusLibrary: self.init(.corpusLibrary, .max, "corpus_library")
        case .corpusTagDetail: self.init(.tagRank, .max, "tag")
        case .dailyRecommendations: self.init(.dailyRecommendations, .max, "daily_recommendations")
        case .artistRank("avg"): self.init(.artistAvgRankTitle, .max, "artist_avg")
        case .yearRank: self.init(.yearRank, .max, "year")
        default: return nil
        }
    }

    @MainActor func displayTitle(_ l10n: OnboardingStore) -> String {
        let copy = VaultCopy(tag: l10n.activeTag)
        if benefit == "corpus_search" { return copy("corpus_search_gate_title") }
        if benefit == "tag_constellation" { return copy("tag_constellation_title") }
        if benefit == "artist_hub" { return copy("artist_hub_title") }
        return DiscoveryRank(rawValue: benefit) == nil ? l10n.t(title) : copy(benefit + "_rank_title")
    }

    private init(_ title: LocalizedKey, _ tier: RankMembership, _ benefit: String, limit: Int = 30) {
        self.title = title
        self.tier = tier
        self.benefit = benefit
        self.limit = limit
    }
}

@MainActor @Observable
final class RankEntitlements {
    static let shared = RankEntitlements()
    private(set) var owner: Int64 = 0
    private(set) var plan: BorrowedSearchPlan?
    private(set) var enabled = true
    private(set) var referralEnabled = false
    private var generation = 0
    private var planRevision = 0

    var tier: RankMembership {
        switch plan?.badge {
        case "MAX": .max
        case "PRO": .pro
        default: .free
        }
    }

    func effectiveTier(at now: Date = .now) -> RankMembership {
        plan?.ownedExpiresAt.map { Double($0) / 1000 <= now.timeIntervalSince1970 } == true ? .free : tier
    }

    func activate(_ uid: Int64) {
        guard owner != uid else { return }
        owner = uid
        generation += 1
        plan = nil
        enabled = true
        referralEnabled = false
    }

    func refresh(_ uid: Int64) async {
        guard uid == plazaCurrentUID() else { return }
        activate(uid)
        guard uid > 0 else { return }
        generation += 1
        let revision = generation
        let expectedPlanRevision = planRevision
        if let config = try? await PixshaftAccountClient.shared.remoteConfig(uid: uid),
           uid == owner, uid == plazaCurrentUID(), !Task.isCancelled, generation == revision {
            if let enabled = config.rankGateEnabled { self.enabled = enabled }
            if expectedPlanRevision == planRevision { plan = config.plan }
            referralEnabled = config.referralEnabled == true
        }
    }

    func apply(_ value: BorrowedSearchPlan, uid: Int64) {
        guard uid == plazaCurrentUID() else { return }
        activate(uid)
        planRevision += 1
        plan = value
    }
}

struct RankPreview {
    enum Reason: String, Identifiable {
        case pagination, picker, topic
        var id: Self { self }
    }
    var spec: RankAccessSpec?
    var gated = false
    var open: (Reason) -> Void = { _ in }
    var maxGated = false
    var requestMax: (Reason) -> Void = { _ in }
    var vault: RankPreview {
        RankPreview(spec: RankAccessSpec(.corpusLibrary), gated: maxGated, open: requestMax)
    }
    var limit: Int { gated ? spec?.limit ?? .max : .max }

    func hasLockedRows(count: Int, next: Bool) -> Bool {
        gated && count > 0 && (count > limit || next)
    }
}

private struct RankPreviewKey: EnvironmentKey {
    static let defaultValue = RankPreview()
}

extension EnvironmentValues {
    var rankPreview: RankPreview {
        get { self[RankPreviewKey.self] }
        set { self[RankPreviewKey.self] = newValue }
    }
}

struct RankAccessHost: ViewModifier {
    let route: AppRoute
    @State private var state = RankEntitlements.shared
    @State private var reason: RankPreview.Reason?
    @State private var maxRequested = false
    @State private var now = Date.now
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.pushRoute) private var push
    @Environment(\.scenePhase) private var scenePhase

    private var requiresFullAccess: Bool {
        switch route {
        case .tagConstellation, .vaultChannel, .corpusTopicUpdates, .corpusTopicAuthors: true
        default: false
        }
    }

    func body(content: Content) -> some View {
        if let spec = RankAccessSpec(route) {
            let tier = state.effectiveTier(at: now)
            let gated = state.enabled && tier < spec.tier
            Group {
                if gated && requiresFullAccess {
                    let copy = VaultCopy(tag: l10n.activeTag)
                    ContentUnavailableView {
                        Label(spec.displayTitle(l10n), systemImage: "lock")
                    } description: {
                        Text(copy(spec.benefit == "tag_constellation" ? "tag_constellation_max_gate_desc" : "rank_gate_benefit_corpus_library"))
                    } actions: {
                        Button(copy("rank_gate_footer_cta_max")) { reason = .topic }
                            .buttonStyle(.borderedProminent)
                    }
                } else {
                    content
                }
            }
                .environment(\.rankPreview, .init(spec: spec, gated: gated,
                                                 open: { maxRequested = false; reason = $0 },
                                                 maxGated: state.enabled && tier < .max,
                                                 requestMax: { maxRequested = true; reason = $0 }))
                .sheet(item: $reason) { trigger in
                    let requested = maxRequested ? RankAccessSpec(.corpusLibrary) ?? spec : spec
                    upgrade(requested, reason: trigger, tier: tier)
                }
                .onChange(of: tier) { _, current in
                    if current >= (maxRequested ? .max : spec.tier) { reason = nil }
                }
                .onChange(of: state.enabled) { _, enabled in if !enabled { reason = nil } }
                .task(id: scenePhase) {
                    if scenePhase == .active { await state.refresh(plazaCurrentUID()) }
                }
                .task(id: state.plan?.ownedExpiresAt) {
                    guard let expiration = state.plan?.ownedExpiresAt else { return }
                    let delta = TimeInterval(expiration) / 1000 - Date().timeIntervalSince1970
                    if delta > 0 {
                        do { try await Task.sleep(for: .seconds(delta)) } catch { return }
                    }
                    now = .now
                }
        } else {
            content.environment(\.rankPreview, RankPreview())
        }
    }

    private func upgrade(_ spec: RankAccessSpec, reason: RankPreview.Reason, tier: RankMembership) -> some View {
        let copy = VaultCopy(tag: l10n.activeTag)
        let subject = reason == .pagination ? spec.displayTitle(l10n) : spec.tier.label
        return NavigationStack {
            Form {
                Section {
                    Text(copy("rank_gate_sheet_title_\(reason.rawValue)", subject)).font(.title2.bold())
                    Text(copy(spec.benefit == "corpus_search" ? "corpus_search_gate_benefit" : "rank_gate_benefit_\(spec.benefit)"))
                    Text(copy(plazaCurrentUID() == 0 ? "rank_gate_sheet_status_guest" :
                                        tier == .pro ? "rank_gate_sheet_status_pro_to_max" : "rank_gate_sheet_status_free", String(spec.limit)))
                        .font(.subheadline).foregroundStyle(.secondary)
                }
                ForEach(["pro", "max"], id: \.self) { key in
                    Section {
                        Text(copy("rank_gate_sheet_plan_summary_\(key)")).font(.headline)
                        Text(copy("rank_gate_sheet_perk_ranks_\(key)"))
                        Text(copy("rank_gate_sheet_perk_quota_\(key)"))
                        if key == "pro", spec.tier == .max {
                            Text(copy("rank_gate_sheet_perk_current_excluded", spec.displayTitle(l10n)))
                                .font(.footnote).foregroundStyle(.secondary)
                        }
                    } header: { Text(key.uppercased()) }
                }
                Section {
                    Button(copy(tier == .pro ? "rank_gate_sheet_cta_upgrade" : "rank_gate_sheet_cta_unlock", spec.tier.label)) {
                        self.reason = nil
                        push(.searchUsage)
                    }
                    if state.referralEnabled {
                        Button(copy("rank_gate_sheet_cta_referral")) {
                            self.reason = nil
                            push(.referral())
                        }
                    }
                }
            }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(copy("rank_gate_sheet_close")) { self.reason = nil }
                }
            }
        }
        .presentationDetents([.medium, .large])
    }
}

struct RankPreviewFooter: View {
    @Environment(\.rankPreview) private var preview
    @Environment(OnboardingStore.self) private var l10n
    let count: Int
    let next: Bool

    var body: some View {
        if let spec = preview.spec, preview.hasLockedRows(count: count, next: next) {
            let copy = VaultCopy(tag: l10n.activeTag)
            let tier = spec.tier == .pro ? "pro" : "max"
            VStack(alignment: .leading, spacing: 8) {
                Text(copy("rank_gate_preview_hint", String(min(count, spec.limit)))).font(.footnote)
                Text(copy("rank_gate_headline_\(tier)", spec.displayTitle(l10n))).font(.headline)
                Text(copy(spec.benefit == "corpus_search" ? "corpus_search_gate_benefit" : "rank_gate_benefit_\(spec.benefit)")).foregroundStyle(.secondary)
                Button(copy("rank_gate_footer_cta_\(tier)")) { preview.open(.pagination) }
                    .buttonStyle(.borderedProminent)
                    .frame(minHeight: 44)
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.v3CardFill, in: .rect(cornerRadius: 18))
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
        }
    }
}
