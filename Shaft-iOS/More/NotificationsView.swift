import SwiftUI

// MARK: - View models

@MainActor
@Observable
final class NotificationListVM {
    /// nil = top-level list; non-nil = view-more drill-in for that group head.
    let viewMoreId: Int64?
    var items: [NotificationItem] = []
    var nextUrl: String?
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?

    @ObservationIgnored private let api: PixivAPI

    init(viewMoreId: Int64? = nil) {
        self.viewMoreId = viewMoreId
        self.api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
    }

    func loadIfNeeded() async { if items.isEmpty { await load() } }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let r: NotificationListResponse
            if let id = viewMoreId {
                r = try await api.notificationViewMore(id)
            } else {
                r = try await api.notificationList()
            }
            items = r.notifications
            nextUrl = r.nextUrl
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard let url = nextUrl, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let r: NotificationListResponse = try? await api.nextPage(url) {
            items.append(contentsOf: r.notifications)
            nextUrl = r.nextUrl
        }
    }
}

@MainActor
@Observable
final class InfoLatestVM {
    var categories: [CategorizedInfo] = []
    var isLoading = false
    var errorMessage: String?

    @ObservationIgnored private let api: PixivAPI

    init() {
        self.api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
    }

    func loadIfNeeded() async { if categories.isEmpty { await load() } }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            categories = try await api.infoLatest().categorizedInfos
        } catch {
            errorMessage = error.localizedDescription
        }
    }
}

@MainActor
@Observable
final class InfoCategoryVM {
    let categoryId: Int
    var items: [InfoItem] = []
    var nextUrl: String?
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?

    @ObservationIgnored private let api: PixivAPI

    init(categoryId: Int) {
        self.categoryId = categoryId
        self.api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
    }

    func loadIfNeeded() async { if items.isEmpty { await load() } }

    func load() async {
        isLoading = true
        errorMessage = nil
        defer { isLoading = false }
        do {
            let r = try await api.infoList(categoryId: categoryId)
            items = r.categorizedInfo?.infoList ?? []
            nextUrl = r.nextUrl
        } catch {
            errorMessage = error.localizedDescription
        }
    }

    func loadMore() async {
        guard let url = nextUrl, !isLoadingMore else { return }
        isLoadingMore = true
        defer { isLoadingMore = false }
        if let r: InfoListResponse = try? await api.nextPage(url) {
            items.append(contentsOf: r.categorizedInfo?.infoList ?? [])
            nextUrl = r.nextUrl
        }
    }
}

// MARK: - Notifications + announcements pager

/// Shaft `NotificationPagerFragment`: two tabs — 通知 (activity notifications)
/// and 公告 (official announcements).
struct NotificationsView: View {
    private enum Tab: Hashable { case community, notifications, info }
    @State private var tab: Tab
    @State private var community = CommunityState.shared
    // VMs live here, not in the switched-out child pages — flipping the
    // segmented control must keep loaded items and pagination (same pattern
    // as WatchlistView).
    @State private var listVM = NotificationListVM()
    @State private var infoVM = InfoLatestVM()
    @Environment(OnboardingStore.self) private var l10n

    init(showCommunity: Bool = false) {
        _tab = State(initialValue: showCommunity ? .community : .notifications)
    }

    var body: some View {
        Group {
            switch tab {
            case .community: CommunityInboxView(embedded: true)
            case .notifications: NotificationListPage(vm: listVM)
            case .info: InfoLatestPage(vm: infoVM)
            }
        }
        .nativeScrollBar(.top) {
            Picker("", selection: $tab) {
                if plazaCurrentUID() > 0 {
                    let label = PlazaCopy(tag: l10n.activeTag).text("community_notif_tab_title")
                    let count = community.unread?.count(.all) ?? 0
                    Text(count > 0 ? "\(label) \(count.formatted())" : label).tag(Tab.community)
                }
                Text(l10n.t(.notificationsTab)).tag(Tab.notifications)
                Text(l10n.t(.notificationsInfoTab)).tag(Tab.info)
            }
            .pickerStyle(.segmented)
            .padding(.horizontal, 16)
            .padding(.vertical, 8)
        }
        .task { await community.refreshUnread(plazaCurrentUID()) }
        .navigationTitle(l10n.t(.notificationsTitle))
        .navigationBarTitleDisplayMode(.inline)
    }
}

private struct NotificationListPage: View {
    @Bindable var vm: NotificationListVM
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        NotificationList(vm: vm)
            .overlay {
                if vm.isLoading && vm.items.isEmpty {
                    RowSkeletonList(count: 8) { AvatarRowSkeleton() }
                } else if vm.items.isEmpty, let err = vm.errorMessage {
                    InlineError(message: err) { Task { await vm.load() } }.padding()
                } else if vm.items.isEmpty && !vm.isLoading {
                    ContentUnavailableView(l10n.t(.nothingHere), systemImage: "bell")
                }
            }
            .refreshable { await vm.load() }
            .task { await vm.loadIfNeeded() }
    }
}

/// Drill-in for a grouped notification's full sub-list (`view_more`).
struct NotificationViewMoreView: View {
    let title: String
    @State private var vm: NotificationListVM
    @Environment(OnboardingStore.self) private var l10n

    init(notificationId: Int64, title: String) {
        self.title = title
        _vm = State(wrappedValue: NotificationListVM(viewMoreId: notificationId))
    }

    var body: some View {
        NotificationList(vm: vm)
            .overlay {
                if vm.isLoading && vm.items.isEmpty {
                    RowSkeletonList(count: 8) { AvatarRowSkeleton() }
                } else if vm.items.isEmpty, let err = vm.errorMessage {
                    InlineError(message: err) { Task { await vm.load() } }.padding()
                }
            }
            .refreshable { await vm.load() }
            .task { await vm.loadIfNeeded() }
            .navigationTitle(title.isEmpty ? l10n.t(.notificationsTitle) : title)
            .navigationBarTitleDisplayMode(.inline)
    }
}

private struct NotificationList: View {
    @Bindable var vm: NotificationListVM

    var body: some View {
        ScrollView {
            LazyVStack(spacing: 0) {
                ForEach(vm.items) { item in
                    NotificationCell(item: item)
                    Divider().padding(.leading, 64)
                }
                if vm.nextUrl != nil, !vm.items.isEmpty {
                    Color.clear
                        .frame(height: 40)
                        .onAppear { Task { await vm.loadMore() } }
                }
            }
        }
    }
}

private struct NotificationCell: View {
    let item: NotificationItem
    @Environment(\.openURL) private var openExternal
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            row
            // Group heads carry a server-titled chip (e.g. "有新粉丝") that
            // expands to the full sub-list.
            if let more = item.viewMore, let title = more.title, item.id > 0 {
                NavigationLink(value: AppRoute.notificationViewMore(notificationId: item.id, title: title)) {
                    HStack(spacing: 4) {
                        Text(title)
                        Image(systemName: "chevron.right").font(.caption2)
                    }
                    .font(.caption.bold())
                    .padding(.horizontal, 10).padding(.vertical, 5)
                    .background(Color(.secondarySystemBackground), in: .capsule)
                }
                .buttonStyle(.plain)
                .padding(.leading, 52)
            }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 10)
        .contentShape(.rect)
        .background(alignment: .leading) {
            if isUnread {
                Rectangle().fill(.tint).frame(width: 3)
            }
        }
    }

    @ViewBuilder
    private var row: some View {
        let content = HStack(alignment: .top, spacing: 12) {
            PixivAsyncImage(url: avatarURL)
                .frame(width: 40, height: 40)
                .clipShape(.circle)
                .background(Color(.secondarySystemBackground), in: .circle)
            VStack(alignment: .leading, spacing: 3) {
                Text(Self.boldHTML(item.content?.text ?? ""))
                    .font(.subheadline)
                    .multilineTextAlignment(.leading)
                let ago = V3Date.relative(item.createdDatetime)
                if !ago.isEmpty {
                    Text(ago).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let thumb = thumbURL {
                PixivAsyncImage(url: thumb)
                    .frame(width: 44, height: 44)
                    .clipShape(.rect(cornerRadius: 6))
            }
        }
        .foregroundStyle(.primary)

        if let route = targetRoute {
            NavigationLink(value: route) { content }.buttonStyle(.plain)
        } else if let url = httpTarget {
            Button { openExternal(url) } label: { content }.buttonStyle(.plain)
        } else {
            content
        }
    }

    private var isUnread: Bool {
        item.isRead == false || item.viewMore?.unreadExists == true
    }

    /// Prefer the work thumbnail, fall back to the avatar icon — mirrors
    /// Shaft `NotificationViewHolder`.
    private var avatarURL: URL? {
        (item.content?.leftImage ?? item.content?.leftIcon).flatMap(URL.init(string:))
    }

    private var thumbURL: URL? {
        (item.content?.rightImage ?? item.content?.rightIcon).flatMap(URL.init(string:))
    }

    /// `target_url` is always a `pixiv://` scheme — strict resolver, unknown
    /// types stay inert (upstream `NotificationTargetRouter` parity).
    private var targetRoute: AppRoute? {
        PixivDeepLink.route(for: item.targetUrl)
    }

    private var httpTarget: URL? {
        guard let t = item.targetUrl, t.lowercased().hasPrefix("http") else { return nil }
        return URL(string: t)
    }

    /// Server text is HTML with the user name in `<b>` — bold exactly those
    /// segments, everything else rendered literally (no markdown parsing:
    /// user names with `*`/`[]()` must not be interpreted). Tag stripping and
    /// entity decoding delegate to `V3Caption.plain`.
    static func boldHTML(_ html: String) -> AttributedString {
        var result = AttributedString()
        // Per-segment decode must NOT trim — it would eat the spaces around
        // the bold name. Trim the whole string once instead.
        var rest = Substring(html.trimmingCharacters(in: .whitespacesAndNewlines))
        while let open = rest.range(of: "<b>", options: .caseInsensitive) {
            result += AttributedString(V3Caption.plain(String(rest[..<open.lowerBound]), trimmed: false))
            rest = rest[open.upperBound...]
            let close = rest.range(of: "</b>", options: .caseInsensitive)
                ?? rest.endIndex..<rest.endIndex
            var bold = AttributedString(V3Caption.plain(String(rest[..<close.lowerBound]), trimmed: false))
            bold.inlinePresentationIntent = .stronglyEmphasized
            result += bold
            rest = rest[close.upperBound...]
        }
        result += AttributedString(V3Caption.plain(String(rest), trimmed: false))
        return result
    }
}

// MARK: - Announcements (公告)

private struct InfoLatestPage: View {
    @Bindable var vm: InfoLatestVM
    @State private var articleURL: URL?
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        List {
            ForEach(vm.categories) { category in
                Section {
                    ForEach(category.infoList) { item in
                        InfoRow(item: item) { articleURL = $0 }
                    }
                    NavigationLink(value: AppRoute.infoCategory(
                        categoryId: category.categoryId,
                        title: category.categoryTitle ?? ""
                    )) {
                        Text(l10n.t(.detailSeeMore))
                            .font(.footnote)
                            .foregroundStyle(.tint)
                    }
                } header: {
                    Text(category.categoryTitle ?? "")
                }
            }
        }
        .listStyle(.insetGrouped)
        .overlay {
            if vm.isLoading && vm.categories.isEmpty {
                RowSkeletonList(count: 10) { InfoRowSkeleton() }
            } else if vm.categories.isEmpty, let err = vm.errorMessage {
                InlineError(message: err) { Task { await vm.load() } }.padding()
            } else if vm.categories.isEmpty && !vm.isLoading {
                ContentUnavailableView(l10n.t(.nothingHere), systemImage: "megaphone")
            }
        }
        .refreshable { await vm.load() }
        .task { await vm.loadIfNeeded() }
        .navigationDestination(item: $articleURL) { WebArticleView(url: $0) }
    }
}

/// Paginated single-category announcement list (`/v1/info/list?cid=N`).
struct InfoCategoryView: View {
    let title: String
    @State private var vm: InfoCategoryVM
    @State private var articleURL: URL?
    @Environment(OnboardingStore.self) private var l10n

    init(categoryId: Int, title: String) {
        self.title = title
        _vm = State(wrappedValue: InfoCategoryVM(categoryId: categoryId))
    }

    var body: some View {
        List {
            ForEach(vm.items) { item in
                InfoRow(item: item) { articleURL = $0 }
            }
            if vm.nextUrl != nil, !vm.items.isEmpty {
                Color.clear
                    .frame(height: 40)
                    .listRowSeparator(.hidden)
                    .onAppear { Task { await vm.loadMore() } }
            }
        }
        .listStyle(.plain)
        .overlay {
            if vm.isLoading && vm.items.isEmpty {
                RowSkeletonList(count: 10) { InfoRowSkeleton() }
            } else if vm.items.isEmpty, let err = vm.errorMessage {
                InlineError(message: err) { Task { await vm.load() } }.padding()
            }
        }
        .refreshable { await vm.load() }
        .task { await vm.loadIfNeeded() }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .navigationDestination(item: $articleURL) { WebArticleView(url: $0) }
    }
}

private struct InfoRow: View {
    let item: InfoItem
    /// Called only with a parseable URL — rows with a missing/bad `url` stay
    /// inert instead of pushing a blank page.
    let onOpen: (URL) -> Void

    var body: some View {
        Button {
            if let url = item.url.flatMap(URL.init(string:)) { onOpen(url) }
        } label: {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 6) {
                    if item.isRecent == true {
                        Circle().fill(.tint).frame(width: 6, height: 6)
                    }
                    Text(item.title ?? "")
                        .font(.subheadline)
                        .multilineTextAlignment(.leading)
                }
                if let date = item.date {
                    Text(date).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .buttonStyle(.plain)
    }
}
