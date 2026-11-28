import SwiftUI

@MainActor
@Observable
final class CommentsViewModel {
    let target: AppRoute.CommentTarget
    var comments: [CommentItem] = []
    var totalComments: Int?
    var nextUrl: String?
    var isLoading = false
    var isLoadingMore = false
    var errorMessage: String?
    private(set) var paginationError: String?
    /// Errors from row actions (delete) — shown as an alert, since the inline
    /// error overlay only renders on an empty list.
    var actionError: String?

    /// Replies keyed by parent comment id.
    var replies: [Int64: [CommentItem]] = [:]
    var loadingReplies: Set<Int64> = []
    var expandedReplies: Set<Int64> = []

    /// Signed-in user id — only that user's comments offer delete.
    @ObservationIgnored let myUserId: Int64? = KeychainTokenStore.shared.load()?.user?.id

    @ObservationIgnored private let api: PixivAPI
    @ObservationIgnored private let fetchPage: @MainActor (String?) async throws -> CommentsResponse
    @ObservationIgnored private var pageGeneration = 0

    init(target: AppRoute.CommentTarget, fetchPage: (@MainActor (String?) async throws -> CommentsResponse)? = nil) {
        self.target = target
        let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
        self.api = api
        self.fetchPage = fetchPage ?? { cursor in
            if let cursor { return try await api.nextPage(cursor) }
            switch target {
            case .illust(let id): return try await api.illustComments(id)
            case .novel(let id): return try await api.novelComments(id)
            }
        }
    }

    func loadIfNeeded() async {
        if comments.isEmpty { await load() }
    }

    func load() async {
        pageGeneration += 1
        let generation = pageGeneration
        isLoading = true
        isLoadingMore = false
        errorMessage = nil
        paginationError = nil
        defer { if pageGeneration == generation { isLoading = false } }
        do {
            let resp = try await fetchPage(nil)
            guard !Task.isCancelled, pageGeneration == generation else { return }
            comments = resp.comments
            totalComments = resp.totalComments
            nextUrl = resp.nextUrl
            replies.removeAll()
            expandedReplies.removeAll()
        } catch {
            if !Task.isCancelled, pageGeneration == generation {
                errorMessage = error.localizedDescription
            }
        }
    }

    func loadMore() async {
        guard let url = nextUrl, !isLoading, !isLoadingMore else { return }
        let generation = pageGeneration
        isLoadingMore = true
        paginationError = nil
        defer { if pageGeneration == generation { isLoadingMore = false } }
        do {
            let r = try await fetchPage(url)
            guard !Task.isCancelled, pageGeneration == generation else { return }
            var seen = Set(comments.map(\.id))
            comments.append(contentsOf: r.comments.filter { seen.insert($0.id).inserted })
            nextUrl = r.nextUrl == url ? nil : r.nextUrl
        } catch {
            if !Task.isCancelled, pageGeneration == generation {
                paginationError = error.localizedDescription
            }
        }
    }

    func toggleReplies(for commentId: Int64) async {
        if expandedReplies.contains(commentId) {
            expandedReplies.remove(commentId)
            return
        }
        expandedReplies.insert(commentId)
        // load if not yet fetched
        guard replies[commentId] == nil, !loadingReplies.contains(commentId) else { return }
        loadingReplies.insert(commentId)
        defer { loadingReplies.remove(commentId) }
        do {
            let resp: CommentsResponse
            switch target {
            case .illust: resp = try await api.illustCommentReplies(commentId)
            case .novel:  resp = try await api.novelCommentReplies(commentId)
            }
            replies[commentId] = resp.comments
        } catch {
            // leave nil so user can retry by collapsing/expanding
        }
    }

    func post(_ text: String, parentId: Int64? = nil) async -> Bool {
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else { return false }
        do {
            switch target {
            case .illust(let id): _ = try await api.postIllustComment(id, comment: trimmed, parentId: parentId)
            case .novel(let id):  _ = try await api.postNovelComment(id, comment: trimmed, parentId: parentId)
            }
            if let parentId {
                // refresh that thread; collapsed expand it again
                replies[parentId] = nil
                expandedReplies.insert(parentId)
                await toggleReplies(for: parentId)
                expandedReplies.insert(parentId) // toggleReplies inverts; ensure expanded
            } else {
                await load()
            }
            return true
        } catch {
            errorMessage = error.localizedDescription
            return false
        }
    }

    /// Delete one of the signed-in user's own comments — optimistic removal,
    /// re-inserted at its original position on failure (no full reload: that
    /// would wipe pagination and expanded threads for one failed row).
    func delete(_ comment: CommentItem, parentId: Int64? = nil) async {
        let removedIndex: Int?
        if let parentId {
            removedIndex = replies[parentId]?.firstIndex { $0.id == comment.id }
            replies[parentId]?.removeAll { $0.id == comment.id }
            // Upstream parity (CommentsDataSource): the parent's reply
            // affordance follows the remaining children.
            if replies[parentId]?.isEmpty == true {
                setHasReplies(false, for: parentId)
                expandedReplies.remove(parentId)
            }
        } else {
            removedIndex = comments.firstIndex { $0.id == comment.id }
            comments.removeAll { $0.id == comment.id }
        }
        if let total = totalComments { totalComments = max(0, total - 1) }
        do {
            let type: String
            switch target {
            case .illust: type = "illust"
            case .novel:  type = "novel"
            }
            _ = try await api.deleteComment(type: type, commentId: comment.id)
        } catch {
            if let parentId {
                var thread = replies[parentId] ?? []
                thread.insert(comment, at: min(removedIndex ?? thread.count, thread.count))
                replies[parentId] = thread
                setHasReplies(true, for: parentId)
            } else {
                comments.insert(comment, at: min(removedIndex ?? comments.count, comments.count))
            }
            if let total = totalComments { totalComments = total + 1 }
            actionError = error.localizedDescription
        }
    }

    private func setHasReplies(_ value: Bool, for commentId: Int64) {
        guard let idx = comments.firstIndex(where: { $0.id == commentId }) else { return }
        let c = comments[idx]
        comments[idx] = CommentItem(
            id: c.id, comment: c.comment, date: c.date, user: c.user,
            hasReplies: value, parentComment: c.parentComment, stamp: c.stamp
        )
    }
}

struct CommentsView: View {
    let target: AppRoute.CommentTarget
    @State private var vm: CommentsViewModel
    @State private var draft: String = ""
    @State private var isPosting = false
    @State private var replyTarget: CommentItem?
    @FocusState private var inputFocused: Bool
    @Environment(OnboardingStore.self) private var l10n

    init(target: AppRoute.CommentTarget) {
        self.target = target
        _vm = State(wrappedValue: CommentsViewModel(target: target))
    }

    var body: some View {
        let comments = CommentSpamFilter.visible(vm.comments)
        VStack(spacing: 0) {
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 12) {
                    ForEach(comments) { c in
                        CommentCell(
                            comment: c,
                            isExpanded: vm.expandedReplies.contains(c.id),
                            isLoadingReplies: vm.loadingReplies.contains(c.id),
                            replies: vm.replies[c.id].map(CommentSpamFilter.visible),
                            myUserId: vm.myUserId,
                            onToggleReplies: { Task { await vm.toggleReplies(for: c.id) } },
                            onReply: { target in
                                replyTarget = target
                                inputFocused = true
                            },
                            onDelete: { comment, parentId in
                                Task { await vm.delete(comment, parentId: parentId) }
                            }
                        )
                        Divider()
                    }
                    if let nextURL = vm.nextUrl, !vm.isLoading {
                        Group {
                            if let error = vm.paginationError {
                                InlineError(message: error) { Task { await vm.loadMore() } }
                            } else if vm.isLoadingMore {
                                ProgressView()
                            } else {
                                Color.clear
                            }
                        }
                        .frame(maxWidth: .infinity, minHeight: 40)
                        .task(id: nextURL) {
                            if vm.paginationError == nil { await vm.loadMore() }
                        }
                    }
                }
                .padding(.horizontal, 12)
                .padding(.vertical, 8)
            }
            .overlay {
                if vm.isLoading && vm.comments.isEmpty {
                    RowSkeletonList(count: 7) { AvatarRowSkeleton() }
                } else if vm.comments.isEmpty, let err = vm.errorMessage {
                    InlineError(message: err) { Task { await vm.load() } }.padding()
                } else if comments.isEmpty && !vm.isLoading && vm.nextUrl == nil {
                    ContentUnavailableView(l10n.t(.commentsEmpty), systemImage: "bubble.left.and.bubble.right")
                }
            }
            .refreshable { await vm.load() }

            VStack(alignment: .leading, spacing: 4) {
                if let r = replyTarget {
                    HStack(spacing: 6) {
                        Image(systemName: "arrowshape.turn.up.left")
                            .foregroundStyle(.tint)
                        Text(replyHint(for: r))
                            .font(.caption)
                            .foregroundStyle(.secondary)
                            .lineLimit(1)
                        Spacer()
                        Button {
                            replyTarget = nil
                        } label: {
                            Image(systemName: "xmark.circle.fill")
                                .foregroundStyle(.tertiary)
                        }
                    }
                    .padding(.horizontal, 8)
                }
                HStack(spacing: 8) {
                    TextField(l10n.t(.commentCompose), text: $draft, axis: .vertical)
                        .lineLimit(1...4)
                        .focused($inputFocused)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .background(Color(.secondarySystemBackground), in: .rect(cornerRadius: 8))
                    Button {
                        Task {
                            isPosting = true
                            let parentId = replyTarget?.id
                            if await vm.post(draft, parentId: parentId) {
                                draft = ""
                                replyTarget = nil
                                inputFocused = false
                            }
                            isPosting = false
                        }
                    } label: {
                        Image(systemName: isPosting ? "ellipsis" : "paperplane.fill")
                            .frame(width: 36, height: 36)
                            .foregroundStyle(.white)
                            .background(.tint, in: .circle)
                    }
                    .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isPosting)
                }
            }
            .padding(8)
            .background(.thinMaterial)
        }
        .navigationTitle(l10n.t(.commentsTitle))
        .navigationBarTitleDisplayMode(.inline)
        .task { await vm.loadIfNeeded() }
        .alert(vm.actionError ?? "", isPresented: Binding(
            get: { vm.actionError != nil },
            set: { if !$0 { vm.actionError = nil } }
        )) {}
    }

    private func replyHint(for c: CommentItem) -> String {
        let name = c.user?.name ?? ""
        return "@\(name)"
    }
}

private struct CommentCell: View {
    let comment: CommentItem
    let isExpanded: Bool
    let isLoadingReplies: Bool
    let replies: [CommentItem]?
    let myUserId: Int64?
    let onToggleReplies: () -> Void
    let onReply: (CommentItem) -> Void
    /// (comment, parentId) — parentId nil for top-level comments.
    let onDelete: (CommentItem, Int64?) -> Void

    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            commentRow(comment)
                .padding(.vertical, 4)
                .contextMenu { deleteMenu(comment, parentId: nil) }

            HStack(spacing: 14) {
                Button(action: { onReply(comment) }) {
                    Label(l10n.t(.commentReply), systemImage: "arrowshape.turn.up.left")
                        .font(.caption2)
                }
                if comment.hasReplies == true {
                    Button(action: onToggleReplies) {
                        Label(
                            isExpanded ? l10n.t(.commentHideReplies) : l10n.t(.commentShowReplies),
                            systemImage: isExpanded ? "chevron.up" : "chevron.down"
                        )
                        .font(.caption2)
                    }
                }
            }
            .buttonStyle(.borderless)
            .foregroundStyle(.tint)

            if isExpanded {
                if isLoadingReplies {
                    HStack { Spacer(); ProgressView().controlSize(.small); Spacer() }
                        .padding(.vertical, 4)
                } else if let replies, !replies.isEmpty {
                    VStack(alignment: .leading, spacing: 8) {
                        ForEach(replies) { reply in
                            HStack(alignment: .top) {
                                Color.clear.frame(width: 24)
                                commentRow(reply)
                            }
                            .padding(.vertical, 2)
                            .contextMenu { deleteMenu(reply, parentId: comment.id) }
                        }
                    }
                    .padding(.top, 4)
                }
            }
        }
    }

    /// Own comments only — pixiv lets you delete just your own.
    @ViewBuilder
    private func deleteMenu(_ c: CommentItem, parentId: Int64?) -> some View {
        if let mine = myUserId, c.user?.id == mine {
            Button(role: .destructive) {
                onDelete(c, parentId)
            } label: {
                Label(l10n.t(.actionDelete), systemImage: "trash")
            }
        }
    }

    @ViewBuilder
    private func commentRow(_ c: CommentItem) -> some View {
        HStack(alignment: .top, spacing: 12) {
            let image = PixivAsyncImage(url: avatar(c)).frame(width: 36, height: 36).clipShape(.circle)
            if let user = c.user {
                NavigationLink(value: AppRoute.userProfile(user.id)) { image }
                    .buttonStyle(.plain)
            } else {
                image
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(c.user?.name ?? "").font(.subheadline.bold())
                Text(c.comment ?? "").font(.callout)
                if let date = c.date {
                    Text(date).font(.caption2).foregroundStyle(.tertiary)
                }
            }
            Spacer(minLength: 0)
        }
    }

    private func avatar(_ c: CommentItem) -> URL? {
        (c.user?.profileImageUrls?.medium ?? c.user?.profileImageUrls?.px170x170)
            .flatMap(URL.init(string:))
    }
}

/// Bundled from Pixiv-Shaft's `comment.filter.rule.txt`.
enum CommentSpamFilter {
    private static let rules: [[NSRegularExpression]] = rulesText.split(whereSeparator: \.isNewline).compactMap { line in
        let fields = line.split(separator: ",", maxSplits: 1).map(String.init)
        guard fields.count == 2 else { return nil }
        let patterns: [String]
        switch fields[0] {
        case "0":
            patterns = [#"https?://([0-9a-zA-Z]+\.)*"# + NSRegularExpression.escapedPattern(for: fields[1])]
        case "1":
            patterns = [fields[1]]
        case "2":
            patterns = fields[1].components(separatedBy: "$$")
        default:
            return nil
        }
        let compiled = patterns.compactMap { try? NSRegularExpression(pattern: $0) }
        return compiled.count == patterns.count ? compiled : nil
    }

    @MainActor
    static func visible(_ comments: [CommentItem]) -> [CommentItem] {
        guard AppSettingsStore.shared.filterComment else { return comments }
        return comments.filter { !isSpam($0.comment ?? "") }
    }

    static func isSpam(_ comment: String) -> Bool {
        guard !comment.isEmpty else { return false }
        let range = NSRange(comment.startIndex..., in: comment)
        return rules.contains { $0.allSatisfy { $0.firstMatch(in: comment, range: range) != nil } }
    }

    private static let rulesText = #"""
    0,52m.site
    0,52m.tech
    0,88p.live
    0,bjhs8535ns.work
    0,discord.gg
    0,i50dh.info
    0,mm6.live
    0,p8m.live
    0,pp9.news
    0,pp9.store
    0,q33.live
    0,ur1.one
    0,wp8.email
    0,yesxdxw.xyz
    0,7mm.live
    0,33h.live
    0,77k.live
    0,55n.live
    1,https?://[0-9a-zA-Z.]+/portal\.php\?x=\d{4,}
    1,(资源|交易).*[Qq]{1,2}\d{9,}
    2,资源|交易$$[Qq扣]{1,2}$$\d{9,}
    2,资源|交易|莉$$[Qq扣]{1,2}$$[\d□○]{6,}
    1,https?://[0-9]{1,3}[a-zA-Z]{1,3}\.(live|site|icu|xyz|top|cfd|sbs|news|store|email|tech|work|shop)
    2,(微信|加微|威信|薇信|V信|v信|VX|vx|ｖｘ|ＶＸ|加v|加V)$$[0-9a-zA-Z_\-]{6,}
    2,(企鹅|🐧)$$\d{7,}
    1,(约炮|一夜情|包养|裸聊|找大保健|同城上门)
    2,(资源|福利|视频|图包|片源)$$(看主页|看简介|看bio|看Bio|看头像|主页简介|私我|私信我)
    1,[①②③④⑤⑥⑦⑧⑨⑩⓪]{4,}
    1,[０１２３４５６７８９]{7,}
    1,t\.me/[+]?[A-Za-z0-9_]{5,}
    1,(群号|Q群|q群)[^\n]{0,10}\d{6,}
    1,(刷单|代刷)[^\n]{0,10}(微信|vx|VX|扣|qq|QQ)
    """#
}
