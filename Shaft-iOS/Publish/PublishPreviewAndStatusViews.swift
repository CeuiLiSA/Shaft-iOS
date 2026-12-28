import SwiftUI
import UIKit

// MARK: - 1st-Level V3 Artwork Preview (1:1 PublishArtworkPreviewDialog.kt + bd8c1b335 + iOS Liquid Glass)

struct PublishArtworkPreviewView: View {
    let draft: PublishDraftData
    let user: PixivOAuthUser?
    let isReadyToPublish: Bool
    let onBackToEdit: () -> Void
    let onConfirmPublish: () -> Void

    @State private var pagesExpanded = false
    @State private var captionExpanded = false
    @State private var detailsExpanded = true
    @State private var fabVisible = true
    @State private var lightboxPage: LightboxPage?
    @State private var copiedToast: String?

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.colorScheme) private var scheme

    private struct LightboxPage: Identifiable { let id = UUID(); let index: Int }
    private var copy: PublishCopy { .init(tag: l10n.activeTag) }

    private var shouldCollapsePages: Bool { draft.media.count > 2 && !pagesExpanded }
    private var visiblePages: [PublishMediaItem] {
        shouldCollapsePages ? Array(draft.media.prefix(1)) : draft.media
    }
    private var nowTimestamp: String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyy-MM-dd HH:mm"
        return f.string(from: Date())
    }
    private var titleDisplay: String {
        let trimmed = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        return trimmed.isEmpty ? copy("publish_preview_untitled") : trimmed
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    artworkPagesSection
                    heroMetaSection
                    artistGlassCard
                    if !draft.caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                        captionSection
                    }
                    tagsSection
                    statsSection
                    detailPanelSection
                }
                .padding(.bottom, 104)
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { old, new in
                if new <= 12 {
                    fabVisible = true
                } else if new - old > 8 {
                    fabVisible = false
                } else if old - new > 8 {
                    fabVisible = true
                }
            }
            .ignoresSafeArea(.container, edges: .top)
            .nativeHeroTopBar(showsEdgeEffect: false) {
                topOverlayBar
            }

            if fabVisible {
                floatingLiquidGlassBar
                    .padding(.bottom, 18)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .background(Theme.v3Bg.ignoresSafeArea())
        .animation(.spring(duration: 0.28), value: fabVisible)
        .overlay(alignment: .top) {
            if let copiedToast {
                Text(copiedToast)
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .padding(.vertical, 8)
                    .background(Color(hex: 0x101018, alpha: 0.88), in: Capsule())
                    .padding(.top, 64)
                    .transition(.opacity)
            }
        }
        .animation(.easeInOut(duration: 0.2), value: copiedToast)
        .fullScreenCover(item: $lightboxPage) { page in
            PublishMediaLightboxView(media: draft.media, initialIndex: page.index, readOnly: true)
        }
    }

    // MARK: Top Overlay Chrome (iOS 26 Liquid Glass Back + Preview Badge + Whole-Pill Collapse)

    private var topOverlayBar: some View {
        VStack(alignment: .trailing, spacing: 8) {
            HStack {
                if #available(iOS 26, *) {
                    GlassEffectContainer(spacing: 4) {
                        backButton
                    }
                } else {
                    backButton
                }

                Spacer()

                Text(copy("publish_preview_badge"))
                    .font(.system(size: 11.5, weight: .bold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 5)
                    .background(Color(hex: 0x111116, alpha: 0.70), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.5) }
            }
            .padding(.horizontal, 12)
            .padding(.top, 6)

            // Per commit bd8c1b335: when multi-page work is expanded, tapping the ENTIRE
            // top-end capsule collapses it back to Page 1.
            if draft.media.count > 2, pagesExpanded {
                Button {
                    withAnimation(.spring(duration: 0.28)) { pagesExpanded = false }
                } label: {
                    HStack(spacing: 10) {
                        HStack(spacing: 4) {
                            Image(systemName: "arrow.up.and.line.horizontal.and.arrow.down")
                                .font(.system(size: 11, weight: .bold))
                            Text(l10n.t(.detailCollapsePages))
                                .font(.system(size: 12, weight: .bold))
                        }
                        Text("\(draft.media.count)P")
                            .font(.system(size: 12, weight: .semibold))
                            .monospacedDigit()
                            .foregroundStyle(.white.opacity(0.82))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 36)
                    .background(Color(hex: 0x111116, alpha: 0.72), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.20), lineWidth: 0.5) }
                }
                .buttonStyle(PressScaleStyle())
                .padding(.trailing, 12)
            }
        }
    }

    private var backButton: some View {
        Button(action: onBackToEdit) {
            Image(systemName: "chevron.backward")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(.primary)
                .frame(width: 40, height: 40)
                .nativeToolbarGlassCircle()
        }
        .buttonStyle(PlazaPressStyle())
        .accessibilityLabel(copy("publish_preview_back_edit"))
    }

    // MARK: 1. Pages Section

    @ViewBuilder
    private var artworkPagesSection: some View {
        if draft.media.isEmpty {
            VStack(spacing: 10) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 36, weight: .light))
                    .foregroundStyle(Theme.v3Text3)
                Text(copy("publish_preview_no_artwork"))
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.v3Text2)
            }
            .frame(maxWidth: .infinity)
            .frame(height: 300)
            .background(Theme.v3Surface2)
        } else {
            VStack(spacing: 0) {
                ForEach(Array(visiblePages.enumerated()), id: \.element.id) { index, item in
                    let aspect = (item.width > 0 && item.height > 0)
                        ? CGFloat(item.width) / CGFloat(item.height)
                        : 1.0
                    ZStack(alignment: .bottom) {
                        PublishLocalImageView(path: item.filePath, maxPixel: 1600, contentMode: .fit)
                            .frame(maxWidth: .infinity)
                            .aspectRatio(aspect, contentMode: .fit)
                            .onTapGesture { lightboxPage = LightboxPage(index: index) }

                        if index == 0, shouldCollapsePages {
                            ZStack(alignment: .bottom) {
                                LinearGradient(
                                    colors: [.clear, .black.opacity(0.45), .black.opacity(0.80)],
                                    startPoint: .top,
                                    endPoint: .bottom
                                )
                                .frame(height: 88)
                                .allowsHitTesting(false)

                                Button {
                                    withAnimation(.spring(duration: 0.28)) { pagesExpanded = true }
                                } label: {
                                    Label(
                                        l10n.t(.artworkV3ExpandAllPagesFmt, "\(draft.media.count - 1)"),
                                        systemImage: "square.stack"
                                    )
                                    .font(.system(size: 13, weight: .bold))
                                    .foregroundStyle(.white)
                                    .padding(.horizontal, 16)
                                    .frame(minHeight: 38)
                                    .background(Color(hex: 0x111116, alpha: 0.74), in: Capsule())
                                    .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
                                }
                                .buttonStyle(PressScaleStyle())
                                .padding(.bottom, 14)
                            }
                        }
                    }
                    Rectangle().fill(Theme.v3PageDivider).frame(height: 0.5)
                }
            }
        }
    }

    // MARK: 2. Hero Title & Meta

    private var heroMetaSection: some View {
        let typeText = draft.workType == .manga ? l10n.t(.detailTypeManga) : l10n.t(.detailTypeIllust)
        let pageCount = max(1, draft.media.count)
        let pagesLabel = pageCount <= 1 ? l10n.t(.detailPageOne) : l10n.t(.detailPagesFmt, "\(pageCount)")

        return VStack(alignment: .leading, spacing: 8) {
            Text(titleDisplay)
                .font(.system(size: 22, weight: .bold))
                .foregroundStyle(Theme.v3Text1)
                .frame(maxWidth: .infinity, alignment: .leading)

            HStack(spacing: 0) {
                Text(typeText)
                    .font(.system(size: 12, weight: .bold))
                    .foregroundStyle(Theme.v3Text2)
                if let ext = draft.media.first?.shortFormatLabel {
                    metaDot
                    Text(ext)
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.v3Text2)
                }
                metaDot
                Text(nowTimestamp)
                    .font(.system(size: 11))
                    .monospacedDigit()
                    .foregroundStyle(Theme.v3Text3)
                metaDot
                Text(pagesLabel)
                    .font(.system(size: 11))
                    .foregroundStyle(Theme.v3Text3)
            }
            .lineLimit(1)
        }
        .padding(.horizontal, 20)
        .padding(.top, 14)
        .padding(.bottom, 16)
    }

    private var metaDot: some View {
        Circle()
            .fill(Theme.v3Text3.opacity(0.6))
            .frame(width: 3, height: 3)
            .padding(.horizontal, 8)
    }

    // MARK: 3. Artist Glass XL Card (Follow button intentionally hidden)

    private var artistGlassCard: some View {
        let name = (user?.name.isEmpty == false ? user!.name : "Pixiv Creator")
        let account = user?.account ?? ""

        return HStack(spacing: 10) {
            MyAvatarView(userId: user?.id, size: 58, borderWidth: 1.5)
            VStack(alignment: .leading, spacing: 5) {
                HStack(spacing: 6) {
                    Text(name)
                        .font(.montserratBold(16))
                        .foregroundStyle(Theme.v3Text1)
                        .lineLimit(1)
                    if user?.isPremium == true {
                        Image(systemName: "star.fill")
                            .font(.system(size: 10))
                            .foregroundStyle(Theme.ink)
                            .frame(width: 18, height: 18)
                            .background(Theme.v3Gold, in: Circle())
                    }
                }
                if !account.isEmpty {
                    Text("@\(account)")
                        .font(.montserratMedium(11))
                        .foregroundStyle(Theme.v3Text3)
                        .lineLimit(1)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14)
        .padding(.vertical, 16)
        .v3Glass(corner: 28)
        .padding(.horizontal, 12)
        .padding(.bottom, 18)
    }

    // MARK: 4. Collapsible Caption

    private var captionSection: some View {
        let plain = draft.caption.trimmingCharacters(in: .whitespacesAndNewlines)
        return VStack(alignment: .leading, spacing: 10) {
            Text(l10n.t(.artworkV3DescLabel).uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(Theme.v3Text3)
                .padding(.horizontal, 8)

            Text(plain)
                .font(.system(size: 14))
                .foregroundStyle(Theme.v3Text1.opacity(0.78))
                .lineSpacing(14 * 0.65)
                .lineLimit(captionExpanded ? nil : 5)
                .padding(.horizontal, 8)

            if plain.count > 120 || plain.contains("\n") {
                Button {
                    withAnimation(.easeOut(duration: 0.2)) { captionExpanded.toggle() }
                } label: {
                    Text(l10n.t(captionExpanded ? .artworkV3DescCollapse : .artworkV3DescExpand))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(Theme.v3Blue)
                        .padding(.horizontal, 8)
                }
                .buttonStyle(.plain)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 18)
    }

    // MARK: 5. Tags Section (Auto-prepends R-18 / R-18G)

    private var tagsSection: some View {
        let previewTags = draft.displayPreviewTags
        return VStack(alignment: .leading, spacing: 10) {
            Text(l10n.t(.detailTagsLabel).uppercased())
                .font(.system(size: 11, weight: .bold))
                .tracking(1.1)
                .foregroundStyle(Theme.v3Text3)
                .padding(.horizontal, 8)

            if previewTags.isEmpty {
                Text(copy("publish_preview_no_tags"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.v3Text3)
                    .padding(.horizontal, 8)
            } else {
                FlowLayout(spacing: 8) {
                    ForEach(previewTags) { tag in
                        Button { copyText(tag.name) } label: {
                            HStack(spacing: 4) {
                                Text("# \(tag.name)")
                                    .foregroundStyle(Theme.v3TagText)
                                if let tr = tag.translatedName {
                                    Text(tr)
                                        .foregroundStyle(Theme.v3TagText.opacity(0.75))
                                }
                            }
                            .font(.system(size: 13))
                            .lineLimit(1)
                            .padding(.horizontal, 14)
                            .padding(.vertical, 7)
                            .background(Theme.v3TagChipFill, in: Capsule())
                            .overlay { Capsule().strokeBorder(Theme.v3TagChipBorder, lineWidth: 1) }
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(.horizontal, 8)
            }
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 18)
    }

    // MARK: 6. Zeroed Stats Section

    private var statsSection: some View {
        HStack(spacing: 12) {
            statBox(value: "0", label: l10n.t(.detailViewsLabel), gradient: Theme.v3ViewsGradient)
            statBox(value: "0", label: l10n.t(.detailBookmarksLabel), gradient: Theme.v3BookmarksGradient)
        }
        .padding(.horizontal, 12)
        .padding(.bottom, 18)
    }

    private func statBox(value: String, label: String, gradient: LinearGradient) -> some View {
        VStack(spacing: 4) {
            Text(value)
                .font(.montserratBold(26))
                .monospacedDigit()
                .foregroundStyle(gradient)
            Text(label)
                .font(.system(size: 11, weight: .semibold))
                .foregroundStyle(Theme.v3Text3)
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 16)
        .v3Glass(corner: 20)
    }

    // MARK: 7. Collapsible Artwork Details Panel (10 Copyable Chips)

    private var detailPanelSection: some View {
        let first = draft.media.first
        let resText = (first != nil && first!.width > 0 && first!.height > 0)
            ? "\(first!.width) × \(first!.height)"
            : "—"
        let ratingInfo: (String, Color) = switch draft.ageRating {
        case .allAges: (copy("publish_rating_all"), Theme.v3Blue)
        case .r18: ("R-18", Theme.v3Pink)
        case .r18g: ("R-18G", Theme.v3Danger)
        }
        let visibilityLabel: String = switch draft.visibility {
        case .public: copy("publish_vis_public_title")
        case .loginOnly: copy("publish_vis_login_title")
        case .myPixiv: copy("publish_vis_mypixiv_title")
        case .private: copy("publish_vis_private_title")
        }
        let interactionLabel = [
            copy(draft.commentsEnabled ? "publish_adv_summary_comments_on" : "publish_adv_summary_comments_off"),
            copy(draft.allowCitationWork ? "publish_adv_summary_citation_on" : "publish_adv_summary_citation_off"),
            copy(draft.allowOthersEditTags ? "publish_adv_summary_tag_edit_on" : "publish_adv_summary_tag_edit_off"),
        ].joined(separator: " · ")

        let chips: [(label: String, value: String, tint: Color?)] = [
            (l10n.t(.dpArtworkId), copy("publish_preview_pending_id"), nil),
            (l10n.t(.dpUserId), user.map { String($0.id) } ?? "—", nil),
            (copy("publish_field_work_type"), copy(draft.workType == .manga ? "publish_work_type_manga" : "publish_work_type_illust"), nil),
            (l10n.t(.dpResolution), resText, nil),
            (l10n.t(.dpPages), "\(max(1, draft.media.count))P", nil),
            (l10n.t(.dpAI), copy(draft.aiType == .aiGenerated ? "publish_ai_badge" : "publish_ai_human_short"), draft.aiType == .aiGenerated ? Theme.v3Purple : nil),
            (copy("publish_field_age_rating"), ratingInfo.0, ratingInfo.1),
            (l10n.t(.dpPublished), nowTimestamp, nil),
            (copy("publish_preview_detail_visibility"), visibilityLabel, nil),
            (copy("publish_preview_detail_interaction"), interactionLabel, nil),
        ]

        return VStack(alignment: .leading, spacing: 12) {
            Button {
                withAnimation(.easeInOut(duration: 0.2)) { detailsExpanded.toggle() }
            } label: {
                HStack {
                    Text(l10n.t(.detailArtworkDetails))
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(Theme.v3Text1)
                    Spacer()
                    Image(systemName: "chevron.down")
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Theme.v3Text2)
                        .rotationEffect(.degrees(detailsExpanded ? 180 : 0))
                }
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            if detailsExpanded {
                LazyVGrid(columns: [GridItem(.flexible(), spacing: 8), GridItem(.flexible(), spacing: 8)], spacing: 8) {
                    ForEach(Array(chips.enumerated()), id: \.offset) { _, chip in
                        Button { copyText(chip.value) } label: {
                            VStack(alignment: .leading, spacing: 3) {
                                Text(chip.label.uppercased())
                                    .font(.system(size: 10, weight: .bold))
                                    .foregroundStyle(Theme.v3Text3)
                                    .lineLimit(1)
                                Text(chip.value)
                                    .font(.system(size: 12.5, weight: .semibold))
                                    .monospacedDigit()
                                    .foregroundStyle(chip.tint ?? Theme.v3Text1)
                                    .lineLimit(2)
                                    .multilineTextAlignment(.leading)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(10)
                            .background(Theme.v3Surface2, in: .rect(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
        }
        .padding(16)
        .v3Glass(corner: 22)
        .padding(.horizontal, 12)
    }

    // MARK: Bottom Floating iOS 26 Liquid Glass Bar

    private var floatingLiquidGlassBar: some View {
        Group {
            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: 8) {
                    barContent
                        .glassEffect(.regular.interactive(), in: Capsule())
                }
            } else {
                barContent
                    .background(.ultraThinMaterial, in: Capsule())
                    .overlay { Capsule().strokeBorder(Theme.v3Border2, lineWidth: 0.5) }
                    .shadow(color: .black.opacity(0.18), radius: 14, y: 6)
            }
        }
    }

    private var barContent: some View {
        HStack(spacing: 0) {
            Button(action: onBackToEdit) {
                HStack(spacing: 6) {
                    Image(systemName: "chevron.backward").font(.system(size: 13, weight: .bold))
                    Text(copy("publish_preview_back_edit")).font(.system(size: 13.5, weight: .bold))
                }
                .foregroundStyle(Theme.v3Text1)
                .padding(.horizontal, 18)
                .frame(height: 48)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Rectangle()
                .fill(Theme.v3Border2)
                .frame(width: 1, height: 22)

            Button {
                if isReadyToPublish {
                    onConfirmPublish()
                } else {
                    onBackToEdit()
                }
            } label: {
                HStack(spacing: 6) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 13, weight: .bold))
                    Text(copy(isReadyToPublish ? "publish_preview_confirm_publish" : "publish_preview_incomplete_short"))
                        .font(.system(size: 13.5, weight: .bold))
                }
                .foregroundStyle(ArtlistPalette.accent)
                .opacity(isReadyToPublish ? 1.0 : 0.56)
                .padding(.horizontal, 18)
                .frame(height: 48)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 4)
    }

    private func copyText(_ value: String) {
        UIPasteboard.general.string = value
        copiedToast = l10n.t(.nrMsgCopied)
        Task {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            if copiedToast == l10n.t(.nrMsgCopied) { copiedToast = nil }
        }
    }
}

// MARK: - In-Flight Progress & Success Overlay (1:1 PublishStatusOverlayView.kt)

struct PublishStatusOverlayView: View {
    @Bindable var vm: PublishIllustViewModel
    let onViewPublished: (Int64) -> Void
    let onAnother: () -> Void
    let onDone: () -> Void

    @Environment(OnboardingStore.self) private var l10n
    @State private var copiedID = false

    private var copy: PublishCopy { .init(tag: l10n.activeTag) }

    var body: some View {
        ScrollView {
            VStack(spacing: 0) {
                if case .succeeded(let illustId, _) = vm.stage {
                    successView(illustId: illustId)
                } else {
                    progressView
                }
            }
            .frame(maxWidth: 560)
            .padding(.horizontal, 20)
            .padding(.top, 28)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.v3Bg.ignoresSafeArea())
    }

    // MARK: Progress Mode

    private var progressView: some View {
        let step: Int
        let headline: String
        let detail: String
        let readout: String
        let showSpinner: Bool
        let fraction: Double

        switch vm.stage {
        case .preparing(let cur, let total):
            step = 1
            headline = copy("publish_progress_preparing_title")
            detail = copy("publish_progress_preparing_detail", String(cur), String(total))
            readout = "\(cur) / \(total)"
            showSpinner = true
            fraction = 0.12
        case .uploading(let sent, let total, let percent):
            step = 2
            headline = copy("publish_progress_uploading_title")
            detail = copy("publish_progress_uploading_detail", PublishFormat.byteSize(sent), PublishFormat.byteSize(total))
            readout = "\(percent)%"
            showSpinner = percent >= 100
            fraction = 0.15 + 0.70 * (Double(percent) / 100.0)
        case .processing(_, _, let elapsed):
            step = 3
            headline = copy("publish_progress_processing_title")
            detail = copy("publish_progress_processing_detail", String(elapsed))
            readout = copy("publish_progress_processing_badge")
            showSpinner = true
            fraction = 0.92
        default:
            step = 1
            headline = copy("publish_progress_preparing_title")
            detail = ""
            readout = "0%"
            showSpinner = true
            fraction = 0.10
        }

        return VStack(spacing: 0) {
            coverThumbnail(size: 136, corner: 24)

            PlazaText(value: headline, size: 22, weight: 700)
                .multilineTextAlignment(.center)
                .padding(.top, 20)

            Text(detail)
                .font(.system(size: 13.5))
                .foregroundStyle(Theme.v3Text2)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .padding(.top, 6)

            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 10) {
                    if showSpinner {
                        ProgressView().tint(ArtlistPalette.primary)
                    }
                    Text(readout)
                        .font(.montserratBold(26))
                        .monospacedDigit()
                        .foregroundStyle(Theme.v3Text1)
                }

                GeometryReader { geo in
                    ZStack(alignment: .leading) {
                        Capsule().fill(Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.13, darkAlpha: 0.25))
                        Capsule()
                            .fill(ArtlistPalette.primary)
                            .frame(width: max(12, geo.size.width * fraction))
                            .animation(.easeInOut(duration: 0.25), value: fraction)
                    }
                }
                .frame(height: 6)
                .padding(.top, 12)

                VStack(alignment: .leading, spacing: 10) {
                    stepRow(label: copy("publish_step_prepare"), state: step > 1 ? .done : (step == 1 ? .active : .pending))
                    stepRow(label: copy("publish_step_upload"), state: step > 2 ? .done : (step == 2 ? .active : .pending))
                    stepRow(label: copy("publish_step_convert"), state: step > 3 ? .done : (step == 3 ? .active : .pending))
                }
                .padding(.top, 18)
            }
            .padding(18)
            .vaultCard()
            .padding(.top, 22)

            Text(copy("publish_progress_keep_open_hint"))
                .font(.system(size: 12.5))
                .foregroundStyle(Theme.v3Text2)
                .multilineTextAlignment(.center)
                .padding(.top, 14)
        }
    }

    private enum StepState { case pending, active, done }

    private func stepRow(label: String, state: StepState) -> some View {
        HStack(spacing: 10) {
            ZStack {
                Circle()
                    .fill(state == .done ? Theme.v3Green : (state == .active ? ArtlistPalette.primary : Theme.v3Surface2))
                if state == .done {
                    Image(systemName: "checkmark")
                        .font(.system(size: 11, weight: .bold))
                        .foregroundStyle(.white)
                } else if state == .active {
                    Circle().fill(.white).frame(width: 6, height: 6)
                }
            }
            .frame(width: 22, height: 22)

            Text(label)
                .font(.system(size: 13.5, weight: state == .pending ? .regular : .semibold))
                .foregroundStyle(state == .pending ? Theme.v3Text2.opacity(0.65) : Theme.v3Text1)
        }
    }

    // MARK: Success Mode

    private func successView(illustId: Int64) -> some View {
        let isManga = vm.draft.workType == .manga
        let metaText = copy(
            isManga ? "publish_success_work_meta_manga" : "publish_success_work_meta",
            String(max(1, vm.draft.media.count)),
            String(vm.draft.tags.count)
        )
        let titleText = vm.draft.title.trimmingCharacters(in: .whitespacesAndNewlines)

        return VStack(spacing: 0) {
            PublishSuccessBadgeView()

            PlazaText(value: copy("publish_success_title"), size: 26, weight: 700)
                .padding(.top, 18)

            Text(copy(isManga ? "publish_success_subtitle_manga" : "publish_success_subtitle"))
                .font(.system(size: 14))
                .foregroundStyle(Theme.v3Text2)
                .multilineTextAlignment(.center)
                .padding(.top, 6)

            if illustId > 0 {
                Button {
                    UIPasteboard.general.string = String(illustId)
                    copiedID = true
                    Task {
                        try? await Task.sleep(nanoseconds: 1_800_000_000)
                        copiedID = false
                    }
                } label: {
                    Text(copiedID ? l10n.t(.nrMsgCopied) : copy("publish_success_id_copy", String(illustId)))
                        .font(.system(size: 13, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(ArtlistPalette.accent)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 36)
                        .background(ArtlistPalette.primary.opacity(0.15), in: Capsule())
                        .overlay { Capsule().strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5) }
                }
                .buttonStyle(PressScaleStyle())
                .padding(.top, 14)
            }

            HStack(spacing: 14) {
                coverThumbnail(size: 72, corner: 14)
                VStack(alignment: .leading, spacing: 5) {
                    Text(titleText.isEmpty ? copy("publish_preview_untitled") : titleText)
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(Theme.v3Text1)
                        .lineLimit(2)
                    Text(metaText)
                        .font(.system(size: 12.5))
                        .monospacedDigit()
                        .foregroundStyle(Theme.v3Text2)
                }
                Spacer(minLength: 0)
            }
            .padding(14)
            .vaultCard()
            .padding(.top, 22)

            if illustId > 0 {
                Button { onViewPublished(illustId) } label: {
                    Text(copy("publish_success_view_work"))
                        .font(.system(size: 15.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(ArtlistPalette.primary, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .padding(.top, 24)
            }

            Button(action: onAnother) {
                Text(copy("publish_success_another"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ArtlistPalette.accent)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(ArtlistPalette.primary.opacity(0.15), in: Capsule())
                    .overlay { Capsule().strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5) }
            }
            .buttonStyle(PressScaleStyle())
            .padding(.top, 10)

            Button(action: onDone) {
                Text(copy("publish_success_done"))
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.v3Text2)
                    .frame(minHeight: 48)
            }
            .buttonStyle(.plain)
            .padding(.top, 6)
        }
    }

    @ViewBuilder
    private func coverThumbnail(size: CGFloat, corner: CGFloat) -> some View {
        if let first = vm.draft.media.first {
            PublishLocalImageView(path: first.filePath, maxPixel: 400, contentMode: .fill)
                .frame(width: size, height: size)
                .clipShape(.rect(cornerRadius: corner))
                .overlay {
                    RoundedRectangle(cornerRadius: corner, style: .continuous)
                        .strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5)
                }
        } else {
            RoundedRectangle(cornerRadius: corner, style: .continuous)
                .fill(ArtlistPalette.card)
                .frame(width: size, height: size)
                .overlay {
                    Image(systemName: "photo").font(.title2).foregroundStyle(Theme.v3Text3)
                }
        }
    }
}

/// 1:1 `PublishSuccessBadgeView`: 92×92pt container holding an 81pt asymmetric squircle
/// rotated -8° in `Theme.v3Green` with an upright white rounded checkmark & overshoot pop-in.
struct PublishSuccessBadgeView: View {
    @State private var appeared = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        ZStack {
            UnevenRoundedRectangle(
                topLeadingRadius: 26,
                bottomLeadingRadius: 36,
                bottomTrailingRadius: 28,
                topTrailingRadius: 36,
                style: .continuous
            )
            .fill(Theme.v3Green)
            .frame(width: 81, height: 81)
            .rotationEffect(.degrees(-8))

            Image(systemName: "checkmark")
                .font(.system(size: 36, weight: .bold))
                .foregroundStyle(.white)
        }
        .frame(width: 92, height: 92)
        .scaleEffect(appeared || reduceMotion ? 1.0 : 0.62)
        .opacity(appeared || reduceMotion ? 1.0 : 0.0)
        .onAppear {
            guard !reduceMotion else { appeared = true; return }
            withAnimation(.spring(response: 0.38, dampingFraction: 0.62)) {
                appeared = true
            }
        }
        .accessibilityHidden(true)
    }
}
