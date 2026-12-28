import ImageIO
import PhotosUI
import SwiftUI
import UIKit

// MARK: - Shared V3 Publish Studio Tokens & Helpers (1:1 PublishStudioViews.kt)

enum PublishStudioPalette {
    static func destructiveFill(_ scheme: ColorScheme) -> Color {
        Theme.v3Danger.opacity(scheme == .dark ? 0.20 : 0.12)
    }

    static func destructiveStroke(_ scheme: ColorScheme) -> Color {
        Theme.v3Danger.opacity(scheme == .dark ? 0.40 : 0.34)
    }

    static func surfaceIdleOnCard(_ scheme: ColorScheme) -> Color {
        Theme.v3Surface2
    }
}

struct PublishSectionHeader: View {
    let title: String
    var badgeText: String? = nil
    var badgeTint: Color = ArtlistPalette.primary

    @Environment(\.colorScheme) private var scheme

    var body: some View {
        HStack(spacing: 10) {
            Capsule()
                .fill(LinearGradient(
                    colors: [ArtlistPalette.primary, Color(hex: 0xAB62ED)],
                    startPoint: .top,
                    endPoint: .bottom
                ))
                .frame(width: 4, height: 18)
            PlazaText(value: title, size: 18, weight: 700)
                .accessibilityAddTraits(.isHeader)
            Spacer(minLength: 8)
            if let badgeText, !badgeText.isEmpty {
                Text(badgeText)
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(badgeTint)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 4)
                    .background(badgeTint.opacity(scheme == .dark ? 0.20 : 0.12), in: Capsule())
                    .overlay { Capsule().strokeBorder(badgeTint.opacity(0.32), lineWidth: 0.5) }
            }
        }
    }
}

struct PublishAsymmetricIconTile: View {
    let systemImage: String
    var size: CGFloat = 56
    var iconSize: CGFloat = 26
    var tint: Color = ArtlistPalette.accent

    var body: some View {
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: size * 0.30,
            bottomLeadingRadius: size * 0.125,
            bottomTrailingRadius: size * 0.30,
            topTrailingRadius: size * 0.30,
            style: .continuous
        )
        ZStack {
            shape.fill(tint.opacity(0.18))
            Image(systemName: systemImage)
                .font(.system(size: iconSize, weight: .semibold))
                .foregroundStyle(tint)
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

// MARK: - Background-Decoded Local Image Cache (keeps 120fps filmstrip & preview)

@MainActor
final class PublishLocalImageCache {
    static let shared = PublishLocalImageCache()
    private let cache = NSCache<NSString, UIImage>()

    private init() {
        cache.countLimit = 80
    }

    func image(for path: String, maxPixel: Int) async -> UIImage? {
        let key = "\(path)#\(maxPixel)" as NSString
        if let hit = cache.object(forKey: key) { return hit }
        let decoded: UIImage? = await Task.detached(priority: .userInitiated) {
            let url = URL(fileURLWithPath: path)
            guard let source = CGImageSourceCreateWithURL(url as CFURL, nil) else {
                return UIImage(contentsOfFile: path)
            }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel,
            ]
            if let cg = CGImageSourceCreateThumbnailAtIndex(source, 0, opts as CFDictionary) {
                return UIImage(cgImage: cg)
            }
            return UIImage(contentsOfFile: path)
        }.value
        if let decoded {
            cache.setObject(decoded, forKey: key)
        }
        return decoded
    }
}

struct PublishLocalImageView: View {
    let path: String
    var maxPixel: Int = 900
    var contentMode: ContentMode = .fill

    @State private var image: UIImage?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image)
                    .resizable()
                    .aspectRatio(contentMode: contentMode)
            } else {
                Theme.v3Surface2
                    .overlay {
                        ProgressView().controlSize(.small)
                    }
            }
        }
        .task(id: "\(path)#\(maxPixel)") {
            image = await PublishLocalImageCache.shared.image(for: path, maxPixel: maxPixel)
        }
    }
}

// MARK: - Artwork Canvas Stage (1:1 PublishArtworkStageView.kt)

struct PublishArtworkStageView: View {
    @Bindable var vm: PublishIllustViewModel
    @Binding var pickerItems: [PhotosPickerItem]
    @Binding var pickerPresented: Bool
    let onOpenLightbox: (Int) -> Void

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.colorScheme) private var scheme
    @State private var draggingMediaID: String?

    private var copy: PublishCopy { .init(tag: l10n.activeTag) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if vm.draft.media.isEmpty {
                emptyHeroCard
            } else {
                populatedGallery
            }
            if vm.inspectingMediaCount > 0 {
                HStack(spacing: 8) {
                    ProgressView().controlSize(.small).tint(ArtlistPalette.accent)
                    Text(copy("publish_stage_inspecting", String(vm.inspectingMediaCount)))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ArtlistPalette.accent)
                }
                .padding(.top, 8)
            }
        }
    }

    // MARK: Empty Hero Card

    private var emptyHeroCard: some View {
        let shape = RoundedRectangle(cornerRadius: 26, style: .continuous)
        return VStack(spacing: 0) {
            PublishAsymmetricIconTile(systemImage: "square.and.arrow.up", size: 56, iconSize: 24)

            PlazaText(value: copy("publish_stage_empty_title"), size: 18, weight: 700)
                .padding(.top, 14)

            Text(copy("publish_stage_empty_subtitle"))
                .font(.system(size: 13))
                .foregroundStyle(Theme.v3Text2)
                .multilineTextAlignment(.center)
                .lineSpacing(4)
                .padding(.top, 6)

            Button { pickerPresented = true } label: {
                Label(copy("publish_stage_pick_cta"), systemImage: "photo.badge.plus")
                    .font(.system(size: 14.5, weight: .semibold))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 22)
                    .frame(minHeight: 48)
                    .background(ArtlistPalette.primary, in: Capsule())
            }
            .buttonStyle(PressScaleStyle())
            .disabled(vm.isInputLocked)
            .padding(.top, 18)

            FlowLayout(spacing: 6) {
                specChip(copy("publish_spec_formats"))
                specChip(copy("publish_spec_max_pages", String(PublishLimits.maxImages)))
                specChip(copy("publish_spec_max_size"))
            }
            .padding(.top, 16)
        }
        .frame(maxWidth: .infinity)
        .padding(.horizontal, 24)
        .padding(.top, 28)
        .padding(.bottom, 24)
        .background {
            shape.fill(LinearGradient(
                colors: [ArtlistPalette.primary.opacity(0.08), ArtlistPalette.card],
                startPoint: .topLeading,
                endPoint: .bottomTrailing
            ))
        }
        .overlay {
            shape.strokeBorder(
                ArtlistPalette.primary.opacity(0.32),
                style: StrokeStyle(lineWidth: 1.5, dash: [8, 6])
            )
        }
        .contentShape(shape)
        .onTapGesture {
            if !vm.isInputLocked { pickerPresented = true }
        }
    }

    private func specChip(_ text: String) -> some View {
        Text(text)
            .font(.system(size: 11, weight: .medium))
            .monospacedDigit()
            .foregroundStyle(Theme.v3Text2)
            .padding(.horizontal, 9)
            .padding(.vertical, 4)
            .background(PublishStudioPalette.surfaceIdleOnCard(scheme), in: Capsule())
    }

    // MARK: Populated Gallery (256pt Hero + Draggable Filmstrip + Quota Bar)

    private var populatedGallery: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let active = vm.activePreviewMedia {
                heroPreviewFrame(active)
            }
            filmstrip
                .padding(.top, 12)
            quotaRow
                .padding(.top, 8)
            quotaMeter
                .padding(.top, 6)
        }
    }

    private func heroPreviewFrame(_ item: PublishMediaItem) -> some View {
        let count = vm.draft.media.count
        let idx = min(max(0, vm.selectedPreviewIndex), max(0, count - 1))
        let pageLabel: String = if idx == 0 {
            count == 1 ? copy("publish_stage_cover_single") : copy("publish_stage_cover_multi", String(count))
        } else {
            copy("publish_stage_page_index", String(idx + 1), String(count))
        }

        return ZStack {
            ArtlistPalette.primary.opacity(0.08)
            PublishLocalImageView(path: item.filePath, maxPixel: 1200, contentMode: .fit)
                .frame(maxWidth: .infinity, maxHeight: 256)
                .onTapGesture { onOpenLightbox(idx) }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 256)
        .overlay(alignment: .top) {
            HStack(spacing: 8) {
                Text(pageLabel)
                    .font(.system(size: 12, weight: .bold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .padding(.horizontal, 11)
                    .padding(.vertical, 6)
                    .background(Color(hex: 0x101018, alpha: 0.72), in: Capsule())
                    .overlay { Capsule().strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }

                Spacer(minLength: 0)

                if idx > 0, !vm.isInputLocked {
                    Button { vm.setAsCover(index: idx) } label: {
                        Text(copy("publish_stage_set_as_cover"))
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(ArtlistPalette.primary, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                }

                Button { onOpenLightbox(idx) } label: {
                    Image(systemName: "eye")
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(.white)
                        .frame(width: 36, height: 36)
                        .background(Color(hex: 0x101018, alpha: 0.72), in: Circle())
                        .overlay { Circle().strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }
                }
                .buttonStyle(PressScaleStyle())
                .accessibilityLabel(copy("publish_stage_zoom_desc"))
            }
            .padding(12)
        }
        .overlay(alignment: .bottomLeading) {
            if let error = item.error {
                HStack(spacing: 10) {
                    Text(errorMessage(for: error))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if !vm.isInputLocked {
                        Button { vm.removeMedia(id: item.id, copy: copy) } label: {
                            Text(copy("publish_stage_remove_invalid"))
                                .font(.system(size: 12, weight: .bold))
                                .foregroundStyle(Theme.v3Danger)
                                .padding(.horizontal, 10)
                                .padding(.vertical, 6)
                                .background(.white, in: Capsule())
                        }
                        .buttonStyle(PressScaleStyle())
                    }
                }
                .padding(.horizontal, 14)
                .padding(.vertical, 10)
                .frame(maxWidth: .infinity)
                .background(Theme.v3Danger.opacity(0.92))
            } else {
                let formatPart = item.willTranscodeTo.map { copy("publish_stage_transcode_badge", $0) }
                    ?? item.shortFormatLabel
                let metaText = "\(item.width) × \(item.height) · \(PublishFormat.byteSize(item.sizeBytes)) · \(formatPart)"
                Text(metaText)
                    .font(.system(size: 11.5, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(.white)
                    .lineLimit(1)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 5)
                    .background(Color(hex: 0x101018, alpha: 0.72), in: Capsule())
                    .padding(12)
            }
        }
        .clipShape(.rect(cornerRadius: 26))
        .overlay {
            RoundedRectangle(cornerRadius: 26, style: .continuous)
                .strokeBorder(item.error != nil ? Theme.v3Danger : ArtlistPalette.hairline, lineWidth: item.error != nil ? 1.5 : 0.5)
        }
    }

    private var filmstrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(Array(vm.draft.media.enumerated()), id: \.element.id) { index, item in
                    filmstripTile(item: item, index: index)
                }
                if vm.draft.media.count < PublishLimits.maxImages, !vm.isInputLocked {
                    Button { pickerPresented = true } label: {
                        VStack(spacing: 4) {
                            Image(systemName: "plus")
                                .font(.system(size: 20, weight: .semibold))
                            Text(copy("publish_stage_add_short"))
                                .font(.system(size: 11, weight: .semibold))
                        }
                        .foregroundStyle(ArtlistPalette.accent)
                        .frame(width: 78, height: 78)
                        .background(ArtlistPalette.primary.opacity(0.08), in: .rect(cornerRadius: 14))
                        .overlay {
                            RoundedRectangle(cornerRadius: 14, style: .continuous)
                                .strokeBorder(
                                    ArtlistPalette.primary.opacity(0.32),
                                    style: StrokeStyle(lineWidth: 1.2, dash: [5, 4])
                                )
                        }
                    }
                    .buttonStyle(PressScaleStyle())
                    .accessibilityLabel(copy("publish_stage_add_more"))
                }
            }
            .padding(.vertical, 4)
        }
        .frame(height: 86)
    }

    private func filmstripTile(item: PublishMediaItem, index: Int) -> some View {
        let selected = index == vm.selectedPreviewIndex
        let borderColor: Color = item.error != nil
            ? Theme.v3Danger
            : (selected ? ArtlistPalette.accent : ArtlistPalette.hairline)
        let borderWidth: CGFloat = item.error != nil ? 2 : (selected ? 2.5 : 0.5)

        return ZStack {
            PublishLocalImageView(path: item.filePath, maxPixel: 260, contentMode: .fill)
                .frame(width: 78, height: 78)
                .clipped()
                .onTapGesture { vm.selectedPreviewIndex = index }
        }
        .frame(width: 78, height: 78)
        .overlay(alignment: .bottomLeading) {
            Text(index == 0 ? copy("publish_stage_cover_tag") : "\(index + 1)")
                .font(.system(size: 10, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(.white)
                .padding(.horizontal, 6)
                .padding(.vertical, 2)
                .background(index == 0 ? ArtlistPalette.primary : Color(hex: 0x101018, alpha: 0.72), in: Capsule())
                .padding(5)
        }
        .overlay(alignment: .topTrailing) {
            if !vm.isInputLocked {
                Button { vm.removeMedia(id: item.id, copy: copy) } label: {
                    Image(systemName: "xmark")
                        .font(.system(size: 9.5, weight: .bold))
                        .foregroundStyle(.white)
                        .frame(width: 20, height: 20)
                        .background(Color(hex: 0x101018, alpha: 0.75), in: Circle())
                        .frame(width: 32, height: 32)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(copy("publish_stage_remove_image"))
            }
        }
        .clipShape(.rect(cornerRadius: 14))
        .overlay {
            RoundedRectangle(cornerRadius: 14, style: .continuous)
                .strokeBorder(borderColor, lineWidth: borderWidth)
        }
        .scaleEffect(draggingMediaID == item.id ? 1.06 : 1.0)
        .animation(.easeOut(duration: 0.14), value: draggingMediaID)
        .draggable(item.id) {
            PublishLocalImageView(path: item.filePath, maxPixel: 200, contentMode: .fill)
                .frame(width: 68, height: 68)
                .clipShape(.rect(cornerRadius: 12))
                .onAppear { draggingMediaID = item.id }
        }
        .dropDestination(for: String.self) { dropped, _ in
            defer { draggingMediaID = nil }
            guard let sourceID = dropped.first,
                  let fromIdx = vm.draft.media.firstIndex(where: { $0.id == sourceID }),
                  let toIdx = vm.draft.media.firstIndex(where: { $0.id == item.id }),
                  fromIdx != toIdx else { return false }
            withAnimation(.spring(duration: 0.25)) {
                vm.moveMedia(from: fromIdx, to: toIdx)
            }
            return true
        } isTargeted: { targeted in
            if !targeted, draggingMediaID == item.id { draggingMediaID = nil }
        }
        .contextMenu {
            if index > 0, !vm.isInputLocked {
                Button(copy("publish_stage_set_as_cover")) { vm.setAsCover(index: index) }
            }
            if index > 0, !vm.isInputLocked {
                Button("←") { vm.moveMedia(from: index, to: index - 1) }
            }
            if index + 1 < vm.draft.media.count, !vm.isInputLocked {
                Button("→") { vm.moveMedia(from: index, to: index + 1) }
            }
            if !vm.isInputLocked {
                Button(copy("publish_stage_remove_image"), role: .destructive) {
                    vm.removeMedia(id: item.id, copy: copy)
                }
            }
        }
    }

    private var quotaRow: some View {
        let exceeded = vm.draft.totalSizeBytes > PublishLimits.maxTotalBytes
        return HStack(spacing: 8) {
            Text(copy(
                "publish_stage_quota_summary",
                String(vm.draft.media.count),
                PublishFormat.byteSize(vm.draft.totalSizeBytes)
            ))
            .font(.system(size: 12, weight: .semibold))
            .monospacedDigit()
            .foregroundStyle(exceeded ? Theme.v3Danger : Theme.v3Text2)
            Spacer(minLength: 8)
            if vm.draft.media.count > 1 {
                Text(copy("publish_stage_drag_hint"))
                    .font(.system(size: 11.5))
                    .foregroundStyle(Theme.v3Text3)
                    .lineLimit(1)
            }
        }
    }

    private var quotaMeter: some View {
        let ratio = min(1.0, max(0.03, Double(vm.draft.totalSizeBytes) / Double(PublishLimits.maxTotalBytes)))
        let exceeded = vm.draft.totalSizeBytes > PublishLimits.maxTotalBytes
        return GeometryReader { geo in
            ZStack(alignment: .leading) {
                Capsule().fill(Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 0.13, darkAlpha: 0.25))
                Capsule()
                    .fill(exceeded ? Theme.v3Danger : ArtlistPalette.primary)
                    .frame(width: max(8, geo.size.width * ratio))
            }
        }
        .frame(height: 3)
        .accessibilityHidden(true)
    }

    private func errorMessage(for error: PublishMediaError) -> String {
        switch error {
        case .fileTooLarge: copy("publish_media_err_too_large")
        case .animatedGifUnsupported: copy("publish_media_err_animated_gif")
        case .unsupportedFormat: copy("publish_media_err_unsupported")
        case .unreadable: copy("publish_media_err_unreadable")
        }
    }
}
