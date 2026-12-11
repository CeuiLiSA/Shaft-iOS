import SwiftUI

struct DiscoverArtlistSection: View {
    private enum Lane: String, CaseIterable {
        case featured, recommended, fresh

        var titleKey: String {
            switch self {
            case .featured: "artlist_discover_lane_featured"
            case .recommended: "artlist_recommended"
            case .fresh: "artlist_discover_lane_fresh"
            }
        }

        var scope: ArtlistScope { self == .recommended ? .recommended : .all }

        func items(in showcase: ArtlistShowcase) -> [Artlist] {
            switch self {
            case .featured: showcase.featured
            case .recommended: showcase.recommended
            case .fresh: showcase.fresh
            }
        }
    }

    private struct Request: Equatable {
        let uid: Int64
        let restriction: Int
        let revision: Int
        let refresh: Int
    }

    var refresh: Int
    @Environment(OnboardingStore.self) private var language
    @Environment(\.pushRoute) private var push
    @State private var changes = ArtlistChanges.shared
    @State private var mute = MuteStore.shared
    @State private var selection: Lane = .featured
    @State private var showcase: ArtlistShowcase?
    @State private var loaded: Request?
    @State private var failed = false
    @State private var error: LocalizedKey?
    @State private var creating = false
    @State private var editing: Artlist?
    @State private var width: CGFloat = 390
    @ScaledMetric private var stageHeight = 124.0

    private var copy: ArtlistCopy { .init(tag: language.activeTag) }
    private var restriction: Int { mute.hideR18 ? 0 : 2 }
    private var request: Request { .init(uid: changes.viewerUID, restriction: restriction, revision: changes.revision, refresh: refresh) }
    private var current: ArtlistShowcase? {
        guard loaded?.uid == request.uid, loaded?.restriction == request.restriction else { return nil }
        return showcase
    }
    private var lanes: [Lane] {
        guard let current else { return [] }
        return Lane.allCases.filter { !$0.items(in: current).isEmpty }
    }
    private var lane: Lane { lanes.contains(selection) ? selection : lanes.first ?? .featured }
    private var cardWidth: CGFloat { max(248, min(width - 44, width >= 600 ? 296 : 282)) }
    private var isFailed: Bool { loaded == request && failed }

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            header
            if !lanes.isEmpty, let current {
                if lanes.count > 1 {
                    ScrollView(.horizontal) {
                        HStack(spacing: 8) {
                            ForEach(lanes, id: \.self) { option in
                                ArtlistFilterPill(title: copy.text(option.titleKey), selected: lane == option) { selection = option }
                                    .accessibilityIdentifier("artlist-lane-\(option.rawValue)")
                            }
                        }
                        .padding(.horizontal, 20)
                    }
                    .scrollIndicators(.hidden)
                    .padding(.top, 2).padding(.bottom, 4)
                }
                rail {
                    ForEach(lane.items(in: current)) { list in
                        ArtlistBrowseCard(list: changes.applyingSave(to: list), gallery: true,
                                          stageHeight: stageHeight, viewer: changes.viewerUID, busy: changes.saving.contains(list.id),
                                          quickAction: changes.viewerUID > 0 ? { quickAction(list) } : nil)
                            .frame(width: cardWidth)
                    }
                    portal(total: current.stats.totalArtlists)
                }
                .id(lane)
            } else if loaded == request {
                fallback
            } else {
                rail {
                    ForEach(0..<3) { _ in
                        ArtlistLoadingCard(gallery: true).frame(width: cardWidth)
                    }
                }
                .accessibilityHidden(true)
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        .task(id: request) {
            let current = request
            if loaded != current { await load(current) }
        }
        .sheet(isPresented: $creating) {
            ArtlistEditor(list: nil) { list in push(.artlistDetail(list.id)) }
        }
        .sheet(item: $editing) { ArtlistEditor(list: $0) { _ in } }
        .alert(language.t(.artlistTitle), isPresented: Binding(get: { error != nil }, set: { if !$0 { error = nil } })) {
            Button(language.t(.actionCancel), role: .cancel) {}
        } message: {
            if let error { Text(language.t(error)) }
        }
    }

    private var header: some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                HStack(spacing: 9) {
                    Capsule().fill(ArtlistPalette.primary.gradient).frame(width: 4, height: 18)
                    PlazaText(value: language.t(.artlistTitle), size: 18, weight: 700)
                        .accessibilityAddTraits(.isHeader)
                }
                PlazaText(value: subtitle, size: 12, weight: 500, color: Theme.v3Text2)
                    .lineLimit(1).padding(.leading, 13)
            }
            Spacer(minLength: 0)
            NavigationLink(value: AppRoute.artlistCatalog(lane.scope)) {
                HStack(spacing: 2) {
                    PlazaText(value: language.t(.discoverViewAll), size: 13, weight: 600, color: ArtlistPalette.accent)
                        .lineLimit(1)
                    Image(systemName: "chevron.right").font(.system(size: 11, weight: .semibold))
                        .frame(width: 16, height: 16)
                }
                .foregroundStyle(ArtlistPalette.accent)
                .frame(minHeight: 48).contentShape(Rectangle())
                .padding(.leading, 10).padding(.trailing, 2)
            }
            .buttonStyle(PlazaPressStyle())
            .accessibilityIdentifier("artlist-discover-all")
        }
        .padding(.leading, 20).padding(.trailing, 14).padding(.top, 24).padding(.bottom, 6)
    }

    private var subtitle: String {
        guard let stats = current?.stats, stats.totalArtlists > 0 else { return copy.text("artlist_discover_subtitle_fallback") }
        return copy.format("artlist_discover_subtitle_stats", metric(stats.totalArtlists), metric(stats.totalWorks))
    }

    private func metric(_ count: Int) -> String { artlistMetric(count) }

    private func rail<Content: View>(@ViewBuilder _ content: () -> Content) -> some View {
        ScrollView(.horizontal) {
            LazyHStack(alignment: .top, spacing: 12, content: content)
                .padding(.horizontal, 20).padding(.vertical, 4)
        }
        .scrollIndicators(.hidden)
    }

    private func portal(total: Int) -> some View {
        NavigationLink(value: AppRoute.artlistCatalog(lane.scope)) {
            VStack(spacing: 0) {
                Image(systemName: "arrow.right")
                    .font(.system(size: 20, weight: .semibold)).foregroundStyle(ArtlistPalette.accent)
                    .frame(width: 44, height: 44)
                    .background(ArtlistPalette.primary.opacity(0.20), in: Circle())
                    .overlay { Circle().strokeBorder(ArtlistPalette.primary.opacity(0.30), lineWidth: 0.5) }
                PlazaText(value: copy.text("artlist_discover_more_title"), size: 14, weight: 700)
                    .lineLimit(2).padding(.top, 12)
                PlazaText(value: total > 0 ? copy.format("artlist_discover_more_subtitle", metric(total))
                          : copy.text("artlist_discover_more_fallback"), size: 11.5, weight: 500, color: Theme.v3Text2)
                    .lineLimit(2).padding(.top, 4)
            }
            .multilineTextAlignment(.center)
            .padding(.horizontal, 14)
            .frame(width: 136, height: stageHeight + 54)
            .background(ArtlistPalette.primary.opacity(0.08), in: .rect(cornerRadius: 22))
            .overlay { RoundedRectangle(cornerRadius: 22).strokeBorder(ArtlistPalette.primary.opacity(0.20), lineWidth: 0.5) }
        }
        .buttonStyle(PlazaPressStyle())
    }

    private var fallback: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                Image(systemName: "photo.on.rectangle.angled")
                    .font(.system(size: 21, weight: .medium)).foregroundStyle(ArtlistPalette.accent)
                    .frame(width: 44, height: 44)
                    .background(ArtlistPalette.primary.opacity(0.15), in: .rect(cornerRadius: 14))
                VStack(alignment: .leading, spacing: 3) {
                    PlazaText(value: copy.text(isFailed ? "artlist_discover_error_title" : "artlist_discover_empty_title"), size: 15.5, weight: 700)
                    PlazaText(value: isFailed ? language.t(.artlistNetworkError) : copy.text("artlist_discover_empty_desc"),
                              size: 13, color: Theme.v3Text2)
                }
            }
            FlowLayout(spacing: 8) {
                Button(isFailed ? copy.text("artlist_discover_retry") : language.t(.artlistCreate)) {
                    if isFailed { Task { await load(request) } }
                    else if changes.viewerUID > 0 { creating = true }
                    else { error = .artlistLoginRequired }
                }
                .buttonStyle(ArtlistDockButtonStyle(primary: true))
                Button(language.t(.artlistExplore)) { push(.artlistCatalog(.all)) }
                    .buttonStyle(ArtlistDockButtonStyle())
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(16)
        .background(ArtlistPalette.card, in: .rect(cornerRadius: 22))
        .padding(.horizontal, 20).padding(.top, 6).padding(.bottom, 2)
    }

    private func load(_ key: Request) async {
        if failed { loaded = nil }
        do {
            let result = try await ArtlistAPI().discover(uid: key.uid, restriction: key.restriction)
            guard !Task.isCancelled, key == request else { return }
            showcase = result
            failed = false
            loaded = key
        } catch {
            guard !Task.isCancelled, key == request else { return }
            showcase = nil
            failed = true
            loaded = key
        }
    }

    private func quickAction(_ list: Artlist) {
        if list.uid == changes.viewerUID { editing = list; return }
        Task {
            do { try await changes.toggleSave(list, restriction: restriction) }
            catch { if !Task.isCancelled { self.error = (error as? ArtlistFailure)?.message ?? .artlistNetworkError } }
        }
    }
}
