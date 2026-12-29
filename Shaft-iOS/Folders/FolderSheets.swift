import SwiftUI
import UIKit

// MARK: - 1. Folder Editor Sheet (Create / Edit Appearance with live 3D preview)

struct FolderEditorSheet: View {
    let initial: UserFolderEntity?
    var initialPreviews: [FolderItemPreview] = []
    var initialItemCount: Int = 0
    let onSubmit: @MainActor (
        _ name: String,
        _ description: String,
        _ colorHex: String,
        _ material: FolderMaterial,
        _ requestId: String
    ) async -> Result<UserFolderEntity, Error>

    @State private var name: String
    @State private var description: String
    @State private var selectedHex: String
    @State private var selectedMaterial: FolderMaterial
    @State private var previewOpen = false
    @State private var saving = false
    @State private var errorMessage: String?
    @State private var createRequestId = UUID().uuidString.lowercased()

    @Environment(\.dismiss) private var dismiss
    @Environment(\.colorScheme) private var colorScheme
    @Environment(OnboardingStore.self) private var l10n

    init(
        initial: UserFolderEntity? = nil,
        initialPreviews: [FolderItemPreview] = [],
        initialItemCount: Int? = nil,
        onSubmit: @escaping @MainActor (
            _ name: String,
            _ description: String,
            _ colorHex: String,
            _ material: FolderMaterial,
            _ requestId: String
        ) async -> Result<UserFolderEntity, Error>
    ) {
        self.initial = initial
        self.initialPreviews = initialPreviews
        self.initialItemCount = initialItemCount ?? initialPreviews.count
        self.onSubmit = onSubmit
        _name = State(initialValue: initial?.name ?? "")
        _description = State(initialValue: initial?.description ?? "")
        _selectedHex = State(initialValue: initial?.colorHex ?? "")
        _selectedMaterial = State(initialValue: initial?.folderMaterial ?? .solid)
    }

    private var copy: FolderCopy { FolderCopy(tag: l10n.activeTag) }

    var body: some View {
        let isDark = colorScheme == .dark
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                // Header
                Text(copy(initial == nil ? "folders_editor_title_create" : "folders_editor_title_edit"))
                    .font(.montserratExtraBold(20))
                    .foregroundStyle(Theme.v3Text1)
                    .padding(.top, 8)

                // Live 3D Skeuomorphic Preview Stage
                ZStack {
                    SkeuomorphicFolderView(
                        colorHex: selectedHex,
                        material: selectedMaterial,
                        tabBadgeText: initialItemCount > 0 ? "\(initialItemCount)" : "0",
                        previews: initialPreviews,
                        isOpen: previewOpen,
                        width: 168,
                        onOpenStateChanged: { previewOpen = $0 },
                        onOpenFolderBodyClick: { previewOpen = false }
                    )
                }
                .frame(maxWidth: .infinity)
                .padding(.vertical, 12)
                .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
                )
                .padding(.top, 14)

                // Name Input (max 40)
                TextField(copy("folders_editor_name_hint"), text: $name)
                    .font(.montserratMedium(15))
                    .foregroundStyle(Theme.v3Text1)
                    .padding(.horizontal, 16)
                    .frame(minHeight: 48)
                    .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
                    )
                    .onChange(of: name) { _, newValue in
                        if newValue.count > 40 { name = String(newValue.prefix(40)) }
                        if errorMessage != nil { errorMessage = nil }
                    }
                    .padding(.top, 16)

                // Description Input (max 120, multiline)
                TextField(copy("folders_editor_desc_hint"), text: $description, axis: .vertical)
                    .font(.montserratMedium(15))
                    .foregroundStyle(Theme.v3Text1)
                    .lineLimit(2...3)
                    .padding(.horizontal, 16)
                    .padding(.vertical, 12)
                    .frame(minHeight: 68, alignment: .topLeading)
                    .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    .overlay(
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
                    )
                    .onChange(of: description) { _, newValue in
                        if newValue.count > 120 { description = String(newValue.prefix(120)) }
                    }
                    .padding(.top, 10)

                // 9 Color Swatches (48pt touch target)
                Text(copy("folders_editor_color_label"))
                    .font(.montserratBold(12))
                    .foregroundStyle(Theme.v3TextAccent)
                    .padding(.top, 18)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 4) {
                        ForEach(FolderColorPresets.all) { preset in
                            let argb = FolderColorPresets.resolveARGB(hex: preset.hex, isDark: isDark)
                            let fillColor = FolderColorPalette.swiftColor(argb)
                            let selected = preset.hex.caseInsensitiveCompare(selectedHex) == .orderedSame
                            let luma = FolderColorPalette.relativeLuminance(argb)
                            Button {
                                UISelectionFeedbackGenerator().selectionChanged()
                                selectedHex = preset.hex
                            } label: {
                                ZStack {
                                    if selected {
                                        Circle()
                                            .strokeBorder(fillColor, lineWidth: 2.5)
                                            .frame(width: 40, height: 40)
                                    }
                                    Circle()
                                        .fill(fillColor)
                                        .overlay(Circle().strokeBorder(Theme.v3CardHairline, lineWidth: 0.75))
                                        .frame(width: 32, height: 32)
                                    if selected {
                                        Text(preset.hex.isEmpty ? "★" : "✓")
                                            .font(.montserratExtraBold(13))
                                            .foregroundStyle(luma > 0.5 ? Color(hex: 0x11131A) : .white)
                                    }
                                }
                                .frame(width: 48, height: 48)
                                .contentShape(Circle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel(preset.hex.isEmpty ? copy("folders_editor_color_theme") : preset.hex)
                        }
                    }
                    .padding(.horizontal, 20)
                }
                .padding(.horizontal, -20)
                .padding(.top, 8)

                // 3-Segment Connected Material Switcher (Solid / Glass / Matte)
                Text(copy("folders_editor_material_label"))
                    .font(.montserratBold(12))
                    .foregroundStyle(Theme.v3TextAccent)
                    .padding(.top, 16)

                let materialDefs: [(FolderMaterial, String)] = [
                    (.solid, copy("folders_material_solid")),
                    (.glass, copy("folders_material_glass")),
                    (.matte, copy("folders_material_matte")),
                ]
                HStack(spacing: 3) {
                    ForEach(Array(materialDefs.enumerated()), id: \.element.0) { idx, pair in
                        let selected = pair.0 == selectedMaterial
                        let startR: CGFloat = idx == 0 ? 18 : 6
                        let endR: CGFloat = idx == materialDefs.count - 1 ? 18 : 6
                        let radii = RectangleCornerRadii(
                            topLeading: startR,
                            bottomLeading: startR,
                            bottomTrailing: endR,
                            topTrailing: endR
                        )
                        Button {
                            UISelectionFeedbackGenerator().selectionChanged()
                            selectedMaterial = pair.0
                        } label: {
                            Text(pair.1)
                                .font(.montserratSemiBold(13))
                                .foregroundStyle(selected ? .white : Theme.v3Text2)
                                .frame(maxWidth: .infinity, minHeight: 48)
                                .background(
                                    UnevenRoundedRectangle(cornerRadii: radii, style: .continuous)
                                        .fill(selected ? Theme.brand : Theme.v3CardFill)
                                )
                                .overlay(
                                    UnevenRoundedRectangle(cornerRadii: radii, style: .continuous)
                                        .strokeBorder(selected ? Theme.brand : Theme.v3CardHairline, lineWidth: 0.75)
                                )
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.top, 8)

                if let errorMessage {
                    Text(errorMessage)
                        .font(.footnote)
                        .foregroundStyle(Theme.v3Danger)
                        .padding(.top, 12)
                }

                // Primary Submit Pill
                Button {
                    submit()
                } label: {
                    HStack(spacing: 8) {
                        if saving {
                            ProgressView()
                                .controlSize(.small)
                                .tint(.white)
                        }
                        Text(copy(initial == nil ? "folders_editor_create" : "folders_editor_save"))
                            .font(.montserratBold(15))
                    }
                    .foregroundStyle(.white)
                    .frame(maxWidth: .infinity, minHeight: 50)
                    .background(Theme.brand, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(saving)
                .opacity(saving ? 0.65 : 1)
                .padding(.top, 22)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.v3Bg.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    private func submit() {
        guard !saving else { return }
        let trimmed = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !trimmed.isEmpty else {
            UINotificationFeedbackGenerator().notificationOccurred(.error)
            errorMessage = copy("folders_editor_name_required")
            return
        }
        saving = true
        errorMessage = nil
        let desc = description.trimmingCharacters(in: .whitespacesAndNewlines)
        Task {
            let result = await onSubmit(trimmed, desc, selectedHex, selectedMaterial, createRequestId)
            saving = false
            switch result {
            case .success:
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            case .failure(let err):
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                errorMessage = err.localizedDescription.isEmpty ? copy("folders_err_action_failed") : err.localizedDescription
            }
        }
    }
}

// MARK: - 2. Single-Item Multi-Folder Picker Sheet

struct ItemFolderPickerSheet: View {
    let snapshot: FolderItemSnapshot
    var store: UserFolderStore = .shared
    var autoSync: Bool = true
    var onSaved: ((Set<Int64>) -> Void)? = nil

    @State private var selectedIds: Set<Int64> = []
    @State private var initialIds: Set<Int64> = []
    @State private var userTouched = false
    @State private var saving = false
    @State private var showCreateEditor = false
    @State private var errorMessage: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var l10n

    private var copy: FolderCopy { FolderCopy(tag: l10n.activeTag) }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(copy("folders_picker_title"))
                .font(.montserratExtraBold(20))
                .foregroundStyle(Theme.v3Text1)
            Text(copy("folders_picker_subtitle"))
                .font(.system(size: 13))
                .foregroundStyle(Theme.v3Text2)
                .padding(.top, 4)

            snapshotBanner
                .padding(.top, 12)

            ScrollView {
                if store.folders.isEmpty {
                    Text(copy("folders_picker_empty"))
                        .font(.system(size: 13))
                        .foregroundStyle(Theme.v3Text2)
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 28)
                } else {
                    VStack(spacing: 2) {
                        ForEach(Array(store.folders.enumerated()), id: \.element.id) { idx, summary in
                            folderRow(summary, index: idx, total: store.folders.count)
                        }
                    }
                }
            }
            .frame(maxHeight: 340)
            .padding(.top, 14)

            if let errorMessage {
                Text(errorMessage)
                    .font(.footnote)
                    .foregroundStyle(Theme.v3Danger)
                    .padding(.top, 8)
            }

            // Quick "Create Folder & Add"
            Button {
                showCreateEditor = true
            } label: {
                HStack(spacing: 8) {
                    Image("drawer-folder-add")
                        .renderingMode(.template)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 18, height: 18)
                    Text(copy("folders_picker_new_and_add"))
                        .font(.montserratSemiBold(14))
                }
                .foregroundStyle(Theme.v3TextAccent)
                .frame(maxWidth: .infinity, minHeight: 48)
                .background(Theme.brand.opacity(0.14), in: Capsule())
                .overlay(Capsule().strokeBorder(Theme.brand.opacity(0.28), lineWidth: 0.75))
            }
            .buttonStyle(.plain)
            .padding(.top, 12)

            // Confirm Pill
            Button {
                saveMemberships()
            } label: {
                HStack(spacing: 8) {
                    if saving {
                        ProgressView().controlSize(.small).tint(.white)
                    }
                    Text(confirmButtonLabel)
                        .font(.montserratBold(15))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Theme.brand, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(saving)
            .opacity(saving ? 0.65 : 1)
            .padding(.top, 10)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .background(Theme.v3Bg.ignoresSafeArea())
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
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
                    userTouched = true
                    selectedIds.insert(created.id)
                }
                return result
            }
        }
        .task {
            let localIds = store.folderIds(for: snapshot.itemKey)
            initialIds = localIds
            if !userTouched { selectedIds = localIds }
            guard autoSync else { return }
            _ = await store.refresh(force: false)
            let syncedIds = store.folderIds(for: snapshot.itemKey)
            initialIds = syncedIds
            if !userTouched { selectedIds = syncedIds }
        }
    }

    private var confirmButtonLabel: String {
        if selectedIds.isEmpty && !initialIds.isEmpty {
            return copy("folders_picker_confirm_clear")
        }
        return copy.format("folders_picker_confirm", String(selectedIds.count))
    }

    private var snapshotBanner: some View {
        let displayTitle = (snapshot.itemType == .bookmarkTag && !snapshot.title.hasPrefix("#"))
            ? "#\(snapshot.title)"
            : (snapshot.title.isEmpty ? snapshot.targetId : snapshot.title)
        let typeLabel: String = switch snapshot.itemType {
        case .artist: copy("folders_item_type_artist")
        case .artlist: copy("folders_item_type_artlist")
        case .bookmarkTag: copy("folders_item_type_bookmark_tag")
        }
        let sub = [typeLabel, snapshot.subtitle].filter { !$0.isEmpty }.joined(separator: " · ")

        return HStack(spacing: 12) {
            FolderSnapshotThumbView(snapshot: snapshot, size: 42)
            VStack(alignment: .leading, spacing: 2) {
                Text(displayTitle)
                    .font(.montserratBold(15))
                    .foregroundStyle(Theme.v3Text1)
                    .lineLimit(1)
                Text(sub)
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.v3Text2)
                    .lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
        )
    }

    private func folderRow(_ summary: UserFolderSummary, index: Int, total: Int) -> some View {
        let checked = selectedIds.contains(summary.id)
        let topR: CGFloat = index == 0 ? 20 : 5
        let botR: CGFloat = index == total - 1 ? 20 : 5
        let radii = RectangleCornerRadii(topLeading: topR, bottomLeading: botR, bottomTrailing: botR, topTrailing: topR)

        return Button {
            userTouched = true
            if selectedIds.contains(summary.id) {
                selectedIds.remove(summary.id)
            } else {
                selectedIds.insert(summary.id)
            }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(spacing: 12) {
                MiniSkeuomorphicFolderIcon(
                    colorHex: summary.colorHex,
                    material: summary.material,
                    hasItems: summary.itemCount > 0
                )
                .frame(width: 38, height: 38)

                VStack(alignment: .leading, spacing: 2) {
                    Text(summary.name)
                        .font(.montserratBold(15))
                        .foregroundStyle(Theme.v3Text1)
                        .lineLimit(1)
                    Text(copy.formatCompositionShort(summary))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.v3Text2)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                FolderCheckBadge(checked: checked)
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 60)
            .background(UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).fill(Theme.v3CardFill))
            .overlay(
                UnevenRoundedRectangle(cornerRadii: radii, style: .continuous)
                    .strokeBorder(Theme.v3CardHairline, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func saveMemberships() {
        guard !saving else { return }
        saving = true
        errorMessage = nil
        Task {
            let result = await store.setItemFolders(snapshot: snapshot, targetFolderIds: Array(selectedIds))
            saving = false
            switch result {
            case .success(let saved):
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                onSaved?(saved)
                dismiss()
            case .failure(let err):
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                errorMessage = err.localizedDescription.isEmpty ? copy("folders_err_action_failed") : err.localizedDescription
            }
        }
    }
}

// MARK: - 3. Unified 3-in-1 Batch "Add Content" Multi-Select Sheet

struct FolderAddContentSheet: View {
    let folderId: Int64
    let folderName: String
    let initialItemKeys: Set<String>
    var store: UserFolderStore = .shared
    let onCommit: @MainActor (_ add: [FolderItemSnapshot], _ removeKeys: [String]) async -> Result<UserFolderSummary, Error>

    @State private var activeTab: FolderItemType = .artist
    @State private var searchText = ""
    @State private var loadedByType: [FolderItemType: [FolderPickerCandidate]] = [:]
    @State private var failedByType: [FolderItemType: String] = [:]
    @State private var loadingTabs: Set<FolderItemType> = []
    @State private var selectedSnapshots: [String: FolderItemSnapshot] = [:]
    @State private var baselineKeys: Set<String>
    @State private var checkedKeys: Set<String>
    @State private var userTouched = false
    @State private var saving = false
    @State private var saveError: String?

    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var l10n

    init(
        folderId: Int64,
        folderName: String,
        initialItemKeys: Set<String>,
        store: UserFolderStore = .shared,
        onCommit: @escaping @MainActor (_ add: [FolderItemSnapshot], _ removeKeys: [String]) async -> Result<UserFolderSummary, Error>
    ) {
        self.folderId = folderId
        self.folderName = folderName
        self.initialItemKeys = initialItemKeys
        self.store = store
        self.onCommit = onCommit
        _baselineKeys = State(initialValue: initialItemKeys)
        _checkedKeys = State(initialValue: initialItemKeys)
    }

    private var copy: FolderCopy { FolderCopy(tag: l10n.activeTag) }

    private var filteredCandidates: [FolderPickerCandidate] {
        let raw = loadedByType[activeTab] ?? []
        let q = searchText.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        return q.isEmpty ? raw : raw.filter { $0.searchText.contains(q) }
    }

    private var addCount: Int {
        checkedKeys.filter { !baselineKeys.contains($0) }.count
    }

    private var removeCount: Int {
        baselineKeys.filter { !checkedKeys.contains($0) }.count
    }

    private var hasChanges: Bool { addCount > 0 || removeCount > 0 }

    private var saveButtonText: String {
        guard hasChanges else { return copy("folders_add_no_changes") }
        var diffParts: [String] = []
        if addCount > 0 { diffParts.append("+\(addCount)") }
        if removeCount > 0 { diffParts.append("-\(removeCount)") }
        return "\(copy("folders_add_save_changes")) (\(diffParts.joined(separator: " / ")))"
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            Text(copy.format("folders_add_sheet_title", folderName))
                .font(.montserratExtraBold(19))
                .foregroundStyle(Theme.v3Text1)
                .lineLimit(2)

            // 3 Connected Tabs: Artists / Artlists / Bookmark Tags
            let tabDefs: [(FolderItemType, String)] = [
                (.artist, copy("folders_add_tab_artists")),
                (.artlist, copy("folders_add_tab_artlists")),
                (.bookmarkTag, copy("folders_add_tab_bookmark_tags")),
            ]
            HStack(spacing: 3) {
                ForEach(Array(tabDefs.enumerated()), id: \.element.0) { idx, pair in
                    let selected = pair.0 == activeTab
                    let sR: CGFloat = idx == 0 ? 18 : 6
                    let eR: CGFloat = idx == tabDefs.count - 1 ? 18 : 6
                    let radii = RectangleCornerRadii(topLeading: sR, bottomLeading: sR, bottomTrailing: eR, topTrailing: eR)
                    Button {
                        guard activeTab != pair.0 else { return }
                        UISelectionFeedbackGenerator().selectionChanged()
                        activeTab = pair.0
                        Task { await ensureTabLoaded(pair.0) }
                    } label: {
                        Text(pair.1)
                            .font(.montserratSemiBold(13))
                            .foregroundStyle(selected ? .white : Theme.v3Text2)
                            .lineLimit(1)
                            .minimumScaleFactor(0.85)
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).fill(selected ? Theme.brand : Theme.v3CardFill))
                            .overlay(
                                UnevenRoundedRectangle(cornerRadii: radii, style: .continuous)
                                    .strokeBorder(selected ? Theme.brand : Theme.v3CardHairline, lineWidth: 0.75)
                            )
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.top, 12)

            // Search Field
            HStack(spacing: 8) {
                Image(systemName: "magnifyingglass")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.v3Text3)
                TextField(copy("folders_add_search_hint"), text: $searchText)
                    .font(.montserratMedium(14))
                    .foregroundStyle(Theme.v3Text1)
                    .autocorrectionDisabled()
                if !searchText.isEmpty {
                    Button { searchText = "" } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(Theme.v3Text3)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 46)
            .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
            )
            .padding(.top, 10)

            // Candidate List Area
            ZStack {
                let candidates = filteredCandidates
                let isLoading = loadingTabs.contains(activeTab)
                let errorMsg = failedByType[activeTab]
                let rawEmpty = (loadedByType[activeTab] ?? []).isEmpty

                if isLoading && rawEmpty {
                    ProgressView()
                } else if candidates.isEmpty {
                    VStack(spacing: 12) {
                        Text(emptyMessage(errorMsg: errorMsg, rawEmpty: rawEmpty))
                            .font(.system(size: 13))
                            .foregroundStyle(Theme.v3Text2)
                            .multilineTextAlignment(.center)
                            .padding(.horizontal, 16)
                        if errorMsg != nil && rawEmpty {
                            Button {
                                Task { await ensureTabLoaded(activeTab, forceRetry: true) }
                            } label: {
                                Text(l10n.t(.actionRetry))
                                    .font(.montserratSemiBold(13))
                                    .foregroundStyle(Theme.v3TextAccent)
                                    .padding(.horizontal, 18)
                                    .frame(minHeight: 40)
                                    .background(Theme.brand.opacity(0.14), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                } else {
                    ScrollView {
                        LazyVStack(spacing: 6) {
                            ForEach(candidates) { candidate in
                                candidateRow(candidate)
                            }
                        }
                        .padding(.vertical, 2)
                    }
                }
            }
            .frame(maxWidth: .infinity, minHeight: 260, maxHeight: .infinity)
            .padding(.top, 10)

            if let saveError {
                Text(saveError)
                    .font(.footnote)
                    .foregroundStyle(Theme.v3Danger)
                    .padding(.top, 6)
            }

            // Save Changes Button
            Button {
                commitChanges()
            } label: {
                HStack(spacing: 8) {
                    if saving {
                        ProgressView().controlSize(.small).tint(.white)
                    }
                    Text(saveButtonText)
                        .font(.montserratBold(15))
                }
                .foregroundStyle(.white)
                .frame(maxWidth: .infinity, minHeight: 50)
                .background(Theme.brand, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(!hasChanges || saving)
            .opacity(!hasChanges ? 0.45 : (saving ? 0.65 : 1))
            .padding(.top, 12)
        }
        .padding(.horizontal, 18)
        .padding(.top, 16)
        .padding(.bottom, 18)
        .background(Theme.v3Bg.ignoresSafeArea())
        .presentationDetents([.fraction(0.86), .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
        .task {
            await ensureTabLoaded(.artist)
            _ = await store.syncFolderDetail(folderId: folderId)
            let freshKeys = Set(store.items(in: folderId).map(\.itemKey))
            if !userTouched && freshKeys != baselineKeys {
                baselineKeys = freshKeys
                checkedKeys = freshKeys
            }
        }
    }

    private func candidateRow(_ candidate: FolderPickerCandidate) -> some View {
        let snap = candidate.snapshot
        let checked = checkedKeys.contains(snap.itemKey)
        let title = (snap.itemType == .bookmarkTag && !snap.title.hasPrefix("#"))
            ? "#\(snap.title)"
            : (snap.title.isEmpty ? snap.targetId : snap.title)

        return Button {
            userTouched = true
            if checkedKeys.contains(snap.itemKey) {
                checkedKeys.remove(snap.itemKey)
            } else {
                checkedKeys.insert(snap.itemKey)
                selectedSnapshots[snap.itemKey] = snap
            }
            UISelectionFeedbackGenerator().selectionChanged()
        } label: {
            HStack(spacing: 12) {
                FolderSnapshotThumbView(snapshot: snap, size: 42)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(.montserratBold(14))
                        .foregroundStyle(Theme.v3Text1)
                        .lineLimit(1)
                    if !candidate.secondaryLabel.isEmpty {
                        Text(candidate.secondaryLabel)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.v3Text2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 4)
                if !candidate.badgeText.isEmpty {
                    Text(candidate.badgeText)
                        .font(.montserratSemiBold(11))
                        .foregroundStyle(Theme.v3TagText)
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(Theme.brand.opacity(0.14), in: Capsule())
                }
                FolderCheckBadge(checked: checked)
            }
            .padding(.horizontal, 12)
            .padding(.vertical, 8)
            .frame(minHeight: 60)
            .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private func emptyMessage(errorMsg: String?, rawEmpty: Bool) -> String {
        if let errorMsg, rawEmpty { return errorMsg }
        if !searchText.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty && !rawEmpty {
            return copy("folders_detail_empty_filtered")
        }
        switch activeTab {
        case .artist: return copy("folders_add_empty_artists")
        case .artlist: return copy("folders_add_empty_artlists")
        case .bookmarkTag: return copy("folders_add_empty_tags")
        }
    }

    private func ensureTabLoaded(_ tab: FolderItemType, forceRetry: Bool = false) async {
        if !forceRetry && (loadedByType[tab] != nil || loadingTabs.contains(tab)) { return }
        if loadingTabs.contains(tab) { return }
        failedByType.removeValue(forKey: tab)
        loadingTabs.insert(tab)

        let result: Result<[FolderPickerCandidate], Error>
        switch tab {
        case .artist:
            result = await store.repository.loadFollowedArtistCandidates(ownerUid: store.ownerUid)
        case .artlist:
            result = await store.repository.loadArtlistCandidates(ownerUid: store.ownerUid, copy: copy)
        case .bookmarkTag:
            result = await store.repository.loadBookmarkTagCandidates(ownerUid: store.ownerUid, copy: copy)
        }

        loadingTabs.remove(tab)
        switch result {
        case .success(let items):
            for item in items where selectedSnapshots[item.snapshot.itemKey] == nil {
                selectedSnapshots[item.snapshot.itemKey] = item.snapshot
            }
            loadedByType[tab] = items
            failedByType.removeValue(forKey: tab)
        case .failure(let err):
            failedByType[tab] = err.localizedDescription.isEmpty ? copy("folders_err_action_failed") : err.localizedDescription
        }
    }

    private func commitChanges() {
        guard !saving else { return }
        let toAdd = checkedKeys.filter { !baselineKeys.contains($0) }.compactMap { selectedSnapshots[$0] }
        let toRemove = Array(baselineKeys.filter { !checkedKeys.contains($0) })
        guard !toAdd.isEmpty || !toRemove.isEmpty else { return }
        saving = true
        saveError = nil
        Task {
            let result = await onCommit(toAdd, toRemove)
            saving = false
            switch result {
            case .success:
                UINotificationFeedbackGenerator().notificationOccurred(.success)
                dismiss()
            case .failure(let err):
                UINotificationFeedbackGenerator().notificationOccurred(.error)
                saveError = err.localizedDescription.isEmpty ? copy("folders_err_action_failed") : err.localizedDescription
            }
        }
    }
}

// MARK: - 4. Following Library Folder Filter Sheet

struct FollowingFolderFilterSheet: View {
    let folders: [UserFolderSummary]
    let unfiledCount: Int
    let currentFilter: FollowingFolderFilter?
    let onSelect: (FollowingFolderFilter?) -> Void
    let onManageFolders: () -> Void

    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var l10n

    private var copy: FolderCopy { FolderCopy(tag: l10n.activeTag) }

    var body: some View {
        let totalRows = 2 + folders.count
        VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(copy("folders_title"))
                    .font(.montserratExtraBold(20))
                    .foregroundStyle(Theme.v3Text1)
                Spacer()
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    dismiss()
                    onManageFolders()
                } label: {
                    Text(copy("folders_manage_with_arrow"))
                        .font(.montserratSemiBold(13))
                        .foregroundStyle(Theme.v3TextAccent)
                        .padding(.vertical, 8)
                }
                .buttonStyle(.plain)
            }

            ScrollView {
                VStack(spacing: 2) {
                    filterRow(
                        index: 0,
                        total: totalRows,
                        title: copy("folders_following_filter_all"),
                        subtitle: "",
                        selected: currentFilter == nil,
                        colorHex: nil,
                        material: .solid
                    ) {
                        dismiss()
                        onSelect(nil)
                    }

                    filterRow(
                        index: 1,
                        total: totalRows,
                        title: copy("folders_following_filter_unfiled"),
                        subtitle: copy.format("folders_item_count_short", String(unfiledCount)),
                        selected: currentFilter == .unfiled,
                        colorHex: nil,
                        material: .solid
                    ) {
                        dismiss()
                        onSelect(.unfiled)
                    }

                    ForEach(Array(folders.enumerated()), id: \.element.id) { idx, summary in
                        filterRow(
                            index: 2 + idx,
                            total: totalRows,
                            title: summary.name,
                            subtitle: copy.format("folders_detail_artists", String(summary.artistCount)),
                            selected: currentFilter == .inFolder(summary.id),
                            colorHex: summary.colorHex,
                            material: summary.material
                        ) {
                            dismiss()
                            onSelect(.inFolder(summary.id))
                        }
                    }
                }
            }
            .padding(.top, 12)
        }
        .padding(.horizontal, 20)
        .padding(.top, 16)
        .padding(.bottom, 20)
        .background(Theme.v3Bg.ignoresSafeArea())
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(28)
    }

    private func filterRow(
        index: Int,
        total: Int,
        title: String,
        subtitle: String,
        selected: Bool,
        colorHex: String?,
        material: FolderMaterial,
        onTap: @escaping () -> Void
    ) -> some View {
        let topR: CGFloat = index == 0 ? 20 : 5
        let botR: CGFloat = index == total - 1 ? 20 : 5
        let radii = RectangleCornerRadii(topLeading: topR, bottomLeading: botR, bottomTrailing: botR, topTrailing: topR)

        return Button {
            UISelectionFeedbackGenerator().selectionChanged()
            onTap()
        } label: {
            HStack(spacing: 12) {
                if let colorHex {
                    MiniSkeuomorphicFolderIcon(colorHex: colorHex, material: material, hasItems: true)
                        .frame(width: 34, height: 34)
                }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title)
                        .font(selected ? .montserratBold(15) : .montserratSemiBold(15))
                        .foregroundStyle(selected ? Theme.v3TextAccent : Theme.v3Text1)
                        .lineLimit(1)
                    if !subtitle.isEmpty {
                        Text(subtitle)
                            .font(.system(size: 12))
                            .foregroundStyle(Theme.v3Text2)
                            .lineLimit(1)
                    }
                }
                Spacer(minLength: 0)
                if selected {
                    FolderCheckBadge(checked: true)
                }
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 10)
            .frame(minHeight: 56)
            .background(UnevenRoundedRectangle(cornerRadii: radii, style: .continuous).fill(Theme.v3CardFill))
            .overlay(
                UnevenRoundedRectangle(cornerRadii: radii, style: .continuous)
                    .strokeBorder(Theme.v3CardHairline, lineWidth: 0.5)
            )
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 5. Shared Subviews (Thumbnail, Check Badge, Folder Badges Strip, Following Shelf)

struct FolderSnapshotThumbView: View {
    let snapshot: FolderItemSnapshot
    var size: CGFloat = 42

    var body: some View {
        let isArtist = snapshot.itemType == .artist
        let radius: CGFloat = isArtist ? size * 0.5 : 12
        let urlStr = snapshot.avatarUrl.isEmpty ? snapshot.previewImageUrl : snapshot.avatarUrl

        ZStack {
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .fill(Theme.brand.opacity(0.15))
            if let url = URL(string: urlStr), !urlStr.isEmpty {
                PixivAsyncImage(url: url, showsProgress: false)
            } else {
                Text(fallbackGlyph)
                    .font(.montserratExtraBold(16))
                    .foregroundStyle(Theme.v3TextAccent)
            }
        }
        .frame(width: size, height: size)
        .clipShape(RoundedRectangle(cornerRadius: radius, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: radius, style: .continuous)
                .strokeBorder(Theme.brand.opacity(0.28), lineWidth: 0.75)
        )
    }

    private var fallbackGlyph: String {
        switch snapshot.itemType {
        case .bookmarkTag: return "#"
        case .artlist: return "✦"
        case .artist: return snapshot.title.first.map(String.init) ?? "@"
        }
    }
}

struct FolderCheckBadge: View {
    let checked: Bool

    var body: some View {
        ZStack {
            if checked {
                Circle()
                    .fill(Theme.brand)
                Text("✓")
                    .font(.montserratExtraBold(12))
                    .foregroundStyle(.white)
            } else {
                Circle()
                    .strokeBorder(Theme.brand.opacity(0.32), lineWidth: 1.5)
            }
        }
        .frame(width: 24, height: 24)
    }
}

/// 关注库画师卡/画单卡上的轻量文件夹彩色徽章条（最多展示 3 枚 + `+N`）。
struct FolderBadgesStripView: View {
    let badges: [FolderBadge]
    var onBadgeTap: ((FolderBadge) -> Void)? = nil

    @Environment(\.colorScheme) private var colorScheme

    var body: some View {
        if !badges.isEmpty {
            let isDark = colorScheme == .dark
            HStack(spacing: 6) {
                ForEach(Array(badges.prefix(3))) { badge in
                    let argb = FolderColorPresets.resolveARGB(hex: badge.colorHex, isDark: isDark)
                    let tint = FolderColorPalette.swiftColor(argb)
                    Button {
                        onBadgeTap?(badge)
                    } label: {
                        HStack(spacing: 4) {
                            Circle()
                                .fill(tint)
                                .frame(width: 6, height: 6)
                            Text(badge.name)
                                .font(.montserratSemiBold(11))
                                .foregroundStyle(Theme.v3Text2)
                                .lineLimit(1)
                        }
                        .padding(.horizontal, 8)
                        .padding(.vertical, 3)
                        .background(tint.opacity(isDark ? 0.16 : 0.11), in: Capsule())
                        .overlay(Capsule().strokeBorder(tint.opacity(0.28), lineWidth: 0.5))
                    }
                    .buttonStyle(.plain)
                }
                if badges.count > 3 {
                    Text("+\(badges.count - 3)")
                        .font(.montserratBold(10.5))
                        .foregroundStyle(Theme.v3Text3)
                        .padding(.horizontal, 6)
                        .padding(.vertical, 3)
                        .background(Theme.v3Surface2, in: Capsule())
                }
            }
        }
    }
}

/// 关注库顶部横滑拟物 3D 文件夹架（1:1 移植自 Android `item_following_folder_shelf.xml` + `FollowingFolderShelfAdapter`）。
struct FollowingFolderShelfView: View {
    let folders: [UserFolderSummary]
    let onManageAll: () -> Void
    let onOpenDetail: (UserFolderSummary) -> Void
    let onPreviewClick: (FolderItemPreview) -> Void
    let onCreateFirst: () -> Void

    @State private var openFolderId: Int64? = nil
    @Environment(OnboardingStore.self) private var l10n

    private var copy: FolderCopy { FolderCopy(tag: l10n.activeTag) }

    var body: some View {
        if folders.isEmpty {
            inviteCard
        } else {
            populatedShelf
        }
    }

    private var populatedShelf: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text(copy("folders_following_shelf_title"))
                    .font(.montserratBold(14))
                    .foregroundStyle(Theme.v3Text1)
                Spacer()
                Button {
                    UISelectionFeedbackGenerator().selectionChanged()
                    onManageAll()
                } label: {
                    Text(copy("folders_manage_with_arrow"))
                        .font(.montserratSemiBold(12))
                        .foregroundStyle(Theme.v3TextAccent)
                        .frame(minHeight: 34)
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 16)

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 10) {
                    ForEach(Array(folders.prefix(12))) { summary in
                        let isOpen = openFolderId == summary.id
                        VStack(spacing: 4) {
                            SkeuomorphicFolderView(
                                colorHex: summary.colorHex,
                                material: summary.material,
                                tabBadgeText: "\(summary.itemCount)",
                                previews: summary.previewCards,
                                isOpen: isOpen,
                                width: 106,
                                onOpenStateChanged: { nowOpen in
                                    openFolderId = nowOpen ? summary.id : nil
                                },
                                onPreviewCardClick: { onPreviewClick($0) },
                                onOpenFolderBodyClick: { onOpenDetail(summary) },
                                onLongPress: { onOpenDetail(summary) }
                            )
                            Text(summary.name)
                                .font(.montserratBold(12))
                                .foregroundStyle(Theme.v3Text1)
                                .lineLimit(1)
                                .frame(width: 102)
                                .onTapGesture { onOpenDetail(summary) }
                        }
                        .padding(.horizontal, 8)
                        .padding(.top, 6)
                        .padding(.bottom, 10)
                        .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                        .overlay(
                            RoundedRectangle(cornerRadius: 18, style: .continuous)
                                .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
                        )
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 4)
            }
        }
        .padding(.top, 10)
    }

    private var inviteCard: some View {
        Button {
            UISelectionFeedbackGenerator().selectionChanged()
            onCreateFirst()
        } label: {
            HStack(spacing: 12) {
                MiniSkeuomorphicFolderIcon(colorHex: "#5227FF", material: .solid, hasItems: true)
                    .frame(width: 38, height: 38)
                VStack(alignment: .leading, spacing: 2) {
                    Text(copy("folders_following_shelf_invite_title"))
                        .font(.montserratBold(14))
                        .foregroundStyle(Theme.v3Text1)
                        .lineLimit(1)
                    Text(copy("folders_following_shelf_invite_desc"))
                        .font(.system(size: 12))
                        .foregroundStyle(Theme.v3Text2)
                        .lineLimit(1)
                }
                Spacer(minLength: 4)
                Text(copy("folders_following_shelf_invite_cta"))
                    .font(.montserratSemiBold(12))
                    .foregroundStyle(Theme.v3TextAccent)
                    .padding(.horizontal, 12)
                    .frame(height: 34)
                    .background(Theme.brand.opacity(0.14), in: Capsule())
                    .overlay(Capsule().strokeBorder(Theme.brand.opacity(0.28), lineWidth: 0.5))
            }
            .padding(.horizontal, 14)
            .padding(.vertical, 12)
            .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 20, style: .continuous))
            .overlay(
                RoundedRectangle(cornerRadius: 20, style: .continuous)
                    .strokeBorder(Theme.v3CardHairline, lineWidth: 0.75)
            )
            .padding(.horizontal, 16)
            .padding(.top, 10)
        }
        .buttonStyle(.plain)
    }
}
