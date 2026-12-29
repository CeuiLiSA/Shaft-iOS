import SwiftUI
import UIKit

/// 作品一级详情翻页动画统一选择弹窗（供「设置 · 看图与详情」与一级详情页右上角「更多」菜单共用）。
///
/// 1:1 复刻 Android `DetailTransitionPickerDialog` 的 6 种风格、标题栏 `?` 可折叠说明，
/// 并附带一段由真实 GPU Metal Shader 实时驱动的互动预览条，方便在弹窗内当场对比每种翻页质感。
struct DetailTransitionPickerSheet: View {
    var onSelect: ((IllustDetailTransitionStyle) -> Void)? = nil
    /// 供视觉快照测试固定预览进度（默认 nil 走自动往复动画）。
    var fixedPreviewProgress: Float? = nil

    @State private var settings = AppSettingsStore.shared
    @State private var hintExpanded = false
    @State private var previewProgress: Float = 0.42

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(OnboardingStore.self) private var l10n

    private var copy: DetailTransitionCopy { DetailTransitionCopy(tag: l10n.activeTag) }
    private var currentStyle: IllustDetailTransitionStyle {
        IllustDetailTransitionStyle.fromId(settings.detailPageTransformerType)
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                // Header + Collapsible Help Toggle
                HStack(alignment: .center, spacing: 8) {
                    Text(copy("detail_page_transform_title"))
                        .font(.montserratExtraBold(20))
                        .foregroundStyle(Theme.v3Text1)
                    Spacer()
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        withAnimation(.easeInOut(duration: 0.22)) {
                            hintExpanded.toggle()
                        }
                    } label: {
                        Image(systemName: hintExpanded ? "questionmark.circle.fill" : "questionmark.circle")
                            .font(.system(size: 19, weight: .medium))
                            .foregroundStyle(hintExpanded ? Theme.brand : Theme.v3Text2)
                            .frame(width: 40, height: 40)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel(copy("detail_page_transform_help_desc"))
                }

                if hintExpanded {
                    Text(copy("detail_page_transform_hint"))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.v3Text2)
                        .lineSpacing(3)
                        .padding(14)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.brand.opacity(0.09), in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 16, style: .continuous)
                                .strokeBorder(Theme.brand.opacity(0.22), lineWidth: 0.75)
                        )
                        .transition(.opacity.combined(with: .move(edge: .top)))
                }

                // Live GPU Metal Shader Preview Stage
                DetailTransitionLivePreviewStage(
                    style: currentStyle,
                    fixedProgress: fixedPreviewProgress
                )
                .frame(height: 126)
                .clipShape(RoundedRectangle(cornerRadius: 20, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 20, style: .continuous)
                        .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
                )

                // 6 Connected Radio Rows
                let styles = IllustDetailTransitionStyle.allCases
                VStack(spacing: 2) {
                    ForEach(Array(styles.enumerated()), id: \.element) { idx, style in
                        styleRow(style, index: idx, total: styles.count)
                    }
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 16)
            .padding(.bottom, 24)
        }
        .background(Theme.v3Bg.ignoresSafeArea())
        .presentationDetents([.fraction(0.82), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    private func styleRow(_ style: IllustDetailTransitionStyle, index: Int, total: Int) -> some View {
        let selected = style == currentStyle
        let topR: CGFloat = index == 0 ? 20 : 5
        let botR: CGFloat = index == total - 1 ? 20 : 5
        let radii = RectangleCornerRadii(topLeading: topR, bottomLeading: botR, bottomTrailing: botR, topTrailing: topR)

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            if settings.detailPageTransformerType != style.id {
                settings.detailPageTransformerType = style.id
                onSelect?(style)
            }
        } label: {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(copy(style.titleKey))
                        .font(selected ? .montserratBold(15) : .montserratSemiBold(15))
                        .foregroundStyle(selected ? Theme.v3TextAccent : Theme.v3Text1)
                    Text(copy(style.subtitleKey))
                        .font(.system(size: 12.5))
                        .foregroundStyle(Theme.v3Text2)
                        .lineLimit(2)
                }
                Spacer(minLength: 8)
                ZStack {
                    if selected {
                        Circle()
                            .fill(Theme.brand)
                        Text("✓")
                            .font(.montserratExtraBold(12))
                            .foregroundStyle(.white)
                    } else {
                        Circle()
                            .strokeBorder(Theme.brand.opacity(0.32), lineWidth: 1.5)
                    }
                }
                .frame(width: 24, height: 24)
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .frame(minHeight: 62)
            .background(UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).fill(Theme.v3CardFill))
            .overlay(
                UnevenRoundedRectangle(cornerRadii: radii, style: .continuous)
                    .strokeBorder(selected ? Theme.brand.opacity(0.45) : Theme.v3CardHairline, lineWidth: selected ? 1.2 : 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// 实时预览 Metal 着色器效果的双页合成演示舞台（同时供视觉单测截取 5 种 Shader 真实 GPU 渲染画面）。
struct DetailTransitionLivePreviewStage: View {
    let style: IllustDetailTransitionStyle
    var fixedProgress: Float? = nil

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if let fixedProgress {
            renderStage(progress: fixedProgress, phase: 3.17)
        } else {
            TimelineView(.animation(minimumInterval: 1.0 / 60.0, paused: reduceMotion)) { ctx in
                let t = ctx.date.timeIntervalSinceReferenceDate
                let cycle = (t * 0.45).truncatingRemainder(dividingBy: 2.0)
                let raw = cycle <= 1.0 ? cycle : (2.0 - cycle)
                let smooth = Float(raw * raw * (3.0 - 2.0 * raw))
                renderStage(progress: smooth, phase: Float(t * 0.12).truncatingRemainder(dividingBy: 97))
            }
        }
    }

    private func renderStage(progress: Float, phase: Float) -> some View {
        let isDark = colorScheme == .dark
        let roles = DetailTransitionMath.layerRoles(style: style)

        return GeometryReader { geo in
            let size = geo.size
            ZStack {
                if style == .none {
                    samplePlateA(size: size)
                        .offset(x: -CGFloat(progress) * size.width)
                    samplePlateB(size: size)
                        .offset(x: (1 - CGFloat(progress)) * size.width)
                } else {
                    samplePlateA(size: size)
                        .detailTransitionShader(
                            style: style,
                            size: size,
                            progress: progress,
                            role: roles.leftRole,
                            phase: phase,
                            isDark: isDark,
                            reduceMotion: reduceMotion
                        )
                        .zIndex(roles.leftOnTop ? 2 : 1)

                    samplePlateB(size: size)
                        .detailTransitionShader(
                            style: style,
                            size: size,
                            progress: progress,
                            role: roles.rightRole,
                            phase: phase,
                            isDark: isDark,
                            reduceMotion: reduceMotion
                        )
                        .zIndex(roles.leftOnTop ? 1 : 2)
                }
            }
            .clipped()
        }
    }

    private func samplePlateA(size: CGSize) -> some View {
        ZStack {
            Image(uiImage: Self.artworkPlateA)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .clipped()
            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("PAGE 01")
                        .font(.montserratExtraBold(10.5))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("Twilight Horizon")
                        .font(.montserratBold(17))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                }
                Spacer()
            }
            .padding(.horizontal, 18)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    private func samplePlateB(size: CGSize) -> some View {
        ZStack {
            Image(uiImage: Self.artworkPlateB)
                .resizable()
                .aspectRatio(contentMode: .fill)
                .frame(width: size.width, height: size.height)
                .clipped()
            HStack {
                Spacer()
                VStack(alignment: .trailing, spacing: 3) {
                    Text("PAGE 02")
                        .font(.montserratExtraBold(10.5))
                        .foregroundStyle(.white.opacity(0.85))
                    Text("Golden Dawn")
                        .font(.montserratBold(17))
                        .foregroundStyle(.white)
                        .shadow(color: .black.opacity(0.35), radius: 4, y: 1)
                }
            }
            .padding(.horizontal, 18)
        }
        .frame(width: size.width, height: size.height)
        .clipped()
    }

    /// 预渲染两张高饱和度插画风预览图（走与真实 `IllustDetailView` 一致的 `Image(uiImage:)` 纹理管线）。
    private static let artworkPlateA: UIImage = renderArtworkPlate(
        colors: [
            UIColor(red: 0.16, green: 0.09, blue: 0.48, alpha: 1).cgColor,
            UIColor(red: 0.36, green: 0.25, blue: 0.92, alpha: 1).cgColor,
            UIColor(red: 0.12, green: 0.72, blue: 0.88, alpha: 1).cgColor,
        ],
        sunCenter: CGPoint(x: 0.76, y: 0.34),
        sunColor: UIColor(red: 0.98, green: 0.45, blue: 0.68, alpha: 0.92),
        hillColor1: UIColor(red: 0.13, green: 0.08, blue: 0.36, alpha: 0.85),
        hillColor2: UIColor(red: 0.09, green: 0.05, blue: 0.24, alpha: 0.95)
    )

    private static let artworkPlateB: UIImage = renderArtworkPlate(
        colors: [
            UIColor(red: 0.10, green: 0.11, blue: 0.26, alpha: 1).cgColor,
            UIColor(red: 0.78, green: 0.22, blue: 0.68, alpha: 1).cgColor,
            UIColor(red: 0.98, green: 0.64, blue: 0.18, alpha: 1).cgColor,
        ],
        sunCenter: CGPoint(x: 0.26, y: 0.36),
        sunColor: UIColor(red: 1.0, green: 0.90, blue: 0.56, alpha: 0.95),
        hillColor1: UIColor(red: 0.28, green: 0.10, blue: 0.34, alpha: 0.82),
        hillColor2: UIColor(red: 0.14, green: 0.06, blue: 0.20, alpha: 0.95)
    )

    private static func renderArtworkPlate(
        colors: [CGColor],
        sunCenter: CGPoint,
        sunColor: UIColor,
        hillColor1: UIColor,
        hillColor2: UIColor
    ) -> UIImage {
        let size = CGSize(width: 720, height: 260)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        format.opaque = true
        return UIGraphicsImageRenderer(size: size, format: format).image { ctx in
            let cg = ctx.cgContext
            let space = CGColorSpaceCreateDeviceRGB()
            if let grad = CGGradient(colorsSpace: space, colors: colors as CFArray, locations: [0, 0.52, 1]) {
                cg.drawLinearGradient(grad, start: .zero, end: CGPoint(x: size.width, y: size.height), options: [])
            }
            // Glowing sun / moon orb
            let center = CGPoint(x: size.width * sunCenter.x, y: size.height * sunCenter.y)
            if let glow = CGGradient(
                colorsSpace: space,
                colors: [sunColor.cgColor, sunColor.withAlphaComponent(0).cgColor] as CFArray,
                locations: [0, 1]
            ) {
                cg.drawRadialGradient(glow, startCenter: center, startRadius: 12, endCenter: center, endRadius: 135, options: [])
            }
            sunColor.setFill()
            cg.fillEllipse(in: CGRect(x: center.x - 34, y: center.y - 34, width: 68, height: 68))

            // Layered atmospheric mountain silhouettes
            let p1 = UIBezierPath()
            p1.move(to: CGPoint(x: 0, y: size.height))
            p1.addLine(to: CGPoint(x: 0, y: size.height * 0.68))
            p1.addQuadCurve(to: CGPoint(x: size.width * 0.42, y: size.height * 0.56), controlPoint: CGPoint(x: size.width * 0.20, y: size.height * 0.46))
            p1.addQuadCurve(to: CGPoint(x: size.width, y: size.height * 0.64), controlPoint: CGPoint(x: size.width * 0.72, y: size.height * 0.78))
            p1.addLine(to: CGPoint(x: size.width, y: size.height))
            p1.close()
            hillColor1.setFill()
            p1.fill()

            let p2 = UIBezierPath()
            p2.move(to: CGPoint(x: 0, y: size.height))
            p2.addLine(to: CGPoint(x: 0, y: size.height * 0.80))
            p2.addQuadCurve(to: CGPoint(x: size.width * 0.55, y: size.height * 0.72), controlPoint: CGPoint(x: size.width * 0.28, y: size.height * 0.64))
            p2.addQuadCurve(to: CGPoint(x: size.width, y: size.height * 0.78), controlPoint: CGPoint(x: size.width * 0.80, y: size.height * 0.86))
            p2.addLine(to: CGPoint(x: size.width, y: size.height))
            p2.close()
            hillColor2.setFill()
            p2.fill()

            // Crisp starlight sparkles
            UIColor.white.withAlphaComponent(0.75).setFill()
            for i in 0..<18 {
                let fx = CGFloat((i * 197 + 43) % 700)
                let fy = CGFloat((i * 89 + 19) % 130)
                let r: CGFloat = (i % 3 == 0) ? 2.4 : 1.5
                cg.fillEllipse(in: CGRect(x: fx, y: fy, width: r * 2, height: r * 2))
            }
        }
    }
}
