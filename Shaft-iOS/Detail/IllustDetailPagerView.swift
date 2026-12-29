import SwiftUI
import UIKit

/// 带相邻作品上下文的一级详情翻页路由（对应 Android `VActivity` + `IllustDetailPageTransformer`）。
///
/// `Equatable` / `Hashable` 采用 O(1) 摘要比较，避免瀑布流与数千条本地收藏库滚动 diff 时反复拷贝 `[Int64]`。
struct IllustDetailPagerRoute: Hashable, Sendable {
    let illusts: [Illust]
    let initialIndex: Int

    private var targetId: Int64 {
        illusts.indices.contains(initialIndex) ? illusts[initialIndex].id : 0
    }

    static func == (lhs: Self, rhs: Self) -> Bool {
        lhs.initialIndex == rhs.initialIndex
            && lhs.illusts.count == rhs.illusts.count
            && lhs.targetId == rhs.targetId
            && lhs.illusts.first?.id == rhs.illusts.first?.id
            && lhs.illusts.last?.id == rhs.illusts.last?.id
    }

    func hash(into hasher: inout Hasher) {
        hasher.combine(initialIndex)
        hasher.combine(illusts.count)
        hasher.combine(targetId)
        hasher.combine(illusts.first?.id ?? 0)
        hasher.combine(illusts.last?.id ?? 0)
    }
}

/// 一级详情页多风格 Metal Shader 左右翻页容器（1:1 对应 Android `VActivity` + `IllustDetailPageTransformer`）。
///
/// - **静止态零离屏、零 `.layerEffect` / `.compositingGroup()`**：直接渲染原生 `IllustDetailView`，
///   完整保留 UIKit `ScrollView`、`Menu` 与 iOS 26 Liquid Glass 控件（避免 `.layerEffect` 导致
///   平台视图空白或出现黄色禁用符号）；
/// - **Metal 翻页态使用纯 SwiftUI 位图快照层叠加**：拖拽开始时截取当前页真实画面作为离场纹理，
///   相邻页使用已缓存大图构建纯 SwiftUI 预览纹理喂给 `.detailTransitionShader(...)`，底层活页面保持挂载不丢 `@State`；
/// - `NONE` 模式使用原生水平平移；系统「减少动态效果」自动切换为原位 smoothstep 交叉融解；
/// - 通过原生 `UIPanGestureRecognizer`（`UIGestureRecognizerRepresentable`）在 `gestureRecognizerShouldBegin`
///   阶段决定是否接管手势：左边缘右滑、首张右滑、竖向滚动、横向子滚动条均在识别前直接返回 `false`，
///   并且显式要求 `interactivePopGestureRecognizer` 失败后再触发，彻底避免拦截 iOS 系统左边缘返回手势。
struct IllustDetailPagerView: View {
    let illusts: [Illust]
    let initialIndex: Int
    let onOpenAuthor: ((Int64) -> Void)?
    let onCurrentIllustChange: ((Illust, Int) -> Void)?

    /// Leading-edge width yielded to iOS system swipe-back so edge-back drags
    /// never flip to an adjacent artwork (even with thick phone cases).
    static let leadingEdgeYieldWidth: CGFloat = 44

    @State private var currentIndex: Int
    @State private var currentIllustId: Int64?
    @State private var dragOffset: CGFloat = 0
    @State private var activeDirection: Int = 0 // +1 = swiping to next (index+1), -1 = swiping to prev (index-1)
    @State private var isSettling = false
    @State private var viewportSize: CGSize = .zero
    @State private var startDate = Date()
    @State private var settings = AppSettingsStore.shared
    @State private var outgoingSnapshot: UIImage?
    @State private var outgoingSnapshotSize: CGSize = .zero

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.layoutDirection) private var layoutDirection

    init(
        illusts: [Illust],
        initialIndex: Int,
        onOpenAuthor: ((Int64) -> Void)? = nil,
        onCurrentIllustChange: ((Illust, Int) -> Void)? = nil
    ) {
        self.illusts = illusts
        let clamped = max(0, min(max(0, illusts.count - 1), initialIndex))
        self.initialIndex = clamped
        self.onOpenAuthor = onOpenAuthor
        self.onCurrentIllustChange = onCurrentIllustChange
        _currentIndex = State(initialValue: clamped)
        _currentIllustId = State(initialValue: illusts.indices.contains(clamped) ? illusts[clamped].id : nil)
    }

    private var style: IllustDetailTransitionStyle {
        IllustDetailTransitionStyle.fromId(settings.detailPageTransformerType)
    }

    private var resolvedCurrentIndex: Int {
        guard !illusts.isEmpty else { return 0 }
        if let id = currentIllustId,
           illusts.indices.contains(currentIndex),
           illusts[currentIndex].id == id {
            return currentIndex
        }
        if let id = currentIllustId, let found = illusts.firstIndex(where: { $0.id == id }) {
            return found
        }
        return max(0, min(illusts.count - 1, currentIndex))
    }

    private struct LivePageSlot: Identifiable {
        let index: Int
        let illust: Illust
        let xOffset: CGFloat
        let opacity: Double
        let zIndex: Double
        let interactive: Bool
        var id: Int64 { illust.id }
    }

    var body: some View {
        if illusts.isEmpty {
            Color.clear
        } else {
            let activeIndex = resolvedCurrentIndex
            let width = max(viewportSize.width, 1)
            let pair = activeTransitionPair(activeIndex: activeIndex, width: width)
            let usesShaderOverlay = pair != nil && style.usesShader && !reduceMotion && outgoingSnapshot != nil
            let liveSlots = buildLivePageSlots(
                activeIndex: activeIndex,
                pair: pair,
                width: width,
                usesShaderOverlay: usesShaderOverlay
            )
            let isDark = colorScheme == .dark
            let transitioning = pair != nil

            ZStack {
                // Live `IllustDetailView` instances NEVER receive `.layerEffect` or
                // `.compositingGroup()`, so UIKit `ScrollView` / `Menu` / Liquid Glass
                // always render natively at full sharpness.
                ForEach(liveSlots) { slot in
                    IllustDetailView(illust: slot.illust, onOpenAuthor: onOpenAuthor)
                        .offset(x: slot.xOffset)
                        .opacity(slot.opacity)
                        .zIndex(slot.zIndex)
                        .allowsHitTesting(slot.interactive)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Theme.v3Bg.ignoresSafeArea())
            .overlay {
                if usesShaderOverlay, let pair, let snapshot = outgoingSnapshot {
                    metalTransitionOverlay(
                        pair: pair,
                        activeIndex: activeIndex,
                        outgoingSnapshot: snapshot,
                        isDark: isDark
                    )
                    .ignoresSafeArea()
                    .allowsHitTesting(false)
                }
            }
            .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
                if newSize != viewportSize { viewportSize = newSize }
            }
            .gesture(
                HorizontalPagingPanGesture(
                    isEnabled: illusts.count > 1 && !isSettling && viewportSize.width >= 2,
                    canGoPrevious: activeIndex > 0,
                    canGoNext: activeIndex < illusts.count - 1,
                    isRTL: layoutDirection == .rightToLeft,
                    edgeYieldWidth: Self.leadingEdgeYieldWidth,
                    onBegan: { direction, dx, snapshot, snapshotSize in
                        guard !isSettling, width >= 2 else { return }
                        if style.usesShader && !reduceMotion {
                            outgoingSnapshot = snapshot
                            outgoingSnapshotSize = snapshotSize
                        } else {
                            outgoingSnapshot = nil
                            outgoingSnapshotSize = .zero
                        }
                        activeDirection = direction
                        updateDragOffset(dx: dx, width: width)
                    },
                    onChanged: { dx in
                        guard !isSettling, activeDirection != 0, width >= 2 else { return }
                        updateDragOffset(dx: dx, width: width)
                    },
                    onEnded: { dx, predictedDx in
                        guard !isSettling, activeDirection != 0 else { return }
                        updateDragOffset(dx: dx, width: width)
                        finishDrag(activeIndex: activeIndex, width: width, predictedTranslation: predictedDx)
                    },
                    onCancelled: {
                        cancelDrag()
                    }
                )
            )
            .onChange(of: illusts.map(\.id)) { _, _ in
                reconcileCurrentIndex()
            }
            .onDisappear {
                if !isSettling && activeDirection != 0 {
                    dragOffset = 0
                    activeDirection = 0
                    outgoingSnapshot = nil
                    outgoingSnapshotSize = .zero
                }
            }
            .accessibilityElement(children: transitioning ? .ignore : .contain)
        }
    }

    @ViewBuilder
    private func metalTransitionOverlay(
        pair: TransitionPair,
        activeIndex: Int,
        outgoingSnapshot: UIImage,
        isDark: Bool
    ) -> some View {
        let stageSize = outgoingSnapshotSize.width >= 2 && outgoingSnapshotSize.height >= 2
            ? outgoingSnapshotSize
            : viewportSize
        let elapsed = Float(Date().timeIntervalSince(startDate))
        let phase = DetailTransitionMath.computePhase(pairIndex: pair.leftIndex, elapsedSeconds: elapsed)
        let roles = DetailTransitionMath.layerRoles(style: style)

        ZStack {
            shaderStagePage(
                index: pair.leftIndex,
                activeIndex: activeIndex,
                outgoingSnapshot: outgoingSnapshot,
                stageSize: stageSize
            )
            .detailTransitionShader(
                style: style,
                size: stageSize,
                progress: pair.progress,
                role: roles.leftRole,
                phase: phase,
                isDark: isDark,
                reduceMotion: false
            )
            .zIndex(roles.leftOnTop ? 2 : 1)

            shaderStagePage(
                index: pair.rightIndex,
                activeIndex: activeIndex,
                outgoingSnapshot: outgoingSnapshot,
                stageSize: stageSize
            )
            .detailTransitionShader(
                style: style,
                size: stageSize,
                progress: pair.progress,
                role: roles.rightRole,
                phase: phase,
                isDark: isDark,
                reduceMotion: false
            )
            .zIndex(roles.leftOnTop ? 1 : 2)
        }
        .frame(width: stageSize.width, height: stageSize.height)
        .clipped()
    }

    @ViewBuilder
    private func shaderStagePage(
        index: Int,
        activeIndex: Int,
        outgoingSnapshot: UIImage,
        stageSize: CGSize
    ) -> some View {
        if index == activeIndex {
            Image(uiImage: outgoingSnapshot)
                .resizable()
                .frame(width: stageSize.width, height: stageSize.height)
        } else {
            DetailTransitionIncomingPreview(illust: illusts[index], size: stageSize)
        }
    }

    private func reconcileCurrentIndex() {
        guard !illusts.isEmpty else { return }
        let next = resolvedCurrentIndex
        if currentIndex != next { currentIndex = next }
        let nextId = illusts[next].id
        if currentIllustId != nextId {
            currentIllustId = nextId
            onCurrentIllustChange?(illusts[next], next)
        }
    }

    private func updateDragOffset(dx: CGFloat, width: CGFloat) {
        if activeDirection > 0 {
            dragOffset = min(0, max(-width, dx))
        } else if activeDirection < 0 {
            dragOffset = max(0, min(width, dx))
        }
    }

    private struct TransitionPair {
        let leftIndex: Int
        let rightIndex: Int
        /// 0 = left fully shown, 1 = right fully shown (matches Android progress contract 1:1)
        let progress: Float
    }

    private func activeTransitionPair(activeIndex: Int, width: CGFloat) -> TransitionPair? {
        guard activeDirection != 0, width >= 2 else { return nil }
        if activeDirection > 0, activeIndex + 1 < illusts.count {
            let p = Float(max(0, min(1, -dragOffset / width)))
            guard DetailTransitionMath.isTransitionActive(progress: p, width: Float(width)) || isSettling else { return nil }
            return TransitionPair(leftIndex: activeIndex, rightIndex: activeIndex + 1, progress: p)
        } else if activeDirection < 0, activeIndex - 1 >= 0 {
            let p = Float(max(0, min(1, 1.0 - dragOffset / width)))
            guard DetailTransitionMath.isTransitionActive(progress: p, width: Float(width)) || isSettling else { return nil }
            return TransitionPair(leftIndex: activeIndex - 1, rightIndex: activeIndex, progress: p)
        }
        return nil
    }

    private func buildLivePageSlots(
        activeIndex: Int,
        pair: TransitionPair?,
        width: CGFloat,
        usesShaderOverlay: Bool
    ) -> [LivePageSlot] {
        guard let pair else {
            return [
                LivePageSlot(
                    index: activeIndex,
                    illust: illusts[activeIndex],
                    xOffset: 0,
                    opacity: 1,
                    zIndex: 1,
                    interactive: true
                ),
            ]
        }

        if usesShaderOverlay {
            // Keep outgoing mounted untouched (preserves scroll/state on cancel)
            // and pre-mount incoming underneath so it's live the instant settle finishes.
            let incomingIndex = pair.leftIndex == activeIndex ? pair.rightIndex : pair.leftIndex
            return [
                LivePageSlot(
                    index: incomingIndex,
                    illust: illusts[incomingIndex],
                    xOffset: 0,
                    opacity: 1,
                    zIndex: 1,
                    interactive: false
                ),
                LivePageSlot(
                    index: activeIndex,
                    illust: illusts[activeIndex],
                    xOffset: 0,
                    opacity: 1,
                    zIndex: 2,
                    interactive: false
                ),
            ]
        }

        if reduceMotion {
            let alphas = DetailTransitionMath.reducedMotionAlphas(style: style, progress: pair.progress)
            let roles = DetailTransitionMath.layerRoles(style: style)
            return [
                LivePageSlot(
                    index: pair.leftIndex,
                    illust: illusts[pair.leftIndex],
                    xOffset: 0,
                    opacity: alphas.left,
                    zIndex: roles.leftOnTop ? 2 : 1,
                    interactive: false
                ),
                LivePageSlot(
                    index: pair.rightIndex,
                    illust: illusts[pair.rightIndex],
                    xOffset: 0,
                    opacity: alphas.right,
                    zIndex: roles.leftOnTop ? 1 : 2,
                    interactive: false
                ),
            ]
        }

        // Native slide (`style == .none`, or fallback if snapshot wasn't captured).
        return [
            LivePageSlot(
                index: pair.leftIndex,
                illust: illusts[pair.leftIndex],
                xOffset: -CGFloat(pair.progress) * width,
                opacity: 1,
                zIndex: 1,
                interactive: false
            ),
            LivePageSlot(
                index: pair.rightIndex,
                illust: illusts[pair.rightIndex],
                xOffset: (1 - CGFloat(pair.progress)) * width,
                opacity: 1,
                zIndex: 2,
                interactive: false
            ),
        ]
    }

    private func cancelDrag() {
        guard activeDirection != 0, !isSettling else { return }
        isSettling = true
        withAnimation(.interpolatingSpring(stiffness: 260, damping: 28)) {
            dragOffset = 0
        } completion: {
            dragOffset = 0
            activeDirection = 0
            outgoingSnapshot = nil
            outgoingSnapshotSize = .zero
            isSettling = false
        }
    }

    private func finishDrag(activeIndex: Int, width: CGFloat, predictedTranslation: CGFloat) {
        guard activeDirection != 0, !isSettling else { return }
        let direction = activeDirection
        let threshold = width * 0.28
        let shouldCommit: Bool = direction > 0
            ? (-dragOffset > threshold || -predictedTranslation > width * 0.45)
            : (dragOffset > threshold || predictedTranslation > width * 0.45)

        isSettling = true
        let targetOffset: CGFloat = shouldCommit ? (direction > 0 ? -width : width) : 0
        withAnimation(.interpolatingSpring(stiffness: 260, damping: 28)) {
            dragOffset = targetOffset
        } completion: {
            if shouldCommit {
                let next = activeIndex + direction
                if illusts.indices.contains(next) {
                    currentIndex = next
                    currentIllustId = illusts[next].id
                    onCurrentIllustChange?(illusts[next], next)
                }
            }
            dragOffset = 0
            activeDirection = 0
            outgoingSnapshot = nil
            outgoingSnapshotSize = .zero
            isSettling = false
        }
    }
}

/// Pure SwiftUI preview of an incoming artwork rendered exclusively inside the
/// Metal `.layerEffect` transition overlay (no UIKit `ScrollView` / `Menu`),
/// hydrated synchronously from `PixivImageCache` so frame 0 has real artwork pixels.
private struct DetailTransitionIncomingPreview: View {
    let illust: Illust
    let size: CGSize

    private var cachedImage: UIImage? {
        let candidates = [
            illust.imageUrls?.large,
            illust.imageUrls?.medium,
            illust.imageUrls?.squareMedium,
        ].compactMap { $0.flatMap(URL.init(string:)) }
        for url in candidates {
            if let img = PixivImageCache.shared.image(for: url) {
                return img
            }
        }
        return nil
    }

    private var heroHeight: CGFloat {
        let aspect = max(CGFloat(illust.imageAspectRatio), 0.1)
        return min(size.height * 0.78, size.width / aspect)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            ZStack {
                Rectangle().fill(Color(.secondarySystemBackground))
                if let image = cachedImage {
                    Image(uiImage: image)
                        .resizable()
                        .scaledToFill()
                }
            }
            .frame(width: size.width, height: heroHeight)
            .clipped()

            VStack(alignment: .leading, spacing: 6) {
                if let title = illust.title, !title.isEmpty {
                    Text(title)
                        .font(.system(size: 18, weight: .bold))
                        .foregroundStyle(Theme.v3Text1)
                        .lineLimit(2)
                }
                if let author = illust.user?.name, !author.isEmpty {
                    Text(author)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(Theme.v3Text2)
                        .lineLimit(1)
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)

            Spacer(minLength: 0)
        }
        .frame(width: size.width, height: size.height, alignment: .top)
        .background(Theme.v3Bg)
    }
}

/// Native UIKit pan recognizer bridged into SwiftUI so paging decides eligibility
/// in `gestureRecognizerShouldBegin(_:)` *before* claiming any touch.
///
/// Unlike SwiftUI `DragGesture` (which begins unconditionally and cancels
/// `UINavigationController.interactivePopGestureRecognizer` before `onChanged`
/// can ignore edge drags), this recognizer:
/// - rejects leading-edge swipe-back drags, vertical drags, boundary drags, and
///   drags inside nested horizontal scroll rails before recognizing;
/// - explicitly requires `interactivePopGestureRecognizer` to fail first;
/// - cleanly distinguishes `.ended` vs `.cancelled` so interrupted drags snap back.
private struct HorizontalPagingPanGesture: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let canGoPrevious: Bool
    let canGoNext: Bool
    let isRTL: Bool
    let edgeYieldWidth: CGFloat
    let onBegan: (Int, CGFloat, UIImage?, CGSize) -> Void
    let onChanged: (CGFloat) -> Void
    let onEnded: (CGFloat, CGFloat) -> Void
    let onCancelled: () -> Void

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator {
        Coordinator()
    }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        updateCoordinator(context.coordinator)
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ recognizer: UIPanGestureRecognizer, context: Context) {
        updateCoordinator(context.coordinator)
        recognizer.isEnabled = isEnabled
    }

    func handleUIGestureRecognizerAction(_ recognizer: UIPanGestureRecognizer, context: Context) {
        guard let view = recognizer.view else { return }
        let dx = recognizer.translation(in: view).x
        switch recognizer.state {
        case .began:
            let vx = recognizer.velocity(in: view).x
            let effective = dx != 0 ? dx : vx
            let direction = effective < 0 ? 1 : -1
            let targetView = context.coordinator.enclosingViewController(for: view)?.view ?? view
            let snapshot = Self.captureSnapshot(of: targetView)
            onBegan(direction, dx, snapshot, targetView.bounds.size)
        case .changed:
            onChanged(dx)
        case .ended:
            let vx = recognizer.velocity(in: view).x
            let predicted = dx + vx * 0.18
            onEnded(dx, predicted)
        case .cancelled, .failed:
            onCancelled()
        default:
            break
        }
    }

    private static func captureSnapshot(of view: UIView) -> UIImage? {
        let bounds = view.bounds
        guard bounds.width >= 2, bounds.height >= 2 else { return nil }
        let format = UIGraphicsImageRendererFormat()
        format.scale = view.window?.screen.scale ?? UIScreen.main.scale
        format.opaque = true
        let renderer = UIGraphicsImageRenderer(bounds: bounds, format: format)
        return renderer.image { _ in
            view.drawHierarchy(in: bounds, afterScreenUpdates: false)
        }
    }

    private func updateCoordinator(_ coordinator: Coordinator) {
        coordinator.canGoPrevious = canGoPrevious
        coordinator.canGoNext = canGoNext
        coordinator.isRTL = isRTL
        coordinator.edgeYieldWidth = edgeYieldWidth
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var canGoPrevious = false
        var canGoNext = false
        var isRTL = false
        var edgeYieldWidth: CGFloat = 44

        func gestureRecognizerShouldBegin(_ gestureRecognizer: UIGestureRecognizer) -> Bool {
            guard let pan = gestureRecognizer as? UIPanGestureRecognizer,
                  let view = pan.view,
                  view.bounds.width >= 2
            else { return false }

            let velocity = pan.velocity(in: view)
            let translation = pan.translation(in: view)
            let vx = velocity.x != 0 ? velocity.x : translation.x
            let vy = velocity.y != 0 ? velocity.y : translation.y

            // Require clear horizontal dominance so vertical scrolling starts without friction.
            guard abs(vx) > abs(vy) * 1.35, vx != 0 else { return false }

            // Reconstruct the touch-down point (before pan touch-slop displacement).
            let current = pan.location(in: view)
            let start = CGPoint(x: current.x - translation.x, y: current.y - translation.y)

            // Yield leading-edge back swipes completely to iOS interactive pop.
            let distanceFromLeadingEdge = isRTL ? (view.bounds.width - start.x) : start.x
            let isSwipingBackTowardTrailing = isRTL ? (vx < 0) : (vx > 0)
            if isSwipingBackTowardTrailing && distanceFromLeadingEdge < edgeYieldWidth {
                return false
            }

            // Reject boundary drags so iOS pop / bounce behaves naturally at endpoints.
            if vx > 0 && !canGoPrevious { return false }
            if vx < 0 && !canGoNext { return false }

            // Yield to nested horizontally scrollable rails (e.g. author's other works strip).
            if isInsideHorizontalScrollView(at: start, in: view) {
                return false
            }
            return true
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldRequireFailureOf otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            if let nav = enclosingNavigationController(for: gestureRecognizer.view),
               otherGestureRecognizer === nav.interactivePopGestureRecognizer {
                return true
            }
            return false
        }

        func gestureRecognizer(
            _ gestureRecognizer: UIGestureRecognizer,
            shouldBeRequiredToFailBy otherGestureRecognizer: UIGestureRecognizer
        ) -> Bool {
            // Suppress diagonal vertical scroll jitter once horizontal paging wins,
            // while letting vertical scrolling proceed immediately when we reject
            // vertical drags in `gestureRecognizerShouldBegin`.
            guard let scrollView = otherGestureRecognizer.view as? UIScrollView,
                  otherGestureRecognizer === scrollView.panGestureRecognizer
            else { return false }
            return scrollView.contentSize.width <= scrollView.bounds.width + 1
        }

        private func isInsideHorizontalScrollView(at point: CGPoint, in rootView: UIView) -> Bool {
            var current = rootView.hitTest(point, with: nil)
            while let view = current, view !== rootView {
                if let scrollView = view as? UIScrollView,
                   scrollView.isScrollEnabled,
                   scrollView.contentSize.width > scrollView.bounds.width + 1 {
                    return true
                }
                current = view.superview
            }
            return false
        }

        func enclosingViewController(for view: UIView?) -> UIViewController? {
            var responder: UIResponder? = view
            while let current = responder {
                if let vc = current as? UIViewController { return vc }
                responder = current.next
            }
            return nil
        }

        private func enclosingNavigationController(for view: UIView?) -> UINavigationController? {
            var responder: UIResponder? = view
            while let current = responder {
                if let nav = current as? UINavigationController { return nav }
                responder = current.next
            }
            return nil
        }
    }
}
