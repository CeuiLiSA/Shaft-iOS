import Foundation
import SwiftUI

/// 插画一级详情页左右翻页转场风格（1:1 对齐 Android `IllustDetailTransitionStyle.kt`）。
enum IllustDetailTransitionStyle: Int, CaseIterable, Hashable, Codable, Sendable, Identifiable {
    /// 液态溶变（默认）
    case melt = 0
    /// 棱镜折光
    case prism = 1
    /// 水波涟漪
    case ripple = 2
    /// 仿真卷页（左页居顶）
    case pageCurl = 3
    /// 胶片光融
    case lumaBloom = 4
    /// 默认平移（零着色器）
    case none = 5

    static let defaultStyle: IllustDetailTransitionStyle = .melt

    var id: Int { rawValue }

    var leftOnTop: Bool { self == .pageCurl }

    var usesShader: Bool { self != .none }

    var titleKey: String {
        switch self {
        case .melt: return "detail_page_transform_melt"
        case .prism: return "detail_page_transform_prism"
        case .ripple: return "detail_page_transform_ripple"
        case .pageCurl: return "detail_page_transform_page_curl"
        case .lumaBloom: return "detail_page_transform_luma_bloom"
        case .none: return "detail_page_transform_none"
        }
    }

    var subtitleKey: String {
        "\(titleKey)_desc"
    }

    var metalFunctionName: String? {
        switch self {
        case .melt: return "illustDetailMelt"
        case .prism: return "illustDetailPrism"
        case .ripple: return "illustDetailRipple"
        case .pageCurl: return "illustDetailPageCurl"
        case .lumaBloom: return "illustDetailLumaBloom"
        case .none: return nil
        }
    }

    var next: IllustDetailTransitionStyle {
        let all = Self.allCases
        let idx = all.firstIndex(of: self) ?? 0
        return all[(idx + 1) % all.count]
    }

    static func fromId(_ id: Int) -> IllustDetailTransitionStyle {
        IllustDetailTransitionStyle(rawValue: id) ?? defaultStyle
    }

    @MainActor
    static var currentConfigured: IllustDetailTransitionStyle {
        fromId(AppSettingsStore.shared.detailPageTransformerType)
    }
}

// MARK: - 7-Language Transition Localization (`detail-transition-strings.json`)

struct DetailTransitionCopy: Sendable {
    let tag: String

    private static let table: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "detail-transition-strings", withExtension: "json"),
              let data = try? Data(contentsOf: url),
              let decoded = try? JSONDecoder().decode([String: [String: String]].self, from: data) else {
            return [:]
        }
        return decoded
    }()

    static var bundledTable: [String: [String: String]] { table }

    func text(_ key: String) -> String {
        let resolved = FolderCopy.resolveTag(tag)
        return Self.table[resolved]?[key]
            ?? Self.table["zh-Hans"]?[key]
            ?? Self.table["en"]?[key]
            ?? key
    }

    func callAsFunction(_ key: String) -> String { text(key) }

    func menuLabel(for style: IllustDetailTransitionStyle) -> String {
        let styleName = text(style.titleKey)
        return text("detail_page_transform_menu")
            .replacingOccurrences(of: "%1$s", with: styleName)
            .replacingOccurrences(of: "%s", with: styleName)
    }
}

// MARK: - Pure Transition Math Kernel (1:1 parity with Android `IllustDetailPageTransformer`)

enum DetailTransitionMath {
    static let subpixelRestPx: Float = 0.25
    static let defaultIntensity: Float = 0.55
    static let defaultScale: Float = 2.4
    static let defaultAberration: Float = 0.35
    static let darkVignetteStrength: Float = 0.24
    static let lightVignetteStrength: Float = 0.10
    static let overlayRGB: (Float, Float, Float) = (5.0 / 255.0, 6.0 / 255.0, 10.0 / 255.0)
    static let pairSeedStep: Float = 3.17
    static let pairSeedModulo: Float = 97.0
    static let phaseWrapSeconds: Float = 3600.0
    static let timeDriftSpeed: Float = 0.03

    static func smoothstep(_ t: Float) -> Float {
        let c = max(0, min(1, t))
        return c * c * (3 - 2 * c)
    }

    static func restEpsilon(width: Float) -> Float {
        guard width >= 2 else { return 0.01 }
        return subpixelRestPx / width
    }

    static func isTransitionActive(progress: Float, width: Float) -> Bool {
        guard progress.isFinite, width >= 2 else { return false }
        let eps = restEpsilon(width: width)
        return progress > eps && progress < (1 - eps)
    }

    static func computePhase(pairIndex: Int, elapsedSeconds: Float) -> Float {
        let clampedElapsed = max(0, elapsedSeconds).truncatingRemainder(dividingBy: phaseWrapSeconds)
        let seed = (Float(max(0, pairIndex)) * pairSeedStep).truncatingRemainder(dividingBy: pairSeedModulo)
        return seed + clampedElapsed * timeDriftSpeed
    }

    /// Returns `(leftZ, rightZ, leftRole, rightRole)` matching Android's stacking contract.
    static func layerRoles(style: IllustDetailTransitionStyle) -> (leftOnTop: Bool, leftRole: Float, rightRole: Float) {
        if style.leftOnTop {
            return (true, 1.0, 0.0)
        } else {
            return (false, 0.0, 1.0)
        }
    }

    /// Returns `(leftAlpha, rightAlpha)` for Reduced Motion in-place smoothstep crossfade.
    static func reducedMotionAlphas(style: IllustDetailTransitionStyle, progress: Float) -> (left: Double, right: Double) {
        let s = Double(smoothstep(progress))
        if style.leftOnTop {
            return (left: 1.0 - s, right: 1.0)
        } else {
            return (left: 1.0, right: s)
        }
    }

    static func backdropRGB(isDark: Bool) -> (Float, Float, Float) {
        if isDark {
            // Theme.v3Bg dark #08080C
            return (8.0 / 255.0, 8.0 / 255.0, 12.0 / 255.0)
        } else {
            // Theme.v3Bg light #FAFAFA
            return (250.0 / 255.0, 250.0 / 255.0, 250.0 / 255.0)
        }
    }
}

// MARK: - SwiftUI Metal Shader Layer Effect Modifier

struct DetailTransitionShaderModifier: ViewModifier, Animatable {
    let style: IllustDetailTransitionStyle
    let size: CGSize
    var progress: Float
    let role: Float // 1.0 = top page, 0.0 = bottom page
    let phase: Float
    let isDark: Bool
    let reduceMotion: Bool

    var animatableData: Float {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        let active = style.usesShader
            && DetailTransitionMath.isTransitionActive(progress: progress, width: Float(size.width))
            && size.width >= 2 && size.height >= 2
        let useShader = active && !reduceMotion
        let effectiveOpacity: Double = {
            guard active && reduceMotion else { return 1.0 }
            let alphas = DetailTransitionMath.reducedMotionAlphas(style: style, progress: progress)
            let isTop = role > 0.5
            let isLeft = style.leftOnTop ? isTop : !isTop
            return isLeft ? alphas.left : alphas.right
        }()
        let shader = makeShader() ?? Self.inactiveFallbackShader
        let maxOffset = useShader ? Self.maxSampleOffset(for: style, size: size) : .zero

        // Single structural view tree (never branching `if/else`) so SwiftUI preserves
        // `IllustDetailView` `@State` & scroll position across idle <-> swipe <-> idle,
        // while `isEnabled: useShader` guarantees zero Metal pass overhead at rest.
        content
            .opacity(effectiveOpacity)
            .compositingGroup()
            .layerEffect(shader, maxSampleOffset: maxOffset, isEnabled: useShader)
    }

    private static let inactiveFallbackShader: Shader = ShaderLibrary.illustDetailMelt(
        .float2(1, 1), .float(0), .float(0), .float(0),
        .float(0), .float(1), .float(0), .float(0),
        .float3(0, 0, 0), .float3(0, 0, 0)
    )

    private static func maxSampleOffset(for style: IllustDetailTransitionStyle, size: CGSize) -> CGSize {
        if style == .pageCurl {
            return CGSize(width: ceil(size.width), height: ceil(size.height * 0.14))
        }
        let d = ceil(max(size.width, size.height) * 0.22)
        return CGSize(width: d, height: d)
    }

    private func makeShader() -> Shader? {
        let w = Float(size.width)
        let h = Float(size.height)
        let (br, bg, bb) = DetailTransitionMath.backdropRGB(isDark: isDark)
        let darkFloat: Float = isDark ? 1.0 : 0.0

        switch style {
        case .melt:
            let vig = isDark ? DetailTransitionMath.darkVignetteStrength : DetailTransitionMath.lightVignetteStrength
            let (or, og, ob) = DetailTransitionMath.overlayRGB
            return ShaderLibrary.illustDetailMelt(
                .float2(w, h),
                .float(progress),
                .float(role),
                .float(phase),
                .float(DetailTransitionMath.defaultIntensity),
                .float(DetailTransitionMath.defaultScale),
                .float(DetailTransitionMath.defaultAberration),
                .float(vig),
                .float3(or, og, ob),
                .float3(br, bg, bb)
            )
        case .prism:
            return ShaderLibrary.illustDetailPrism(
                .float2(w, h),
                .float(progress),
                .float(role),
                .float(phase),
                .float(darkFloat),
                .float3(br, bg, bb)
            )
        case .ripple:
            return ShaderLibrary.illustDetailRipple(
                .float2(w, h),
                .float(progress),
                .float(role),
                .float(phase),
                .float(darkFloat),
                .float3(br, bg, bb)
            )
        case .pageCurl:
            return ShaderLibrary.illustDetailPageCurl(
                .float2(w, h),
                .float(progress),
                .float(role),
                .float(phase),
                .float(darkFloat),
                .float3(br, bg, bb)
            )
        case .lumaBloom:
            return ShaderLibrary.illustDetailLumaBloom(
                .float2(w, h),
                .float(progress),
                .float(role),
                .float(phase),
                .float(darkFloat),
                .float3(br, bg, bb)
            )
        case .none:
            return nil
        }
    }
}

extension View {
    func detailTransitionShader(
        style: IllustDetailTransitionStyle,
        size: CGSize,
        progress: Float,
        role: Float,
        phase: Float,
        isDark: Bool,
        reduceMotion: Bool
    ) -> some View {
        modifier(DetailTransitionShaderModifier(
            style: style,
            size: size,
            progress: progress,
            role: role,
            phase: phase,
            isDark: isDark,
            reduceMotion: reduceMotion
        ))
    }
}
