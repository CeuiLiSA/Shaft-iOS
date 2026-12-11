import AVFoundation
import SwiftUI
import UIKit
import VisionKit

/// Logged-in scanner & 8-digit PIN entry view (V3 styling, symmetric with Android `QrLoginScanFragment`).
/// Authorizes another signed-out Shaft client via end-to-end encrypted P-256 ECDH + AES-256-GCM.
struct QrLoginScannerView: View {
    let auth: AuthViewModel

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.openURL) private var openURL
    @Environment(\.scenePhase) private var scenePhase

    @State private var inputMode: InputMode = .scan
    @State private var phase: Phase = .input
    @State private var pinInput: String = ""
    @State private var cameraAuth: AVAuthorizationStatus = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var activeTask: Task<Void, Never>?
    @State private var previousIdleTimer: Bool?

    private let api = QrLoginAPI()

    private enum InputMode: Hashable {
        case scan
        case pin
    }

    private struct ClaimedSession: Equatable {
        let sessionId: String
        let targetPublicKey: String
        let targetPlatform: String
        let targetDeviceName: String
        let syncMismatchOwnerUid: Int64?
        let viaPin: Bool
    }

    private enum Phase: Equatable {
        case notLoggedIn
        case input
        case claiming
        case confirm(ClaimedSession)
        case approving
        case complete
        case error(LocalizedKey)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 14) {
                switch phase {
                case .notLoggedIn:
                    notLoggedInCard
                case .input:
                    modeSwitcher
                    if inputMode == .scan {
                        scannerSection
                    } else {
                        pinSection
                    }
                    howToCard
                case .claiming:
                    busyCard(title: l10n.t(.qrLoginClaimingTitle), body: l10n.t(.qrLoginClaimingBody))
                case .confirm(let session):
                    confirmSection(session)
                case .approving:
                    busyCard(title: l10n.t(.qrLoginApprovingTitle), body: l10n.t(.qrLoginApprovingBody))
                case .complete:
                    completeCard
                case .error(let key):
                    errorCard(key)
                }
            }
            .frame(maxWidth: 580)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 32)
            .frame(maxWidth: .infinity)
        }
        .scrollDismissesKeyboard(.interactively)
        .background(Theme.v3Bg)
        .settingsToolbar(l10n.t(.qrLoginTitle))
        .onAppear {
            syncLoginState()
            refreshCameraStatus()
            if phase == .input, inputMode == .scan, cameraAuth == .notDetermined, DataScannerViewController.isSupported {
                requestCameraPermission()
            }
        }
        .onDisappear {
            cancelPendingSessionIfNeeded()
            activeTask?.cancel()
            activeTask = nil
            updateIdleTimer(keepAwake: false)
        }
        .onChange(of: auth.token?.user?.id) { _, _ in
            syncLoginState()
        }
        .onChange(of: scenePhase) { _, next in
            if next == .active {
                refreshCameraStatus()
            }
        }
        .onChange(of: keepsAwake, initial: true) { _, active in
            updateIdleTimer(keepAwake: active)
        }
    }

    private var keepsAwake: Bool {
        switch phase {
        case .input, .claiming, .confirm, .approving: return true
        default: return false
        }
    }

    // MARK: - Mode Switcher

    private var modeSwitcher: some View {
        HStack(spacing: 4) {
            modeTab(title: l10n.t(.qrLoginTabScan), mode: .scan)
            modeTab(title: l10n.t(.qrLoginTabPin), mode: .pin)
        }
        .padding(4)
        .background(Theme.brand.opacity(0.08), in: Capsule())
    }

    private func modeTab(title: String, mode: InputMode) -> some View {
        let selected = inputMode == mode
        return Button {
            inputMode = mode
            if mode == .scan {
                refreshCameraStatus()
                if cameraAuth == .notDetermined, DataScannerViewController.isSupported {
                    requestCameraPermission()
                }
            }
        } label: {
            Text(title)
                .font(.subheadline.weight(selected ? .bold : .medium))
                .foregroundStyle(selected ? Color.white : Theme.v3Text2)
                .frame(maxWidth: .infinity, minHeight: 42)
                .background(selected ? Theme.brand : Color.clear, in: Capsule())
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: - Input Sections

    @ViewBuilder
    private var scannerSection: some View {
        if DataScannerViewController.isSupported, DataScannerViewController.isAvailable, cameraAuth == .authorized {
            VStack(alignment: .leading, spacing: 14) {
                iconBadge("qrcode.viewfinder")
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.t(.qrLoginScanTitle))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.v3Text1)
                    Text(l10n.t(.qrLoginScanBody))
                        .font(.subheadline)
                        .foregroundStyle(Theme.v3Text2)
                }

                ZStack {
                    QrLoginCameraView(
                        onFound: { raw in handleScannedText(raw) },
                        onFailure: {
                            if case .input = phase {
                                phase = .error(.qrLoginErrorCamera)
                            }
                        }
                    )
                    RoundedRectangle(cornerRadius: 14)
                        .strokeBorder(.white.opacity(0.85), lineWidth: 2)
                        .padding(32)
                        .allowsHitTesting(false)
                }
                .frame(height: 268)
                .frame(maxWidth: .infinity)
                .background(Color.black)
                .clipShape(.rect(cornerRadius: 18))
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
        } else {
            VStack(alignment: .leading, spacing: 14) {
                iconBadge("qrcode.viewfinder")
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.t(.qrLoginPermissionTitle))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.v3Text1)
                    Text(l10n.t(.qrLoginPermissionBody))
                        .font(.subheadline)
                        .foregroundStyle(Theme.v3Text2)
                }

                if DataScannerViewController.isSupported, cameraAuth != .authorized {
                    Button {
                        if cameraAuth == .denied || cameraAuth == .restricted {
                            if let url = URL(string: UIApplication.openSettingsURLString) {
                                openURL(url)
                            }
                        } else {
                            requestCameraPermission()
                        }
                    } label: {
                        Text(l10n.t(cameraAuth == .denied || cameraAuth == .restricted ? .qrLoginOpenSettings : .qrLoginGrantCamera))
                            .font(.headline)
                            .frame(maxWidth: .infinity, minHeight: 46)
                    }
                    .buttonStyle(.borderedProminent)
                }

                Button {
                    inputMode = .pin
                } label: {
                    Text(l10n.t(.qrLoginSwitchToPin))
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
        }
    }

    private var pinSection: some View {
        let ready = pinInput.count == QrLoginCode.pinLength
        return VStack(alignment: .leading, spacing: 14) {
            iconBadge("qrcode.viewfinder")
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t(.qrLoginPinTitle))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.v3Text1)
                Text(l10n.t(.qrLoginPinBody))
                    .font(.subheadline)
                    .foregroundStyle(Theme.v3Text2)
            }

            TextField(
                l10n.t(.qrLoginPinHint),
                text: Binding(
                    get: { pinInput },
                    set: { next in
                        pinInput = String(next.filter { $0.isASCII && $0.isNumber }.prefix(QrLoginCode.pinLength))
                    }
                )
            )
            .keyboardType(.numberPad)
            .multilineTextAlignment(.center)
            .font(.montserratBold(26))
            .monospacedDigit()
            .tracking(3)
            .foregroundStyle(Theme.v3Text1)
            .padding(.horizontal, 16)
            .padding(.vertical, 14)
            .background(Theme.brand.opacity(0.08), in: .rect(cornerRadius: 16))
            .submitLabel(.done)
            .onSubmit {
                if ready { submitPin() }
            }

            Button {
                submitPin()
            } label: {
                Text(l10n.t(.qrLoginPinSubmit))
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent)
            .disabled(!ready)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
    }

    private var howToCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(l10n.t(.qrLoginGuideTitle))
                .font(.headline)
                .foregroundStyle(Theme.v3Text1)
            Text(l10n.t(.qrLoginScanGuideBody))
                .font(.subheadline)
                .foregroundStyle(Theme.v3Text2)
                .fixedSize(horizontal: false, vertical: true)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
    }

    // MARK: - Confirm / Status Cards

    private func confirmSection(_ session: ClaimedSession) -> some View {
        let deviceLabel = formatTargetDevice(platform: session.targetPlatform, deviceName: session.targetDeviceName)
        return VStack(spacing: 14) {
            VStack(alignment: .leading, spacing: 14) {
                iconBadge("qrcode.viewfinder")
                VStack(alignment: .leading, spacing: 6) {
                    Text(l10n.t(.qrLoginConfirmTitle, deviceLabel))
                        .font(.title2.weight(.bold))
                        .foregroundStyle(Theme.v3Text1)
                    Text(l10n.t(.qrLoginConfirmBody))
                        .font(.subheadline)
                        .foregroundStyle(Theme.v3Text2)
                }
                Text(l10n.t(.qrLoginSecurityFootnote))
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(Theme.brand)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 8)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .background(Theme.brand.opacity(0.08), in: .rect(cornerRadius: 12))
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.v3CardFill, in: .rect(cornerRadius: 28))

            VStack(alignment: .leading, spacing: 14) {
                if let user = auth.token?.user {
                    HStack(spacing: 14) {
                        MyAvatarView(userId: user.id, size: 48)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(user.name.isEmpty ? "UID \(user.id)" : user.name)
                                .font(.headline)
                                .foregroundStyle(Theme.v3Text1)
                                .lineLimit(1)
                            Text(user.account.isEmpty ? "UID \(user.id)" : "@\(user.account) · UID \(user.id)")
                                .font(.footnote)
                                .foregroundStyle(Theme.v3Text2)
                                .monospacedDigit()
                                .lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }
                }

                Button {
                    approve(session)
                } label: {
                    Text(l10n.t(.qrLoginConfirmAction))
                        .font(.headline)
                        .frame(maxWidth: .infinity, minHeight: 46)
                }
                .buttonStyle(.borderedProminent)

                Button {
                    cancelConfirmAndReturnToInput(sessionId: session.sessionId)
                } label: {
                    Text(l10n.t(.actionCancel))
                        .font(.subheadline.weight(.semibold))
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                .buttonStyle(.bordered)
            }
            .padding(20)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
        }
    }

    private func busyCard(title: String, body: String) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            iconBadge("qrcode.viewfinder")
            VStack(alignment: .leading, spacing: 6) {
                Text(title)
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.v3Text1)
                Text(body)
                    .font(.subheadline)
                    .foregroundStyle(Theme.v3Text2)
            }
            ProgressView()
                .frame(maxWidth: .infinity)
                .padding(.vertical, 6)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
    }

    private var completeCard: some View {
        VStack(alignment: .leading, spacing: 16) {
            Image(systemName: "checkmark")
                .font(.title3.weight(.bold))
                .foregroundStyle(.green)
                .frame(width: 48, height: 48)
                .background(Color.green.opacity(0.12), in: .rect(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t(.qrLoginCompleteTitle))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.v3Text1)
                Text(l10n.t(.qrLoginCompleteBody))
                    .font(.subheadline)
                    .foregroundStyle(Theme.v3Text2)
            }
            Button {
                dismiss()
            } label: {
                Text(l10n.t(.actionDone))
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.v3CardFill, in: .rect(cornerRadius: 28))
    }

    private func errorCard(_ key: LocalizedKey) -> some View {
        VStack(alignment: .leading, spacing: 14) {
            Image(systemName: "exclamationmark.triangle.fill")
                .font(.title3)
                .foregroundStyle(.orange)
                .frame(width: 48, height: 48)
                .background(Color.orange.opacity(0.12), in: .rect(cornerRadius: 14))
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t(.qrLoginErrorTitle))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.v3Text1)
                Text(l10n.t(key))
                    .font(.subheadline)
                    .foregroundStyle(Theme.v3Text2)
            }
            Button {
                pinInput = ""
                phase = .input
            } label: {
                Text(l10n.t(inputMode == .pin ? .qrLoginRetryPin : .qrLoginRescan))
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent)

            Button {
                dismiss()
            } label: {
                Text(l10n.t(.qrLoginClose))
                    .font(.subheadline.weight(.semibold))
                    .frame(maxWidth: .infinity, minHeight: 44)
            }
            .buttonStyle(.bordered)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
    }

    private var notLoggedInCard: some View {
        VStack(alignment: .leading, spacing: 14) {
            iconBadge("qrcode.viewfinder")
            VStack(alignment: .leading, spacing: 6) {
                Text(l10n.t(.qrLoginNotLoggedInTitle))
                    .font(.title2.weight(.bold))
                    .foregroundStyle(Theme.v3Text1)
                Text(l10n.t(.qrLoginNotLoggedInBody))
                    .font(.subheadline)
                    .foregroundStyle(Theme.v3Text2)
            }
            Button {
                dismiss()
            } label: {
                Text(l10n.t(.qrLoginClose))
                    .font(.headline)
                    .frame(maxWidth: .infinity, minHeight: 46)
            }
            .buttonStyle(.borderedProminent)
        }
        .padding(22)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.v3CardFill, in: .rect(cornerRadius: 28))
    }

    private func iconBadge(_ systemName: String) -> some View {
        Image(systemName: systemName)
            .font(.title3.weight(.semibold))
            .foregroundStyle(Theme.brand)
            .frame(width: 48, height: 48)
            .background(Theme.brand.opacity(0.1), in: .rect(cornerRadius: 14))
    }

    // MARK: - Actions

    private func syncLoginState() {
        let uid = auth.token?.user?.id ?? 0
        if uid <= 0 {
            activeTask?.cancel()
            activeTask = nil
            phase = .notLoggedIn
        } else if phase == .notLoggedIn {
            phase = .input
        }
    }

    private func refreshCameraStatus() {
        cameraAuth = AVCaptureDevice.authorizationStatus(for: .video)
    }

    private func requestCameraPermission() {
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            cameraAuth = granted ? .authorized : AVCaptureDevice.authorizationStatus(for: .video)
        }
    }

    private func handleScannedText(_ raw: String) {
        guard case .input = phase, inputMode == .scan else { return }
        guard let code = QrLoginCode.decode(raw) else {
            phase = .error(.qrLoginErrorInvalidCode)
            return
        }
        claim(sessionId: code.sessionId, pinCode: nil, expectedKeyHash: code.targetKeyHash, viaPin: false)
    }

    private func submitPin() {
        guard case .input = phase, inputMode == .pin else { return }
        guard let normalized = QrLoginCode.normalizePinCode(pinInput) else {
            phase = .error(.qrLoginErrorInvalidPin)
            return
        }
        claim(sessionId: nil, pinCode: normalized, expectedKeyHash: nil, viaPin: true)
    }

    private func claim(sessionId: String?, pinCode: String?, expectedKeyHash: Data?, viaPin: Bool) {
        guard let user = auth.token?.user, user.id > 0 else {
            phase = .notLoggedIn
            return
        }
        let uid = user.id
        let accountName = user.name.isEmpty ? user.account : user.name
        let deviceName = Self.currentDeviceLabel()

        activeTask?.cancel()
        phase = .claiming
        activeTask = Task { @MainActor in
            do {
                let scanned = try await api.scan(
                    uid: uid,
                    sessionId: sessionId,
                    pinCode: pinCode,
                    accountName: accountName,
                    deviceName: deviceName
                )
                try Task.checkCancellation()
                guard QrLoginCode.isValidSessionId(scanned.sessionId) else {
                    phase = .error(.qrLoginErrorNetwork)
                    return
                }
                if let expectedKeyHash,
                   !QrLoginCode.verifyTargetPublicKeyHash(targetPublicKeyBase64Url: scanned.targetPublicKey, expectedHash: expectedKeyHash) {
                    phase = .error(.qrLoginErrorInvalidCode)
                    return
                }
                // Validate curve point early before showing confirm screen.
                guard let rawPub = QrLoginKeySession.decodeBase64Url(scanned.targetPublicKey, expectedBytes: 65),
                      rawPub.first == 0x04 else {
                    phase = .error(.qrLoginErrorInvalidCode)
                    return
                }
                let mismatchOwner = await CloudSyncManager.shared.getMismatchedOwnerUid(uid: uid)
                try Task.checkCancellation()
                phase = .confirm(
                    ClaimedSession(
                        sessionId: scanned.sessionId,
                        targetPublicKey: scanned.targetPublicKey,
                        targetPlatform: scanned.targetPlatform ?? "",
                        targetDeviceName: scanned.targetDeviceName ?? "",
                        syncMismatchOwnerUid: mismatchOwner,
                        viaPin: viaPin
                    )
                )
            } catch is CancellationError {
                return
            } catch let failure as QrLoginAPI.Failure {
                phase = .error(mapFailureKey(failure, viaPin: viaPin))
            } catch {
                phase = .error(.qrLoginErrorNetwork)
            }
        }
    }

    private func approve(_ session: ClaimedSession) {
        guard let token = KeychainTokenStore.shared.load() ?? auth.token,
              let uid = token.user?.id, uid > 0 else {
            phase = .notLoggedIn
            return
        }

        activeTask?.cancel()
        phase = .approving
        let shouldAutoSync = session.syncMismatchOwnerUid == nil
        activeTask = Task { @MainActor in
            do {
                let handoff: QrSyncHandoffResult
                if shouldAutoSync {
                    handoff = await CloudSyncManager.shared.prepareForQrLoginHandoff(uid: uid)
                } else {
                    handoff = .skipped
                }
                try Task.checkCancellation()
                // Abort if account changed or signed out during background handoff.
                guard (KeychainTokenStore.shared.load()?.user?.id ?? 0) == uid else {
                    phase = .notLoggedIn
                    return
                }

                let payload = QrLoginPayload(
                    v: 1,
                    account: PortablePixivAccount(token),
                    autoCloudSync: shouldAutoSync,
                    cloudSyncPending: handoff == .inProgress,
                    sourcePlatform: "ios",
                    sourceDeviceName: Self.currentDeviceLabel()
                )
                let encrypted = try QrLoginKeySession.encryptPayload(
                    sessionId: session.sessionId,
                    targetPublicKeyBase64Url: session.targetPublicKey,
                    payload: payload
                )
                try await api.approve(uid: uid, sessionId: session.sessionId, blob: encrypted)
                try Task.checkCancellation()
                phase = .complete
            } catch is CancellationError {
                return
            } catch let failure as QrLoginAPI.Failure {
                phase = .error(mapFailureKey(failure, viaPin: session.viaPin))
            } catch {
                phase = .error(.qrLoginErrorNetwork)
            }
        }
    }

    private func cancelConfirmAndReturnToInput(sessionId: String) {
        fireReject(sessionId: sessionId)
        pinInput = ""
        phase = .input
    }

    private func cancelPendingSessionIfNeeded() {
        if case .confirm(let session) = phase {
            fireReject(sessionId: session.sessionId)
        }
    }

    private func fireReject(sessionId: String) {
        guard let uid = auth.token?.user?.id, uid > 0 else { return }
        let api = self.api
        Task.detached(priority: .utility) {
            await api.reject(uid: uid, sessionId: sessionId)
        }
    }

    private func mapFailureKey(_ failure: QrLoginAPI.Failure, viaPin: Bool) -> LocalizedKey {
        switch failure.statusCode {
        case 400:
            return failure.code == "invalid_pin" ? .qrLoginErrorInvalidPin : .qrLoginErrorInvalidCode
        case 401, 403:
            return .qrLoginErrorUnauthorized
        case 404:
            return (viaPin || failure.code == "pin_invalid") ? .qrLoginErrorInvalidPin : .qrLoginErrorExpired
        case 409:
            return failure.code == "already_scanned" ? .qrLoginErrorAlreadyScanned : .qrLoginErrorExpired
        case 410:
            return .qrLoginErrorExpired
        case 429:
            return .qrLoginErrorRateLimited
        case 501, 503:
            return .qrLoginErrorServerUnavailable
        default:
            return .qrLoginErrorNetwork
        }
    }

    private func formatTargetDevice(platform: String, deviceName: String) -> String {
        let platformLabel: String
        switch platform.lowercased() {
        case "ios": platformLabel = "iOS"
        case "android": platformLabel = "Android"
        case "web": platformLabel = "Web"
        case "desktop": platformLabel = "Desktop"
        default: platformLabel = ""
        }
        let device = deviceName.trimmingCharacters(in: .whitespacesAndNewlines)
        if !device.isEmpty && !platformLabel.isEmpty && !device.localizedCaseInsensitiveContains(platformLabel) {
            return "\(device) (\(platformLabel))"
        }
        if !device.isEmpty { return device }
        if !platformLabel.isEmpty { return l10n.t(.qrLoginDevicePlatformFallback, platformLabel) }
        return l10n.t(.qrLoginDeviceUnknown)
    }

    private func updateIdleTimer(keepAwake: Bool) {
        if keepAwake, previousIdleTimer == nil {
            previousIdleTimer = UIApplication.shared.isIdleTimerDisabled
            UIApplication.shared.isIdleTimerDisabled = true
        } else if !keepAwake, let previousIdleTimer {
            UIApplication.shared.isIdleTimerDisabled = previousIdleTimer
            self.previousIdleTimer = nil
        }
    }

    private static func currentDeviceLabel() -> String {
        let model = UIDevice.current.model.trimmingCharacters(in: .whitespacesAndNewlines)
        let version = UIDevice.current.systemVersion.trimmingCharacters(in: .whitespacesAndNewlines)
        if !model.isEmpty && !version.isEmpty {
            return "\(model) · iOS \(version)"
        }
        return model.isEmpty ? "iOS" : model
    }
}

private struct QrLoginCameraView: UIViewControllerRepresentable {
    let onFound: (String) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator {
        Coordinator(onFound: onFound, onFailure: onFailure)
    }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(
            recognizedDataTypes: [.barcode(symbologies: [.qr])],
            qualityLevel: .balanced,
            recognizesMultipleItems: false,
            isHighlightingEnabled: true
        )
        controller.delegate = context.coordinator
        Task { @MainActor in
            do {
                try controller.startScanning()
            } catch {
                onFailure()
            }
        }
        return controller
    }

    func updateUIViewController(_ controller: DataScannerViewController, context: Context) {}

    static func dismantleUIViewController(_ controller: DataScannerViewController, coordinator: Coordinator) {
        controller.stopScanning()
    }

    final class Coordinator: NSObject, DataScannerViewControllerDelegate {
        let onFound: (String) -> Void
        let onFailure: () -> Void
        private var delivered = false

        init(onFound: @escaping (String) -> Void, onFailure: @escaping () -> Void) {
            self.onFound = onFound
            self.onFailure = onFailure
        }

        func dataScanner(
            _ scanner: DataScannerViewController,
            didAdd addedItems: [RecognizedItem],
            allItems: [RecognizedItem]
        ) {
            guard !delivered else { return }
            for case .barcode(let code) in addedItems {
                if let value = code.payloadStringValue, !value.isEmpty {
                    delivered = true
                    scanner.stopScanning()
                    onFound(value)
                    return
                }
            }
        }

        func dataScanner(
            _ scanner: DataScannerViewController,
            becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable
        ) {
            guard !delivered else { return }
            onFailure()
        }
    }
}
