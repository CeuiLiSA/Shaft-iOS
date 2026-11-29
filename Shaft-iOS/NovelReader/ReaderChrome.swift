import SwiftUI

struct NovelReadingProgressBadge: View {
    let novel: Novel
    var compact = false
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var progress = ReaderProgressStore.shared
    @State private var mute = MuteStore.shared
    @ScaledMetric(relativeTo: .caption2) private var ringSize = 12.5

    var body: some View {
        if !mute.isNovelMuted(novel.id),
           let percent = progress.readingPercent(novelId: novel.id, textLength: novel.textLength) {
            badge(percent)
        }
    }

    private func badge(_ percent: Int) -> some View {
        let done = percent == 100
        let dark = colorScheme == .dark
        let tint = done ? Theme.v3Green : Theme.brand
        let foreground: Color = compact ? .white
            : done ? Color(light: 0x075848, dark: 0x73F0CE) : Theme.v3TextAccent
        let fraction = CGFloat(percent) / 100
        let label = l10n.t(done ? .novelReadingDone : .novelReadingProgress)
        return HStack(spacing: compact ? 4 : 5.5) {
            if done {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: compact ? ringSize * 0.84 : ringSize, weight: .semibold))
                    .foregroundStyle(compact ? Theme.v3Green : foreground)
            } else {
                ZStack {
                    Circle().strokeBorder(foreground.opacity(0.23), lineWidth: 1.5)
                    Circle().trim(from: 0, to: fraction)
                        .stroke(foreground, style: StrokeStyle(lineWidth: 1.5, lineCap: .round))
                        .rotationEffect(.degrees(-90))
                }
                .frame(width: compact ? ringSize * 0.84 : ringSize, height: compact ? ringSize * 0.84 : ringSize)
            }
            if !compact {
                Text(label).font(.system(.caption2, weight: .medium)).lineLimit(1)
                Spacer(minLength: 5)
            }
            Text((Double(percent) / 100).formatted(.percent.locale(l10n.currentLocale)))
                .font(.montserratBold(compact ? 10 : 11, relativeTo: .caption2))
                .monospacedDigit()
                .lineLimit(1)
        }
        .foregroundStyle(foreground)
        .padding(.leading, compact ? 6.5 : 8)
        .padding(.trailing, compact ? 7.5 : 9.5)
        .padding(.vertical, compact ? 3 : 4)
        .frame(minHeight: compact ? 20 : 24)
        .background {
            GeometryReader { proxy in
                ZStack(alignment: .leading) {
                    (compact ? Color.black.opacity(0.56) : tint.opacity(dark ? 0.12 : 0.07))
                    LinearGradient(colors: [tint.opacity(dark ? 0.15 : 0.09), tint.opacity(dark ? 0.27 : 0.16)],
                                   startPoint: .leading, endPoint: .trailing)
                        .frame(width: proxy.size.width * fraction)
                    if !compact {
                        VStack {
                            Spacer()
                            LinearGradient(colors: [tint.opacity(0.33), tint.opacity(0.75)],
                                           startPoint: .leading, endPoint: .trailing)
                                .frame(width: proxy.size.width * fraction, height: 2)
                        }
                    }
                }
                .clipShape(.capsule)
            }
        }
        .overlay(Capsule().strokeBorder((compact ? Color.white : tint).opacity(0.18), lineWidth: 0.75))
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.24), value: percent)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(done ? l10n.t(.novelReadingDoneAccessibility) : String(format: l10n.t(.novelReadingProgressAccessibility), percent))
    }
}

// Reader chrome — 1:1 port of layout_reader_top_bar / layout_reader_bottom_bar
// / layout_reader_search_overlay: top bar
// 56pt (back / title / annotations / bookmark / more), bottom bar = 48pt
// progress row + 56pt button row (series·chapters·settings·day-night·search·
// more), search overlay with regex toggle and hit counter. The host animates
// show/hide at 220 ms (upstream ReaderChrome).

struct ReaderTopBar: View {
    let title: String
    let isBookmarked: Bool
    let bookmarkBusy: Bool
    var onBack: () -> Void
    var onAnnotations: () -> Void
    var onBookmark: () -> Void
    var onMore: () -> Void
    var ink: Color = .white
    var showsPixivBookmark = true

    var body: some View {
        HStack(spacing: 0) {
            barButton("chevron.left", action: onBack)
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(ink)
                .lineLimit(1)
                .truncationMode(.tail)
                .frame(maxWidth: .infinity)
            barButton("highlighter", action: onAnnotations)
            if showsPixivBookmark {
                barButton(isBookmarked ? "heart.fill" : "heart",
                          tint: isBookmarked ? Color(hex: 0xFA3A3A) : ink,
                          action: onBookmark)
                    .disabled(bookmarkBusy)
            }
            barButton("ellipsis", action: onMore)
        }
        .padding(.horizontal, 4)
        .frame(height: 56)
    }

    private func barButton(_ symbol: String, tint: Color? = nil, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(tint ?? ink)
                .frame(width: 48, height: 48)
                .contentShape(.rect)
        }
    }
}

struct ReaderBottomBar: View {
    @Environment(OnboardingStore.self) private var l10n

    /// Paged mode: 0-based current page + total; scroll mode: fraction 0…1.
    let isVertical: Bool
    let currentPage: Int
    let totalPages: Int
    let scrollFraction: Double
    let isDarkTheme: Bool
    let hasSeries: Bool

    var onPrevChapter: () -> Void
    var onNextChapter: () -> Void
    var onSeekCommit: (Int) -> Void
    var onScrollSeekCommit: (Double) -> Void
    var onChapters: () -> Void
    var onSeries: () -> Void
    var onSettings: () -> Void
    var onThemeToggle: () -> Void
    var onSearch: () -> Void
    var onMore: () -> Void
    var ink: Color = .white

    @State private var dragValue: Double?

    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 4) {
                rowButton("backward.end", size: 40, action: onPrevChapter)
                slider
                Text(progressLabel)
                    .font(.system(size: 12, weight: .semibold).monospacedDigit())
                    .foregroundStyle(ink.opacity(0.8))
                    .frame(minWidth: 72)
                rowButton("forward.end", size: 40, action: onNextChapter)
            }
            .padding(.horizontal, 8)
            .frame(height: 48)

            HStack(spacing: 0) {
                if hasSeries {
                    menuButton("books.vertical", l10n.t(.nrBtnSeries), action: onSeries)
                }
                menuButton("list.bullet", l10n.t(.nrBtnChapters), action: onChapters)
                menuButton("textformat.size", l10n.t(.nrBtnSettings), action: onSettings)
                menuButton(isDarkTheme ? "sun.max" : "moon",
                           l10n.t(isDarkTheme ? .nrBtnThemeDay : .nrBtnThemeNight),
                           action: onThemeToggle)
                menuButton("magnifyingglass", l10n.t(.nrBtnSearch), action: onSearch)
                menuButton("ellipsis.circle", l10n.t(.nrBtnMore), action: onMore)
            }
            .frame(height: 56)
        }
    }

    private var progressLabel: String {
        if isVertical {
            let f = dragValue ?? scrollFraction
            return "\(ReaderProgressStore.Progress.scrollPercent(for: f))%"
        }
        guard totalPages > 0 else { return l10n.t(.nrProgressEmpty) }
        let page = dragValue.map { Int($0.rounded()) } ?? currentPage
        return "\(page + 1) / \(totalPages)"
    }

    private var slider: some View {
        let range: ClosedRange<Double> = isVertical ? 0...1 : 0...Double(max(totalPages - 1, 1))
        let bound = Binding<Double>(
            get: { dragValue ?? (isVertical ? scrollFraction : Double(currentPage)) },
            set: { dragValue = $0 }
        )
        return Slider(value: bound, in: range) { editing in
            if !editing, let v = dragValue {
                if isVertical {
                    onScrollSeekCommit(v)
                } else {
                    onSeekCommit(Int(v.rounded()))
                }
                dragValue = nil
            }
        }
        .tint(ink)
        .disabled(!isVertical && totalPages <= 1)
    }

    private func rowButton(_ symbol: String, size: CGFloat, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(ink)
                .frame(width: size, height: size)
                .contentShape(.rect)
        }
    }

    private func menuButton(_ symbol: String, _ label: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 4) {
                Image(systemName: symbol)
                    .font(.system(size: 17, weight: .medium))
                Text(label)
                    .font(.system(size: 10))
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
        }
    }
}

struct ReaderSearchOverlayBar: View {
    @Environment(OnboardingStore.self) private var l10n

    @Binding var query: String
    let currentIndex: Int
    let total: Int
    let searching: Bool
    @Binding var regexEnabled: Bool
    var onSubmit: () -> Void
    var onPrev: () -> Void
    var onNext: () -> Void
    var onList: () -> Void
    var onClose: () -> Void
    var ink: Color = .white

    @FocusState private var focused: Bool

    var body: some View {
        HStack(spacing: 0) {
            Button(action: onClose) {
                Image(systemName: "chevron.left")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(ink)
                    .frame(width: 44, height: 44)
            }
            TextField("", text: $query, prompt: Text(l10n.t(.nrSearchHint)).foregroundStyle(ink.opacity(0.53)))
                .font(.system(size: 15))
                .foregroundStyle(ink)
                .tint(ink)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .focused($focused)
                .onSubmit(onSubmit)
                .frame(maxWidth: .infinity)
            Text(countLabel)
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(ink.opacity(0.8))
                .frame(minWidth: 56)
            if total > 0 {
                Button(action: onList) {
                    Image(systemName: "list.bullet")
                        .font(.system(size: 15))
                        .foregroundStyle(ink)
                        .frame(width: 40, height: 44)
                }
            }
            Button(action: onPrev) {
                Image(systemName: "chevron.up")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ink)
                    .frame(width: 40, height: 44)
            }
            Button(action: onNext) {
                Image(systemName: "chevron.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(ink)
                    .frame(width: 40, height: 44)
            }
            Button {
                regexEnabled.toggle()
            } label: {
                Text(l10n.t(.nrSearchRegex))
                    .font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(ink)
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                    .background(
                        regexEnabled ? Color(hex: 0x5B6EFF) : ink.opacity(0.2),
                        in: .rect(cornerRadius: 4)
                    )
            }
            .padding(.trailing, 8)
        }
        .frame(minHeight: 56)
        .onAppear { focused = true }
    }

    private var countLabel: String {
        if searching { return "…" }
        if query.isEmpty { return "" }
        if total == 0 { return l10n.t(.nrSearchNoResult) }
        return "\(currentIndex + 1) / \(total)"
    }
}

/// The vertical reader owns a UIKit scroll view. Paged reading uses its
/// stationary control surface.
struct ReaderChromeEdge: ViewModifier {
    let edge: UIRectEdge
    let binding: NativeScrollEdgeBinding?

    func body(content: Content) -> some View {
        if let binding {
            content.nativeScrollEdge(edge, binding: binding)
        } else {
            content.background(Color.black.opacity(0.7))
        }
    }
}
