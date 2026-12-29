import CryptoKit
import Foundation

// MARK: - Upload Payload Sanitization & Viewer-State Extraction (1:1 port of HistoryUploadPayload.kt)

let historyInvalidPayloadKey = "invalid_payload_key"

enum HistoryUploadPayload: Equatable, Sendable {
    case cleaned(String?)
    case rejected(String)
}

private let historyViewerStateKeys: Set<String> = ["is_bookmarked", "is_followed", "is_muted"]

/// Extracts per-viewer interactive flags (`is_bookmarked`, `is_followed`, `is_muted`)
/// at the root and under `user`, matching Android `extractHistoryViewerState`.
func extractHistoryViewerState(_ payload: [String: Any]?) -> [String: Any]? {
    guard let payload else { return nil }
    var out: [String: Any] = [:]
    for key in historyViewerStateKeys {
        if let value = payload[key], isJSONPrimitive(value) {
            out[key] = value
        }
    }
    if let user = payload["user"] as? [String: Any] {
        var userState: [String: Any] = [:]
        for key in historyViewerStateKeys {
            if let value = user[key], isJSONPrimitive(value) {
                userState[key] = value
            }
        }
        if !userState.isEmpty {
            out["user"] = userState
        }
    }
    return out.isEmpty ? nil : out
}

/// Sanitizes NUL bytes and unpaired surrogates across all keys and strings inside a
/// JSON object snapshot. Rejects objects where key sanitization causes a key collision.
func cleanHistoryUploadPayload(_ raw: String?, omitViewerState: Bool = false) -> HistoryUploadPayload {
    guard let raw else { return .cleaned(nil) }
    guard let data = raw.data(using: .utf8),
          let parsed = try? JSONSerialization.jsonObject(with: data, options: []),
          let object = parsed as? [String: Any] else {
        return .cleaned(nil)
    }

    guard let cleaned = sanitizeJSONObject(object, omitViewerState: omitViewerState, depth: 0) else {
        return .rejected(historyInvalidPayloadKey)
    }
    guard JSONSerialization.isValidJSONObject(cleaned),
          let outData = try? JSONSerialization.data(withJSONObject: cleaned, options: [.sortedKeys]),
          let outString = String(data: outData, encoding: .utf8) else {
        return .rejected("payload_too_complex")
    }
    return .cleaned(outString)
}

/// Strips NUL (`\u{0000}`) and replaces unpaired UTF-16 surrogates with U+FFFD,
/// matching Android `sanitizeHistoryText`.
func sanitizeHistoryText(_ text: String) -> String {
    let withoutNul = text.replacingOccurrences(of: "\u{0000}", with: "")
    let units = Array(withoutNul.utf16)
    let hasSurrogate = units.contains { (0xD800...0xDFFF).contains($0) }
    guard hasSurrogate else { return withoutNul }

    var fixed: [UInt16] = []
    fixed.reserveCapacity(units.count)
    for index in units.indices {
        let code = units[index]
        if (0xD800...0xDBFF).contains(code) {
            let nextIsLow = index + 1 < units.count && (0xDC00...0xDFFF).contains(units[index + 1])
            fixed.append(nextIsLow ? code : 0xFFFD)
        } else if (0xDC00...0xDFFF).contains(code) {
            let prevIsHigh = index > 0 && (0xD800...0xDBFF).contains(units[index - 1])
            fixed.append(prevIsHigh ? code : 0xFFFD)
        } else {
            fixed.append(code)
        }
    }
    return String(decoding: fixed, as: UTF16.self)
}

private func isJSONPrimitive(_ value: Any) -> Bool {
    value is String || value is NSNumber
}

private func sanitizeJSONObject(_ object: [String: Any], omitViewerState: Bool, depth: Int) -> [String: Any]? {
    guard depth < 128 else { return nil }
    var clean: [String: Any] = [:]
    clean.reserveCapacity(object.count)
    // Deterministic key order so collision behavior is independent of Dictionary hash seed.
    for key in object.keys.sorted() {
        let cleanKey = sanitizeHistoryText(key)
        if omitViewerState && historyViewerStateKeys.contains(cleanKey) { continue }
        if clean[cleanKey] != nil { return nil }
        guard let value = sanitizeJSONValue(object[key]!, omitViewerState: omitViewerState, depth: depth + 1) else {
            return nil
        }
        clean[cleanKey] = value
    }
    return clean
}

private func sanitizeJSONValue(_ value: Any, omitViewerState: Bool, depth: Int) -> Any? {
    guard depth < 128 else { return nil }
    if let dict = value as? [String: Any] {
        return sanitizeJSONObject(dict, omitViewerState: omitViewerState, depth: depth)
    }
    if let array = value as? [Any] {
        var result: [Any] = []
        result.reserveCapacity(array.count)
        for element in array {
            guard let cleanElement = sanitizeJSONValue(element, omitViewerState: omitViewerState, depth: depth + 1) else {
                return nil
            }
            result.append(cleanElement)
        }
        return result
    }
    if let text = value as? String {
        return sanitizeHistoryText(text)
    }
    return value
}

// MARK: - Work Metadata Precheck & Digest (1:1 port of HistoryWorkMetadata.kt)

struct HistoryWorkMetaHint: Codable, Equatable, Sendable {
    let xRestrict: Int64?
    let digest: String?

    enum CodingKeys: String, CodingKey {
        case xRestrict = "x_restrict"
        case digest
    }

    var jsonObject: [String: Any] {
        var dict: [String: Any] = [:]
        if let xRestrict { dict["x_restrict"] = xRestrict }
        if let digest { dict["digest"] = digest }
        return dict
    }
}

struct HistoryWorkMetaCheckResult: Decodable, Equatable, Sendable {
    let ok: Bool?
    let needMeta: Bool?
}

struct HistoryWorkMetaSubmitResult: Decodable, Equatable, Sendable {
    let ok: Bool?
}

struct HistoryDeadLetter: Codable, Equatable, Sendable {
    let viewerUid: Int64
    let operationId: String
    let op: String
    let targetType: String?
    let targetId: Int64?
    let viewedAt: Int64?
    let stage: String
    let error: String
    let rejectedAt: Int64
}

struct HistoryWorkMetaTask: Codable, Equatable, Sendable {
    let viewerUid: Int64
    let targetType: String
    let targetId: Int64
    let operationId: String
    let createdAt: Date
    let viewedAt: Int64
    let payload: String
    var needsSubmit: Bool = false

    var compositeKey: String { "\(targetType):\(targetId)" }
}

enum HistoryWorkMetadata {
    static let maxSafeInteger: Int64 = 9_007_199_254_740_991
    private static let targetTypes: Set<String> = ["illust", "manga", "novel", "user"]
    private static let hexChars = Array("0123456789abcdef")

    static func snapshot(targetType: String?, targetId: Int64?, rawPayload: String?) -> String? {
        guard let targetType, targetTypes.contains(targetType),
              let targetId, targetId >= 1, targetId <= maxSafeInteger else {
            return nil
        }
        guard case .cleaned(let json?) = cleanHistoryUploadPayload(rawPayload, omitViewerState: true),
              let data = json.data(using: .utf8),
              let work = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any] else {
            return nil
        }
        guard let parsedId = parseExactID(work["id"]), parsedId == targetId else {
            return nil
        }
        return json
    }

    static func hint(targetType: String, work: [String: Any]) -> HistoryWorkMetaHint? {
        let restrict = nonnegativeInteger(work["x_restrict"], defaultValue: 0)
        let ai = (targetType == "illust" || targetType == "manga")
            ? nonnegativeInteger(work["illust_ai_type"], defaultValue: 0)
            : 0
        let rawPages = nonnegativeInteger(work["page_count"], defaultValue: 1)
        let pages = rawPages.map { $0 == 0 ? 1 : $0 }
        let author = authorId(work)

        let digest: String?
        if let restrict, let ai, let pages, let author {
            let title = (work["title"] as? String) ?? ""
            let canonical = "[\(jsString(title)),\(author),\(restrict),\(ai),\(pages)]"
            let hash = SHA256.hash(data: Data(canonical.utf8))
            var hex = ""
            hex.reserveCapacity(8)
            for byte in hash.prefix(4) {
                hex.append(hexChars[Int(byte >> 4)])
                hex.append(hexChars[Int(byte & 0x0F)])
            }
            digest = hex
        } else {
            digest = nil
        }
        if restrict == nil && digest == nil { return nil }
        return HistoryWorkMetaHint(xRestrict: restrict, digest: digest)
    }

    private static func parseExactID(_ raw: Any?) -> Int64? {
        guard let raw else { return nil }
        if let number = raw as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() { return nil }
            let double = number.doubleValue
            guard double.isFinite, double.rounded(.towardZero) == double,
                  abs(double) <= Double(maxSafeInteger) else { return nil }
            return Int64(double)
        }
        if let text = raw as? String {
            return Int64(text)
        }
        return nil
    }

    private static func nonnegativeInteger(_ raw: Any?, defaultValue: Int64) -> Int64? {
        guard let number = raw as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID() else {
            return defaultValue
        }
        let value = number.doubleValue
        if !value.isFinite || value < 0 || value.truncatingRemainder(dividingBy: 1.0) != 0 {
            return defaultValue
        }
        guard value <= Double(maxSafeInteger) else { return nil }
        return Int64(value)
    }

    private static func authorId(_ work: [String: Any]) -> Int64? {
        guard let user = work["user"] as? [String: Any], let id = user["id"] else { return 0 }
        if id is NSNull { return 0 }
        if let number = id as? NSNumber {
            if CFGetTypeID(number) == CFBooleanGetTypeID() {
                return number.boolValue ? 1 : 0
            }
            let double = number.doubleValue
            return (double.isFinite && abs(double) <= Double(maxSafeInteger) && double.truncatingRemainder(dividingBy: 1.0) == 0)
                ? Int64(double) : 0
        }
        if let rawText = id as? String {
            let trimmed = rawText.trimmingCharacters(in: CharacterSet.whitespacesAndNewlines.union(CharacterSet(charactersIn: "\u{FEFF}")))
            if trimmed.isEmpty { return 0 }
            let lowered = trimmed.lowercased()
            let parsed: Double?
            if lowered.hasPrefix("0x") {
                parsed = Int64(lowered.dropFirst(2), radix: 16).map(Double.init)
            } else if lowered.hasPrefix("0b") {
                parsed = Int64(lowered.dropFirst(2), radix: 2).map(Double.init)
            } else if lowered.hasPrefix("0o") {
                parsed = Int64(lowered.dropFirst(2), radix: 8).map(Double.init)
            } else {
                parsed = Double(trimmed)
            }
            guard let number = parsed, number.isFinite,
                  abs(number) <= Double(maxSafeInteger),
                  number.truncatingRemainder(dividingBy: 1.0) == 0 else {
                return 0
            }
            return Int64(number)
        }
        return nil
    }

    private static func jsString(_ value: String) -> String {
        var out = "\""
        out.reserveCapacity(value.count + 2)
        for scalar in value.unicodeScalars {
            switch scalar.value {
            case 0x22: out += "\\\""
            case 0x5C: out += "\\\\"
            case 0x08: out += "\\b"
            case 0x09: out += "\\t"
            case 0x0A: out += "\\n"
            case 0x0C: out += "\\f"
            case 0x0D: out += "\\r"
            case 0x00...0x1F:
                let byte = Int(scalar.value)
                out += "\\u00"
                out.append(hexChars[byte >> 4])
                out.append(hexChars[byte & 0x0F])
            default:
                out.unicodeScalars.append(scalar)
            }
        }
        out += "\""
        return out
    }
}
