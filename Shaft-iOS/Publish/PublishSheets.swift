import SwiftUI
import UIKit

// MARK: - Info Sheet (All 7 Topics, 1:1 PublishSheets.kt)

struct PublishInfoSheet: View {
    let topic: PublishInfoTopic
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var scheme
    @State private var showGuidelinesWeb = false

    private var copy: PublishCopy { .init(tag: l10n.activeTag) }

    private var iconName: String {
        switch topic {
        case .guidelines: "shield.lefthalf.filled"
        case .workType: "square.grid.2x2"
        case .ageRating: "exclamationmark.shield"
        case .sexualContent: "eye.slash"
        case .aiGenerated: "sparkles"
        case .citationWork: "rectangle.stack.badge.plus"
        case .userEvent: "flag.2.crossed"
        }
    }

    private var titleText: String {
        switch topic {
        case .guidelines: copy("publish_guidelines_title")
        case .workType: copy("publish_info_work_type_title")
        case .ageRating: copy("publish_info_age_title")
        case .sexualContent: copy("publish_info_sexual_title")
        case .aiGenerated: copy("publish_info_ai_title")
        case .citationWork: copy("publish_info_citation_title")
        case .userEvent: copy("publish_info_event_title")
        }
    }

    private var bullets: [String] {
        switch topic {
        case .guidelines:
            [copy("publish_guidelines_rule_1"), copy("publish_guidelines_rule_2"), copy("publish_guidelines_rule_3")]
        case .workType:
            [copy("publish_info_work_type_1"), copy("publish_info_work_type_2")]
        case .ageRating:
            [copy("publish_info_age_all"), copy("publish_info_age_r18"), copy("publish_info_age_r18g")]
        case .sexualContent:
            [copy("publish_info_sexual_1"), copy("publish_info_sexual_2")]
        case .aiGenerated:
            [copy("publish_info_ai_1"), copy("publish_info_ai_2")]
        case .citationWork:
            [copy("publish_info_citation_1"), copy("publish_info_citation_2")]
        case .userEvent:
            [copy("publish_info_event_1"), copy("publish_info_event_2")]
        }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    HStack(spacing: 12) {
                        PublishAsymmetricIconTile(systemImage: iconName, size: 44, iconSize: 20)
                        PlazaText(value: titleText, size: 20, weight: 700)
                    }

                    VStack(alignment: .leading, spacing: 12) {
                        ForEach(Array(bullets.enumerated()), id: \.offset) { _, line in
                            HStack(alignment: .top, spacing: 10) {
                                Circle()
                                    .fill(ArtlistPalette.primary)
                                    .frame(width: 6, height: 6)
                                    .padding(.top, 7)
                                Text(line)
                                    .font(.system(size: 14))
                                    .foregroundStyle(Theme.v3Text1)
                                    .lineSpacing(6)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    .padding(16)
                    .vaultCard()

                    if topic == .guidelines {
                        Text(copy("publish_guidelines_penalty"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.v3Danger)
                            .lineSpacing(4)
                            .padding(14)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .background(PublishStudioPalette.destructiveFill(scheme), in: .rect(cornerRadius: 16))
                            .overlay {
                                RoundedRectangle(cornerRadius: 16, style: .continuous)
                                    .strokeBorder(PublishStudioPalette.destructiveStroke(scheme), lineWidth: 0.5)
                            }

                        Button { showGuidelinesWeb = true } label: {
                            Label(copy("publish_guidelines_terms_link"), systemImage: "safari")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(ArtlistPalette.accent)
                                .frame(maxWidth: .infinity, minHeight: 46)
                                .background(ArtlistPalette.primary.opacity(0.14), in: Capsule())
                                .overlay { Capsule().strokeBorder(ArtlistPalette.primary.opacity(0.28), lineWidth: 0.5) }
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(20)
            }
            .background(Theme.v3Bg.ignoresSafeArea())
            .safeAreaInset(edge: .bottom) {
                Button { dismiss() } label: {
                    Text(copy("publish_sheet_understood"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(maxWidth: .infinity, minHeight: 50)
                        .background(ArtlistPalette.primary, in: Capsule())
                }
                .buttonStyle(PressScaleStyle())
                .padding(.horizontal, 20)
                .padding(.vertical, 12)
                .background(Theme.v3Bg.opacity(0.95))
            }
            .navigationDestination(isPresented: $showGuidelinesWeb) {
                WebArticleView(url: PublishLimits.pixivGuidelinesURL)
            }
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }
}

// MARK: - Media Lightbox (1:1 PublishMediaLightboxDialog)

struct PublishMediaLightboxView: View {
    let media: [PublishMediaItem]
    let initialIndex: Int
    var readOnly: Bool = false
    var onPromoteCover: ((Int) -> Void)? = nil
    var onRemove: ((String) -> Void)? = nil

    @State private var currentIndex: Int
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss

    private var copy: PublishCopy { .init(tag: l10n.activeTag) }

    init(
        media: [PublishMediaItem],
        initialIndex: Int,
        readOnly: Bool = false,
        onPromoteCover: ((Int) -> Void)? = nil,
        onRemove: ((String) -> Void)? = nil
    ) {
        self.media = media
        self.initialIndex = initialIndex
        self.readOnly = readOnly
        self.onPromoteCover = onPromoteCover
        self.onRemove = onRemove
        _currentIndex = State(initialValue: min(max(0, initialIndex), max(0, media.count - 1)))
    }

    private var currentItem: PublishMediaItem? {
        guard media.indices.contains(currentIndex) else { return nil }
        return media[currentIndex]
    }

    var body: some View {
        ZStack {
            Color(hex: 0x0A0A0F).ignoresSafeArea()

            if !media.isEmpty {
                TabView(selection: $currentIndex) {
                    ForEach(Array(media.enumerated()), id: \.element.id) { idx, item in
                        ZoomablePublishLocalImage(path: item.filePath)
                            .tag(idx)
                    }
                }
                .tabViewStyle(.page(indexDisplayMode: .never))
                .ignoresSafeArea()
            }
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            HStack {
                let headerText = currentIndex == 0
                    ? copy("publish_lightbox_cover_header", "1", String(media.count))
                    : "\(currentIndex + 1) / \(media.count)"
                Text(headerText)
                    .font(.custom("Montserrat-Bold", size: 15, relativeTo: .subheadline))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                Spacer()
                Button { dismiss() } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 44, height: 44)
                        .background(.white.opacity(0.20), in: Circle())
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(copy("publish_lightbox_close"))
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .background(Color(hex: 0x0A0A0F, alpha: 0.55))
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            if let item = currentItem {
                VStack(alignment: .leading, spacing: 12) {
                    let meta = "\(item.width) × \(item.height) · \(PublishFormat.byteSize(item.sizeBytes)) · \(item.shortFormatLabel) · \(item.displayName)"
                    Text(meta)
                        .font(.system(size: 12.5, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(.white.opacity(0.80))
                        .lineLimit(2)

                    if !readOnly {
                        HStack(spacing: 10) {
                            if currentIndex > 0, let onPromoteCover {
                                Button {
                                    onPromoteCover(currentIndex)
                                    dismiss()
                                } label: {
                                    Text(copy("publish_stage_set_as_cover"))
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .background(ArtlistPalette.primary, in: Capsule())
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                            if let onRemove {
                                Button {
                                    onRemove(item.id)
                                    dismiss()
                                } label: {
                                    Text(copy("publish_lightbox_remove"))
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(.white)
                                        .frame(maxWidth: .infinity, minHeight: 44)
                                        .background(Theme.v3Danger.opacity(0.85), in: Capsule())
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                        }
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 14)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(Color(hex: 0x0A0A0F, alpha: 0.72))
            }
        }
        .preferredColorScheme(.dark)
    }
}

private struct ZoomablePublishLocalImage: View {
    let path: String
    @State private var image: UIImage?
    @State private var scale: CGFloat = 1
    @State private var lastScale: CGFloat = 1

    var body: some View {
        ZStack {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .scaledToFit()
                    .scaleEffect(scale)
                    .gesture(
                        MagnifyGesture()
                            .onChanged { value in
                                scale = min(5.0, max(1.0, lastScale * value.magnification))
                            }
                            .onEnded { _ in
                                lastScale = scale
                            }
                    )
                    .onTapGesture(count: 2) {
                        withAnimation(.spring(duration: 0.25)) {
                            scale = scale > 1.05 ? 1.0 : 2.2
                            lastScale = scale
                        }
                    }
            } else {
                ProgressView().tint(.white)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .task(id: path) {
            image = await PublishLocalImageCache.shared.image(for: path, maxPixel: 2400)
        }
    }
}
