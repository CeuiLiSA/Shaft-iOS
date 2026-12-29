import Foundation
import SwiftUI
import UIKit

/// React Bits `Folder` 拟物化几何、配色、姿态与弹簧物理纯 Swift 内核（1:1 移植自 Android `FolderPhysicsAndGeometry.kt`）。
///
/// 无 UIKit 视图依赖，便于 XCTest 直接精确校验：
/// - 有机贝塞尔标签肩部几何（224×176 + 20pt 基准比例）
/// - 三种材质（Solid / Glass / Matte）与 WCAG ≥ 4.58:1 对比度自适应标签文字色
/// - 休息 / 偷看 / 扇形展开三态插片姿态与袋底限位（防穿底）
/// - `1/240s` 固定步长半隐式欧拉弹簧求解、前盖延迟闭合与 0° 回弹阻尼

struct FolderColorPreset: Hashable, Sendable, Identifiable {
    let hex: String
    let labelResKey: String

    var id: String { hex.isEmpty ? "theme" : hex }
}

enum FolderColorPresets {
    /// 第 0 项空串表示跟随当前应用主题色；其余 8 色兼顾浅/深色背景与拟物质感。
    static let all: [FolderColorPreset] = [
        FolderColorPreset(hex: "", labelResKey: "theme"),
        FolderColorPreset(hex: "#5227FF", labelResKey: "violet"),
        FolderColorPreset(hex: "#3B82F6", labelResKey: "cobalt"),
        FolderColorPreset(hex: "#0EA5E9", labelResKey: "sky"),
        FolderColorPreset(hex: "#10B981", labelResKey: "emerald"),
        FolderColorPreset(hex: "#F59E0B", labelResKey: "amber"),
        FolderColorPreset(hex: "#F43F5E", labelResKey: "rose"),
        FolderColorPreset(hex: "#A855F7", labelResKey: "orchid"),
        FolderColorPreset(hex: "#64748B", labelResKey: "slate"),
    ]

    static func parseHexOrNull(_ hex: String?) -> UInt32? {
        guard let raw = hex?.trimmingCharacters(in: .whitespacesAndNewlines),
              raw.count == 7,
              raw.first == "#" else { return nil }
        guard let rgb = UInt32(raw.dropFirst(), radix: 16) else { return nil }
        return 0xFF00_0000 | (rgb & 0x00FF_FFFF)
    }

    /// Resolve the active app theme primary color into an ARGB UInt32.
    static func themePrimaryARGB(isDark: Bool) -> UInt32 {
        let snowWhite = UserDefaults.standard.bool(forKey: "st_usesSnowWhite")
        if snowWhite {
            return isDark ? 0xFFC9_CED8 : 0xFF4A_4F5A
        }
        return 0xFF7C_6CFF
    }

    static func resolveARGB(hex: String?, isDark: Bool) -> UInt32 {
        parseHexOrNull(hex) ?? themePrimaryARGB(isDark: isDark)
    }
}

/// 从文件夹基色派生的全部拟物表面色值（纯 ARGB 位运算，单测零依赖）。
struct FolderColorPalette: Hashable, Sendable {
    let baseColor: UInt32
    let insideTop: UInt32
    let insideBottom: UInt32
    let frontTop: UInt32
    let frontBottom: UInt32
    let frontMatte: UInt32
    let glassFillTop: UInt32
    let glassFillBottom: UInt32
    let glassRimStroke: UInt32
    let solidTopHighlight: UInt32
    let solidBorderStroke: UInt32
    let tabInkColor: UInt32
    let pocketShadowColor: UInt32
    let contactShadowColor: UInt32

    private static let pureBlack: UInt32 = 0xFF00_0000
    private static let pureWhite: UInt32 = 0xFFFF_FFFF

    static func derive(baseColor: UInt32, isDarkSurface: Bool) -> FolderColorPalette {
        let opaque = baseColor | 0xFF00_0000
        let insideTop = mixRgb(opaque, pureBlack, t: 0.10)
        let insideBottom = mixRgb(opaque, pureBlack, t: 0.24)
        let frontTop = mixRgb(opaque, pureWhite, t: 0.13)
        let frontBottom = mixRgb(opaque, pureBlack, t: 0.08)
        let frontMatte = mixRgb(opaque, pureBlack, t: 0.03)

        let glassTop = withAlpha(mixRgb(opaque, pureWhite, t: 0.24), alpha: isDarkSurface ? 0.56 : 0.62)
        let glassBottom = withAlpha(mixRgb(opaque, pureBlack, t: 0.06), alpha: isDarkSurface ? 0.66 : 0.72)
        let glassRim = withAlpha(pureWhite, alpha: isDarkSurface ? 0.44 : 0.66)
        let solidHighlight = withAlpha(pureWhite, alpha: isDarkSurface ? 0.34 : 0.48)
        let solidBorder = withAlpha(
            isDarkSurface ? pureWhite : pureBlack,
            alpha: isDarkSurface ? 0.14 : 0.10
        )

        // 标签文字按真实 WCAG 2.1 对比度二选一（纯白 vs 纯黑），数学上对全部 24-bit RGB 恒保证 >= sqrt(21) ≈ 4.58:1。
        let tabInk = contrastRatio(pureBlack, insideTop) >= contrastRatio(pureWhite, insideTop)
            ? pureBlack
            : pureWhite

        return FolderColorPalette(
            baseColor: opaque,
            insideTop: insideTop,
            insideBottom: insideBottom,
            frontTop: frontTop,
            frontBottom: frontBottom,
            frontMatte: frontMatte,
            glassFillTop: glassTop,
            glassFillBottom: glassBottom,
            glassRimStroke: glassRim,
            solidTopHighlight: solidHighlight,
            solidBorderStroke: solidBorder,
            tabInkColor: tabInk,
            pocketShadowColor: withAlpha(pureBlack, alpha: 0.28),
            contactShadowColor: withAlpha(pureBlack, alpha: isDarkSurface ? 0.48 : 0.24)
        )
    }

    static func mixRgb(_ a: UInt32, _ b: UInt32, t: Float) -> UInt32 {
        let f = max(0, min(1, t))
        let inv = 1 - f
        let ar = Float((a >> 16) & 0xFF)
        let ag = Float((a >> 8) & 0xFF)
        let ab = Float(a & 0xFF)
        let br = Float((b >> 16) & 0xFF)
        let bg = Float((b >> 8) & 0xFF)
        let bb = Float(b & 0xFF)
        let r = UInt32(max(0, min(255, Int(ar * inv + br * f + 0.5))))
        let g = UInt32(max(0, min(255, Int(ag * inv + bg * f + 0.5))))
        let bl = UInt32(max(0, min(255, Int(ab * inv + bb * f + 0.5))))
        return 0xFF00_0000 | (r << 16) | (g << 8) | bl
    }

    static func withAlpha(_ argb: UInt32, alpha: Float) -> UInt32 {
        let a = UInt32(max(0, min(255, Int(max(0, min(1, alpha)) * 255 + 0.5))))
        return (a << 24) | (argb & 0x00FF_FFFF)
    }

    /// WCAG 2.1 sRGB 相对亮度（0.0 = 纯黑，1.0 = 纯白）。
    static func relativeLuminance(_ argb: UInt32) -> Double {
        func linear(_ channel: UInt32) -> Double {
            let c = Double(channel) / 255.0
            return c <= 0.03928 ? c / 12.92 : pow((c + 0.055) / 1.055, 2.4)
        }
        let r = linear((argb >> 16) & 0xFF)
        let g = linear((argb >> 8) & 0xFF)
        let b = linear(argb & 0xFF)
        return 0.2126 * r + 0.7152 * g + 0.0722 * b
    }

    static func contrastRatio(_ fgArgb: UInt32, _ bgArgb: UInt32) -> Double {
        let l1 = relativeLuminance(fgArgb)
        let l2 = relativeLuminance(bgArgb)
        let hi = max(l1, l2)
        let lo = min(l1, l2)
        return (hi + 0.05) / (lo + 0.05)
    }

    static func swiftColor(_ argb: UInt32) -> Color {
        let a = Double((argb >> 24) & 0xFF) / 255.0
        let r = Double((argb >> 16) & 0xFF) / 255.0
        let g = Double((argb >> 8) & 0xFF) / 255.0
        let b = Double(argb & 0xFF) / 255.0
        return Color(.sRGB, red: r, green: g, blue: b, opacity: a)
    }
}

/// React Bits 224×176 + 20px 顶部有机标签的比例几何。
struct FolderGeometry: Hashable, Sendable {
    static let baseWidth: Float = 224
    static let baseHeight: Float = 176
    static let baseTabHeight: Float = 20
    static let baseTotalHeight: Float = baseHeight + baseTabHeight

    let left: Float
    let top: Float
    let bodyW: Float
    let bodyH: Float
    let tabH: Float
    let cornerR: Float
    let shoulder: Float
    let tabX: Float
    let tabW: Float
    let frontTopY: Float
    let frontH: Float
    let docW: Float
    let docH: Float
    let perspectiveDepth: Float

    var right: Float { left + bodyW }
    var bodyTopY: Float { top + tabH }
    var bottomY: Float { top + tabH + bodyH }
    var centerX: Float { left + bodyW * 0.5 }

    static func compute(
        left: Float,
        top: Float,
        width: Float,
        preferredTabTextWidth: Float = 0
    ) -> FolderGeometry {
        let safeW = max(1, width)
        let scale = safeW / baseWidth
        let bodyH = baseHeight * scale
        let tabH = baseTabHeight * scale
        let cornerR: Float = 12 * scale
        let shoulder = tabH * 0.75
        let tabX = left + cornerR * 0.45
        let minTabW = safeW * 0.34
        let maxTabW = safeW * 0.62
        let desiredTabW = preferredTabTextWidth + shoulder * 2.2 + 16 * scale
        let tabW = max(minTabW, min(maxTabW, desiredTabW))
        let frontTopY = top + tabH + bodyH * 0.28
        let frontH = bodyH * 0.72
        let docW = safeW * 0.52
        let docH = docW * 1.18
        let perspective = max(safeW, bodyH) * 5
        return FolderGeometry(
            left: left,
            top: top,
            bodyW: safeW,
            bodyH: bodyH,
            tabH: tabH,
            cornerR: cornerR,
            shoulder: shoulder,
            tabX: tabX,
            tabW: tabW,
            frontTopY: frontTopY,
            frontH: frontH,
            docW: docW,
            docH: docH,
            perspectiveDepth: perspective
        )
    }

    /// 构造与 Android `SkeuomorphicFolderView` / `MiniSkeuomorphicFolderIcon` 逐像素一致的有机贝塞尔背板路径。
    func makeBackPath() -> Path {
        let r = CGFloat(cornerR)
        let l = CGFloat(left)
        let rEdge = CGFloat(right)
        let t = CGFloat(top)
        let bodyTop = CGFloat(bodyTopY)
        let bottom = CGFloat(bottomY)
        let tx = CGFloat(tabX)
        let tw = CGFloat(tabW)
        let sh = CGFloat(shoulder)
        let tabRight = tx + tw
        let shoulderRight = min(tabRight + sh, rEdge - r)
        let tabStartShoulder = max(tx - sh * 0.45, l + r)

        var path = Path()
        path.move(to: CGPoint(x: l + r, y: bodyTop))
        if tabStartShoulder > l + r {
            path.addLine(to: CGPoint(x: tabStartShoulder, y: bodyTop))
        }
        // 左肩三次贝塞尔曲线平滑上扬至标签顶边
        path.addCurve(
            to: CGPoint(x: tx + sh, y: t),
            control1: CGPoint(x: tx, y: bodyTop),
            control2: CGPoint(x: tx, y: t)
        )
        path.addLine(to: CGPoint(x: max(tabRight - sh * 0.25, tx + sh), y: t))
        // 右肩镜像三次贝塞尔曲线平滑落回背板上沿
        path.addCurve(
            to: CGPoint(x: shoulderRight, y: bodyTop),
            control1: CGPoint(x: tabRight, y: t),
            control2: CGPoint(x: tabRight, y: bodyTop)
        )
        path.addLine(to: CGPoint(x: rEdge - r, y: bodyTop))
        path.addQuadCurve(to: CGPoint(x: rEdge, y: bodyTop + r), control: CGPoint(x: rEdge, y: bodyTop))
        path.addLine(to: CGPoint(x: rEdge, y: bottom - r))
        path.addQuadCurve(to: CGPoint(x: rEdge - r, y: bottom), control: CGPoint(x: rEdge, y: bottom))
        path.addLine(to: CGPoint(x: l + r, y: bottom))
        path.addQuadCurve(to: CGPoint(x: l, y: bottom - r), control: CGPoint(x: l, y: bottom))
        path.addLine(to: CGPoint(x: l, y: bodyTop + r))
        path.addQuadCurve(to: CGPoint(x: l + r, y: bodyTop), control: CGPoint(x: l, y: bodyTop))
        path.closeSubpath()
        return path
    }
}

/// 单张卡片相对文件夹口袋中心的目标姿态。
struct FolderCardPose: Hashable, Sendable {
    var x: Float = 0
    var y: Float = 0
    var rotationDeg: Float = 0
    var scale: Float = 1
}

/// 前盖 3D 翻折时的动态受光参数（直接对应 React Bits `facing = sin*0.5 + cos*0.86`）。
struct FlapLighting: Hashable, Sendable {
    let glintAlpha: Float
    let dimAlpha: Float
}

enum FolderVisualState: Hashable, Sendable {
    case rest
    case peek
    case open
}

enum FolderPoseMath {
    static let angleRest: Float = 0
    static let anglePeek: Float = -15
    static let angleOpen: Float = -64

    // React Bits FLAP_REST 基准偏移：轻微错落叠放于文件夹口袋内
    private static let restOffsetsX: [Float] = [0.15, -0.16, 0.0, 0.23, -0.23]
    private static let restOffsetsY: [Float] = [0.00, 0.04, 0.08, 0.06, 0.07]
    private static let restRotations: [Float] = [3.0, -3.5, 0.5, 5.0, -5.5]

    // React Bits OPEN 扇形微扰数组
    private static let spreadTurn: [Float] = [4, -5, 3, -6, 5, -3]
    private static let spreadDrop: [Float] = [0.03, -0.04, 0.05, -0.02, 0.04, -0.05]

    static func targetFlapAngle(_ state: FolderVisualState) -> Float {
        switch state {
        case .rest: return angleRest
        case .peek: return anglePeek
        case .open: return angleOpen
        }
    }

    static func computeFlapLighting(angleDeg: Float) -> FlapLighting {
        let rad = Double(angleDeg) * (.pi / 180.0)
        let facing = Float(sin(rad) * 0.5 + cos(rad) * 0.86)
        let light = facing / 0.86
        let glint = max(0, min(0.18, (light - 1) * 0.9))
        let dim = max(0, min(0.50, (1 - light) * 0.22))
        return FlapLighting(glintAlpha: glint, dimAlpha: dim)
    }

    static func targetCardPose(
        index: Int,
        count: Int,
        state: FolderVisualState,
        geometry: FolderGeometry
    ) -> FolderCardPose {
        let clampedIdx = max(0, min(restOffsetsX.count - 1, index))
        let n = max(1, min(restOffsetsX.count, count))
        let bodyW = geometry.bodyW
        let bodyH = geometry.bodyH

        let restX = restOffsetsX[clampedIdx] * bodyW
        let restY = restOffsetsY[clampedIdx] * bodyH
        let restRot = restRotations[clampedIdx]

        switch state {
        case .rest:
            return FolderCardPose(
                x: restX,
                y: clampPocketY(restY, geometry: geometry),
                rotationDeg: restRot,
                scale: 0.94
            )
        case .peek:
            return FolderCardPose(
                x: restX * 1.28,
                y: clampPocketY(restY - bodyH * 0.12, geometry: geometry),
                rotationDeg: restRot * 1.55,
                scale: 1.0
            )
        case .open:
            let u: Float = (n == 1) ? 0 : (Float(clampedIdx) / Float(n - 1)) * 2 - 1
            let spreadSpan: Float = switch n {
            case 1: 0
            case 2: bodyW * 0.34
            case 3: bodyW * 0.39
            default: bodyW * 0.42
            }
            let arcDrop = (u * u) * bodyH * 0.10
            let dropJitter = spreadDrop[clampedIdx % spreadDrop.count] * bodyH
            let turnJitter = spreadTurn[clampedIdx % spreadTurn.count]
            let fanAngle = u * (n <= 2 ? 11 : 17) + turnJitter * 0.55
            return FolderCardPose(
                x: u * spreadSpan,
                y: -bodyH * 0.48 + arcDrop + dropJitter,
                rotationDeg: fanAngle,
                scale: 1.05
            )
        }
    }

    /// 防止卡片在休息/偷看态从文件夹底边漏出。
    static func clampPocketY(_ y: Float, geometry: FolderGeometry) -> Float {
        min(y, geometry.bodyH * 0.14)
    }
}

/// 单自由度半隐式欧拉弹簧状态。
struct ScalarSpring: Sendable {
    var value: Float = 0
    var velocity: Float = 0
    var target: Float = 0

    mutating func snap(_ v: Float) {
        value = v
        target = v
        velocity = 0
    }

    mutating func step(dt: Float, omega: Float, zeta: Float) {
        let force = -omega * omega * (value - target) - 2 * zeta * omega * velocity
        velocity += force * dt
        value += velocity * dt
    }

    func isSettled(posEps: Float = 0.05, velEps: Float = 0.2) -> Bool {
        abs(value - target) <= posEps && abs(velocity) <= velEps
    }
}

/// 驱动单张卡片 X / Y / Rotation / Scale 的 4 通道弹簧组。
struct CardSpringGroup: Sendable {
    var x = ScalarSpring()
    var y = ScalarSpring()
    var rot = ScalarSpring()
    var scale = ScalarSpring(value: 1, target: 1)
    var delayRemaining: Float = 0

    var pose: FolderCardPose {
        FolderCardPose(x: x.value, y: y.value, rotationDeg: rot.value, scale: scale.value)
    }

    mutating func snap(_ pose: FolderCardPose) {
        x.snap(pose.x)
        y.snap(pose.y)
        rot.snap(pose.rotationDeg)
        scale.snap(pose.scale)
        delayRemaining = 0
    }

    mutating func setTarget(_ pose: FolderCardPose, delaySeconds: Float = 0) {
        x.target = pose.x
        y.target = pose.y
        rot.target = pose.rotationDeg
        scale.target = pose.scale
        delayRemaining = max(0, delaySeconds)
    }

    mutating func step(dt: Float, omega: Float, zeta: Float, clampFloorY: Float?) {
        if delayRemaining > 0 {
            delayRemaining = max(0, delayRemaining - dt)
            return
        }
        x.step(dt: dt, omega: omega, zeta: zeta)
        y.step(dt: dt, omega: omega, zeta: zeta)
        rot.step(dt: dt, omega: omega, zeta: zeta)
        scale.step(dt: dt, omega: omega, zeta: zeta)
        if let clampFloorY, y.value > clampFloorY {
            y.value = clampFloorY
            if y.velocity > 0 { y.velocity = 0 }
        }
    }

    func isSettled() -> Bool {
        delayRemaining <= 0 &&
            x.isSettled(posEps: 0.08, velEps: 0.3) &&
            y.isSettled(posEps: 0.08, velEps: 0.3) &&
            rot.isSettled(posEps: 0.04, velEps: 0.2) &&
            scale.isSettled(posEps: 0.002, velEps: 0.01)
    }
}

/// 文件夹整机弹簧物理引擎（前盖 3D 翻折 + 最多 5 张卡片 + 按压弹性缩放）。
///
/// 复刻 React Bits 的关键手感细节：
/// 1. `1/240s` 固定物理子步，任意刷新率（60/120Hz ProMotion）逐帧一致；
/// 2. 闭合时前盖比卡片延迟 `0.055 + 0.024 * count` 秒，先让卡片缩回口袋再「咔嗒」盖上；
/// 3. 前盖回到 `0°` 闭合面时按 `restitution = 0.20 + 0.35 * bounce` 轻弹回正。
final class FolderSpringEngine {
    static let fixedStep: Float = 1.0 / 240.0
    static let maxFrameDt: Float = 1.0 / 20.0

    let bounce: Float
    var flapAngle = ScalarSpring()
    var pressScale = ScalarSpring(value: 1, target: 1)
    var cards: [CardSpringGroup]

    private var flapDelayRemaining: Float = 0
    private var activeCardCount: Int = 0
    private var currentState: FolderVisualState = .rest

    private let omega: Float = Float(2.0 * Double.pi * 2.15)
    private let zeta: Float
    private let restitution: Float

    init(bounce: Float = 0.26, maxCards: Int = 5) {
        self.bounce = bounce
        self.zeta = max(0.28, min(0.96, 1 - 0.72 * bounce))
        self.restitution = max(0.15, min(0.55, 0.20 + 0.35 * bounce))
        self.cards = Array(repeating: CardSpringGroup(), count: maxCards)
    }

    func setState(
        _ state: FolderVisualState,
        cardCount: Int,
        geometry: FolderGeometry,
        animate: Bool
    ) {
        let previous = currentState
        currentState = state
        activeCardCount = max(0, min(cards.count, cardCount))
        let targetAngle = FolderPoseMath.targetFlapAngle(state)

        if !animate {
            flapAngle.snap(targetAngle)
            flapDelayRemaining = 0
            pressScale.snap(1)
            for i in 0..<activeCardCount {
                cards[i].snap(FolderPoseMath.targetCardPose(index: i, count: activeCardCount, state: state, geometry: geometry))
            }
            return
        }

        let closingFromOpen = (previous == .open && state == .rest)
        flapAngle.target = targetAngle
        flapDelayRemaining = (closingFromOpen && activeCardCount > 0)
            ? (0.055 + 0.024 * Float(activeCardCount))
            : 0

        for i in 0..<activeCardCount {
            let pose = FolderPoseMath.targetCardPose(index: i, count: activeCardCount, state: state, geometry: geometry)
            let stagger: Float = switch state {
            case .open:
                Float(i) * 0.026
            case .rest:
                previous == .open ? Float(activeCardCount - 1 - i) * 0.018 : 0
            case .peek:
                Float(i) * 0.012
            }
            cards[i].setTarget(pose, delaySeconds: stagger)
        }
    }

    func setPressed(_ pressed: Bool, animate: Bool) {
        let target: Float = pressed ? 0.972 : 1.0
        if animate {
            pressScale.target = target
        } else {
            pressScale.snap(target)
        }
    }

    /// 推进物理时钟 `dtSeconds` 秒；返回 `true` 表示仍在运动中需要下一帧。
    @discardableResult
    func step(dtSeconds: Float, geometry: FolderGeometry) -> Bool {
        let clampedDt = max(0, min(Self.maxFrameDt, dtSeconds))
        if clampedDt <= 0 { return !isSettled() }

        let floorClamp: Float? = (currentState == .open) ? nil : (geometry.bodyH * 0.14)

        var remaining = clampedDt
        while remaining > 0 {
            let h = min(Self.fixedStep, remaining)
            remaining -= h

            pressScale.step(dt: h, omega: omega * 1.35, zeta: 0.82)

            if flapDelayRemaining > 0 {
                flapDelayRemaining = max(0, flapDelayRemaining - h)
            } else {
                flapAngle.step(dt: h, omega: omega, zeta: zeta)
                // 前盖关闭撞到 0° 基准面时产生轻微拟物弹性回震
                if flapAngle.value > 0 {
                    flapAngle.value = 0
                    if flapAngle.velocity > 6 {
                        flapAngle.velocity = -flapAngle.velocity * restitution
                    } else {
                        flapAngle.velocity = 0
                    }
                }
            }

            for i in 0..<activeCardCount {
                cards[i].step(dt: h, omega: omega, zeta: zeta, clampFloorY: floorClamp)
            }
        }

        let settled = isSettled()
        if settled {
            flapAngle.snap(flapAngle.target)
            pressScale.snap(pressScale.target)
            for i in 0..<activeCardCount {
                cards[i].x.snap(cards[i].x.target)
                cards[i].y.snap(cards[i].y.target)
                cards[i].rot.snap(cards[i].rot.target)
                cards[i].scale.snap(cards[i].scale.target)
            }
        }
        return !settled
    }

    func isSettled() -> Bool {
        if flapDelayRemaining > 0 { return false }
        if !flapAngle.isSettled(posEps: 0.06, velEps: 0.25) { return false }
        if !pressScale.isSettled(posEps: 0.002, velEps: 0.01) { return false }
        for i in 0..<activeCardCount {
            if !cards[i].isSettled() { return false }
        }
        return true
    }
}
