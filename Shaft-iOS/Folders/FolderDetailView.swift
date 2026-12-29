import SwiftUI
import UIKit

/// 统一自定义文件夹详情页（#1463，1:1 移植自 Android `FolderDetailFragment.kt`）。
///
/// - Hero：可互动 184pt 3D 拟物文件夹主视觉 + 标题/描述/构成统计 + 「添加内容 / 编辑外观」胶囊按钮；
/// - 类型分段筛选（全部 / 画师 / 画单 / 收藏标签）+ 文件夹内即时搜索框；
/// - 混合渲染：已关注画师（自动从本地关注镜像水合 3 作品预览）、画单卡（V3 22pt 收藏卡）、收藏标签卡（V3 22pt 收藏卡）；
/// - 任意条目长按或 `⋯`：打开详情 / 管理所属文件夹 / 移出此文件夹（带底部 Undo 撤销条）。
struct FolderDetailView: View {
    let folderId: Int64
    let store: UserFolderStore
    let autoSync: Bool
    let initialHeroOpen: Bool

    @State private var typeFilter: FolderDetailTypeFilter = .all
    @State private var searchQuery = ""
    @State private var heroOpen: Bool
    @State private var hydratedArtists: [Int64: UserPreview] = [:]
    @State private var showAddContent = false
    @State private var showEditAppearance = false
    @State private var showDeleteConfirm = false
    @State private var manageFoldersSnapshot: FolderItemSnapshot? = nil
    @State private var undoItem: (token: UUID, label: String, snapshot: FolderItemSnapshot)? = nil
    @State private var toastMessage: String? = nil

    init(
        folderId: Int64,
        store: UserFolderStore = .shared,
        autoSync: Bool = true,
        initialHeroOpen: Bool = false
    ) {
        self.folderId = folderId
        self.store = store
        self.autoSync = autoSync
        self.initialHeroOpen = initialHeroOpen
        self._heroOpen = State(initialValue: initialHeroOpen)
    }

    @Environment(\.dismiss) private var dismiss
    @Environment(\.pushRoute) private var pushRoute
    @Environment(OnboardingStore.self) private var l10n

    private var copy: FolderCopy { FolderCopy(tag: l10n.activeTag) }
    private var summary: UserFolderSummary? { store.folderSummary(id: folderId) }
    private var allItems: [UserFolderItemEntity] { store.items(in: folderId) }

    private var filteredItems: [UserFolderItemEntity] {
        let q = searchQuery.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return allItems.filter { item in
            let typeOk: Bool = switch typeFilter {
            case .all: true
            case .artist: item.type == .artist
            case .artlist: item.type == .artlist
            case .bookmarkTag: item.type == .bookmarkTag
            }
            guard typeOk else { return false }
            if q.isEmpty { return true }
            return item.title.lowercased().contains(q)
                || item.subtitle.lowercased().contains(q)
                || item.targetId.lowercased().contains(q)
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            Theme.v3Bg.ignoresSafeArea()

            VStack(spacing: 0) {
                topBar
                ScrollView {
                    LazyVStack(spacing: 12) {
                        if let summary {
                            heroSection(summary)
                            if filteredItems.isEmpty {
                                emptyNotice(isFiltered: !allItems.isEmpty)
                            } else {
                                ForEach(filteredItems) { entity in
                                    itemRow(entity)
                                }
                            }
                        } else {
                            ProgressView()
                                .padding(.top, 80)
                        }
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 4)
                    .padding(.bottom, 40)
                }
                .scrollDismissesKeyboard(.interactively)
                .refreshable { await performSync() }
            }

            // Floating Undo Snackbar on item removal
            if let undoItem {
                HStack(spacing: 12) {
                    Text(copy.format("folders_removed_item_toast", undoItem.label))
                        .font(.montserratMedium(13))
                        .foregroundStyle(.white)
                        .lineLimit(1)
                    Spacer(minLength: 0)
                    Button {
                        restoreRemovedItem(undoItem.snapshot)
                    } label: {
                        Text(copy("folders_undo"))
                            .font(.montserratBold(13))
                            .foregroundStyle(Theme.glow)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .background(Color(hex: 0x1A1A2E).opacity(0.94), in: Capsule())
                .shadow(color: .black.opacity(0.25), radius: 10, y: 4)
                .padding(.horizontal, 16)
                .padding(.bottom, 18)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            } else if let toastMessage {
                Text(toastMessage)
                    .font(.montserratSemiBold(13))
                    .foregroundStyle(.white)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 10)
                    .background(Color(hex: 0x1A1A2E).opacity(0.92), in: Capsule())
                    .padding(.bottom, 20)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .navigationBarBackButtonHidden()
        .toolbar(.hidden, for: .navigationBar)
        .task {
            await hydrateArtists()
            if autoSync {
                await performSync()
            }
        }
        .onChange(of: allItems) { _, _ in
            Task { await hydrateArtists() }
        }
        .sheet(isPresented: $showAddContent) {
            if let summary {
                FolderAddContentSheet(
                    folderId: summary.id,
                    folderName: summary.name,
                    initialItemKeys: Set(allItems.map(\.itemKey)),
                    store: store
                ) { add, removeKeys in
                    await store.updateFolderItems(folderId: summary.id, add: add, removeKeys: removeKeys)
                }
            }
        }
        .sheet(isPresented: $showEditAppearance) {
            if let summary {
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
        }
        .sheet(item: $manageFoldersSnapshot) { snap in
            ItemFolderPickerSheet(snapshot: snap, store: store)
        }
        .alert(
            summary.map { copy.format("folders_delete_title", $0.name) } ?? "",
            isPresented: $showDeleteConfirm
        ) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(copy("folders_delete"), role: .destructive) {
                deleteThisFolder()
            }
        } message: {
            Text(copy("folders_delete_message"))
        }
    }

    // MARK: - Top Bar

    private var topBar: some View {
        HStack(spacing: 6) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.backward")
                    .font(.system(size: 17, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .nativeToolbarGlassCircle()
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("folders_cd_back"))

            Text(summary?.name ?? copy("folders_title"))
                .font(.montserratExtraBold(18))
                .foregroundStyle(Theme.v3Text1)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.leading, 4)

            if #available(iOS 26, *) {
                GlassEffectContainer(spacing: 6) {
                    topBarTrailing
                }
            } else {
                topBarTrailing
            }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 6)
    }

    private var topBarTrailing: some View {
        HStack(spacing: 4) {
            Button { showAddContent = true } label: {
                Image(systemName: "plus")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(width: 40, height: 40)
                    .nativeToolbarGlassCircle()
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("folders_add_content"))

            Menu {
                Button { showAddContent = true } label: {
                    Label(copy("folders_add_content"), systemImage: "plus")
                }
                Button { showEditAppearance = true } label: {
                    Label(copy("folders_edit_appearance"), systemImage: "paintpalette")
                }
                Divider()
                Button(role: .destructive) { showDeleteConfirm = true } label: {
                    Label(copy("folders_delete"), systemImage: "trash")
                }
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(Theme.v3Text1)
                    .frame(width: 40, height: 40)
                    .nativeToolbarGlassCircle()
                    .frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .tint(Theme.v3Text1)
            .accessibilityLabel(copy("folders_cd_more"))
        }
    }

    // MARK: - Hero Card + Segmented Filter + In-Folder Search

    private func heroSection(_ summary: UserFolderSummary) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            VStack(spacing: 0) {
                SkeuomorphicFolderView(
                    colorHex: summary.colorHex,
                    material: summary.material,
                    tabBadgeText: "\(summary.itemCount)",
                    previews: summary.previewCards,
                    isOpen: heroOpen,
                    width: 184,
                    onOpenStateChanged: { heroOpen = $0 },
                    onPreviewCardClick: { preview in
                        if let route = FolderNavigation.route(for: preview, currentUid: store.ownerUid) {
                            pushRoute(route)
                        }
                    },
                    onOpenFolderBodyClick: { heroOpen = false }
                )

                Text(summary.name)
                    .font(.montserratExtraBold(22))
                    .foregroundStyle(Theme.v3Text1)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.top, 10)

                if !summary.description.isEmpty {
                    Text(summary.description)
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.v3Text2)
                        .multilineTextAlignment(.center)
                        .lineLimit(3)
                        .padding(.top, 4)
                }

                Text(copy.format(
                    "folders_composition_summary",
                    String(summary.artistCount),
                    String(summary.artlistCount),
                    String(summary.bookmarkTagCount)
                ))
                .font(.montserratSemiBold(12))
                .foregroundStyle(Theme.v3Text3)
                .padding(.top, 6)

                HStack(spacing: 10) {
                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        showAddContent = true
                    } label: {
                        Text(copy("folders_add_content"))
                            .font(.montserratSemiBold(14))
                            .foregroundStyle(.white)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Theme.brand, in: Capsule())
                    }
                    .buttonStyle(.plain)

                    Button {
                        UISelectionFeedbackGenerator().selectionChanged()
                        showEditAppearance = true
                    } label: {
                        Text(copy("folders_edit_appearance"))
                            .font(.montserratSemiBold(14))
                            .foregroundStyle(Theme.v3TextAccent)
                            .frame(maxWidth: .infinity, minHeight: 46)
                            .background(Theme.brand.opacity(0.14), in: Capsule())
                            .overlay(Capsule().strokeBorder(Theme.brand.opacity(0.28), lineWidth: 0.75))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.top, 14)
            }
            .padding(.horizontal, 18)
            .padding(.top, 10)
            .padding(.bottom, 18)
            .frame(maxWidth: .infinity)
            .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 22, style: .continuous)
                    .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
            )

            // Type Filter Segmented Strip
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 2) {
                    typeSegment(.all, title: copy.format("folders_detail_all", String(summary.itemCount)))
                    typeSegment(.artist, title: copy.format("folders_detail_artists", String(summary.artistCount)))
                    typeSegment(.artlist, title: copy.format("folders_detail_artlists", String(summary.artlistCount)))
                    typeSegment(.bookmarkTag, title: copy.format("folders_detail_bookmark_tags", String(summary.bookmarkTagCount)))
                }
                .padding(3)
                .background(Theme.v3Surface2, in: Capsule())
            }
            .padding(.top, 12)

            // Instant In-Folder Search Box
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.v3Text3)
                TextField(copy("folders_detail_search_hint"), text: $searchQuery)
                    .font(.montserratMedium(14))
                    .foregroundStyle(Theme.v3Text1)
                    .autocorrectionDisabled()
                if !searchQuery.isEmpty {
                    Button { searchQuery = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.v3Text3)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(height: 46)
            .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
            )
            .padding(.top, 10)
        }
    }

    private func typeSegment(_ value: FolderDetailTypeFilter, title: String) -> some View {
        let active = typeFilter == value
        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            typeFilter = value
        } label: {
            Text(title)
                .font(.montserratSemiBold(12.5))
                .foregroundStyle(active ? .white : Theme.v3Text2)
                .padding(.horizontal, 12)
                .padding(.vertical, 6)
                .background(active ? AnyShapeStyle(Theme.brand) : AnyShapeStyle(.clear), in: Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Mixed Content Rows (Artist / Artlist / Bookmark Tag)

    @ViewBuilder
    private func itemRow(_ entity: UserFolderItemEntity) -> some View {
        switch entity.type {
        case .artist:
            let artistId = entity.numericTargetId ?? 0
            let preview = hydratedArtists[artistId] ?? fallbackUserPreview(entity)
            VStack(alignment: .leading, spacing: 0) {
                Button {
                    if artistId > 0 { pushRoute(.userProfile(artistId)) }
                } label: {
                    UserPreviewRow(preview: preview)
                        .padding(12)
                        .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 22, style: .continuous)
                                .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
                        )
                }
                .buttonStyle(.plain)
                .contextMenu { itemMenuItems(entity) }
            }

        case .artlist, .bookmarkTag:
            collectionCard(entity)
        }
    }

    private func collectionCard(_ entity: UserFolderItemEntity) -> some View {
        let isTag = entity.type == .bookmarkTag
        let typePillText = copy(isTag ? "folders_item_type_bookmark_tag" : "folders_item_type_artlist")
        let imgUrl = entity.previewImageUrl.isEmpty ? entity.avatarUrl : entity.previewImageUrl

        let (metaInline, titleText, subtitleText): (String, String, String) = {
            if isTag {
                let meta = FolderItemKey.parseBookmarkTagMeta(entity.metaJson)
                let shelfKey: String = switch (meta.isNovel, meta.isPrivate) {
                case (true, true): "folders_item_btag_novel_private"
                case (true, false): "folders_item_btag_novel_public"
                case (false, true): "folders_item_btag_illust_private"
                case (false, false): "folders_item_btag_illust_public"
                }
                let rawTitle = entity.title.isEmpty ? entity.targetId : entity.title
                let display = rawTitle.hasPrefix("#") ? rawTitle : "#\(rawTitle)"
                var subParts: [String] = []
                if !meta.translatedName.isEmpty { subParts.append(meta.translatedName) }
                if meta.count > 0 { subParts.append(copy.format("folders_item_artlist_works", String(meta.count))) }
                return (copy(shelfKey), display, subParts.joined(separator: " · "))
            } else {
                let meta = FolderItemKey.parseArtlistMeta(entity.metaJson)
                let inline = meta.workCount > 0 ? copy.format("folders_item_artlist_works", String(meta.workCount)) : ""
                let title = entity.title.isEmpty ? "#\(entity.targetId)" : entity.title
                let sub = entity.subtitle.isEmpty ? meta.ownerName : entity.subtitle
                return (inline, title, sub)
            }
        }()

        return HStack(spacing: 12) {
            Button {
                if let route = FolderNavigation.route(for: entity, currentUid: store.ownerUid) {
                    pushRoute(route)
                }
            } label: {
                HStack(spacing: 14) {
                    ZStack {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .fill(Theme.brand.opacity(0.15))
                        if let url = URL(string: imgUrl), !imgUrl.isEmpty {
                            PixivAsyncImage(url: url, showsProgress: false)
                        } else {
                            Text(isTag ? "#" : "✦")
                                .font(.montserratExtraBold(22))
                                .foregroundStyle(Theme.v3TextAccent)
                        }
                    }
                    .frame(width: 64, height: 64)
                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(Theme.brand.opacity(0.28), lineWidth: 0.75)
                    )

                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 8) {
                            Text(typePillText)
                                .font(.montserratBold(10))
                                .foregroundStyle(Theme.v3TextAccent)
                                .padding(.horizontal, 8)
                                .padding(.vertical, 2)
                                .background(Theme.brand.opacity(0.15), in: Capsule())
                            if !metaInline.isEmpty {
                                Text(metaInline)
                                    .font(.montserratMedium(11))
                                    .foregroundStyle(Theme.v3Text3)
                                    .lineLimit(1)
                            }
                        }
                        Text(titleText)
                            .font(.montserratBold(15))
                            .foregroundStyle(Theme.v3Text1)
                            .lineLimit(1)
                        if !subtitleText.isEmpty {
                            Text(subtitleText)
                                .font(.system(size: 12))
                                .foregroundStyle(Theme.v3Text2)
                                .lineLimit(1)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Menu {
                itemMenuItems(entity)
            } label: {
                Image(systemName: "ellipsis")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.v3Text2)
                    .rotationEffect(.degrees(90))
                    .frame(width: 40, height: 40)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .tint(Theme.v3Text2)
            .accessibilityLabel(copy("folders_cd_more"))
        }
        .padding(12)
        .frame(minHeight: 84)
        .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 22, style: .continuous)
                .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
        )
        .contextMenu { itemMenuItems(entity) }
    }

    @ViewBuilder
    private func itemMenuItems(_ entity: UserFolderItemEntity) -> some View {
        Button {
            if let route = FolderNavigation.route(for: entity, currentUid: store.ownerUid) {
                pushRoute(route)
            }
        } label: {
            Label(copy("folders_detail_open_item"), systemImage: "arrow.up.right.square")
        }

        Button {
            manageFoldersSnapshot = entity.toSnapshot()
        } label: {
            Label(copy("folders_detail_manage_folders"), systemImage: "folder")
        }

        Divider()

        Button(role: .destructive) {
            removeItemWithUndo(entity)
        } label: {
            Label(copy("folders_detail_remove_from_this"), systemImage: "trash")
        }
    }

    // MARK: - Empty Notice

    private func emptyNotice(isFiltered: Bool) -> some View {
        VStack(spacing: 8) {
            Text(copy(isFiltered ? "folders_detail_empty_filtered" : "folders_detail_empty_title"))
                .font(.montserratBold(15))
                .foregroundStyle(Theme.v3Text1)
                .multilineTextAlignment(.center)
            if !isFiltered {
                Text(copy("folders_detail_empty_desc"))
                    .font(.system(size: 13))
                    .foregroundStyle(Theme.v3Text2)
                    .multilineTextAlignment(.center)
                Button {
                    showAddContent = true
                } label: {
                    Text(copy("folders_detail_empty_cta"))
                        .font(.montserratSemiBold(13.5))
                        .foregroundStyle(Theme.v3TextAccent)
                        .padding(.horizontal, 18)
                        .frame(height: 40)
                        .background(Theme.brand.opacity(0.14), in: Capsule())
                        .overlay(Capsule().strokeBorder(Theme.brand.opacity(0.28), lineWidth: 0.75))
                }
                .buttonStyle(.plain)
                .padding(.top, 6)
            }
        }
        .padding(.vertical, 36)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity)
    }

    // MARK: - Actions

    private func hydrateArtists() async {
        hydratedArtists = await store.repository.hydrateArtistUserPreviews(items: allItems, ownerUid: store.ownerUid)
    }

    private func performSync() async {
        let result = await store.syncFolderDetail(folderId: folderId)
        if case .failure(let err) = result {
            if let apiErr = err as? FolderAPIError, apiErr.code == "folder_not_found" {
                dismiss()
                return
            }
            showToast(err.localizedDescription.isEmpty ? copy("folders_err_action_failed") : err.localizedDescription)
        }
    }

    private func removeItemWithUndo(_ entity: UserFolderItemEntity) {
        let snap = entity.toSnapshot()
        let label = entity.title.isEmpty ? entity.targetId : entity.title
        Task {
            let result = await store.removeItemFromFolder(folderId: folderId, itemKey: entity.itemKey)
            switch result {
            case .success:
                let token = UUID()
                withAnimation(.easeInOut(duration: 0.2)) {
                    undoItem = (token: token, label: label, snapshot: snap)
                }
                Task {
                    try? await Task.sleep(for: .seconds(4.0))
                    if undoItem?.token == token {
                        withAnimation(.easeInOut(duration: 0.2)) { undoItem = nil }
                    }
                }
            case .failure(let err):
                showToast(err.localizedDescription.isEmpty ? copy("folders_err_action_failed") : err.localizedDescription)
            }
        }
    }

    private func restoreRemovedItem(_ snapshot: FolderItemSnapshot) {
        withAnimation(.easeInOut(duration: 0.2)) { undoItem = nil }
        Task {
            let result = await store.restoreItemToFolder(folderId: folderId, snapshot: snapshot)
            if case .success = result {
                showToast(copy("folders_restored_toast"))
            }
        }
    }

    private func deleteThisFolder() {
        Task {
            let result = await store.deleteFolder(folderId: folderId)
            switch result {
            case .success:
                dismiss()
            case .failure(let err):
                showToast(err.localizedDescription.isEmpty ? copy("folders_err_action_failed") : err.localizedDescription)
            }
        }
    }

    private func fallbackUserPreview(_ item: UserFolderItemEntity) -> UserPreview {
        let aid = item.numericTargetId ?? 0
        let cleanAccount = item.subtitle.hasPrefix("@") ? String(item.subtitle.dropFirst()) : item.subtitle
        let avatarUrls: ImageUrls? = item.avatarUrl.isEmpty ? nil : ImageUrls(
            url: nil, large: nil, medium: item.avatarUrl, original: nil,
            small: nil, squareMedium: nil, px170x170: nil, px50x50: nil
        )
        return UserPreview(
            user: PixivUser(
                id: aid,
                name: item.title.isEmpty ? "ID \(aid)" : item.title,
                account: cleanAccount.isEmpty ? nil : cleanAccount,
                profileImageUrls: avatarUrls,
                isFollowed: nil
            ),
            illusts: [],
            novels: [],
            isMuted: nil
        )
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
