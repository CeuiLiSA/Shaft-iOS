import SwiftUI

struct CommunityCommentPage: Decodable, Sendable {
    let items: [PlazaPost]
    let nextBefore: Int64?
    let nextAfter: Int64?
    let totalCount: Int
}

extension PlazaAPI {
    func artlistComments(uid: Int64, list: Int64, before: Int64? = nil, thread: Int64? = nil,
                         after: Int64? = nil) async throws -> CommunityCommentPage {
        var query: [URLQueryItem] = [
            .init(name: "targetType", value: "artlist"), .init(name: "targetId", value: String(list)),
            .init(name: "limit", value: "20"), .init(name: "previewLimit", value: "2")
        ]
        for (name, value) in [("before", before), ("threadId", thread), ("after", after)] {
            if let value { query.append(.init(name: name, value: String(value))) }
        }
        return try await request(uid: uid, path: "v1/plaza/comments", query: query)
    }

    func artlistCommentCount(uid: Int64, list: Int64) async throws -> Int {
        struct Summary: Decodable { let totalCount: Int }
        let result: Summary = try await request(uid: uid, path: "v1/plaza/comments/summary", query: [
            .init(name: "targetType", value: "artlist"), .init(name: "targetId", value: String(list))
        ])
        return result.totalCount
    }

    func createArtlistComment(uid: Int64, list: Int64, text: String, parent: Int64?, requestID: UUID) async throws -> PlazaPost {
        struct Comment: Encodable {
            let targetType = "artlist"
            let targetId: Int64
            let requestId: String
            let text: String
            let displayName: String
            let avatarUrl: String?
            let replyTo: Int64?
            let policyVersion = PlazaPolicy.version
        }
        let actor = await CommunityActorMetadata.load(owner: uid)
        let body = Comment(targetId: list, requestId: requestID.uuidString.lowercased(), text: text,
                           displayName: actor.displayName ?? "", avatarUrl: actor.avatarUrl, replyTo: parent)
        return try await request(uid: uid, path: "v1/plaza/comments", method: "POST", body: JSONEncoder().encode(body))
    }
}

@MainActor @Observable
final class ArtlistCommentsModel {
    struct Replies {
        var ids: [Int64] = []
        var next: Int64?
        var loaded = false
        var loading = false
        var failure: Error?
    }

    let listID: Int64
    let store: PlazaStore
    private(set) var roots: [Int64] = []
    private(set) var replies: [Int64: Replies] = [:]
    private(set) var total: Int?
    private(set) var next: Int64?
    private(set) var loaded = false
    private(set) var loading = false
    private(set) var failure: Error?
    private(set) var sending = false
    var sendFailure: Error?
    var draft = "" {
        didSet { if draft != oldValue { requestID = UUID() } }
    }
    var target: PlazaPost? {
        didSet { if target?.id != oldValue?.id { requestID = UUID() } }
    }
    private var requestID = UUID()
    private var generation = UUID()
    private var previewIDs: [Int64: [Int64]] = [:]

    init(listID: Int64) {
        self.listID = listID
        store = PlazaStore()
    }

    func load(reset: Bool = false) async {
        guard store.uid > 0 else { return }
        if !reset, loading || (loaded && next == nil) { return }
        let cursor = reset ? nil : next
        let token = UUID()
        generation = token
        loading = true
        failure = nil
        defer { if generation == token { loading = false } }
        do {
            let result = try await readPage(before: cursor)
            guard generation == token, !Task.isCancelled else { return }
            if reset { previewIDs.removeAll() }
            for root in result.items {
                let preview = root.repliesPreview ?? []
                previewIDs[root.id] = preview.map(\.id)
                store.accept(root)
                preview.forEach(store.accept)
            }
            roots = unique((reset ? [] : roots) + result.items.map(\.id))
            next = result.nextBefore == cursor ? nil : result.nextBefore
            total = result.totalCount
            loaded = true
        } catch {
            if generation == token, !Task.isCancelled { failure = error }
        }
    }

    func children(of root: PlazaPost) -> [PlazaPost] {
        let ids = replies[root.id].flatMap { $0.loaded ? $0.ids : nil } ?? previewIDs[root.id] ?? []
        return ids.compactMap { store.posts[$0] }.filter { !store.deleted.contains($0.id) }
    }

    func remaining(for root: PlazaPost) -> Int {
        let current = replies[root.id]
        if current?.loaded == true, current?.next == nil { return 0 }
        return max(current?.next == nil ? 0 : 1, root.replyCount - children(of: root).count)
    }

    func expand(_ root: PlazaPost) async {
        var current = replies[root.id] ?? Replies()
        guard !current.loading, !current.loaded || current.next != nil else { return }
        let structure = store.structureRevision
        current.loading = true
        current.failure = nil
        replies[root.id] = current
        defer {
            if structure == store.structureRevision {
                current.loading = false
                replies[root.id] = current
            }
        }
        do {
            let page = try await readPage(thread: root.id, after: current.next)
            guard structure == store.structureRevision, !store.deleted.contains(root.id) else { return }
            page.items.forEach(store.accept)
            current.ids = unique(current.ids + page.items.map(\.id))
            current.next = page.nextAfter == current.next ? nil : page.nextAfter
            current.loaded = true
        } catch {
            if !Task.isCancelled { current.failure = error }
        }
    }

    func send() async -> Bool {
        let text = draft.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !sending, !text.isEmpty, text.unicodeScalars.count <= 2000 else { return false }
        sending = true
        sendFailure = nil
        defer { sending = false }
        do {
            let parent = target
            let post = try await PlazaAPI.shared.createArtlistComment(uid: store.uid, list: listID, text: text,
                                                                     parent: parent?.id, requestID: requestID)
            try Task.checkCancellation()
            store.accept(post)
            draft = ""
            target = nil
            if parent == nil { roots = unique([post.id] + roots) }
            await load(reset: true)
            if let parent, let root = store.posts[parent.threadRootId ?? parent.id] {
                if var expanded = replies[root.id], expanded.loaded {
                    expanded.ids = unique(expanded.ids + [post.id]).sorted()
                    replies[root.id] = expanded
                } else {
                    await expand(root)
                }
            }
            return true
        } catch {
            if !Task.isCancelled { sendFailure = error }
            return false
        }
    }

    func delete(_ post: PlazaPost) async {
        await store.delete(post)
        guard store.deleted.contains(post.id) else { return }
        replies = replies.filter { $0.key != post.id }.mapValues { expansion in
            var result = expansion
            result.ids.removeAll { $0 == post.id }
            result.loading = false
            return result
        }
        roots.removeAll { $0 == post.id }
        await load(reset: true)
    }

    func block(_ uid: Int64) async {
        let structure = store.structureRevision
        await store.block(uid, selected: true)
        guard store.structureRevision != structure else { return }
        replies.removeAll()
        previewIDs.removeAll()
        if target?.uid == uid { target = nil }
        await load(reset: true)
    }

    private func readPage(before: Int64? = nil, thread: Int64? = nil, after: Int64? = nil) async throws -> CommunityCommentPage {
        for _ in 0..<3 {
            let revision = store.revision
            let page = try await PlazaAPI.shared.artlistComments(uid: store.uid, list: listID, before: before, thread: thread, after: after)
            try Task.checkCancellation()
            if revision == store.revision { return page }
        }
        throw PlazaFailure(key: "generic_error")
    }

    private func unique(_ ids: [Int64]) -> [Int64] {
        var seen = Set<Int64>()
        return ids.filter { seen.insert($0).inserted }
    }
}

struct ArtlistCommentThreads: View {
    let model: ArtlistCommentsModel
    let owner: Int64
    let initialCount: Int
    let onReply: (PlazaPost) -> Void
    @Environment(OnboardingStore.self) private var language
    @Environment(\.colorScheme) private var scheme

    private var copy: ArtlistCopy { .init(tag: language.activeTag) }
    private var plaza: PlazaCopy { .init(tag: language.activeTag) }

    var body: some View {
        LazyVStack(alignment: .leading, spacing: 0) {
            PlazaText(value: plaza.format("comments_title", String(model.total ?? initialCount)), size: 13.5, weight: 600,
                      color: Theme.v3Text2)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).padding(.vertical, 10)
                .background(ArtlistPalette.primary.opacity(scheme == .dark ? 0.10 : 0.06))
                .overlay(alignment: .bottom) { Rectangle().fill(ArtlistPalette.hairline).frame(height: 0.5) }
                .accessibilityAddTraits(.isHeader)
            if model.store.uid <= 0 {
                PlazaStateView(text: language.t(.artlistLoginRequired))
            } else if !model.loaded && model.failure == nil {
                PlazaSkeleton().padding(.top, 6)
            } else if model.roots.isEmpty, model.failure == nil {
                PlazaStateView(text: copy.text("comment_empty_artlist")).frame(minHeight: 320)
            }
            ForEach(model.roots, id: \.self) { id in
                if let root = model.store.posts[id], !model.store.deleted.contains(id) {
                    entry(root, child: false)
                    ForEach(model.children(of: root)) { child in entry(child, child: true) }
                    let state = model.replies[root.id]
                    if model.remaining(for: root) > 0 || state?.failure != nil {
                        Button {
                            Task { await model.expand(root) }
                        } label: {
                            PlazaText(value: state?.loading == true ? copy.text("comment_loading_replies")
                                      : state?.failure != nil ? language.t(.actionRetry)
                                      : copy.format("comment_read_more_replies", String(model.remaining(for: root))),
                                      size: 13, weight: 600, color: ArtlistPalette.accent)
                                .frame(minHeight: 44)
                        }
                        .buttonStyle(PlazaPressStyle()).disabled(state?.loading == true)
                        .padding(.leading, 64).padding(.trailing, 16)
                        .accessibilityIdentifier("artlist-comment-expand-\(id)")
                    }
                    Rectangle().fill(Theme.v3PageDivider).frame(height: 0.5)
                }
            }
            if let failure = model.failure {
                PlazaStateView(text: plaza.error(failure), error: true, actionTitle: language.t(.actionRetry)) {
                    Task { await model.load(reset: !model.loaded) }
                }
            } else if let next = model.next {
                ProgressView().padding(16).frame(maxWidth: .infinity)
                    .task(id: next) { await model.load() }
            }
        }
        .task {
            if !model.loaded, model.failure == nil { await model.load(reset: true) }
        }
        .plazaErrorAlert(store: model.store, copy: plaza)
    }

    private func entry(_ post: PlazaPost, child: Bool) -> some View {
        ArtlistCommentEntry(post: post, model: model, owner: owner, child: child) { onReply(post) }
    }
}

private struct ArtlistCommentEntry: View {
    let post: PlazaPost
    let model: ArtlistCommentsModel
    let owner: Int64
    let child: Bool
    let reply: () -> Void
    @Environment(OnboardingStore.self) private var language
    @State private var expanded = false
    @State private var fullHeight: CGFloat = 0
    @State private var shortHeight: CGFloat = 0
    @State private var stickers = false
    @State private var deleting = false
    @State private var reporting = false
    @State private var blocking = false
    @State private var photo: Int?
    private var copy: ArtlistCopy { .init(tag: language.activeTag) }
    private var plaza: PlazaCopy { .init(tag: language.activeTag) }

    var body: some View {
        HStack(alignment: .top, spacing: child ? 10 : 12) {
            NavigationLink(value: AppRoute.userProfile(post.uid)) {
                ArtlistAvatar(name: post.displayName, url: post.avatarUrl, size: child ? 30 : 36)
            }.buttonStyle(.plain).accessibilityLabel(post.displayName)
            VStack(alignment: .leading, spacing: 0) {
                header
                if child, let name = post.replyToDisplayName, !name.isEmpty {
                    PlazaText(value: "\(copy.text("comment_reply_to_prefix")) \(name)", size: 12, weight: 500, color: ArtlistPalette.accent)
                        .lineLimit(1).padding(.top, 2)
                }
                if !post.text.isEmpty { message.padding(.top, 5) }
                if !post.images.isEmpty { images.padding(.top, 8) }
                reactions.padding(.top, 6)
                HStack(spacing: 8) {
                    PlazaText(value: relativeDate, size: 12, weight: 500, color: Theme.v3Text2)
                    Button(action: reply) {
                        PlazaText(value: plaza.text("reply"), size: 12.5, weight: 600)
                            .padding(.horizontal, 10).frame(minHeight: 30).contentShape(Rectangle())
                    }.buttonStyle(PlazaPressStyle())
                }.padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, child ? 64 : 16).padding(.trailing, 16)
        .padding(.top, child ? 10 : 14).padding(.bottom, 10)
        .sheet(isPresented: $stickers) {
            PlazaStickerPicker { sticker in
                stickers = false
                let reaction = post.reactions?.first { $0.stickerId == sticker.id }
                    ?? PlazaReaction(emoji: "sticker:\(sticker.id)", count: 0, selected: false, stickerId: sticker.id)
                Task { await model.store.react(post, reaction) }
            }
            .presentationDetents([.height(420)]).presentationDragIndicator(.visible)
            .presentationCornerRadius(28).presentationBackground(Theme.v3MenuBg)
        }
        .sheet(isPresented: $reporting) { PlazaReportView(post: post, store: model.store) }
        .confirmationDialog(plaza.text("delete_confirm"), isPresented: $deleting, titleVisibility: .visible) {
            Button(plaza.text("delete_confirm_yes"), role: .destructive) { Task { await model.delete(post) } }
        }
        .confirmationDialog(plaza.text("block_user"), isPresented: $blocking, titleVisibility: .visible) {
            Button(plaza.text("block_user"), role: .destructive) {
                Task {
                    await model.block(post.uid)
                }
            }
        }
        .fullScreenCover(isPresented: Binding(get: { photo != nil }, set: { if !$0 { photo = nil } })) {
            PlazaImageViewer(postID: post.id, store: model.store, initialIndex: photo ?? 0)
        }
    }

    private var header: some View {
        HStack(spacing: 6) {
            if owner == post.uid {
                PlazaText(value: copy.text("comment_badge_author"), size: 10.5, weight: 700, color: ArtlistPalette.accent)
                    .padding(.horizontal, 6).padding(.vertical, 2)
                    .background(ArtlistPalette.primary.opacity(0.15), in: Capsule())
            }
            PlazaText(value: post.displayName, size: child ? 13 : 14, weight: 700).lineLimit(1)
            Spacer(minLength: 0)
            Menu {
                Button(plaza.text("reply"), action: reply)
                if !post.text.isEmpty {
                    Button(copy.text("artlist_detail_copy")) { UIPasteboard.general.string = post.text }
                }
                if post.uid == model.store.uid {
                    Button(plaza.text("delete"), role: .destructive) { deleting = true }
                } else {
                    Button(plaza.text("report_post")) { reporting = true }
                    Button(plaza.text("block_user"), role: .destructive) { blocking = true }
                }
            } label: {
                PlazaIcon(glyph: .more, size: 18).foregroundStyle(Theme.v3Text2)
                    .frame(width: 40, height: 30).contentShape(Rectangle())
            }.accessibilityLabel(plaza.text("more_menu"))
        }
    }

    private var message: some View {
        VStack(alignment: .leading, spacing: 2) {
            commentText.lineLimit(expanded ? nil : 4).fixedSize(horizontal: false, vertical: true)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(alignment: .topLeading) {
                    commentText.lineLimit(nil).fixedSize(horizontal: false, vertical: true).hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { fullHeight = $0 }
                    commentText.lineLimit(4).fixedSize(horizontal: false, vertical: true).hidden()
                        .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { shortHeight = $0 }
                }
            if fullHeight > shortHeight + 1 {
                Button { expanded.toggle() } label: {
                    PlazaText(value: copy.text(expanded ? "comment_see_less" : "comment_see_all"),
                              size: 13, weight: 600, color: ArtlistPalette.accent)
                        .padding(.vertical, 4)
                }.buttonStyle(PlazaPressStyle())
            }
        }
    }

    private var commentText: some View {
        PlazaText(value: post.text, size: child ? 14 : 14.5, lineHeight: child ? 21.28 : 22.04)
    }

    private var images: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(Array(post.images.enumerated()), id: \.element.id) { index, image in
                    Button { photo = index } label: {
                        PlazaRemoteImage(url: URL(string: image.url), pixels: 384, refresh: {
                            _ = try? await model.store.fetch(post.id, force: true)
                        })
                        .frame(width: post.images.count == 1 ? 128 : 58, height: post.images.count == 1 ? 112 : 58)
                        .clipShape(.rect(cornerRadius: 10))
                    }.buttonStyle(.plain)
                        .accessibilityLabel(plaza.format("image_accessibility", String(index + 1), String(post.images.count)))
                }
            }
        }.scrollIndicators(.hidden).artlistHorizontalRail()
    }

    private var reactions: some View {
        PlazaReactionLayout {
            PlazaPill(glyph: post.liked ? .heartFilled : .heart, count: post.likeCount, selected: post.liked,
                      label: plaza.text(post.liked ? "unlike" : "like")) { Task { await model.store.like(post) } }
                .accessibilityIdentifier("artlist-comment-like-\(post.id)")
            ForEach(post.reactions ?? []) { reaction in
                if let sticker = reaction.stickerId {
                    Button { Task { await model.store.react(post, reaction) } } label: {
                        HStack(spacing: 6) {
                            PlazaStickerImage(id: sticker).frame(width: 18, height: 18)
                            PlazaText(value: String(reaction.count), weight: 600,
                                      color: reaction.selected ? PlazaPalette.accent : Theme.v3Text2)
                        }
                        .padding(.horizontal, 12).frame(minHeight: 32)
                        .background(PlazaPalette.primary.opacity(reaction.selected ? 0.20 : 0.08), in: Capsule())
                        .overlay { Capsule().strokeBorder(PlazaPalette.primary.opacity(reaction.selected ? 0.30 : 0), lineWidth: 0.5) }
                        .frame(minHeight: 48).contentShape(Rectangle())
                    }.buttonStyle(PlazaPressStyle()).accessibilityLabel(plaza.text("react_post"))
                } else {
                    PlazaPill(emoji: reaction.emoji, count: reaction.count, selected: reaction.selected,
                              label: plaza.format("react_emoji", reaction.emoji)) { Task { await model.store.react(post, reaction) } }
                }
            }
            PlazaPill(glyph: .emoji, label: plaza.text("add_reaction")) { stickers = true }
        }.disabled(model.store.busy)
    }

    private var relativeDate: String {
        let formatter = RelativeDateTimeFormatter()
        formatter.locale = language.currentLocale
        formatter.unitsStyle = .short
        return formatter.localizedString(for: post.date, relativeTo: Date())
    }
}

struct ArtlistCommentComposer: View {
    @Bindable var model: ArtlistCommentsModel
    var focused: FocusState<Bool>.Binding
    @Environment(OnboardingStore.self) private var language
    @State private var policy = false

    private var copy: ArtlistCopy { .init(tag: language.activeTag) }
    private var plaza: PlazaCopy { .init(tag: language.activeTag) }
    private var canSend: Bool {
        !model.sending && !model.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 0) {
            if let target = model.target {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        PlazaText(value: "\(plaza.text("reply")) \(target.displayName)", size: 13, weight: 600,
                                  color: ArtlistPalette.accent).lineLimit(1)
                        PlazaText(value: target.text, size: 12, color: Theme.v3Text2).lineLimit(1)
                    }.frame(maxWidth: .infinity, alignment: .leading)
                    Button { model.target = nil } label: {
                        PlazaIcon(glyph: .close, size: 18).frame(width: 36, height: 36)
                    }.accessibilityLabel(plaza.text("close"))
                }
                .padding(.horizontal, 12)
                .background(ArtlistPalette.primary.opacity(0.08), in: .rect(cornerRadius: 14))
                .padding(.horizontal, 12).padding(.top, 8)
            }
            if let error = model.sendFailure {
                PlazaText(value: plaza.error(error), size: 13, color: Theme.v3Danger).padding(.horizontal, 16).padding(.top, 8)
            }
            HStack(spacing: 4) {
                TextField(copy.text("comment_input_hint_artlist"), text: $model.draft, axis: .vertical)
                    .font(.custom("Montserrat-Regular", size: 15)).lineLimit(1...4).focused(focused)
                    .foregroundStyle(Theme.v3Text1).tint(ArtlistPalette.accent)
                    .padding(.horizontal, 16).padding(.vertical, 12).frame(minHeight: 48)
                    .background(ChatComposerStyle.composerField, in: .rect(cornerRadius: 22))
                    .onChange(of: model.draft) { _, value in
                        if value.unicodeScalars.count > 2000 {
                            model.draft = String(String.UnicodeScalarView(value.unicodeScalars.prefix(2000)))
                        }
                    }
                    .accessibilityIdentifier("artlist-comment-input")
                Button {
                    if PlazaPolicy.accepted(uid: model.store.uid) { send() } else { policy = true }
                } label: {
                    Group {
                        if model.sending { ProgressView().tint(ArtlistPalette.accent) }
                        else { PlazaIcon(glyph: .send, size: 20) }
                    }
                    .frame(width: 40, height: 40).foregroundStyle(canSend ? .white : ArtlistPalette.accent.opacity(0.45))
                    .background(canSend ? ArtlistPalette.primary : ChatComposerStyle.sendDisabled, in: Circle())
                    .frame(width: 48, height: 48).contentShape(Rectangle())
                }
                .disabled(!canSend).accessibilityLabel(plaza.text("send"))
            }
            .padding(.leading, 12).padding(.trailing, 8).padding(.vertical, 10)
        }
        .frame(maxWidth: 720)
        .frame(maxWidth: .infinity)
        .background(ChatComposerStyle.composerSurface.ignoresSafeArea(edges: .bottom))
        .disabled(model.sending)
        .alert(plaza.text("policy_title"), isPresented: $policy) {
            Button(plaza.text("cancel"), role: .cancel) {}
            Button(plaza.text("policy_accept")) {
                do { try PlazaPolicy.accept(uid: model.store.uid); send() }
                catch { model.sendFailure = error }
            }
        } message: { Text(plaza.text("policy_body")) }
    }

    private func send() {
        Task { if await model.send() { focused.wrappedValue = false } }
    }
}
