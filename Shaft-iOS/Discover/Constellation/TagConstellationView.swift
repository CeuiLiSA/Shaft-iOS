import SwiftUI

struct TagConstellationView: View {
    let initialTag: String?

    var body: some View {
        let scope = ConstellationStore.Scope(uid: BookmarkMirrorService.loggedInUid(),
            r18: MuteStore.shared.hideR18 ? 0 : 2, excludeAI: AppSettingsStore.shared.deleteAIIllust)
        ConstellationScreen(scope: scope, initialTag: initialTag).id(scope)
    }
}

enum StarInk {
    static let gold = Color(hex: 0xFBBF24)
    static let fog = Color(hex: 0xA78BFA)
    static let ice = Color(hex: 0x7DD3FC)
    static let midnight = Color(hex: 0x090D25)
}

extension View {
    func starGlass(_ radius: CGFloat = 24, rim: Color = .white.opacity(0.18)) -> some View {
        background(StarInk.midnight.opacity(0.58), in: .rect(cornerRadius: radius))
            .background(.ultraThinMaterial, in: .rect(cornerRadius: radius))
            .overlay { RoundedRectangle(cornerRadius: radius).strokeBorder(rim, lineWidth: 0.8) }
    }
}

struct ConstellationScreen: View {
    let initialTag: String?
    @State private var model: ConstellationStore
    @State private var orbits = StarOrbits()
    @State private var contact: StarOrbits.Contact?
    @State private var banner: ConstellationStore.Reveal?
    @State private var searching = false
    @State private var presenting = false
    @Environment(OnboardingStore.self) private var language
    @Environment(\.pushRoute) private var push
    @Environment(\.rankPreview) private var preview
    @Environment(\.dismiss) private var dismiss
    @Environment(\.accessibilityReduceMotion) private var reduced
    @Environment(\.scenePhase) private var phase
    private var copy: VaultCopy { .init(tag: language.activeTag) }

    init(scope: ConstellationStore.Scope, initialTag: String?, chart: StarChart? = nil) {
        self.initialTag = initialTag
        _model = State(initialValue: ConstellationStore(scope: scope, chart: chart))
    }

    var body: some View {
        ZStack {
            StarInk.midnight.ignoresSafeArea()
            ConstellationCanvas(graph: model.chart, orbits: orbits, focused: model.focused?.id,
                sonar: model.sonar, paused: phase != .active || searching || model.fusion != nil,
                copy: copy, contact: $contact, tap: select, fuse: model.fuse)
                .ignoresSafeArea()
                .allowsHitTesting(!model.loading && model.fusion == nil)
                .accessibilityHidden(model.loading || model.fusion != nil)
            VStack(spacing: 8) {
                topBar
                if model.trail.count > 1 { trail }
                if model.loading || model.failed {
                    if model.chart == nil { Spacer() }
                    status
                } else if let graph = model.chart, let contact, graph.nodes.indices.contains(contact.from),
                          graph.nodes.indices.contains(contact.to) {
                    Text(copy(contact.locked ? "tag_constellation_fusion_locked" : "tag_constellation_fusion_approaching",
                              graph.nodes[contact.from].title, graph.nodes[contact.to].title))
                        .font(.footnote.bold()).foregroundStyle(contact.locked ? StarInk.gold : .white)
                        .padding(12).starGlass(rim: StarInk.gold.opacity(0.6))
                } else if let banner {
                    Text(copy("tag_constellation_fog_cleared_banner", banner.star.title, String(banner.count)))
                        .font(.footnote.bold()).foregroundStyle(StarInk.gold).padding(12).starGlass()
                }
                Spacer(minLength: 0)
                if let graph = model.chart {
                    if let star = model.focused {
                        inspector(star, core: graph.core)
                    } else {
                        dock(graph.core)
                    }
                }
            }.padding(.horizontal, 12).padding(.bottom, 6)
                .animation(reduced ? nil : .easeOut(duration: 0.22), value: model.focused?.id)
                .accessibilityHidden(model.fusion != nil)
            if let fusion = model.fusion {
                FusionCard(fusion: fusion, copy: copy, open: { presenting = true }, close: { model.fusion = nil })
                    .id(fusion.id)
            }
        }
        .foregroundStyle(.white).buttonStyle(.plain).environment(\.colorScheme, .dark)
        .toolbar(.hidden, for: .navigationBar, .tabBar)
        .task { await model.start(tag: initialTag) }
        .task(id: model.request) { if let request = model.request { await model.load(request) } }
        .task(id: model.fusion?.id) { if let fusion = model.fusion, !fusion.loaded { await fusion.load() } }
        .task(id: model.reveal) {
            guard let reveal = model.reveal else { return }
            banner = reveal
            try? await Task.sleep(for: .seconds(2.2))
            if !Task.isCancelled { banner = nil }
        }
        .sheet(isPresented: $searching) {
            StarSearch(model: model, copy: copy).presentationDetents([.medium, .large])
                .presentationDragIndicator(.visible).preferredColorScheme(.dark)
        }
        .sheet(isPresented: $presenting, onDismiss: { model.fusion = nil }) {
            if let fusion = model.fusion {
                FusionResults(fusion: fusion, copy: copy) { route in
                    presenting = false
                    push(route)
                }.presentationDragIndicator(.visible)
            }
        }
    }

    private func select(_ star: TagStar?) {
        if let star {
            if star.id == model.chart?.core.id { push(.corpusTagDetail(tag: star.tag)); return }
            if model.focused?.id == star.id { model.warp(star); return }
            orbits.focus(star.id)
        }
        model.select(star)
    }

    private func control(_ symbol: String, label: String, size: CGFloat = 34, active: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: symbol).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(active ? StarInk.gold : .white).frame(width: size, height: size)
                .starGlass(rim: active ? StarInk.gold : .white.opacity(0.2))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.accessibilityLabel(label)
    }

    private var topBar: some View {
        HStack(spacing: 3) {
            control("chevron.left", label: language.t(.commentBack), size: 38) { dismiss() }
            Button { searching = true } label: {
                VStack(spacing: 1) {
                    Text(model.chart?.core.title ?? copy("tag_constellation_title"))
                        .font(.system(size: 16.5, weight: .bold)).lineLimit(1)
                    if let chart = model.chart {
                        Text(copy("tag_constellation_hud_telemetry", String(chart.lit), String(chart.nodes.count - 1),
                                  String(chart.fog))).font(.system(size: 10.5, weight: .semibold))
                            .foregroundStyle(StarInk.ice).lineLimit(1).minimumScaleFactor(0.7)
                    }
                }.padding(.vertical, 7).padding(.horizontal, 10).frame(maxWidth: .infinity, minHeight: 44).starGlass()
            }
            control("dot.radiowaves.left.and.right", label: copy("tag_constellation_sonar"), active: model.sonar) {
                model.sonar.toggle()
                if model.sonar { orbits.ping() }
            }
            control("magnifyingglass", label: copy("tag_constellation_jump_title")) { searching = true }
        }
    }

    private var trail: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                ForEach(model.trail) { star in
                    Button(star.title) { model.warp(star) }
                        .font(.system(size: 11.5, weight: .semibold))
                        .foregroundStyle(star.id == model.chart?.core.id ? StarInk.ice : .white)
                        .padding(.horizontal, 12).padding(.vertical, 7).starGlass()
                        .disabled(star.id == model.chart?.core.id)
                    if star.id != model.trail.last?.id { Image(systemName: "chevron.right").font(.caption2) }
                }
            }
        }.scrollIndicators(.hidden).defaultScrollAnchor(.trailing)
    }

    private var status: some View {
        VStack(spacing: 10) {
            if model.loading {
                ProgressView().tint(.white)
                Text(copy("tag_constellation_loading"))
            } else {
                Text(copy(model.gated ? "tag_constellation_max_gate_desc" : "tag_constellation_error"))
                HStack(spacing: 14) {
                    Button(language.t(.actionRetry)) { model.retry() }
                    if model.gated { Button("MAX") { preview.open(.topic) }.foregroundStyle(StarInk.gold) }
                }.buttonStyle(.bordered)
            }
        }.font(.subheadline).multilineTextAlignment(.center).padding(16).starGlass()
    }

    private func dock(_ core: TagStar) -> some View {
        HStack(spacing: 9) {
            if model.souls.isEmpty {
                Text(copy("tag_constellation_gesture_hint")).font(.system(size: 10.5, weight: .medium))
                    .foregroundStyle(.white.opacity(0.8)).lineLimit(3).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, alignment: .leading)
            } else {
                ScrollView(.horizontal) {
                    HStack(spacing: 8) {
                        ForEach(model.souls) { star in
                            Button("★ " + star.title) { model.warp(star) }.foregroundStyle(StarInk.gold)
                        }
                    }.frame(minHeight: 34)
                }.scrollIndicators(.hidden)
            }
            Divider().frame(height: 20)
            Button(copy("tag_constellation_recenter")) { orbits.resetCamera() }
            Button(copy("tag_constellation_open_works")) { push(.corpusTagDetail(tag: core.tag)) }
                .padding(.horizontal, 12).frame(minHeight: 34).background(Theme.brand, in: Capsule())
        }.font(.system(size: 11.5, weight: .bold)).padding(.leading, 14).padding(.trailing, 6)
            .padding(.vertical, 6).starGlass()
    }

    private func inspector(_ star: TagStar, core: TagStar) -> some View {
        let color = star.soul ? StarInk.gold : star.explored ? StarInk.ice : StarInk.fog
        let badge = star.soul ? "soul" : star.explored ? "lit" : "fog"
        return VStack(spacing: 12) {
            HStack(spacing: 10) {
                ZStack {
                    color.opacity(0.3)
                    if let url = star.preview {
                        PixivAsyncImage(url: url, showsProgress: false, placeholder: .clear).scaledToFill()
                    } else { Image(systemName: "sparkles") }
                }.frame(width: 38, height: 38).clipShape(Circle()).overlay { Circle().stroke(color) }
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 5) {
                        Text(star.title).font(.system(size: 14.5, weight: .bold)).lineLimit(1)
                        Text(copy("tag_constellation_badge_" + badge)).font(.system(size: 9.5, weight: .bold))
                            .foregroundStyle(color).padding(.horizontal, 6).padding(.vertical, 3)
                            .background(color.opacity(0.15), in: Capsule())
                    }
                    let meta = [star.title != star.tag ? star.tag : nil,
                                star.co > 0 ? copy("tag_constellation_meta_co", TagStar.count(star.co)) : nil,
                                star.works > 0 ? copy("tag_constellation_meta_total", TagStar.count(star.works)) : nil]
                    Text(meta.compactMap { $0 }.joined(separator: " · ")).font(.system(size: 10.5))
                        .foregroundStyle(.white.opacity(0.76)).lineLimit(2)
                }
                Spacer(minLength: 0)
                Button(copy("tag_constellation_action_works")) { push(.corpusTagDetail(tag: star.tag)) }
                    .font(.caption.bold()).padding(9).background(.white.opacity(0.14), in: Capsule())
            }
            HStack(spacing: 8) {
                Button { model.warp(star) } label: {
                    Text(copy(star.explored ? "tag_constellation_action_warp" : "tag_constellation_action_clear_fog"))
                        .frame(maxWidth: .infinity, minHeight: 40).background(Theme.brand, in: Capsule())
                }
                Button { model.fuse(core, star) } label: {
                    Text(copy("tag_constellation_action_fuse")).foregroundStyle(StarInk.gold)
                        .frame(maxWidth: .infinity, minHeight: 40).background(StarInk.gold.opacity(0.18), in: Capsule())
                }
            }.font(.footnote.bold())
        }.padding(14).starGlass(rim: color.opacity(0.55))
            .accessibilityAction(.escape) { model.select(nil) }
    }
}

private struct StarSearch: View {
    let model: ConstellationStore
    let copy: VaultCopy
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var results: [TagStar] = []

    private var text: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }
    private let presets = [("初音ミク", "初音未来"), ("星空", "星空"), ("サイバーパンク", "赛博朋克"),
                           ("ブルーアーカイブ", "蔚蓝档案"), ("透明感", "透明感"), ("幻想", "幻想"), ("水彩", "水彩"), ("雨", "雨景")]

    var body: some View {
        NavigationStack {
            List {
                TextField(copy("tag_constellation_jump_hint"), text: $query)
                    .submitLabel(.search).onSubmit { jump(TagStar(tag: text)) }
                if text.isEmpty {
                    Section(copy("tag_constellation_soul_heading")) {
                        if model.souls.isEmpty { Text(copy("tag_constellation_soul_empty")).font(.footnote) }
                        ForEach(model.souls) { row($0) }
                    }
                    Section(copy("tag_constellation_presets_heading")) {
                        ForEach(presets, id: \.0) { pair in
                            row(TagStar(tag: pair.0, translation: copy.tag.hasPrefix("zh") ? pair.1 : nil))
                        }
                    }
                } else {
                    if TagStar.allowed(text) && !results.contains(where: { $0.id == TagStar.key(text) }) {
                        row(TagStar(tag: text))
                    }
                    ForEach(results) { row($0) }
                }
            }.navigationTitle(copy("tag_constellation_jump_title")).navigationBarTitleDisplayMode(.inline)
        }
        .task(id: text) {
            results = []
            guard !text.isEmpty else { return }
            do { try await Task.sleep(for: .milliseconds(180)) } catch { return }
            let stars = await model.suggestions(text)
            if !Task.isCancelled { results = stars }
        }
    }

    private func row(_ star: TagStar) -> some View {
        Button { jump(star) } label: {
            HStack {
                if let url = star.preview {
                    PixivAsyncImage(url: url, showsProgress: false, placeholder: .clear).scaledToFill()
                        .frame(width: 34, height: 34).clipShape(Circle())
                } else { Image(systemName: "sparkles").foregroundStyle(star.soul ? StarInk.gold : StarInk.ice) }
                Text(star.title)
                if star.title != star.tag { Text(star.tag).foregroundStyle(.secondary).font(.caption) }
                Spacer()
                Text(TagStar.count(star.works)).foregroundStyle(.secondary).font(.caption)
            }.contentShape(Rectangle())
        }.buttonStyle(.plain)
    }

    private func jump(_ star: TagStar) {
        guard TagStar.allowed(star.tag) else { return }
        model.warp(star)
        dismiss()
    }
}
