import SwiftUI

enum ArtlistPalette {
    private static var snowWhite: Bool { UserDefaults.standard.bool(forKey: "st_usesSnowWhite") }
    static var primary: Color { snowWhite ? Theme.brand : PlazaPalette.primary }
    static var card: Color { snowWhite ? Theme.v3CardFill : PlazaPalette.card }
    static var hairline: Color { snowWhite ? Theme.v3CardHairline : PlazaPalette.hairline }
    static var accent: Color { snowWhite ? Theme.v3TextAccent : PlazaPalette.accent }
}

struct ArtlistCopy {
    let tag: String
    private static let values: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "artlist-strings", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [String: String]].self, from: data)) ?? [:]
    }()

    func text(_ key: String) -> String {
        Self.values[tag]?[key] ?? Self.values["en"]?[key] ?? PlazaCopy(tag: tag).text(key)
    }

    func format(_ key: String, _ args: String...) -> String {
        args.enumerated().reduce(text(key)) { value, arg in
            value.replacingOccurrences(of: "%\(arg.offset + 1)$s", with: arg.element)
                .replacingOccurrences(of: "%\(arg.offset + 1)$d", with: arg.element)
        }.replacingOccurrences(of: "%%", with: "%")
    }
}

func artlistMetric(_ count: some BinaryInteger) -> String {
    let value = max(0, Int64(clamping: count))
    let locale = Locale(identifier: "en_US_POSIX")
    if value >= 1_000_000 {
        return String(format: value >= 10_000_000 ? "%.0fM" : "%.1fM", locale: locale, Double(value) / 1_000_000)
    }
    if value >= 1_000 {
        return String(format: value >= 100_000 ? "%.0fk" : "%.1fk", locale: locale, Double(value) / 1_000)
    }
    return String(value)
}

@MainActor
func artlistCoverURL(_ list: Artlist) -> URL? {
    if let custom = list.coverImage?.preview { return custom }
    let mute = MuteStore.shared
    guard let work = list.cover, !mute.isIllustMuted(work.id), !mute.filter([work], hideAI: false).isEmpty else { return nil }
    return (work.imageUrls?.medium ?? work.imageUrls?.large).flatMap(URL.init(string:))
}

struct ArtlistAvatar: View {
    let name: String
    let url: String?
    let size: CGFloat
    var glass = false

    var body: some View {
        ZStack {
            Circle().fill(ArtlistPalette.primary.opacity(glass ? 0.72 : 0.15))
            PlazaText(value: String(name.trimmingCharacters(in: .whitespacesAndNewlines).prefix(1)).uppercased(),
                      size: size * 0.4, weight: 700, color: glass ? .white : ArtlistPalette.accent)
            if let url = url.flatMap(URL.init(string:)) {
                PixivAsyncImage(url: url, showsProgress: false, placeholder: .clear)
            }
        }
        .padding(glass ? 2 : 1)
        .frame(width: size, height: size)
        .clipShape(Circle())
        .overlay { Circle().strokeBorder(glass ? .white.opacity(0.4) : ArtlistPalette.hairline, lineWidth: glass ? 1 : 0.5) }
        .accessibilityHidden(true)
    }
}

struct ArtlistGlassBadge: View {
    let title: String
    var size: CGFloat = 10.5
    var stronger = false
    var copyIcon = false

    var body: some View {
        HStack(spacing: 5) {
            PlazaText(value: title, size: size, weight: 600, color: .white.opacity(0.95)).lineLimit(1)
            if copyIcon {
                Image(systemName: "document.on.document").font(.system(size: 10, weight: .medium))
                    .foregroundStyle(.white.opacity(0.85)).accessibilityHidden(true)
            }
        }
            .padding(.horizontal, stronger ? 10 : 8)
            .padding(.vertical, stronger ? 4 : 3)
            .background(.white.opacity(stronger ? 0.23 : 0.16), in: Capsule())
            .overlay { Capsule().strokeBorder(.white.opacity(0.22), lineWidth: 0.5) }
    }
}

struct ArtlistStage: View {
    let url: URL?
    var hero = false
    @State private var image: UIImage?
    @State private var loadedURL: URL?
    @State private var accent: UIColor?

    var body: some View {
        ZStack {
            LinearGradient(colors: [tone(0.85, 0.24), tone(0.78, 0.17, shift: 38), tone(0.65, 0.12, shift: -28)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if let image, url != nil, url == loadedURL {
                Color.clear.overlay {
                    Image(uiImage: image).resizable().scaledToFill().scaleEffect(1.13).blur(radius: hero ? 28 : 21)
                }.clipped()
            }
            if hero {
                LinearGradient(stops: [
                    .init(color: tone(0.55, 0.10).opacity(0.72), location: 0),
                    .init(color: tone(0.78, 0.16).opacity(0.58), location: 0.36),
                    .init(color: tone(0.65, 0.12).opacity(0.76), location: 0.74),
                    .init(color: tone(0.45, 0.08).opacity(0.94), location: 1)
                ], startPoint: .top, endPoint: .bottom)
            } else {
                LinearGradient(colors: [tone(0.86, 0.18).opacity(0.48), tone(0.72, 0.12).opacity(0.64), tone(0.54, 0.08).opacity(0.80)],
                               startPoint: .topLeading, endPoint: UnitPoint(x: 0.35, y: 1))
            }
        }
        .accessibilityHidden(true)
        .task(id: url) {
            guard let url else { return }
            if let loaded = await PixivImageCache.shared.load(url), !Task.isCancelled {
                image = loaded
                loadedURL = url
                accent = Self.imageAccent(loaded.cgImage)
            }
        }
    }

    private func tone(_ scale: CGFloat, _ lightness: CGFloat, shift: CGFloat = 0) -> Color {
        let base = (url == loadedURL ? accent : nil) ?? UIColor(ArtlistPalette.primary)
        var hue: CGFloat = 0, saturation: CGFloat = 0, brightness: CGFloat = 0, alpha: CGFloat = 0
        base.getHue(&hue, saturation: &saturation, brightness: &brightness, alpha: &alpha)
        let light = brightness * (1 - saturation / 2)
        let hslSaturation = light > 0 && light < 1 ? (brightness - light) / min(light, 1 - light) : 0
        let s = min(0.72, max(0.18, hslSaturation * scale))
        let value = lightness + s * min(lightness, 1 - lightness)
        return Color(hue: (hue + shift / 360 + 1).truncatingRemainder(dividingBy: 1),
                     saturation: 2 * (1 - lightness / value), brightness: value)
    }

    private static func imageAccent(_ image: CGImage?) -> UIColor? {
        guard let image else { return nil }
        let side = 24
        var bytes = [UInt8](repeating: 0, count: side * side * 4)
        return bytes.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8,
                                          bytesPerRow: side * 4, space: CGColorSpaceCreateDeviceRGB(),
                                          bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            context.draw(image, in: CGRect(x: 0, y: 0, width: side, height: side))
            var totals = [CGFloat](repeating: 0, count: 12)
            var hues = totals, saturations = totals, lightnesses = totals
            for index in stride(from: 0, to: buffer.count, by: 4) where buffer[index + 3] > 200 {
                let r = CGFloat(buffer[index]) / 255, g = CGFloat(buffer[index + 1]) / 255, b = CGFloat(buffer[index + 2]) / 255
                let high = max(r, g, b), low = min(r, g, b), light = (high + low) / 2, delta = high - low
                guard delta > 0, light > 0.08, light < 0.94 else { continue }
                let saturation = delta / (1 - abs(2 * light - 1))
                guard saturation > 0.14 else { continue }
                let component = high == r ? (g - b) / delta : high == g ? (b - r) / delta + 2 : (r - g) / delta + 4
                let hue = (component / 6 + 1).truncatingRemainder(dividingBy: 1)
                let band = Int(hue * 12)
                let weight = saturation * saturation * max(0.2, 1 - abs(light - 0.5) * 1.1)
                totals[band] += weight
                hues[band] += hue * weight
                saturations[band] += saturation * weight
                lightnesses[band] += light * weight
            }
            guard let band = totals.indices.max(by: { totals[$0] < totals[$1] }), totals[band] > 0.05 else { return nil }
            let weight = totals[band]
            let light = min(0.54, max(0.32, lightnesses[band] / weight))
            let saturation = min(0.78, max(0.38, saturations[band] / weight))
            let value = light + saturation * min(light, 1 - light)
            return UIColor(hue: hues[band] / weight, saturation: 2 * (1 - light / value), brightness: value, alpha: 1)
        }
    }
}

struct ArtlistCoverDeck: View {
    let list: Artlist
    let size: CGFloat
    let corner: CGFloat
    var picker = false
    @Environment(OnboardingStore.self) private var language

    var body: some View {
        let url = artlistCoverURL(list)
        ZStack(alignment: .top) {
            if list.workCount >= 3, !picker { stack(size - 24, corner: corner - 4, alpha: 0.15) }
            if list.workCount >= 2 { stack(size - 11, corner: corner - 2, alpha: 0.23).offset(y: picker ? 0 : 4) }
            ZStack {
                (picker ? Theme.v3Surface2 : .black.opacity(0.20))
                if let url {
                    PixivAsyncImage(url: url, showsProgress: false, placeholder: .clear).id(url)
                } else {
                    Image(systemName: "photo.on.rectangle.angled")
                        .font(.system(size: size * 0.32, weight: .medium))
                        .foregroundStyle(picker ? ArtlistPalette.accent.opacity(0.55) : .white.opacity(0.6))
                }
            }
            .frame(width: size, height: size)
            .clipShape(.rect(cornerRadius: corner))
            .overlay {
                RoundedRectangle(cornerRadius: corner).strokeBorder(.white.opacity(0.30), lineWidth: 1)
            }
            .overlay(alignment: .bottomTrailing) {
                if list.workCount > 0 || !picker {
                    PlazaText(value: list.workCount > 0 ? artlistMetric(list.workCount)
                              : ArtlistCopy(tag: language.activeTag).text("artlist_detail_public_tag"),
                              size: 10, weight: 700, color: .white)
                        .padding(.horizontal, 6).padding(.vertical, 2)
                        .background(Color(hex: 0x090D16).opacity(0.68), in: Capsule())
                        .padding(5)
                }
            }
            .shadow(color: .black.opacity(picker ? 0 : 0.24), radius: 4, y: 2)
            .offset(y: picker ? 4 : 8)
        }
        .frame(width: size, height: size + (picker ? 4 : 8), alignment: .top)
        .accessibilityHidden(true)
    }

    private func stack(_ side: CGFloat, corner: CGFloat, alpha: Double) -> some View {
        RoundedRectangle(cornerRadius: corner)
            .fill(picker ? ArtlistPalette.primary.opacity(0.15) : .white.opacity(alpha))
            .overlay { RoundedRectangle(cornerRadius: corner).strokeBorder(.white.opacity(0.18), lineWidth: 0.5) }
            .frame(width: side, height: side)
    }
}

struct ArtlistQuickAction: View {
    let owned: Bool
    let saved: Bool
    let busy: Bool
    var size: CGFloat = 34
    let action: () -> Void
    @Environment(OnboardingStore.self) private var language

    var body: some View {
        let selected = saved && !owned
        Button(action: action) {
            ZStack {
                Circle().fill(selected ? Color(hex: 0xF43F5E).opacity(0.3) : .white.opacity(0.18))
                Circle().strokeBorder(selected ? Color(hex: 0xFB7185).opacity(0.5) : .white.opacity(0.27), lineWidth: 0.5)
                if busy {
                    ProgressView().tint(.white).scaleEffect(0.65)
                } else {
                    Image(systemName: owned ? "photo.on.rectangle.angled" : saved ? "heart.fill" : "heart")
                        .font(.system(size: size / 2, weight: .medium))
                        .foregroundStyle(selected ? Color(hex: 0xFF6B81) : .white)
                }
            }
            .frame(width: size, height: size)
            .frame(width: 48, height: 48).contentShape(Rectangle())
        }
        .buttonStyle(PlazaPressStyle())
        .disabled(busy)
        .accessibilityLabel(language.t(owned ? .artlistEdit : saved ? .artlistCollected : .artlistCollect))
    }
}

struct ArtlistFilterPill: View {
    let title: String
    let selected: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            PlazaText(value: title, size: 13, weight: selected ? 600 : 500,
                      color: selected ? ArtlistPalette.accent : Theme.v3Text2)
                .lineLimit(1).fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, 14)
                .frame(minHeight: 34)
                .background(ArtlistPalette.primary.opacity(selected ? 0.20 : 0.08), in: Capsule())
                .overlay { Capsule().strokeBorder(ArtlistPalette.primary.opacity(selected ? 0.30 : 0.15), lineWidth: 0.5) }
                .frame(minHeight: 48).contentShape(Rectangle())
        }
        .buttonStyle(PlazaPressStyle())
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

struct ArtlistNote: View {
    let text: String
    var limit: Int? = 2
    var size: CGFloat = 13.5

    var body: some View {
        HStack(alignment: .top, spacing: 10) {
            PlazaText(value: text, size: size, color: Theme.v3Text2, lineHeight: size * 1.48)
                .lineLimit(limit)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 13)
        .overlay(alignment: .leading) {
            Capsule().fill(LinearGradient(colors: [ArtlistPalette.primary, ArtlistPalette.primary.opacity(0.45)], startPoint: .top, endPoint: .bottom))
                .frame(width: 3)
                .accessibilityHidden(true)
        }
    }
}


// Measure each horizontal shelf in the detail page's gesture coordinate space.
struct ArtlistHorizontalRails: PreferenceKey {
    static let space = "artlist-detail-tab-content"
    static let defaultValue: [CGRect] = []

    static func reduce(value: inout [CGRect], nextValue: () -> [CGRect]) {
        value += nextValue()
    }
}

extension View {
    func artlistHorizontalRail() -> some View {
        background {
            GeometryReader { geometry in
                Color.clear.preference(key: ArtlistHorizontalRails.self,
                                       value: [geometry.frame(in: .named(ArtlistHorizontalRails.space))])
            }
        }
    }
}
