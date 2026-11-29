import SwiftUI
import ImageIO

/// Lets the provider handle its own upload form and verification in WebKit.
struct ReverseImageSearchView: View {
    @Environment(OnboardingStore.self) private var l10n

    var body: some View {
        List {
            NavigationLink(value: AppRoute.webArticle(url: "https://saucenao.com/")) {
                Label("SauceNAO", systemImage: "photo.badge.magnifyingglass")
            }
            NavigationLink(value: AppRoute.webArticle(url: "https://ascii2d.net/")) {
                Label("ascii2d", systemImage: "photo.badge.magnifyingglass")
            }
        }
        .navigationTitle(l10n.t(.drawerReverseSearch))
        .navigationBarTitleDisplayMode(.inline)
    }
}

struct DrawerNetworkTestView: View {
    @Environment(OnboardingStore.self) private var l10n
    @State private var selected = Set(NetworkProbe.allCases)
    @State private var results: [NetworkProbe: NetworkProbeResult] = [:]
    @State private var artworkResult: NetworkProbeResult?
    @State private var artworkID = ""
    @State private var request: Request?
    @State private var copied = false

    private struct Request {
        let id = UUID()
        let probes: Set<NetworkProbe>
        var artwork: Int64?
    }

    var body: some View {
        Form {
            Section(l10n.t(.drawerNetworkTargets)) {
                ForEach(NetworkProbe.allCases) { probe in
                    Toggle(isOn: Binding(get: { selected.contains(probe) }, set: { enabled in
                        if enabled { selected.insert(probe) } else { selected.remove(probe) }
                    })) {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(probe.name)
                            if let result = results[probe] { status(result) }
                        }
                    }
                    .disabled(request != nil)
                }
                Button(l10n.t(request == nil ? .drawerNetworkStart : .drawerNetworkRunning)) {
                    results = [:]
                    request = Request(probes: selected)
                }
                .disabled(request != nil || selected.isEmpty)
            }
            Section(l10n.t(.drawerNetworkArtwork)) {
                TextField(l10n.t(.drawerNetworkArtworkID), text: $artworkID)
                    .keyboardType(.numberPad)
                Button(l10n.t(.drawerNetworkProbeArtwork)) {
                    guard let id = parsedID else { return }
                    artworkResult = nil
                    request = Request(probes: [], artwork: id)
                }
                .disabled(parsedID == nil || request != nil)
                if let artworkResult { status(artworkResult) }
            }
            if request != nil {
                Button(l10n.t(.actionCancel), role: .cancel) { request = nil }
            }
            if !results.isEmpty || artworkResult != nil {
                Button(l10n.t(.drawerNetworkCopy)) {
                    var rows = NetworkProbe.allCases.compactMap { probe in
                        results[probe].map { "\(probe.name) · \(line($0))" }
                    }
                    if let artworkResult { rows.append(line(artworkResult)) }
                    UIPasteboard.general.string = rows.joined(separator: "\n")
                    copied = true
                }
            }
        }
        .navigationTitle(l10n.t(.drawerNetworkTest))
        .navigationBarTitleDisplayMode(.inline)
        .alert(l10n.t(.drawerNetworkCopied), isPresented: $copied) { Button(l10n.t(.actionDone)) {} }
        .task(id: request?.id) {
            if let request { await run(request) }
        }
    }

    private var parsedID: Int64? {
        guard let id = Int64(artworkID.trimmingCharacters(in: .whitespacesAndNewlines)), id > 0 else { return nil }
        return id
    }

    private func status(_ result: NetworkProbeResult) -> some View {
        Label(line(result), systemImage: result.ok ? "checkmark.circle" : "exclamationmark.circle")
            .font(.subheadline)
            .foregroundStyle(result.ok ? Theme.v3Text2 : Theme.v3Danger)
    }

    private func line(_ result: NetworkProbeResult) -> String {
        if let status = result.status {
            return "HTTP \(status) · \(result.ms) ms" + (result.ok ? "" : " · \(l10n.t(.drawerNetworkFailed))")
        }
        if result.ok { return "\(result.ms) ms" }
        return "\(l10n.t(.drawerNetworkFailed)) · \(result.code ?? 0)"
    }

    private func run(_ request: Request) async {
        let api = PixivAPI.make(tokenProvider: AuthTokenProvider.shared)
        if let id = request.artwork {
            let result = await NetworkProbe.app.test(api: api, artwork: id)
            if !Task.isCancelled, self.request?.id == request.id { artworkResult = result }
        } else {
            await withTaskGroup(of: (NetworkProbe, NetworkProbeResult).self) { group in
                for probe in request.probes {
                    group.addTask { (probe, await probe.test(api: api)) }
                }
                for await (probe, result) in group {
                    if !Task.isCancelled, self.request?.id == request.id { results[probe] = result }
                }
            }
        }
        if self.request?.id == request.id { self.request = nil }
    }
}

private enum NetworkProbe: CaseIterable, Identifiable, Sendable {
    case app, web, image, shaft
    var id: Self { self }
    var name: String {
        switch self {
        case .app: "Pixiv App API"
        case .web: "Pixiv Web"
        case .image: "Pixiv CDN"
        case .shaft: "Pixshaft /health"
        }
    }

    func test(api: PixivAPI, artwork: Int64? = nil) async -> NetworkProbeResult {
        let started = ContinuousClock.now
        var status: Int?
        do {
            switch self {
            case .app:
                if let artwork {
                    let response = try await api.illustDetail(artwork)
                    guard response.illust.id == artwork else { throw URLError(.cannotParseResponse) }
                } else {
                    _ = try await api.rankingIllusts(mode: "day")
                }
            case .web:
                let url = URL(string: "https://www.pixiv.net/ajax/illust/73949833?lang=en")!
                let (data, response) = try await request(URLRequest(url: url), direct: DirectConnection.isEnabledAtLaunch)
                status = response.statusCode
                guard (200..<300).contains(response.statusCode),
                      (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? Bool == false
                else { throw URLError(.badServerResponse) }
            case .image:
                let source = URL(string: "https://i.pximg.net/c/540x540_70/img-master/img/2019/03/30/16/33/50/73949833_p0_master1200.jpg")!
                let (data, response) = try await request(.pixivImage(source), direct: DirectConnection.imageDirectConnectAtLaunch)
                status = response.statusCode
                guard (200..<300).contains(response.statusCode), CGImageSourceCreateWithData(data as CFData, nil) != nil
                else { throw URLError(.cannotDecodeContentData) }
            case .shaft:
                let (data, response) = try await request(URLRequest(url: URL(string: "https://pixshaft.com/health")!), direct: false)
                status = response.statusCode
                guard (200..<300).contains(response.statusCode), data.count <= 64 * 1024,
                      (try JSONSerialization.jsonObject(with: data) as? [String: Any])?["ok"] as? Bool == true
                else { throw URLError(.badServerResponse) }
            }
            return NetworkProbeResult(ms: Self.elapsed(started), ok: true, status: status ?? 200, code: nil)
        } catch {
            if case PixivAPI.APIError.http(let code, _) = error { status = code }
            return NetworkProbeResult(ms: Self.elapsed(started), ok: false, status: status, code: (error as NSError).code)
        }
    }

    private func request(_ original: URLRequest, direct: Bool) async throws -> (Data, HTTPURLResponse) {
        let config = URLSessionConfiguration.ephemeral
        config.timeoutIntervalForRequest = 8
        config.timeoutIntervalForResource = 12
        let session = direct ? DirectConnection.makeSession(config) : URLSession(configuration: config)
        defer { session.finishTasksAndInvalidate() }
        var request = original
        request.timeoutInterval = 8
        let (data, response) = try await DirectConnection.data(for: request, using: session, directConnect: direct)
        guard let http = response as? HTTPURLResponse, data.count <= 4 * 1024 * 1024 else { throw URLError(.badServerResponse) }
        return (data, http)
    }

    private static func elapsed(_ start: ContinuousClock.Instant) -> Int {
        let duration = start.duration(to: .now).components
        return Int(duration.seconds * 1000 + duration.attoseconds / 1_000_000_000_000_000)
    }
}

private struct NetworkProbeResult: Sendable {
    let ms: Int
    let ok: Bool
    let status: Int?
    let code: Int?
}

#if DEBUG
struct DrawerGlassPreview: View {
    @Environment(OnboardingStore.self) private var l10n
    @State private var active = false

    var body: some View {
        ScrollView {
            VStack(spacing: 12) {
                Toggle(l10n.t(.drawerGlass), isOn: $active)
                    .padding(16)
                ForEach(0..<12) { row in
                    RoundedRectangle(cornerRadius: 20)
                        .fill([Theme.brand, Theme.v3Pink, Theme.v3Blue][row % 3].opacity(0.54))
                        .frame(height: 90)
                        .accessibilityHidden(true)
                }
            }
            .padding(16)
        }
        .nativeScrollBar(.bottom) {
            if active {
                if #available(iOS 26, *) {
                    Button(l10n.t(.actionDone)) { active = false }.buttonStyle(.glass)
                } else {
                    Button(l10n.t(.actionDone)) { active = false }.buttonStyle(.bordered)
                }
            }
        }
        .navigationTitle(l10n.t(.drawerGlass))
        .navigationBarTitleDisplayMode(.inline)
    }
}
#endif
