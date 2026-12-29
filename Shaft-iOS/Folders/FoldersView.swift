import SwiftUI
import UIKit

/// 统一自定义文件夹总览页（#1463，1:1 移植自 Android `FoldersFragment.kt`）。
///
/// 采用 React Bits 风格 3D 拟物化文件夹卡片网格 + iOS 26 液态玻璃浮层按钮：
/// - 单击闭合文件夹：物理弹簧翻折前盖 `-64°` 并扇形弹开最多 5 张真实预览卡，同时在卡底浮现「打开文件夹 ›」胶囊；
/// - 单击弹出的任意预览卡：直接跳入对应画师主页 / 画单详情 / 收藏标签库；
/// - 再次点击已展开文件夹本体或「打开文件夹 ›」或卡片文字区：进入 `FolderDetailView`；
/// - 长按或点击 `⋯`：展开操作菜单（打开 / 添加内容 / 编辑外观 / 上移 / 下移 / 删除）；
/// - 空态呈现可点击互动的 3D 示范文件夹 + 唯一主 CTA + 4 个一键创建预设卡。
struct FoldersView: View {
    var store: UserFolderStore = .shared
    /// 供测试和视觉截图跳过初始网络同步。
    var autoSync: Bool = true
    var initialOpenFolderId: Int64? = nil

    @State private var filter: FolderOverviewFilter = .all
    @State private var sortMode: FolderSortMode = .custom
    @State private var openFolderId: Int64? = nil
    @State private var demoFolderOpen = false
    @State private var showCreateEditor = false
    @State private var editingSummary: UserFolderSummary? = nil
    @State private var addingContentSummary: UserFolderSummary? = nil
    @State private var deletingSummary: UserFolderSummary? = nil
    @State private var creatingPresetKeys: Set<String> = []
    @State private var toastMessage: String? = nil

    @Environment(\.dismiss) private var dismiss
    @Environment(\.pushRoute) private var pushRoute
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.horizontalSizeClass) private var sizeClass
    @Environment(OnboardingStore.self) private var l10n

    private var copy: FolderCopy { FolderCopy(tag: l10n.activeTag) }

    private var visibleFolders: [UserFolderSummary] {
        let filtered: [UserFolderSummary]
        switch filter {
        case .all:
            filtered = store.folders
        case .hasArtists:
            filtered = store.folders.filter { $0.artistCount > 0 }
        case .hasCollections:
            filtered = store.folders.filter { $0.collectionCount > 0 }
        }

        switch sortMode {
        case .custom:
            return filtered.sorted { a, b in
                if a.folder.sortOrder != b.folder.sortOrder { return a.folder.sortOrder < b.folder.sortOrder }
                if a.folder.updatedAt != b.folder.updatedAt { return a.folder.updatedAt > b.folder.updatedAt }
                return a.id > b.id
            }
        case .recentUpdated:
            return filtered.sorted { $0.folder.updatedAt > $1.folder.updatedAt }
        case .mostItems:
            return filtered.sorted { a, b in
                if a.itemCount != b.itemCount { return a.itemCount > b.itemCount }
                return a.folder.updatedAt > b.folder.updatedAt
            }
        case .nameAsc:
            return filtered.sorted { $0.name.lowercased() < $1.name.lowercased() }
        }
    }

    private var subtitleText: String {
        if store.folders.isEmpty {
            return copy("folders_subtitle_empty")
        }
        return copy.format("folders_subtitle_stats", String(store.folders.count), String(store.distinctItemCount))
    }

    var body: some View {
        let folders = visibleFolders
        let hasAny = !store.folders.isEmpty
        let waitingFirstSync = !hasAny && !store.initialSyncDone && store.loggedIn

        ZStack(alignment: .bottom) {
            Theme.v3Bg.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                filterStrip
                contentStage(folders: folders, hasAny: hasAny, waitingFirstSync: waitingFirstSync)
            }

            // Floating Bottom-Trailing Create Pill (hidden in empty state, matching single-primary-CTA rule)
            if hasAny {
                HStack {
                    Spacer()
                    createFabButton
                }
                .padding(.trailing, 18)
                .padding(.bottom, 18)
            }

            // Toast Pill
            if let toastMessage {
                Text(toastMessage)
                    .font(.montserratSemiBold(13))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color(hex: 0x1A1A2E).opacity(0.92), in: Capsule())
                    .padding(.bottom, hasAny ? 80 : 24)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .onAppear {
            if let initialOpenFolderId { openFolderId = initialOpenFolderId }
        }
        .task {
            guard autoSync else { return }
            _ = await store.refresh(force: false)
            await store.refreshUnfiledCount()
        }
        .sheet(isPresented: $showCreateEditor) {
            FolderEditorSheet { name, desc, hex, mat, reqId in
                let result = await store.createFolder(
                    name: name,
                    description: desc,
                    colorHex: hex,
                    material: mat,
                    requestId: reqId
                )
                if case .success(let created) = result {
                    showToast(copy.format("folders_created_toast", created.name))
                }
                return result
            }
        }
        .sheet(item: $editingSummary) { summary in
            FolderEditorSheet(
                initial: summary.folder,
                initialPreviews: summary.previewCards,
                initialItemCount: summary.itemCount
            ) { name, desc, hex, mat, _ in
                let result = await store.updateFolder(
                    folderId: summary.id,
                    name: name,
                    description: desc,
                    colorHex: hex,
                    material: mat
                )
                if case .success = result {
                    showToast(copy("folders_updated_toast"))
                }
                return result
            }
        }
        .sheet(item: $addingContentSummary) { summary in
            FolderAddContentSheet(
                folderId: summary.id,
                folderName: summary.name,
                initialItemKeys: Set(store.items(in: summary.id).map(\.itemKey)),
                store: store
            ) { add, removeKeys in
                await store.updateFolderItems(folderId: summary.id, add: add, removeKeys: removeKeys)
            }
        }
        .alert(
            deletingSummary.map { copy.format("folders_delete_title", $0.name) } ?? "",
            isPresented: Binding(get: { deletingSummary != nil }, set: { if !$0 { deletingSummary = nil } }),
            presenting: deletingSummary
        ) { summary in
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(copy("folders_delete"), role: .destructive) {
                deleteFolder(summary)
            }
        } message: { _ in
            Text(copy("folders_delete_message"))
        }
    }

    // MARK: - Top Bar (iOS Liquid Glass Actions)

    private var topBar: some View {
        HStack(spacing: 6) {
            Button {
                if openFolderId != nil {
                    withAnimation(.spring(duration: 0.25)) { openFolderId = nil }
                } else {
                    dismiss()
                }
            } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .nativeToolbarGlassCircle()
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("folders_cd_back"))

            VStack(alignment: .leading, spacing: 2) {
                Text(copy("folders_title"))
                    .font(.montserratExtraBold(21))
                    .foregroundStyle(Theme.v3Text1)
                    .lineLimit(1)
                Text(subtitleText)
                    .font(.montserratMedium(12))
                    .foregroundStyle(Theme.v3Text2)
                    .lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 2)

            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: 6) {
                    topBarTrailingControls
                }
            } else {
                topBarTrailingControls
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var topBarTrailingControls: some View {
        HStack(spacing: 4) {
            Menu {
                sortMenuItem(.custom, key: "folders_sort_custom")
                sortMenuItem(.recentUpdated, key: "folders_sort_recent")
                sortMenuItem(.mostItems, key: "folders_sort_most_items")
                sortMenuItem(.nameAsc, key: "folders_sort_name")
            } label: {
                Image(systemName: "arrow.up.arrow.down")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.v3Text1)
                    .frame(width: 40, height: 40)
                    .nativeToolbarGlassCircle()
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .tint(Theme.v3Text1)
            .accessibilityLabel(copy("folders_sort_title"))

            Button { openCreateEditorFlow() } label: {
                Image("drawer-folder-add")
                    .renderingMode(.template)
                    .resizable()
                    .scaledToFit()
                    .frame(width: 20, height: 20)
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .nativeToolbarGlassCircle()
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("folders_new"))
        }
    }

    private func sortMenuItem(_ mode: FolderSortMode, key: String) -> some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            sortMode = mode
        } label: {
            if sortMode == mode {
                Label(copy(key), systemImage: "checkmark")
            } else {
                Text(copy(key))
            }
        }
    }

    // MARK: - Segmented Filter + Unfiled Artists Tonal Chip

    private var filterStrip: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                HStack(spacing: 2) {
                    filterSegment(.all, title: copy("folders_filter_all"))
                    filterSegment(.hasArtists, title: copy("folders_filter_artists"))
                    filterSegment(.hasCollections, title: copy("folders_filter_collections"))
                }
                .padding(3)
                .background(Theme.v3Surface2, in: Capsule())

                if store.unfiledArtistCount > 0 && !store.folders.isEmpty {
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        pushRoute(FolderNavigation.unfiledFollowingRoute)
                    } label: {
                        Text(copy.format("folders_filter_unfiled_artists", String(store.unfiledArtistCount)))
                            .font(.montserratSemiBold(12.5))
                            .foregroundStyle(Theme.v3TextAccent)
                            .padding(.horizontal, 12)
                            .frame(minHeight: 34)
                            .background(Theme.brand.opacity(0.14), in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.brand.opacity(0.28), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 6)
        }
    }

    private func filterSegment(_ value: FolderOverviewFilter, title: String) -> some View {
        let active = filter == value
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            filter = value
            openFolderId = nil
        } label: {
            Text(title)
                .font(.montserratSemiBold(13))
                .foregroundStyle(active ? .white : Theme.v3Text2)
                .padding(.horizontal, 13)
                .padding(.vertical, 6)
                .background(active ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(.clear), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Main Content Stage

    @ViewBuilder
    private func contentStage(folders: [UserFolderSummary], hasAny: Bool, waitingFirstSync: Bool) -> some View {
        if waitingFirstSync {
            VStack {
                Spacer()
                ProgressView()
                Spacer()
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else if !hasAny {
            interactiveEmptyState
        } else if folders.isEmpty {
            ScrollView {
                VStack {
                    Text(copy("folders_detail_empty_filtered"))
                        .font(.montserratMedium(14))
                        .foregroundStyle(Theme.v3Text2)
                        .padding(.top, 96)
                }
                .frame(maxWidth: .infinity)
            }
            .refreshable { await performRefresh() }
        } else {
            GeometryReader { geo in
                let cols = columnCount(for: geo.size.width)
                let spacing: CGFloat = 12
                let horizontalPad: CGFloat = 16
                let cellWidth = max(120, (geo.size.width - horizontalPad * 2 - spacing * CGFloat(cols - 1)) / CGFloat(cols))
                let folderVisualWidth = max(108, min(176, cellWidth - 20))

                ScrollView {
                    LazyVGrid(
                        columns: Array(repeating: GridItem(.flexible(), spacing: spacing), count: cols),
                        spacing: 14
                    ) {
                        ForEach(folders) { summary in
                            folderGridCell(summary: summary, folderWidth: folderVisualWidth)
                                .zIndex(openFolderId == summary.id ? 10 : 0)
                        }
                    }
                    .padding(.horizontal, horizontalPad)
                    .padding(.top, 8)
                    .padding(.bottom, 96)
                }
                .refreshable { await performRefresh() }
            }
        }
    }

    private func folderGridCell(summary: UserFolderSummary, folderWidth: CGFloat) -> some View {
        let isOpen = openFolderId == summary.id
        let isDark = colorScheme == .dark
        let accentARGB = FolderColorPresets.resolveARGB(hex: summary.colorHex, isDark: isDark)
        let accentColor = FolderColorPalette.swiftColor(accentARGB)
        let metaText = copy.formatCompositionShort(summary)

        return ZStack(alignment: .topTrailing) {
            VStack(spacing: 0) {
                ZStack(alignment: .bottom) {
                    SkeuomorphicFolderView(
                        colorHex: summary.colorHex,
                        material: summary.material,
                        tabBadgeText: "\(summary.itemCount)",
                        previews: summary.previewCards,
                        isOpen: isOpen,
                        width: folderWidth,
                        onOpenStateChanged: { nowOpen in
                            withAnimation(.spring(duration: 0.28, bounce: 0.25)) {
                                openFolderId = nowOpen ? summary.id : nil
                            }
                        },
                        onPreviewCardClick: { preview in
                            if let route = FolderNavigation.route(for: preview, currentUid: store.ownerUid) {
                                pushRoute(route)
                            }
                        },
                        onOpenFolderBodyClick: {
                            pushRoute(.folderDetail(summary.id))
                        }
                    )

                    if isOpen {
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            pushRoute(.folderDetail(summary.id))
                        } label: {
                            Text(copy("folders_open_with_arrow"))
                                .font(.montserratBold(12))
                                .foregroundStyle(.white)
                                .padding(.horizontal, 14)
                                .frame(height: 32)
                                .background(Theme.brand, in: Capsule())
                                .shadow(color: Theme.brand.opacity(0.35), radius: 6, y: 2)
                        }
                        .buttonStyle(.plain)
                        .padding(.bottom, 6)
                        .transition(.scale(scale: 0.86).combined(with: .opacity))
                    }
                }
                .padding(.top, 6)

                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    pushRoute(.folderDetail(summary.id))
                } label: {
                    VStack(spacing: 2) {
                        Text(summary.name)
                            .font(.montserratBold(15))
                            .foregroundStyle(Theme.v3Text1)
                            .lineLimit(1)
                        Text(metaText)
                            .font(.montserratMedium(12))
                            .foregroundStyle(Theme.v3Text2)
                            .lineLimit(1)
                    }
                    .frame(maxWidth: .infinity)
                    .padding(.top, 8)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 10)
            .padding(.top, 8)
            .padding(.bottom, 14)

            // Top-trailing overflow menu
            Menu {
                folderMenuItems(summary)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.v3Text2)
                    .rotationEffect(.degrees(90))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tint(Theme.v3Text2)
            .accessibilityLabel(copy("folders_cd_more"))
        }
        .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(
                    isOpen ? accentColor.opacity(isDark ? 0.58 : 0.45) : Theme.v3CardHairline,
                    lineWidth: isOpen ? 1.5 : 0.75
                )
        )
        .shadow(color: isOpen ? accentColor.opacity(isDark ? 0.25 : 0.18) : .clear, radius: isOpen ? 12 : 0, y: isOpen ? 4 : 0)
        .contextMenu {
            folderMenuItems(summary)
        }
    }

    @ViewBuilder
    private func folderMenuItems(_ summary: UserFolderSummary) -> some View {
        let ordered = store.folders
        let index = ordered.firstIndex(where: { $0.id == summary.id }) ?? -1
        let allowReorder = sortMode == .custom && filter == .all && ordered.count > 1

        Button {
            pushRoute(.folderDetail(summary.id))
        } label: {
            Label(copy("folders_open"), systemImage: "folder")
        }

        Button {
            addingContentSummary = summary
        } label: {
            Label(copy("folders_add_content"), systemImage: "plus")
        }

        Button {
            editingSummary = summary
        } label: {
            Label(copy("folders_edit_appearance"), systemImage: "paintpalette")
        }

        if allowReorder && index > 0 {
            Button {
                moveFolder(summary.id, delta: -1)
            } label: {
                Label(copy("folders_move_up"), systemImage: "arrow.up")
            }
        }

        if allowReorder && index >= 0 && index < ordered.count - 1 {
            Button {
                moveFolder(summary.id, delta: +1)
            } label: {
                Label(copy("folders_move_down"), systemImage: "arrow.down")
            }
        }

        Divider()

        Button(role: .destructive) {
            deletingSummary = summary
        } label: {
            Label(copy("folders_delete"), systemImage: "trash")
        }
    }

    // MARK: - Interactive Empty State (Demo 3D Folder + Single CTA + 4 Starter Presets)

    private var interactiveEmptyState: some View {
        let presets: [(key: String, hex: String, material: FolderMaterial)] = [
            ("folders_preset_illustration", "#5227FF", .solid),
            ("folders_preset_scenery", "#0EA5E9", .glass),
            ("folders_preset_artlists", "#F59E0B", .solid),
            ("folders_preset_bookmarks", "#10B981", .matte),
        ]

        return ScrollView {
            VStack(spacing: 0) {
                SkeuomorphicFolderView(
                    colorHex: "#5227FF",
                    material: .solid,
                    tabBadgeText: "✦",
                    previews: [],
                    isOpen: demoFolderOpen,
                    width: 188,
                    onOpenStateChanged: { demoFolderOpen = $0 },
                    onOpenFolderBodyClick: { demoFolderOpen = false }
                )

                Text(copy("folders_empty_title"))
                    .font(.montserratExtraBold(20))
                    .foregroundStyle(Theme.v3Text1)
                    .multilineTextAlignment(.center)
                    .padding(.top, 18)

                Text(copy("folders_empty_desc"))
                    .font(.system(size: 14))
                    .foregroundStyle(Theme.v3Text2)
                    .multilineTextAlignment(.center)
                    .lineSpacing(4)
                    .padding(.top, 8)

                Button {
                    openCreateEditorFlow()
                } label: {
                    HStack(spacing: 8) {
                        Image("drawer-folder-add")
                            .renderingMode(.template)
                            .resizable()
                            .scaledToFit()
                            .frame(width: 18, height: 18)
                        Text(copy("folders_empty_cta"))
                            .font(.montserratBold(15))
                    }
                    .foregroundStyle(.white)
                    .padding(.horizontal, 24)
                    .frame(height: 50)
                    .background(Theme.brand, in: Capsule())
                    .shadow(color: Theme.brand.opacity(0.32), radius: 10, y: 4)
                }
                .buttonStyle(.plain)
                .padding(.top, 22)

                Text(copy("folders_starter_label"))
                    .font(.montserratBold(12))
                    .foregroundStyle(Theme.v3TextAccent)
                    .padding(.top, 28)

                LazyVGrid(
                    columns: [GridItem(.flexible(), spacing: 10), GridItem(.flexible(), spacing: 10)],
                    spacing: 10
                ) {
                    ForEach(presets, id: \.key) { preset in
                        let name = copy(preset.key)
                        let busy = creatingPresetKeys.contains(preset.key)
                        Button {
                            createPresetFolder(key: preset.key, name: name, hex: preset.hex, material: preset.material)
                        } label: {
                            HStack(spacing: 8) {
                                MiniSkeuomorphicFolderIcon(colorHex: preset.hex, material: preset.material, hasItems: true)
                                    .frame(width: 32, height: 32)
                                Text(name)
                                    .font(.montserratBold(13))
                                    .foregroundStyle(Theme.v3Text1)
                                    .lineLimit(1)
                                Spacer(minLength: 0)
                            }
                            .padding(.horizontal, 12)
                            .frame(minHeight: 52)
                            .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                            .overlay(
                                RoundedRectangle(cornerRadius: 18, style: .continuous)
                                    .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
                            )
                        }
                        .buttonStyle(.plain)
                        .disabled(busy)
                        .opacity(busy ? 0.6 : 1)
                    }
                }
                .padding(.top, 12)
            }
            .padding(.horizontal, 24)
            .padding(.top, 24)
            .padding(.bottom, 48)
        }
        .refreshable { await performRefresh() }
    }

    // MARK: - Floating Liquid Glass FAB

    private var createFabButton: some View {
        Button {
            openCreateEditorFlow()
        } label: {
            HStack(spacing: 8) {
                Image(systemName: "plus")
                    .font(.system(size: 15, weight: .bold))
                Text(copy("folders_new"))
                    .font(.montserratBold(14.5))
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 20)
            .frame(height: 50)
            .background(Theme.brand, in: Capsule())
            .shadow(color: Theme.brand.opacity(0.36), radius: 12, y: 4)
        }
        .buttonStyle(.plain)
    }

    // MARK: - Actions

    private func columnCount(for width: CGFloat) -> Int {
        if width >= 900 { return 4 }
        if width >= 600 { return 3 }
        return 2
    }

    private func openCreateEditorFlow() {
        guard store.loggedIn else {
            showToast(copy("folders_login_required"))
            return
        }
        showCreateEditor = true
    }

    private func createPresetFolder(key: String, name: String, hex: String, material: FolderMaterial) {
        guard !creatingPresetKeys.contains(key) else { return }
        guard store.loggedIn else {
            showToast(copy("folders_login_required"))
            return
        }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        creatingPresetKeys.insert(key)
        let reqId = UUID().uuidString.lowercased()
        Task {
            defer { creatingPresetKeys.remove(key) }
            let result = await store.createFolder(name: name, description: "", colorHex: hex, material: material, requestId: reqId)
            switch result {
            case .success(let created):
                showToast(copy.format("folders_created_toast", created.name))
            case .failure(let err):
                showToast(err.localizedDescription.isEmpty ? copy("folders_err_action_failed") : err.localizedDescription)
            }
        }
    }

    private func moveFolder(_ folderId: Int64, delta: Int) {
        sortMode = .custom
        Task {
            let result = await store.moveFolder(folderId: folderId, delta: delta)
            if case .failure(let err) = result {
                showToast(err.localizedDescription.isEmpty ? copy("folders_err_action_failed") : err.localizedDescription)
            }
        }
    }

    private func deleteFolder(_ summary: UserFolderSummary) {
        Task {
            let result = await store.deleteFolder(folderId: summary.id)
            switch result {
            case .success:
                if openFolderId == summary.id { openFolderId = nil }
                showToast(copy.format("folders_deleted_toast", summary.name))
            case .failure(let err):
                showToast(err.localizedDescription.isEmpty ? copy("folders_err_action_failed") : err.localizedDescription)
            }
        }
    }

    private func performRefresh() async {
        let result = await store.refresh(force: true)
        if case .failure(let err) = result {
            showToast(err.localizedDescription.isEmpty ? copy("folders_err_action_failed") : err.localizedDescription)
        }
    }

    private func showToast(_ text: String) {
        withAnimation(.easeInOut(duration: 0.2)) { toastMessage = text }
        Task {
            try? await Task.sleep(for: .seconds(2.2))
            if toastMessage == text {
                withAnimation(.easeInOut(duration: 0.2)) { toastMessage = nil }
            }
        }
    }
}
