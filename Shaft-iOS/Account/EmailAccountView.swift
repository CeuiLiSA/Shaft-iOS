import SwiftUI

struct EmailAccountView: View {
    enum Mode { case backup, restore }
    let auth: AuthViewModel
    let mode: Mode

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss
    @FocusState private var focusesCode: Bool
    @State private var email = ""
    @State private var code = ""
    @State private var sentEmail: String?
    @State private var nextSendAt = Date.distantPast
    @State private var status: AccountBackupAPI.Status?
    @State private var message: LocalizedKey?
    @State private var failed = false
    @State private var busy = false
    @State private var checking = false
    @State private var confirmDelete = false
    @State private var showingRestore = false
    @State private var operation: Task<Void, Never>?

    private let api = AccountBackupAPI()
    private var uid: Int64 { auth.token?.user?.id ?? 0 }
    private var cleanEmail: String { email.trimmingCharacters(in: .whitespacesAndNewlines).lowercased() }

    var body: some View {
        Form {
            if checking {
                ProgressView()
            } else if mode == .backup, let status, status.bound {
                Section {
                    LabeledContent(l10n.t(.accountEmail), value: status.emailMasked ?? "—")
                    if let updated = status.updatedAt, updated > 0 {
                        Text(Date(timeIntervalSince1970: Double(updated) / 1000).formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(Theme.v3Text2)
                    }
                    Button(l10n.t(.accountUnbind), role: .destructive) { confirmDelete = true }.disabled(busy)
                }
            } else {
                Section {
                    TextField(l10n.t(.accountEmail), text: $email)
                        .textContentType(.emailAddress)
                        .keyboardType(.emailAddress)
                        .textInputAutocapitalization(.never)
                        .autocorrectionDisabled()
                        .disabled(busy)
                    TimelineView(.periodic(from: .now, by: 1)) { timeline in
                        let remaining = max(0, Int(ceil(nextSendAt.timeIntervalSince(timeline.date))))
                        Button(remaining == 0 ? l10n.t(.accountSendCode) : l10n.t(.accountResendIn, String(remaining))) {
                            sendCode()
                        }
                        .disabled(busy || remaining > 0 || !validAccountEmail(cleanEmail))
                    }
                    if sentEmail == cleanEmail {
                        TextField(l10n.t(.accountVerificationCode), text: $code)
                            .textContentType(.oneTimeCode)
                            .keyboardType(.numberPad)
                            .focused($focusesCode)
                            .disabled(busy)
                        Button(l10n.t(.accountVerify), action: verify)
                            .disabled(busy || code.utf8.count != 6)
                    }
                } footer: {
                    Text(l10n.t(mode == .backup ? .accountBackupHint : .accountRestoreHint))
                }
            }
            if busy { ProgressView() }
            if let message { Text(l10n.t(message)).foregroundStyle(failed ? Color.red : Theme.v3Text2) }
            if mode == .backup {
                Button(l10n.t(.loginRestoreEmail)) { showingRestore = true }.disabled(busy || checking)
            }
        }
        .scrollContentBackground(.hidden)
        .background(Theme.v3Bg)
        .settingsToolbar(l10n.t(mode == .backup ? .stEmailBackup : .loginRestoreEmail))
        .task { if mode == .backup { await reloadStatus() } }
        .onDisappear { operation?.cancel() }
        .onChange(of: email) { _, _ in
            if sentEmail != cleanEmail { code = "" }
        }
        .onChange(of: code) { _, input in
            let digits = String(input.filter { $0.isASCII && $0.isNumber }.prefix(6))
            if digits != input { code = digits }
            else if digits.count == 6 { verify() }
        }
        .confirmationDialog(l10n.t(.accountUnbindConfirm), isPresented: $confirmDelete, titleVisibility: .visible) {
            Button(l10n.t(.accountUnbind), role: .destructive, action: unbind)
            Button(l10n.t(.actionCancel), role: .cancel) {}
        }
        .sheet(isPresented: $showingRestore) {
            NavigationStack { EmailAccountView(auth: auth, mode: .restore) }
        }
    }

    private func reloadStatus() async {
        guard uid > 0 else { return }
        checking = true
        defer { checking = false }
        do { status = try await api.status(uid: uid) }
        catch where !Task.isCancelled { show(error) }
        catch {}
    }

    private func sendCode() {
        let address = cleanEmail
        guard validAccountEmail(address), Date() >= nextSendAt else { return }
        run {
            try await api.request(email: address, restoring: mode == .restore)
            try Task.checkCancellation()
            sentEmail = address
            code = ""
            nextSendAt = Date().addingTimeInterval(60)
            message = .accountCodeSent
            focusesCode = true
        }
    }

    private func verify() {
        let address = cleanEmail
        let verification = code
        let accountID = uid
        guard sentEmail == address, verification.utf8.count == 6,
              verification.allSatisfy({ $0.isASCII && $0.isNumber }) else { return }
        run {
            focusesCode = false
            if mode == .backup {
                try await api.backup(email: address, code: verification, uid: accountID)
                try Task.checkCancellation()
                status = .init(bound: true, emailMasked: Self.mask(address),
                               updatedAt: ShaftBackupBridge.milliseconds(Date()))
                message = .accountBackedUp
                code = ""
                sentEmail = nil
            } else {
                let session = try await api.restore(email: address, code: verification)
                try Task.checkCancellation()
                try auth.accept(session)
                dismiss()
            }
        }
    }

    private func unbind() {
        let accountID = uid
        run {
            try await api.delete(uid: accountID)
            try Task.checkCancellation()
            status = nil
            sentEmail = nil
            code = ""
            email = ""
            nextSendAt = .distantPast
            message = .accountUnbound
        }
    }

    private func run(_ work: @escaping @MainActor () async throws -> Void) {
        guard !busy else { return }
        busy = true
        failed = false
        message = nil
        operation = Task {
            defer { busy = false }
            do { try await work() }
            catch where !Task.isCancelled { show(error) }
            catch {}
        }
    }

    private func show(_ error: any Error) {
        failed = true
        switch (error as? AccountBackupAPI.Failure)?.code {
        case "bad_code": message = .accountWrongCode
        case "expired", "too_many_attempts", "no_code": message = .accountExpiredCode
        case "not_found": message = .accountNoBackup
        case "rate_limited": message = .accountRateLimited
        case "send_failed": message = .accountSendFailed
        default: message = .accountRequestFailed
        }
    }

    private static func mask(_ email: String) -> String {
        guard let separator = email.firstIndex(of: "@"), let first = email.first else { return "—" }
        return "\(first)•••\(email[separator...])"
    }
}
