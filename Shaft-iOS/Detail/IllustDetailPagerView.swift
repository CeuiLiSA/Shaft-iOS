import SwiftUI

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
/// - 使用单一 `ForEach` 槽位与 `.layerEffect(..., isEnabled:)`，保证静止 ↔ 拖拽 ↔ 结算全程
///   **不销毁/重建** `IllustDetailView` 与其 `@State` / 滚动位置，且静止态零 Metal 着色开销；
/// - 使用 `.onGeometryChange` 监听视口尺寸，不包裹 `GeometryReader`，完整保留状态栏与底栏沉浸安全区；
/// - 通过 `@GestureState` 监听系统手势中断，避免手势被取消后页面卡死在过渡态；
/// - `NONE` 模式使用原生水平平移；系统「减少动态效果」自动切换为原位 smoothstep 交叉融解；
/// - 首张向右轻滑自动放行给系统返回手势，不与 iOS 边缘右滑返回冲突。
struct IllustDetailPagerView: View {
    let illusts: [Illust]
    let initialIndex: Int

    @State private var currentIndex: Int
    @State private var dragOffset: CGFloat = 0
    @State private var activeDirection: Int = 0 // +1 = swiping to next (index+1), -1 = swiping to prev (index-1)
    @State private var isSettling = false
    @State private var viewportSize: CGSize = .zero
    @State private var startDate = Date()
    @State private var settings = AppSettingsStore.shared
    @GestureState private var isDraggingGesture = false

    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    init(illusts: [Illust], initialIndex: Int) {
        self.illusts = illusts
        let clamped = max(0, min(max(0, illusts.count - 1), initialIndex))
        self.initialIndex = clamped
        _currentIndex = State(initialValue: clamped)
    }

    private var style: IllustDetailTransitionStyle {
        IllustDetailTransitionStyle.fromId(settings.detailPageTransformerType)
    }

    private struct PageSlot: Identifiable {
        let index: Int
        let progress: Float
        let role: Float
        let phase: Float
        let zIndex: Double
        let xOffset: CGFloat
        let interactive: Bool
        var id: Int { index }
    }

    var body: some View {
        if illusts.isEmpty {
            Color.clear
        } else if illusts.count == 1 {
            IllustDetailView(illust: illusts[0])
        } else {
            let width = max(viewportSize.width, 1)
            let slots = buildPageSlots(width: width)
            let isDark = colorScheme == .dark
            let transitioning = slots.count > 1

            ZStack {
                ForEach(slots) { slot in
                    IllustDetailView(illust: illusts[slot.index])
                        .offset(x: slot.xOffset)
                        .detailTransitionShader(
                            style: style,
                            size: viewportSize,
                            progress: slot.progress,
                            role: slot.role,
                            phase: slot.phase,
                            isDark: isDark,
                            reduceMotion: reduceMotion
                        )
                        .zIndex(slot.zIndex)
                        .allowsHitTesting(slot.interactive)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .clipped()
            .background(Theme.v3Bg.ignoresSafeArea())
            .onGeometryChange(for: CGSize.self) { $0.size } action: { newSize in
                if newSize != viewportSize { viewportSize = newSize }
            }
            .simultaneousGesture(horizontalPagingGesture(width: width))
            .onChange(of: isDraggingGesture) { wasDragging, nowDragging in
                // If iOS cancels the gesture (system edge swipe, notification center, interruption),
                // `.onEnded` never fires — recover immediately so pages never lock unresponsive.
                if wasDragging && !nowDragging && !isSettling && activeDirection != 0 {
                    finishDrag(width: width, predictedTranslation: dragOffset)
                }
            }
            .onDisappear {
                if !isSettling && activeDirection != 0 {
                    dragOffset = 0
                    activeDirection = 0
                }
            }
            .accessibilityElement(children: transitioning ? .ignore : .contain)
        }
    }

    private struct TransitionPair {
        let leftIndex: Int
        let rightIndex: Int
        /// 0 = left fully shown, 1 = right fully shown (matches Android progress contract 1:1)
        let progress: Float
    }

    private func activeTransitionPair(width: CGFloat) -> TransitionPair? {
        guard activeDirection != 0, width >= 2 else { return nil }
        if activeDirection > 0, currentIndex + 1 < illusts.count {
            let p = Float(max(0, min(1, -dragOffset / width)))
            guard DetailTransitionMath.isTransitionActive(progress: p, width: Float(width)) || isSettling else { return nil }
            return TransitionPair(leftIndex: currentIndex, rightIndex: currentIndex + 1, progress: p)
        } else if activeDirection < 0, currentIndex - 1 >= 0 {
            let p = Float(max(0, min(1, 1.0 - dragOffset / width)))
            guard DetailTransitionMath.isTransitionActive(progress: p, width: Float(width)) || isSettling else { return nil }
            return TransitionPair(leftIndex: currentIndex - 1, rightIndex: currentIndex, progress: p)
        }
        return nil
    }

    private func buildPageSlots(width: CGFloat) -> [PageSlot] {
        guard let pair = activeTransitionPair(width: width) else {
            return [
                PageSlot(
                    index: currentIndex,
                    progress: 0,
                    role: 0,
                    phase: 0,
                    zIndex: 1,
                    xOffset: 0,
                    interactive: true
                ),
            ]
        }

        if style == .none {
            return [
                PageSlot(
                    index: pair.leftIndex,
                    progress: 0,
                    role: 0,
                    phase: 0,
                    zIndex: 1,
                    xOffset: -CGFloat(pair.progress) * width,
                    interactive: false
                ),
                PageSlot(
                    index: pair.rightIndex,
                    progress: 0,
                    role: 0,
                    phase: 0,
                    zIndex: 2,
                    xOffset: (1 - CGFloat(pair.progress)) * width,
                    interactive: false
                ),
            ]
        }

        let elapsed = Float(Date().timeIntervalSince(startDate))
        let phase = DetailTransitionMath.computePhase(pairIndex: pair.leftIndex, elapsedSeconds: elapsed)
        let roles = DetailTransitionMath.layerRoles(style: style)
        return [
            PageSlot(
                index: pair.leftIndex,
                progress: pair.progress,
                role: roles.leftRole,
                phase: phase,
                zIndex: roles.leftOnTop ? 2 : 1,
                xOffset: 0,
                interactive: false
            ),
            PageSlot(
                index: pair.rightIndex,
                progress: pair.progress,
                role: roles.rightRole,
                phase: phase,
                zIndex: roles.leftOnTop ? 1 : 2,
                xOffset: 0,
                interactive: false
            ),
        ]
    }

    private func horizontalPagingGesture(width: CGFloat) -> some Gesture {
        DragGesture(minimumDistance: 20, coordinateSpace: .local)
            .updating($isDraggingGesture) { _, state, _ in
                state = true
            }
            .onChanged { value in
                guard !isSettling, width >= 2 else { return }
                let dx = value.translation.width
                let dy = value.translation.height
                if activeDirection == 0 {
                    // Require horizontal dominance and yield left-edge swipe to iOS pop gesture
                    guard abs(dx) > abs(dy) * 1.35 else { return }
                    if dx > 0 && (currentIndex == 0 || value.startLocation.x < 34) { return }
                    if dx < 0 && currentIndex >= illusts.count - 1 { return }
                    activeDirection = dx < 0 ? 1 : -1
                }
                if activeDirection > 0 {
                    dragOffset = min(0, max(-width, dx))
                } else if activeDirection < 0 {
                    dragOffset = max(0, min(width, dx))
                }
            }
            .onEnded { value in
                finishDrag(width: width, predictedTranslation: value.predictedEndTranslation.width)
            }
    }

    private func finishDrag(width: CGFloat, predictedTranslation: CGFloat) {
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
                let next = currentIndex + direction
                if illusts.indices.contains(next) {
                    currentIndex = next
                }
            }
            dragOffset = 0
            activeDirection = 0
            isSettling = false
        }
    }
}
