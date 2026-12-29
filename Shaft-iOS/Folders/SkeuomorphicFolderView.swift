import SwiftUI
import UIKit
import Observation

// MARK: - MiniSkeuomorphicFolderIcon (1:1 port of Android `MiniSkeuomorphicFolderIcon.kt`)

/// 轻量单 Canvas 拟物微缩文件夹图标（用于选择面板、筛选条与新建邀请条）。
struct MiniSkeuomorphicFolderIcon: View {
    let colorHex: String
    let material: FolderMaterial
    var hasItems: Bool = true

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        let isDark = colorScheme == .dark
        let baseARGB = FolderColorPresets.resolveARGB(hex: colorHex, isDark: isDark)
        let palette = FolderColorPalette.derive(baseColor: baseARGB, isDarkSurface: isDark)

        Canvas { ctx, size in
            let pad: CGFloat = 2
            let availW = max(8, size.width - pad * 2)
            let availH = max(8, size.height - pad * 2)
            let ratio = CGFloat(FolderGeometry.baseTotalHeight / FolderGeometry.baseWidth)
            let fw = min(availW, availH / ratio)
            let fh = fw * ratio
            let left = (size.width - fw) * 0.5
            let top = (size.height - fh) * 0.5

            let g = FolderGeometry.compute(left: Float(left), top: Float(top), width: Float(fw))
            let backPath = g.makeBackPath()
            ctx.fill(backPath, with: .color(FolderColorPalette.swiftColor(palette.insideTop)))

            if hasItems {
                let paperRect = CGRect(
                    x: CGFloat(g.left + g.bodyW * 0.14),
                    y: CGFloat(g.bodyTopY + g.bodyH * 0.08),
                    width: CGFloat(g.bodyW * 0.72),
                    height: CGFloat(g.bodyH * 0.76)
                )
                ctx.fill(Path(roundedRect: paperRect, cornerRadius: 3), with: .color(Color(hex: 0xFAFBFD)))
            }

            let frontRect = CGRect(
                x: CGFloat(g.left),
                y: CGFloat(g.frontTopY),
                width: CGFloat(g.bodyW),
                height: CGFloat(g.frontH)
            )
            let frontR = CGFloat(g.cornerR * 0.9)
            let frontPath = Path(roundedRect: frontRect, cornerRadius: frontR)

            let strokeColor: Color
            let highlightColor: Color
            switch material {
            case .solid:
                ctx.fill(
                    frontPath,
                    with: .linearGradient(
                        Gradient(colors: [
                            FolderColorPalette.swiftColor(palette.frontTop),
                            FolderColorPalette.swiftColor(palette.frontBottom),
                        ]),
                        startPoint: CGPoint(x: frontRect.minX, y: frontRect.minY),
                        endPoint: CGPoint(x: frontRect.maxX, y: frontRect.maxY)
                    )
                )
                strokeColor = FolderColorPalette.swiftColor(palette.solidBorderStroke)
                highlightColor = FolderColorPalette.swiftColor(palette.solidTopHighlight)

            case .glass:
                ctx.fill(
                    frontPath,
                    with: .linearGradient(
                        Gradient(colors: [
                            FolderColorPalette.swiftColor(palette.glassFillTop),
                            FolderColorPalette.swiftColor(palette.glassFillBottom),
                        ]),
                        startPoint: CGPoint(x: frontRect.minX, y: frontRect.minY),
                        endPoint: CGPoint(x: frontRect.maxX, y: frontRect.maxY)
                    )
                )
                strokeColor = FolderColorPalette.swiftColor(palette.glassRimStroke)
                highlightColor = Color.white.opacity(0.72)

            case .matte:
                ctx.fill(frontPath, with: .color(FolderColorPalette.swiftColor(palette.frontMatte)))
                strokeColor = Color.black.opacity(0.08)
                highlightColor = Color.white.opacity(0.16)
            }

            // 顶部高光棱线
            let inset: CGFloat = 4
            var line = Path()
            line.move(to: CGPoint(x: frontRect.minX + inset, y: frontRect.minY + 0.75))
            line.addLine(to: CGPoint(x: frontRect.maxX - inset, y: frontRect.minY + 0.75))
            ctx.stroke(line, with: .color(highlightColor), style: StrokeStyle(lineWidth: 1, lineCap: .round))
            ctx.stroke(frontPath, with: .color(strokeColor), lineWidth: 1)
        }
    }
}

// MARK: - CADisplayLink Spring Animator (0% idle CPU/GPU)

@MainActor
@Observable
final class FolderSpringAnimator {
    private(set) var flapAngle: Float = 0
    private(set) var pressScale: Float = 1
    private(set) var cardPoses: [FolderCardPose] = Array(repeating: FolderCardPose(), count: 5)

    @ObservationIgnored private let engine = FolderSpringEngine(bounce: 0.26, maxCards: 5)
    @ObservationIgnored private var currentGeometry = FolderGeometry.compute(left: 0, top: 0, width: 156)
    @ObservationIgnored private var currentState: FolderVisualState = .rest
    @ObservationIgnored private var activeCardCount: Int = 2
    @ObservationIgnored private var displayLink: CADisplayLink?
    @ObservationIgnored private var lastTimestamp: CFTimeInterval = 0
    @ObservationIgnored private var linkTarget: DisplayLinkProxy?

    private final class DisplayLinkProxy: NSObject {
        weak var owner: FolderSpringAnimator?
        @objc func tick(_ link: CADisplayLink) {
            MainActor.assumeIsolated {
                owner?.onFrame(timestamp: link.timestamp)
            }
        }
    }

    func configure(
        state: FolderVisualState,
        cardCount: Int,
        geometry: FolderGeometry,
        animate: Bool
    ) {
        let clampedCount = max(0, min(5, cardCount))
        let geometryChanged = abs(geometry.bodyW - currentGeometry.bodyW) > 0.5
        let sameTarget = (state == currentState && clampedCount == activeCardCount && !geometryChanged)
        currentGeometry = geometry
        currentState = state
        activeCardCount = clampedCount

        if sameTarget && animate { return }
        engine.setState(state, cardCount: clampedCount, geometry: geometry, animate: animate)
        syncSnapshot()
        if animate && !engine.isSettled() {
            startLoop()
        } else {
            stopLoop()
        }
    }

    func setPressed(_ pressed: Bool, animate: Bool) {
        engine.setPressed(pressed, animate: animate)
        syncSnapshot()
        if animate && !engine.isSettled() {
            startLoop()
        }
    }

    func stopLoop() {
        displayLink?.invalidate()
        displayLink = nil
        linkTarget = nil
        lastTimestamp = 0
    }

    private func startLoop() {
        guard displayLink == nil else { return }
        let proxy = DisplayLinkProxy()
        proxy.owner = self
        linkTarget = proxy
        let link = CADisplayLink(target: proxy, selector: #selector(DisplayLinkProxy.tick(_:)))
        link.add(to: .main, forMode: .common)
        displayLink = link
        lastTimestamp = 0
    }

    private func onFrame(timestamp: CFTimeInterval) {
        let dt: Float
        if lastTimestamp == 0 {
            dt = FolderSpringEngine.fixedStep
        } else {
            dt = Float(timestamp - lastTimestamp)
        }
        lastTimestamp = timestamp
        let keepGoing = engine.step(dtSeconds: dt, geometry: currentGeometry)
        syncSnapshot()
        if !keepGoing {
            stopLoop()
        }
    }

    private func syncSnapshot() {
        flapAngle = engine.flapAngle.value
        pressScale = engine.pressScale.value
        var poses: [FolderCardPose] = []
        poses.reserveCapacity(5)
        for i in 0..<5 {
            poses.append(engine.cards[i].pose)
        }
        cardPoses = poses
    }
}

// MARK: - SkeuomorphicFolderView (1:1 port of Android `SkeuomorphicFolderView.kt`)

/// 原生 SwiftUI 拟物化 3D 文件夹组件（致敬 React Bits `Folder`）。
///
/// 完整 4 层渲染与触控：
/// 1. 地面接触影（椭圆形径向柔和投影，随展开角延展）；
/// 2. 有机贝塞尔曲线标签背板 + 袋内暗影 + 对比度自适应数字徽标（翻开超过 -14° 渐隐）；
/// 3. 最多 5 张真实纸质/照片插片卡（空文件夹展示 2 张拟物文档纸片），展开后每张可直接点入；
/// 4. 3D 底部铰链前盖（Solid / Glass / Matte 三种材质 + `FlapLighting` 动态镜面高光与背光压暗）。
struct SkeuomorphicFolderView: View {
    static let maxSlots = 5
    private static let blankSheetCount = 2
    private static let folderWidthFraction: CGFloat = 0.84
    private static let topBreathFraction: CGFloat = 0.28
    private static let bottomShadowFraction: CGFloat = 0.08

    let colorHex: String
    let material: FolderMaterial
    let tabBadgeText: String
    let previews: [FolderItemPreview]
    let isOpen: Bool
    var width: CGFloat = 156
    var animateInitial: Bool = false

    var onOpenStateChanged: ((Bool) -> Void)? = nil
    var onPreviewCardClick: ((FolderItemPreview) -> Void)? = nil
    var onOpenFolderBodyClick: (() -> Void)? = nil
    var onLongPress: (() -> Void)? = nil

    @State private var animator = FolderSpringAnimator()
    @State private var isPressing = false
    @State private var hasAppeared = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var cappedPreviews: [FolderItemPreview] {
        Array(previews.prefix(Self.maxSlots))
    }

    private var showingBlankSheets: Bool { cappedPreviews.isEmpty }
    private var activeSlotCount: Int {
        showingBlankSheets ? Self.blankSheetCount : cappedPreviews.count
    }

    private var totalHeight: CGFloat {
        let folderW = width * Self.folderWidthFraction
        let scale = folderW / CGFloat(FolderGeometry.baseWidth)
        let folderTotalH = CGFloat(FolderGeometry.baseTotalHeight) * scale
        return folderTotalH * (1 + Self.topBreathFraction + Self.bottomShadowFraction)
    }

    private var geometry: FolderGeometry {
        let folderW = width * Self.folderWidthFraction
        let scale = folderW / CGFloat(FolderGeometry.baseWidth)
        let totalFolderH = CGFloat(FolderGeometry.baseTotalHeight) * scale
        let folderLeft = (width - folderW) * 0.5
        let folderTop = totalHeight - totalFolderH - totalFolderH * Self.bottomShadowFraction
        let estimatedTabH = CGFloat(FolderGeometry.baseTabHeight) * scale
        let fontSize = max(8.5, min(13, estimatedTabH * 0.56))
        let textWidth = CGFloat(tabBadgeText.count) * fontSize * 0.65
        return FolderGeometry.compute(
            left: Float(folderLeft),
            top: Float(folderTop),
            width: Float(folderW),
            preferredTabTextWidth: Float(textWidth)
        )
    }

    var body: some View {
        let isDark = colorScheme == .dark
        let baseARGB = FolderColorPresets.resolveARGB(hex: colorHex, isDark: isDark)
        let palette = FolderColorPalette.derive(baseColor: baseARGB, isDarkSurface: isDark)
        let g = geometry
        let angle = animator.flapAngle

        ZStack(alignment: .topLeading) {
            // Layer 1 & 2: Ground contact shadow + Organic Bezier backplate + pocket depth + tab badge
            backPlateCanvas(geometry: g, palette: palette, flapAngle: angle)
                .frame(width: width, height: totalHeight)
                .allowsHitTesting(false)

            // Layer 3: Up to 5 physical document/photo cards emerging from the pocket
            cardsLayer(geometry: g, palette: palette, isDark: isDark)

            // Layer 4: 3D Bottom-Hinged Front Flap (Solid / Glass / Matte + dynamic glint/dim)
            frontFlapLayer(geometry: g, palette: palette, flapAngle: angle, isDark: isDark)
                .allowsHitTesting(false)
        }
        .frame(width: width, height: totalHeight)
        .scaleEffect(CGFloat(animator.pressScale), anchor: .bottom)
        .contentShape(Rectangle())
        .onTapGesture {
            handleFolderTap()
        }
        .onLongPressGesture(minimumDuration: 0.45, maximumDistance: 16, pressing: { pressing in
            handlePressChange(pressing)
        }, perform: {
            if let onLongPress {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                isPressing = false
                animator.setPressed(false, animate: !reduceMotion)
                if !isOpen {
                    animator.configure(state: .rest, cardCount: activeSlotCount, geometry: g, animate: !reduceMotion)
                }
                onLongPress()
            }
        })
        .onAppear {
            animator.configure(
                state: isOpen ? .open : .rest,
                cardCount: activeSlotCount,
                geometry: g,
                animate: animateInitial && !reduceMotion
            )
            hasAppeared = true
        }
        .onDisappear {
            animator.stopLoop()
        }
        .onChange(of: isOpen) { _, nowOpen in
            animator.configure(
                state: nowOpen ? .open : .rest,
                cardCount: activeSlotCount,
                geometry: g,
                animate: hasAppeared && !reduceMotion
            )
        }
        .onChange(of: activeSlotCount) { _, newCount in
            animator.configure(
                state: isOpen ? .open : .rest,
                cardCount: newCount,
                geometry: g,
                animate: hasAppeared && !reduceMotion
            )
        }
    }

    // MARK: - Layer 1 & 2: Shadow + Backplate

    private func backPlateCanvas(
        geometry g: FolderGeometry,
        palette p: FolderColorPalette,
        flapAngle: Float
    ) -> some View {
        Canvas { ctx, _ in
            let openFactor = CGFloat(min(1, max(0, abs(flapAngle) / abs(FolderPoseMath.angleOpen))))

            // 1. 底部柔和接触影（展开时向两侧微扩散）
            let shadowCenter = CGPoint(x: CGFloat(g.centerX), y: CGFloat(g.bottomY + g.bodyH * 0.03))
            let shadowW = CGFloat(g.bodyW * 1.12) * (1 + 0.08 * openFactor)
            let shadowH = CGFloat(g.bodyW * 0.25) * (1 + 0.16 * openFactor)
            let shadowRect = CGRect(
                x: shadowCenter.x - shadowW * 0.5,
                y: shadowCenter.y - shadowH * 0.5,
                width: shadowW,
                height: shadowH
            )
            ctx.fill(
                Path(ellipseIn: shadowRect),
                with: .radialGradient(
                    Gradient(stops: [
                        .init(color: FolderColorPalette.swiftColor(p.contactShadowColor), location: 0.15),
                        .init(color: .clear, location: 1.0),
                    ]),
                    center: shadowCenter,
                    startRadius: 0,
                    endRadius: shadowW * 0.52
                )
            )

            // 2. 有机贝塞尔背板 + 袋内暗影
            let backPath = g.makeBackPath()
            ctx.fill(
                backPath,
                with: .linearGradient(
                    Gradient(colors: [
                        FolderColorPalette.swiftColor(p.insideTop),
                        FolderColorPalette.swiftColor(p.insideBottom),
                    ]),
                    startPoint: CGPoint(x: CGFloat(g.left), y: CGFloat(g.top)),
                    endPoint: CGPoint(x: CGFloat(g.left), y: CGFloat(g.bottomY))
                )
            )
            ctx.fill(
                backPath,
                with: .linearGradient(
                    Gradient(colors: [.clear, FolderColorPalette.swiftColor(p.pocketShadowColor)]),
                    startPoint: CGPoint(x: CGFloat(g.left), y: CGFloat(g.frontTopY - g.bodyH * 0.18)),
                    endPoint: CGPoint(x: CGFloat(g.left), y: CGFloat(g.bottomY))
                )
            )

            // 3. 标签顶耳上的计数徽标（展开越过 -14° 后平滑淡出）
            if !tabBadgeText.isEmpty {
                let labelFade = Double(max(0, min(1, 1 - (abs(flapAngle) - 14) / 22)))
                if labelFade > 0.02 {
                    let fontSize = CGFloat(max(8.5, min(13, g.tabH * 0.56)))
                    let resolvedText = ctx.resolve(
                        Text(tabBadgeText)
                            .font(.montserratBold(fontSize))
                            .foregroundStyle(FolderColorPalette.swiftColor(p.tabInkColor).opacity(labelFade))
                    )
                    let center = CGPoint(
                        x: CGFloat(g.tabX + g.tabW * 0.52),
                        y: CGFloat(g.top + g.tabH * 0.56)
                    )
                    ctx.draw(resolvedText, at: center, anchor: .center)
                }
            }
        }
    }

    // MARK: - Layer 3: Physical Cards Inside Pocket

    private func cardsLayer(
        geometry g: FolderGeometry,
        palette p: FolderColorPalette,
        isDark: Bool
    ) -> some View {
        let cardW = CGFloat(g.docW)
        let cardH = CGFloat(g.docH)
        let baseCenterX = CGFloat(g.centerX)
        let baseCenterY = CGFloat(g.bodyTopY + g.bodyH * 0.14) + cardH * 0.5
        let count = activeSlotCount

        return ZStack(alignment: .topLeading) {
            ForEach(0..<count, id: \.self) { index in
                let pose = index < animator.cardPoses.count ? animator.cardPoses[index] : FolderCardPose()
                let preview = showingBlankSheets ? nil : cappedPreviews[index]

                FolderCardSlotView(
                    preview: preview,
                    blankIndex: index,
                    palette: p,
                    isDark: isDark
                )
                .frame(width: cardW, height: cardH)
                .scaleEffect(CGFloat(pose.scale), anchor: UnitPoint(x: 0.5, y: 0.72))
                .rotationEffect(.degrees(Double(pose.rotationDeg)), anchor: UnitPoint(x: 0.5, y: 0.72))
                .position(
                    x: baseCenterX + CGFloat(pose.x),
                    y: baseCenterY + CGFloat(pose.y)
                )
                .allowsHitTesting(isOpen && preview != nil)
                .onTapGesture {
                    if isOpen, let preview {
                        UISelectionFeedbackGenerator().selectionChanged()
                        onPreviewCardClick?(preview)
                    }
                }
            }
        }
        .frame(width: width, height: totalHeight)
    }

    // MARK: - Layer 4: 3D Bottom-Hinged Front Flap

    private func frontFlapLayer(
        geometry g: FolderGeometry,
        palette p: FolderColorPalette,
        flapAngle: Float,
        isDark: Bool
    ) -> some View {
        let frontW = CGFloat(g.bodyW)
        let frontH = CGFloat(g.frontH)
        let frontR = CGFloat(g.cornerR * 0.92)
        let lighting = FolderPoseMath.computeFlapLighting(angleDeg: flapAngle)

        return ZStack {
            // 1. Base Material Fill (Solid / Glass / Matte)
            switch material {
            case .solid:
                RoundedRectangle(cornerRadius: frontR, style: .continuous)
                    .fill(
                        LinearGradient(
                            colors: [
                                FolderColorPalette.swiftColor(p.frontTop),
                                FolderColorPalette.swiftColor(p.frontBottom),
                            ],
                            startPoint: UnitPoint(x: 0.18, y: 0),
                            endPoint: UnitPoint(x: 0.90, y: 1)
                        )
                    )

            case .glass:
                ZStack {
                    // iOS 磨砂液态玻璃质感基底 + 主题染色半透渐变
                    RoundedRectangle(cornerRadius: frontR, style: .continuous)
                        .fill(.ultraThinMaterial)
                        .opacity(isDark ? 0.52 : 0.45)
                    RoundedRectangle(cornerRadius: frontR, style: .continuous)
                        .fill(
                            LinearGradient(
                                colors: [
                                    FolderColorPalette.swiftColor(p.glassFillTop),
                                    FolderColorPalette.swiftColor(p.glassFillBottom),
                                ],
                                startPoint: .topLeading,
                                endPoint: .bottomTrailing
                            )
                        )
                    // Glass 材质专属斜向镜面光带
                    Canvas { ctx, size in
                        var sheen = Path()
                        sheen.move(to: CGPoint(x: size.width * 0.08, y: 0))
                        sheen.addLine(to: CGPoint(x: size.width * 0.44, y: 0))
                        sheen.addLine(to: CGPoint(x: size.width * 0.16, y: size.height))
                        sheen.addLine(to: CGPoint(x: -size.width * 0.06, y: size.height))
                        sheen.closeSubpath()
                        ctx.fill(
                            sheen,
                            with: .linearGradient(
                                Gradient(stops: [
                                    .init(color: .white.opacity(0.34), location: 0),
                                    .init(color: .white.opacity(0.08), location: 0.55),
                                    .init(color: .clear, location: 1),
                                ]),
                                startPoint: .zero,
                                endPoint: CGPoint(x: size.width * 0.55, y: size.height)
                            )
                        )
                    }
                    .clipShape(RoundedRectangle(cornerRadius: frontR, style: .continuous))
                }

            case .matte:
                RoundedRectangle(cornerRadius: frontR, style: .continuous)
                    .fill(FolderColorPalette.swiftColor(p.frontMatte))
            }

            // 2. Dynamic angle lighting (glint specular / dim shadow)
            if lighting.glintAlpha > 0.004 {
                RoundedRectangle(cornerRadius: frontR, style: .continuous)
                    .fill(Color.white.opacity(Double(lighting.glintAlpha)))
            }
            if lighting.dimAlpha > 0.004 {
                RoundedRectangle(cornerRadius: frontR, style: .continuous)
                    .fill(Color.black.opacity(Double(lighting.dimAlpha)))
            }

            // 3. Top 1.25pt specular edge line
            VStack {
                let inset = CGFloat(g.cornerR * 0.9)
                Capsule()
                    .fill(topHighlightColor(palette: p))
                    .frame(height: material == .glass ? 1.5 : (material == .matte ? 1.0 : 1.25))
                    .padding(.horizontal, inset)
                    .padding(.top, 0.8)
                Spacer(minLength: 0)
            }

            // 4. Crisp outer hairline stroke
            RoundedRectangle(cornerRadius: frontR, style: .continuous)
                .strokeBorder(borderStrokeColor(palette: p, isDark: isDark), lineWidth: material == .glass ? 1.25 : 1.0)
        }
        .frame(width: frontW, height: frontH)
        .rotation3DEffect(
            .degrees(Double(flapAngle)),
            axis: (x: 1, y: 0, z: 0),
            anchor: .bottom,
            perspective: 1.0 / 5.0
        )
        .position(x: CGFloat(g.centerX), y: CGFloat(g.frontTopY) + frontH * 0.5)
    }

    private func topHighlightColor(palette p: FolderColorPalette) -> Color {
        switch material {
        case .solid: return FolderColorPalette.swiftColor(p.solidTopHighlight)
        case .glass: return Color.white.opacity(0.72)
        case .matte: return Color.white.opacity(0.14)
        }
    }

    private func borderStrokeColor(palette p: FolderColorPalette, isDark: Bool) -> Color {
        switch material {
        case .solid: return FolderColorPalette.swiftColor(p.solidBorderStroke)
        case .glass: return FolderColorPalette.swiftColor(p.glassRimStroke)
        case .matte: return (isDark ? Color.white : Color.black).opacity(0.08)
        }
    }

    // MARK: - Gesture Choreography

    private func handlePressChange(_ pressing: Bool) {
        guard isPressing != pressing else { return }
        isPressing = pressing
        animator.setPressed(pressing, animate: !reduceMotion)
        if pressing {
            if !isOpen {
                UIImpactFeedbackGenerator(style: .light).impactOccurred(intensity: 0.45)
                animator.configure(state: .peek, cardCount: activeSlotCount, geometry: geometry, animate: !reduceMotion)
            }
        } else if !isOpen {
            animator.configure(state: .rest, cardCount: activeSlotCount, geometry: geometry, animate: !reduceMotion)
        }
    }

    private func handleFolderTap() {
        isPressing = false
        animator.setPressed(false, animate: !reduceMotion)
        if !isOpen {
            UIImpactFeedbackGenerator(style: .medium).impactOccurred(intensity: 0.7)
            if let onOpenStateChanged {
                onOpenStateChanged(true)
            } else {
                animator.configure(state: .open, cardCount: activeSlotCount, geometry: geometry, animate: !reduceMotion)
            }
        } else if let onOpenFolderBodyClick {
            UISelectionFeedbackGenerator().selectionChanged()
            onOpenFolderBodyClick()
        } else if let onOpenStateChanged {
            UIImpactFeedbackGenerator(style: .soft).impactOccurred(intensity: 0.5)
            onOpenStateChanged(false)
        } else {
            animator.configure(state: .rest, cardCount: activeSlotCount, geometry: geometry, animate: !reduceMotion)
        }
    }
}

// MARK: - Single Card Slot Inside Pocket

private struct FolderCardSlotView: View {
    let preview: FolderItemPreview?
    let blankIndex: Int
    let palette: FolderColorPalette
    let isDark: Bool

    var body: some View {
        if let preview {
            populatedCard(preview)
        } else {
            blankSheetCard
        }
    }

    private var blankSheetCard: some View {
        let paperColor: Color = {
            if isDark {
                return blankIndex == 0 ? Color(hex: 0xEDEFF7) : Color(hex: 0xE2E6F2)
            } else {
                return blankIndex == 0 ? Color.white : Color(hex: 0xF4F6FB)
            }
        }()
        return ZStack(alignment: .topLeading) {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(paperColor)
            VStack(alignment: .leading, spacing: 5) {
                ForEach([0.58, 0.85, 0.70], id: \.self) { frac in
                    Capsule()
                        .fill(Color(hex: 0x64748B).opacity(0.14))
                        .frame(width: 44 * frac, height: 3)
                }
            }
            .padding(.horizontal, 8)
            .padding(.top, 10)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(isDark ? Color.white.opacity(0.20) : Color.black.opacity(0.12), lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.14), radius: 3, y: 1.5)
    }

    private func populatedCard(_ item: FolderItemPreview) -> some View {
        let frameFill = isDark ? Color(hex: 0x1F2330) : Color(hex: 0xFAFBFD)
        let frameStroke = isDark ? Color.white.opacity(0.22) : Color.black.opacity(0.13)
        let imgURL = URL(string: item.displayImageUrl)
        let label = item.title.isEmpty ? item.targetId : item.title
        let displayTitle = (item.itemType == .bookmarkTag && !label.hasPrefix("#")) ? "#\(label)" : label

        return ZStack {
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .fill(frameFill)

            ZStack {
                if let imgURL {
                    PixivAsyncImage(url: imgURL, showsProgress: false)
                } else {
                    LinearGradient(
                        colors: [
                            FolderColorPalette.swiftColor(palette.frontTop),
                            FolderColorPalette.swiftColor(palette.insideBottom),
                        ],
                        startPoint: .topLeading,
                        endPoint: .bottomTrailing
                    )
                    Text(fallbackGlyph(for: item))
                        .font(.montserratExtraBold(18))
                        .foregroundStyle(FolderColorPalette.swiftColor(palette.tabInkColor))
                }

                // Bottom readable gradient scrim
                LinearGradient(
                    colors: [.clear, Color(hex: 0x090B12).opacity(0.72)],
                    startPoint: .top,
                    endPoint: .bottom
                )

                // Top-leading micro type badge (LIST / #TAG)
                if item.itemType != .artist {
                    VStack {
                        HStack {
                            Text(item.itemType == .artlist ? "LIST" : "#TAG")
                                .font(.montserratBold(7.5))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 4)
                                .padding(.vertical, 1)
                                .background(Color(hex: 0x12151E).opacity(0.60), in: Capsule())
                                .padding(.top, 4)
                                .padding(.leading, 4)
                            Spacer(minLength: 0)
                        }
                        Spacer(minLength: 0)
                    }
                }

                // Bottom 1-line title
                if !displayTitle.isEmpty {
                    VStack {
                        Spacer(minLength: 0)
                        Text(displayTitle)
                            .font(.montserratSemiBold(8.5))
                            .foregroundStyle(.white)
                            .lineLimit(1)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 4)
                            .padding(.bottom, 3)
                    }
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 6.5, style: .continuous))
            .padding(2)
        }
        .overlay(
            RoundedRectangle(cornerRadius: 8, style: .continuous)
                .strokeBorder(frameStroke, lineWidth: 1)
        )
        .shadow(color: .black.opacity(0.18), radius: 3, y: 1.5)
    }

    private func fallbackGlyph(for item: FolderItemPreview) -> String {
        switch item.itemType {
        case .bookmarkTag: return "#"
        case .artlist: return "✦"
        case .artist:
            let ch = item.title.trimmingCharacters(in: .whitespacesAndNewlines).first
            return ch.map(String.init) ?? "@"
        }
    }
}
