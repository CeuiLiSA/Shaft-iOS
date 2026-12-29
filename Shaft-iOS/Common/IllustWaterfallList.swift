import SwiftUI

extension Illust {
    var imageAspectRatio: Double {
        max(Double(width ?? 1), 1) / max(Double(height ?? 1), 1)
    }
    /// Waterfall cell image height in column-width units — parity with
    /// upstream `IAdapter` (`MIN_HEIGHT_RATIO = 0.6`, `MAX_HEIGHT_RATIO = 2.0`):
    /// only extreme tall/flat illusts are clamped (the cell's `.fill` image
    /// center-crops them); everything else renders its exact aspect ratio.
    var waterfallImageHeightRatio: Double {
        let w = max(Double(width ?? 1), 1)
        let h = max(Double(height ?? 1), 1)
        return min(max(h / w, 0.6), 2.0)
    }

}

/// Reusable two-column waterfall illust list with built-in loading / error /
/// pull-to-refresh / load-more wiring. Each cell pushes the full `Illust`
/// (value-based navigation → instant detail render) onto the nearest navigation
/// stack and exposes the upstream card long-press menu (`IllustCardMenuItems`).
struct IllustWaterfallList: View {
    let illusts: [Illust]
    let isLoading: Bool
    let errorMessage: String?
    let onRefresh: () async -> Void
    let onLoadMore: (() async -> Void)?
    let hasMore: Bool
    /// When true the caller already applied mute / R-18 filtering (e.g. search,
    /// whose per-search R-18 mode governs) — skip the built-in `mute.filter`.
    let prefiltered: Bool
    let rankFooter: RankPreviewFooter?
    let paginationID: Int?

    @State private var mute = MuteStore.shared
    @Environment(OnboardingStore.self) private var l10n

    init(
        illusts: [Illust],
        isLoading: Bool,
        errorMessage: String?,
        onRefresh: @escaping () async -> Void,
        onLoadMore: (() async -> Void)? = nil,
        hasMore: Bool = false,
        prefiltered: Bool = false,
        rankFooter: RankPreviewFooter? = nil,
        paginationID: Int? = nil
    ) {
        self.illusts = illusts
        self.isLoading = isLoading
        self.errorMessage = errorMessage
        self.onRefresh = onRefresh
        self.onLoadMore = onLoadMore
        self.hasMore = hasMore
        self.prefiltered = prefiltered
        self.rankFooter = rankFooter
        self.paginationID = paginationID
    }

    var body: some View {
        let visible = prefiltered ? illusts : mute.filter(illusts)
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 12) {
                if illusts.isEmpty, let err = errorMessage {
                    InlineError(message: err) { Task { await onRefresh() } }
                        .padding(.horizontal, 12)
                } else if visible.isEmpty, isLoading {
                    // Initial load — masonry skeleton (普通列表 vs 瀑布流: this is
                    // the waterfall variant). Load-more keeps the spinner below.
                    WaterfallSkeleton(columns: mute.waterfallColumns)
                }
                if !visible.isEmpty {
                    let indexById = Dictionary(visible.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { first, _ in first })
                    WaterfallGrid(
                        items: visible,
                        columns: mute.waterfallColumns,
                        spacing: 8,
                        estimatedRelativeHeight: { $0.waterfallImageHeightRatio },
                        aspectRatio: { $0.imageAspectRatio }
                    ) { illust in
                        let idx = indexById[illust.id] ?? 0
                        NavigationLink(value: IllustDetailPagerRoute(illusts: visible, initialIndex: idx)) {
                            IllustWaterfallCell(illust: illust)
                        }
                        .buttonStyle(.plain)
                        .contextMenu {
                            IllustCardMenuItems(illust: illust) { visible }
                        }
                    }
                    .padding(.horizontal, 8)
                }
                if let rankFooter { rankFooter }
                if isLoading, !illusts.isEmpty {
                    ProgressView().frame(maxWidth: .infinity).padding()
                } else if hasMore, !illusts.isEmpty {
                    if let paginationID {
                        Color.clear.frame(height: 40)
                            .task(id: paginationID) { await onLoadMore?() }
                    } else {
                        Color.clear.frame(height: 40)
                            .onAppear { Task { await onLoadMore?() } }
                    }
                }
            }
            .padding(.vertical, 8)
        }
        .preserveIllustScrollPosition()
        .refreshable { await onRefresh() }
        .scrollEdgeFeedback()
        .cardMenuHost()
    }
}

/// Image-only waterfall cell — upstream `cell_illust_card` parity: no title or
/// author label, page-count badge top-right, bookmark heart bottom-right.
struct IllustWaterfallCell: View {
    let illust: Illust
    @State private var mute = MuteStore.shared
    @State private var settings = AppSettingsStore.shared

    var body: some View {
        PixivAsyncImage(url: imageURL)
            .aspectRatio(displayAspect, contentMode: .fit)
            // "屏蔽此作品": the card stays in place under a blur; a tap lifts
            // the mute instead of opening the work (upstream `unmuteOr`).
            .overlay {
                if mute.isIllustMuted(illust.id) {
                    CardSpoilerMask { mute.setIllustMuted(illust.id, false) }
                }
            }
            .clipShape(.rect(cornerRadius: 6))
            .modifier(FollowedAuthorMark(author: illust.user, alignment: .bottomLeading))
            .overlay(alignment: .topTrailing) {
                if (illust.pageCount ?? 1) > 1 {
                    Label("\(illust.pageCount ?? 1)", systemImage: "square.on.square")
                        .font(.caption2.bold())
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: .capsule)
                        .foregroundStyle(.white)
                        .padding(6)
                }
            }
            .overlay(alignment: .bottomTrailing) {
                if settings.showIllustCardBookmarkButton {
                    WaterfallBookmarkButton(illust: illust)
                }
            }
            .overlay(alignment: .topLeading) {
                // shaft-api-v2 trending "▲ N" pill — only set on 当前最热 / 站长推荐.
                if let label = TrendingScore.label(illust.trendingScore) {
                    Text(label)
                        .font(.caption2.bold())
                        .padding(.horizontal, 5).padding(.vertical, 2)
                        .background(.black.opacity(0.55), in: .capsule)
                        .foregroundStyle(.white)
                        .padding(6)
                }
            }
    }

    private var displayAspect: CGFloat {
        switch IllustListLayout.current {
        case .grid: return 1
        case .justified: return CGFloat(min(max(illust.imageAspectRatio, 0.2), 5))
        case .single: return CGFloat(illust.imageAspectRatio)
        case .masonry: return 1 / CGFloat(illust.waterfallImageHeightRatio)
        }
    }

    private var imageURL: URL? {
        // `large` (not `medium`) so the cache entry is shared with the detail
        // hero, which shows this same URL instantly before fetching the original.
        let s = illust.imageUrls?.large
            ?? illust.imageUrls?.medium
            ?? illust.imageUrls?.squareMedium
        return s.flatMap(URL.init(string:))
    }
}

/// Bottom-right heart on every waterfall cell — upstream `cell_illust_card`'s
/// `ProgressImageButton`: an always-filled heart, white when not bookmarked and
/// red when bookmarked. Resolves and toggles through `InteractionStore`, so the
/// state always matches the detail page and every other surface in the app.
///
/// Inner `Button` inside the cell's `NavigationLink` label: in a ScrollView the
/// innermost control wins the tap, so the heart toggles without pushing detail.
private struct WaterfallBookmarkButton: View {
    let illust: Illust
    @State private var store = InteractionStore.shared

    var body: some View {
        let bookmarked = store.isBookmarked(illust)
        Button {
            Task {
                try? await store.toggleBookmark(illust)
            }
        } label: {
            Image(systemName: "heart.fill")
                .font(.system(size: 22))
                .foregroundStyle(bookmarked ? Theme.v3Bookmarked : .white)
                .bookmarkBounce(bookmarked)
                .shadow(color: .black.opacity(0.35), radius: 3)
                .frame(width: 44, height: 44)
                .contentShape(.rect)
        }
        .buttonStyle(.bookmark)
        .disabled(store.bookmarkBusy.contains(illust.id))
    }
}

/// Context-menu items used on illust cells across the app — share, copy URL,
/// open in browser, and mute artist (writes to the local MuteStore).
struct IllustCellContextMenuItems: View {
    let illust: Illust
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.openURL) private var openURL

    private var pixivURL: URL {
        URL(string: "https://www.pixiv.net/artworks/\(illust.id)")!
    }

    var body: some View {
        ShareLink(item: pixivURL) {
            Label(l10n.t(.actionShare), systemImage: "square.and.arrow.up")
        }
        Button {
            UIPasteboard.general.string = pixivURL.absoluteString
        } label: {
            Label(l10n.t(.actionCopyLink), systemImage: "doc.on.doc")
        }
        Button {
            openURL(pixivURL)
        } label: {
            Label(l10n.t(.actionOpenInBrowser), systemImage: "safari")
        }
        if let user = illust.user {
            Divider()
            Button(role: .destructive) {
                MuteStore.shared.toggleUser(user.id)
            } label: {
                Label(l10n.t(.actionMuteArtist), systemImage: "speaker.slash")
            }
        }
    }
}

struct InlineError: View {
    let message: String
    let retry: () -> Void
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        HStack {
            Image(systemName: "exclamationmark.triangle.fill")
                .foregroundStyle(.orange)
            Text(message)
                .font(.footnote)
                .lineLimit(3)
            Spacer()
            Button(l10n.t(.actionRetry), action: retry)
                .buttonStyle(.bordered)
                .controlSize(.small)
        }
        .padding(10)
        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 8))
    }
}


@MainActor @Observable
final class FollowedAuthorSnapshot {
    static let shared = FollowedAuthorSnapshot()
    private(set) var owner: Int64 = 0
    private(set) var ids: Set<Int64> = []

    func refresh(owner uid: Int64, enabled: Bool) async {
        if owner != uid || !enabled { owner = uid; ids = [] }
        guard enabled, uid > 0 else { return }
        do { try await Task.sleep(for: .milliseconds(250)) } catch { return }
        let publicShelf = BookmarkShelf(ownerUid: uid, contentType: .user, restrict: .public)
        let privateShelf = publicShelf.with(restrict: .private)
        let query = SQLQuery(sql: "SELECT targetId FROM \(BookmarkMirrorQuery.rowsTable) WHERE shelfKey IN (?, ?)",
                             args: [.text(publicShelf.key), .text(privateShelf.key)])
        let keys = try? await BookmarkMirrorDatabase.shared.rawTargetIDs(query)
        guard !Task.isCancelled, owner == uid, InteractionStore.shared.ownerUid == uid else { return }
        if let keys { ids = Set(keys) }
    }
}

private struct TrustWorkFollowField: EnvironmentKey {
    static let defaultValue = true
}

extension EnvironmentValues {
    var trustWorkFollowField: Bool {
        get { self[TrustWorkFollowField.self] }
        set { self[TrustWorkFollowField.self] = newValue }
    }
}

struct FollowedAuthorMark: ViewModifier {
    let author: PixivUser?
    let alignment: Alignment
    @State private var settings = AppSettingsStore.shared
    @State private var snapshot = FollowedAuthorSnapshot.shared
    @State private var interactions = InteractionStore.shared
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.trustWorkFollowField) private var trustWorkField

    func body(content: Content) -> some View {
        let owner = interactions.ownerUid
        let id = author?.id ?? 0
        let known = interactions.knownFollowState(id) ?? (trustWorkField ? author?.isFollowed : nil)
        let followed = settings.showFollowedAuthorBadge && owner > 0 && id > 0 && owner != id &&
            (known ?? (snapshot.owner == owner && snapshot.ids.contains(id)))
        return content
            .overlay {
                if followed {
                    RoundedRectangle(cornerRadius: 6).strokeBorder(.tint, lineWidth: 2).allowsHitTesting(false)
                }
            }
            .overlay(alignment: alignment) {
                if followed {
                    Label(PlazaCopy(tag: l10n.activeTag).text("illust_badge_followed"), systemImage: "person.fill.checkmark")
                        .font(.caption2.weight(.semibold)).padding(5)
                        .foregroundStyle(.white).background(.black.opacity(0.65), in: .capsule)
                        .padding(4).allowsHitTesting(false)
                }
            }
    }
}
