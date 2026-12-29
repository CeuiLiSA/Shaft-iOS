import SwiftUI
import UIKit

extension View {
    /// Apply to the hierarchy containing the scrolling surface. The system
    /// decides when content under the bar needs edge protection.
    @ViewBuilder
    func nativeScrollEdges(_ edges: Edge.Set = .top) -> some View {
        if #available(iOS 26, *) {
            scrollEdgeEffectStyle(.soft, for: edges)
        } else {
            self
        }
    }

    /// Hosts custom controls in a system bar and gives the scroll view the
    /// bar's measured safe-area inset.
    @ViewBuilder
    func nativeScrollBar<Bar: View>(
        _ edge: VerticalEdge,
        showsEdgeEffect: Bool = true,
        @ViewBuilder content: () -> Bar
    ) -> some View {
        if #available(iOS 26, *) {
            let edges: Edge.Set = edge == .top ? .top : .bottom
            nativeScrollEdges(edges)
                .scrollEdgeEffectHidden(!showsEdgeEffect, for: edges)
                .safeAreaBar(edge: edge, spacing: 0, content: content)
        } else {
            safeAreaInset(edge: edge, spacing: 0, content: content)
        }
    }

    /// A full-bleed hero extends into the safe area, with the controls above it.
    @ViewBuilder
    func nativeHeroTopBar<Bar: View>(
        showsEdgeEffect: Bool = true,
        @ViewBuilder content: () -> Bar
    ) -> some View {
        if #available(iOS 26, *) {
            nativeScrollBar(.top, showsEdgeEffect: showsEdgeEffect, content: content)
        } else {
            overlay(alignment: .top, content: content)
        }
    }

    @ViewBuilder
    func nativeToolbarGlassCircle() -> some View {
        if #available(iOS 26, *) {
            glassEffect(.regular.interactive(), in: Circle())
        } else {
            background(.regularMaterial, in: Circle())
        }
    }

    @ViewBuilder
    func nativeScrollEdge(_ edge: UIRectEdge, binding: NativeScrollEdgeBinding) -> some View {
        if #available(iOS 26, *) {
            background(NativeScrollEdgeAnchor(edge: edge, binding: binding))
        } else {
            self
        }
    }
}

/// Connects independently hosted SwiftUI bars to a UIKit scroll view that the
/// page owns. Both sides register directly as their views are mounted.
@MainActor
final class NativeScrollEdgeBinding {
    weak var scrollView: UIScrollView? {
        didSet {
            guard scrollView !== oldValue else { return }
            top?.connect(to: scrollView)
            bottom?.connect(to: scrollView)
        }
    }

    fileprivate weak var top: NativeScrollEdgeHost?
    fileprivate weak var bottom: NativeScrollEdgeHost?
}

@MainActor
private class NativeScrollEdgeHost: UIView {
    func connect(to scrollView: UIScrollView?) {}
}

@available(iOS 26, *)
private struct NativeScrollEdgeAnchor: UIViewRepresentable {
    let edge: UIRectEdge
    let binding: NativeScrollEdgeBinding

    func makeUIView(context: Context) -> AnchorView {
        let view = AnchorView(edge: edge)
        if edge == .top { binding.top = view } else { binding.bottom = view }
        view.connect(to: binding.scrollView)
        return view
    }

    func updateUIView(_ view: AnchorView, context: Context) {
        view.connect(to: binding.scrollView)
    }

    static func dismantleUIView(_ view: AnchorView, coordinator: ()) {
        view.connect(to: nil)
    }

    final class AnchorView: NativeScrollEdgeHost {
        private let edgeInteraction = UIScrollEdgeElementContainerInteraction()

        init(edge: UIRectEdge) {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            edgeInteraction.edge = edge
        }

        @available(*, unavailable)
        required init?(coder: NSCoder) { fatalError() }

        override func connect(to scrollView: UIScrollView?) {
            guard edgeInteraction.scrollView !== scrollView else { return }
            if edgeInteraction.view === self { removeInteraction(edgeInteraction) }
            edgeInteraction.scrollView = scrollView
            guard let scrollView else { return }
            let effect = edgeInteraction.edge == .top ? scrollView.topEdgeEffect : scrollView.bottomEdgeEffect
            effect.style = .soft
            effect.isHidden = false
            addInteraction(edgeInteraction)
        }
    }
}

#if DEBUG
import CryptoKit

/// Offline fixture for checking the two full-bleed detail screens on simulator.
struct ScrollEdgePreview: View {
    private let work: Illust
    private let pagerWorks: [Illust]
    private let artist: UserProfileViewModel
    private let language = OnboardingStore()
    private let dark = ProcessInfo.processInfo.arguments.contains("--scroll-edge-dark")

    init() {
        let url = URL(string: "https://preview.invalid/scroll-edge.png")!
        let image = UIGraphicsImageRenderer(size: CGSize(width: 500, height: 750)).image { context in
            for row in 0..<30 {
                for column in 0..<20 {
                    let color = [UIColor.black, .white, .systemPink, .systemCyan][(row + column) % 4]
                    context.cgContext.setFillColor(color.cgColor)
                    context.fill(CGRect(x: column * 25, y: row * 25, width: 25, height: 25))
                }
            }
        }
        let digest = SHA256.hash(data: Data(url.absoluteString.utf8))
            .map { String(format: "%02x", $0) }.joined()
        let directory = URL.cachesDirectory.appendingPathComponent("OriginalImages", isDirectory: true)
        try? FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try? image.pngData()?.write(to: directory.appendingPathComponent(digest + ".png"), options: .atomic)
        let urls = ImageUrls(url: url.absoluteString, large: url.absoluteString, medium: url.absoluteString,
                             original: url.absoluteString, small: nil, squareMedium: url.absoluteString,
                             px170x170: nil, px50x50: nil)
        // Keep fixture IDs outside Pixiv's ID space so a signed-in simulator
        // cannot replace the preview content with live data during a test.
        let user = PixivUser(id: -42, name: "Preview Artist", account: "preview", profileImageUrls: urls, isFollowed: false)
        func illustration(id: Int64, title: String = "Preview Artwork") -> Illust {
            Illust(id: id, title: title, caption: String(repeating: "Illustration details. ", count: 24),
                   type: "illust", imageUrls: urls, user: user, tags: [Tag(name: "Artwork", translatedName: nil)],
                   pageCount: 1, width: 500, height: 750, totalBookmarks: 123, totalView: 4321,
                   isBookmarked: false, createDate: "2026-11-27T00:00:00+00:00",
                   metaSinglePage: MetaSinglePage(originalImageUrl: url.absoluteString), metaPages: nil,
                   series: nil, xRestrict: 0, illustAIType: 0)
        }
        work = illustration(id: -43)
        pagerWorks = [
            illustration(id: -61, title: "Pager Work 1"),
            illustration(id: -62, title: "Pager Work 2"),
            illustration(id: -63, title: "Pager Work 3"),
        ]
        artist = UserProfileViewModel(userId: user.id)
        artist.user = user
        artist.tabs = [.illust, .manga, .info]
        for feed in [artist.illustFeed, artist.mangaFeed] {
            feed.illusts = (-55 ... -43).map { illustration(id: $0) }
        }
    }

    var body: some View {
        NavigationStack {
            List {
                NavigationLink("Artwork") {
                    IllustDetailView(illust: work)
                        .background(SwipeBackEnabler())
                }
                NavigationLink("Artist") {
                    UserProfileView(preview: artist)
                        .background(SwipeBackEnabler())
                }
                NavigationLink("TabPager") {
                    ScrollEdgeTabPagerFixture(works: pagerWorks, initial: pagerWorks[1].id)
                }
                NavigationLink("DetailPager") {
                    IllustDetailPagerView(illusts: pagerWorks, initialIndex: 1)
                        .toolbar(.hidden, for: .tabBar)
                        .background(SwipeBackEnabler())
                }
                ForEach(0..<30) { row in
                    Text("Row \(row)").frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                }
            }
            .navigationTitle("Scroll edge")
            .navigationBarTitleDisplayMode(.inline)
        }
        .environment(language)
        .preferredColorScheme(dark ? .dark : .light)
    }
}

private struct ScrollEdgeTabPagerFixture: View {
    let works: [Illust]
    @State var selected: Int64

    init(works: [Illust], initial: Int64) {
        self.works = works
        _selected = State(initialValue: initial)
    }

    var body: some View {
        TabView(selection: $selected) {
            ForEach(works) { work in
                IllustDetailView(illust: work)
                    .tag(work.id)
            }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .ignoresSafeArea(.container, edges: .top)
        .toolbar(.hidden, for: .navigationBar)
        .toolbar(.hidden, for: .tabBar)
        .background(SwipeBackEnabler())
    }
}
#endif
