import SwiftUI

struct ValidatedLoginInvite: Decodable {
    let valid: Bool
    let code: String?
    let plan: String?
    let days: Int?
    let error: String?
}

struct LoginInviteReward: Decodable {
    let redeemed: Bool
    let code: String?
    let grantedPlan: String?
    let days: Int?
    let grantedUntil: Double?
    let error: String?
    let plan: BorrowedSearchPlan?
}

struct MyLoginInvite: Decodable {
    struct Stats: Decodable { let total: Int?; let login: Int?; let signup: Int? }
    struct Bound: Decodable { let code: String; let plan: String?; let days: Int?; let grantedUntil: Double? }
    struct Record: Decodable {
        let uid: Int64?
        let name: String?
        let entryType: String?
        let plan: String?
        let days: Int?
        let redeemedAt: Double?
    }
    let code: String?
    let disabled: Bool?
    let plan: String?
    let days: Int?
    let stats: Stats?
    let bound: Bound?
    let records: [Record]?
    let hasMore: Bool?
}

struct LoginInviteFailure: Error {
    let code: String
    var terminal: Bool {
        ["bad_code", "unknown_code", "code_disabled", "code_expired", "code_exhausted", "already_redeemed",
         "self_invite", "mutual_invite", "higher_tier_active", "invite_code_disabled"].contains(code)
    }

    var copyKey: String {
        switch code {
        case "unknown_code": "unknown"
        case "code_disabled": "disabled"
        case "code_expired": "expired"
        case "code_exhausted": "exhausted"
        case "self_invite": "self"
        case "mutual_invite": "mutual"
        case "higher_tier_active": "higher_tier"
        case "invite_code_disabled": "closed"
        case "unauthorized", "uid_forbidden": "auth"
        case "bad_code", "already_redeemed", "rate_limited", "network": code
        default: "generic"
        }
    }

    static func message(_ error: Error, copy: PlazaCopy) -> String {
        let failure = error as? LoginInviteFailure ?? .init(code: error is URLError ? "network" : "generic")
        return copy.text("login_invite_error_\(failure.copyKey)")
    }
}

struct LoginInviteAPI {
    private struct ErrorBody: Decodable { let error: String? }
    private static let session = URLSession(configuration: .ephemeral, delegate: LoginInviteRedirectPolicy(), delegateQueue: nil)

    static func normalized(_ raw: String) -> String? {
        guard raw.utf16.count <= 100 else { return nil }
        let code = raw.split(whereSeparator: \.isWhitespace).joined().uppercased(with: Locale(identifier: "en_US_POSIX"))
        guard code.range(of: "^[A-Z0-9_-]{4,32}$", options: .regularExpression) != nil else { return nil }
        return code
    }

    func validate(_ code: String) async throws -> ValidatedLoginInvite {
        guard let code = Self.normalized(code) else { throw LoginInviteFailure(code: "bad_code") }
        let value: ValidatedLoginInvite = try await request("validate", body: JSONEncoder().encode(["code": code]))
        guard value.valid else { throw LoginInviteFailure(code: value.error ?? "generic") }
        return value
    }

    func redeem(_ code: String, owner: Int64, signup: Bool) async throws -> LoginInviteReward {
        struct Body: Encodable { let code: String; let entryType: String; let uid: Int64 }
        let body = Body(code: code, entryType: signup ? "signup" : "login", uid: owner)
        let result: LoginInviteReward = try await request("redeem", owner: owner, body: JSONEncoder().encode(body))
        guard result.redeemed else { throw LoginInviteFailure(code: result.error ?? "generic") }
        return result
    }

    func mine(owner: Int64, offset: Int) async throws -> MyLoginInvite {
        try await request("me", owner: owner, query: [.init(name: "limit", value: "50"), .init(name: "offset", value: String(offset))])
    }

    private func request<T: Decodable>(_ endpoint: String, owner: Int64? = nil,
                                       query: [URLQueryItem] = [], body: Data? = nil) async throws -> T {
        var address = URLComponents(string: "https://pixshaft.com/v1/invite-codes/\(endpoint)")!
        if !query.isEmpty { address.queryItems = query }
        var request = URLRequest(url: address.url!, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 15)
        request.setValue("ios", forHTTPHeaderField: "X-Shaft-Flavor")
        if let body {
            request.httpMethod = "POST"
            request.httpBody = body
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
        }
        var bearer: String?
        if let owner { bearer = try await ReferralSession.shared.token(uid: owner) }
        for attempt in 0...1 {
            try Task.checkCancellation()
            if let owner { try plazaCheckAccount(owner) }
            request.setValue(bearer.map { "Bearer \($0)" }, forHTTPHeaderField: "Authorization")
            let (data, response) = try await Self.session.data(for: request)
            if let owner { try plazaCheckAccount(owner) }
            let status = (response as? HTTPURLResponse)?.statusCode ?? 0
            if status == 401, attempt == 0, let owner, let bearerToken = bearer {
                bearer = try await ReferralSession.shared.token(uid: owner, rejected: bearerToken)
                continue
            }
            guard (200..<300).contains(status) else {
                let code = (try? JSONDecoder().decode(ErrorBody.self, from: data))?.error
                throw LoginInviteFailure(code: status == 429 ? "rate_limited" : status == 401 ? "unauthorized" : code ?? "generic")
            }
            return try JSONDecoder().decode(T.self, from: data)
        }
        throw LoginInviteFailure(code: "unauthorized")
    }
}

private final class LoginInviteRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) {
        completionHandler(nil)
    }
}

@MainActor @Observable
final class LoginInviteRedemption {
    struct Pending: Codable, Equatable {
        let owner: Int64
        let code: String
        let signup: Bool
        let created: Date
    }

    static let shared = LoginInviteRedemption()
    private let key = "login-invite.pending"
    private(set) var busy = false
    var notice: String?
    private(set) var failed: Error?
    private(set) var retryable = false
    private(set) var reward: LoginInviteReward?
    private(set) var code: String?
    private(set) var pending: Pending?
    private var generation = 0
    private var currentOwner: Int64?

    private init() {
        pending = UserDefaults.standard.data(forKey: key)
            .flatMap { try? JSONDecoder().decode(Pending.self, from: $0) }
    }

    func set(owner: Int64, code: String, signup: Bool) {
        useAccount(owner)
        generation += 1
        busy = false
        save(Pending(owner: owner, code: code, signup: signup, created: .now))
    }

    func useAccount(_ owner: Int64) {
        guard currentOwner != owner else { return }
        currentOwner = owner
        if let pending, pending.owner != owner { save(nil) }
        generation += 1
        busy = false
        notice = nil
        failed = nil
        reward = nil
        retryable = false
    }

    private func save(_ value: Pending?) {
        pending = value
        UserDefaults.standard.set(value.flatMap { try? JSONEncoder().encode($0) }, forKey: key)
    }

    func retry(owner: Int64, copy: PlazaCopy) async {
        guard owner == plazaCurrentUID() else { return }
        useAccount(owner)
        guard !busy, let pending, pending.owner == owner else { return }
        guard Date().timeIntervalSince(pending.created) < 24 * 60 * 60 else {
            save(nil)
            return
        }
        let current = generation
        busy = true
        defer { if generation == current { busy = false } }
        do {
            let result = try await LoginInviteAPI().redeem(pending.code, owner: owner, signup: pending.signup)
            guard current == generation, owner == plazaCurrentUID() else { return }
            if let plan = result.plan {
                RankEntitlements.shared.apply(plan, uid: owner)
                await BorrowedSearchRemoteConfig.shared.applyPlan(plan, uid: owner)
            }
            guard current == generation, owner == plazaCurrentUID() else { return }
            reward = result
            code = result.code ?? pending.code
            retryable = false
            notice = copy.format("login_invite_redeem_dialog_subtitle", code ?? pending.code)
            save(nil)
        } catch {
            guard current == generation, owner == plazaCurrentUID(), !isCancellation(error) else { return }
            let temporary = (error as? LoginInviteFailure)?.terminal != true
            if !temporary { save(nil) }
            retryable = temporary
            failed = error
            notice = LoginInviteFailure.message(error, copy: copy)
        }
    }

    func dismiss() {
        notice = nil
        reward = nil
        failed = nil
    }
}

struct LoginInviteSheet: View {
    let onContinue: (String?) -> Void
    @Environment(\.dismiss) private var dismiss
    @Environment(OnboardingStore.self) private var l10n
    @State private var code = ""
    @State private var working = false
    @State private var failure: String?
    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    Text(copy.text("login_invite_subtitle"))
                    TextField(copy.text("login_invite_input_hint"), text: $code)
                        .textInputAutocapitalization(.characters)
                        .autocorrectionDisabled()
                        .privacySensitive()
                        .disabled(working)
                        .onSubmit(validate)
                    if let failure { Text(failure).foregroundStyle(.red) }
                    if working { ProgressView() }
                } footer: { Text(copy.text("login_invite_benefit_hint")) }
                Section {
                    Button(copy.text("login_invite_confirm"), action: validate)
                        .disabled(working || code.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    Button(copy.text("login_invite_skip")) { finish(nil) }
                        .disabled(working)
                }
            }
            .navigationTitle(copy.text("login_invite_title"))
            .navigationBarTitleDisplayMode(.inline)
            .interactiveDismissDisabled(working)
        }
    }

    private func validate() {
        guard !working else { return }
        let submittedCode = code
        working = true
        failure = nil
        Task {
            defer { working = false }
            do {
                let value = try await LoginInviteAPI().validate(submittedCode)
                finish(value.code ?? LoginInviteAPI.normalized(submittedCode))
            } catch { failure = LoginInviteFailure.message(error, copy: copy) }
        }
    }

    private func finish(_ code: String?) {
        onContinue(code)
    }
}

struct MyLoginInviteView: View {
    @Environment(OnboardingStore.self) private var l10n
    @State private var result: MyLoginInvite?
    @State private var records: [MyLoginInvite.Record] = []
    @State private var nextOffset: Int?
    @State private var loading = false
    @State private var failed: String?
    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }

    var body: some View {
        List {
            if let result {
                if let code = result.code, !code.isEmpty {
                    Section(copy.text("my_invite_eyebrow")) {
                        Text(code).font(.title.monospaced()).textSelection(.enabled)
                        let days = String(result.days ?? 7)
                        let plan = (result.plan ?? "pro").uppercased()
                        Text(copy.format("my_invite_rule", days, plan)).font(.subheadline)
                        if result.disabled == true {
                            Text(copy.text("my_invite_disabled_notice")).foregroundStyle(.secondary)
                        } else {
                            Button(copy.text("my_invite_copy_code")) { UIPasteboard.general.string = code }
                            ShareLink(item: copy.format("my_invite_share_text", days, plan, code))
                            Button(copy.text("my_invite_copy_share")) {
                                UIPasteboard.general.string = copy.format("my_invite_share_text", days, plan, code)
                            }
                        }
                    }
                }
                Section {
                    LabeledContent(copy.text("my_invite_stat_total"), value: (result.stats?.total ?? 0).formatted())
                    LabeledContent(copy.text("my_invite_stat_login"), value: (result.stats?.login ?? 0).formatted())
                    LabeledContent(copy.text("my_invite_stat_signup"), value: (result.stats?.signup ?? 0).formatted())
                }
                if let bound = result.bound {
                    Section(copy.text("my_invite_bound_title")) {
                        Text(copy.format("my_invite_bound_desc", bound.code, String(bound.days ?? 7), (bound.plan ?? "pro").uppercased()))
                    }
                }
                Section(copy.text("my_invite_records_title")) {
                    Text(copy.text("my_invite_records_subtitle")).font(.footnote).foregroundStyle(.secondary)
                    if records.isEmpty { Text(copy.text("my_invite_records_empty")).foregroundStyle(.secondary) }
                    ForEach(records.indices, id: \.self) { index in
                        recordRow(records[index])
                    }
                    if let nextOffset, failed == nil {
                        Button(copy.text("my_invite_load_more")) { Task { await load(nextOffset) } }
                            .disabled(loading)
                    }
                }
            }
            if loading { ProgressView() }
            if let failed {
                InlineError(message: failed) { Task { await load(result == nil ? 0 : nextOffset ?? 0) } }
            }
        }
        .navigationTitle(copy.text("my_invite_title"))
        .navigationBarTitleDisplayMode(.inline)
        .task { if result == nil { await load(0) } }
        .refreshable { await load(0) }
    }

    private func recordRow(_ record: MyLoginInvite.Record) -> some View {
        VStack(alignment: .leading) {
            Text(record.name ?? record.uid.map(String.init) ?? "—")
            Text(copy.text(record.entryType == "signup" ? "my_invite_entry_signup" : "my_invite_entry_login"))
                .font(.caption).foregroundStyle(.secondary)
            if let time = record.redeemedAt { Text(Date(timeIntervalSince1970: time / 1000), style: .date).font(.caption) }
        }
    }

    private func load(_ offset: Int) async {
        guard !loading else { return }
        let owner = plazaCurrentUID()
        guard owner > 0 else { failed = copy.text("my_invite_login_required"); return }
        loading = true
        failed = nil
        defer { loading = false }
        do {
            let page = try await LoginInviteAPI().mine(owner: owner, offset: offset)
            guard !Task.isCancelled, owner == plazaCurrentUID() else { return }
            let additions = page.records ?? []
            if offset == 0 { result = page; records = additions }
            else { records += additions }
            nextOffset = page.hasMore == true && !additions.isEmpty ? offset + additions.count : nil
        } catch { if !isCancellation(error) { failed = LoginInviteFailure.message(error, copy: copy) } }
    }
}
