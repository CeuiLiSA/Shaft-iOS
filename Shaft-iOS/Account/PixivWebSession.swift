import CryptoKit
import Observation
import SwiftUI
import UIKit
import WebKit

// MARK: - Pixiv Web URL Constants

enum PixivWebURLs {
    static let webOrigin = "https://www.pixiv.net"
    static let webHome = "https://www.pixiv.net/"
    static let accountsOrigin = "https://accounts.pixiv.net"
    static let login = "https://accounts.pixiv.net/login"

    static let webHomeURL = URL(string: webHome)!
    static let loginURL = URL(string: login)!

    /// Matches `https://www.pixiv.net` by host/scheme rather than substring
    /// so `accounts.pixiv.net/login?return_to=https%3A%2F%2Fwww.pixiv.net…` is
    /// never misclassified as having landed on the home page.
    static func isPixivWebURL(_ url: String?) -> Bool {
        guard let normalized = WebLoginRedirectGuard.normalizeURL(url) else { return false }
        return normalized == webOrigin || normalized.hasPrefix(webHome)
    }

    static func isPixivDomainHost(_ host: String) -> Bool {
        let lower = host.trimmingCharacters(in: CharacterSet(charactersIn: ".")).lowercased()
        return lower == "pixiv.net" || lower.hasSuffix(".pixiv.net")
    }
}

// MARK: - Redirect Loop Guard (1:1 port of WebLoginRedirectGuard)

final class WebLoginRedirectGuard {
    static let defaultWindowMs: Int64 = 10_000
    static let defaultSameURLThreshold: Int = 4
    static let defaultTotalRedirectThreshold: Int = 10

    private struct NavEvent {
        let timestampMs: Int64
        let normalizedURL: String
    }

    private let windowMs: Int64
    private let sameURLThreshold: Int
    private let totalRedirectThreshold: Int
    private var history: [NavEvent] = []
    private var triggered = false

    init(
        windowMs: Int64 = defaultWindowMs,
        sameURLThreshold: Int = defaultSameURLThreshold,
        totalRedirectThreshold: Int = defaultTotalRedirectThreshold
    ) {
        self.windowMs = windowMs
        self.sameURLThreshold = sameURLThreshold
        self.totalRedirectThreshold = totalRedirectThreshold
    }

    @discardableResult
    func recordNavigation(_ url: String?, nowMs: Int64 = WebLoginRedirectGuard.monotonicNowMs()) -> Bool {
        guard !triggered, let normalized = Self.normalizeURL(url) else { return false }
        let cutoff = nowMs - windowMs
        history.removeAll { $0.timestampMs < cutoff }
        history.append(NavEvent(timestampMs: nowMs, normalizedURL: normalized))

        let sameCount = history.reduce(into: 0) { count, event in
            if event.normalizedURL == normalized { count += 1 }
        }
        if sameCount >= sameURLThreshold || history.count >= totalRedirectThreshold {
            triggered = true
            return true
        }
        return false
    }

    func reset() {
        history.removeAll()
        triggered = false
    }

    static func monotonicNowMs() -> Int64 {
        Int64((ProcessInfo.processInfo.systemUptime * 1000).rounded(.towardZero))
    }

    static func normalizeURL(_ url: String?) -> String? {
        guard let raw = url?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else {
            return nil
        }
        let loweredPrefix = raw.lowercased()
        if loweredPrefix.hasPrefix("about:") ||
            loweredPrefix.hasPrefix("data:") ||
            loweredPrefix.hasPrefix("javascript:") {
            return nil
        }
        if let components = URLComponents(string: raw),
           let scheme = components.scheme?.lowercased(),
           (scheme == "http" || scheme == "https"),
           let host = components.host?.lowercased(), !host.isEmpty {
            var path = components.percentEncodedPath
            while path.hasSuffix("/") { path.removeLast() }
            return "\(scheme)://\(host)\(path)"
        }
        var stripped = raw.split(separator: "#", maxSplits: 1).first.map(String.init) ?? raw
        stripped = stripped.split(separator: "?", maxSplits: 1).first.map(String.init) ?? stripped
        while stripped.hasSuffix("/") { stripped.removeLast() }
        let lower = stripped.lowercased()
        return (lower.hasPrefix("http://") || lower.hasPrefix("https://")) ? lower : nil
    }
}

// MARK: - Cookie Normalization, Session Matching & Auth Error Classification

enum PixivWebSessionUtils {
    /// Upstream `SessionManager.LOGGED_IN_SESSION_VALUE`: `<uid>_<hash>`.
    static func isLoggedInSessionValue(_ value: String) -> Bool {
        guard let underscore = value.firstIndex(of: "_"),
              underscore > value.startIndex,
              value.index(after: underscore) < value.endIndex else {
            return false
        }
        return value[..<underscore].allSatisfy(\.isASCII) &&
            value[..<underscore].allSatisfy(\.isNumber)
    }

    /// Deduplicates cookies while preserving the logged-in `PHPSESSID` against
    /// anonymous `PHPSESSID` overrides (1:1 with `SessionManager.normalizeWebCookie`).
    static func normalizeWebCookie(_ raw: String?) -> String {
        guard let raw, !raw.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return "" }
        var order: [String] = []
        var byName: [String: String] = [:]
        for part in raw.split(separator: ";") {
            let pair = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard let eq = pair.firstIndex(of: "=") else { continue }
            let name = pair[..<eq].trimmingCharacters(in: .whitespacesAndNewlines)
            guard !name.isEmpty else { continue }
            let value = String(pair[pair.index(after: eq)...])
            if name == "PHPSESSID",
               let existing = byName[name],
               isLoggedInSessionValue(existing),
               !isLoggedInSessionValue(value) {
                continue
            }
            if byName[name] == nil {
                order.append(name)
            }
            byName[name] = value
        }
        return order.compactMap { name in
            byName[name].map { "\(name)=\($0)" }
        }.joined(separator: "; ")
    }

    static func sessionOf(cookie: String?) -> String? {
        normalizeWebCookie(cookie)
            .split(separator: ";")
            .map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }
            .first { $0.hasPrefix("PHPSESSID=") }
            .map { String($0.dropFirst("PHPSESSID=".count)) }
    }

    static func isLoggedInWebCookie(_ cookie: String?) -> Bool {
        guard let session = sessionOf(cookie: cookie) else { return false }
        return isLoggedInSessionValue(session)
    }

    static func matchesAccount(cookie: String?, appUid: Int64) -> Bool {
        guard appUid > 0, let session = sessionOf(cookie: cookie),
              isLoggedInSessionValue(session),
              let underscore = session.firstIndex(of: "_"),
              let webUid = Int64(session[..<underscore]) else {
            return false
        }
        return webUid == appUid
    }

    /// Compares only `PHPSESSID`, avoiding false session-change triggers from
    /// Cloudflare or analytics cookies updated during page load (`8bbacce69`).
    static func isSameSession(_ first: String?, _ second: String?) -> Bool {
        guard let a = sessionOf(cookie: first), let b = sessionOf(cookie: second) else { return false }
        return a == b
    }

    static func parseCookieNames(_ cookieHeader: String?) -> [String] {
        var seen = Set<String>()
        var out: [String] = []
        for part in (cookieHeader ?? "").split(separator: ";") {
            let name = part.split(separator: "=", maxSplits: 1).first?
                .trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
            if !name.isEmpty, seen.insert(name).inserted {
                out.append(name)
            }
        }
        return out
    }

    static func cookieFingerprint(_ cookie: String) -> String {
        let normalized = normalizeWebCookie(cookie)
        let digest = SHA256.hash(data: Data(normalized.utf8))
        return digest.map { String(format: "%02x", $0) }.joined()
    }

    static func isValidCsrfToken(_ token: String?) -> Bool {
        guard let token, token.count == 32 else { return false }
        return token.allSatisfy { ch in
            (ch >= "0" && ch <= "9") || (ch >= "a" && ch <= "f")
        }
    }

    static func isUnauthenticatedWebMessage(_ message: String?) -> Bool {
        guard let message, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return false
        }
        return message.contains("不正确的请求") ||
            message.contains("不正なリクエスト") ||
            message.contains("Invalid request") ||
            message.contains("出现了未知错误") ||
            message.contains("エラーが発生しました") ||
            message.localizedCaseInsensitiveContains("Unknown error")
    }

    static func isUnauthenticatedWebResponse(
        statusCode: Int,
        body: Data,
        setCookieHeader: String? = nil
    ) -> Bool {
        struct Envelope: Decodable {
            let error: Bool?
            let message: String?
        }
        let raw = String(data: body, encoding: .utf8) ?? ""
        let envelope = try? JSONDecoder().decode(Envelope.self, from: body)
        if (200..<300).contains(statusCode) {
            return envelope?.error == true && isUnauthenticatedWebMessage(envelope?.message)
        }
        guard statusCode == 400 || statusCode == 401 else { return false }
        let hasErrorFlag = envelope?.error == true ||
            raw.contains("\"error\":true") || raw.contains("\"error\": true")
        guard hasErrorFlag else { return false }
        let msg = envelope?.message ?? ""
        switch statusCode {
        case 400:
            return msg.contains("不正确的请求") || msg.contains("不正なリクエスト") ||
                msg.contains("Invalid request") || raw.contains("不正确的请求") ||
                raw.contains("\\u4e0d\\u6b63\\u786e\\u7684\\u8bf7\\u6c42")
        case 401:
            return msg.contains("出现了未知错误") || msg.contains("エラーが発生しました") ||
                msg.localizedCaseInsensitiveContains("Unknown error") ||
                raw.contains("出现了未知错误") ||
                raw.contains("\\u51fa\\u73b0\\u4e86\\u672a\\u77e5\\u9519\\u8bef") ||
                (setCookieHeader?.contains("PHPSESSID=deleted") == true)
        default:
            return false
        }
    }
}

// MARK: - Domain-Scoped WKWebsiteDataStore Cleanup

@MainActor
enum PixivWebDataCleaner {
    /// Clears only `pixiv.net` / `*.pixiv.net` cookies and site storage so
    /// unrelated sites sharing `WKWebsiteDataStore.default()` (such as FANBOX)
    /// are never disturbed (`9f38c039c`, `72d43f4f8`, `e7d03caf5`, `9cc72ac67`).
    static func clearPixivCookiesAndSiteData() async {
        let store = WKWebsiteDataStore.default()
        let cookies = await withCheckedContinuation { (continuation: CheckedContinuation<[HTTPCookie], Never>) in
            store.httpCookieStore.getAllCookies { continuation.resume(returning: $0) }
        }
        let pixivCookies = cookies.filter { PixivWebURLs.isPixivDomainHost($0.domain) }
        for cookie in pixivCookies {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.httpCookieStore.delete(cookie) { continuation.resume() }
            }
        }

        let types: Set<String> = [
            WKWebsiteDataTypeCookies,
            WKWebsiteDataTypeLocalStorage,
            WKWebsiteDataTypeSessionStorage,
            WKWebsiteDataTypeIndexedDBDatabases,
            WKWebsiteDataTypeWebSQLDatabases,
            WKWebsiteDataTypeServiceWorkerRegistrations,
        ]
        let records = await withCheckedContinuation { (continuation: CheckedContinuation<[WKWebsiteDataRecord], Never>) in
            store.fetchDataRecords(ofTypes: types) { continuation.resume(returning: $0) }
        }
        let pixivRecords = records.filter { PixivWebURLs.isPixivDomainHost($0.displayName) }
        if !pixivRecords.isEmpty {
            await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
                store.removeData(ofTypes: types, for: pixivRecords) { continuation.resume() }
            }
        }
    }

    /// Full browser wipe — only invoked when the user confirms clearing all
    /// built-in browser data to break an infinite redirect loop (`62477ab10`).
    static func clearAllWebViewCookiesAndSiteData() async {
        let store = WKWebsiteDataStore.default()
        let allTypes = WKWebsiteDataStore.allWebsiteDataTypes()
        await withCheckedContinuation { (continuation: CheckedContinuation<Void, Never>) in
            store.removeData(ofTypes: allTypes, modifiedSince: .distantPast) { continuation.resume() }
        }
    }
}

// MARK: - PixivWebSessionManager (1:1 port of WebSessionManager)

@MainActor
@Observable
final class PixivWebSessionManager {
    enum StoredStatus: Int {
        case unknown = 0
        case success = 1
        case failed = 2
    }

    enum CheckResult: Equatable, Sendable {
        case success
        case expired
        case unavailable
        case stale
    }

    enum BadgeState: Equatable {
        case notLoggedIn
        case checking
        case valid
        case checkFailed
        case expired
    }

    static let shared = PixivWebSessionManager()
    private static let recentSuccessTTL: TimeInterval = 3600

    private let defaults: UserDefaults
    /// Injectable current-account provider so stale checks never mutate state after logout/switch.
    var currentUidProvider: @MainActor () -> Int64
    /// Injectable verifier for unit tests; defaults to live `/ajax/user/{uid}?full=1`.
    var verifier: @Sendable (Int64, String) async -> CheckResult

    private(set) var revision = 0

    init(
        defaults: UserDefaults = .standard,
        currentUidProvider: (@MainActor () -> Int64)? = nil,
        verifier: (@Sendable (Int64, String) async -> CheckResult)? = nil
    ) {
        self.defaults = defaults
        self.currentUidProvider = currentUidProvider ?? { KeychainTokenStore.shared.load()?.user?.id ?? 0 }
        self.verifier = verifier ?? Self.liveVerify
    }

    private func cookieKey(_ uid: Int64) -> String { "web_session_cookie_\(uid)" }
    private func csrfKey(_ uid: Int64) -> String { "web_session_csrf_\(uid)" }
    private func statusKey(_ uid: Int64) -> String { "web_session_status_\(uid)" }
    private func lastSuccessKey(_ uid: Int64) -> String { "web_session_last_success_\(uid)" }
    private func lastFailKey(_ uid: Int64) -> String { "web_session_last_fail_\(uid)" }
    private func successFingerprintKey(_ uid: Int64) -> String { "web_session_success_fp_\(uid)" }

    func storedCookie(for uid: Int64) -> String {
        guard uid > 0 else { return "" }
        return PixivWebSessionUtils.normalizeWebCookie(defaults.string(forKey: cookieKey(uid)))
    }

    func saveCookie(_ raw: String, for uid: Int64) {
        guard uid > 0 else { return }
        let normalized = PixivWebSessionUtils.normalizeWebCookie(raw)
        defaults.set(normalized, forKey: cookieKey(uid))
        defaults.removeObject(forKey: csrfKey(uid))
        revision += 1
    }

    func clearStoredCookie(for uid: Int64, onlyIfMatching rejectedCookie: String? = nil) {
        guard uid > 0 else { return }
        let current = storedCookie(for: uid)
        if let rejectedCookie, !PixivWebSessionUtils.isSameSession(current, rejectedCookie) {
            return
        }
        defaults.removeObject(forKey: cookieKey(uid))
        defaults.removeObject(forKey: csrfKey(uid))
        revision += 1
    }

    func csrfToken(for uid: Int64) -> String? {
        guard uid > 0 else { return nil }
        return defaults.string(forKey: csrfKey(uid))
    }

    func saveCsrfToken(_ token: String, for uid: Int64) {
        guard uid > 0, PixivWebSessionUtils.isValidCsrfToken(token) else { return }
        defaults.set(token, forKey: csrfKey(uid))
        revision += 1
    }

    func status(for uid: Int64) -> StoredStatus {
        guard uid > 0 else { return .unknown }
        return StoredStatus(rawValue: defaults.integer(forKey: statusKey(uid))) ?? .unknown
    }

    func hasMatchingStoredCookie(for uid: Int64) -> Bool {
        PixivWebSessionUtils.matchesAccount(cookie: storedCookie(for: uid), appUid: uid)
    }

    func hasRecentSuccess(for uid: Int64, cookie: String? = nil, now: Date = .now) -> Bool {
        guard uid > 0, status(for: uid) == .success else { return false }
        let activeCookie = cookie.map(PixivWebSessionUtils.normalizeWebCookie) ?? storedCookie(for: uid)
        guard PixivWebSessionUtils.matchesAccount(cookie: activeCookie, appUid: uid) else { return false }
        let savedFp = defaults.string(forKey: successFingerprintKey(uid)) ?? ""
        guard !savedFp.isEmpty, savedFp == PixivWebSessionUtils.cookieFingerprint(activeCookie) else {
            return false
        }
        let last = defaults.double(forKey: lastSuccessKey(uid))
        guard last > 0 else { return false }
        let delta = now.timeIntervalSince1970 - last
        return delta >= 0 && delta < Self.recentSuccessTTL
    }

    /// Resolves the best active cookie for `uid`, preferring stored cookie if valid,
    /// or falling back to live `WKWebsiteDataStore` unless explicitly marked failed/cleared.
    func activeCookie(for uid: Int64) async -> String? {
        guard uid > 0 else { return nil }
        let saved = storedCookie(for: uid)
        if PixivWebSessionUtils.matchesAccount(cookie: saved, appUid: uid) {
            return saved
        }
        // If marked failed for testing or explicitly cleared, do NOT silently resurrect
        // stale cookies from WKWebsiteDataStore; force a clean re-login flow.
        if status(for: uid) == .failed { return nil }
        let browser = await PixivWebCookieBridge.header(for: PixivWebURLs.webHomeURL)
        let normalized = PixivWebSessionUtils.normalizeWebCookie(browser)
        guard PixivWebSessionUtils.matchesAccount(cookie: normalized, appUid: uid) else { return nil }
        return normalized
    }

    /// Verifies `cookie` against Pixiv web API without mutating local persistence.
    func verify(uid: Int64, cookie: String) async -> CheckResult {
        guard uid > 0, !cookie.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            return .expired
        }
        return await verifier(uid, PixivWebSessionUtils.normalizeWebCookie(cookie))
    }

    @discardableResult
    func recordSuccess(uid: Int64, cookie: String, now: Date = .now) -> Bool {
        guard uid > 0 else { return false }
        let normalized = PixivWebSessionUtils.normalizeWebCookie(cookie)
        guard PixivWebSessionUtils.matchesAccount(cookie: normalized, appUid: uid) else { return false }
        defaults.set(normalized, forKey: cookieKey(uid))
        defaults.set(StoredStatus.success.rawValue, forKey: statusKey(uid))
        defaults.set(now.timeIntervalSince1970, forKey: lastSuccessKey(uid))
        defaults.set(PixivWebSessionUtils.cookieFingerprint(normalized), forKey: successFingerprintKey(uid))
        revision += 1
        return true
    }

    func recordFailure(uid: Int64, now: Date = .now) {
        guard uid > 0 else { return }
        defaults.removeObject(forKey: cookieKey(uid))
        defaults.removeObject(forKey: csrfKey(uid))
        defaults.set(StoredStatus.failed.rawValue, forKey: statusKey(uid))
        defaults.set(now.timeIntervalSince1970, forKey: lastFailKey(uid))
        defaults.removeObject(forKey: successFingerprintKey(uid))
        revision += 1
    }

    /// Checks the current session for `uid` and persists success/expired state.
    /// Rejects stale results if the user switched/logged out or replaced/cleared the cookie mid-flight.
    func check(uid: Int64, cookie: String) async -> CheckResult {
        let normalized = PixivWebSessionUtils.normalizeWebCookie(cookie)
        guard uid > 0, currentUidProvider() == uid,
              PixivWebSessionUtils.matchesAccount(cookie: normalized, appUid: uid) else {
            return .stale
        }
        let revisionAtStart = revision
        let result = await verify(uid: uid, cookie: normalized)
        guard currentUidProvider() == uid, revision == revisionAtStart else {
            return .stale
        }
        let stored = storedCookie(for: uid)
        if !stored.isEmpty && !PixivWebSessionUtils.isSameSession(stored, normalized) {
            return .stale
        }
        switch result {
        case .success:
            return recordSuccess(uid: uid, cookie: normalized) ? .success : .stale
        case .expired:
            recordFailure(uid: uid)
            return .expired
        case .unavailable, .stale:
            return result
        }
    }

    /// Debug-only helper (`d6b326f74`): marks the app-side Web login as expired
    /// and clears stored cookie/CSRF while deliberately leaving `WKWebsiteDataStore`
    /// cookies untouched so the redirect-loop prevention flow can be tested.
    func markFailedForTesting(uid: Int64, now: Date = .now) {
        guard uid > 0 else { return }
        defaults.removeObject(forKey: cookieKey(uid))
        defaults.removeObject(forKey: csrfKey(uid))
        defaults.set(now.timeIntervalSince1970, forKey: lastFailKey(uid))
        defaults.set(StoredStatus.failed.rawValue, forKey: statusKey(uid))
        defaults.removeObject(forKey: successFingerprintKey(uid))
        revision += 1
    }

    /// Clears persisted web session metadata for `uid`. Pair with
    /// `PixivWebDataCleaner.clearPixivCookiesAndSiteData()` for full domain wipe.
    func clear(uid: Int64) {
        guard uid > 0 else { return }
        defaults.removeObject(forKey: cookieKey(uid))
        defaults.removeObject(forKey: csrfKey(uid))
        defaults.removeObject(forKey: statusKey(uid))
        defaults.removeObject(forKey: lastSuccessKey(uid))
        defaults.removeObject(forKey: lastFailKey(uid))
        defaults.removeObject(forKey: successFingerprintKey(uid))
        revision += 1
    }

    /// Default live verifier calling `GET https://www.pixiv.net/ajax/user/{uid}?full=1`.
    static let liveVerify: @Sendable (Int64, String) async -> CheckResult = { uid, cookie in
        guard let url = URL(string: "\(PixivWebURLs.webOrigin)/ajax/user/\(uid)?full=1") else {
            return .unavailable
        }
        var request = URLRequest(url: url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue(cookie, forHTTPHeaderField: "Cookie")
        request.setValue(PixivWebURLs.webHome, forHTTPHeaderField: "Referer")
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        request.setValue(
            "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X) AppleWebKit/605.1.15 (KHTML, like Gecko) Version/18.0 Mobile/15E148 Safari/604.1",
            forHTTPHeaderField: "User-Agent"
        )
        let config = URLSessionConfiguration.ephemeral
        config.httpShouldSetCookies = false
        let session = URLSession(configuration: config)
        defer { session.invalidateAndCancel() }
        do {
            let (data, response) = try await session.data(for: request)
            guard let http = response as? HTTPURLResponse else { return .unavailable }
            let setCookie = http.value(forHTTPHeaderField: "Set-Cookie")
            if PixivWebSessionUtils.isUnauthenticatedWebResponse(
                statusCode: http.statusCode,
                body: data,
                setCookieHeader: setCookie
            ) {
                return .expired
            }
            if (200..<300).contains(http.statusCode) {
                struct Envelope: Decodable { let error: Bool? }
                if let decoded = try? JSONDecoder().decode(Envelope.self, from: data), decoded.error != true {
                    return .success
                }
            }
            return .unavailable
        } catch {
            return .unavailable
        }
    }
}

// MARK: - Upgraded PixivWebLoginSheet (Two-stage verify, collapsible bar, CSRF, redirect guard)

struct PixivWebLoginSheet: View {
    enum ReadyBarState: Equatable {
        case verifying
        case ready
        case finishing
    }

    enum ActiveAlert: Identifiable {
        case redirectLoop
        case accountMismatch
        case verifyUnavailable(cookie: String, appUid: Int64, generation: Int)
        case csrfFailed

        var id: String {
            switch self {
            case .redirectLoop: return "redirectLoop"
            case .accountMismatch: return "accountMismatch"
            case .verifyUnavailable(_, _, let gen): return "verifyUnavailable-\(gen)"
            case .csrfFailed: return "csrfFailed"
            }
        }
    }

    /// Initial page to open; defaults to the Pixiv login page after domain-scoped cleanup.
    var url: URL = PixivWebURLs.loginURL
    var title: String?
    /// When `true`, preserves existing site data on launch (e.g. already cleaned this turn).
    var keepSiteData: Bool = false
    var onSuccess: (() -> Void)?

    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var l10n

    @State private var coordinator = WebLoginController()
    @State private var toast: String?

    private var copy: Module7Copy { Module7Copy(tag: l10n.activeTag) }

    var body: some View {
        NavigationStack {
            ZStack(alignment: .bottom) {
                PixivWebLoginWebView(
                    initialURL: url,
                    keepSiteData: keepSiteData,
                    controller: coordinator
                )
                .ignoresSafeArea(edges: .bottom)

                if let barState = coordinator.readyBarState, !coordinator.isBarCollapsed {
                    WebLoginReadyBarView(
                        state: barState,
                        copy: copy,
                        onNext: { coordinator.proceedToHomeAndFinish() },
                        onCollapse: {
                            withAnimation(.easeInOut(duration: 0.16)) {
                                coordinator.isBarCollapsed = true
                            }
                        }
                    )
                    .padding(.horizontal, 12)
                    .padding(.bottom, 12)
                    .transition(.move(edge: .bottom).combined(with: .opacity))
                }

                if let toast {
                    Text(toast)
                        .font(.system(size: 13, weight: .medium))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 9)
                        .background(.black.opacity(0.82), in: .capsule)
                        .padding(.bottom, coordinator.readyBarState != nil && !coordinator.isBarCollapsed ? 86 : 24)
                        .transition(.opacity)
                        .allowsHitTesting(false)
                }
            }
            .animation(.easeInOut(duration: 0.18), value: coordinator.readyBarState)
            .animation(.easeInOut(duration: 0.18), value: coordinator.isBarCollapsed)
            .navigationTitle(title ?? copy("street_web_login_toolbar"))
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(l10n.t(.actionCancel)) {
                        coordinator.cancelActiveVerify()
                        dismiss()
                    }
                }
                ToolbarItemGroup(placement: .topBarTrailing) {
                    if coordinator.readyBarState != nil && coordinator.isBarCollapsed {
                        Button {
                            withAnimation(.easeInOut(duration: 0.18)) {
                                coordinator.isBarCollapsed = false
                            }
                        } label: {
                            Image(systemName: "checkmark.circle.fill")
                                .foregroundStyle(Theme.v3TextAccent)
                        }
                        .accessibilityLabel(copy("web_login_ready_expand"))
                    }
                    Button(l10n.t(.actionDone)) {
                        coordinator.cancelActiveVerify()
                        dismiss()
                    }
                }
            }
            .onAppear {
                coordinator.onLoginCompleted = {
                    withAnimation { toast = copy("street_web_login_success") }
                    onSuccess?()
                    Task { @MainActor in
                        try? await Task.sleep(for: .milliseconds(550))
                        dismiss()
                    }
                }
            }
            .onDisappear {
                coordinator.cancelActiveVerify()
            }
            .alert(item: $coordinator.activeAlert) { alert in
                switch alert {
                case .redirectLoop:
                    return Alert(
                        title: Text(copy("web_login_redirect_loop_title")),
                        message: Text(copy("web_login_redirect_loop_message")),
                        primaryButton: .destructive(Text(copy("web_login_redirect_loop_clear"))) {
                            coordinator.clearAndReloadLogin(clearAllSiteData: true)
                        },
                        secondaryButton: .cancel(Text(l10n.t(.actionCancel)))
                    )
                case .accountMismatch:
                    return Alert(
                        title: Text(copy("web_login_account_mismatch_title")),
                        message: Text(copy("web_login_account_mismatch_message")),
                        primaryButton: .default(Text(copy("web_login_account_mismatch_relogin"))) {
                            coordinator.reloginAfterMismatch()
                        },
                        secondaryButton: .cancel(Text(copy("web_login_account_mismatch_cancel"))) {
                            coordinator.cancelActiveVerify()
                            dismiss()
                        }
                    )
                case .verifyUnavailable(let cookie, let appUid, let generation):
                    return Alert(
                        title: Text(copy("web_login_verify_unavailable_title")),
                        message: Text(copy("web_login_verify_unavailable_message")),
                        primaryButton: .default(Text(copy("web_login_verify_unavailable_force"))) {
                            coordinator.forceSaveAfterUnavailable(cookie: cookie, appUid: appUid, generation: generation)
                        },
                        secondaryButton: .destructive(Text(copy("web_login_verify_unavailable_reject"))) {
                            coordinator.rejectAfterUnavailable(cookie: cookie, appUid: appUid, generation: generation)
                        }
                    )
                case .csrfFailed:
                    return Alert(
                        title: Text(copy("street_web_login_toolbar")),
                        message: Text(copy("street_csrf_failed")),
                        primaryButton: .default(Text(copy("web_login_account_mismatch_relogin"))) {
                            coordinator.clearAndReloadLogin(clearAllSiteData: false)
                        },
                        secondaryButton: .cancel(Text(l10n.t(.actionCancel))) {
                            dismiss()
                        }
                    )
                }
            }
        }
    }
}

// MARK: - Collapsible Two-Stage Floating Bar (bar_web_login_ready.xml + iOS Liquid Glass)

struct WebLoginReadyBarView: View {
    let state: PixivWebLoginSheet.ReadyBarState
    let copy: Module7Copy
    let onNext: () -> Void
    let onCollapse: () -> Void

    private var isBusy: Bool { state != .ready }

    private var messageText: String {
        switch state {
        case .verifying: return copy("web_login_ready_verifying")
        case .finishing: return copy("web_login_ready_finishing")
        case .ready: return copy("web_login_ready_message")
        }
    }

    var body: some View {
        ViewThatFits(in: .horizontal) {
            HStack(spacing: 8) {
                statusCluster
                Spacer(minLength: 4)
                actionCluster
            }
            VStack(alignment: .leading, spacing: 4) {
                statusCluster
                HStack {
                    Spacer(minLength: 0)
                    actionCluster
                }
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, 4)
        .padding(.vertical, 6)
        .modifier(WebLoginBarSurfaceModifier())
    }

    private var statusCluster: some View {
        HStack(spacing: 10) {
            if isBusy {
                ProgressView()
                    .tint(Theme.v3TextAccent)
                    .frame(width: 20, height: 20)
            } else {
                Image(systemName: "checkmark.circle.fill")
                    .font(.system(size: 19, weight: .semibold))
                    .foregroundStyle(Theme.v3TextAccent)
                    .frame(width: 20, height: 20)
                    .accessibilityHidden(true)
            }
            Text(messageText)
                .font(.system(size: 14, weight: .bold))
                .foregroundStyle(Theme.v3Text1)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(.vertical, 4)
    }

    private var actionCluster: some View {
        HStack(spacing: 2) {
            if !isBusy {
                Button(action: onNext) {
                    Text(copy("web_login_ready_return"))
                        .font(.system(size: 13, weight: .bold))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 14)
                        .frame(minHeight: 38)
                        .background(Theme.brand, in: .capsule)
                }
                .buttonStyle(.plain)
                .frame(minHeight: 44)
                .contentShape(.rect)
            }
            Button(action: onCollapse) {
                Image(systemName: "xmark")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(Theme.v3Text2)
                    .frame(width: 44, height: 44)
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(copy("web_login_ready_collapse"))
        }
    }
}

private struct WebLoginBarSurfaceModifier: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26, *) {
            content
                .glassEffect(.regular.interactive(), in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
        } else {
            content
                .background(Theme.v3CardFill, in: RoundedRectangle(cornerRadius: 22, style: .continuous))
                .overlay(
                    RoundedRectangle(cornerRadius: 22, style: .continuous)
                        .strokeBorder(Theme.v3CardHairline, lineWidth: 1)
                )
                .shadow(color: .black.opacity(0.14), radius: 10, y: 4)
        }
    }
}

// MARK: - WebLoginController (WKNavigationDelegate + CSRF + Verification state machine)

@MainActor
@Observable
final class WebLoginController: NSObject, WKNavigationDelegate {
    static let extractTokenJS = #"""
    (function() {
        var RE = /token\\?"\s*:\s*\\?"([a-f0-9]{32})/;
        var meta = document.getElementById('meta-global-data');
        if (meta) {
            var c = meta.getAttribute('content');
            var m = c && c.match(RE);
            if (m) return m[1];
        }
        var nd = document.getElementById('__NEXT_DATA__');
        if (nd) {
            var m2 = nd.textContent.match(RE);
            if (m2) return m2[1];
        }
        var m3 = document.documentElement.innerHTML.match(RE);
        return m3 ? m3[1] : null;
    })()
    """#

    private static let csrfMaxAttempts = 3
    private static let csrfRetryDelayMs: UInt64 = 1_000

    var readyBarState: PixivWebLoginSheet.ReadyBarState?
    var isBarCollapsed = false
    var activeAlert: PixivWebLoginSheet.ActiveAlert?
    @ObservationIgnored var onLoginCompleted: (() -> Void)?

    @ObservationIgnored weak var webView: WKWebView?
    @ObservationIgnored private let redirectGuard = WebLoginRedirectGuard()
    @ObservationIgnored private var siteDataCleared = false
    @ObservationIgnored private var cookieSaved = false
    @ObservationIgnored private var cookieVerifiedSuccess = false
    @ObservationIgnored private var homePageLoaded = false
    @ObservationIgnored private var extractingCsrf = false
    @ObservationIgnored private var readingCookie = false
    @ObservationIgnored private var pendingCookieRecheck = false
    @ObservationIgnored private var verifyingCookie: String?
    @ObservationIgnored private var lastRejectedCookie: String?
    @ObservationIgnored private var verifyTask: Task<Void, Never>?
    @ObservationIgnored private var csrfTask: Task<Void, Never>?
    @ObservationIgnored private var verifyGeneration = 0

    func start(in webView: WKWebView, initialURL: URL, keepSiteData: Bool) {
        self.webView = webView
        cancelActiveVerify()
        readyBarState = nil
        isBarCollapsed = false
        cookieSaved = false
        cookieVerifiedSuccess = false
        extractingCsrf = false
        readingCookie = false
        pendingCookieRecheck = false
        homePageLoaded = false
        lastRejectedCookie = nil
        redirectGuard.reset()

        if keepSiteData || siteDataCleared {
            webView.load(URLRequest(url: initialURL))
            return
        }
        Task { @MainActor [weak self, weak webView] in
            await PixivWebDataCleaner.clearPixivCookiesAndSiteData()
            guard let self, let webView, self.webView === webView else { return }
            self.siteDataCleared = true
            self.redirectGuard.reset()
            webView.load(URLRequest(url: PixivWebURLs.loginURL))
        }
    }

    func cancelActiveVerify() {
        verifyGeneration += 1
        verifyTask?.cancel()
        verifyTask = nil
        csrfTask?.cancel()
        csrfTask = nil
        verifyingCookie = nil
        extractingCsrf = false
    }

    func proceedToHomeAndFinish() {
        guard let webView else { return }
        if PixivWebURLs.isPixivWebURL(webView.url?.absoluteString) {
            completeLoginOnHomePage(webView)
        } else {
            showBar(.finishing)
            webView.load(URLRequest(url: PixivWebURLs.webHomeURL))
        }
    }

    func clearAndReloadLogin(rejectedCookie: String? = nil, clearAllSiteData: Bool) {
        guard let webView else { return }
        cancelActiveVerify()
        webView.stopLoading()
        let appUid = KeychainTokenStore.shared.load()?.user?.id ?? 0
        if appUid > 0 {
            PixivWebSessionManager.shared.clearStoredCookie(for: appUid, onlyIfMatching: rejectedCookie)
        }
        Task { @MainActor [weak self, weak webView] in
            if clearAllSiteData {
                await PixivWebDataCleaner.clearAllWebViewCookiesAndSiteData()
            } else {
                await PixivWebDataCleaner.clearPixivCookiesAndSiteData()
            }
            guard let self, let webView, self.webView === webView else { return }
            self.readyBarState = nil
            self.isBarCollapsed = false
            self.cookieSaved = false
            self.cookieVerifiedSuccess = false
            self.extractingCsrf = false
            self.readingCookie = false
            self.pendingCookieRecheck = false
            self.verifyingCookie = nil
            self.lastRejectedCookie = nil
            self.redirectGuard.reset()
            webView.load(URLRequest(url: PixivWebURLs.loginURL))
        }
    }

    func reloginAfterMismatch() {
        clearAndReloadLogin(clearAllSiteData: false)
    }

    func rejectAfterUnavailable(cookie: String, appUid: Int64, generation: Int) {
        guard let webView, !cookieSaved, generation == verifyGeneration,
              (KeychainTokenStore.shared.load()?.user?.id ?? 0) == appUid else {
            return
        }
        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView, self.webView === webView else { return }
            let current = PixivWebSessionUtils.normalizeWebCookie(
                await PixivWebCookieBridge.header(for: PixivWebURLs.webHomeURL)
            )
            if !PixivWebSessionUtils.isSameSession(current, cookie) {
                self.checkAndSaveCookie(in: webView)
                return
            }
            self.lastRejectedCookie = cookie
            self.clearAndReloadLogin(rejectedCookie: cookie, clearAllSiteData: false)
        }
    }

    func forceSaveAfterUnavailable(cookie: String, appUid: Int64, generation: Int) {
        guard let webView, !cookieSaved, generation == verifyGeneration,
              (KeychainTokenStore.shared.load()?.user?.id ?? 0) == appUid else {
            return
        }
        Task { @MainActor [weak self, weak webView] in
            guard let self, let webView, self.webView === webView else { return }
            let current = PixivWebSessionUtils.normalizeWebCookie(
                await PixivWebCookieBridge.header(for: PixivWebURLs.webHomeURL)
            )
            if !PixivWebSessionUtils.isSameSession(current, cookie) {
                self.checkAndSaveCookie(in: webView)
                return
            }
            self.commitLoggedInCookie(current, verifiedSuccess: false, appUid: appUid, in: webView)
        }
    }

    // MARK: WKNavigationDelegate

    func webView(_ webView: WKWebView, didStartProvisionalNavigation navigation: WKNavigation!) {
        homePageLoaded = false
        handleNavigationStarted(url: webView.url?.absoluteString, in: webView)
    }

    func webView(_ webView: WKWebView, didReceiveServerRedirectForProvisionalNavigation navigation: WKNavigation!) {
        homePageLoaded = false
        handleNavigationStarted(url: webView.url?.absoluteString, in: webView)
    }

    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error, in: webView)
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) {
        handleNavigationError(error, in: webView)
    }

    func webView(_ webView: WKWebView, didFinish navigation: WKNavigation!) {
        homePageLoaded = PixivWebURLs.isPixivWebURL(webView.url?.absoluteString)
        if !cookieSaved {
            checkAndSaveCookie(in: webView)
        } else if homePageLoaded {
            completeLoginOnHomePage(webView)
        }
    }

    // MARK: Internal state machine

    private func handleNavigationStarted(url: String?, in webView: WKWebView) {
        guard !cookieSaved else { return }
        if redirectGuard.recordNavigation(url) {
            triggerRedirectLoop(in: webView)
        } else {
            checkAndSaveCookie(in: webView)
        }
    }

    private func handleNavigationError(_ error: Error, in webView: WKWebView) {
        guard !cookieSaved else { return }
        let nsError = error as NSError
        if nsError.domain == NSURLErrorDomain && nsError.code == NSURLErrorHTTPTooManyRedirects {
            triggerRedirectLoop(in: webView)
        }
    }

    private func triggerRedirectLoop(in webView: WKWebView) {
        webView.stopLoading()
        guard activeAlert == nil else { return }
        activeAlert = .redirectLoop
    }

    private func checkAndSaveCookie(in webView: WKWebView) {
        // Freeze verification while waiting for user decision on a dialog (`8bbacce69`).
        guard !cookieSaved, activeAlert == nil else { return }
        // Coalesce overlapping navigation callbacks so we never launch duplicate verifies.
        if readingCookie {
            pendingCookieRecheck = true
            return
        }
        readingCookie = true
        pendingCookieRecheck = false
        Task { @MainActor [weak self, weak webView] in
            defer {
                if let self {
                    let recheck = self.pendingCookieRecheck
                    self.readingCookie = false
                    self.pendingCookieRecheck = false
                    if recheck, let webView, self.webView === webView, !self.cookieSaved, self.activeAlert == nil {
                        self.checkAndSaveCookie(in: webView)
                    }
                }
            }
            guard let self, let webView, self.webView === webView,
                  !self.cookieSaved, self.activeAlert == nil else { return }
            let raw = await PixivWebCookieBridge.header(for: PixivWebURLs.webHomeURL)
            guard !self.cookieSaved, self.activeAlert == nil,
                  PixivWebSessionUtils.isLoggedInWebCookie(raw) else { return }

            let normalized = PixivWebSessionUtils.normalizeWebCookie(raw)
            if PixivWebSessionUtils.isSameSession(normalized, self.verifyingCookie) ||
                PixivWebSessionUtils.isSameSession(normalized, self.lastRejectedCookie) {
                return
            }

            let appUid = KeychainTokenStore.shared.load()?.user?.id ?? 0
            if appUid > 0, !PixivWebSessionUtils.matchesAccount(cookie: normalized, appUid: appUid) {
                self.lastRejectedCookie = normalized
                self.handleAccountMismatch(in: webView)
                return
            }

            if appUid <= 0 {
                self.commitLoggedInCookie(normalized, verifiedSuccess: false, appUid: appUid, in: webView)
                return
            }

            self.verifyTask?.cancel()
            self.verifyGeneration += 1
            let generation = self.verifyGeneration
            self.verifyingCookie = normalized
            self.showBar(.verifying)

            self.verifyTask = Task { @MainActor [weak self, weak webView] in
                let result = await PixivWebSessionManager.shared.verify(uid: appUid, cookie: normalized)
                guard let self, let webView, generation == self.verifyGeneration else { return }
                if self.verifyingCookie == normalized { self.verifyingCookie = nil }
                guard self.webView === webView, !self.cookieSaved,
                      (KeychainTokenStore.shared.load()?.user?.id ?? 0) == appUid else { return }

                let current = PixivWebSessionUtils.normalizeWebCookie(
                    await PixivWebCookieBridge.header(for: PixivWebURLs.webHomeURL)
                )
                guard !Task.isCancelled, generation == self.verifyGeneration else { return }
                if !PixivWebSessionUtils.isSameSession(current, normalized) {
                    self.readyBarState = nil
                    self.checkAndSaveCookie(in: webView)
                    return
                }

                switch result {
                case .success:
                    self.commitLoggedInCookie(current, verifiedSuccess: true, appUid: appUid, in: webView)
                case .expired:
                    self.lastRejectedCookie = normalized
                    self.readyBarState = nil
                    self.clearAndReloadLogin(rejectedCookie: normalized, clearAllSiteData: false)
                case .unavailable, .stale:
                    self.readyBarState = nil
                    if self.activeAlert == nil {
                        self.activeAlert = .verifyUnavailable(cookie: normalized, appUid: appUid, generation: generation)
                    }
                }
            }
        }
    }

    private func handleAccountMismatch(in webView: WKWebView) {
        cancelActiveVerify()
        webView.stopLoading()
        readyBarState = nil
        Task { @MainActor in
            await PixivWebDataCleaner.clearPixivCookiesAndSiteData()
        }
        if activeAlert == nil {
            activeAlert = .accountMismatch
        }
    }

    private func commitLoggedInCookie(
        _ normalized: String,
        verifiedSuccess: Bool,
        appUid: Int64,
        in webView: WKWebView
    ) {
        cookieSaved = true
        cookieVerifiedSuccess = verifiedSuccess
        if appUid > 0 {
            if verifiedSuccess {
                PixivWebSessionManager.shared.recordSuccess(uid: appUid, cookie: normalized)
            } else {
                PixivWebSessionManager.shared.saveCookie(normalized, for: appUid)
            }
        }
        if PixivWebURLs.isPixivWebURL(webView.url?.absoluteString) {
            completeLoginOnHomePage(webView)
        } else {
            showBar(.ready)
        }
    }

    private func completeLoginOnHomePage(_ webView: WKWebView) {
        guard !extractingCsrf, self.webView === webView else { return }
        showBar(.finishing)
        // Wait until the home page finishes loading so CSRF retries aren't wasted (`8bbacce69`).
        guard homePageLoaded else { return }
        extractingCsrf = true
        csrfTask?.cancel()
        csrfTask = Task { @MainActor [weak self, weak webView] in
            guard let self, let webView else { return }
            let token = await self.extractCsrfToken(in: webView)
            guard !Task.isCancelled, self.webView === webView else { return }
            self.extractingCsrf = false
            if let token {
                let uid = KeychainTokenStore.shared.load()?.user?.id ?? 0
                if uid > 0 {
                    if let fresh = await PixivWebCookieBridge.header(for: PixivWebURLs.webHomeURL),
                       PixivWebSessionUtils.matchesAccount(cookie: fresh, appUid: uid) {
                        if self.cookieVerifiedSuccess {
                            PixivWebSessionManager.shared.recordSuccess(uid: uid, cookie: fresh)
                        } else {
                            PixivWebSessionManager.shared.saveCookie(fresh, for: uid)
                        }
                    }
                    PixivWebSessionManager.shared.saveCsrfToken(token, for: uid)
                }
                self.readyBarState = nil
                self.onLoginCompleted?()
            } else {
                self.readyBarState = nil
                self.activeAlert = .csrfFailed
            }
        }
    }

    private func extractCsrfToken(in webView: WKWebView) async -> String? {
        for attempt in 1...Self.csrfMaxAttempts {
            guard !Task.isCancelled else { return nil }
            let raw = try? await webView.evaluateJavaScript(Self.extractTokenJS) as? String
            let trimmed = raw?.trimmingCharacters(in: CharacterSet(charactersIn: "\" \n\r\t"))
            if let trimmed, PixivWebSessionUtils.isValidCsrfToken(trimmed) {
                return trimmed
            }
            if attempt < Self.csrfMaxAttempts {
                try? await Task.sleep(for: .milliseconds(Self.csrfRetryDelayMs))
            }
        }
        return nil
    }

    private func showBar(_ state: PixivWebLoginSheet.ReadyBarState) {
        readyBarState = state
        isBarCollapsed = false
    }
}

// MARK: - WKWebView Representable

private struct PixivWebLoginWebView: UIViewRepresentable {
    let initialURL: URL
    let keepSiteData: Bool
    let controller: WebLoginController

    func makeUIView(context: Context) -> WKWebView {
        let configuration = WKWebViewConfiguration()
        configuration.websiteDataStore = .default()
        let view = WKWebView(frame: .zero, configuration: configuration)
        view.navigationDelegate = controller
        if #available(iOS 26, *) {
            view.scrollView.topEdgeEffect.style = .soft
        }
        view.allowsBackForwardNavigationGestures = true
        controller.start(in: view, initialURL: initialURL, keepSiteData: keepSiteData)
        return view
    }

    func updateUIView(_ uiView: WKWebView, context: Context) {}
}

// MARK: - Account Switch Web Login Status Pill (AccountSwitchV3Fragment parity)

struct AccountWebLoginBadgeView: View {
    let uid: Int64
    let onOpenLogin: () -> Void
    let onClearedToast: (String) -> Void

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.colorScheme) private var colorScheme
    @State private var manager = PixivWebSessionManager.shared
    @State private var badgeState: PixivWebSessionManager.BadgeState = .notLoggedIn
    @State private var showClearConfirm = false
    @State private var checkGeneration = 0

    private var copy: Module7Copy { Module7Copy(tag: l10n.activeTag) }

    var body: some View {
        let style = visualStyle(for: badgeState)
        HStack(spacing: 6) {
            if badgeState == .checking {
                ProgressView()
                    .controlSize(.mini)
                    .tint(style.foreground)
            }
            Text(style.label)
                .font(.system(size: 12, weight: .semibold))
                .foregroundStyle(style.foreground)
                .lineLimit(1)
        }
        .padding(.horizontal, 12)
        .padding(.vertical, 6)
        .background(style.background, in: .capsule)
        .contentShape(.capsule)
        .onTapGesture { handleTap() }
        .onLongPressGesture(minimumDuration: 0.45) {
            guard allowsLongPressClear else { return }
            if AppSettingsStore.shared.hapticGesturesEnable {
                UIImpactFeedbackGenerator(style: .medium).impactOccurred()
            }
            showClearConfirm = true
        }
        .task(id: "\(uid)-\(manager.revision)") {
            await refreshState()
        }
        .alert(copy("account_switch_web_clear_title"), isPresented: $showClearConfirm) {
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(copy("account_switch_web_clear_action"), role: .destructive) {
                Task { @MainActor in
                    manager.clear(uid: uid)
                    await PixivWebDataCleaner.clearPixivCookiesAndSiteData()
                    onClearedToast(copy("account_switch_web_cleared"))
                    await refreshState()
                }
            }
        } message: {
            Text(copy("account_switch_web_clear_confirm"))
        }
    }

    /// Long-press clearing is supported on both valid and expired pills (`9cc72ac67`).
    private var allowsLongPressClear: Bool {
        badgeState == .valid || badgeState == .expired
    }

    private func handleTap() {
        switch badgeState {
        case .notLoggedIn, .expired:
            onOpenLogin()
        case .checkFailed:
            Task { await refreshState(forceCheck: true) }
        case .checking, .valid:
            break
        }
    }

    private func refreshState(forceCheck: Bool = false) async {
        checkGeneration += 1
        let gen = checkGeneration
        let cookie = await manager.activeCookie(for: uid)
        guard gen == checkGeneration else { return }
        if let cookie {
            if !forceCheck && manager.hasRecentSuccess(for: uid, cookie: cookie) {
                badgeState = .valid
                return
            }
            badgeState = .checking
            let result = await manager.check(uid: uid, cookie: cookie)
            guard gen == checkGeneration else { return }
            switch result {
            case .success:
                badgeState = .valid
            case .expired:
                badgeState = .expired
            case .unavailable:
                badgeState = .checkFailed
            case .stale:
                if manager.hasRecentSuccess(for: uid) {
                    badgeState = .valid
                } else if manager.hasMatchingStoredCookie(for: uid) {
                    badgeState = .checkFailed
                } else if manager.status(for: uid) == .failed {
                    badgeState = .expired
                } else {
                    badgeState = .notLoggedIn
                }
            }
        } else {
            badgeState = manager.status(for: uid) == .failed ? .expired : .notLoggedIn
        }
    }

    private func visualStyle(for state: PixivWebSessionManager.BadgeState) -> (label: String, background: Color, foreground: Color) {
        switch state {
        case .notLoggedIn:
            let bg = colorScheme == .dark ? Color.white.opacity(0.15) : Color.black.opacity(0.08)
            return (copy("account_switch_web_not_logged_in"), bg, Theme.v3Text2)
        case .checking:
            return (copy("account_switch_web_checking"), Theme.brand.opacity(0.10), Theme.v3TextAccent)
        case .valid:
            return (copy("account_switch_web_logged_in"), Theme.brand.opacity(0.20), Theme.v3TextAccent)
        case .checkFailed:
            return (copy("account_switch_web_check_failed"), Theme.brand.opacity(0.10), Theme.v3Text2)
        case .expired:
            return (copy("account_switch_web_expired"), Theme.v3Danger.opacity(0.16), Theme.v3Danger)
        }
    }
}
