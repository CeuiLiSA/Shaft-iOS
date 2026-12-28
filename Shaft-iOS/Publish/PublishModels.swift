import Foundation
import SwiftUI

// MARK: - Localized String Lookup (publish-strings.json, 7 languages)

struct PublishCopy {
    let tag: String

    private static let values: [String: [String: String]] = {
        guard let url = Bundle.main.url(forResource: "publish-strings", withExtension: "json"),
              let data = try? Data(contentsOf: url) else { return [:] }
        return (try? JSONDecoder().decode([String: [String: String]].self, from: data)) ?? [:]
    }()

    func callAsFunction(_ key: String, _ args: String...) -> String {
        let raw = Self.values[tag]?[key]
            ?? Self.values["en"]?[key]
            ?? Self.values["zh-Hans"]?[key]
            ?? key
        return args.enumerated().reduce(raw) { acc, item in
            let idx = item.offset + 1
            return acc
                .replacingOccurrences(of: "%\(idx)$s", with: item.element)
                .replacingOccurrences(of: "%\(idx)$d", with: item.element)
        }.replacingOccurrences(of: "%%", with: "%")
    }
}

// MARK: - Limits & Constants (1:1 PublishLimits)

enum PublishLimits {
    static let maxImages = 200
    static let maxSingleImageBytes: Int64 = 32 * 1024 * 1024
    static let maxTranscodeSourceBytes: Int64 = 64 * 1024 * 1024
    static let maxTotalBytes: Int64 = 200 * 1024 * 1024
    static let maxTitleLength = 32
    static let maxCaptionLength = 3000
    static let maxTags = 10
    static let tagSuggestDebounceNanoseconds: UInt64 = 250_000_000
    static let maxPollAttempts = 48
    static let pollIntervalNanoseconds: UInt64 = 2_500_000_000
    static let maxTransientPollErrors = 3
    static let pixivGuidelinesURL = URL(string: "https://www.pixiv.net/terms/?page=guideline")!
    static let pixivTermsURL = URL(string: "https://policies.pixiv.net/")!
}

// MARK: - Domain Enums (1:1 PublishModels.kt)

enum PublishWorkType: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case illust = "illust"
    case manga = "manga"
    var id: String { rawValue }
    var apiValue: String { rawValue }
}

enum PublishAgeRating: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case allAges = "none"
    case r18 = "r18"
    case r18g = "r18g"
    var id: String { rawValue }
    var apiValue: String { rawValue }
}

enum PublishSexualContent: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case none = "false"
    case contains = "true"
    var id: String { rawValue }
    var apiValue: String { rawValue }
}

enum PublishAiType: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case human = "1"
    case aiGenerated = "2"
    var id: String { rawValue }
    var apiValue: String { rawValue }
}

/// Visibility scope values for `POST /v2/upload/illust`:
/// `"0"` Public, `"1"` Login-only, `"3"` MyPixiv, `"4"` Private (`"2"` is reserved/skipped).
enum PublishVisibility: String, CaseIterable, Codable, Hashable, Identifiable, Sendable {
    case `public` = "0"
    case loginOnly = "1"
    case myPixiv = "3"
    case `private` = "4"
    var id: String { rawValue }
    var apiValue: String { rawValue }
}

enum PublishMediaError: String, Codable, Hashable, Sendable {
    case unsupportedFormat
    case animatedGifUnsupported
    case fileTooLarge
    case unreadable
}

enum PublishValidationIssue: String, CaseIterable, Hashable, Identifiable, Sendable {
    case noImages
    case invalidImage
    case imageCountExceeded
    case totalSizeExceeded
    case titleEmpty
    case titleTooLong
    case captionTooLong
    case noTags
    case tooManyTags
    case guidelinesNotAcknowledged

    var id: String { rawValue }

    var copyKey: String {
        switch self {
        case .noImages: "publish_issue_no_images"
        case .invalidImage: "publish_issue_invalid_image"
        case .imageCountExceeded: "publish_issue_too_many_images"
        case .totalSizeExceeded: "publish_issue_total_size"
        case .titleEmpty: "publish_issue_title_empty"
        case .titleTooLong: "publish_issue_title_long"
        case .captionTooLong: "publish_issue_caption_long"
        case .noTags: "publish_issue_no_tags"
        case .tooManyTags: "publish_issue_too_many_tags"
        case .guidelinesNotAcknowledged: "publish_issue_guidelines"
        }
    }

    var scrollAnchor: String {
        switch self {
        case .noImages, .invalidImage, .imageCountExceeded, .totalSizeExceeded: "publish-zone-artwork"
        case .titleEmpty, .titleTooLong: "publish-field-title"
        case .captionTooLong: "publish-field-caption"
        case .noTags, .tooManyTags: "publish-field-tags"
        case .guidelinesNotAcknowledged: "publish-zone-guidelines"
        }
    }
}

enum PublishInfoTopic: String, Identifiable, Hashable, Sendable {
    case guidelines
    case workType
    case ageRating
    case sexualContent
    case aiGenerated
    case citationWork
    case userEvent
    var id: String { rawValue }
}

enum PublishDockButtonStyle: Equatable, Sendable {
    case active
    case destructive
    case pending

    static func resolve(isReadyToPublish: Bool, hasIssues: Bool) -> Self {
        if isReadyToPublish { return .active }
        if hasIssues { return .destructive }
        return .pending
    }
}

enum PublishStage: Equatable, Sendable {
    case editing
    case preparing(current: Int, total: Int)
    case uploading(sentBytes: Int64, totalBytes: Int64, percent: Int)
    case processing(convertKey: String, attempt: Int, elapsedSeconds: Int)
    case succeeded(illustId: Int64, illust: Illust?)
    case failed(message: String)

    var isInFlight: Bool {
        switch self {
        case .preparing, .uploading, .processing: true
        default: false
        }
    }

    var isOverlayVisible: Bool {
        switch self {
        case .preparing, .uploading, .processing, .succeeded: true
        case .editing, .failed: false
        }
    }
}

// MARK: - Media, Tag & Draft Data Models

struct PublishMediaItem: Identifiable, Codable, Hashable, Sendable {
    let id: String
    /// Local file path (relative or absolute path string stored inside the app's PublishDrafts directory).
    let filePath: String
    /// Stable dedupe token (e.g. Photos asset identifier or SHA-256 prefix) to skip duplicate picks.
    let sourceKey: String
    let displayName: String
    let mimeType: String
    let sizeBytes: Int64
    let width: Int
    let height: Int
    /// Non-nil (e.g. `"JPG"`) when source is WebP/HEIC/BMP and will be transcoded on upload.
    let willTranscodeTo: String?
    let error: PublishMediaError?

    var isValid: Bool { error == nil && sizeBytes > 0 }

    var fileURL: URL { URL(fileURLWithPath: filePath) }

    var shortFormatLabel: String {
        if let transcode = willTranscodeTo, !transcode.isEmpty { return transcode.uppercased() }
        switch mimeType.lowercased() {
        case "image/png": return "PNG"
        case "image/gif": return "GIF"
        case "image/jpeg", "image/jpg": return "JPG"
        default:
            if let slash = mimeType.lastIndex(of: "/") {
                let sub = mimeType[mimeType.index(after: slash)...].uppercased()
                if !sub.isEmpty { return String(sub) }
            }
            return "IMG"
        }
    }

    func withError(_ newError: PublishMediaError?) -> Self {
        Self(
            id: id, filePath: filePath, sourceKey: sourceKey, displayName: displayName,
            mimeType: mimeType, sizeBytes: sizeBytes, width: width, height: height,
            willTranscodeTo: willTranscodeTo, error: newError
        )
    }
}

struct PublishTagItem: Identifiable, Codable, Hashable, Sendable {
    let name: String
    let translatedName: String?
    let workCount: Int?

    var id: String { name.lowercased() }

    init(name: String, translatedName: String? = nil, workCount: Int? = nil) {
        self.name = name
        let cleanTr = translatedName?.trimmingCharacters(in: .whitespacesAndNewlines)
        if let cleanTr, !cleanTr.isEmpty, cleanTr != name {
            self.translatedName = cleanTr
        } else {
            self.translatedName = nil
        }
        self.workCount = (workCount ?? -1) >= 0 ? workCount : nil
    }
}

struct PublishDraftData: Codable, Hashable, Sendable {
    var media: [PublishMediaItem] = []
    var title: String = ""
    var caption: String = ""
    var tags: [PublishTagItem] = []
    var workType: PublishWorkType = .illust
    var ageRating: PublishAgeRating = .allAges
    var sfwSexualContent: PublishSexualContent = .none
    var aiType: PublishAiType = .human
    var visibility: PublishVisibility = .public
    var commentsEnabled: Bool = true
    var allowCitationWork: Bool = true
    var allowOthersEditTags: Bool = true
    var isUserEvent: Bool = false
    var guidelinesAcknowledged: Bool = false

    var isSexualContentLockedByRating: Bool { ageRating != .allAges }

    var effectiveSexualContent: PublishSexualContent {
        ageRating == .allAges ? sfwSexualContent : .contains
    }

    var totalSizeBytes: Int64 {
        media.reduce(0) { $0 + max(0, $1.sizeBytes) }
    }

    var hasMeaningfulContent: Bool {
        !media.isEmpty ||
        !title.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !caption.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ||
        !tags.isEmpty
    }

    /// Preview display tags matching `PublishArtworkPreviewMapper.displayTags`:
    /// auto-prepends `"R-18"` / `"R-18G"` when age rating is restricted and not already present.
    var displayPreviewTags: [PublishTagItem] {
        var result = tags
        let autoTag: String? = switch ageRating {
        case .allAges: nil
        case .r18: "R-18"
        case .r18g: "R-18G"
        }
        if let autoTag, !result.contains(where: { $0.name.caseInsensitiveCompare(autoTag) == .orderedSame }) {
            result.insert(PublishTagItem(name: autoTag), at: 0)
        }
        return result
    }
}

// MARK: - Normalization, Validation & Strict Form Fields (1:1 Android)

enum PublishTagNormalizer {
    static func normalize(_ raw: String) -> String {
        let collapsed = raw
            .replacingOccurrences(of: "\r", with: " ")
            .replacingOccurrences(of: "\n", with: " ")
            .trimmingCharacters(in: .whitespacesAndNewlines)
        var stripped = collapsed
        while stripped.hasPrefix("#") || stripped.hasPrefix("＃") {
            stripped.removeFirst()
        }
        return stripped.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    static func deduplicate(_ items: [PublishTagItem]) -> [PublishTagItem] {
        var seen = Set<String>()
        var result: [PublishTagItem] = []
        for item in items {
            let norm = normalize(item.name)
            guard !norm.isEmpty else { continue }
            let key = norm.lowercased()
            if seen.insert(key).inserted {
                result.append(PublishTagItem(name: norm, translatedName: item.translatedName, workCount: item.workCount))
            }
        }
        return result
    }
}

enum PublishValidator {
    /// Checked in the exact Android `PublishValidator.validate` order.
    static func validate(_ draft: PublishDraftData) -> [PublishValidationIssue] {
        var issues: [PublishValidationIssue] = []
        if draft.media.isEmpty {
            issues.append(.noImages)
        } else {
            if draft.media.contains(where: { !$0.isValid }) {
                issues.append(.invalidImage)
            }
            if draft.media.count > PublishLimits.maxImages {
                issues.append(.imageCountExceeded)
            }
            if draft.totalSizeBytes > PublishLimits.maxTotalBytes {
                issues.append(.totalSizeExceeded)
            }
        }

        let trimmedTitle = draft.title.trimmingCharacters(in: .whitespacesAndNewlines)
        if trimmedTitle.isEmpty {
            issues.append(.titleEmpty)
        } else if trimmedTitle.count > PublishLimits.maxTitleLength {
            issues.append(.titleTooLong)
        }

        if draft.caption.count > PublishLimits.maxCaptionLength {
            issues.append(.captionTooLong)
        }

        if draft.tags.isEmpty {
            issues.append(.noTags)
        } else if draft.tags.count > PublishLimits.maxTags {
            issues.append(.tooManyTags)
        }

        if !draft.guidelinesAcknowledged {
            issues.append(.guidelinesNotAcknowledged)
        }
        return issues
    }
}

enum PublishFormFields {
    /// Strict ordered list of text multipart fields matching Android `PublishFormFields.buildTextFields` 1:1.
    static func buildTextFields(from draft: PublishDraftData) -> [(name: String, value: String)] {
        var fields: [(String, String)] = [
            ("type", draft.workType.apiValue),
            ("title", draft.title.trimmingCharacters(in: .whitespacesAndNewlines)),
            ("caption", draft.caption),
            ("visibility_scope", draft.visibility.apiValue),
            ("x_restrict", draft.ageRating.apiValue),
            ("is_sexual", draft.effectiveSexualContent.apiValue),
            ("illust_ai_type", draft.aiType.apiValue),
            ("comment_access_control", draft.commentsEnabled ? "0" : "1"),
            ("is_allow_citation_work", draft.allowCitationWork ? "true" : "false"),
            ("tag_full_lock", draft.allowOthersEditTags ? "0" : "1"),
            ("is_user_event", draft.isUserEvent ? "true" : "false"),
        ]
        for tag in draft.tags {
            let norm = PublishTagNormalizer.normalize(tag.name)
            if !norm.isEmpty {
                fields.append(("tags[]", norm))
            }
        }
        return fields
    }
}

// MARK: - Per-UID Draft Persistence (1:1 PublishDraftCodec + MMKV semantics)

final class PublishDraftStore: Sendable {
    static let shared = PublishDraftStore()

    private let defaultsSuiteName: String?

    init(suiteName: String? = nil) {
        self.defaultsSuiteName = suiteName
    }

    private var defaults: UserDefaults {
        if let suite = defaultsSuiteName, let d = UserDefaults(suiteName: suite) { return d }
        return .standard
    }

    private func draftKey(_ uid: Int64) -> String { "publish_illust_draft_v1_\(uid)" }
    private func guidelinesKey(_ uid: Int64) -> String { "publish_illust_guidelines_ack_v1_\(uid)" }

    func isGuidelinesAcknowledged(uid: Int64) -> Bool {
        guard uid > 0 else { return false }
        return defaults.bool(forKey: guidelinesKey(uid))
    }

    func markGuidelinesAcknowledged(uid: Int64, acknowledged: Bool = true) {
        guard uid > 0 else { return }
        defaults.set(acknowledged, forKey: guidelinesKey(uid))
    }

    func hasSavedDraft(uid: Int64) -> Bool {
        guard uid > 0 else { return false }
        guard let draft = loadDraft(uid: uid) else { return false }
        return draft.hasMeaningfulContent
    }

    func saveDraft(_ draft: PublishDraftData, uid: Int64) {
        guard uid > 0 else { return }
        if !draft.hasMeaningfulContent {
            clearDraft(uid: uid)
            return
        }
        if let data = try? JSONEncoder().encode(draft) {
            defaults.set(data, forKey: draftKey(uid))
        }
    }

    func loadDraft(uid: Int64) -> PublishDraftData? {
        guard uid > 0, let data = defaults.data(forKey: draftKey(uid)) else { return nil }
        return try? JSONDecoder().decode(PublishDraftData.self, from: data)
    }

    func clearDraft(uid: Int64) {
        guard uid > 0 else { return }
        defaults.removeObject(forKey: draftKey(uid))
    }
}

// MARK: - Formatting Helpers

enum PublishFormat {
    static func byteSize(_ bytes: Int64) -> String {
        let safe = max(0, bytes)
        let locale = Locale(identifier: "en_US_POSIX")
        if safe >= 1_048_576 {
            return String(format: "%.1f MB", locale: locale, Double(safe) / 1_048_576.0)
        }
        if safe >= 1024 {
            return String(format: "%.0f KB", locale: locale, Double(safe) / 1024.0)
        }
        return "\(safe) B"
    }

    static func tagWorkCount(_ count: Int) -> String {
        ArtistHubRules.formatCompactBookmark(Double(max(0, count)))
    }
}
