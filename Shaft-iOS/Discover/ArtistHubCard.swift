import SwiftUI

// MARK: - Artist Hub Card (1:1 item_artist_hub_card.xml + commit 974f62b9c blur-fade wash)

struct ArtistHubCard: View {
    let item: ArtistHubItem
    let mirroredFollow: Bool
    let onSelectTag: (String) -> Void

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.pushRoute) private var push
    @State private var mute = MuteStore.shared

    private var copy: VaultCopy { .init(tag: l10n.activeTag) }
    private var visibleIllusts: [Illust] {
        mute.filter(item.illusts, hideAI: false).filter { !mute.isIllustMuted($0.id) }
    }
    private var previewNovels: [Novel] {
        if visibleIllusts.count >= 3 { return [] }
        return mute.filter(item.novels, hideAI: false).filter { !mute.isNovelMuted($0.id) && $0.realCoverURL != nil }
    }
    private var hasPreviews: Bool { !visibleIllusts.isEmpty || !previewNovels.isEmpty }
    private var displayName: String {
        let name = item.user.name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return name.isEmpty ? String(item.user.id) : name
    }
    private var accountHandle: String? {
        let raw = item.user.account?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : "@\(raw)"
    }
    private var metricsSummary: String? {
        ArtistHubRules.formatMetricsSummary(item: item, copy: copy)
    }
    private var bioSnippet: String? {
        let raw = item.profile?.commentSnippet?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }
    private var toolChip: String? {
        let raw = item.profile?.tool?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        return raw.isEmpty ? nil : raw
    }
    private var visibleTopTags: [String] {
        Array(item.topTags.filter { !mute.isTagNameMuted($0) }.prefix(4))
    }
    private var showVaultWorksChip: Bool {
        item.user.id > 0 && (item.stats?.corpusWorks ?? 0) > 0
    }
    private var hasChips: Bool {
        toolChip != nil || !visibleTopTags.isEmpty || showVaultWorksChip
    }
    private var hasMeta: Bool {
        metricsSummary != nil || bioSnippet != nil || hasChips
    }
    private var backdropURL: URL? {
        guard let raw = item.profile?.backgroundImageUrl?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.hasPrefix("https://") else { return nil }
        return URL(string: raw)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if hasPreviews {
                previewsStrip
            }
            identityRow
            if hasMeta {
                metaFooter
            }
        }
        .clipShape(.rect(cornerRadius: 22))
        .vaultCard()
        .contentShape(.rect(cornerRadius: 22))
    }

    // MARK: 1. Top-3 Representative Works Strip (flush top, 1:1 tiles, 2pt seams)

    private var previewsStrip: some View {
        HStack(spacing: 2) {
            ForEach(0..<3, id: \.self) { index in
                previewTile(at: index)
            }
        }
    }

    @ViewBuilder
    private func previewTile(at index: Int) -> some View {
        if index < visibleIllusts.count {
            let work = visibleIllusts[index]
            let url = (work.imageUrls?.squareMedium ?? work.imageUrls?.medium).flatMap(URL.init(string:))
            Button { push(.profileArtwork(work, profileID: item.user.id)) } label: {
                tileFrame(url: url)
            }
            .buttonStyle(.plain)
            .contextMenu { IllustCardMenuItems(illust: work) { visibleIllusts } }
        } else {
            let novelIndex = index - visibleIllusts.count
            if novelIndex >= 0, novelIndex < previewNovels.count {
                let novel = previewNovels[novelIndex]
                Button { push(AppRoute.novelDetail(novel.id).novelListDestination) } label: {
                    tileFrame(url: novel.realCoverURL)
                }
                .buttonStyle(.plain)
            } else {
                Button { push(.userProfile(item.user.id)) } label: {
                    Theme.v3Surface2.aspectRatio(1, contentMode: .fit)
                }
                .buttonStyle(.plain)
                .accessibilityHidden(true)
            }
        }
    }

    private func tileFrame(url: URL?) -> some View {
        Theme.v3Surface2
            .aspectRatio(1, contentMode: .fit)
            .overlay {
                if let url {
                    PixivAsyncImage(url: url, showsProgress: false, placeholder: .clear)
                        .scaledToFill()
                }
            }
            .clipped()
    }

    // MARK: 2. Identity & Follow Row with Optional Blurred-Fade Banner Backdrop (974f62b9c)

    private var identityRow: some View {
        HStack(spacing: 0) {
            Button { push(.userProfile(item.user.id)) } label: {
                HStack(spacing: 12) {
                    avatarView
                    VStack(alignment: .leading, spacing: 2) {
                        HStack(spacing: 6) {
                            PlazaText(value: displayName, size: 16, weight: 600)
                                .lineLimit(1)
                            if item.isAcceptingRequest {
                                requestInlinePill
                            }
                            Spacer(minLength: 0)
                        }
                        if let accountHandle {
                            PlazaText(value: accountHandle, size: 12, weight: 500, color: Theme.v3Text2)
                                .lineLimit(1)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .padding(.trailing, 10)

            ArtistHubFollowButton(user: item.user, mirroredFollow: mirroredFollow)
        }
        .padding(.leading, 16)
        .padding(.trailing, 16)
        .padding(.top, 11)
        .padding(.bottom, hasMeta ? 8 : 11)
        .background {
            if let backdropURL {
                // Exact port of TopAtmosphericFadeTransformation: blur r=14,
                // vertical alpha 1.0 -> 0.478 (@52%) -> 0.0, view alpha 0.18 light / 0.26 dark.
                GeometryReader { geo in
                    PixivAsyncImage(url: backdropURL, showsProgress: false, placeholder: .clear)
                        .scaledToFill()
                        .frame(width: geo.size.width, height: geo.size.height)
                        .blur(radius: 14)
                        .clipped()
                        .mask {
                            LinearGradient(
                                stops: [
                                    .init(color: .white, location: 0.0),
                                    .init(color: .white.opacity(0.478), location: 0.52),
                                    .init(color: .clear, location: 1.0),
                                ],
                                startPoint: .top,
                                endPoint: .bottom
                            )
                        }
                        .opacity(colorScheme == .dark ? 0.26 : 0.18)
                }
                .clipped()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
            }
        }
    }

    private var avatarView: some View {
        let avatarURL = (item.user.profileImageUrls?.medium ?? item.user.profileImageUrls?.px170x170)
            .flatMap(URL.init(string:))
        return ZStack {
            Circle().fill(ArtlistPalette.primary.opacity(0.14))
            PlazaText(
                value: String(displayName.prefix(1)).uppercased(),
                size: 17,
                weight: 700,
                color: ArtlistPalette.accent
            )
            if let avatarURL {
                PixivAsyncImage(url: avatarURL, showsProgress: false, placeholder: .clear)
                    .scaledToFill()
            }
        }
        .padding(0.75)
        .frame(width: 44, height: 44)
        .clipShape(Circle())
        .overlay {
            Circle().strokeBorder(ArtlistPalette.primary, lineWidth: 1.5)
        }
        .accessibilityHidden(true)
    }

    private var requestInlinePill: some View {
        let fill = colorScheme == .dark ? Color(hex: 0x10B981, alpha: 0.20) : Color(hex: 0x059669, alpha: 0.12)
        let stroke = colorScheme == .dark ? Color(hex: 0x10B981, alpha: 0.40) : Color(hex: 0x059669, alpha: 0.30)
        let text = colorScheme == .dark ? Color(hex: 0x6EE7B7) : Color(hex: 0x047857)
        return PlazaText(value: copy("artist_hub_badge_request"), size: 10, weight: 700, color: text)
            .lineLimit(1)
            .fixedSize()
            .padding(.horizontal, 7)
            .padding(.vertical, 2)
            .background(fill, in: Capsule())
            .overlay { Capsule().strokeBorder(stroke, lineWidth: 0.5) }
    }

    // MARK: 3. Rich Profile & Archive Footer

    private var metaFooter: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let metricsSummary {
                Text(metricsSummary)
                    .font(.custom("Montserrat-Medium", size: 12, relativeTo: .caption))
                    .monospacedDigit()
                    .foregroundStyle(ArtlistPalette.accent)
                    .lineLimit(1)
            }
            if let bioSnippet {
                Text(bioSnippet)
                    .font(.system(size: 12.5))
                    .lineSpacing(3)
                    .foregroundStyle(Theme.v3Text2)
                    .lineLimit(2)
                    .padding(.top, metricsSummary != nil ? 5 : 0)
            }
            if hasChips {
                FlowLayout(spacing: 6) {
                    if let toolChip {
                        Text(toolChip)
                            .font(.system(size: 11, weight: .semibold))
                            .foregroundStyle(Theme.v3TextSecondary)
                            .lineLimit(1)
                            .padding(.horizontal, 9)
                            .padding(.vertical, 4)
                            .background(ArtlistPalette.primary.opacity(0.08), in: .rect(cornerRadius: 12))
                            .overlay {
                                RoundedRectangle(cornerRadius: 12)
                                    .strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5)
                            }
                    }
                    ForEach(visibleTopTags, id: \.self) { tag in
                        Button { onSelectTag(tag) } label: {
                            Text("#\(tag)")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(Theme.v3TagText)
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(ArtlistPalette.primary.opacity(0.15), in: .rect(cornerRadius: 12))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12)
                                        .strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5)
                                }
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                    if showVaultWorksChip {
                        Button { push(.vaultArtist(id: item.user.id, name: displayName)) } label: {
                            Text("\(copy("artist_hub_action_corpus_works")) ›")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(ArtlistPalette.accent)
                                .lineLimit(1)
                                .padding(.horizontal, 9)
                                .padding(.vertical, 4)
                                .background(ArtlistPalette.primary.opacity(0.10), in: .rect(cornerRadius: 12))
                                .overlay {
                                    RoundedRectangle(cornerRadius: 12)
                                        .strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5)
                                }
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(.top, (metricsSummary != nil || bioSnippet != nil) ? 8 : 0)
            }
        }
        .padding(.horizontal, 16)
        .padding(.bottom, 13)
        .contentShape(.rect)
        .onTapGesture { push(.userProfile(item.user.id)) }
    }
}

// MARK: - Follow Button (1:1 renderFollowPill in ArtistHubFeedFragment.kt)

private struct ArtistHubFollowButton: View {
    let user: PixivUser
    let mirroredFollow: Bool

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.pushRoute) private var push
    @State private var store = InteractionStore.shared

    private var loggedIn: Bool { store.ownerUid > 0 && store === InteractionStore.shared }
    private var followed: Bool {
        if let override = store.userFollowed[user.id] { return override }
        return mirroredFollow
    }
    private var isPrivate: Bool { followed && store.isPrivateFollow(id: user.id) }
    private var busy: Bool { store.followBusy.contains(user.id) }

    private var label: String {
        guard loggedIn else { return l10n.t(.corpusTopicOpenAuthor) }
        if !followed { return l10n.t(.detailFollow) }
        return l10n.t(isPrivate ? .userV3FollowingPrivate : .profileFollowing)
    }

    var body: some View {
        Group {
            if !loggedIn {
                Button { push(.userProfile(user.id)) } label: { pillView(solid: true) }
                    .buttonStyle(PlazaPressStyle())
            } else {
                pillView(solid: !followed)
                    .opacity(busy ? 0.55 : 1)
                    .onTapGesture {
                        guard !busy else { return }
                        let target = !followed
                        BookmarkHaptics.commit(bookmarking: target)
                        Task { await updateFollow(target, restrict: nil) }
                    }
                    .onLongPressGesture {
                        guard !busy else { return }
                        BookmarkHaptics.commit(bookmarking: true)
                        Task { await updateFollow(true, restrict: "private") }
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityLabel(label)
            }
        }
        .frame(minHeight: 48)
    }

    private func pillView(solid: Bool) -> some View {
        Text(label)
            .font(.custom("Montserrat-SemiBold", size: 13.5, relativeTo: .subheadline))
            .foregroundStyle(solid ? .white : Theme.v3TextSecondary)
            .multilineTextAlignment(.center)
            .lineLimit(2)
            .padding(.horizontal, 16)
            .frame(minWidth: 74, minHeight: 36)
            .background(solid ? ArtlistPalette.primary : ArtlistPalette.primary.opacity(0.20), in: Capsule())
            .overlay {
                if !solid {
                    Capsule().strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5)
                }
            }
            .contentShape(Capsule())
            .layoutPriority(1)
    }

    private func updateFollow(_ value: Bool, restrict: String?) async {
        do {
            try await store.setFollowed(value, id: user.id, restrict: restrict, user: user)
        } catch {
            BookmarkHaptics.failed()
        }
    }
}

// MARK: - Skeleton Card (1:1 UserCardSkeletonView geometry)

struct ArtistHubCardSkeleton: View {
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { _ in
                    Theme.v3Surface2.aspectRatio(1, contentMode: .fit)
                }
            }
            HStack(spacing: 12) {
                Circle().fill(Theme.v3Surface2).frame(width: 44, height: 44)
                VStack(alignment: .leading, spacing: 6) {
                    RoundedRectangle(cornerRadius: 4).fill(Theme.v3Surface2).frame(width: 120, height: 14)
                    RoundedRectangle(cornerRadius: 4).fill(Theme.v3Surface2).frame(width: 80, height: 11)
                }
                Spacer(minLength: 0)
                Capsule().fill(Theme.v3Surface2).frame(width: 76, height: 36)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
        }
        .clipShape(.rect(cornerRadius: 22))
        .vaultCard()
        .shimmering()
        .accessibilityHidden(true)
    }
}
