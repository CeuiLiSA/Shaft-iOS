import SwiftUI
import UIKit

// Root of the V3 novel reader (fragment_novel_reader_v3 parity): full-screen
// stage hosting the paged or scroll reader, 220 ms chrome (top/bottom bars),
// search overlay, settings panel + chapter/bookmark/annotation/search/series
// sheets, note editor, export + share, toasts, and the screen side effects
// (immersive status bar, keep-awake, custom brightness, warm filter).

struct NovelReaderV3View: View {
    @State private var currentNovelId: Int64
    let showDetails: ((Int64) -> Void)?
    // Owned here, not in the per-novel screen: series navigation rebuilds the
    // screen via `.id`, so a screen-local baseline would re-capture the
    // already-dimmed value and never restore. Living here, it survives the swap.
    @State private var savedBrightness: CGFloat?

    init(novelId: Int64, showDetails: ((Int64) -> Void)? = nil) {
        _currentNovelId = State(initialValue: novelId)
        self.showDetails = showDetails
    }

    var body: some View {
        // The ZStack keeps a stable identity across `currentNovelId` changes, so
        // its onDisappear fires only when the whole reader is dismissed.
        ZStack {
            // Series navigation swaps the whole reader for the target novel.
            NovelReaderV3Screen(novelId: currentNovelId, savedBrightness: $savedBrightness,
                                showDetails: showDetails) { nextId in
                currentNovelId = nextId
            }
            .id(currentNovelId)
        }
        .onDisappear {
            UIApplication.shared.isIdleTimerDisabled = false
            if let saved = savedBrightness {
                UIScreen.main.brightness = saved
                savedBrightness = nil
            }
        }
    }
}

private struct NoteEditorContext: Identifiable {
    let id = UUID()
    let annotationId: Int64
    let charStart: Int
    let charEnd: Int
    let excerpt: String
    let initialNote: String
    let colorARGB: UInt32
    let showDelete: Bool
}

private enum ReaderSheet: Identifiable {
    case settings, chapters, bookmarks, annotations, searchHits, series, export
    case comments
    case note(NoteEditorContext)
    case share(URL)
    case illust(Int64)

    var id: String {
        switch self {
        case .settings: return "settings"
        case .chapters: return "chapters"
        case .bookmarks: return "bookmarks"
        case .annotations: return "annotations"
        case .searchHits: return "searchHits"
        case .series: return "series"
        case .export: return "export"
        case .comments: return "comments"
        case .note(let ctx): return "note-\(ctx.id)"
        case .share(let url): return "share-\(url.lastPathComponent)"
        case .illust(let id): return "illust-\(id)"
        }
    }
}

private struct NovelReaderV3Screen: View {
    let novelId: Int64
    @Binding var savedBrightness: CGFloat?
    let showDetails: ((Int64) -> Void)?
    let openNovel: (Int64) -> Void

    @State private var vm: NovelReaderV3ViewModel
    @State private var settings = NovelReaderSettings.shared
    @State private var chromeVisible = false
    @State private var scrollEdges = NativeScrollEdgeBinding()
    @State private var activeSheet: ReaderSheet?
    @State private var showMoreMenu = false
    @State private var showTranslationDisplayPicker = false
    @State private var tts = NovelTtsPlayer.shared
    @State private var showTtsSettings = false
    @State private var lastFollowedTtsRange: Range<Int>?
    @Environment(\.scenePhase) private var scenePhase
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme

    init(novelId: Int64, savedBrightness: Binding<CGFloat?>, showDetails: ((Int64) -> Void)?,
         openNovel: @escaping (Int64) -> Void) {
        self.novelId = novelId
        self._savedBrightness = savedBrightness
        self.openNovel = openNovel
        self.showDetails = showDetails
        _vm = State(wrappedValue: NovelReaderV3ViewModel(novelId: novelId))
    }

    private var theme: ReaderTheme {
        settings.effectiveTheme(systemIsDark: colorScheme == .dark)
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let safe = proxy.safeAreaInsets
            ZStack {
                Color(theme.backgroundColor).ignoresSafeArea()

                stage(size: size, safe: safe)
                    .ignoresSafeArea()

                if settings.warmFilterStrength > 0 {
                    Color(hex: 0xFF9800)
                        .opacity(settings.warmFilterStrength * 0.55)
                        .ignoresSafeArea()
                        .allowsHitTesting(false)
                }

                loadStateOverlay

                chrome(safe: safe)

                ttsPageAction(safe: safe)

                if showTranslationDisplayPicker {
                    translationDisplayPicker
                }

                if let toast = vm.toast {
                    VStack {
                        Spacer()
                        Text(toast)
                            .font(.system(size: 13, weight: .medium))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 16)
                            .padding(.vertical, 9)
                            .background(.black.opacity(0.75), in: .capsule)
                            .padding(.bottom, 110)
                    }
                    .transition(.opacity)
                    .allowsHitTesting(false)
                }
            }
            .onChange(of: layoutKey(size: size, safe: safe)) {
                pushLayout(size: size, safe: safe)
            }
            .onChange(of: isLoaded) {
                pushLayout(size: size, safe: safe)
                if isLoaded, settings.readingDirection == .vertical {
                    vm.restoreVerticalProgress()
                }
            }
            .onAppear {
                pushLayout(size: size, safe: safe)
            }
        }
        .statusBarHidden(settings.immersive)
        .persistentSystemOverlays(settings.immersive ? .hidden : .automatic)
        .animation(.easeInOut(duration: 0.22), value: chromeVisible)
        .animation(.easeInOut(duration: 0.2), value: vm.searchActive)
        .animation(.easeInOut(duration: 0.2), value: vm.toast != nil)
        .task {
            vm.configureL10n { l10n.t($0) }
            vm.onOpenNovel = { openNovel($0) }
            let language = l10n
            vm.translateTargetLang = {
                translateTargetLang(appTag: language.activeTag, configured: AppSettingsStore.shared.translateTargetLanguage)
            }
            ReaderJumpButton.labelFormat = { String(format: l10n.t(.nrJumpButtonFmt), $0) }
            await vm.loadIfNeeded()
        }
        .onChange(of: translateTargetLang(appTag: l10n.activeTag, configured: AppSettingsStore.shared.translateTargetLanguage)) {
            vm.translationTargetChanged()
        }
        .onAppear {
            applyScreenEffects()
            tts.configureL10n { l10n.t($0) }
            syncTts()
        }
        .onDisappear { vm.flushPendingProgress() }
        .onChange(of: scenePhase) { _, phase in
            if phase == .background { vm.flushPendingProgress() }
        }
        .onChange(of: tts.playback) { syncTts() }
        .onChange(of: settings.ttsHighlight) { lastFollowedTtsRange = nil; syncTts() }
        .onChange(of: settings.ttsAutoPage) { lastFollowedTtsRange = nil; syncTts() }
        .onChange(of: theme.styleKey) { syncTts() }
        .onChange(of: isLoaded) { syncTts() }
        .onChange(of: vm.novel?.id) { _, _ in
            if showDetails != nil, let novel = vm.novel { HistoryStore.shared.record(novel: novel) }
        }
        .onChange(of: tts.lastError?.seq) {
            if let error = tts.lastError, error.sessionId == ttsSessionId { vm.showToast(error.message) }
        }
        .onChange(of: settings.keepScreenOn) { applyScreenEffects() }
        .onChange(of: settings.useSystemBrightness) { applyScreenEffects() }
        .onChange(of: settings.customBrightness) { applyScreenEffects() }
        .onChange(of: settings.readingDirection) {
            vm.invalidateLayout()
            vm.jumpToCharIndex(vm.desiredCharIndex)
        }
        .onChange(of: vm.exportedFileURL) {
            if let url = vm.exportedFileURL {
                vm.exportedFileURL = nil
                activeSheet = .share(url)
            }
        }
        .sheet(item: $activeSheet) { sheet in
            sheetContent(sheet)
        }
        .confirmationDialog("", isPresented: $showMoreMenu) {
            moreMenuButtons
        }
        // upstream `promptProxyNeededIfPossible`: 网络不通导致的中断，提示需要代理。
        .alert(l10n.t(.translateProxyRequiredTitle), isPresented: Bindable(vm).translateProxyPromptVisible) {
            Button(l10n.t(.stSure), role: .cancel) {}
        } message: {
            Text(l10n.t(.translateProxyRequiredMessage))
        }
        .animation(.easeOut(duration: 0.18), value: showTranslationDisplayPicker)
        .sheet(isPresented: $showTtsSettings) {
            ReaderTtsSettingsSheet(settings: settings, sessionId: ttsSessionId)
                .presentationDetents([.medium, .large])
        }
    }

    private var isLoaded: Bool {
        if case .loaded = vm.loadState { return true }
        return false
    }

    // MARK: Stage

    @ViewBuilder
    private func stage(size: CGSize, safe: EdgeInsets) -> some View {
        if settings.readingDirection == .vertical {
            ScrollReaderHost(
                vm: vm,
                style: currentStyle(),
                scrollEdges: scrollEdges,
                settings: settings,
                safeTop: safe.top,
                safeBottom: safe.bottom,
                menuStrings: menuStrings,
                onCenterTap: { chromeVisible.toggle() },
                onSelectionAction: handleSelection,
                onIllustOpen: { activeSheet = .illust($0) },
                onTextDoubleTap: ttsDoubleTapHandler
            )
        } else {
            PagedReaderHost(
                vm: vm,
                settings: settings,
                menuStrings: menuStrings,
                onCenterTap: { chromeVisible.toggle() },
                onSelectionAction: handleSelection,
                onIllustOpen: { activeSheet = .illust($0) },
                onTextDoubleTap: ttsDoubleTapHandler
            )
        }
    }

    @ViewBuilder
    private var loadStateOverlay: some View {
        switch vm.loadState {
        case .loading, .idle:
            ProgressView().tint(Color(theme.secondaryTextColor))
        case .error(let message):
            Text(message)
                .font(.system(size: 14))
                .foregroundStyle(Color(theme.secondaryTextColor))
                .multilineTextAlignment(.center)
                .padding(32)
                .onTapGesture { Task { await vm.load() } }
        case .loaded:
            EmptyView()
        }
    }

    // MARK: Chrome

    private var usesNativeScrollEdges: Bool {
        if #available(iOS 26, *) { return settings.readingDirection == .vertical }
        return false
    }

    private var chromeInk: Color {
        usesNativeScrollEdges && !theme.isDark ? .black : .white
    }

    @ViewBuilder
    private func chrome(safe: EdgeInsets) -> some View {
        VStack(spacing: 0) {
            if vm.searchActive {
                ReaderSearchOverlayBar(
                    query: Bindable(vm).searchQuery,
                    currentIndex: vm.searchIndex,
                    total: vm.searchHits.count,
                    searching: vm.searching,
                    regexEnabled: Bindable(vm).searchRegex,
                    onSubmit: { vm.performSearch() },
                    onPrev: { vm.prevSearchHit() },
                    onNext: { vm.nextSearchHit() },
                    onList: { activeSheet = .searchHits },
                    onClose: {
                        vm.searchActive = false
                        vm.clearSearch()
                        vm.searchQuery = ""
                    },
                    ink: chromeInk
                )
                .padding(.top, safe.top)
                .modifier(chromeEdge(.top))
                .transition(.move(edge: .top).combined(with: .opacity))
            } else if chromeVisible {
                ReaderTopBar(
                    title: vm.title,
                    isBookmarked: vm.isBookmarked,
                    bookmarkBusy: vm.bookmarkBusy,
                    onBack: { dismiss() },
                    onAnnotations: { activeSheet = .annotations },
                    onBookmark: { Task { await vm.toggleBookmark() } },
                    onMore: { showMoreMenu = true },
                    ink: chromeInk,
                    showsPixivBookmark: novelId > 0
                )
                .padding(.top, safe.top)
                .modifier(chromeEdge(.top))
                .transition(.move(edge: .top).combined(with: .opacity))
            }

            Spacer()

            if chromeVisible {
                ReaderBottomBar(
                    isVertical: settings.readingDirection == .vertical,
                    currentPage: vm.currentPageIndex,
                    totalPages: vm.pagination?.pages.count ?? 0,
                    scrollFraction: vm.scrollFraction,
                    isDarkTheme: theme.isDark,
                    hasSeries: vm.novel?.series?.id != nil,
                    onPrevChapter: { vm.goToChapter(forward: false) },
                    onNextChapter: { vm.goToChapter(forward: true) },
                    onSeekCommit: { vm.seekToPage($0) },
                    onScrollSeekCommit: { vm.seekToScrollFraction($0) },
                    onChapters: {
                        if vm.outline.isEmpty {
                            vm.showToast(l10n.t(.nrMsgNoChapters))
                        } else {
                            activeSheet = .chapters
                        }
                    },
                    onSeries: {
                        activeSheet = .series
                        Task { await vm.loadSeriesIfNeeded() }
                    },
                    onSettings: { activeSheet = .settings },
                    onThemeToggle: { settings.toggleDayNight(systemIsDark: colorScheme == .dark) },
                    onSearch: {
                        chromeVisible = false
                        vm.searchActive = true
                    },
                    onMore: { showMoreMenu = true },
                    ink: chromeInk
                )
                .padding(.bottom, safe.bottom)
                .modifier(chromeEdge(.bottom))
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .ignoresSafeArea()
    }

    private func chromeEdge(_ edge: UIRectEdge) -> ReaderChromeEdge {
        ReaderChromeEdge(edge: edge, binding: usesNativeScrollEdges ? scrollEdges : nil)
    }

    // MARK: More menu (top-bar ⋯ / bottom-bar 更多)

    @ViewBuilder
    private var moreMenuButtons: some View {
        if let showDetails {
            Button(l10n.t(.detailArtworkDetails)) { showDetails(novelId) }
        }
        if novelId > 0 {
            Button(l10n.t(.viewAllComments)) { activeSheet = .comments }
        }
        // Upstream `addReaderMenuItems`: 全文翻译 first, then the TTS entries lead the reader's own items.
        bodyTranslationButtons
        Button(l10n.t(ttsMenuLabel)) { handleTtsAction() }
        if tts.playback.isActive && tts.playback.sessionId == ttsSessionId {
            Button(l10n.t(.readerTtsFromPage)) { startTtsFromReader() }
        }
        Button(l10n.t(.readerTtsSettings)) { showTtsSettings = true }
        if novelId > 0 { Button(l10n.t(.actionCopyLink)) { vm.copyLink() } }
        Button(l10n.t(.nrMenuCopyText)) { vm.copyBodyText() }
        Button(l10n.t(.nrMenuSavePosition)) { vm.addBookmarkAtCurrentPosition() }
        Button(l10n.t(.nrBookmarksTitle)) { activeSheet = .bookmarks }
        Button(l10n.t(.nrAnnotationsTitle)) { activeSheet = .annotations }
        Button(l10n.t(.nrMenuExport)) { activeSheet = .export }
        if vm.novel?.series?.id != nil {
            Button(l10n.t(vm.seriesWatched ? .nrWatchlistRemove : .nrWatchlistAdd)) {
                Task { await vm.toggleWatchlist() }
            }
        }
    }

    // MARK: 全文翻译 (#864)

    /// 从没翻过 → 「全文翻译」；翻过（含切到「仅原文」之后）→ 「译文显示方式」三选一，
    /// 随时能切回来；中断时多一条「继续翻译」。
    @ViewBuilder
    private var bodyTranslationButtons: some View {
        let state = vm.translationState
        if state == .off && !vm.hasBodyTranslation {
            Button(l10n.t(.readerTranslateBody)) { startBodyTranslation() }
        } else {
            if state == .failed {
                Button(l10n.t(.readerTranslateResume)) { startBodyTranslation() }
            }
            Button(translationDisplayLabel(state)) { showTranslationDisplayPicker = true }
        }
    }

    private func translationDisplayLabel(_ state: NovelReaderV3ViewModel.TranslationState) -> String {
        if case .running(let done, let total) = state {
            return String(format: l10n.t(.readerTranslateDisplayRunning), done, total)
        }
        return l10n.t(.readerTranslateDisplay)
    }

    private func startBodyTranslation() {
        guard isLoaded else {
            vm.showToast(l10n.t(.msgNovelNotReady))
            return
        }
        vm.showToast(l10n.t(.msgReaderTranslateStarted))
        vm.startBodyTranslation()
    }

    /// 仅原文 / 仅译文 / 原文 + 译文 三选一；后两者记进 `translationRole`。
    private var translationDisplayPicker: some View {
        let options: [(LocalizedKey, TranslationRole?)] = [
            (.readerTranslateModeOriginal, nil),
            (.readerTranslateModeTranslation, .replacement),
            (.readerTranslateModeBilingual, .interlinear),
        ]
        let shown = vm.translationState != .off
        let current = shown ? options.firstIndex { $0.1 == settings.translationRole } ?? 0 : 0
        return ReaderCheckableDialog(
            title: l10n.t(.readerTranslateDisplay),
            items: options.map { l10n.t($0.0) },
            checkedIndex: current,
            onSelect: { which in
                showTranslationDisplayPicker = false
                vm.setTranslationDisplay(options[which].1)
            },
            onDismiss: { showTranslationDisplayPicker = false }
        )
    }

    // MARK: TTS (#1113 / #1139)

    private var ttsSessionId: String { "novel:\(novelId)" }

    private var ttsState: NovelTtsPlayer.State { tts.playback.state(forSession: ttsSessionId) }

    private var ttsMenuLabel: LocalizedKey {
        switch ttsState {
        case .playing: return .readerMenuTtsPause
        case .paused: return .readerMenuTtsResume
        default: return tts.playback.isActive ? .readerTtsFromPage : .readerMenuTtsStart
        }
    }

    private var currentTtsRange: Range<Int>? {
        let playback = tts.playback
        return playback.sessionId == ttsSessionId && playback.isActive ? playback.sourceRange : nil
    }

    private var ttsDoubleTapHandler: ((Int) -> Void)? {
        guard settings.ttsDoubleTap, !settings.touchLocked else { return nil }
        return { index in
            if let start = vm.ttsParagraphStart(index) { startTtsFromReader(charIndex: start) }
        }
    }

    private func handleTtsAction() {
        switch ttsState {
        case .playing: tts.pause(sessionId: ttsSessionId)
        case .paused: tts.resume(sessionId: ttsSessionId)
        default: startTtsFromReader()
        }
    }

    private func startTtsFromReader(charIndex: Int? = nil) {
        guard isLoaded else { return }
        let start = charIndex ?? vm.currentCharIndex
        let tokens = vm.tokens
        let webTitle = vm.webNovel?.title
        let title = vm.title
        let sessionId = ttsSessionId
        let speed = settings.ttsSpeed, pitch = settings.ttsPitch
        Task {
            // Splitting a long text can allocate thousands of short utterances;
            // keep that work off the main thread.
            let (language, segments) = await Task.detached(priority: .userInitiated) {
                let text = NovelTtsText.fromTokens(tokens, title: webTitle, startCharIndex: start)
                let language = NovelTtsText.detectLanguage(text)
                return (language, NovelTtsText.segmentsFromTokens(tokens, startCharIndex: start,
                                                                   maxChars: NovelTtsText.maxChars(forLanguage: language)))
            }.value
            guard !segments.isEmpty else {
                vm.showToast(l10n.t(.readerTtsEmpty))
                return
            }
            tts.start(sessionId: sessionId, title: title, segments: segments,
                      speed: speed, pitch: pitch, language: language)
        }
    }

    /// Upstream `syncTtsState`: repaint the highlight, then turn the page /
    /// scroll after the spoken range when auto-follow may run.
    private func syncTts() {
        let range = currentTtsRange
        vm.setTtsHighlight(settings.ttsHighlight ? range.map {
            HighlightRange(absoluteStart: $0.lowerBound, absoluteEnd: $0.upperBound, color: theme.highlightColor)
        } : nil)
        vm.ttsFocusChar = range?.lowerBound
        let canFollow = settings.ttsAutoPage && ttsState == .playing && scenePhase == .active && isLoaded
        guard canFollow, let range else {
            lastFollowedTtsRange = nil
            return
        }
        if range != lastFollowedTtsRange {
            lastFollowedTtsRange = range
            vm.followTts(range.lowerBound)
        }
    }

    /// 「从本页开始朗读」: only while something is being read somewhere other
    /// than the current page, with the chrome hidden.
    private var showsTtsPageAction: Bool {
        let playback = tts.playback
        guard settings.ttsShowPageAction, playback.isActive, !chromeVisible, isLoaded else { return false }
        if playback.sessionId != ttsSessionId { return true }
        guard let range = currentTtsRange else { return false }
        let onThisPage: Bool
        if settings.readingDirection == .vertical {
            onThisPage = vm.ttsCharOnScreen
        } else if let pages = vm.pagination?.pages, pages.indices.contains(vm.currentPageIndex) {
            onThisPage = pages[vm.currentPageIndex].hasElement(containing: range.lowerBound)
        } else {
            onThisPage = false
        }
        return !onThisPage
    }

    /// Secondary 48pt pill (14 / 600, paddings 20/10), bottom-centred above the
    /// home indicator + 24. The reader's day/night can differ from the app, so it
    /// is painted from the reader theme: accent 32/255 over the page background,
    /// accent 80/255 1pt stroke, text in the body colour.
    @ViewBuilder
    private func ttsPageAction(safe: EdgeInsets) -> some View {
        if showsTtsPageAction {
            VStack {
                Spacer()
                Button { startTtsFromReader() } label: {
                    Text(l10n.t(.readerTtsFromPage))
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(Color(theme.textColor))
                        .padding(.horizontal, 20)
                        .padding(.vertical, 10)
                        .frame(minWidth: 48, minHeight: 48)
                        .background(
                            Capsule().fill(Color(theme.backgroundColor))
                                .overlay(Capsule().fill(Color(theme.accentColor).opacity(32 / 255)))
                        )
                        .overlay(Capsule().strokeBorder(Color(theme.accentColor).opacity(80 / 255), lineWidth: 1))
                        .contentShape(.capsule)
                }
                .buttonStyle(.plain)
                .padding(.horizontal, 16)
                .padding(.bottom, safe.bottom + 24)
            }
            .ignoresSafeArea(edges: .bottom)
            .transition(.opacity)
        }
    }

    // MARK: Sheets

    @ViewBuilder
    private func sheetContent(_ sheet: ReaderSheet) -> some View {
        switch sheet {
        case .settings:
            ReaderSettingsPanel(settings: settings)
                .presentationDetents([.fraction(0.7), .large])
        case .chapters:
            ReaderChapterListSheet(
                outline: vm.outline,
                currentCharIndex: vm.currentCharIndex,
                onSelect: { vm.jumpToCharIndex($0.sourceStart) }
            )
        case .bookmarks:
            ReaderBookmarksSheet(
                bookmarks: vm.positionBookmarks,
                onJump: { vm.jumpToCharIndex($0.charIndex) },
                onDelete: { vm.deleteBookmark($0.id) }
            )
        case .annotations:
            ReaderAnnotationsSheet(
                annotations: vm.annotations,
                onJump: { vm.jumpToCharIndex($0.charStart) },
                onEdit: { a in
                    activeSheet = .note(NoteEditorContext(
                        annotationId: a.id, charStart: a.charStart, charEnd: a.charEnd,
                        excerpt: a.excerpt, initialNote: a.note, colorARGB: a.colorARGB,
                        showDelete: true
                    ))
                },
                onDelete: { vm.deleteAnnotation($0.id) }
            )
        case .searchHits:
            ReaderSearchHitsSheet(
                hits: vm.searchHits,
                currentIndex: vm.searchIndex,
                query: vm.searchQuery,
                onSelect: { vm.selectSearchHit($0) }
            )
        case .series:
            ReaderSeriesSheet(
                seriesTitle: vm.novel?.series?.title,
                novels: vm.seriesNovels,
                currentNovelId: novelId,
                isLoading: vm.seriesLoading,
                errorMessage: vm.seriesError,
                onSelect: { openNovel($0.id) }
            )
        case .export:
            ReaderExportSheet { format in
                Task { await vm.export(format: format) }
            }
        case .note(let ctx):
            ReaderNoteEditorSheet(
                annotationId: ctx.annotationId,
                charStart: ctx.charStart,
                charEnd: ctx.charEnd,
                excerpt: ctx.excerpt,
                initialNote: ctx.initialNote,
                colorARGB: ctx.colorARGB,
                showDelete: ctx.showDelete,
                onSave: { id, start, end, excerpt, note, color in
                    vm.saveNote(annotationId: id, charStart: start, charEnd: end,
                                excerpt: excerpt, noteText: note, colorARGB: color)
                },
                onDelete: { vm.deleteAnnotation($0) }
            )
        case .share(let url):
            ActivityShareSheet(items: [url])
                .presentationDetents([.medium, .large])
        case .illust(let illustId):
            NavigationStack {
                IllustDetailView(illustId: illustId)
            }
        case .comments:
            WorkCommentsSheet(target: .novel(novelId, authorID: vm.novel?.user?.id))
        }
    }

    // MARK: Selection actions

    private func handleSelection(_ action: ReaderSelectionAction, _ selection: ReaderTextSelection) {
        switch action {
        case .highlight(let color):
            vm.addHighlight(selection, color: color)
        case .note:
            activeSheet = .note(NoteEditorContext(
                annotationId: 0, charStart: selection.absoluteStart, charEnd: selection.absoluteEnd,
                excerpt: selection.text, initialNote: "",
                colorARGB: ReaderHighlightColor.yellow.argb, showDelete: false
            ))
        case .searchPixiv:
            let word = selection.text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            if let url = URL(string: "https://www.pixiv.net/tags/\(word)") {
                UIApplication.shared.open(url)
            }
        case .searchWeb:
            let word = selection.text.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? ""
            if let url = URL(string: "https://www.google.com/search?q=\(word)") {
                UIApplication.shared.open(url)
            }
        }
    }

    // MARK: Layout plumbing

    private func currentStyle() -> ReaderTypeStyle {
        ReaderTypeStyle.resolve(settings: settings, theme: theme)
    }

    private func layoutKey(size: CGSize, safe: EdgeInsets) -> String {
        let snap = settings.layoutSnapshot
        return "\(Int(size.width))x\(Int(size.height))|\(Int(safe.top))-\(Int(safe.bottom))|\(snap.fontSizeSp)|\(snap.lineSpacing)|\(snap.paragraphSpacingLines)|\(snap.horizontalMarginDp)|\(snap.verticalMarginDp)|\(snap.firstLineIndent)|\(snap.letterSpacing)|\(snap.boldText)|\(snap.fontId)|\(snap.fontWeight)|\(snap.readingDirection.rawValue)|\(snap.imagePlacement.rawValue)|\(snap.imageScaleMode.rawValue)|\(theme.styleKey)"
    }

    private func pushLayout(size: CGSize, safe: EdgeInsets) {
        guard isLoaded, settings.readingDirection == .horizontal, size.width > 0, size.height > 0 else { return }
        let hMargin = CGFloat(settings.horizontalMarginDp)
        let vMargin = CGFloat(settings.verticalMarginDp)
        let geometry = PageGeometry(
            width: size.width + safe.leading + safe.trailing,
            height: size.height + safe.top + safe.bottom,
            paddingLeft: hMargin + safe.leading,
            paddingTop: vMargin + safe.top,
            paddingRight: hMargin + safe.trailing,
            paddingBottom: vMargin + safe.bottom
        )
        vm.updateLayout(style: currentStyle(), geometry: geometry, layoutKey: layoutKey(size: size, safe: safe))
    }

    private var menuStrings: ReaderMenuStrings {
        ReaderMenuStrings(
            searchPixiv: l10n.t(.nrActionSearchPixiv),
            searchWeb: l10n.t(.nrActionSearchWeb),
            highlight: l10n.t(.nrActionHighlight),
            note: l10n.t(.nrActionNote),
            highlightColorNames: ReaderHighlightColor.allCases.map { l10n.t($0.nameKey) }
        )
    }

    // MARK: Screen side effects

    private func applyScreenEffects() {
        UIApplication.shared.isIdleTimerDisabled = settings.keepScreenOn
        if settings.useSystemBrightness {
            if let saved = savedBrightness {
                UIScreen.main.brightness = saved
                savedBrightness = nil
            }
        } else {
            if savedBrightness == nil {
                savedBrightness = UIScreen.main.brightness
            }
            UIScreen.main.brightness = CGFloat(settings.customBrightness)
        }
    }
}

// MARK: - Paged host

private struct PagedReaderHost: UIViewRepresentable {
    let vm: NovelReaderV3ViewModel
    let settings: NovelReaderSettings
    let menuStrings: ReaderMenuStrings
    let onCenterTap: () -> Void
    let onSelectionAction: (ReaderSelectionAction, ReaderTextSelection) -> Void
    let onIllustOpen: (Int64) -> Void
    /// TTS 「双击文字切换朗读位置」 — nil when the setting is off or touch is locked.
    let onTextDoubleTap: ((Int) -> Void)?

    final class Coordinator {
        var boundRevision = -1
        var lastCommandId = -1
        var lastOverlays: [HighlightRange] = []
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> NovelPagedReaderView {
        let view = NovelPagedReaderView()
        view.onTapCenter = onCenterTap
        view.onPageChanged = { [weak vm] index in
            DispatchQueue.main.async { vm?.onPageChanged(index) }
        }
        view.onJumpTap = { [weak vm] target in
            DispatchQueue.main.async { vm?.handleJumpTap(target) }
        }
        view.onImageTap = { element in
            if element.imageType == .pixivImage {
                onIllustOpen(element.resourceId)
            }
        }
        view.onLinkTap = { UIApplication.shared.open($0) }
        view.onSelectionAction = onSelectionAction
        return view
    }

    func updateUIView(_ view: NovelPagedReaderView, context: Context) {
        view.flipMode = settings.flipMode
        view.tapZoneReversed = settings.tapZoneReversed
        view.tapAllForward = settings.tapAllForward
        view.touchLocked = settings.touchLocked
        view.menuStrings = menuStrings
        view.onTextDoubleTap = onTextDoubleTap

        let overlays = vm.overlays
        if let pagination = vm.pagination {
            if pagination.revision != context.coordinator.boundRevision {
                context.coordinator.boundRevision = pagination.revision
                context.coordinator.lastOverlays = overlays
                view.bind(
                    pages: pagination.pages,
                    initialIndex: pagination.startPageIndex,
                    style: pagination.style,
                    geometry: pagination.geometry,
                    overlays: overlays
                )
            } else if overlays != context.coordinator.lastOverlays {
                context.coordinator.lastOverlays = overlays
                view.applyOverlays(overlays)
            }
        }

        if let command = vm.command, command.id != context.coordinator.lastCommandId {
            context.coordinator.lastCommandId = command.id
            switch command.kind {
            case .goToPage(let index, let animated):
                DispatchQueue.main.async { view.goTo(index: index, animated: animated) }
            case .ttsFollow(let char):
                DispatchQueue.main.async {
                    guard !view.isUserInteracting,
                          let index = view.pages.firstIndex(where: { $0.hasElement(containing: char) }) else { return }
                    view.goTo(index: index, animated: false)
                }
            case .scrollToChar, .setScrollFraction:
                break
            }
        }
    }
}

// MARK: - Scroll host

private struct ScrollReaderHost: UIViewRepresentable {
    let vm: NovelReaderV3ViewModel
    let style: ReaderTypeStyle
    let scrollEdges: NativeScrollEdgeBinding
    let settings: NovelReaderSettings
    let safeTop: CGFloat
    let safeBottom: CGFloat
    let menuStrings: ReaderMenuStrings
    let onCenterTap: () -> Void
    let onSelectionAction: (ReaderSelectionAction, ReaderTextSelection) -> Void
    let onIllustOpen: (Int64) -> Void
    let onTextDoubleTap: ((Int) -> Void)?

    final class Coordinator {
        var boundKey = ""
        var boundTranslationVersion = 0
        var lastTtsChar: Int?
        weak var view: NovelScrollReaderView?
        weak var vm: NovelReaderV3ViewModel?

        /// Report whether the spoken line is on screen (drives the 「从本页开始朗读」 pill).
        @MainActor func reportTtsVisibility() {
            guard let view, let vm else { return }
            let onScreen = vm.ttsFocusChar.map { view.isCharVisible($0) } ?? false
            if vm.ttsCharOnScreen != onScreen { vm.ttsCharOnScreen = onScreen }
        }
        var lastCommandId = -1
        var lastOverlays: [HighlightRange] = []
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> NovelScrollReaderView {
        let view = NovelScrollReaderView()
        scrollEdges.scrollView = view.scrollView
        let coordinator = context.coordinator
        coordinator.view = view
        coordinator.vm = vm
        view.onCenterTap = onCenterTap
        view.onScrollProgressChanged = { [weak vm, weak coordinator] fraction, charIndex in
            vm?.onScrollPositionChanged(fraction: fraction, charIndex: charIndex)
            coordinator?.reportTtsVisibility()
        }
        view.onJumpTap = { [weak vm] target in
            DispatchQueue.main.async { vm?.handleJumpTap(target) }
        }
        view.onImageTap = { element in
            if element.imageType == .pixivImage {
                onIllustOpen(element.resourceId)
            }
        }
        view.onLinkTap = { UIApplication.shared.open($0) }
        view.onSelectionAction = onSelectionAction
        return view
    }

    func updateUIView(_ view: NovelScrollReaderView, context: Context) {
        view.touchLocked = settings.touchLocked
        view.menuStrings = menuStrings
        view.onTextDoubleTap = onTextDoubleTap
        if vm.ttsFocusChar != context.coordinator.lastTtsChar {
            context.coordinator.lastTtsChar = vm.ttsFocusChar
            let coordinator = context.coordinator
            DispatchQueue.main.async { coordinator.reportTtsVisibility() }
        }

        let key = "\(vm.tokens.count)|\(settings.layoutSnapshot.fontSizeSp)|\(settings.layoutSnapshot.lineSpacing)|\(settings.layoutSnapshot.paragraphSpacingLines)|\(settings.layoutSnapshot.horizontalMarginDp)|\(settings.layoutSnapshot.verticalMarginDp)|\(settings.layoutSnapshot.firstLineIndent)|\(settings.layoutSnapshot.letterSpacing)|\(settings.layoutSnapshot.boldText)|\(settings.layoutSnapshot.fontId)|\(settings.layoutSnapshot.fontWeight)|\(style.theme.styleKey)"
        let translationVersion = vm.translationVersion
        if key != context.coordinator.boundKey, !vm.tokens.isEmpty {
            context.coordinator.boundKey = key
            context.coordinator.boundTranslationVersion = translationVersion
            let webNovel = vm.webNovel
            view.bind(
                tokens: vm.displayTokens(),
                style: style,
                horizontalMargin: CGFloat(settings.horizontalMarginDp),
                verticalMargin: CGFloat(settings.verticalMarginDp),
                safeTop: safeTop,
                safeBottom: safeBottom,
                imageUrlResolver: { token in
                    webNovel.flatMap { ReaderImageResolver.resolve(token: token, webNovel: $0) }
                }
            )
        } else if translationVersion != context.coordinator.boundTranslationVersion {
            // 全文翻译（#864）：译文分批到货，换 token 时钉住视口不跳。
            context.coordinator.boundTranslationVersion = translationVersion
            view.updateTokens(vm.displayTokens())
        }

        let overlays = vm.overlays
        if overlays != context.coordinator.lastOverlays {
            context.coordinator.lastOverlays = overlays
            view.applyOverlays(overlays)
        }

        if let command = vm.command, command.id != context.coordinator.lastCommandId {
            context.coordinator.lastCommandId = command.id
            switch command.kind {
            case .scrollToChar(let char, let animated):
                DispatchQueue.main.async { view.scrollToCharIndex(char, animated: animated) }
            case .setScrollFraction(let fraction):
                DispatchQueue.main.async { view.setScrollFraction(fraction) }
            case .ttsFollow(let char):
                let coordinator = context.coordinator
                DispatchQueue.main.async {
                    view.followTtsChar(char)
                    coordinator.reportTtsVisibility()
                }
            case .goToPage:
                break
            }
        }
    }
}

// MARK: - Checkable dialog (`WitDialog.CheckableDialogBuilder`)

/// Single-choice WitDialog: r28 `settingsCardBg` card (32pt side inset, ≤340pt
/// wide) over a 50 % scrim, 19pt bold title (24 / 24 padding), 52pt rows with
/// 15pt text and a 22pt accent check mark on the right — invisible, not
/// removed, when unchecked so the labels don't shift.
private struct ReaderCheckableDialog: View {
    let title: String
    let items: [String]
    let checkedIndex: Int
    let onSelect: (Int) -> Void
    let onDismiss: () -> Void

    var body: some View {
        ZStack {
            Color.black.opacity(0.5)
                .ignoresSafeArea()
                .onTapGesture(perform: onDismiss)
            VStack(alignment: .leading, spacing: 0) {
                Text(title)
                    .font(.system(size: 19, weight: .bold))
                    .foregroundStyle(Theme.v3Text1)
                    .padding(.horizontal, 24)
                    .padding(.top, 24)
                    .padding(.bottom, 4)
                ForEach(items.indices, id: \.self) { index in
                    Button { onSelect(index) } label: {
                        HStack(spacing: 12) {
                            Text(items[index])
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.v3Text1)
                                .frame(maxWidth: .infinity, alignment: .leading)
                            Image(systemName: "checkmark")
                                .font(.system(size: 16, weight: .semibold))
                                .foregroundStyle(Theme.v3TextAccent)
                                .frame(width: 22, height: 22)
                                .opacity(index == checkedIndex ? 1 : 0)
                        }
                        .padding(.horizontal, 24)
                        .frame(minHeight: 52)
                        .contentShape(.rect)
                    }
                    .buttonStyle(ReaderDialogRowStyle())
                }
            }
            .padding(.bottom, 12)
            .frame(width: min(UIScreen.main.bounds.width - 64, 340))
            .background(Theme.v3CardFill, in: .rect(cornerRadius: 28))
            .overlay(RoundedRectangle(cornerRadius: 28).strokeBorder(Theme.v3CardHairline, lineWidth: 1))
            .clipShape(.rect(cornerRadius: 28))
        }
        .transition(.opacity)
        .zIndex(10)
    }
}

/// Full-width row press feedback (`rowRipple`).
private struct ReaderDialogRowStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .background(configuration.isPressed ? Theme.v3Surface2 : Color.clear)
    }
}

// MARK: - Share sheet

private struct ActivityShareSheet: UIViewControllerRepresentable {
    let items: [Any]

    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }

    func updateUIViewController(_ controller: UIActivityViewController, context: Context) {}
}
