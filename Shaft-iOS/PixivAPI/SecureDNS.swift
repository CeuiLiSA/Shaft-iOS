import SwiftUI

struct SecureDNSServer: Codable, Identifiable, Sendable, Equatable {
    let id: String
    let name: String
    var url: URL
    let builtin: Bool
    var enabled: Bool

    static let defaults: [Self] = [
        .init(id: "cloudflare", name: "Cloudflare", url: URL(string: "https://cloudflare-dns.com/dns-query")!, builtin: true, enabled: true),
        .init(id: "google", name: "Google", url: URL(string: "https://dns.google/dns-query")!, builtin: true, enabled: true),
        .init(id: "quad9", name: "Quad9", url: URL(string: "https://dns.quad9.net/dns-query")!, builtin: true, enabled: false),
        .init(id: "alidns", name: "AliDNS", url: URL(string: "https://dns.alidns.com/dns-query")!, builtin: true, enabled: false),
    ]

    private static let storageKey = "secure-dns.endpoints.v1"

    static func load() -> [Self] {
        guard let data = UserDefaults.standard.data(forKey: storageKey),
              let saved = try? JSONDecoder().decode([Self].self, from: data), saved.contains(where: \.enabled) else {
            return defaults
        }
        return saved
    }

    static func save(_ list: [Self]) {
        if list.contains(where: \.enabled), let data = try? JSONEncoder().encode(list) {
            UserDefaults.standard.set(data, forKey: storageKey)
        }
    }

    static func endpoint(_ value: String) -> URL? {
        guard var parts = URLComponents(string: value.trimmingCharacters(in: .whitespacesAndNewlines)),
              parts.scheme?.lowercased() == "https", let host = parts.host, !host.isEmpty,
              parts.user == nil, parts.password == nil, parts.fragment == nil else { return nil }
        parts.scheme = "https"
        parts.host = host.lowercased()
        if parts.port == 443 { parts.port = nil }
        if parts.path.isEmpty { parts.path = "/dns-query" }
        return parts.url
    }
}

actor SecureDNSResolver {
    static let shared = SecureDNSResolver()
    private struct Cache {
        let ips: [String]
        let validUntil: Date
    }

    private var cache: [String: Cache] = [:]
    private let http = URLSession(configuration: .ephemeral, delegate: DNSRedirectPolicy(), delegateQueue: nil)

    func lookup(_ host: String) async -> [String] {
        let endpoints = SecureDNSServer.load().filter(\.enabled)
        let key = host + "\n" + endpoints.map { $0.url.absoluteString }.joined(separator: "\n")
        if let value = cache[key], value.validUntil > .now { return value.ips }
        for server in endpoints {
            guard !Task.isCancelled else { return [] }
            if let ips = try? await test(server, host: host), !ips.isEmpty {
                if cache.count > 40 { cache = cache.filter { $0.value.validUntil > .now } }
                cache[key] = Cache(ips: ips, validUntil: .now.addingTimeInterval(60))
                return ips
            }
        }
        return []
    }

    func test(_ server: SecureDNSServer, host: String = "app-api.pixiv.net") async throws -> [String] {
        let identifier = UInt16.random(in: .min ... .max)
        var request = URLRequest(url: server.url, cachePolicy: .reloadIgnoringLocalCacheData, timeoutInterval: 4)
        request.httpMethod = "POST"
        request.setValue("application/dns-message", forHTTPHeaderField: "Accept")
        request.setValue("application/dns-message", forHTTPHeaderField: "Content-Type")
        request.httpBody = try Self.query(host, id: identifier)
        let (response, head) = try await http.data(for: request)
        guard (head as? HTTPURLResponse)?.statusCode == 200, response.count <= 65535 else {
            throw URLError(.badServerResponse)
        }
        let addresses = try Self.addresses(response, id: identifier)
        guard !addresses.isEmpty else { throw URLError(.dnsLookupFailed) }
        return addresses
    }

    private static func query(_ name: String, id: UInt16) throws -> Data {
        var data: [UInt8] = [UInt8(id >> 8), UInt8(truncatingIfNeeded: id), 1, 0, 0, 1, 0, 0, 0, 0, 0, 0]
        let labels = name.split(separator: ".")
        guard !labels.isEmpty, name.utf8.count < 254 else { throw URLError(.badURL) }
        for label in labels {
            guard !label.isEmpty, label.utf8.count <= 63 else { throw URLError(.badURL) }
            data.append(UInt8(label.utf8.count))
            data.append(contentsOf: label.utf8)
        }
        data += [0, 0, 1, 0, 1]
        return Data(data)
    }

    static func addresses(_ data: Data, id: UInt16) throws -> [String] {
        let bytes = Array(data)
        func word(_ offset: Int) -> Int { Int(bytes[offset]) * 256 + Int(bytes[offset + 1]) }
        guard bytes.count >= 12, word(0) == Int(id), bytes[2] & 0x82 == 0x80, bytes[3] & 0x0f == 0,
              word(4) == 1 else { throw URLError(.cannotParseResponse) }
        var index = 12
        func skipName() throws {
            while index < bytes.count {
                let length = Int(bytes[index])
                index += 1
                if length == 0 { return }
                if length & 0xc0 == 0xc0, index < bytes.count {
                    index += 1
                    return
                }
                guard length <= 63, index + length <= bytes.count else { break }
                index += length
            }
            throw URLError(.cannotParseResponse)
        }

        try skipName()
        guard index + 4 <= bytes.count, word(index) == 1, word(index + 2) == 1 else { throw URLError(.cannotParseResponse) }
        index += 4
        var addresses: [String] = []
        for _ in 0..<word(6) {
            try skipName()
            guard index + 10 <= bytes.count else { throw URLError(.cannotParseResponse) }
            let type = word(index), nameClass = word(index + 2), length = word(index + 8)
            index += 10
            guard index + length <= bytes.count else { throw URLError(.cannotParseResponse) }
            if type == 1, nameClass == 1, length == 4 {
                let address = bytes[index..<(index + 4)].map(String.init).joined(separator: ".")
                if !addresses.contains(address) { addresses.append(address) }
            }
            index += length
        }
        return addresses
    }
}

private final class DNSRedirectPolicy: NSObject, URLSessionTaskDelegate {
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping (URLRequest?) -> Void) { completionHandler(nil) }
}

struct SecureDNSView: View {
    @State private var servers = SecureDNSServer.load()
    @State private var results: [String: String] = [:]
    @State private var running: Set<String> = []
    @State private var editing: SecureDNSServer?
    @State private var editPresented = false
    @State private var address = ""
    @State private var issue: String?
    @Environment(OnboardingStore.self) private var l10n
    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }

    var body: some View {
        List {
            ForEach(servers) { server in
                VStack(alignment: .leading, spacing: 5) {
                    Toggle(server.name, isOn: Binding(get: { server.enabled }, set: { change(server, enabled: $0) }))
                    Text(server.url.absoluteString).font(.footnote).foregroundStyle(.secondary)
                        .lineLimit(2)
                    if let result = results[server.id] { Text(result).font(.footnote).foregroundStyle(.secondary) }
                }
                .swipeActions(edge: .trailing, allowsFullSwipe: false) {
                    if !server.builtin {
                        Button(copy.text("secure_dns_delete"), role: .destructive) { remove(server) }
                    }
                    Button(copy.text("secure_dns_test_single")) { start([server]) }.tint(.accentColor)
                }
                .contextMenu {
                    Button(copy.text("secure_dns_test_single")) { start([server]) }
                    if !server.builtin { Button(copy.text("secure_dns_edit")) { present(server) } }
                }
            }
            .onMove { from, to in servers.move(fromOffsets: from, toOffset: to); SecureDNSServer.save(servers) }
        }
        .navigationTitle(copy.text("manage_secure_dns_title"))
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItemGroup(placement: .topBarTrailing) {
                EditButton()
                Button { present(nil) } label: { Label(copy.text("secure_dns_add"), systemImage: "plus") }
                Button { start(servers) } label: { Label(copy.text("secure_dns_test_all"), systemImage: "speedometer") }
                    .disabled(!running.isEmpty)
            }
        }
        .alert(copy.text(editing == nil ? "secure_dns_add_title" : "secure_dns_edit_title"), isPresented: $editPresented) {
            TextField(copy.text("secure_dns_add_hint"), text: $address).keyboardType(.URL)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            Button(l10n.t(.actionCancel), role: .cancel) {}
            Button(copy.text("secure_dns_save")) { save() }
        }
        .alert(issue ?? "", isPresented: Binding(get: { issue != nil }, set: { if !$0 { issue = nil } })) {}
    }

    private func change(_ server: SecureDNSServer, enabled: Bool) {
        guard let index = servers.firstIndex(where: { $0.id == server.id }) else { return }
        guard enabled || servers.contains(where: { $0.id != server.id && $0.enabled }) else {
            issue = copy.text("secure_dns_need_one_enabled")
            return
        }
        servers[index].enabled = enabled
        SecureDNSServer.save(servers)
    }

    private func remove(_ server: SecureDNSServer) {
        guard !server.enabled || servers.contains(where: { $0.id != server.id && $0.enabled }) else {
            issue = copy.text("secure_dns_need_one_enabled")
            return
        }
        servers.removeAll { $0.id == server.id }
        SecureDNSServer.save(servers)
    }

    private func present(_ server: SecureDNSServer?) {
        editing = server
        address = server?.url.absoluteString ?? ""
        editPresented = true
    }

    private func save() {
        guard let url = SecureDNSServer.endpoint(address) else {
            issue = copy.text("secure_dns_error_invalid_url")
            return
        }
        guard !servers.contains(where: { $0.url == url && $0.id != editing?.id }) else {
            issue = copy.text("secure_dns_error_duplicate")
            return
        }
        if let editing, let index = servers.firstIndex(where: { $0.id == editing.id }) {
            servers[index] = .init(id: editing.id, name: url.host ?? url.absoluteString, url: url, builtin: false, enabled: editing.enabled)
            results[editing.id] = nil
        } else {
            servers.append(.init(id: UUID().uuidString, name: url.host ?? url.absoluteString, url: url, builtin: false, enabled: true))
        }
        SecureDNSServer.save(servers)
    }

    private func start(_ selected: [SecureDNSServer]) {
        let pending = selected.filter { running.insert($0.id).inserted }
        for server in pending {
            results[server.id] = copy.text("secure_dns_testing")
            Task {
                defer { running.remove(server.id) }
                let start = ProcessInfo.processInfo.systemUptime
                let response = try? await SecureDNSResolver.shared.test(server)
                let duration = String(Int((ProcessInfo.processInfo.systemUptime - start) * 1000))
                guard servers.contains(server) else { return }
                results[server.id] = response.map { copy.format("secure_dns_test_success", duration, $0.joined(separator: ", ")) }
                    ?? copy.format("secure_dns_test_fail", copy.text("network_error"), duration)
            }
        }
    }
}

actor PreferredCloudflareEdge {
    static let shared = PreferredCloudflareEdge()
    static let settingKey = "direct.cloudflare-edge"
    private var cached: (input: String, ip: String?, expires: Date)?
    private var flight: (input: String, id: UUID, task: Task<String?, Never>)?

    func active() async -> String? {
        guard let stored = UserDefaults.standard.string(forKey: Self.settingKey), !stored.isEmpty else { return nil }
        if let cached, cached.input == stored, cached.expires > .now { return cached.ip }
        if let flight, flight.input == stored {
            let ip = await flight.task.value
            return UserDefaults.standard.string(forKey: Self.settingKey) == stored ? ip : nil
        }
        let id = UUID()
        let task = Task { try? await self.resolve(stored) }
        flight = (stored, id, task)
        let ip = await task.value
        if flight?.id == id {
            flight = nil
            if UserDefaults.standard.string(forKey: Self.settingKey) == stored {
                cached = (stored, ip, .now.addingTimeInterval(ip == nil ? 60 : 300))
            }
        }
        return UserDefaults.standard.string(forKey: Self.settingKey) == stored ? ip : nil
    }

    enum Failure: String, Error {
        case invalid_syntax, non_cf_ip, dns_non_cf_ip, dns_failed
    }

    func resolve(_ raw: String) async throws -> String {
        let candidate = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        if Self.ipv4(candidate) != nil {
            guard Self.contains(candidate) else { throw Failure.non_cf_ip }
            return candidate
        }
        let labels = candidate.split(separator: ".", omittingEmptySubsequences: false)
        guard candidate.utf8.count <= 253, labels.count >= 2,
              labels.last?.contains(where: { $0.isASCII && $0.isLetter }) == true,
              labels.allSatisfy({ label in
                  !label.isEmpty && label.utf8.count <= 63 && label.first != "-" && label.last != "-"
                  && label.allSatisfy { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
              }) else { throw Failure.invalid_syntax }
        let addresses = await SecureDNSResolver.shared.lookup(candidate)
        guard !addresses.isEmpty else { throw Failure.dns_failed }
        guard addresses.allSatisfy(Self.contains), let ip = addresses.first else { throw Failure.dns_non_cf_ip }
        return ip
    }

    func store(_ raw: String, address: String) {
        UserDefaults.standard.set(raw, forKey: Self.settingKey)
        cached = (raw, address, .now.addingTimeInterval(300))
    }

    func clear() {
        UserDefaults.standard.removeObject(forKey: Self.settingKey)
        cached = nil
    }

    private static let ranges: [(UInt32, Int)] = [
        ("173.245.48.0", 20), ("103.21.244.0", 22), ("103.22.200.0", 22), ("103.31.4.0", 22),
        ("141.101.64.0", 18), ("108.162.192.0", 18), ("190.93.240.0", 20), ("188.114.96.0", 20),
        ("197.234.240.0", 22), ("198.41.128.0", 17), ("162.158.0.0", 15), ("104.16.0.0", 13),
        ("104.24.0.0", 14), ("172.64.0.0", 13), ("131.0.72.0", 22)
    ].compactMap { raw, bits in ipv4(raw).map { ($0, bits) } }

    static func contains(_ ip: String) -> Bool {
        guard let address = ipv4(ip) else { return false }
        return ranges.contains { base, bits in
            let mask = UInt32.max << (32 - bits)
            return address & mask == base
        }
    }

    private static func ipv4(_ value: String) -> UInt32? {
        let fields = value.split(separator: ".", omittingEmptySubsequences: false)
        guard fields.count == 4 else { return nil }
        let octets = fields.compactMap { part in UInt8(part).flatMap { String($0) == part ? $0 : nil } }
        guard octets.count == 4 else { return nil }
        return octets.reduce(0) { ($0 << 8) | UInt32($1) }
    }
}

struct PreferredCloudflareEdgeView: View {
    @State private var input = UserDefaults.standard.string(forKey: PreferredCloudflareEdge.settingKey) ?? ""
    @State private var resolved: String?
    @State private var invalid = false
    @State private var checking = false
    @State private var error: String?
    @Environment(OnboardingStore.self) private var l10n
    private var copy: PlazaCopy { .init(tag: l10n.activeTag) }

    var body: some View {
        Form {
            Section {
                TextField(copy.text("cf_preferred_edge_hint"), text: $input)
                    .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .onSubmit(save)
                if let resolved { Text(resolved).font(.subheadline.monospaced()).foregroundStyle(.secondary) }
                else if invalid { Text(copy.text("cf_preferred_edge_invalid_value")).foregroundStyle(.secondary) }
                if checking { ProgressView(copy.text("cf_preferred_edge_checking")) }
                if let error { Text(error).foregroundStyle(.red) }
            } footer: { Text(copy.text("cf_preferred_edge_tip")) }
            Button(l10n.t(.stSure), action: save).disabled(checking)
        }
        .navigationTitle(copy.text("cf_preferred_edge_title"))
        .navigationBarTitleDisplayMode(.inline)
        .task {
            resolved = await PreferredCloudflareEdge.shared.active()
            invalid = resolved == nil && !input.isEmpty
        }
    }

    private func save() {
        guard !checking else { return }
        let raw = input.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        checking = true
        error = nil
        Task {
            defer { checking = false }
            if raw.isEmpty {
                await PreferredCloudflareEdge.shared.clear()
                resolved = nil
                invalid = false
                return
            }
            do {
                let ip = try await PreferredCloudflareEdge.shared.resolve(raw)
                await PreferredCloudflareEdge.shared.store(raw, address: ip)
                resolved = ip
                invalid = false
            } catch let failure as PreferredCloudflareEdge.Failure {
                error = copy.text("cf_preferred_edge_\(failure.rawValue)")
            } catch {
                self.error = copy.text("cf_preferred_edge_dns_failed")
            }
        }
    }
}
