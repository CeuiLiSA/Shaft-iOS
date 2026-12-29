import SwiftUI

@MainActor
@Observable
final class CommentsViewModel {
    let target: AppRoute.CommentTarget
    var comments: [CommentItem] = []
    private(set) var postedTopLevelID: Int64?
    var totalComments: Int?
    var nextUrl: String?
    /// Author disabled comments (`comment_access_control == 1`, `22e168788`).
    var isCommentsDisabled: Bool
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
    var loadedReplies: Set<Int64> = []

    /// Signed-in user id — only that user's comments offer delete.
    @ObservationIgnored let myUserId: Int64? = KeychainTokenStore.shared.load()?.user?.id

    @ObservationIgnored private let api: PixivAPI
    @ObservationIgnored private let fetchPage: @MainActor (String?) async throws -> CommentsResponse
    @ObservationIgnored private var pageGeneration = 0

    init(target: AppRoute.CommentTarget, fetchPage: (@MainActor (String?) async throws -> CommentsResponse)? = nil) {
        self.target = target
        switch target {
        case .illust(let id, _):
            self.isCommentsDisabled = InteractionStore.shared.isIllustCommentsDisabled(id: id)
        case .novel(let id, _):
            self.isCommentsDisabled = InteractionStore.shared.isNovelCommentsDisabled(id: id)
        }
        let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
        self.api = api
        self.fetchPage = fetchPage ?? { cursor in
            if let cursor { return try await api.nextPage(cursor) }
            switch target {
            case .illust(let id, _): return try await api.illustComments(id)
            case .novel(let id, _): return try await api.novelComments(id)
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
            applyCommentAccessControl(resp.commentAccessControl)
            comments = resp.visibleComments()
            totalComments = resp.totalComments
            nextUrl = resp.nextUrl
            replies.removeAll()
            loadedReplies.removeAll()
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
            applyCommentAccessControl(r.commentAccessControl)
            var seen = Set(comments.map(\.id))
            comments.append(contentsOf: r.visibleComments().filter { seen.insert($0.id).inserted })
            nextUrl = r.nextUrl == url ? nil : r.nextUrl
        } catch {
            if !Task.isCancelled, pageGeneration == generation {
                paginationError = error.localizedDescription
            }
        }
    }

    func loadReplies(for commentId: Int64) async {
        guard !loadingReplies.contains(commentId) else { return }
        loadingReplies.insert(commentId)
        let generation = pageGeneration
        defer { loadingReplies.remove(commentId) }
        do {
            let resp: CommentsResponse
            switch target {
            case .illust: resp = try await api.illustCommentReplies(commentId)
            case .novel:  resp = try await api.novelCommentReplies(commentId)
            }
            guard !Task.isCancelled, generation == pageGeneration,
                  comments.contains(where: { $0.id == commentId }) else { return }
            let serverIDs = Set(resp.comments.map(\.id))
            let localReplies = replies[commentId, default: []].filter { !serverIDs.contains($0.id) }
            replies[commentId] = localReplies + resp.comments
            loadedReplies.insert(commentId)
        } catch {
            if !Task.isCancelled, generation == pageGeneration {
                actionError = error.localizedDescription
            }
        }
    }

    func applyCommentAccessControl(_ control: Int?) {
        guard let control else { return }
        isCommentsDisabled = control == PixivCommentAccessControl.disabled
        InteractionStore.shared.updateCommentAccessControl(for: target, control: control)
    }

    func post(_ text: String, stampID: Int64? = nil, parentId: Int64? = nil) async -> Bool {
        guard !isCommentsDisabled else { return false }
        let trimmed = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty || stampID != nil else { return false }
        do {
            let response: PostedCommentResponse
            switch target {
            case .illust(let id, _):
                response = try await api.postIllustComment(id, comment: trimmed, parentId: parentId, stampID: stampID)
            case .novel(let id, _):
                response = try await api.postNovelComment(id, comment: trimmed, parentId: parentId, stampID: stampID)
            }
            guard let posted = response.comment else {
                if let parentId {
                    setHasReplies(true, for: parentId)
                    await loadReplies(for: parentId)
                } else {
                    await load()
                    postedTopLevelID = comments.first?.id
                }
                return true
            }
            if isLoading {
                await load()
            }
            if let parentId {
                setHasReplies(true, for: parentId)
                if replies[parentId, default: []].contains(where: { $0.id == posted.id }) { return true }
                replies[parentId, default: []].insert(posted, at: 0)
            } else {
                if comments.contains(where: { $0.id == posted.id }) { return true }
                comments.insert(posted, at: 0)
                postedTopLevelID = posted.id
            }
            if let total = totalComments { totalComments = total + 1 }
            return true
        } catch {
            actionError = error.localizedDescription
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
            if loadedReplies.contains(parentId), replies[parentId]?.isEmpty == true {
                setHasReplies(false, for: parentId)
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
    @State private var vm: CommentsViewModel
    @State private var draft = ""
    @State private var isPosting = false
    @State private var replyTarget: ReplyTarget?
    @State private var pendingDelete: (comment: CommentItem, parentID: Int64?)?
    @State private var showEmojiPanel = false
    @State private var stampTab = false
    @State private var stamps: [CommentItem.CommentStamp]?
    @State private var stampError: String?
    @State private var selectedStampID: Int64?
    @State private var translations: [Int64: String] = [:]
    @State private var translating: Set<Int64> = []
    @FocusState private var inputFocused: Bool
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.verticalSizeClass) private var verticalSizeClass

    private struct ReplyTarget {
        let comment: CommentItem
        let threadID: Int64
    }

    init(target: AppRoute.CommentTarget) {
        self.init(model: CommentsViewModel(target: target))
    }

    init(model: CommentsViewModel) {
        _vm = State(wrappedValue: model)
    }

    var body: some View {
        let visibleComments = CommentSpamFilter.visible(vm.comments)
        VStack(spacing: 0) {
            toolbar
            commentList
            if vm.isCommentsDisabled {
                if !visibleComments.isEmpty {
                    commentsDisabledBottomBar
                }
            } else {
                composer
            }
        }
        .background(Theme.v3Bg.ignoresSafeArea())
        .toolbar(.hidden, for: .navigationBar)
        .task { await vm.loadIfNeeded() }
        .onChange(of: vm.isCommentsDisabled) { _, disabled in
            if disabled {
                replyTarget = nil
                showEmojiPanel = false
                inputFocused = false
            }
        }
        .onChange(of: showEmojiPanel) { _, shown in
            if !shown { selectedStampID = nil }
        }
        .onChange(of: stampTab) { _, _ in selectedStampID = nil }
        .alert(vm.actionError ?? "", isPresented: Binding(
            get: { vm.actionError != nil },
            set: { if !$0 { vm.actionError = nil } }
        )) {}
        .alert(l10n.t(.actionDelete), isPresented: Binding(
            get: { pendingDelete != nil },
            set: { if !$0 { pendingDelete = nil } }
        ), presenting: pendingDelete) { target in
            Button(l10n.t(.actionDelete), role: .destructive) {
                Task { await vm.delete(target.comment, parentId: target.parentID) }
            }
            Button(l10n.t(.actionCancel), role: .cancel) {}
        } message: { _ in
            Text(l10n.t(.commentDeleteConfirm))
        }
    }

    private var toolbar: some View {
        ZStack(alignment: .leading) {
            Text(l10n.t(.commentsTitle))
                .font(.system(size: 18))
                .frame(maxWidth: .infinity)
                .accessibilityAddTraits(.isHeader)

            Button { dismiss() } label: {
                Image("plaza-back")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 24, height: 24)
                    .shadow(color: .black.opacity(0.45), radius: 1.5, y: 1)
                    .frame(width: 56, height: 56)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(l10n.t(.commentBack))
        }
        .foregroundStyle(.white)
        .frame(height: 56)
        .background(PlazaPalette.primary.ignoresSafeArea(edges: .top))
        .zIndex(1)
    }

    private var commentList: some View {
        let comments = CommentSpamFilter.visible(vm.comments)
        let lastID = comments.last?.id
        return ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(spacing: 0) {
                    Color.clear.frame(height: 0).id("comments-top")
                    ForEach(comments) { comment in
                        mainRow(comment)
                        if comment.id != lastID { V3CommentDivider() }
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
            }
            .scrollIndicators(.hidden)
            .scrollDismissesKeyboard(.interactively)
            .overlay {
                if vm.isLoading && vm.comments.isEmpty {
                    V3CommentSkeletons(style: .main, count: 6)
                        .frame(maxHeight: .infinity, alignment: .top)
                        .clipped()
                } else if vm.comments.isEmpty, let error = vm.errorMessage {
                    InlineError(message: error) { Task { await vm.load() } }.padding()
                } else if comments.isEmpty && vm.nextUrl == nil {
                    if vm.isCommentsDisabled {
                        VStack(spacing: 14) {
                            Image(systemName: "bubble.left.and.exclamationmark.bubble.right")
                                .font(.system(size: 48, weight: .light))
                                .foregroundStyle(Theme.brand.opacity(0.60))
                                .accessibilityHidden(true)
                            Text(Module7Copy(tag: l10n.activeTag)("comments_disabled_by_author"))
                                .font(.system(size: 14))
                                .foregroundStyle(Theme.v3Text2)
                                .multilineTextAlignment(.center)
                        }
                        .padding(.horizontal, 24)
                    } else {
                        Text(l10n.t(.commentsEmpty))
                            .font(.system(size: 14))
                            .foregroundStyle(Theme.v3Text3)
                    }
                }
            }
            .refreshable { await vm.load() }
            .onChange(of: vm.postedTopLevelID) { _, id in
                guard id != nil else { return }
                withAnimation { proxy.scrollTo("comments-top", anchor: .top) }
            }
        }
    }

    private func mainRow(_ comment: CommentItem) -> some View {
        let replies = vm.replies[comment.id].map(CommentSpamFilter.visible)
        return V3CommentRow(comment: comment, isAuthor: isAuthor(comment), style: .main) {
            rowActions(comment, parentID: nil, style: .main)
            if let replies, !replies.isEmpty {
                VStack(spacing: 0) {
                    ForEach(replies) { reply in
                        V3CommentRow(comment: reply, isAuthor: isAuthor(reply), style: .reply) {
                            rowActions(reply, parentID: comment.id, style: .reply)
                        }
                        .contextMenu { commentMenu(reply, parentID: comment.id) }
                        if reply.id != replies.last?.id {
                            V3CommentDivider().padding(.leading, 32)
                        }
                    }
                }
                .padding(.horizontal, 10)
                .padding(.vertical, 4)
                .background(Theme.v3Surface2, in: .rect(cornerRadius: 16))
                .padding(.top, 10)
            }
        }
        .contextMenu { commentMenu(comment, parentID: nil) }
    }

    private func isAuthor(_ comment: CommentItem) -> Bool {
        vm.target.authorID.map { $0 == comment.user?.id } ?? false
    }

    private func isMine(_ comment: CommentItem) -> Bool {
        vm.myUserId.map { $0 == comment.user?.id } ?? false
    }

    @ViewBuilder
    private func rowActions(_ comment: CommentItem, parentID: Int64?, style: V3CommentRowStyle) -> some View {
        if let translation = translations[comment.id] {
            V3CommentDivider().padding(.top, 8)
            style.text(translation, color: style == .reply ? Theme.v3Text3 : Theme.v3Text2)
                .padding(.top, 8)
        }
        HStack(spacing: 8) {
            if !isMine(comment) && !vm.isCommentsDisabled {
                commentPill(l10n.t(.commentReply), icon: "arrowshape.turn.up.left.fill", style: style) {
                    startReply(comment, parentID: parentID)
                }
            }
            if parentID == nil, comment.hasReplies == true, !vm.loadedReplies.contains(comment.id) {
                commentPill(
                    l10n.t(.commentShowReplies), icon: "chevron.down", style: style,
                    trailingIcon: true, loading: vm.loadingReplies.contains(comment.id)
                ) {
                    Task { await vm.loadReplies(for: comment.id) }
                }
            }
            if isMine(comment) {
                commentPill(l10n.t(.actionDelete), icon: "trash.fill", style: style, color: Theme.v3Danger) {
                    pendingDelete = (comment, parentID)
                }
            }
        }
        .padding(.top, style.bodyGap)
    }

    private func startReply(_ comment: CommentItem, parentID: Int64?) {
        guard !vm.isCommentsDisabled else { return }
        replyTarget = ReplyTarget(comment: comment, threadID: parentID ?? comment.id)
        showEmojiPanel = false
        inputFocused = true
    }

    /// Read-only bottom bar shown when the author disabled comments but older comments remain (`22e168788`).
    private var commentsDisabledBottomBar: some View {
        VStack(spacing: 0) {
            Rectangle()
                .fill(Theme.v3CardHairline)
                .frame(height: 0.5)
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.exclamationmark.bubble.right")
                    .font(.system(size: 15))
                    .foregroundStyle(Theme.v3Text2)
                    .accessibilityHidden(true)
                Text(Module7Copy(tag: l10n.activeTag)("comments_disabled_by_author"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.v3Text2)
            }
            .frame(maxWidth: .infinity)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
        }
        .background(Theme.v3Bg)
    }

    private func commentPill(
        _ title: String, icon: String, style: V3CommentRowStyle,
        color: Color = PlazaPalette.accent, trailingIcon: Bool = false, loading: Bool = false,
        action: @escaping () -> Void
    ) -> some View {
        Button(action: action) {
            HStack(spacing: trailingIcon ? 3 : 5) {
                if !trailingIcon && style != .reply { pillIcon(icon) }
                Text(title)
                    .font(.system(size: style == .reply ? 11.5 : 12, weight: .bold))
                    .lineLimit(1)
                if trailingIcon { pillIcon(icon) }
            }
            .foregroundStyle(color)
            .opacity(loading ? 0 : 1)
            .padding(.leading, 11)
            .padding(.trailing, style == .reply ? 11 : 13)
            .frame(minHeight: style == .reply ? 27 : 32)
            .background(Theme.v3Surface2, in: .capsule)
            .overlay {
                if loading { ProgressView().tint(color).controlSize(.small) }
            }
        }
        .buttonStyle(.plain)
        .disabled(loading)
    }

    private func pillIcon(_ name: String) -> some View {
        Image(systemName: name)
            .font(.system(size: name == "chevron.down" ? 8 : 12, weight: .bold))
            .frame(width: 14, height: 14)
            .accessibilityHidden(true)
    }

    @ViewBuilder
    private func commentMenu(_ comment: CommentItem, parentID: Int64?) -> some View {
        if let text = comment.comment, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
            Button {
                UIPasteboard.general.string = text
            } label: { Label(l10n.t(.artworkV3CopyComment), systemImage: "doc.on.doc") }

            if translations[comment.id] != nil {
                Button(l10n.t(.commentHideTranslation)) {
                    withAnimation(.easeInOut(duration: 0.2)) { translations[comment.id] = nil }
                }
            } else {
                Button {
                    Task { await translate(text, commentID: comment.id) }
                } label: { Label(l10n.t(.artworkV3Translate), systemImage: "character.bubble") }
                .disabled(translating.contains(comment.id))
            }
        }
        if !isMine(comment) && !vm.isCommentsDisabled {
            Button { startReply(comment, parentID: parentID) } label: {
                Label(l10n.t(.commentReply), systemImage: "arrowshape.turn.up.left")
            }
        }
        if let uid = comment.user?.id {
            NavigationLink(value: AppRoute.userProfile(uid)) {
                Label(l10n.t(.artworkV3ViewUser), systemImage: "person.crop.circle")
            }
        }
        if isMine(comment) {
            Button(role: .destructive) { pendingDelete = (comment, parentID) } label: {
                Label(l10n.t(.actionDelete), systemImage: "trash")
            }
        }
    }

    private func translate(_ text: String, commentID: Int64) async {
        guard translating.insert(commentID).inserted else { return }
        defer { translating.remove(commentID) }
        do {
            let target = translateTargetLang(appTag: l10n.activeTag)
            let translated = try await GoogleGtx.translate(text, targetLang: target, sourceLang: "auto")
            if !translated.isEmpty {
                withAnimation(.easeInOut(duration: 0.2)) { translations[commentID] = translated }
            }
        } catch {
            vm.actionError = error.localizedDescription
        }
    }

    private var composer: some View {
        VStack(spacing: 0) {
            if let reply = replyTarget {
                HStack(spacing: 0) {
                    Text("\(l10n.t(.commentReply)) @\(reply.comment.user?.name ?? "")")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(Theme.v3Text2)
                        .lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    Button {
                        replyTarget = nil
                    } label: {
                        Image(systemName: "xmark")
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(Theme.v3Text3)
                            .frame(width: 28, height: 28)
                    }
                    .accessibilityLabel(l10n.t(.actionCancel))
                }
                .padding(.leading, 18)
                .padding(.trailing, 10)
                .padding(.top, 10)
            }

            HStack(alignment: .bottom, spacing: 0) {
                Button {
                    inputFocused = showEmojiPanel
                    showEmojiPanel.toggle()
                } label: {
                    Group {
                        if showEmojiPanel {
                            Image(systemName: "keyboard.fill").font(.system(size: 20))
                        } else {
                            PlazaIcon(glyph: .emoji, size: 24)
                        }
                    }
                        .foregroundStyle(Theme.v3Text3)
                        .frame(width: 48, height: 48)
                        .contentShape(Rectangle())
                }
                .accessibilityLabel(l10n.t(.commentEmojiPicker))
                .padding(.trailing, 4)

                TextField(
                    l10n.t(.artworkV3AddCommentHint), text: $draft,
                    prompt: Text(l10n.t(.artworkV3AddCommentHint)).foregroundStyle(Theme.v3Text3),
                    axis: .vertical
                )
                .font(.system(size: 15))
                .foregroundStyle(Theme.v3Text1)
                .lineLimit(1...4)
                .focused($inputFocused)
                .onChange(of: inputFocused) { _, focused in
                    if focused { showEmojiPanel = false }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 11)
                .frame(minHeight: 46)
                .background(PlazaPalette.card, in: .capsule)
                .overlay { Capsule().strokeBorder(PlazaPalette.hairline, lineWidth: 1) }
                .padding(.trailing, 10)

                Button {
                    Task { await send() }
                } label: {
                    ZStack {
                        Circle().fill(PlazaPalette.primary)
                        if isPosting {
                            ProgressView().tint(.white)
                        } else {
                            PlazaIcon(glyph: .send, size: 24).foregroundStyle(.white)
                        }
                    }
                    .frame(width: 48, height: 48)
                }
                .accessibilityLabel(l10n.t(.commentSend))
                .buttonStyle(CommentSendButtonStyle())
                .disabled(draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || isPosting)
            }
            .padding(.horizontal, 14)
            .padding(.top, 8)
            .padding(.bottom, 12)

            if showEmojiPanel { emojiPanel }
        }
        .buttonStyle(.plain)
        .background(Theme.v3Bg.ignoresSafeArea(edges: .bottom))
    }

    private var emojiPanel: some View {
        VStack(spacing: 4) {
            HStack(spacing: 8) {
                emojiTab(l10n.t(.commentEmoji), isStamp: false)
                emojiTab(l10n.t(.commentStamps), isStamp: true)
                Spacer()
                Button {
                    showEmojiPanel = false
                } label: {
                    Image(systemName: "chevron.down")
                        .foregroundStyle(Theme.v3Text2)
                        .frame(width: 48, height: 48)
                }
                .accessibilityLabel(l10n.t(.actionCancel))
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)

            if stampTab {
                if let stampError {
                    InlineError(message: stampError) { Task { await loadStamps() } }
                } else if let stamps {
                    ScrollView {
                        LazyVGrid(columns: panelColumns(count: 4), spacing: 0) {
                            ForEach(stamps, id: \.stampId) { stamp in
                                stampButton(stamp)
                            }
                        }
                        .padding(.horizontal, 10)
                        .padding(.vertical, 6)
                    }
                } else {
                    ProgressView().frame(maxHeight: .infinity)
                }
            } else {
                ScrollView {
                    LazyVGrid(columns: panelColumns(count: 7), spacing: 0) {
                        ForEach(CommentEmoji.codes, id: \.self) { code in
                            Button { draft += "(\(code))" } label: {
                                if let image = CommentEmoji.image(for: code, size: 32) {
                                    Image(uiImage: image)
                                        .frame(maxWidth: .infinity, minHeight: 48)
                                        .contentShape(Rectangle())
                                }
                            }
                            .accessibilityLabel(code)
                        }
                    }
                    .padding(.horizontal, 10)
                    .padding(.vertical, 6)
                }
            }
        }
        .frame(height: verticalSizeClass == .compact ? 220 : 352)
        .background {
            ZStack {
                Theme.v3Bg
                Theme.v3Surface2
            }
            .ignoresSafeArea(edges: .bottom)
        }
        .task(id: stampTab) {
            if stampTab && stamps == nil { await loadStamps() }
        }
    }

    private func panelColumns(count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 0), count: count)
    }

    private func stampButton(_ stamp: CommentItem.CommentStamp) -> some View {
        let selected = stamp.stampId == selectedStampID
        return Button {
            guard let id = stamp.stampId else { return }
            if selected {
                Task { await send(stampID: id) }
            } else {
                selectedStampID = id
            }
        } label: {
            Color.clear.aspectRatio(1, contentMode: .fit)
                .overlay {
                    PixivAsyncImage(url: stamp.stampUrl.flatMap(URL.init(string:)), contentMode: .fit, showsProgress: false)
                        .clipShape(.rect(cornerRadius: 12))
                        .padding(6)
                }
                .overlay(alignment: .topTrailing) {
                    if selected {
                        RoundedRectangle(cornerRadius: 16)
                            .strokeBorder(PlazaPalette.primary, lineWidth: 2)
                            .padding(2)
                        PlazaIcon(glyph: .send, size: 14)
                            .foregroundStyle(.white)
                            .frame(width: 26, height: 26)
                            .background(PlazaPalette.primary, in: .circle)
                            .padding(10)
                    }
                }
                .contentShape(Rectangle())
        }
        .accessibilityLabel(l10n.t(selected ? .commentSend : .commentStamps))
        .disabled(isPosting)
    }

    private func emojiTab(_ label: String, isStamp: Bool) -> some View {
        Button {
            stampTab = isStamp
        } label: {
            Text(label)
                .font(.system(size: 13, weight: stampTab == isStamp ? .bold : .regular))
                .foregroundStyle(stampTab == isStamp ? Theme.v3Text1 : Theme.v3Text2)
                .padding(.horizontal, 16)
                .frame(height: 48)
        }
    }

    private func loadStamps() async {
        stampError = nil
        do {
            stamps = try await CommentStampCatalog.shared.load()
        } catch {
            if !Task.isCancelled { stampError = error.localizedDescription }
        }
    }

    private func send(stampID: Int64? = nil) async {
        guard !isPosting else { return }
        isPosting = true
        defer { isPosting = false }
        let reply = replyTarget
        let sentDraft = draft
        if await vm.post(
            stampID == nil ? sentDraft : "", stampID: stampID, parentId: reply?.threadID
        ) {
            if stampID == nil, draft == sentDraft { draft = "" }
            if replyTarget?.comment.id == reply?.comment.id {
                replyTarget = nil
                showEmojiPanel = false
                inputFocused = false
            }
        }
    }

}

struct WorkCommentsSheet: View {
    let target: AppRoute.CommentTarget
    @State private var path = NavigationPath()
    @Environment(AuthViewModel.self) private var auth: AuthViewModel?

    var body: some View {
        NavigationStack(path: $path) {
            if let auth {
                CommentsView(target: target)
                    .registerRoutes(auth: auth)
            } else {
                CommentsView(target: target)
                    .navigationDestination(for: AppRoute.self) { route in
                        if case .userProfile(let id) = route {
                            UserProfileView(userId: id)
                        }
                    }
            }
        }
        .environment(\.pushRoute, RoutePusher { path.append($0) })
        .presentationDetents([.large])
    }
}

private struct CommentSendButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.opacity(configuration.isPressed ? 0.8 : 1)
    }
}

private actor CommentStampCatalog {
    static let shared = CommentStampCatalog()
    private var stamps: [CommentItem.CommentStamp] = []

    func load() async throws -> [CommentItem.CommentStamp] {
        if !stamps.isEmpty { return stamps }
        let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
        stamps = try await api.commentStamps().filter { $0.stampId != nil }
        return stamps
    }
}

@MainActor
private enum CommentEmoji {
    // Pixiv-Shaft Emoji.java order, matching the bundled atlas.
    static let codes = [
        "normal", "surprise", "serious", "heaven", "happy", "excited", "sing", "cry",
        "normal2", "shame2", "love2", "interesting2", "blush2", "fire2", "angry2", "shine2", "panic2",
        "normal3", "satisfaction3", "surprise3", "smile3", "shock3", "gaze3", "wink3", "happy3", "excited3", "love3",
        "normal4", "surprise4", "serious4", "love4", "shine4", "sweat4", "shame4", "sleep4",
        "heart", "teardrop", "star"
    ]
    private static let atlasColumns = 8
    private static let tile: CGFloat = 57
    private static let tiles: [String: CGImage] = {
        guard let atlas = UIImage(named: "pixiv-comment-emoji")?.cgImage else { return [:] }
        var images: [String: CGImage] = [:]
        for (index, code) in codes.enumerated() {
            let rect = CGRect(x: CGFloat(index % atlasColumns) * tile,
                              y: CGFloat(index / atlasColumns) * tile, width: tile, height: tile)
            images[code] = atlas.cropping(to: rect)
        }
        return images
    }()
    private static let token = #/\(([a-z][a-z0-9]*)\)/#

    static func image(for code: String, size: CGFloat) -> UIImage? {
        tiles[code].map { UIImage(cgImage: $0, scale: tile / size, orientation: .up) }
    }

    static func text(_ string: String, size: CGFloat) -> Text {
        guard string.contains("(") else { return Text(verbatim: string) }
        var text = Text("")
        var start = string.startIndex
        for match in string.matches(of: token) {
            guard let image = image(for: String(match.1), size: size) else { continue }
            let prefix = Text(verbatim: String(string[start..<match.range.lowerBound]))
            text = Text("\(text)\(prefix)\(Image(uiImage: image))")
            start = match.range.upperBound
        }
        let suffix = Text(verbatim: String(string[start...]))
        return Text("\(text)\(suffix)")
    }
}

struct V3CommentDivider: View {
    var body: some View {
        Rectangle()
            .fill(Color(light: 0x000000, dark: 0xFFFFFF, lightAlpha: 38 / 255, darkAlpha: 38 / 255))
            .frame(height: 0.5)
            .accessibilityHidden(true)
    }
}

enum V3CommentRowStyle {
    case main, reply, preview

    var avatar: CGFloat {
        switch self {
        case .main: return 42
        case .reply: return 28
        case .preview: return 32
        }
    }

    var avatarGap: CGFloat { self == .main ? 12 : 10 }
    var bodyGap: CGFloat { self == .main ? 8 : 6 }
    var inset: CGFloat { self == .main ? 16 : self == .reply ? 4 : 12 }
    var verticalInset: CGFloat { self == .main ? 14 : self == .reply ? 10 : 12 }
    var nameSize: CGFloat { self == .main ? 15 : self == .reply ? 13.5 : 13 }
    var bodySize: CGFloat { self == .main ? 15 : self == .reply ? 14 : 13 }
    var dateSize: CGFloat { self == .reply ? 10.5 : 11 }
    var stampSize: CGFloat { self == .main ? 96 : self == .reply ? 76 : 64 }
    var stampRadius: CGFloat { self == .main ? 18 : self == .reply ? 14 : 12 }

    func text(_ string: String, color: Color) -> some View {
        V3CommentText(value: string, size: bodySize, spacing: self == .main ? 0.35 : 0.30, color: color)
    }
}

private struct V3CommentText: View {
    let value: String
    let size: CGFloat
    let spacing: CGFloat
    let color: Color
    @ScaledMetric private var scale: CGFloat = 1

    var body: some View {
        CommentEmoji.text(value, size: size * scale)
            .font(.system(size: size * scale))
            .tracking(size * scale * 0.01)
            .lineSpacing(size * scale * spacing)
            .foregroundStyle(color)
            .padding(.vertical, 1.5)
            .frame(maxWidth: .infinity, alignment: .leading)
    }
}

struct V3CommentRow<Details: View>: View {
    let comment: CommentItem
    let isAuthor: Bool
    let style: V3CommentRowStyle
    @ViewBuilder let details: () -> Details
    @Environment(OnboardingStore.self) private var l10n
    @ScaledMetric private var scale: CGFloat = 1

    var body: some View {
        VStack(alignment: .leading, spacing: style.bodyGap) {
            HStack(spacing: 8) {
                if style != .preview, let user = comment.user {
                    NavigationLink(value: AppRoute.userProfile(user.id)) { identity }
                        .buttonStyle(.plain)
                } else {
                    identity
                }
                if let date = comment.date, !date.isEmpty {
                    Text(String(date.prefix(16)).replacingOccurrences(of: "T", with: "  "))
                        .font(.system(size: style.dateSize * scale))
                        .tracking(style.dateSize * scale * 0.02)
                        .foregroundStyle(Theme.v3Text3)
                        .lineLimit(1)
                        .fixedSize(horizontal: true, vertical: false)
                }
            }

            VStack(alignment: .leading, spacing: 0) {
                if let stamp = comment.stamp?.stampUrl.flatMap(URL.init(string:)) {
                    PixivAsyncImage(url: stamp, contentMode: .fit, showsProgress: false)
                        .frame(width: style.stampSize, height: style.stampSize)
                        .clipShape(.rect(cornerRadius: style.stampRadius))
                } else {
                    style.text(comment.comment ?? "", color: style == .main ? Theme.v3Text1 : Theme.v3Text2)
                }
                details()
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, style.avatar + style.avatarGap)
        }
        .padding(.horizontal, style.inset)
        .padding(.vertical, style.verticalInset)
        .contentShape(Rectangle())
    }

    private var identity: some View {
        HStack(spacing: 0) {
            PixivAsyncImage(url: avatarURL, showsProgress: false)
                .frame(width: style.avatar, height: style.avatar)
                .clipShape(.circle)
                .overlay {
                    Circle().strokeBorder(isAuthor ? PlazaPalette.accent : Theme.v3Border2,
                                          lineWidth: style == .main ? 2 : 1.5)
                }
                .padding(.trailing, style.avatarGap)

            if isAuthor {
                Text(l10n.t(.artworkV3AuthorBadge))
                    .font(.system(size: (style == .main ? 10 : 9) * scale, weight: .bold))
                    .tracking(0.2)
                    .foregroundStyle(PlazaPalette.accent)
                    .padding(.horizontal, style == .main ? 7 : 6)
                    .padding(.vertical, style == .main ? 2 : 1.5)
                    .background(PlazaPalette.primary.opacity(0.15), in: .rect(cornerRadius: 6))
                    .padding(.trailing, style == .main ? 7 : 6)
                    .fixedSize()
            }

            Text(comment.user?.name ?? "")
                .font(.montserratSemiBold(style.nameSize))
                .tracking(-style.nameSize * 0.01)
                .foregroundStyle(Theme.v3Text1)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
    }

    private var avatarURL: URL? {
        (comment.user?.profileImageUrls?.medium ?? comment.user?.profileImageUrls?.px170x170)
            .flatMap(URL.init(string:))
    }
}

struct V3CommentSkeletons: View {
    let style: V3CommentRowStyle
    let count: Int

    var body: some View {
        VStack(spacing: 0) {
            ForEach(0..<count, id: \.self) { index in
                VStack(alignment: .leading, spacing: style.bodyGap) {
                    HStack(spacing: style.avatarGap) {
                        SkeletonShape(corner: style.avatar / 2).frame(width: style.avatar, height: style.avatar)
                        SkeletonShape(corner: 4).frame(width: 96, height: style.nameSize)
                        Spacer()
                        SkeletonShape(corner: 4).frame(width: style == .preview ? 76 : 90, height: style.dateSize)
                    }
                    VStack(alignment: .leading, spacing: 6) {
                        SkeletonShape(corner: 4).frame(height: style.bodySize)
                        SkeletonShape(corner: 4).frame(width: 130, height: style.bodySize)
                        if style == .main {
                            SkeletonShape(corner: 16).frame(width: 67, height: 32)
                        }
                    }
                    .padding(.leading, style.avatar + style.avatarGap)
                }
                .padding(.horizontal, style.inset)
                .padding(.vertical, style.verticalInset)
                if index < count - 1 { V3CommentDivider() }
            }
        }
        .shimmering()
        .accessibilityHidden(true)
        .allowsHitTesting(false)
    }
}

struct V3CommentPreviewRows: View {
    let comments: ArraySlice<CommentItem>
    let authorID: Int64?
    var onTranslate: ((String) -> Void)?
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        VStack(spacing: 0) {
            ForEach(comments) { comment in
                if comment.id != comments.first?.id { V3CommentDivider() }
                V3CommentRow(comment: comment, isAuthor: authorID != nil && comment.user?.id == authorID, style: .preview) {}
                    .contextMenu {
                        if let text = comment.comment, !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                            Button {
                                UIPasteboard.general.string = text
                            } label: { Label(l10n.t(.artworkV3CopyComment), systemImage: "doc.on.doc") }
                            if let onTranslate {
                                Button { onTranslate(text) } label: {
                                    Label(l10n.t(.artworkV3Translate), systemImage: "character.bubble")
                                }
                            }
                        }
                        if let uid = comment.user?.id {
                            NavigationLink(value: AppRoute.userProfile(uid)) {
                                Label(l10n.t(.artworkV3ViewUser), systemImage: "person.crop.circle")
                            }
                        }
                    }
            }
        }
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
