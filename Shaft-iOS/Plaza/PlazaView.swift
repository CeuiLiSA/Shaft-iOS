import SwiftUI

enum PlazaRoute: Hashable { case blocks }

struct PlazaView: View {
    @State private var store: PlazaStore
    private enum Scope: String, CaseIterable {
        case all, following, mine
    }
    private let initial: PlazaFeedFilter
    @State private var page = PlazaPageModel()
    @State private var scope = Scope.all
    @State private var topic: String?
    @State private var topics: [String] = PlazaTopic.presets
    @State private var community = CommunityState.shared
    @State private var composing = false
    @State private var selected: Int64?
    @State private var showFAB = true
    @Environment(OnboardingStore.self) private var language
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    init(store: PlazaStore? = nil, filter: PlazaFeedFilter = .init()) {
        initial = filter
        _store = State(initialValue: store ?? PlazaStore())
        _topic = State(initialValue: filter.topic)
    }
    private var copy: PlazaCopy { .init(tag: language.activeTag) }
    private var filter: PlazaFeedFilter {
        .init(author: scope == .mine ? store.uid : initial.author, topic: topic,
              objectID: initial.objectID, objectType: initial.objectType, following: scope == .following)
    }
    private var isFocused: Bool { initial.objectID != nil || initial.author != nil }
    private var isOtherAuthor: Bool { initial.author.map { $0 != store.uid } ?? false }
    var body: some View {
        ScrollViewReader { scroll in
            ScrollView {
                Group {
                    if page.ids.isEmpty {
                        if page.loading || (!page.loaded && page.error == nil) {
                            PlazaSkeleton()
                        } else {
                            ZStack {
                                Color.clear.containerRelativeFrame(.vertical).accessibilityHidden(true)
                                emptyState
                            }
                        }
                    } else {
                        LazyVStack(spacing: 0) {
                            Color.clear.frame(height: 0).id("plaza-top")
                            ForEach(page.ids, id: \.self) { id in
                                if let post = store.posts[id] {
                                    PlazaPostView(post: post, store: store, onReply: { selected = id })
                                        .onTapGesture { selected = id }
                                        .accessibilityIdentifier("plaza-post-\(id)")
                                    Rectangle().fill(Theme.v3PageDivider).frame(height: 0.5)
                                }
                            }
                            if let error = page.error {
                                Button(copy.error(error) + " · " + copy.text("retry")) { Task { await loadMore() } }
                                    .padding(16).frame(minHeight: 48)
                            } else if page.next != nil {
                                ProgressView().padding(20).task(id: page.next) { await loadMore() }
                            }
                        }
                        .padding(.bottom, 96)
                    }
                }
                .frame(maxWidth: 720)
                .frame(maxWidth: .infinity)
            }
            .onScrollGeometryChange(for: CGFloat.self) { $0.contentOffset.y } action: { old, new in
                if new <= 0 || new < old - 8 { showFAB = true }
                else if new > old + 8 { showFAB = false }
            }
            .refreshable { await reload() }
            .overlay(alignment: .bottomTrailing) {
                if showFAB && !isOtherAuthor {
                    Button { composing = true } label: {
                        HStack(spacing: 8) {
                            PlazaIcon(glyph: .add)
                            PlazaText(value: copy.text("compose_title"), size: 14, weight: 600, color: .white)
                        }.padding(.leading, 20).padding(.trailing, 24).frame(minHeight: 52)
                            .foregroundStyle(.white).background(PlazaPalette.primary, in: Capsule())
                    }.buttonStyle(PlazaPressStyle()).padding(16)
                        .frame(maxWidth: 720, alignment: .trailing).frame(maxWidth: .infinity)
                        .accessibilityIdentifier("plaza-compose")
                        .transition(.opacity.combined(with: .scale(scale: reduceMotion ? 1 : 0.96)))
                }
            }
            .nativeScrollBar(.top) {
                VStack(spacing: 0) {
                    PlazaToolbar(back: { dismiss() }) {
                        if isFocused {
                            Text(copy.text(initial.objectID != nil ? "plaza_object_filter_title" :
                                            isOtherAuthor ? "plaza_title" : "user_tab_plaza_self_title"))
                                .font(.headline).lineLimit(1)
                        } else {
                            Picker("", selection: $scope) {
                                ForEach(Scope.allCases, id: \.self) { option in
                                    Text(copy.text("filter_\(option.rawValue)")).tag(option)
                                        .accessibilityIdentifier("plaza-filter-\(option.rawValue)")
                                }
                            }
                            .pickerStyle(.segmented)
                        }
                    } trailing: {
                        Menu {
                            NavigationLink(value: AppRoute.communityInbox) {
                                Label(unreadTitle, systemImage: "bell")
                            }
                            NavigationLink(value: AppRoute.communityFollows(.following)) {
                                Label(copy.text("community_follows_entry"), systemImage: "person.2")
                            }
                            NavigationLink(value: PlazaRoute.blocks) { Text(copy.text("blocked_users")) }
                        } label: {
                            Image(systemName: unreadCount > 0 ? "bell.badge" : "ellipsis")
                                .frame(width: 44, height: 44)
                        }.accessibilityLabel(copy.text("more_menu"))
                    }
                    if !isFocused { topicSelector }
                    if scope == .following {
                        NavigationLink(value: AppRoute.communityFollows(.following)) {
                            Text(copy.text("plaza_following_manage_entry")).font(.subheadline).frame(minHeight: 44)
                        }
                    }
                }
            }
            .navigationDestination(item: $selected) { id in PlazaDetailView(postID: id, store: store) }
            .navigationDestination(for: PlazaRoute.self) { route in
                switch route {
                case .blocks: PlazaBlocksView(store: store)
                }
            }
            .fullScreenCover(isPresented: $composing) {
                PlazaComposeView(store: store, model: PlazaComposerModel(uid: store.uid,
                    draftKey: initial.objectID.map { "work-\(initial.objectType ?? "illust")-\($0)" },
                    initial: filter)) { _ in
                    composing = false
                    Task { await reload(); scroll.scrollTo("plaza-top", anchor: .top) }
                }
            }
            .task(id: filter) {
                page = PlazaPageModel()
                await reload()
            }
            .task {
                await community.refreshUnread(store.uid)
                if !isFocused, let response = try? await PlazaAPI.shared.topics(uid: store.uid) {
                    var seen = Set<String>()
                    topics = (PlazaTopic.presets + response.items.map(\.id)).filter { seen.insert($0).inserted }
                }
            }
            .onChange(of: community.followRevision) { _, _ in
                if scope == .following { Task { await reload() } }
            }
            .onChange(of: store.structureRevision) { _, _ in Task { await reload() } }
            .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await reload() } } }
            .plazaErrorAlert(store: store, copy: copy)
            .plazaScreen()
        }
    }
    @ViewBuilder
    private var emptyState: some View {
        if let error = page.error {
            PlazaStateView(text: copy.error(error), error: true, actionTitle: copy.text("retry")) { Task { await reload() } }
        } else if scope == .following {
            PlazaStateView(text: copy.text("plaza_following_empty_desc"), actionTitle: copy.text("plaza_following_empty_action")) { scope = .all }
        } else if isOtherAuthor {
            PlazaStateView(text: copy.text("user_tab_plaza_empty_other"))
        } else {
            PlazaStateView(text: copy.text(scope == .mine ? "mine_empty_desc" : "empty_desc"), actionTitle: copy.text("compose_title")) { composing = true }
        }
    }
    private var unreadCount: Int { community.owner == store.uid ? community.unread?.count(.all) ?? 0 : 0 }
    private var unreadTitle: String {
        unreadCount > 0 ? copy.format("community_notif_unread_cd", String(unreadCount)) : copy.text("community_notif_tab_title")
    }
    private var topicSelector: some View {
        ScrollView(.horizontal) {
            HStack {
                topicButton(nil)
                if let topic, !topics.contains(topic) { topicButton(topic) }
                ForEach(topics, id: \.self) { topicButton($0) }
            }.padding(.horizontal)
        }.scrollIndicators(.hidden)
    }
    private func topicButton(_ value: String?) -> some View {
        Button(value.map { PlazaTopic.label($0, copy: copy) } ?? copy.text("plaza_topic_all")) { topic = value }
            .buttonStyle(.bordered)
            .tint(topic == value ? .accentColor : .secondary)
            .accessibilityAddTraits(topic == value ? .isSelected : [])
            .frame(minHeight: 44)
    }
    private func reload() async { await page.load(store: store, filter: filter, reset: true) }
    private func loadMore() async { await page.load(store: store, filter: filter, reset: false) }
}

struct PlazaDetailView: View {
    let postID: Int64
    let store: PlazaStore
    @State private var comments = PlazaPageModel()
    @State private var composer: PlazaComposerModel
    @State private var error: Error?
    @State private var selected: Int64?
    @State private var policy = false
    @State private var stickers = false
    @State private var stickerPosition = StickerPickerPosition()
    @State private var stickerKeyboardHeight: CGFloat = 270
    @FocusState private var focused: Bool
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var language
    @Environment(\.scenePhase) private var scenePhase
    init(postID: Int64, store: PlazaStore) {
        self.postID = postID; self.store = store
        _composer = State(initialValue: PlazaComposerModel(uid: store.uid, replyTo: postID))
    }
    private var copy: PlazaCopy { .init(tag: language.activeTag) }
    private var post: PlazaPost? { store.posts[postID] }
    var body: some View {
        ScrollView {
            LazyVStack(alignment: .leading, spacing: 0) {
                if let post {
                    if let parent = post.replyTo {
                        NavigationLink(value: AppRoute.plazaPost(parent)) {
                            PlazaText(value: copy.text("reply_post") + " #\(parent) ›", size: 13, color: PlazaPalette.accent)
                        }.padding(16)
                    }
                    PlazaPostView(post: post, store: store, detail: true, onReply: { focused = true; stickers = false })
                    PlazaSectionLabel(text: copy.format("comments_title", String(post.replyCount)))
                        .padding(.horizontal, 16).padding(.top, 20).padding(.bottom, 12)
                    if comments.ids.isEmpty && comments.loaded && comments.error == nil {
                        PlazaStateView(text: copy.text("comments_empty"))
                    }
                    ForEach(comments.ids, id: \.self) { id in
                        if let comment = store.posts[id] {
                            PlazaPostView(post: comment, store: store, comment: true, onReply: {
                                composer.edit { $0.replyTo = id; $0.replyName = comment.displayName; $0.replyPreview = comment.text }
                                focused = true; stickers = false
                            }).onTapGesture { selected = id }
                            Rectangle().fill(Theme.v3PageDivider).frame(height: 0.5)
                        }
                    }
                    if let error = comments.error {
                        Button(copy.error(error) + " · " + copy.text("retry")) { Task { await loadComments(reset: comments.ids.isEmpty) } }
                            .padding(16)
                    } else if comments.loading || comments.next != nil {
                        ProgressView().padding(20).frame(maxWidth: .infinity)
                            .task(id: comments.next) { if comments.next != nil { await loadComments(reset: false) } }
                    }
                    if let error { PlazaText(value: copy.error(error), color: Theme.v3Danger).padding(16) }
                } else if store.deleted.contains(postID) {
                    PlazaStateView(text: copy.text("not_found"))
                } else if let error {
                    PlazaStateView(text: copy.error(error), error: true, actionTitle: copy.text("retry")) { Task { await load(force: true) } }
                } else { PlazaSkeleton() }
            }.frame(maxWidth: 720).frame(maxWidth: .infinity)
        }
        .refreshable { await load(force: true) }
        .nativeScrollBar(.top) {
            PlazaToolbar(back: { dismiss() }) {
                PlazaText(value: copy.text("post_detail_title"), size: 18, color: PlazaPalette.toolbarContent)
            } trailing: { if let post { PlazaPostMenu(post: post, store: store, color: PlazaPalette.toolbarContent) } }
        }
        .nativeScrollBar(.bottom) {
            if post != nil { replyBar }
        }
        .navigationDestination(item: $selected) { id in PlazaDetailView(postID: id, store: store) }
        .task { await load(force: false) }
        .task { await composer.loadAvatar() }
        .onChange(of: store.structureRevision) { _, _ in Task { await load(force: true) } }
        .onChange(of: scenePhase) { _, phase in if phase == .active { Task { await load(force: false) } } }
        .onChange(of: focused) { _, value in if value { stickers = false } }
        .onReceive(NotificationCenter.default.publisher(for: UIResponder.keyboardWillShowNotification)) { note in
            guard focused, let frame = note.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? CGRect else { return }
            let inset = (UIApplication.shared.connectedScenes.first as? UIWindowScene)?.windows.first(where: \.isKeyWindow)?.safeAreaInsets.bottom ?? 0
            stickerKeyboardHeight = max(180, frame.height - inset)
        }
        .alert(copy.text("policy_title"), isPresented: $policy) {
            Button(copy.text("cancel"), role: .cancel) {}
            Button(copy.text("policy_accept")) {
                do { try PlazaPolicy.accept(uid: store.uid); send() } catch { composer.error = error }
            }
        } message: { Text(copy.text("policy_body")) }
        .plazaErrorAlert(store: store, copy: copy)
        .plazaScreen()
    }
    private var replyBar: some View {
        VStack(spacing: 0) {
            if composer.draft.replyTo != postID, let name = composer.draft.replyName {
                HStack(spacing: 10) {
                    RoundedRectangle(cornerRadius: 1.5).fill(PlazaPalette.primary).frame(width: 3)
                    VStack(alignment: .leading, spacing: 2) {
                        PlazaText(value: copy.text("reply") + " " + name, size: 13, weight: 600, color: PlazaPalette.accent).lineLimit(1)
                        PlazaText(value: composer.draft.replyPreview ?? "", size: 13, color: Theme.v3Text2).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button { composer.edit { $0.replyTo = postID; $0.replyName = nil; $0.replyPreview = nil } } label: {
                        PlazaIcon(glyph: .close).frame(width: 36, height: 36)
                    }.accessibilityLabel(copy.text("close"))
                }.fixedSize(horizontal: false, vertical: true).padding(8)
                    .background(PlazaPalette.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 16))
                    .padding(.horizontal, 12).padding(.top, 10)
            }
            if let error = composer.error {
                PlazaText(value: copy.error(error), size: 13, color: Theme.v3Danger).padding(.horizontal, 16).padding(.top, 8)
            }
            HStack(spacing: 0) {
                Button {
                    if stickers { stickers = false; focused = true }
                    else { focused = false; stickers = true }
                } label: {
                    // Shared chat composer style (2026-09-24): 48pt hit area, textAccent tint.
                    Group {
                        if stickers { Image(systemName: "keyboard").font(.system(size: 22)) }
                        else { PlazaIcon(glyph: .emoji) }
                    }.foregroundStyle(Theme.v3TextAccent).frame(width: 48, height: 48).contentShape(.rect)
                }.accessibilityLabel(copy.text("sticker_title"))
                TextField(text: Binding(get: { composer.draft.text }, set: { value in composer.edit { $0.text = value } }), axis: .vertical) {
                    Text(copy.text("comment_hint")).foregroundStyle(Theme.v3Text2)
                }
                    .font(.custom("Montserrat-Regular", size: 15)).lineLimit(1...4).focused($focused)
                    // Disabled while sending: text steps back to v3_text_2.
                    .foregroundStyle(composer.sending ? Theme.v3Text2 : Theme.v3Text1).tint(Theme.v3TextAccent)
                    .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 48)
                    .background(ChatComposerStyle.composerField, in: RoundedRectangle(cornerRadius: 22))
                    .padding(.leading, 2).padding(.trailing, 4)
                    .accessibilityIdentifier("plaza-reply-input")
                Button { if PlazaPolicy.accepted(uid: store.uid) { send() } else { policy = true } } label: {
                    let enabled = composer.canSend && !store.busy
                    Group { if composer.sending { ProgressView().tint(Theme.v3TextAccent) } else { PlazaIcon(glyph: .send, size: 20) } }
                        .frame(width: 40, height: 40)
                        .foregroundStyle(enabled ? Color.white : Theme.v3TextAccent.opacity(0.45))
                        .background(enabled ? AnyShapeStyle(PlazaPalette.primary) : AnyShapeStyle(ChatComposerStyle.sendDisabled), in: Circle())
                        .frame(width: 48, height: 48).contentShape(.rect)
                }.disabled(!composer.canSend || store.busy).accessibilityLabel(copy.text("send"))
            }.padding(.horizontal, 8).padding(.vertical, 10).disabled(composer.sending)
            if stickers {
                PlazaStickerPicker(inline: true, position: stickerPosition) { sticker in
                    guard !composer.sending else { return }
                    if let post {
                        let reaction = post.reactions?.first { $0.stickerId == sticker.id }
                            ?? PlazaReaction(emoji: "sticker:\(sticker.id)", count: 0, selected: false, stickerId: sticker.id)
                        Task { await store.react(post, reaction) }
                    }
                }.frame(height: stickerKeyboardHeight)
            }
        }.frame(maxWidth: 720).frame(maxWidth: .infinity)
            .background {
                if #unavailable(iOS 26) { ChatComposerStyle.composerSurface.ignoresSafeArea(edges: .bottom) }
            }
    }
    private func load(force: Bool) async {
        guard !store.deleted.contains(postID) else { return }
        do { error = nil; try await store.fetch(postID, force: force) }
        catch is CancellationError { return }
        catch { self.error = error }
        if post != nil { await loadComments(reset: true) }
    }
    private func loadComments(reset: Bool) async { await comments.load(store: store, replyTo: postID, reset: reset) }
    private func send() {
        Task {
            if await composer.send(store: store) != nil {
                focused = false; stickers = false
                await load(force: true)
            }
        }
    }
}

extension View {
    func plazaErrorAlert(store: PlazaStore, copy: PlazaCopy) -> some View {
        alert(copy.text("error_title"), isPresented: Binding(get: { store.failure != nil }, set: { if !$0 { store.failure = nil } })) {
            Button(copy.text("understood")) { store.failure = nil }
        } message: { if let error = store.failure { Text(copy.error(error)) } }
    }
}
