import Foundation
import Observation
import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

// MARK: - Upload API Response DTOs & Flexible Tag Parser (1:1 UploadModels.kt)

struct PublishUploadIllustResponse: Decodable, Sendable {
    let convertKey: String?

    enum CodingKeys: String, CodingKey {
        case convertKey = "convert_key"
    }
}

struct PublishUploadStatusResponse: Decodable, Sendable {
    let illustId: Int64
    let status: String?
    let errorMessage: String?

    init(illustId: Int64 = 0, status: String? = nil, errorMessage: String? = nil) {
        self.illustId = illustId
        self.status = status
        self.errorMessage = errorMessage
    }

    init(from decoder: Decoder) throws {
        let c = try decoder.container(keyedBy: CodingKeys.self)
        illustId = (try? c.decode(PixivNumericID.self, forKey: .illustId).value) ?? 0
        status = try? c.decode(String.self, forKey: .status)
        errorMessage = try? c.decode(String.self, forKey: .errorMessage)
    }

    private enum CodingKeys: String, CodingKey {
        case illustId = "illust_id"
        case status
        case errorMessage = "error_message"
    }
}

enum PublishTagsParser {
    /// Parses `/v1/illust/tags/recommended` and `/v1/illust/tags/suggest`, supporting both
    /// raw JSON strings and `{name, translated_name, work_count}` objects.
    static func parse(data: Data) -> [PublishTagItem] {
        guard let root = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let rawTags = root["tags"] as? [Any] else { return [] }
        var items: [PublishTagItem] = []
        for entry in rawTags {
            if let str = entry as? String {
                let norm = PublishTagNormalizer.normalize(str)
                if !norm.isEmpty { items.append(PublishTagItem(name: norm)) }
            } else if let obj = entry as? [String: Any], let name = obj["name"] as? String {
                let norm = PublishTagNormalizer.normalize(name)
                guard !norm.isEmpty else { continue }
                let translated = obj["translated_name"] as? String
                let workCount: Int?
                if let n = obj["work_count"] as? NSNumber { workCount = n.intValue }
                else if let s = obj["work_count"] as? String { workCount = Int(s) }
                else { workCount = nil }
                items.append(PublishTagItem(name: norm, translatedName: translated, workCount: workCount))
            }
        }
        return PublishTagNormalizer.deduplicate(items)
    }
}

// MARK: - Pixiv HTTP Error Extraction (1:1 PublishRepository.resolveThrowableMessage)

enum PublishErrorMapper {
    private struct ErrorEnvelope: Decodable {
        struct Inner: Decodable {
            let user_message: String?
            let message: String?
            let reason: String?
        }
        let error: Inner?
    }

    static func resolveMessage(_ error: Error, copy: PublishCopy) -> String {
        if let apiError = error as? PixivAPI.APIError {
            switch apiError {
            case .http(let code, let body):
                if let data = body.data(using: .utf8),
                   let parsed = try? JSONDecoder().decode(ErrorEnvelope.self, from: data),
                   let inner = parsed.error {
                    for candidate in [inner.user_message, inner.message, inner.reason] {
                        let clean = candidate?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        if !clean.isEmpty { return clean }
                    }
                }
                return copy("publish_error_http_code", String(code))
            case .noToken:
                return copy("publish_error_unknown")
            case .nonHTTP, .decoding:
                return copy("publish_error_unknown")
            }
        }
        if let urlError = error as? URLError {
            if urlError.code == .timedOut { return copy("publish_error_timeout") }
            return copy("publish_error_network")
        }
        if let prepError = error as? PublishMediaPreparerError {
            switch prepError {
            case .singleFileTooLarge: return copy("publish_media_err_too_large")
            case .totalSizeExceeded: return copy("publish_issue_total_size")
            case .unsupportedFormat: return copy("publish_media_err_unsupported")
            case .unreadableFile, .transcodeFailed: return copy("publish_media_err_unreadable")
            }
        }
        let desc = error.localizedDescription.trimmingCharacters(in: .whitespacesAndNewlines)
        return desc.isEmpty ? copy("publish_error_unknown") : desc
    }
}

// MARK: - Publish Repository (Upload + Status Polling Pipeline)

final class PublishRepository: Sendable {
    private let uid: Int64
    private let api: PixivAPI
    private let draftStore: PublishDraftStore

    init(uid: Int64, api: PixivAPI? = nil, draftStore: PublishDraftStore = .shared) {
        self.uid = uid
        self.api = api ?? PixivAPI.forAccount(uid)
        self.draftStore = draftStore
    }

    func fetchRecommendedTags() async -> [PublishTagItem] {
        (try? await api.uploadRecommendedTags()) ?? []
    }

    func fetchTagSuggestions(word: String) async throws -> [PublishTagItem] {
        try await api.uploadTagSuggestions(word: word)
    }

    func publish(
        draft: PublishDraftData,
        copy: PublishCopy,
        onStage: @MainActor @escaping (PublishStage) -> Void
    ) async {
        var preparedPayload: PreparedUploadPayload?
        defer { preparedPayload?.cleanup() }

        do {
            // Stage 1: Prepare & spool multipart body on background thread
            let payload: PreparedUploadPayload = try await Task.detached(priority: .userInitiated) {
                try PublishMediaPreparer.prepareUpload(draft: draft) { current, total in
                    Task { @MainActor in onStage(.preparing(current: current, total: total)) }
                }
            }.value
            preparedPayload = payload
            try Task.checkCancellation()

            // Stage 2: Upload multipart file to POST /v2/upload/illust
            await onStage(.uploading(sentBytes: 0, totalBytes: payload.totalBytes, percent: 0))
            let uploadResponse = try await api.uploadIllust(
                boundary: payload.boundary,
                multipartFile: payload.multipartFileURL,
                totalBytes: payload.totalBytes
            ) { sent, total, percent in
                Task { @MainActor in
                    onStage(.uploading(sentBytes: sent, totalBytes: total, percent: percent))
                }
            }
            try Task.checkCancellation()

            let convertKey = uploadResponse.convertKey?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            guard !convertKey.isEmpty else {
                await onStage(.failed(message: copy("publish_error_missing_key")))
                return
            }

            // Stage 3: Poll POST /v1/upload/status up to 48 attempts × 2.5s (3 transient errors tolerated)
            let start = Date()
            var transientErrors = 0
            for attempt in 1...PublishLimits.maxPollAttempts {
                try Task.checkCancellation()
                let elapsed = max(0, Int(Date().timeIntervalSince(start)))
                await onStage(.processing(convertKey: convertKey, attempt: attempt, elapsedSeconds: elapsed))
                try await Task.sleep(nanoseconds: PublishLimits.pollIntervalNanoseconds)
                try Task.checkCancellation()

                do {
                    let statusResp = try await api.uploadStatus(convertKey: convertKey)
                    transientErrors = 0
                    let state = statusResp.status?.trimmingCharacters(in: .whitespacesAndNewlines).uppercased() ?? ""
                    if state == "COMPLETE" || state == "SUCCESS" {
                        var fetchedIllust: Illust? = nil
                        if statusResp.illustId > 0 {
                            fetchedIllust = try? await api.illustDetail(statusResp.illustId).illust
                            if let fetchedIllust {
                                await MainActor.run { InteractionStore.shared.ingest(illust: fetchedIllust) }
                            }
                        }
                        draftStore.clearDraft(uid: uid)
                        draftStore.markGuidelinesAcknowledged(uid: uid, acknowledged: true)
                        await onStage(.succeeded(illustId: statusResp.illustId, illust: fetchedIllust))
                        return
                    } else if state == "RUNNING" || state == "PROCESSING" || state == "PENDING" || state.isEmpty {
                        continue
                    } else {
                        let serverMsg = statusResp.errorMessage?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
                        await onStage(.failed(message: serverMsg.isEmpty ? copy("publish_error_server_convert_failed") : serverMsg))
                        return
                    }
                } catch is CancellationError {
                    throw CancellationError()
                } catch {
                    transientErrors += 1
                    if transientErrors >= PublishLimits.maxTransientPollErrors {
                        throw error
                    }
                }
            }

            await onStage(.failed(message: copy("publish_error_poll_timeout")))
        } catch is CancellationError {
            return
        } catch {
            await onStage(.failed(message: PublishErrorMapper.resolveMessage(error, copy: copy)))
        }
    }
}

// MARK: - ViewModel (1:1 PublishIllustViewModel.kt)

@MainActor
@Observable
final class PublishIllustViewModel {
    struct ScrollRequest: Equatable {
        let id = UUID()
        let issue: PublishValidationIssue
    }

    struct RemovedUndo: Equatable {
        let id = UUID()
        let index: Int
        let item: PublishMediaItem
    }

    let uid: Int64
    var draft: PublishDraftData
    var stage: PublishStage = .editing
    var hasRestorableDraft: Bool = false
    var inspectingMediaCount: Int = 0
    var selectedPreviewIndex: Int = 0

    var recommendedTags: [PublishTagItem] = []
    var tagQuery: String = ""
    var tagSuggestions: [PublishTagItem] = []
    var tagSuggestLoading: Bool = false

    var toastMessage: String?
    var undoRemoved: RemovedUndo?
    var scrollRequest: ScrollRequest?

    @ObservationIgnored private let repository: PublishRepository
    @ObservationIgnored private let draftStore: PublishDraftStore
    @ObservationIgnored private var draftEpoch = 0
    @ObservationIgnored private var tagSuggestTask: Task<Void, Never>?
    @ObservationIgnored private var publishTask: Task<Void, Never>?
    @ObservationIgnored private var toastTask: Task<Void, Never>?

    var issues: [PublishValidationIssue] { PublishValidator.validate(draft) }
    var isReadyToPublish: Bool { issues.isEmpty && inspectingMediaCount == 0 && !stage.isInFlight }
    var isInputLocked: Bool {
        if case .succeeded = stage { return true }
        return stage.isInFlight
    }
    var dockButtonStyle: PublishDockButtonStyle {
        PublishDockButtonStyle.resolve(isReadyToPublish: isReadyToPublish, hasIssues: !issues.isEmpty)
    }

    var activePreviewMedia: PublishMediaItem? {
        guard !draft.media.isEmpty else { return nil }
        let idx = min(max(0, selectedPreviewIndex), draft.media.count - 1)
        return draft.media[idx]
    }

    init(
        uid: Int64,
        repository: PublishRepository? = nil,
        draftStore: PublishDraftStore = .shared
    ) {
        self.uid = uid
        self.draftStore = draftStore
        self.repository = repository ?? PublishRepository(uid: uid, draftStore: draftStore)
        var initial = PublishDraftData()
        initial.guidelinesAcknowledged = draftStore.isGuidelinesAcknowledged(uid: uid)
        self.draft = initial
        self.hasRestorableDraft = draftStore.hasSavedDraft(uid: uid)
    }

    func loadInitialRecommendations() async {
        guard recommendedTags.isEmpty else { return }
        let fetched = await repository.fetchRecommendedTags()
        if !Task.isCancelled { recommendedTags = fetched }
    }

    // MARK: - Media Actions

    func importPickedItems(_ items: [PhotosPickerItem], copy: PublishCopy) async {
        guard !isInputLocked, !items.isEmpty else { return }
        clearFailureIfNeeded()
        let remaining = PublishLimits.maxImages - draft.media.count
        guard remaining > 0 else {
            showToast(copy("publish_msg_max_images"))
            return
        }
        let slice = Array(items.prefix(remaining))
        if items.count > remaining {
            showToast(copy("publish_msg_max_images"))
        }

        let startEpoch = draftEpoch
        inspectingMediaCount += slice.count
        let accountUID = uid
        var existingKeys = Set(draft.media.map(\.sourceKey))
        var skippedDuplicates = 0

        for (offset, pickerItem) in slice.enumerated() {
            defer {
                if draftEpoch == startEpoch {
                    inspectingMediaCount = max(0, inspectingMediaCount - 1)
                }
            }
            let itemId = pickerItem.itemIdentifier
            let contentType = pickerItem.supportedContentTypes.first
            let mimeHint = contentType?.preferredMIMEType
            let ext = contentType?.preferredFilenameExtension ?? "jpg"
            let fallbackName = "image_\(draft.media.count + offset + 1).\(ext)"

            guard let data = try? await pickerItem.loadTransferable(type: Data.self), !data.isEmpty else {
                continue
            }
            guard draftEpoch == startEpoch else { return }

            let inspected = await Task.detached(priority: .userInitiated) {
                PublishMediaPreparer.importData(
                    data,
                    displayName: fallbackName,
                    sourceKey: itemId,
                    mimeHint: mimeHint,
                    uid: accountUID
                )
            }.value
            guard draftEpoch == startEpoch else { return }

            if existingKeys.contains(inspected.sourceKey) {
                try? FileManager.default.removeItem(at: inspected.fileURL)
                skippedDuplicates += 1
                continue
            }
            existingKeys.insert(inspected.sourceKey)
            draft.media.append(inspected)
        }

        if skippedDuplicates > 0 {
            showToast(copy("publish_msg_duplicate_images_skipped"))
        }
        clampPreviewIndex()
    }

    func appendMediaItemsForTesting(_ items: [PublishMediaItem]) {
        draft.media.append(contentsOf: items)
        clampPreviewIndex()
    }

    func removeMedia(id: String, copy: PublishCopy) {
        guard !isInputLocked, let idx = draft.media.firstIndex(where: { $0.id == id }) else { return }
        clearFailureIfNeeded()
        let removed = draft.media.remove(at: idx)
        undoRemoved = RemovedUndo(index: idx, item: removed)
        clampPreviewIndex()
        showToast(copy("publish_media_removed_snackbar", removed.displayName))
    }

    func undoLastMediaRemoval() {
        guard !isInputLocked, let undo = undoRemoved else { return }
        clearFailureIfNeeded()
        let insertAt = min(max(0, undo.index), draft.media.count)
        draft.media.insert(undo.item, at: insertAt)
        selectedPreviewIndex = insertAt
        undoRemoved = nil
        toastMessage = nil
    }

    func setAsCover(index: Int) {
        guard !isInputLocked, index > 0, draft.media.indices.contains(index) else { return }
        clearFailureIfNeeded()
        let item = draft.media.remove(at: index)
        draft.media.insert(item, at: 0)
        selectedPreviewIndex = 0
    }

    func moveMedia(from sourceIndex: Int, to destinationIndex: Int) {
        guard !isInputLocked,
              draft.media.indices.contains(sourceIndex),
              draft.media.indices.contains(destinationIndex),
              sourceIndex != destinationIndex else { return }
        clearFailureIfNeeded()
        let moved = draft.media.remove(at: sourceIndex)
        draft.media.insert(moved, at: destinationIndex)
        if selectedPreviewIndex == sourceIndex {
            selectedPreviewIndex = destinationIndex
        } else if sourceIndex < selectedPreviewIndex, destinationIndex >= selectedPreviewIndex {
            selectedPreviewIndex -= 1
        } else if sourceIndex > selectedPreviewIndex, destinationIndex <= selectedPreviewIndex {
            selectedPreviewIndex += 1
        }
        clampPreviewIndex()
    }

    // MARK: - Text & Tag Actions

    func updateTitle(_ raw: String) {
        guard !isInputLocked else { return }
        clearFailureIfNeeded()
        draft.title = raw.count > PublishLimits.maxTitleLength
            ? String(raw.prefix(PublishLimits.maxTitleLength))
            : raw
    }

    func updateCaption(_ raw: String) {
        guard !isInputLocked else { return }
        clearFailureIfNeeded()
        draft.caption = raw.count > PublishLimits.maxCaptionLength
            ? String(raw.prefix(PublishLimits.maxCaptionLength))
            : raw
    }

    func updateTagQuery(_ raw: String, copy: PublishCopy) {
        guard !isInputLocked else { return }
        if raw.hasSuffix(",") || raw.hasSuffix("，") {
            let trimmed = String(raw.dropLast())
            if !PublishTagNormalizer.normalize(trimmed).isEmpty {
                addTag(PublishTagItem(name: trimmed), copy: copy)
                tagQuery = ""
                tagSuggestions = []
                tagSuggestLoading = false
                tagSuggestTask?.cancel()
                return
            }
        }
        tagQuery = raw
        tagSuggestTask?.cancel()
        let normalized = PublishTagNormalizer.normalize(raw)
        guard !normalized.isEmpty else {
            tagSuggestions = []
            tagSuggestLoading = false
            return
        }
        tagSuggestLoading = true
        tagSuggestTask = Task {
            try? await Task.sleep(nanoseconds: PublishLimits.tagSuggestDebounceNanoseconds)
            guard !Task.isCancelled else { return }
            do {
                let suggestions = try await repository.fetchTagSuggestions(word: normalized)
                guard !Task.isCancelled,
                      PublishTagNormalizer.normalize(self.tagQuery) == normalized else { return }
                self.tagSuggestions = suggestions
                self.tagSuggestLoading = false
            } catch {
                if !Task.isCancelled {
                    self.tagSuggestions = []
                    self.tagSuggestLoading = false
                }
            }
        }
    }

    @discardableResult
    func addTag(_ item: PublishTagItem, copy: PublishCopy) -> Bool {
        guard !isInputLocked else { return false }
        let norm = PublishTagNormalizer.normalize(item.name)
        guard !norm.isEmpty else { return false }
        clearFailureIfNeeded()
        if draft.tags.contains(where: { $0.name.caseInsensitiveCompare(norm) == .orderedSame }) {
            showToast(copy("publish_msg_duplicate_tag"))
            return false
        }
        if draft.tags.count >= PublishLimits.maxTags {
            showToast(copy("publish_msg_max_tags"))
            return false
        }
        draft.tags.append(PublishTagItem(name: norm, translatedName: item.translatedName, workCount: item.workCount))
        return true
    }

    func removeTag(name: String) {
        guard !isInputLocked else { return }
        clearFailureIfNeeded()
        draft.tags.removeAll { $0.name.caseInsensitiveCompare(name) == .orderedSame }
    }

    // MARK: - Classification & Settings

    func setWorkType(_ type: PublishWorkType) {
        guard !isInputLocked else { return }
        clearFailureIfNeeded()
        draft.workType = type
    }

    func setAgeRating(_ rating: PublishAgeRating) {
        guard !isInputLocked else { return }
        clearFailureIfNeeded()
        draft.ageRating = rating
    }

    func setSfwSexualContent(_ value: PublishSexualContent) {
        guard !isInputLocked, !draft.isSexualContentLockedByRating else { return }
        clearFailureIfNeeded()
        draft.sfwSexualContent = value
    }

    func setAiType(_ type: PublishAiType) {
        guard !isInputLocked else { return }
        clearFailureIfNeeded()
        draft.aiType = type
    }

    func setVisibility(_ visibility: PublishVisibility) {
        guard !isInputLocked else { return }
        clearFailureIfNeeded()
        draft.visibility = visibility
    }

    func toggleGuidelines() {
        guard !isInputLocked else { return }
        clearFailureIfNeeded()
        draft.guidelinesAcknowledged.toggle()
        if draft.guidelinesAcknowledged {
            draftStore.markGuidelinesAcknowledged(uid: uid, acknowledged: true)
        }
    }

    // MARK: - Draft Lifecycle

    func restoreSavedDraft(copy: PublishCopy) {
        guard !isInputLocked, let saved = draftStore.loadDraft(uid: uid) else { return }
        draftEpoch += 1
        inspectingMediaCount = 0
        draft = saved
        selectedPreviewIndex = 0
        hasRestorableDraft = false
        undoRemoved = nil
        stage = .editing
        showToast(copy("publish_msg_draft_restored"))

        let epoch = draftEpoch
        let mediaToVerify = saved.media
        guard !mediaToVerify.isEmpty else { return }
        inspectingMediaCount = mediaToVerify.count
        Task {
            for item in mediaToVerify {
                let verified = await Task.detached(priority: .utility) {
                    PublishMediaPreparer.inspectFile(
                        at: item.fileURL,
                        id: item.id,
                        sourceKey: item.sourceKey,
                        displayName: item.displayName,
                        mimeHint: item.mimeType
                    )
                }.value
                guard self.draftEpoch == epoch else { return }
                if let idx = self.draft.media.firstIndex(where: { $0.id == item.id }) {
                    self.draft.media[idx] = verified
                }
                self.inspectingMediaCount = max(0, self.inspectingMediaCount - 1)
            }
        }
    }

    func dismissDraftBanner() {
        hasRestorableDraft = false
    }

    func saveDraftForExit(copy: PublishCopy) {
        draftStore.saveDraft(draft, uid: uid)
        if draft.hasMeaningfulContent {
            showToast(copy("publish_msg_draft_saved"))
        }
    }

    func discardDraftAndClear() {
        draftEpoch += 1
        inspectingMediaCount = 0
        tagSuggestTask?.cancel()
        for item in draft.media {
            try? FileManager.default.removeItem(at: item.fileURL)
        }
        draftStore.clearDraft(uid: uid)
        var fresh = PublishDraftData()
        fresh.guidelinesAcknowledged = draftStore.isGuidelinesAcknowledged(uid: uid)
        draft = fresh
        selectedPreviewIndex = 0
        tagQuery = ""
        tagSuggestions = []
        tagSuggestLoading = false
        hasRestorableDraft = false
        undoRemoved = nil
        stage = .editing
    }

    func clearCurrentDraft(copy: PublishCopy) {
        discardDraftAndClear()
        showToast(copy("publish_msg_draft_cleared"))
    }

    func startAnotherSubmission() {
        discardDraftAndClear()
    }

    // MARK: - Submission

    func submitPublish(copy: PublishCopy) {
        guard !stage.isInFlight else { return }
        let currentIssues = issues
        if let first = currentIssues.first {
            scrollRequest = ScrollRequest(issue: first)
            return
        }
        guard inspectingMediaCount == 0 else { return }

        publishTask?.cancel()
        let snapshot = draft
        stage = .preparing(current: 1, total: max(1, snapshot.media.count))
        publishTask = Task { [weak self] in
            guard let self else { return }
            await self.repository.publish(draft: snapshot, copy: copy) { [weak self] nextStage in
                self?.stage = nextStage
            }
        }
    }

    func dismissFailureBanner() {
        if case .failed = stage { stage = .editing }
    }

    func requestScroll(to issue: PublishValidationIssue) {
        scrollRequest = ScrollRequest(issue: issue)
    }

    private func clearFailureIfNeeded() {
        if case .failed = stage { stage = .editing }
    }

    private func clampPreviewIndex() {
        if draft.media.isEmpty {
            selectedPreviewIndex = 0
        } else {
            selectedPreviewIndex = min(max(0, selectedPreviewIndex), draft.media.count - 1)
        }
    }

    private func showToast(_ text: String) {
        toastMessage = text
        toastTask?.cancel()
        toastTask = Task {
            try? await Task.sleep(nanoseconds: 3_000_000_000)
            if !Task.isCancelled, self.toastMessage == text {
                self.toastMessage = nil
                self.undoRemoved = nil
            }
        }
    }
}
