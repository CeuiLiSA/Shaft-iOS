import CoreImage.CIFilterBuiltins
import SwiftUI
import UIKit

/// Unauthenticated target-side QR & 8-digit PIN login screen (V3 styling).
/// Displays both a QR code and an 8-digit PIN backed by an ephemeral P-256 ECDH keypair
/// generated in memory; once approved by a logged-in device (e.g. Android), decrypts the
/// Pixiv session locally, signs in, and automatically kicks Cloud Sync V2.
struct QrLoginView: View {
    let auth: AuthViewModel

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase

    @State private var phase: Phase = .loading
    @State private var copiedPin = false
    @State private var activeSession: ActiveSession?
    @State private var createTask: Task<Void, Never>?
    @State private var pollingTask: Task<Void, Never>?
    @State private var sessionGeneration = 0
    @State private var previousIdleTimer: Bool?

    private let api = QrLoginAPI()

    private struct ActiveSession {
        let sessionId: String
        let pinCode: String
        let pollSecret: String
        let keySession: QrLoginKeySession
        var expiresAt: Date
        let pollIntervalNs: UInt64
    }

    private enum Phase: Equatable {
        case loading
        case waiting(qrText: String, pinCode: String, expiresAt: Date)
        case scanned(scannerName: String, scannerDevice: String, expiresAt: Date)
        case completing
        case rejected
        case expired
        case failed(LocalizedKey)
    }

    var body: some View {
        ScrollView {
            VStack(spacing: 16) {
                mainCard
                guideCard
            }
            .frame(maxWidth: 540)
            .padding(.horizontal, 16)
            .padding(.top, 12)
            .padding(.bottom, 28)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.v3Bg)
        .navigationTitle(l10n.t(.qrLoginTitle))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .cancellationAction) {
                Button(l10n.t(.actionCancel)) {
                    dismiss()
                }
            }
        }
        .onAppear {
            if activeSession == nil, createTask == nil, case .loading = phase {
                requestNewSession()
            }
        }
        .onDisappear {
            cancelActiveSession()
            updateIdleTimer(keepAwake: false)
        }
        .onChange(of: keepsAwake, initial: true) { _, active in
            updateIdleTimer(keepAwake: active)
        }
        .onChange(of: scenePhase) { _, next in
            guard next == .active else { return }
            switch phase {
            case .waiting(_, _, let expiresAt), .scanned(_, _, let expiresAt):
                if expiresAt <= Date() {
                    cancelActiveSession()
                    phase = .expired
                }
            default:
                break
            }
        }
    }

    private var keepsAwake: Bool {
        switch phase {
        case .waiting, .scanned, .completing: return true
        default: return false
        }
    }

    @ViewBuilder
    private var mainCard: some View {
        VStack(spacing: 18) {
            switch phase {
            case .loading:
                ProgressView()
                    .controlSize(.large)
                    .padding(.top, 20)
                Text(l10n.t(.qrLoginCreating))
                    .font(.subheadline)
                    .foregroundStyle(Theme.v3Text2)
                    .padding(.bottom, 12)

            case .waiting(let qrText, let pinCode, let expiresAt):
                VStack(spacing: 6) {
                    Text(l10n.t(.qrLoginCardTitle))
                        .font(.title3.weight(.bold))
                        .foregroundStyle(Theme.v3Text1)
                        .multilineTextAlignment(.center)
                    Text(l10n.t(.qrLoginCardSubtitle))
                        .font(.subheadline)
                        .foregroundStyle(Theme.v3Text2)
                        .multilineTextAlignment(.center)
                }

                if let image = Self.qrImage(qrText) {
                    Image(uiImage: image)
                        .interpolation(.none)
                        .resizable()
                        .scaledToFit()
                        .frame(width: 216, height: 216)
                        .padding(14)
                        .background(.white, in: .rect(cornerRadius: 18))
                        .shadow(color: .black.opacity(0.06), radius: 10, y: 4)
                        .accessibilityLabel(l10n.t(.qrLoginQrAccessibility))
                }

                countdownPill(expiresAt: expiresAt)

                HStack(spacing: 10) {
                    Rectangle().fill(Theme.v3Text2.opacity(0.2)).frame(height: 0.5)
                    Text(l10n.t(.qrLoginOrPinDivider))
                        .font(.caption.weight(.medium))
                        .foregroundStyle(Theme.v3Text2)
                        .fixedSize()
                    Rectangle().fill(Theme.v3Text2.opacity(0.2)).frame(height: 0.5)
                }
                .padding(.top, 2)

                VStack(spacing: 10) {
                    Text(QrLoginKeySession.formatPin(pinCode))
                        .font(.montserratBold(34))
                        .monospacedDigit()
                        .tracking(2.5)
                        .foregroundStyle(Theme.brand)
                        .frame(maxWidth: .infinity)
                        .padding(.vertical, 14)
                        .background(Theme.brand.opacity(0.08), in: .rect(cornerRadius: 16))
                        .textSelection(.enabled)
                        .accessibilityLabel(l10n.t(.qrLoginPinAccessibility, pinCode))

                    HStack(spacing: 12) {
                        Button {
                            UIPasteboard.general.setItems(
                                [["public.utf8-plain-text": pinCode]],
                                options: [.localOnly: true, .expirationDate: Date().addingTimeInterval(120)]
                            )
                            copiedPin = true
                            Task {
                                try? await Task.sleep(for: .seconds(1.8))
                                copiedPin = false
                            }
                        } label: {
                            Label(
                                l10n.t(copiedPin ? .qrLoginPinCopied : .qrLoginCopyPin),
                                systemImage: copiedPin ? "checkmark" : "doc.on.doc"
                            )
                            .font(.subheadline.weight(.semibold))
                            .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)

                        Button {
                            requestNewSession()
                        } label: {
                            Label(l10n.t(.qrLoginRefresh), systemImage: "arrow.clockwise")
                                .font(.subheadline.weight(.semibold))
                                .frame(maxWidth: .infinity, minHeight: 44)
                        }
                        .buttonStyle(.bordered)
                    }
                }

            case .scanned(let scannerName, let scannerDevice, let expiresAt):
                Image(systemName: "checkmark.shield.fill")
                    .font(.system(size: 48))
                    .foregroundStyle(Theme.brand)
                    .padding(.top, 8)
                Text(l10n.t(.qrLoginScannedTitle))
                    .font(.title3.weight(.bold))
                    .foregroundStyle(Theme.v3Text1)
                Text(scannedSubtitle(name: scannerName, device: scannerDevice))
                    .font(.subheadline)
                    .foregroundStyle(Theme.v3Text2)
                    .multilineTextAlignment(.center)
                countdownPill(expiresAt: expiresAt)
                ProgressView()
                    .padding(.vertical, 4)
                Button(l10n.t(.qrLoginRefresh)) {
                    requestNewSession()
                }
                .buttonStyle(.bordered)
                .frame(minHeight: 44)

            case .completing:
                ProgressView()
                    .controlSize(.large)
                    .padding(.top, 16)
                Text(l10n.t(.qrLoginCompletingTitle))
                    .font(.headline)
                    .foregroundStyle(Theme.v3Text1)
                Text(l10n.t(.qrLoginCompletingBody))
                    .font(.subheadline)
                    .foregroundStyle(Theme.v3Text2)
                    .multilineTextAlignment(.center)
                    .padding(.bottom, 8)

            case .rejected:
                statusResultView(
                    icon: "xmark.circle.fill",
                    tint: .orange,
                    title: l10n.t(.qrLoginRejectedTitle),
                    body: l10n.t(.qrLoginRejectedBody)
                )

            case .expired:
                statusResultView(
                    icon: "clock.badge.exclamationmark",
                    tint: Theme.brand,
                    title: l10n.t(.qrLoginExpiredTitle),
                    body: l10n.t(.qrLoginExpiredBody)
                )

            case .failed(let key):
                statusResultView(
                    icon: "exclamationmark.triangle.fill",
                    tint: .red,
                    title: l10n.t(.qrLoginFailedTitle),
                    body: l10n.t(key)
                )
            }
        }
        .padding(22)
        .frame(maxWidth: .infinity)
        .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
    }

    private var guideCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(l10n.t(.qrLoginGuideTitle))
                .font(.headline)
                .foregroundStyle(Theme.v3Text1)
            Text(l10n.t(.qrLoginGuideBody))
                .font(.subheadline)
                .foregroundStyle(Theme.v3Text2)
                .fixedSize(horizontal: false, vertical: true)
            Text(l10n.t(.qrLoginSecurityFootnote))
                .font(.caption)
                .foregroundStyle(Theme.brand)
                .padding(.top, 4)
        }
        .padding(20)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
    }

    @ViewBuilder
    private func statusResultView(icon: String, tint: Color, title: String, body: String) -> some View {
        Image(systemName: icon)
            .font(.system(size: 46))
            .foregroundStyle(tint)
            .padding(.top, 8)
        Text(title)
            .font(.title3.weight(.bold))
            .foregroundStyle(Theme.v3Text1)
            .multilineTextAlignment(.center)
        Text(body)
            .font(.subheadline)
            .foregroundStyle(Theme.v3Text2)
            .multilineTextAlignment(.center)
        Button {
            requestNewSession()
        } label: {
            Text(l10n.t(.qrLoginRegenerate))
                .font(.headline)
                .frame(maxWidth: .infinity, minHeight: 46)
        }
        .buttonStyle(.borderedProminent)
        .padding(.top, 4)
    }

    private func countdownPill(expiresAt: Date) -> some View {
        TimelineView(.periodic(from: .now, by: 1)) { timeline in
            let remaining = max(0, Int(ceil(expiresAt.timeIntervalSince(timeline.date))))
            let mins = remaining / 60
            let secs = remaining % 60
            let formatted = String(format: "%02d:%02d", mins, secs)
            Text(l10n.t(.qrLoginExpiresIn, formatted))
                .font(.caption.weight(.semibold))
                .monospacedDigit()
                .foregroundStyle(remaining <= 15 ? Color.orange : Theme.v3Text2)
                .padding(.horizontal, 12)
                .padding(.vertical, 5)
                .background(Theme.v3Bg, in: Capsule())
        }
    }

    private func scannedSubtitle(name: String, device: String) -> String {
        if !device.isEmpty && !name.isEmpty {
            return l10n.t(.qrLoginScannedByDeviceAndAccount, device, name)
        }
        if !device.isEmpty {
            return l10n.t(.qrLoginScannedByDevice, device)
        }
        return l10n.t(.qrLoginScannedGeneric)
    }

    // MARK: - Session Lifecycle & Polling

    private func requestNewSession() {
        cancelActiveSession()
        sessionGeneration += 1
        let generation = sessionGeneration
        copiedPin = false
        phase = .loading

        createTask = Task { @MainActor in
            await startNewSession(generation: generation)
        }
    }

    private func startNewSession(generation: Int) async {
        let keySession = QrLoginKeySession()
        let deviceName = Self.currentDeviceLabel()
        let appVersion = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "1.0"

        do {
            let created = try await api.create(
                deviceName: deviceName,
                appVersion: appVersion,
                targetPublicKey: keySession.publicKeyBase64Url
            )
            if Task.isCancelled || generation != sessionGeneration {
                // Superseded by a newer refresh or dismissal: cancel the orphaned server session.
                Task.detached(priority: .utility) { [api] in
                    await api.cancel(sessionId: created.sessionId, pollSecret: created.pollSecret)
                }
                return
            }

            let skewAdjustedExpiry = Date().addingTimeInterval(
                max(5, Double(created.expiresAt - created.serverTime) / 1000.0)
            )
            let intervalMs = max(800, min(5_000, created.pollIntervalMs))
            let session = ActiveSession(
                sessionId: created.sessionId,
                pinCode: created.pinCode,
                pollSecret: created.pollSecret,
                keySession: keySession,
                expiresAt: skewAdjustedExpiry,
                pollIntervalNs: UInt64(intervalMs) * 1_000_000
            )
            activeSession = session
            createTask = nil
            phase = .waiting(
                qrText: keySession.qrCodeString(sessionId: created.sessionId),
                pinCode: created.pinCode,
                expiresAt: skewAdjustedExpiry
            )
            beginPolling(session: session)
        } catch is CancellationError {
            return
        } catch let failure as QrLoginAPI.Failure {
            guard generation == sessionGeneration else { return }
            createTask = nil
            phase = .failed(mapFailureKey(failure))
        } catch {
            guard generation == sessionGeneration else { return }
            createTask = nil
            phase = .failed(.qrLoginErrorNetwork)
        }
    }

    private func beginPolling(session: ActiveSession) {
        pollingTask?.cancel()
        pollingTask = Task { @MainActor in
            var consecutiveErrors = 0
            while !Task.isCancelled {
                try? await Task.sleep(nanoseconds: session.pollIntervalNs)
                if Task.isCancelled { return }
                guard activeSession?.sessionId == session.sessionId else { return }

                do {
                    let reply = try await api.poll(sessionId: session.sessionId, pollSecret: session.pollSecret)
                    consecutiveErrors = 0
                    guard activeSession?.sessionId == session.sessionId else { return }

                    switch reply.status {
                    case "pending":
                        continue

                    case "scanned":
                        let nextExpiry: Date
                        if let exp = reply.expiresAt, let nowMs = reply.serverTime, exp > nowMs {
                            nextExpiry = Date().addingTimeInterval(Double(exp - nowMs) / 1000.0)
                        } else {
                            nextExpiry = activeSession?.expiresAt ?? session.expiresAt
                        }
                        activeSession?.expiresAt = nextExpiry
                        phase = .scanned(
                            scannerName: reply.scanner?.name ?? "",
                            scannerDevice: reply.scanner?.deviceName ?? "",
                            expiresAt: nextExpiry
                        )

                    case "approved":
                        guard let blob = reply.payload else {
                            activeSession = nil
                            phase = .failed(.qrLoginErrorDecrypt)
                            return
                        }
                        await finishApprovedLogin(session: session, scannerUid: reply.scanner?.uid, blob: blob)
                        return

                    case "rejected":
                        activeSession = nil
                        phase = .rejected
                        return

                    default:
                        activeSession = nil
                        phase = .expired
                        return
                    }
                } catch is CancellationError {
                    return
                } catch let failure as QrLoginAPI.Failure {
                    if failure.statusCode == 404 || failure.statusCode == 410 {
                        activeSession = nil
                        phase = .expired
                        return
                    }
                    if failure.statusCode == 503 || failure.statusCode == 401 || failure.statusCode == 403 {
                        activeSession = nil
                        phase = .failed(mapFailureKey(failure))
                        return
                    }
                    consecutiveErrors += 1
                    if consecutiveErrors >= 6 {
                        activeSession = nil
                        phase = .failed(mapFailureKey(failure))
                        return
                    }
                } catch {
                    consecutiveErrors += 1
                    if consecutiveErrors >= 6 {
                        activeSession = nil
                        phase = .failed(.qrLoginErrorNetwork)
                        return
                    }
                }
            }
        }
    }

    private func finishApprovedLogin(
        session: ActiveSession,
        scannerUid: Int64?,
        blob: QrLoginEncryptedBlob
    ) async {
        activeSession = nil
        phase = .completing
        do {
            let payload = try session.keySession.decryptPayload(sessionId: session.sessionId, blob: blob)
            let oauthSession = try payload.account.session(expectedUID: scannerUid)
            guard let uid = oauthSession.user?.id, uid > 0 else {
                phase = .failed(.qrLoginErrorDecrypt)
                return
            }

            try auth.accept(oauthSession)
            if payload.autoCloudSync != false {
                CloudSyncManager.shared.enableAndPullAfterQrLogin(
                    uid: uid,
                    followUpSyncPending: payload.cloudSyncPending == true
                )
            }
            dismiss()
        } catch {
            phase = .failed(.qrLoginErrorDecrypt)
        }
    }

    private func cancelActiveSession() {
        createTask?.cancel()
        createTask = nil
        pollingTask?.cancel()
        pollingTask = nil
        if let current = activeSession {
            activeSession = nil
            Task.detached(priority: .utility) { [api] in
                await api.cancel(sessionId: current.sessionId, pollSecret: current.pollSecret)
            }
        }
    }

    private func mapFailureKey(_ failure: QrLoginAPI.Failure) -> LocalizedKey {
        switch failure.statusCode {
        case 429: return .qrLoginErrorRateLimited
        case 501, 503: return .qrLoginErrorServerUnavailable
        default: return .qrLoginErrorNetwork
        }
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

    private static func qrImage(_ value: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: .init(scaleX: 8, y: 8)),
              let cgImage = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: cgImage)
    }
}
