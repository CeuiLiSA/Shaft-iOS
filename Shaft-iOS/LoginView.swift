import SwiftUI

@MainActor
@Observable
final class AuthViewModel {
    var token: PixivOAuthResponse?
    var isLoading = false
    var errorMessage: String?

    private(set) var savedUsers: [PixivOAuthUser] = []
    @ObservationIgnored private let loginSession = PixivLoginSession(client: PixivOAuthClient(config: .pixivAndroid))
    @ObservationIgnored private let store = KeychainTokenStore.shared

    init(restoresSession: Bool = true) {
        token = restoresSession ? store.load() : nil
        if restoresSession {
            reloadAccounts()
            InteractionStore.useAccount(token?.user?.id ?? 0)
            connectAccount()
        }
    }

    func login(provisional: Bool = false, inviteCode: String? = nil) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        errorMessage = nil

        switch await loginSession.login(provisional: provisional, ephemeral: token != nil) {
        case .success(let response, _):
            do {
                try accept(response)
                if let inviteCode, let uid = response.user?.id {
                    LoginInviteRedemption.shared.set(owner: uid, code: inviteCode, signup: provisional)
                }
            } catch { errorMessage = error.localizedDescription }
        case .failure(let failure):
            if case .userCancelled = failure { return }
            errorMessage = failure.message
        }
    }

    func accept(_ response: PixivOAuthResponse) throws {
        try store.save(response)
        updateSession(response)
    }

    func select(_ uid: Int64) {
        do { updateSession(try store.select(uid)) }
        catch { errorMessage = error.localizedDescription }
    }

    func remove(_ uid: Int64) {
        do {
            UserFolderStore.shared.purgeRemovedAccount(uid)
            HistoryCloud.shared.logoutAccount(uid)
            updateSession(try store.remove(uid))
        }
        catch { errorMessage = error.localizedDescription }
    }

    func reloadAccounts() {
        savedUsers = store.savedUsers()
    }

    func refresh(expectedUID: Int64? = nil) async {
        guard !isLoading, let current = store.load() else { return }
        guard expectedUID == nil || current.user?.id == expectedUID else { return }
        isLoading = true
        defer { isLoading = false }
        errorMessage = nil
        guard await AuthTokenProvider.shared.refreshAccessToken(rejected: current.accessToken, uid: current.user?.id) != nil else {
            if !Task.isCancelled, store.load()?.user?.id == current.user?.id {
                errorMessage = "Could not refresh the Pixiv session."
            }
            return
        }
        guard let fresh = store.load(), fresh.user?.id == current.user?.id else { return }
        updateSession(fresh)
    }

    func logout() {
        if let uid = token?.user?.id { remove(uid) }
    }

    private func updateSession(_ response: PixivOAuthResponse?) {
        let previous = token?.user?.id
        let nextUid = response?.user?.id ?? 0
        InteractionStore.useAccount(nextUid)
        token = response
        errorMessage = nil
        reloadAccounts()
        // Keep the logout/re-login boundary visible to HistoryCloud even when
        // the same UID signs back in quickly (`0004e65e3`).
        HistoryCloud.shared.activate(nextUid, forceReset: previous != nextUid || nextUid == 0)
        if previous != nextUid {
            BookmarkMirrorObserved.shared.activeShelfKey = nil
            BookmarkMirrorObserved.shared.apply(states: [], ownerCount: 0)
            BookmarkMirrorService.shared.kick("account changed")
            ShaftChatGateway.shared.stop()
            connectAccount()
        }
    }

    private func connectAccount() {
        guard let uid = token?.user?.id else { return }
        Task {
            guard store.load()?.user?.id == uid else { return }
            await ShaftEventReporter.shared.bindUid(uid)
        }
        ShaftChatGateway.shared.start(uid: uid)
    }
}

/// 1:1 port of upstream `page_login.xml` + `FragmentLogin`'s login page: the
/// tunnel keeps running behind a scrim; everything sits in a bottom-pinned
/// column — two white pill buttons (login / register), the email-restore
/// entry, then the terms checkbox row. Both buttons gate on the checkbox
/// (`read_agreement` alert) and show the proxy-hint dialog before starting
/// OAuth, exactly like `checkAndNext` → `openProxyHint`.
struct LoginView: View {
    @Bindable var auth: AuthViewModel
    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.openURL) private var openURL

    @State private var termsAccepted = false
    @State private var showProxyHint = false
    @State private var showInvite = false
    @State private var inviteCode: String?
    @State private var confirmedInviteStep = false
    @State private var showReadAgreement = false
    @State private var showEmailRestore = false
    @State private var showQrLogin = false
    @State private var pendingProvisional = false

    var body: some View {
        ZStack {
            TunnelBackgroundView()
                .ignoresSafeArea()
            LoginScrimGradient()
                .ignoresSafeArea()

            VStack(spacing: 0) {
                Spacer()

                if let msg = auth.errorMessage {
                    Text(msg)
                        .font(.footnote)
                        .foregroundStyle(.red)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 30)
                        .padding(.bottom, 12)
                }

                if !auth.savedUsers.isEmpty {
                    Menu {
                        ForEach(auth.savedUsers, id: \.id) { user in
                            Button(user.name) { auth.select(user.id) }
                        }
                    } label: {
                        Label(l10n.t(.stAccountManage), systemImage: "person.2")
                            .foregroundStyle(.white)
                            .padding(12)
                    }
                    .disabled(auth.isLoading)
                }

                whiteActionButton(l10n.t(.loginNow)) { attempt(provisional: false) }
                    .padding(.bottom, 10)
                whiteActionButton(l10n.t(.signNow)) { attempt(provisional: true) }
                    .padding(.bottom, 10)

                qrLoginActionButton(l10n.t(.qrLoginAction)) { showQrLogin = true }
                    .padding(.bottom, 10)

                Button { showEmailRestore = true } label: {
                    Text(l10n.t(.loginRestoreEmail))
                        .font(.system(size: 13))
                        .foregroundStyle(.white)
                        .padding(.horizontal, 12)
                        .padding(.vertical, 6)
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
                .opacity(0.85)
                .padding(.bottom, 14)

                termsRow
            }

            // Upstream `loading_spinner`: bare white indeterminate, centered.
            if auth.isLoading {
                ProgressView()
                    .controlSize(.large)
                    .tint(.white)
            }
        }
        .preferredColorScheme(.dark)
        .alert(l10n.t(.loginProxyTitle), isPresented: $showProxyHint) {
            Button(l10n.t(.actionCancel), role: .cancel) { inviteCode = nil }
            Button(l10n.t(.loginProxyConfirm)) {
                let code = inviteCode
                inviteCode = nil
                Task { await auth.login(provisional: pendingProvisional, inviteCode: code) }
            }
        } message: {
            Text(l10n.t(.loginProxyMessage))
        }
        .alert(l10n.t(.readAgreement), isPresented: $showReadAgreement) {
            Button("OK", role: .cancel) {}
        }
        .sheet(isPresented: $showInvite, onDismiss: {
            if inviteCode != nil || confirmedInviteStep {
                confirmedInviteStep = false
                showProxyHint = true
            }
        }) {
            LoginInviteSheet { code in
                inviteCode = code
                confirmedInviteStep = true
                showInvite = false
            }
        }
        .sheet(isPresented: $showEmailRestore) {
            NavigationStack { EmailAccountView(auth: auth, mode: .restore) }
        }
        .sheet(isPresented: $showQrLogin) {
            NavigationStack { QrLoginView(auth: auth) }
        }
    }

    /// Upstream `checkAndNext`: terms checkbox gates both buttons; then the
    /// proxy-hint dialog confirms before the OAuth tab opens.
    private func attempt(provisional: Bool) {
        guard termsAccepted else { showReadAgreement = true; return }
        pendingProvisional = provisional
        inviteCode = nil
        showInvite = true
    }

    /// `round_corner_white_r20` pill: 50pt tall, white r16, Montserrat
    /// SemiBold 16, black label, 30pt side margins.
    private func whiteActionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.montserratSemiBold(16))
                .foregroundStyle(.black)
                .frame(maxWidth: .infinity)
                .frame(height: 50)
                .background(.white, in: .rect(cornerRadius: 16))
        }
        .buttonStyle(.plain)
        .disabled(auth.isLoading)
        .padding(.horizontal, 30)
    }

    /// Translucent frosted-glass pill below Login/Register for cross-device QR & 8-digit PIN sign-in.
    private func qrLoginActionButton(_ title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 8) {
                Image(systemName: "qrcode")
                    .font(.system(size: 16, weight: .semibold))
                Text(title)
                    .font(.montserratSemiBold(16))
            }
            .foregroundStyle(.white)
            .frame(maxWidth: .infinity)
            .frame(height: 50)
            .background(.ultraThinMaterial, in: .rect(cornerRadius: 16))
            .overlay(
                RoundedRectangle(cornerRadius: 16)
                    .strokeBorder(.white.opacity(0.28), lineWidth: 0.8)
            )
        }
        .buttonStyle(.plain)
        .disabled(auth.isLoading)
        .padding(.horizontal, 30)
    }

    /// `checkbox_one`: 40×40 tap target with the 18pt box (faint outlined
    /// square unchecked / the upstream `terms_checked` asset checked), and the
    /// 12pt terms text whose ToS / privacy-policy spans open pixiv's pages.
    private var termsRow: some View {
        HStack(alignment: .top, spacing: 0) {
            Button { termsAccepted.toggle() } label: {
                Group {
                    if termsAccepted {
                        Image("terms_checked")
                            .resizable()
                            .frame(width: 18, height: 18)
                    } else {
                        RoundedRectangle(cornerRadius: 5)
                            .strokeBorder(.white.opacity(0.4), lineWidth: 0.5)
                            .background(
                                RoundedRectangle(cornerRadius: 5).fill(.white.opacity(0.048))
                            )
                            .frame(width: 18, height: 18)
                    }
                }
                .padding(.top, 12)
                .frame(width: 40, height: 40, alignment: .top)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)

            Text(termsText)
                .font(.system(size: 12))
                .foregroundStyle(.white)
                .tint(.white)
                .padding(.top, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.leading, 20)
        .padding(.trailing, 34)
    }

    private var termsText: AttributedString {
        let tos = l10n.t(.termsOfService)
        let pp = l10n.t(.privacyPolicy)
        var attr = AttributedString(String(format: l10n.t(.landingTermsBase), tos, pp))
        if let r = attr.range(of: tos) {
            attr[r].link = URL(string: "https://www.pixiv.net/terms/?page=term&appname=pixiv_ios")
            attr[r].underlineStyle = .single
        }
        if let r = attr.range(of: pp) {
            attr[r].link = URL(string: "https://www.pixiv.net/terms/?page=privacy&appname=pixiv_ios")
            attr[r].underlineStyle = .single
        }
        return attr
    }
}

struct LoggedInView: View {
    @Bindable var auth: AuthViewModel
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        VStack(spacing: 16) {
            Image(systemName: "checkmark.seal.fill")
                .font(.system(size: 56))
                .foregroundStyle(.green)

            if let user = auth.token?.user {
                Text(user.name).font(.title2.bold())
                Text("@\(user.account)").foregroundStyle(.secondary)
                Text("ID \(user.id)").font(.footnote).foregroundStyle(.tertiary)
            }

            if let token = auth.token {
                GroupBox(l10n.t(.tokenTitle)) {
                    VStack(alignment: .leading, spacing: 6) {
                        Text(l10n.t(.tokenAccess)).font(.caption.bold())
                        Text(token.accessToken).font(.caption.monospaced()).lineLimit(2).truncationMode(.middle)
                        let formatted = token.expiresAt.formatted(date: .omitted, time: .shortened)
                        Text(l10n.t(.tokenExpiresFormat, formatted))
                            .font(.caption2).foregroundStyle(.secondary)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .padding(.horizontal)
            }

            HStack {
                Button(l10n.t(.actionRefresh)) { Task { await auth.refresh() } }
                    .buttonStyle(.bordered)
                Button(l10n.t(.actionLogOut), role: .destructive) { auth.logout() }
                    .buttonStyle(.bordered)
            }
            .disabled(auth.isLoading)

            if let msg = auth.errorMessage {
                Text(msg).font(.footnote).foregroundStyle(.red)
            }
        }
        .padding()
    }
}
