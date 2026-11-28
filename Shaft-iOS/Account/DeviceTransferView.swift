import AVFoundation
import CoreImage.CIFilterBuiltins
import SwiftUI
import VisionKit

struct DeviceTransferView: View {
    let uid: Int64
    let onRestore: @MainActor () -> Void

    @Environment(OnboardingStore.self) private var l10n
    @Environment(\.scenePhase) private var scenePhase
    @State private var phase: Phase = .idle
    @State private var scan = false
    @State private var manualCode = ""
    @State private var manualEntry = false
    @State private var operation: Task<Void, Never>?
    @State private var session: UUID?
    @State private var approval: AsyncStream<Bool>.Continuation?
    @State private var result: LocalizedKey?
    @State private var previousIdleTimer: Bool?

    private enum Phase {
        case idle, starting, code(DeviceTransferCode), pairing(String, sending: Bool)
        case transferring(Int), applying, complete
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 22) {
                Text(l10n.t(.deviceTransferHint)).foregroundStyle(Theme.v3Text2)
                switch phase {
                case .idle, .complete:
                    if let result {
                        Label(l10n.t(result), systemImage: result == .deviceTransferDone ? "checkmark.circle" : "exclamationmark.circle")
                            .foregroundStyle(result == .deviceTransferDone ? Color.accentColor : Theme.v3Text1)
                    }
                    Button { start(sending: true) } label: { actionLabel(.deviceTransferSend, "qrcode") }
                        .buttonStyle(.borderedProminent)
                    if DataScannerViewController.isSupported {
                        Button(action: openScanner) { actionLabel(.deviceTransferReceive, "qrcode.viewfinder") }
                            .buttonStyle(.bordered)
                    }
                    Button(l10n.t(.deviceTransferEnterCode)) { manualEntry = true }
                        .frame(maxWidth: .infinity, minHeight: 44)
                case .starting:
                    ProgressView(l10n.t(.deviceTransferConnecting))
                case .code(let code):
                    if let image = Self.qrImage(code.text) {
                        Image(uiImage: image)
                            .interpolation(.none)
                            .resizable()
                            .scaledToFit()
                            .frame(maxWidth: 244)
                            .padding(16)
                            .background(.white)
                            .clipShape(.rect(cornerRadius: 16))
                            .frame(maxWidth: .infinity)
                            .accessibilityLabel(l10n.t(.deviceTransferQR))
                    }
                    Text(l10n.t(.deviceTransferScanHint))
                    Button(l10n.t(.deviceTransferCopyCode)) {
                        UIPasteboard.general.setItems([["public.utf8-plain-text": code.text]], options: [
                            .localOnly: true, .expirationDate: Date().addingTimeInterval(120)
                        ])
                    }
                case .pairing(let digits, let sending):
                    Text(l10n.t(sending ? .deviceTransferVerifyHint : .deviceTransferWaitApproval))
                    Text(digits)
                        .font(.montserratBold(44))
                        .monospacedDigit()
                        .frame(maxWidth: .infinity)
                        .textSelection(.enabled)
                    if sending, let approval {
                        Button(l10n.t(.deviceTransferApprove)) {
                            self.approval = nil
                            approval.yield(true)
                            approval.finish()
                        }
                        .buttonStyle(.borderedProminent)
                    }
                case .transferring(let percent):
                    ProgressView(value: Double(percent), total: 100) {
                        Text(l10n.t(.deviceTransferProgress))
                    } currentValueLabel: {
                        Text(percent, format: .percent.scale(1))
                    }
                case .applying:
                    ProgressView(l10n.t(.deviceTransferApplying))
                }
                if session != nil, !isApplying {
                    Button(l10n.t(.actionCancel), role: .cancel, action: cancel)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
            }
            .padding(22)
            .background(Theme.v3CardFill, in: .rect(cornerRadius: 22))
            .frame(maxWidth: 580)
            .padding(16)
            .frame(maxWidth: .infinity)
        }
        .background(Theme.v3Bg)
        .settingsToolbar(l10n.t(.deviceTransfer))
        .onDisappear {
            cancel()
            updateIdleTimer(keepAwake: false)
        }
        .onChange(of: session != nil || scan) { _, active in updateIdleTimer(keepAwake: active) }
        .onChange(of: scenePhase) { _, value in
            if value == .background, !isApplying { cancel() }
        }
        .sheet(isPresented: $scan, onDismiss: {
            if result == .deviceTransferCamera { manualEntry = true }
        }) {
            NavigationStack {
                TransferQRScanner { value in
                    guard scan else { return }
                    scan = false
                    receive(value)
                } onFailure: {
                    guard scan else { return }
                    result = .deviceTransferCamera
                    scan = false
                }
                .ignoresSafeArea(edges: .bottom)
                .navigationTitle(l10n.t(.deviceTransferReceive))
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button(l10n.t(.actionCancel)) { scan = false }
                    }
                }
            }
        }
        .alert(l10n.t(.deviceTransferEnterCode), isPresented: $manualEntry) {
            TextField("shaft-transfer:2", text: $manualCode)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
            Button(l10n.t(.actionCancel), role: .cancel) { manualCode = "" }
            Button(l10n.t(.deviceTransferConnect)) {
                receive(manualCode)
                manualCode = ""
            }
        }
    }

    private var isApplying: Bool { if case .applying = phase { true } else { false } }

    private func actionLabel(_ label: LocalizedKey, _ icon: String) -> some View {
        Label(l10n.t(label), systemImage: icon)
            .frame(maxWidth: .infinity, minHeight: 38)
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

    private func openScanner() {
        Task {
            let granted = await AVCaptureDevice.requestAccess(for: .video)
            if granted, DataScannerViewController.isAvailable {
                result = nil
                scan = true
            }
            else { result = .deviceTransferCamera; manualEntry = true }
        }
    }

    private func receive(_ value: String) {
        guard let code = DeviceTransferCode(value.trimmingCharacters(in: .whitespacesAndNewlines)) else {
            result = .deviceTransferInvalid
            return
        }
        start(sending: false, code: code)
    }

    private func start(sending: Bool, code: DeviceTransferCode? = nil) {
        guard session == nil else { return }
        phase = .starting
        result = nil
        let id = UUID()
        session = id
        let (approvals, continuation) = AsyncStream<Bool>.makeStream()
        if sending { approval = continuation }
        let hooks = DeviceTransfer.Hooks(
            code: { if session == id { phase = .code($0) } },
            pairing: { digits in
                guard session == id else { throw CancellationError() }
                phase = .pairing(digits, sending: sending)
                if sending {
                    var iterator = approvals.makeAsyncIterator()
                    guard await iterator.next() == true else { throw CancellationError() }
                }
            },
            progress: { if session == id { phase = .transferring($0) } },
            restoring: { if session == id { phase = .applying } }
        )
        operation = Task {
            defer {
                if session == id {
                    session = nil
                    approval?.finish()
                    approval = nil
                    operation = nil
                }
            }
            do {
                if let code {
                    try await DeviceTransfer.receive(uid: uid, code: code, hooks: hooks) { backup in
                        try await backup.apply(uid: uid)
                        onRestore()
                    }
                } else {
                    try await DeviceTransfer.send(uid: uid, hooks: hooks) { try await DeviceTransferBackup.snapshot(uid: uid) }
                }
                if session == id { phase = .complete; result = .deviceTransferDone }
            } catch where session == id && !Task.isCancelled {
                phase = .idle
                switch error as? DeviceTransferFailure {
                case .network: result = .deviceTransferNetwork
                case .account: result = .deviceTransferWrongAccount
                case .expired: result = .deviceTransferExpired
                case .statusUnknown: result = .deviceTransferStatusUnknown
                case .restore: result = .deviceTransferRestoreFailed
                default: result = .deviceTransferFailed
                }
            } catch {}
        }
    }

    private func cancel() {
        guard session != nil else { return }
        if isApplying { return }
        session = nil
        approval?.finish()
        approval = nil
        operation?.cancel()
        operation = nil
        phase = .idle
    }

    private static func qrImage(_ value: String) -> UIImage? {
        let filter = CIFilter.qrCodeGenerator()
        filter.message = Data(value.utf8)
        filter.correctionLevel = "M"
        guard let output = filter.outputImage?.transformed(by: .init(scaleX: 8, y: 8)),
              let image = CIContext().createCGImage(output, from: output.extent) else { return nil }
        return UIImage(cgImage: image)
    }
}

private struct TransferQRScanner: UIViewControllerRepresentable {
    let onFound: (String) -> Void
    let onFailure: () -> Void

    func makeCoordinator() -> Coordinator { Coordinator(onFound: onFound, onFailure: onFailure) }

    func makeUIViewController(context: Context) -> DataScannerViewController {
        let controller = DataScannerViewController(recognizedDataTypes: [.barcode(symbologies: [.qr])],
                                                   qualityLevel: .balanced, recognizesMultipleItems: false,
                                                   isHighlightingEnabled: true)
        controller.delegate = context.coordinator
        Task { @MainActor in
            do { try controller.startScanning() }
            catch { onFailure() }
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

        init(onFound: @escaping (String) -> Void, onFailure: @escaping () -> Void) {
            self.onFound = onFound
            self.onFailure = onFailure
        }

        func dataScanner(_ scanner: DataScannerViewController, didAdd addedItems: [RecognizedItem], allItems: [RecognizedItem]) {
            for case .barcode(let code) in addedItems {
                if let value = code.payloadStringValue, DeviceTransferCode(value) != nil {
                    scanner.stopScanning()
                    onFound(value)
                    return
                }
            }
        }

        func dataScanner(_ scanner: DataScannerViewController, becameUnavailableWithError error: DataScannerViewController.ScanningUnavailable) {
            onFailure()
        }
    }
}
