import SwiftUI

enum CommunityCategory: String, CaseIterable, Identifiable {
    case all, reply, like, artlist, follow
    var id: Self { self }
}

enum CommunityFollowKind: String, CaseIterable, Identifiable, Codable {
    case following, followers
    var id: Self { self }
}

struct CommunitySummary: Decodable {
    let artlistCount: Int?
    let artlistSaveTotal: Int?
    let plazaPostCount: Int?
    let followerCount: Int?
    let followingCount: Int?
    let following: Bool?
    let followedBy: Bool?
    let degraded: Bool?
}

struct CommunityUnread: Decodable {
    let unreadCount: Int?
    let byCategory: [String: Int]?
    let partial: Bool?

    func count(_ category: CommunityCategory) -> Int {
        category == .all ? unreadCount ?? 0 : byCategory?[category.rawValue] ?? 0
    }
}

struct CommunityNotification: Decodable, Identifiable {
    struct Actor: Decodable {
        let name: String
    }

    let id: String
    let type: String
    let actorUid: Int64
    let actorName: String
    let actorAvatarUrl: String?
    let actorFollowing: Bool?
    let actorCount: Int?
    let extraActors: [Actor]?
    let groupedIds: [String]?
    let postId: Int64?
    let artlistId: Int64?
    let snippet: String?
    let targetTitle: String?
    let targetThumbUrl: String?
    let targetXRestrict: Int?
    let createdAt: Double
    var read: Bool

    var readIDs: [String] {
        if let groupedIds, !groupedIds.isEmpty { return groupedIds }
        return [id]
    }

    var destination: AppRoute? {
        switch type {
        case "plaza_reply", "plaza_comment_reply", "plaza_like", "plaza_react":
            return postId.map(AppRoute.plazaPost)
        case "artlist_save":
            return artlistId.map(AppRoute.artlistDetail)
        case "community_follow":
            return actorUid > 0 ? .userProfile(actorUid) : nil
        default:
            return nil
        }
    }

    var action: String {
        switch type {
        case "plaza_reply": "reply_post"
        case "plaza_comment_reply": "reply_comment"
        case "plaza_like": "like_post"
        case "plaza_react": "react_post"
        case "artlist_save": "save_artlist"
        case "community_follow": "follow"
        default: "generic"
        }
    }
}

struct CommunityInboxPage: Decodable {
    let items: [CommunityNotification]
    let nextCursor: String?
    let unread: CommunityUnread

    init(from decoder: Decoder) throws {
        enum Key: String, CodingKey { case items, nextCursor }
        let fields = try decoder.container(keyedBy: Key.self)
        items = try fields.decode([CommunityNotification].self, forKey: .items)
        nextCursor = try fields.decodeIfPresent(String.self, forKey: .nextCursor)
        unread = try CommunityUnread(from: decoder)
    }
}

struct CommunityFollowEntry: Decodable, Identifiable {
    let uid: Int64
    let displayName: String
    let avatarUrl: String?
    let following: Bool
    let followedBy: Bool
    var id: Int64 { uid }
}

struct CommunityFollowPage: Decodable {
    let items: [CommunityFollowEntry]
    let nextBefore: Int64?
}

extension ArtlistAPI {
    func communitySummary(owner: Int64, target: Int64) async throws -> CommunitySummary {
        try await request("v1/users/\(target)/community", uid: owner)
    }

    func communityUnread(owner: Int64) async throws -> CommunityUnread {
        try await request("v1/community/notifications/unread", uid: owner)
    }

    func communityInbox(owner: Int64, category: CommunityCategory, cursor: String?) async throws -> CommunityInboxPage {
        var query = [URLQueryItem(name: "category", value: category.rawValue), .init(name: "limit", value: "20")]
        if let cursor { query.append(.init(name: "cursor", value: cursor)) }
        return try await request("v1/community/notifications", uid: owner, items: query)
    }

    func communityRead(owner: Int64, category: CommunityCategory?, ids: [String]?) async throws -> CommunityUnread {
        struct Body: Encodable { let category: String?; let ids: [String]? }
        return try await request("v1/community/notifications/read", uid: owner, method: "POST",
                                 body: JSONEncoder().encode(Body(category: category?.rawValue, ids: ids)), appendMutationUID: false)
    }
}

extension PlazaAPI {
    func communityFollow(owner: Int64, target: Int64, following: Bool) async throws -> CommunitySummary {
        let metadata = following ? await CommunityActorMetadata.load(owner: owner) : nil
        let body = try metadata.map(JSONEncoder().encode)
        return try await request(uid: owner, path: "v1/plaza/follows/\(target)",
                                 method: following ? "PUT" : "DELETE", body: body)
    }

    func communityFollows(owner: Int64, kind: CommunityFollowKind, before: Int64?) async throws -> CommunityFollowPage {
        var query = [URLQueryItem(name: "kind", value: kind.rawValue), .init(name: "limit", value: "30")]
        if let before { query.append(.init(name: "before", value: String(before))) }
        return try await request(uid: owner, path: "v1/plaza/follows", query: query)
    }
}

struct CommunityActorMetadata: Encodable {
    let displayName: String?
    let avatarUrl: String?

    static func load(owner: Int64) async -> Self {
        let name = KeychainTokenStore.shared.load()?.user?.name
        let avatar = try? await PixivAPI.make(tokenProvider: AuthTokenProvider.shared).userDetail(owner).user.profileImageUrls?.medium
        return Self(displayName: name, avatarUrl: avatar)
    }
}

@MainActor @Observable
final class CommunityState {
    static let shared = CommunityState()

    private(set) var owner: Int64 = 0
    private(set) var unread: CommunityUnread?
    private(set) var revisions: [Int64: Int] = [:]
    private(set) var relationships: [Int64: Bool] = [:]
    private(set) var busy: Set<Int64> = []
    private(set) var followRevision = 0
    private var unreadVersion = 0
    private var lastUnreadRefresh: Date?

    func activate(_ uid: Int64) {
        guard owner != uid else { return }
        owner = uid
        unread = nil
        revisions = [:]
        relationships = [:]
        busy = []
        lastUnreadRefresh = nil
        followRevision += 1
        unreadVersion += 1
    }

    func refreshUnread(_ uid: Int64, force: Bool = false) async {
        guard uid == plazaCurrentUID() else { return }
        activate(uid)
        guard uid > 0, force || lastUnreadRefresh.map({ Date().timeIntervalSince($0) >= 20 }) != false else { return }
        let version = beginUnreadRequest()
        if let value = try? await ArtlistAPI().communityUnread(owner: uid) {
            applyUnread(value, owner: uid, version: version)
        }
    }

    func beginUnreadRequest() -> Int {
        unreadVersion += 1
        return unreadVersion
    }

    func applyUnread(_ value: CommunityUnread, owner uid: Int64, version: Int) {
        guard uid == owner, uid == plazaCurrentUID(), version == unreadVersion, !Task.isCancelled else { return }
        unread = value
        lastUnreadRefresh = .now
    }

    func seed(_ target: Int64, following: Bool, owner uid: Int64) {
        guard uid == plazaCurrentUID(), uid == owner, revisions[target] == nil else { return }
        relationships[target] = following
    }

    func toggle(_ target: Int64, current: Bool, owner uid: Int64) async throws -> CommunitySummary? {
        guard uid > 0, uid == plazaCurrentUID(), target > 0, uid != target else { return nil }
        activate(uid)
        guard busy.insert(target).inserted else { return nil }
        defer { if owner == uid { busy.remove(target) } }
        let result = try await PlazaAPI.shared.communityFollow(owner: uid, target: target, following: !current)
        guard owner == uid, uid == plazaCurrentUID() else { return nil }
        relationships[target] = result.following ?? !current
        revisions[target, default: 0] += 1
        followRevision += 1
        return result
    }
}

private struct CommunityFollowButtonStyle: ViewModifier {
    let glass: Bool

    @ViewBuilder func body(content: Content) -> some View {
        if glass { content.buttonStyle(PlazaPressStyle()) }
        else { content.buttonStyle(.bordered) }
    }
}

struct CommunityFollowButton: View {
    let target: Int64
    var initial: Bool?
    var followedBy = false
    var glass = false
    var onUpdate: ((CommunitySummary) -> Void)?
    @State private var state = CommunityState.shared
    @State private var error = false
    @State private var resolved: Bool?
    @State private var lookupFailed = false
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        let owner = plazaCurrentUID()
        let copy = PlazaCopy(tag: l10n.activeTag)
        let following = (state.owner == owner ? state.relationships[target] : nil) ?? resolved ?? initial
        if owner > 0, owner != target, target > 0 {
            Group {
                if let following {
                    let label = copy.text(following ? "community_followed_short" : followedBy ? "community_follow_back" : "community_follow_short")
                    Button {
                        Task {
                            do {
                                if let result = try await state.toggle(target, current: following, owner: owner) {
                                    onUpdate?(result)
                                }
                            } catch { self.error = !isCancellation(error) }
                        }
                    } label: {
                        if glass {
                            PlazaText(value: label, size: 12, weight: 600, color: following ? .white.opacity(0.92) : Color(hex: 0x141720))
                                .lineLimit(1).padding(.horizontal, 12)
                                .frame(minHeight: 30)
                                .background(.white.opacity(following ? 0.14 : 0.90), in: Capsule())
                                .overlay { Capsule().strokeBorder(.white.opacity(following ? 0.22 : 0), lineWidth: 0.5) }
                                .frame(minHeight: 48).contentShape(Rectangle())
                        } else {
                            Text(label)
                        }
                    }
                    .modifier(CommunityFollowButtonStyle(glass: glass))
                    .disabled(state.busy.contains(target))
                    .frame(minHeight: 44)
                } else if lookupFailed {
                    Button(l10n.t(.actionRetry)) { Task { await lookup(owner) } }
                        .buttonStyle(.bordered).frame(minHeight: 44)
                } else {
                    ProgressView().task(id: [owner, target]) { await lookup(owner) }
                }
            }
            .alert(copy.text("community_follow_failed"), isPresented: $error) {}
        }
    }
    private func lookup(_ owner: Int64) async {
        state.activate(owner)
        do {
            let summary = try await ArtlistAPI().communitySummary(owner: owner, target: target)
            guard !Task.isCancelled else { return }
            resolved = summary.degraded == true ? nil : summary.following
            lookupFailed = resolved == nil
        } catch { if !isCancellation(error) { lookupFailed = true } }
    }

}

struct CommunityAvatar: View {
    let name: String
    let url: String?

    var body: some View {
        ZStack {
            Circle().fill(.tint.opacity(0.12))
            Text(name.prefix(1))
            if let address = url.flatMap(URL.init(string:)), address.scheme == "https" {
                if address.host?.hasSuffix(".pximg.net") == true {
                    PixivAsyncImage(url: address, showsProgress: false, placeholder: .clear)
                } else {
                    PlazaRemoteImage(url: address, pixels: 120)
                }
            }
        }
        .frame(width: 40, height: 40)
        .clipShape(Circle())
        .accessibilityHidden(true)
    }
}

struct CommunityInboxView: View {
    var embedded = false
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.pushRoute) private var push
    @State private var state = CommunityState.shared
    @State private var category = CommunityCategory.all
    @State private var items: [CommunityNotification] = []
    @State private var next: String?
    @State private var loading = false
    @State private var loaded = false
    @State private var failed = false
    @State private var markFailed = false
    @State private var marking = false
    @State private var generation = 0
    @State private var readOverrides: Set<String> = []
    @State private var mute = MuteStore.shared
    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }
    private var uid: Int64 { plazaCurrentUID() }

    var body: some View {
        List {
            if state.owner == uid && state.unread?.partial == true {
                Text(copy.text("community_notif_partial_warning")).font(.footnote).foregroundStyle(.secondary)
            }
            if !items.isEmpty, state.unread?.count(category) ?? 0 > 0 {
                Button(copy.text("community_notif_mark_all_read")) {
                    Task { await mark() }
                }
                .disabled(marking)
            }
            ForEach(items) { item in
                row(item)
            }
            if failed {
                InlineError(message: copy.text("network_error")) { Task { await load(reset: items.isEmpty) } }
            } else if let next {
                ProgressView().task(id: next) { await load(reset: false) }
            } else if loading {
                ProgressView().frame(maxWidth: .infinity)
            } else if loaded && items.isEmpty {
                ContentUnavailableView {
                    Label(l10n.t(.nothingHere), systemImage: "bell")
                } description: {
                    Text(copy.text("community_notif_empty_\(category.rawValue)"))
                } actions: {
                    if category == .all || category == .artlist {
                        Button(copy.text(category == .all ? "community_notif_empty_action_plaza" : "community_notif_empty_action_artlists")) {
                            push(category == .all ? .plaza : .artlists(mine: false))
                        }
                    }
                }
            }
        }
        .listStyle(.plain)
        .nativeScrollBar(.top) {
            ScrollView(.horizontal) {
                HStack {
                    ForEach(CommunityCategory.allCases) { option in
                        let count = state.owner == uid ? state.unread?.count(option) ?? 0 : 0
                        let label = copy.text("community_notif_filter_\(option.rawValue)")
                        Button(count > 0 ? "\(label) \(count.formatted())" : label) { category = option }
                            .buttonStyle(.bordered)
                            .tint(category == option ? .accentColor : .secondary)
                            .accessibilityAddTraits(category == option ? .isSelected : [])
                            .frame(minHeight: 44)
                    }
                }.padding(.horizontal)
            }.scrollIndicators(.hidden)
        }
        .modifier(CommunityInboxTitle(title: embedded ? nil : copy.text("community_notif_tab_title")))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: uid) { state.activate(uid) }
        .task(id: category) { await load(reset: true, clear: true) }
        .refreshable { await load(reset: true) }
        .alert(copy.text("community_notif_mark_read_failed"), isPresented: $markFailed) {}
    }

    private func row(_ item: CommunityNotification) -> some View {
        HStack(alignment: .top, spacing: 12) {
            NavigationLink(value: AppRoute.userProfile(item.actorUid)) {
                CommunityAvatar(name: item.actorName, url: item.actorAvatarUrl)
            }
            .buttonStyle(.borderless)
            .disabled(item.actorUid <= 0)
            .accessibilityLabel(item.actorName)
            Button {
                if !item.read { Task { await mark(item) } }
                if let route = item.destination { push(route) }
            } label: {
                HStack(alignment: .top, spacing: 8) {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(actorNames(item)).font(.subheadline.weight(.semibold))
                        Text(copy.text("community_notif_action_\(item.action)")).font(.subheadline)
                        if let title = item.targetTitle, !title.isEmpty {
                            Text(title).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        }
                        if let snippet = item.snippet, !snippet.isEmpty {
                            Text(snippet).font(.footnote).foregroundStyle(.secondary).lineLimit(2)
                        }
                        Text(Date(timeIntervalSince1970: item.createdAt / 1000), style: .relative)
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    if !item.read { Circle().fill(.tint).frame(width: 7, height: 7).accessibilityHidden(true) }
                    if (item.targetXRestrict ?? 0) == 0 || !mute.hideR18,
                       let url = item.targetThumbUrl.flatMap(URL.init(string:)), url.scheme == "https" {
                        PixivAsyncImage(url: url, showsProgress: false).frame(width: 44, height: 44).clipped()
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            if item.type == "community_follow" {
                CommunityFollowButton(target: item.actorUid, initial: item.actorFollowing, followedBy: true)
            }
        }
        .padding(.vertical, 4)
    }

    private func actorNames(_ item: CommunityNotification) -> String {
        let count = item.actorCount ?? 1
        if let other = item.extraActors?.first?.name {
            return count > 2 ? copy.format("community_notif_actors_many", item.actorName, other, String(count))
                : copy.format("community_notif_actors_two", item.actorName, other)
        }
        return count > 1 ? copy.format("community_notif_actors_count", item.actorName, String(count)) : item.actorName
    }

    private func load(reset: Bool, clear: Bool = false) async {
        let owner = uid
        guard owner > 0, reset || (!loading && next != nil) else { return }
        state.activate(owner)
        generation += 1
        let request = generation
        let cursor = reset ? nil : next
        let selected = category
        if clear { items = []; next = nil; loaded = false }
        loading = true
        failed = false
        let unreadVersion = state.beginUnreadRequest()
        defer { if request == generation { loading = false } }
        do {
            let page = try await ArtlistAPI().communityInbox(owner: owner, category: selected, cursor: cursor)
            guard request == generation, selected == category, !Task.isCancelled else { return }
            var seen = Set<String>()
            items = ((reset ? [] : items) + page.items).filter { seen.insert($0.id).inserted }.map { item in
                var merged = item
                if readOverrides.contains(item.id) { merged.read = true }
                return merged
            }
            next = page.nextCursor == cursor ? nil : page.nextCursor
            loaded = true
            state.applyUnread(page.unread, owner: owner, version: unreadVersion)
        } catch { if request == generation && !isCancellation(error) { failed = true } }
    }

    private func mark(_ item: CommunityNotification? = nil) async {
        let owner = uid
        let selected = category
        let ids = item?.readIDs
        if item == nil {
            guard !marking else { return }
            marking = true
        }
        defer { if item == nil { marking = false } }
        let version = state.beginUnreadRequest()
        do {
            let result = try await ArtlistAPI().communityRead(owner: owner, category: ids == nil ? selected : nil, ids: ids)
            guard owner == uid else { return }
            state.applyUnread(result, owner: owner, version: version)
            if let item { readOverrides.insert(item.id) }
            for i in items.indices where item?.id == items[i].id || (item == nil && category == selected) {
                items[i].read = true
                readOverrides.insert(items[i].id)
            }
        } catch { markFailed = !isCancellation(error) }
    }
}

private struct CommunityInboxTitle: ViewModifier {
    let title: String?
    func body(content: Content) -> some View {
        if let title { content.navigationTitle(title) }
        else { content }
    }
}

struct CommunityFollowsView: View {
    @State private var kind: CommunityFollowKind
    @State private var entries: [CommunityFollowEntry] = []
    @State private var next: Int64?
    @State private var loading = false
    @State private var loaded = false
    @State private var failed = false
    @State private var generation = 0
    @Environment(OnboardingStore.self) private var l10n
    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }

    init(kind: CommunityFollowKind) { _kind = State(initialValue: kind) }

    var body: some View {
        List {
            ForEach(entries) { member in
                HStack {
                    NavigationLink(value: AppRoute.userProfile(member.uid)) {
                        HStack {
                            CommunityAvatar(name: member.displayName, url: member.avatarUrl)
                            VStack(alignment: .leading) {
                                Text(member.displayName.isEmpty ? String(member.uid) : member.displayName)
                                if member.followedBy {
                                    Text(copy.text(member.following ? "community_mutual_followed" : "community_follows_you_badge"))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                            }
                        }
                    }
                    CommunityFollowButton(target: member.uid, initial: member.following, followedBy: member.followedBy)
                }
            }
            if failed {
                InlineError(message: copy.text("network_error")) { Task { await load(reset: entries.isEmpty) } }
            } else if let next {
                ProgressView().task(id: next) { await load(reset: false) }
            } else if loading {
                ProgressView().frame(maxWidth: .infinity)
            } else if loaded && entries.isEmpty {
                ContentUnavailableView(copy.text("community_follows_empty_\(kind.rawValue)"), systemImage: "person.2")
            }
        }
        .listStyle(.plain)
        .nativeScrollBar(.top) {
            Picker(copy.text("community_follows_title"), selection: $kind) {
                ForEach(CommunityFollowKind.allCases) { option in
                    Text(copy.text("community_follows_tab_\(option.rawValue)")).tag(option)
                }
            }
            .pickerStyle(.segmented)
            .padding(.horizontal).padding(.vertical, 8)
        }
        .navigationTitle(copy.text("community_follows_title"))
        .navigationBarTitleDisplayMode(.inline)
        .task(id: kind) { await load(reset: true, clear: true) }
        .refreshable { await load(reset: true) }
    }

    private func load(reset: Bool, clear: Bool = false) async {
        guard reset || (!loading && next != nil) else { return }
        generation += 1
        let request = generation
        let selection = kind
        let cursor = reset ? nil : next
        if clear { entries = []; next = nil; loaded = false }
        loading = true
        failed = false
        defer { if request == generation { loading = false } }
        do {
            let result = try await PlazaAPI.shared.communityFollows(owner: plazaCurrentUID(), kind: selection, before: cursor)
            guard generation == request, kind == selection, !Task.isCancelled else { return }
            var seen = Set<Int64>()
            entries = ((reset ? [] : entries) + result.items).filter { seen.insert($0.uid).inserted }
            next = result.nextBefore == cursor ? nil : result.nextBefore
            loaded = true
        } catch { if request == generation && !isCancellation(error) { failed = true } }
    }
}

struct WorkCommunity: Decodable {
    struct Artlists: Decodable {
        let totalCount: Int
        let items: [Artlist]
    }
    let artlists: Artlists
    let plazaPosts: [PlazaPost]?
}

struct ArtworkCommunityView: View {
    let work: Illust
    let onAdd: () -> Void
    @State private var data: WorkCommunity?
    @State private var failed = false
    @State private var composing = false
    @State private var store = PlazaStore()
    @State private var changes = ArtlistChanges.shared
    @State private var mute = MuteStore.shared
    @Environment(OnboardingStore.self) private var l10n
    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }
    private var filter: PlazaFeedFilter { .init(objectID: work.id, objectType: work.type == "manga" ? "manga" : "illust") }
    private var restriction: Int { mute.hideR18 ? 0 : 2 }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text(copy.text("artwork_community_artlists_title")).font(.headline)
                Spacer()
                if let data, data.artlists.totalCount > 0 {
                    NavigationLink(value: AppRoute.workArtlists(work.id)) {
                        Text(copy.format("artwork_community_artlists_count", String(data.artlists.totalCount)))
                    }
                }
            }
            if let lists = data?.artlists.items, !lists.isEmpty {
                ScrollView(.horizontal) {
                    HStack {
                        ForEach(lists) { list in
                            NavigationLink(value: AppRoute.artlistDetail(list.id)) {
                                ArtlistCard(list: list).frame(width: 215)
                            }.buttonStyle(.plain)
                        }
                    }
                }.scrollIndicators(.hidden)
            }
            if store.uid > 0 {
                Button(copy.text("artwork_community_artlists_add"), action: onAdd).buttonStyle(.bordered)
            }
            Divider()
            HStack {
                Text(copy.text("artwork_community_plaza_title")).font(.headline)
                Spacer()
                if store.uid > 0, data?.plazaPosts?.isEmpty == false {
                    NavigationLink(copy.text("artwork_community_plaza_more"), value: AppRoute.plazaFeed(filter))
                }
            }
            if store.uid > 0 {
                if let posts = data?.plazaPosts, !posts.isEmpty {
                    ForEach(posts) { post in
                        NavigationLink(value: AppRoute.plazaPost(post.id)) {
                            VStack(alignment: .leading, spacing: 5) {
                                Text(post.displayName).font(.caption).foregroundStyle(.secondary)
                                if let title = post.title, !title.isEmpty { Text(title).font(.subheadline.weight(.semibold)) }
                                if !post.text.isEmpty { Text(post.text).font(.subheadline).lineLimit(2) }
                            }.frame(maxWidth: .infinity, alignment: .leading).frame(minHeight: 44)
                        }.buttonStyle(.plain)
                    }
                }
                Button(copy.text(data?.plazaPosts?.isEmpty != false ? "artwork_community_plaza_empty_cta" : "artwork_community_plaza_discuss")) {
                    composing = true
                }.buttonStyle(.bordered)
            }
            if failed {
                InlineError(message: copy.text("network_error")) { Task { await load() } }
            }
        }
        .padding(16)
        .background(Theme.v3Surface1, in: .rect(cornerRadius: 20))
        .task(id: [restriction, changes.revision]) { await load() }
        .fullScreenCover(isPresented: $composing) {
            PlazaComposeView(store: store, model: PlazaComposerModel(uid: store.uid,
                draftKey: "work-\(filter.objectType ?? "illust")-\(work.id)", initial: filter)) { _ in
                composing = false
                Task { await load() }
            }
        }
    }

    private func load() async {
        let owner = plazaCurrentUID()
        let policy = restriction
        failed = false
        do {
            let result = try await ArtlistAPI().workCommunity(uid: owner, id: work.id, type: filter.objectType ?? "illust", restriction: policy)
            if !Task.isCancelled, policy == restriction { data = result }
        } catch { if !isCancellation(error) { failed = true } }
    }
}
