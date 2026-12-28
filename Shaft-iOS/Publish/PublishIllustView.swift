import PhotosUI
import SwiftUI

// MARK: - Pixiv V3 Illustration / Manga Publish Workbench (1:1 PublishIllustFragment.kt)

struct PublishIllustView: View {
    let uid: Int64
    @State private var vm: PublishIllustViewModel
    @State private var pickerItems: [PhotosPickerItem] = []
    @State private var pickerPresented = false
    @State private var infoTopic: PublishInfoTopic?
    @State private var lightboxIndex: LightboxTarget?
    @State private var showPreview = false
    @State private var advancedExpanded = false
    @State private var showClearConfirm = false
    @State private var showExitConfirm = false
    @State private var showUploadingGuard = false

    @FocusState private var focusedField: FocusField?
    @Environment(OnboardingStore.self) private var l10n
    @Environment(AuthViewModel.self) private var auth
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dismiss) private var dismiss
    @Environment(\.pushRoute) private var push
    @Environment(\.dynamicTypeSize) private var typeSize

    private enum FocusField: Hashable { case title, caption, tag }
    private struct LightboxTarget: Identifiable { let id = UUID(); let index: Int }

    private var copy: PublishCopy { .init(tag: l10n.activeTag) }

    init(uid: Int64, viewModel: PublishIllustViewModel? = nil) {
        self.uid = uid
        _vm = State(initialValue: viewModel ?? PublishIllustViewModel(uid: uid))
    }

    var body: some View {
        ZStack {
            if vm.stage.isOverlayVisible {
                PublishStatusOverlayView(
                    vm: vm,
                    onViewPublished: { illustId in
                        push(.illustDetail(illustId))
                    },
                    onAnother: { vm.startAnotherSubmission() },
                    onDone: { dismiss() }
                )
                .transition(.opacity)
            } else {
                workbenchBody
            }
        }
        .background(Theme.v3Bg.ignoresSafeArea())
        .navigationTitle(copy("publish_illust_title"))
        .navigationBarTitleDisplayMode(.inline)
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { handleBackAttempt() } label: {
                    Image(systemName: "chevron.backward")
                        .font(.system(size: 16, weight: .semibold))
                }
                .accessibilityLabel(l10n.t(.actionCancel))
            }
            if vm.draft.hasMeaningfulContent, !vm.isInputLocked {
                ToolbarItem(placement: .topBarTrailing) {
                    Button(copy("publish_toolbar_clear")) { showClearConfirm = true }
                        .foregroundStyle(Theme.v3Danger)
                }
            }
        }
        .photosPicker(
            isPresented: $pickerPresented,
            selection: $pickerItems,
            maxSelectionCount: max(1, PublishLimits.maxImages - vm.draft.media.count),
            matching: .images,
            preferredItemEncoding: .current
        )
        .onChange(of: pickerItems) { _, newItems in
            guard !newItems.isEmpty else { return }
            let batch = newItems
            pickerItems = []
            Task { await vm.importPickedItems(batch, copy: copy) }
        }
        .sheet(item: $infoTopic) { topic in
            PublishInfoSheet(topic: topic)
        }
        .fullScreenCover(item: $lightboxIndex) { target in
            PublishMediaLightboxView(
                media: vm.draft.media,
                initialIndex: target.index,
                readOnly: vm.isInputLocked,
                onPromoteCover: { idx in vm.setAsCover(index: idx) },
                onRemove: { id in vm.removeMedia(id: id, copy: copy) }
            )
        }
        .fullScreenCover(isPresented: $showPreview) {
            PublishArtworkPreviewView(
                draft: vm.draft,
                user: auth.token?.user,
                isReadyToPublish: vm.isReadyToPublish,
                onBackToEdit: { showPreview = false },
                onConfirmPublish: {
                    showPreview = false
                    vm.submitPublish(copy: copy)
                }
            )
        }
        .alert(copy("publish_back_uploading_title"), isPresented: $showUploadingGuard) {
            Button(copy("publish_sheet_understood"), role: .cancel) {}
        } message: {
            Text(copy("publish_back_uploading_message"))
        }
        .confirmationDialog(copy("publish_clear_confirm_title"), isPresented: $showClearConfirm, titleVisibility: .visible) {
            Button(copy("publish_toolbar_clear"), role: .destructive) { vm.clearCurrentDraft(copy: copy) }
            Button(l10n.t(.actionCancel), role: .cancel) {}
        } message: {
            Text(copy("publish_clear_confirm_message"))
        }
        .confirmationDialog(copy("publish_exit_dialog_title"), isPresented: $showExitConfirm, titleVisibility: .visible) {
            Button(copy("publish_exit_save_draft")) {
                vm.saveDraftForExit(copy: copy)
                dismiss()
            }
            Button(copy("publish_exit_discard"), role: .destructive) {
                vm.discardDraftAndClear()
                dismiss()
            }
            Button(copy("publish_exit_keep_editing"), role: .cancel) {}
        } message: {
            Text(copy("publish_exit_dialog_message"))
        }
        .overlay(alignment: .top) {
            if let message = vm.toastMessage {
                HStack(spacing: 12) {
                    Text(message)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .lineLimit(2)
                    if vm.undoRemoved != nil {
                        Button(copy("publish_undo")) { vm.undoLastMediaRemoval() }
                            .font(.system(size: 13, weight: .bold))
                            .foregroundStyle(Color(hex: 0xA78BFA))
                    }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 10)
                .background(Color(hex: 0x101018, alpha: 0.90), in: Capsule())
                .padding(.horizontal, 20)
                .padding(.top, 8)
                .transition(.move(edge: .top).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.2), value: vm.toastMessage)
        .task { await vm.loadInitialRecommendations() }
    }

    // MARK: - Main Scrollable Workbench (Zones 0..5)

    private var workbenchBody: some View {
        ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    if vm.hasRestorableDraft, !vm.draft.hasMeaningfulContent {
                        draftBanner
                            .padding(.bottom, 14)
                    }

                    zone1Artwork
                        .id("publish-zone-artwork")

                    zone2InfoAndTags
                        .padding(.top, 26)

                    zone3Classification
                        .padding(.top, 26)

                    zone4VisibilityAndAdvanced
                        .padding(.top, 26)

                    zone5Guidelines
                        .id("publish-zone-guidelines")
                        .padding(.top, 18)
                }
                .frame(maxWidth: 720, alignment: .leading)
                .padding(.horizontal, 16)
                .padding(.top, 14)
                .padding(.bottom, 28)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .safeAreaInset(edge: .bottom, spacing: 0) {
                bottomDock
            }
            .onChange(of: vm.scrollRequest) { _, req in
                guard let issue = req?.issue else { return }
                withAnimation(.easeInOut(duration: 0.25)) {
                    proxy.scrollTo(issue.scrollAnchor, anchor: .top)
                }
                switch issue {
                case .noImages:
                    pickerPresented = true
                case .titleEmpty, .titleTooLong:
                    focusedField = .title
                case .captionTooLong:
                    focusedField = .caption
                case .noTags, .tooManyTags:
                    focusedField = .tag
                default:
                    break
                }
            }
        }
    }

    // MARK: Zone 0 — Restorable Draft Banner

    private var draftBanner: some View {
        HStack(spacing: 8) {
            Text(copy("publish_draft_banner_title"))
                .font(.system(size: 13.5, weight: .semibold))
                .foregroundStyle(Theme.v3Text1)
                .lineSpacing(3)
                .frame(maxWidth: .infinity, alignment: .leading)

            Button { vm.restoreSavedDraft(copy: copy) } label: {
                Text(copy("publish_draft_banner_restore"))
                    .font(.system(size: 12.5, weight: .semibold))
                    .foregroundStyle(ArtlistPalette.accent)
                    .padding(.horizontal, 14)
                    .frame(minHeight: 38)
                    .background(ArtlistPalette.primary.opacity(0.16), in: Capsule())
                    .overlay { Capsule().strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5) }
            }
            .buttonStyle(PressScaleStyle())

            Button { vm.dismissDraftBanner() } label: {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(Theme.v3Text2)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("publish_draft_banner_dismiss"))
        }
        .padding(.leading, 14)
        .padding(.trailing, 10)
        .padding(.vertical, 12)
        .background(ArtlistPalette.primary.opacity(0.10), in: .rect(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5)
        }
    }

    // MARK: Zone 1 — Artwork Stage

    private var zone1Artwork: some View {
        let hasInvalid = vm.draft.media.contains(where: { !$0.isValid })
        let badge: (String, Color) = if vm.draft.media.isEmpty {
            (copy("publish_badge_required"), ArtlistPalette.primary)
        } else if hasInvalid || vm.draft.totalSizeBytes > PublishLimits.maxTotalBytes {
            (copy("publish_badge_need_fix"), Theme.v3Danger)
        } else {
            (copy("publish_badge_images_ready", String(vm.draft.media.count)), Theme.v3Green)
        }

        return VStack(alignment: .leading, spacing: 12) {
            PublishSectionHeader(title: copy("publish_section_artwork"), badgeText: badge.0, badgeTint: badge.1)
            PublishArtworkStageView(
                vm: vm,
                pickerItems: $pickerItems,
                pickerPresented: $pickerPresented,
                onOpenLightbox: { idx in lightboxIndex = LightboxTarget(index: idx) }
            )
        }
    }

    // MARK: Zone 2 — Info & Bilingual Tags

    private var zone2InfoAndTags: some View {
        let trimmedTitle = vm.draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        let infoReady = !trimmedTitle.isEmpty && trimmedTitle.count <= PublishLimits.maxTitleLength && !vm.draft.tags.isEmpty
        return VStack(alignment: .leading, spacing: 12) {
            PublishSectionHeader(
                title: copy("publish_section_info"),
                badgeText: copy(infoReady ? "publish_badge_done" : "publish_badge_required"),
                badgeTint: infoReady ? Theme.v3Green : ArtlistPalette.primary
            )

            VStack(alignment: .leading, spacing: 0) {
                // Title
                HStack {
                    Text(copy("publish_field_title"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.v3Text1)
                    Spacer()
                    Text("\(trimmedTitle.count) / \(PublishLimits.maxTitleLength)")
                        .font(.system(size: 12, weight: .semibold))
                        .monospacedDigit()
                        .foregroundStyle(trimmedTitle.count > PublishLimits.maxTitleLength ? Theme.v3Danger : Theme.v3Text2)
                }
                .id("publish-field-title")

                HStack(spacing: 6) {
                    TextField(
                        copy("publish_field_title_hint"),
                        text: Binding(get: { vm.draft.title }, set: { vm.updateTitle($0) })
                    )
                    .font(.system(size: 18, weight: .semibold))
                    .foregroundStyle(Theme.v3Text1)
                    .focused($focusedField, equals: .title)
                    .submitLabel(.next)
                    .onSubmit { focusedField = .caption }
                    .frame(minHeight: 46)
                    .disabled(vm.isInputLocked)

                    if !vm.draft.title.isEmpty, !vm.isInputLocked {
                        Button { vm.updateTitle("") } label: {
                            Image(systemName: "xmark.circle.fill")
                                .font(.system(size: 16))
                                .foregroundStyle(Theme.v3Text3)
                                .frame(width: 36, height: 36)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(copy("publish_clear_input"))
                    }
                }

                Divider().padding(.top, 6).padding(.bottom, 14)

                // Caption
                HStack {
                    Text(copy("publish_field_caption"))
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.v3Text1)
                    Spacer()
                    Text("\(vm.draft.caption.count) / \(PublishLimits.maxCaptionLength)")
                        .font(.system(size: 12, weight: .medium))
                        .monospacedDigit()
                        .foregroundStyle(vm.draft.caption.count > PublishLimits.maxCaptionLength ? Theme.v3Danger : Theme.v3Text2)
                }
                .id("publish-field-caption")

                TextField(
                    copy("publish_field_caption_hint"),
                    text: Binding(get: { vm.draft.caption }, set: { vm.updateCaption($0) }),
                    axis: .vertical
                )
                .font(.system(size: 14.5))
                .lineSpacing(6)
                .foregroundStyle(Theme.v3Text1)
                .focused($focusedField, equals: .caption)
                .lineLimit(4...10)
                .frame(minHeight: 84, alignment: .topLeading)
                .padding(.top, 8)
                .disabled(vm.isInputLocked)

                Divider().padding(.top, 8).padding(.bottom, 14)

                // Tags
                tagsSection
                    .id("publish-field-tags")
            }
            .padding(18)
            .vaultCard()
        }
    }

    private var tagsSection: some View {
        let addedLower = Set(vm.draft.tags.map { $0.name.lowercased() })
        let normalizedQuery = PublishTagNormalizer.normalize(vm.tagQuery)
        let filteredSuggestions = vm.tagSuggestions
            .filter { !addedLower.contains($0.name.lowercased()) }
            .prefix(6)
        let exactMatchPresent = addedLower.contains(normalizedQuery.lowercased())
            || filteredSuggestions.contains(where: { $0.name.caseInsensitiveCompare(normalizedQuery) == .orderedSame })
        let remainingRecommended = vm.recommendedTags
            .filter { !addedLower.contains($0.name.lowercased()) }
            .prefix(12)

        return VStack(alignment: .leading, spacing: 0) {
            HStack {
                Text(copy("publish_field_tags"))
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Theme.v3Text1)
                Spacer()
                let tagTint = vm.draft.tags.isEmpty ? Theme.v3Text2 : Theme.v3Green
                Text("\(vm.draft.tags.count) / \(PublishLimits.maxTags)")
                    .font(.system(size: 12, weight: .semibold))
                    .monospacedDigit()
                    .foregroundStyle(tagTint)
                    .padding(.horizontal, 9)
                    .padding(.vertical, 3)
                    .background(tagTint.opacity(0.14), in: Capsule())
            }

            Text(copy("publish_field_tags_helper"))
                .font(.system(size: 12))
                .foregroundStyle(Theme.v3Text2)
                .lineSpacing(3)
                .padding(.top, 4)

            if !vm.draft.tags.isEmpty {
                FlowLayout(spacing: 6) {
                    ForEach(vm.draft.tags) { tag in
                        HStack(spacing: 4) {
                            Text("#\(tag.name)")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.v3TagText)
                            if let tr = tag.translatedName {
                                Text(tr)
                                    .font(.system(size: 11.5, weight: .medium))
                                    .foregroundStyle(Theme.v3TagText.opacity(0.75))
                            }
                            if !vm.isInputLocked {
                                Button { vm.removeTag(name: tag.name) } label: {
                                    Image(systemName: "xmark")
                                        .font(.system(size: 10.5, weight: .bold))
                                        .foregroundStyle(Theme.v3TagText.opacity(0.75))
                                        .frame(width: 26, height: 26)
                                        .contentShape(Circle())
                                }
                                .buttonStyle(.plain)
                                .accessibilityLabel(copy("publish_tag_remove_desc", tag.name))
                            }
                        }
                        .padding(.leading, 12)
                        .padding(.trailing, vm.isInputLocked ? 12 : 4)
                        .frame(minHeight: 34)
                        .background(ArtlistPalette.primary.opacity(0.18), in: Capsule())
                        .overlay { Capsule().strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5) }
                    }
                }
                .padding(.top, 10)
            }

            // Tag input pill bar
            HStack(spacing: 6) {
                Text("#")
                    .font(.system(size: 16, weight: .bold))
                    .foregroundStyle(ArtlistPalette.accent)
                TextField(
                    copy("publish_field_tags_hint"),
                    text: Binding(get: { vm.tagQuery }, set: { vm.updateTagQuery($0, copy: copy) })
                )
                .font(.system(size: 14, weight: .medium))
                .foregroundStyle(Theme.v3Text1)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .focused($focusedField, equals: .tag)
                .submitLabel(.done)
                .onSubmit { commitCurrentTagInput() }
                .frame(minHeight: 42)
                .disabled(vm.isInputLocked)

                if !normalizedQuery.isEmpty, vm.draft.tags.count < PublishLimits.maxTags, !vm.isInputLocked {
                    Button { commitCurrentTagInput() } label: {
                        Text(copy("publish_tag_add_btn"))
                            .font(.system(size: 13, weight: .semibold))
                            .foregroundStyle(.white)
                            .padding(.horizontal, 14)
                            .frame(minHeight: 36)
                            .background(ArtlistPalette.primary, in: Capsule())
                    }
                    .buttonStyle(PressScaleStyle())
                }
            }
            .padding(.leading, 14)
            .padding(.trailing, 6)
            .padding(.vertical, 4)
            .background(PublishStudioPalette.surfaceIdleOnCard(scheme), in: .rect(cornerRadius: 16))
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5)
            }
            .padding(.top, 10)

            // Live bilingual autocomplete panel
            if !normalizedQuery.isEmpty, vm.draft.tags.count < PublishLimits.maxTags {
                VStack(alignment: .leading, spacing: 2) {
                    if vm.tagSuggestLoading {
                        HStack(spacing: 8) {
                            ProgressView().controlSize(.small)
                            Text(copy("publish_tag_suggest_loading"))
                                .font(.system(size: 13, weight: .medium))
                                .foregroundStyle(Theme.v3Text2)
                        }
                        .padding(.horizontal, 12)
                        .padding(.vertical, 10)
                    }

                    ForEach(Array(filteredSuggestions)) { suggestion in
                        Button {
                            if vm.addTag(suggestion, copy: copy) {
                                vm.updateTagQuery("", copy: copy)
                            }
                        } label: {
                            HStack(spacing: 8) {
                                VStack(alignment: .leading, spacing: 2) {
                                    Text("#\(suggestion.name)")
                                        .font(.system(size: 14, weight: .semibold))
                                        .foregroundStyle(Theme.v3Text1)
                                    if let tr = suggestion.translatedName {
                                        Text(tr)
                                            .font(.system(size: 12, weight: .medium))
                                            .foregroundStyle(ArtlistPalette.accent)
                                    }
                                }
                                Spacer(minLength: 8)
                                if let count = suggestion.workCount {
                                    Text(copy("publish_tag_work_count", PublishFormat.tagWorkCount(count)))
                                        .font(.system(size: 11.5, weight: .medium))
                                        .monospacedDigit()
                                        .foregroundStyle(Theme.v3Text2)
                                }
                                Image(systemName: "plus")
                                    .font(.system(size: 14, weight: .semibold))
                                    .foregroundStyle(ArtlistPalette.accent)
                            }
                            .padding(.horizontal, 12)
                            .padding(.vertical, 8)
                            .frame(minHeight: 46)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }

                    if !exactMatchPresent {
                        Button {
                            commitCurrentTagInput()
                        } label: {
                            HStack(spacing: 6) {
                                Image(systemName: "plus.circle.fill")
                                Text(copy("publish_tag_add_custom", normalizedQuery))
                                    .font(.system(size: 13.5, weight: .semibold))
                                    .lineLimit(1)
                            }
                            .foregroundStyle(ArtlistPalette.accent)
                            .padding(.horizontal, 12)
                            .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(6)
                .background(PublishStudioPalette.surfaceIdleOnCard(scheme), in: .rect(cornerRadius: 18))
                .overlay {
                    RoundedRectangle(cornerRadius: 18, style: .continuous)
                        .strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5)
                }
                .padding(.top, 8)
            }

            // Recommended tags strip (up to 12)
            if !remainingRecommended.isEmpty, vm.draft.tags.count < PublishLimits.maxTags, !vm.isInputLocked {
                VStack(alignment: .leading, spacing: 8) {
                    Text(copy("publish_tags_recommended_label"))
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Theme.v3Text2)
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach(Array(remainingRecommended)) { rec in
                                Button { _ = vm.addTag(rec, copy: copy) } label: {
                                    HStack(spacing: 3) {
                                        Text("+").foregroundStyle(ArtlistPalette.accent)
                                        Text(rec.name).foregroundStyle(Theme.v3Text1)
                                        if let tr = rec.translatedName {
                                            Text("· \(tr)")
                                                .font(.system(size: 11.5))
                                                .foregroundStyle(Theme.v3Text2)
                                        }
                                    }
                                    .font(.system(size: 13, weight: .medium))
                                    .padding(.horizontal, 12)
                                    .frame(minHeight: 34)
                                    .background(ArtlistPalette.primary.opacity(0.08), in: Capsule())
                                    .overlay { Capsule().strokeBorder(ArtlistPalette.primary.opacity(0.15), lineWidth: 0.5) }
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                        }
                    }
                }
                .padding(.top, 12)
            }
        }
    }

    private func commitCurrentTagInput() {
        let norm = PublishTagNormalizer.normalize(vm.tagQuery)
        guard !norm.isEmpty else { return }
        if vm.addTag(PublishTagItem(name: norm), copy: copy) {
            vm.updateTagQuery("", copy: copy)
        }
    }

    // MARK: Zone 3 — Type & Classification Declarations

    private var zone3Classification: some View {
        let typeLabel = vm.draft.workType == .manga ? copy("publish_work_type_manga") : copy("publish_work_type_illust")
        let ratingLabel: String
        let badgeTint: Color
        switch vm.draft.ageRating {
        case .allAges:
            ratingLabel = copy("publish_rating_all")
            badgeTint = Theme.v3Green
        case .r18:
            ratingLabel = "R-18"
            badgeTint = Theme.v3Pink
        case .r18g:
            ratingLabel = "R-18G"
            badgeTint = Theme.v3Danger
        }
        let aiLabel = vm.draft.aiType == .aiGenerated ? copy("publish_ai_badge") : copy("publish_ai_human_short")
        let summaryBadge = "\(typeLabel) · \(ratingLabel) · \(aiLabel)"

        return VStack(alignment: .leading, spacing: 12) {
            PublishSectionHeader(title: copy("publish_section_classification"), badgeText: summaryBadge, badgeTint: badgeTint)

            VStack(alignment: .leading, spacing: 0) {
                // 1. Work Type
                fieldHeaderWithInfo(copy("publish_field_work_type"), topic: .workType)
                connectedSegments(
                    options: [
                        (PublishWorkType.illust, copy("publish_work_type_illust"), ArtlistPalette.primary),
                        (PublishWorkType.manga, copy("publish_work_type_manga"), ArtlistPalette.primary),
                    ],
                    selection: vm.draft.workType,
                    disabled: vm.isInputLocked,
                    onSelect: { vm.setWorkType($0) }
                )

                Divider().padding(.top, 14).padding(.bottom, 10)

                // 2. Age Rating
                fieldHeaderWithInfo(copy("publish_field_age_rating"), topic: .ageRating)
                connectedSegments(
                    options: [
                        (PublishAgeRating.allAges, copy("publish_rating_all"), ArtlistPalette.primary),
                        (PublishAgeRating.r18, "R-18", Theme.v3Pink),
                        (PublishAgeRating.r18g, "R-18G", Theme.v3Danger),
                    ],
                    selection: vm.draft.ageRating,
                    disabled: vm.isInputLocked,
                    onSelect: { vm.setAgeRating($0) }
                )

                Divider().padding(.top, 14).padding(.bottom, 10)

                // 3. Sexual Content (auto-locked when R-18/R-18G)
                fieldHeaderWithInfo(copy("publish_field_sexual"), topic: .sexualContent)
                connectedSegments(
                    options: [
                        (PublishSexualContent.none, copy("publish_sexual_none"), ArtlistPalette.primary),
                        (PublishSexualContent.contains, copy("publish_sexual_contains"), Theme.v3Pink),
                    ],
                    selection: vm.draft.effectiveSexualContent,
                    disabled: vm.isInputLocked || vm.draft.isSexualContentLockedByRating,
                    onSelect: { vm.setSfwSexualContent($0) }
                )

                if vm.draft.isSexualContentLockedByRating {
                    Text(copy("publish_sexual_locked_by_r18_hint"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(Theme.v3Pink)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(Theme.v3Pink.opacity(scheme == .dark ? 0.17 : 0.10), in: .rect(cornerRadius: 12))
                        .padding(.top, 8)
                } else if vm.draft.sfwSexualContent == .contains {
                    Text(copy("publish_sexual_sensitive_hint"))
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(ArtlistPalette.accent)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 9)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .background(ArtlistPalette.primary.opacity(0.10), in: .rect(cornerRadius: 12))
                        .padding(.top, 8)
                }

                Divider().padding(.top, 14).padding(.bottom, 10)

                // 4. AI Generated
                fieldHeaderWithInfo(copy("publish_field_ai"), topic: .aiGenerated)
                connectedSegments(
                    options: [
                        (PublishAiType.human, copy("publish_ai_no"), ArtlistPalette.primary),
                        (PublishAiType.aiGenerated, copy("publish_ai_yes"), ArtlistPalette.primary),
                    ],
                    selection: vm.draft.aiType,
                    disabled: vm.isInputLocked,
                    onSelect: { vm.setAiType($0) }
                )
            }
            .padding(18)
            .vaultCard()
        }
    }

    private func fieldHeaderWithInfo(_ title: String, topic: PublishInfoTopic) -> some View {
        HStack {
            Text(title)
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Theme.v3Text1)
            Spacer()
            Button { infoTopic = topic } label: {
                Image(systemName: "questionmark.circle")
                    .font(.system(size: 17))
                    .foregroundStyle(Theme.v3Text2)
                    .frame(width: 36, height: 36)
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, 4)
    }

    private func connectedSegments<T: Hashable>(
        options: [(value: T, label: String, accent: Color)],
        selection: T,
        disabled: Bool,
        onSelect: @escaping (T) -> Void
    ) -> some View {
        HStack(spacing: 3) {
            ForEach(Array(options.enumerated()), id: \.offset) { idx, option in
                let isSelected = option.value == selection
                let isFirst = idx == 0
                let isLast = idx == options.count - 1
                let shape = UnevenRoundedRectangle(
                    topLeadingRadius: isSelected ? 20 : (isFirst ? 20 : 8),
                    bottomLeadingRadius: isSelected ? 20 : (isFirst ? 20 : 8),
                    bottomTrailingRadius: isSelected ? 20 : (isLast ? 20 : 8),
                    topTrailingRadius: isSelected ? 20 : (isLast ? 20 : 8),
                    style: .continuous
                )
                Button {
                    guard !disabled else { return }
                    withAnimation(.spring(duration: 0.25)) { onSelect(option.value) }
                } label: {
                    Text(option.label)
                        .font(.system(size: 13.5, weight: isSelected ? .semibold : .medium))
                        .foregroundStyle(isSelected ? option.accent : Theme.v3Text1)
                        .multilineTextAlignment(.center)
                        .lineLimit(2)
                        .padding(.horizontal, 10)
                        .frame(maxWidth: .infinity, minHeight: 42)
                        .background(
                            isSelected
                                ? option.accent.opacity(scheme == .dark ? 0.23 : 0.14)
                                : PublishStudioPalette.surfaceIdleOnCard(scheme),
                            in: shape
                        )
                        .overlay {
                            if isSelected {
                                shape.strokeBorder(option.accent.opacity(scheme == .dark ? 0.44 : 0.34), lineWidth: 1.2)
                            }
                        }
                        .opacity(disabled ? (isSelected ? 0.78 : 0.42) : 1.0)
                }
                .buttonStyle(.plain)
                .disabled(disabled)
                .accessibilityAddTraits(isSelected ? .isSelected : [])
            }
        }
    }

    // MARK: Zone 4 — Visibility & Collapsible Advanced Interaction Controls

    private var zone4VisibilityAndAdvanced: some View {
        let singleColumn = typeSize >= .accessibility1
        let columns = Array(repeating: GridItem(.flexible(), spacing: 10), count: singleColumn ? 1 : 2)

        return VStack(alignment: .leading, spacing: 12) {
            PublishSectionHeader(title: copy("publish_section_visibility"))

            LazyVGrid(columns: columns, spacing: 10) {
                visibilityCard(.public, icon: "globe", titleKey: "publish_vis_public_title", descKey: "publish_vis_public_desc")
                visibilityCard(.loginOnly, icon: "person.badge.key", titleKey: "publish_vis_login_title", descKey: "publish_vis_login_desc")
                visibilityCard(.myPixiv, icon: "person.2", titleKey: "publish_vis_mypixiv_title", descKey: "publish_vis_mypixiv_desc")
                visibilityCard(.private, icon: "lock", titleKey: "publish_vis_private_title", descKey: "publish_vis_private_desc")
            }

            // Collapsible Advanced Card
            VStack(spacing: 0) {
                Button {
                    withAnimation(.easeInOut(duration: 0.2)) { advancedExpanded.toggle() }
                } label: {
                    HStack(spacing: 12) {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(copy("publish_advanced_title"))
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(Theme.v3Text1)
                            Text(advancedSummaryText)
                                .font(.system(size: 12.5))
                                .foregroundStyle(Theme.v3Text2)
                                .lineLimit(2)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading)
                        Image(systemName: "chevron.down")
                            .font(.system(size: 14, weight: .semibold))
                            .foregroundStyle(Theme.v3Text2)
                            .rotationEffect(.degrees(advancedExpanded ? 180 : 0))
                    }
                    .padding(.horizontal, 16)
                    .padding(.vertical, 14)
                    .frame(minHeight: 62)
                    .background(ArtlistPalette.card, in: .rect(cornerRadius: 20))
                    .overlay {
                        RoundedRectangle(cornerRadius: 20, style: .continuous)
                            .strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5)
                    }
                }
                .buttonStyle(.plain)

                if advancedExpanded {
                    VStack(spacing: 2) {
                        connectedToggleRow(
                            index: 0, total: 4,
                            title: copy("publish_toggle_comments_title"),
                            desc: copy("publish_toggle_comments_desc"),
                            isOn: Binding(get: { vm.draft.commentsEnabled }, set: { vm.draft.commentsEnabled = $0 })
                        )
                        connectedToggleRow(
                            index: 1, total: 4,
                            title: copy("publish_toggle_citation_title"),
                            desc: copy("publish_toggle_citation_desc"),
                            infoTopic: .citationWork,
                            isOn: Binding(get: { vm.draft.allowCitationWork }, set: { vm.draft.allowCitationWork = $0 })
                        )
                        connectedToggleRow(
                            index: 2, total: 4,
                            title: copy("publish_toggle_tag_edit_title"),
                            desc: copy("publish_toggle_tag_edit_desc"),
                            isOn: Binding(get: { vm.draft.allowOthersEditTags }, set: { vm.draft.allowOthersEditTags = $0 })
                        )
                        connectedToggleRow(
                            index: 3, total: 4,
                            title: copy("publish_toggle_user_event_title"),
                            desc: copy("publish_toggle_user_event_desc"),
                            infoTopic: .userEvent,
                            isOn: Binding(get: { vm.draft.isUserEvent }, set: { vm.draft.isUserEvent = $0 })
                        )
                    }
                    .padding(.top, 8)
                    .transition(.opacity.combined(with: .move(edge: .top)))
                }
            }
            .padding(.top, 2)
        }
    }

    private func visibilityCard(_ value: PublishVisibility, icon: String, titleKey: String, descKey: String) -> some View {
        let selected = vm.draft.visibility == value
        let shape = RoundedRectangle(cornerRadius: 18, style: .continuous)
        return Button { vm.setVisibility(value) } label: {
            VStack(alignment: .leading, spacing: 0) {
                HStack {
                    ZStack {
                        RoundedRectangle(cornerRadius: 12, style: .continuous)
                            .fill(selected
                                  ? ArtlistPalette.primary.opacity(scheme == .dark ? 0.22 : 0.14)
                                  : PublishStudioPalette.surfaceIdleOnCard(scheme))
                        Image(systemName: icon)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(selected ? ArtlistPalette.accent : Theme.v3Text2)
                    }
                    .frame(width: 34, height: 34)
                    Spacer()
                    if selected {
                        Image(systemName: "checkmark")
                            .font(.system(size: 10, weight: .bold))
                            .foregroundStyle(.white)
                            .frame(width: 20, height: 20)
                            .background(ArtlistPalette.primary, in: Circle())
                    }
                }
                Text(copy(titleKey))
                    .font(.system(size: 14, weight: selected ? .bold : .semibold))
                    .foregroundStyle(Theme.v3Text1)
                    .padding(.top, 10)
                Text(copy(descKey))
                    .font(.system(size: 12))
                    .foregroundStyle(Theme.v3Text2)
                    .lineSpacing(3)
                    .padding(.top, 3)
            }
            .padding(14)
            .frame(maxWidth: .infinity, minHeight: 88, alignment: .topLeading)
            .background(
                selected ? ArtlistPalette.primary.opacity(0.12) : ArtlistPalette.card,
                in: shape
            )
            .overlay {
                shape.strokeBorder(
                    selected ? ArtlistPalette.accent : ArtlistPalette.hairline,
                    lineWidth: selected ? 1.5 : 0.5
                )
            }
        }
        .buttonStyle(PressScaleStyle())
        .disabled(vm.isInputLocked)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    private var advancedSummaryText: String {
        var parts = [
            copy(vm.draft.commentsEnabled ? "publish_adv_summary_comments_on" : "publish_adv_summary_comments_off"),
            copy(vm.draft.allowCitationWork ? "publish_adv_summary_citation_on" : "publish_adv_summary_citation_off"),
            copy(vm.draft.allowOthersEditTags ? "publish_adv_summary_tag_edit_on" : "publish_adv_summary_tag_edit_off"),
        ]
        if vm.draft.isUserEvent {
            parts.append(copy("publish_adv_summary_event_on"))
        }
        return parts.joined(separator: " · ")
    }

    private func connectedToggleRow(
        index: Int,
        total: Int,
        title: String,
        desc: String,
        infoTopic: PublishInfoTopic? = nil,
        isOn: Binding<Bool>
    ) -> some View {
        let topR: CGFloat = index == 0 ? 20 : 5
        let botR: CGFloat = index == total - 1 ? 20 : 5
        let shape = UnevenRoundedRectangle(
            topLeadingRadius: topR,
            bottomLeadingRadius: botR,
            bottomTrailingRadius: botR,
            topTrailingRadius: topR,
            style: .continuous
        )
        return HStack(spacing: 12) {
            VStack(alignment: .leading, spacing: 3) {
                HStack(spacing: 4) {
                    Text(title)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Theme.v3Text1)
                    if let topic = infoTopic {
                        Button { self.infoTopic = topic } label: {
                            Image(systemName: "questionmark.circle")
                                .font(.system(size: 15))
                                .foregroundStyle(Theme.v3Text2)
                                .frame(width: 28, height: 28)
                                .contentShape(Circle())
                        }
                        .buttonStyle(.plain)
                    }
                }
                Text(desc)
                    .font(.system(size: 12.5))
                    .foregroundStyle(Theme.v3Text2)
                    .lineSpacing(3)
            }
            .frame(maxWidth: .infinity, alignment: .leading)

            Toggle("", isOn: isOn)
                .labelsHidden()
                .tint(ArtlistPalette.primary)
                .disabled(vm.isInputLocked)
        }
        .padding(.leading, 16)
        .padding(.trailing, 14)
        .padding(.vertical, 12)
        .frame(minHeight: 64)
        .background(ArtlistPalette.card, in: shape)
        .overlay { shape.strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5) }
    }

    // MARK: Zone 5 — Non-blocking Guidelines Card

    private var zone5Guidelines: some View {
        let checked = vm.draft.guidelinesAcknowledged
        return HStack(alignment: .top, spacing: 12) {
            ZStack {
                RoundedRectangle(cornerRadius: 7, style: .continuous)
                    .fill(checked ? ArtlistPalette.primary : .clear)
                    .overlay {
                        if !checked {
                            RoundedRectangle(cornerRadius: 7, style: .continuous)
                                .strokeBorder(Theme.v3Text2, lineWidth: 1.5)
                        }
                    }
                if checked {
                    Image(systemName: "checkmark")
                        .font(.system(size: 12, weight: .bold))
                        .foregroundStyle(.white)
                }
            }
            .frame(width: 22, height: 22)
            .padding(.top, 2)

            VStack(alignment: .leading, spacing: 4) {
                Text(copy("publish_guidelines_inline_text"))
                    .font(.system(size: 13, weight: .medium))
                    .foregroundStyle(Theme.v3Text1)
                    .lineSpacing(4)
                Button { infoTopic = .guidelines } label: {
                    Text(copy("publish_guidelines_view_rules"))
                        .font(.system(size: 12.5, weight: .semibold))
                        .foregroundStyle(ArtlistPalette.accent)
                        .frame(minHeight: 30, alignment: .leading)
                }
                .buttonStyle(.plain)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14)
        .background(ArtlistPalette.card, in: .rect(cornerRadius: 20))
        .overlay {
            RoundedRectangle(cornerRadius: 20, style: .continuous)
                .strokeBorder(ArtlistPalette.hairline, lineWidth: 0.5)
        }
        .contentShape(.rect(cornerRadius: 20))
        .onTapGesture { vm.toggleGuidelines() }
    }

    // MARK: - Bottom Action Bar (Destructive vs Active Semantics, commit 7e92bf4e5)

    private var bottomDock: some View {
        let issues = vm.issues
        let style = vm.dockButtonStyle

        return VStack(spacing: 0) {
            Divider()
            VStack(alignment: .leading, spacing: 10) {
                if case .failed(let message) = vm.stage {
                    HStack(spacing: 8) {
                        Text(message)
                            .font(.system(size: 12.5, weight: .semibold))
                            .foregroundStyle(Theme.v3Danger)
                            .frame(maxWidth: .infinity, alignment: .leading)
                        Button { vm.dismissFailureBanner() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 13, weight: .semibold))
                                .foregroundStyle(Theme.v3Danger)
                                .frame(width: 32, height: 32)
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel(copy("publish_dismiss_error"))
                    }
                    .padding(.horizontal, 12)
                    .padding(.vertical, 10)
                    .background(PublishStudioPalette.destructiveFill(scheme), in: .rect(cornerRadius: 14))
                    .overlay {
                        RoundedRectangle(cornerRadius: 14, style: .continuous)
                            .strokeBorder(PublishStudioPalette.destructiveStroke(scheme), lineWidth: 0.5)
                    }
                } else if !issues.isEmpty {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            Text(copy("publish_dock_missing_prefix"))
                                .font(.system(size: 12, weight: .medium))
                                .foregroundStyle(Theme.v3Text2)
                            ForEach(issues) { issue in
                                Button { vm.requestScroll(to: issue) } label: {
                                    Text(copy(issue.copyKey))
                                        .font(.system(size: 12, weight: .semibold))
                                        .foregroundStyle(Theme.v3Danger)
                                        .padding(.horizontal, 11)
                                        .frame(minHeight: 32)
                                        .background(PublishStudioPalette.destructiveFill(scheme), in: Capsule())
                                        .overlay { Capsule().strokeBorder(PublishStudioPalette.destructiveStroke(scheme), lineWidth: 0.5) }
                                }
                                .buttonStyle(PressScaleStyle())
                            }
                        }
                    }
                }

                HStack(spacing: 10) {
                    Button {
                        focusedField = nil
                        showPreview = true
                    } label: {
                        HStack(spacing: 6) {
                            Image(systemName: "eye").font(.system(size: 15, weight: .semibold))
                            Text(copy("publish_dock_preview")).font(.system(size: 14, weight: .semibold))
                        }
                        .foregroundStyle(ArtlistPalette.accent)
                        .padding(.horizontal, 18)
                        .frame(minHeight: 54)
                        .background(ArtlistPalette.primary.opacity(0.15), in: Capsule())
                        .overlay { Capsule().strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5) }
                    }
                    .buttonStyle(PressScaleStyle())

                    Button {
                        focusedField = nil
                        vm.submitPublish(copy: copy)
                    } label: {
                        HStack(spacing: 7) {
                            if style == .active {
                                Image(systemName: "square.and.arrow.up")
                                    .font(.system(size: 15, weight: .semibold))
                            }
                            Text(submitButtonTitle(style: style, issueCount: issues.count))
                                .font(.system(size: 15.5, weight: .semibold))
                                .lineLimit(1)
                        }
                        .foregroundStyle(submitButtonForeground(style: style))
                        .padding(.horizontal, 20)
                        .frame(maxWidth: .infinity, minHeight: 54)
                        .background(submitButtonBackground(style: style), in: Capsule())
                        .overlay {
                            if style != .active {
                                Capsule().strokeBorder(
                                    style == .destructive
                                        ? PublishStudioPalette.destructiveStroke(scheme)
                                        : ArtlistPalette.hairline,
                                    lineWidth: 0.5
                                )
                            }
                        }
                    }
                    .buttonStyle(PressScaleStyle())
                }
            }
            .frame(maxWidth: 720)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 14)
            .frame(maxWidth: .infinity)
        }
        .background(ArtlistPalette.card)
    }

    private func submitButtonTitle(style: PublishDockButtonStyle, issueCount: Int) -> String {
        switch style {
        case .active:
            if case .failed = vm.stage { return copy("publish_dock_retry") }
            return copy(vm.draft.workType == .manga ? "publish_dock_publish_manga" : "publish_dock_publish")
        case .destructive:
            return copy("publish_dock_publish_disabled", String(issueCount))
        case .pending:
            return copy("publish_stage_inspecting", String(max(1, vm.inspectingMediaCount)))
        }
    }

    private func submitButtonForeground(style: PublishDockButtonStyle) -> Color {
        switch style {
        case .active: .white
        case .destructive: Theme.v3Danger
        case .pending: Theme.v3Text2
        }
    }

    private func submitButtonBackground(style: PublishDockButtonStyle) -> Color {
        switch style {
        case .active: ArtlistPalette.primary
        case .destructive: PublishStudioPalette.destructiveFill(scheme)
        case .pending: ArtlistPalette.primary.opacity(0.14)
        }
    }

    private func handleBackAttempt() {
        if vm.stage.isInFlight {
            showUploadingGuard = true
            return
        }
        if case .succeeded = vm.stage {
            dismiss()
            return
        }
        if vm.draft.hasMeaningfulContent {
            showExitConfirm = true
        } else {
            dismiss()
        }
    }
}
