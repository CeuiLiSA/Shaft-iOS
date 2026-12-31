import SwiftUI

/// The reveal is clock-based so that waiting for either source never stalls the flip.
struct FusionCard: View {
    let fusion: StarFusion
    let copy: VaultCopy
    let open, close: () -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var started = Date()
    @GestureState private var tilt = CGSize.zero
    private let gold = Color(hex: 0xFDE68A)

    private var cover: URL? {
        guard let urls = fusion.works.first?.imageUrls else { return nil }
        return VaultPreview.url(urls.large ?? urls.medium ?? urls.squareMedium)
    }

    private var detail: String {
        if !fusion.loaded && !fusion.failed { return copy("tag_constellation_card_summoning") }
        if fusion.works.isEmpty { return copy("tag_constellation_fusion_zero") }
        return copy("tag_constellation_card_found", String(fusion.works.count))
    }

    var body: some View {
        GeometryReader { proxy in
            let size = proxy.size
            let w = max(80, min(266, size.width * 0.69, (size.height - 72) / 1.56))
            TimelineView(.animation(minimumInterval: 1 / 30, paused: reduced)) { context in
                let t = reduced ? 2 : max(0, context.date.timeIntervalSince(started))
                let inv = max(0, 1 - t / 1.06)
                let angle = -720 * pow(inv, 3)
                let ease = 1 - pow(max(0, 1 - t / 0.36), 3)
                ZStack {
                    Color.black.opacity(0.68).ignoresSafeArea().onTapGesture(perform: close)
                    Sigil(time: t).frame(width: w * 1.72, height: w * 1.72)
                        .scaleEffect(0.24 + 0.76 * ease).opacity(ease).allowsHitTesting(false)
                    VStack(spacing: 22) {
                        Button { if t >= 0.36 { open() } } label: {
                            card(width: w, front: cos(angle * .pi / 180) >= 0, t: t)
                        }.buttonStyle(.plain).accessibilityLabel(fusion.pair.title + " " + detail)
                            .simultaneousGesture(DragGesture(minimumDistance: 2)
                                .updating($tilt) { value, state, _ in state = value.translation })
                            .rotation3DEffect(.degrees(reduced ? 0 : min(9, max(-9, -tilt.height / 8))), axis: (1, 0, 0))
                            .rotation3DEffect(.degrees(angle + (reduced ? 0 : min(11, max(-11, tilt.width / 8)))),
                                              axis: (0, 1, 0), perspective: 0.55)
                            .rotationEffect(.degrees(-15 * pow(inv, 5)))
                            .scaleEffect(0.08 + 0.92 * (1 - 2.35 * pow(inv, 3) + 1.35 * inv * inv))
                            .offset(y: pow(inv, 3) * size.height * 0.32)
                        Button(copy("tag_constellation_card_dismiss"), action: close)
                            .font(.footnote.bold()).padding(.horizontal, 20).frame(minHeight: 40).starGlass()
                            .opacity(1 - inv)
                    }
                    if t >= 0.8 && t < 1.22 {
                        gold.opacity(0.72 * pow(1 - (t - 0.8) / 0.42, 2)).ignoresSafeArea().allowsHitTesting(false)
                    }
                }.frame(width: size.width, height: size.height)
            }
        }.accessibilityAction(.escape, close)
    }

    private func card(width w: CGFloat, front: Bool, t: Double) -> some View {
        let h = w * 1.56
        let shine = (t * 0.33).truncatingRemainder(dividingBy: 1)
        return ZStack {
            LinearGradient(colors: [Color(hex: 0x433586), StarInk.midnight, Color(hex: 0x171332)],
                           startPoint: .topLeading, endPoint: .bottomTrailing)
            if front {
                VStack(spacing: 0) {
                    if let cover {
                        PixivAsyncImage(url: cover, showsProgress: false, placeholder: .clear)
                            .scaledToFill().frame(width: w, height: h * 0.74).clipped()
                    } else { Sigil(time: t).frame(width: w, height: h * 0.74) }
                    Spacer(minLength: 0)
                }
                LinearGradient(stops: [.init(color: .black.opacity(0.54), location: 0), .init(color: .clear, location: 0.25),
                                       .init(color: .clear, location: 0.48), .init(color: StarInk.midnight, location: 0.75)],
                               startPoint: .top, endPoint: .bottom)
                VStack(spacing: 7) {
                    Text(copy("tag_constellation_card_crest")).font(.system(size: 9.5, weight: .bold)).tracking(1.2)
                        .shadow(color: .black, radius: 2).padding(.top, 15)
                    Spacer()
                    Text(fusion.pair.title).foregroundStyle(.white).font(.system(size: 16, weight: .bold))
                        .lineLimit(2).shadow(radius: 2)
                    Text(detail).font(.system(size: 11, weight: .semibold)).lineLimit(2)
                    Text(copy("tag_constellation_card_cta")).font(.system(size: 12, weight: .bold))
                        .foregroundStyle(StarInk.midnight).padding(.horizontal, 6).frame(maxWidth: .infinity, minHeight: 36)
                        .background(LinearGradient(colors: [gold, StarInk.gold], startPoint: .leading, endPoint: .trailing),
                                    in: Capsule()).padding(.top, 4)
                }.multilineTextAlignment(.center).minimumScaleFactor(0.7).foregroundStyle(gold)
                    .padding(.horizontal, 12).padding(.bottom, 14)
            } else {
                Sigil(time: t).frame(width: w * 0.9, height: w * 0.9)
                    .rotation3DEffect(.degrees(180), axis: (0, 1, 0))
            }
        }.frame(width: w, height: h)
        .overlay {
            if !reduced {
                LinearGradient(colors: [.clear, .white.opacity(0.23), .clear], startPoint: .leading, endPoint: .trailing)
                    .frame(width: w * 0.42, height: h * 1.4).rotationEffect(.degrees(28))
                    .offset(x: (shine - 0.5) * w * 3)
            }
        }.clipShape(.rect(cornerRadius: 19))
            .overlay {
                RoundedRectangle(cornerRadius: 19).strokeBorder(gold, lineWidth: 2)
                RoundedRectangle(cornerRadius: 14).strokeBorder(gold.opacity(0.63), lineWidth: 0.8).padding(5)
            }.shadow(color: gold.opacity(0.42), radius: 20)
    }
}

private struct Sigil: View {
    let time: Double
    var body: some View {
        Canvas { ctx, size in
            let r = min(size.width, size.height) * 0.49
            let color = Color(hex: 0xFDE68A)
            ctx.translateBy(x: size.width / 2, y: size.height / 2)
            ctx.rotate(by: .radians(time * 0.085))
            for k in [0.35, 0.42, 0.7, 0.89, 0.96, 1] {
                let d = k * r
                ctx.stroke(Path(ellipseIn: CGRect(x: -d, y: -d, width: d * 2, height: d * 2)),
                           with: .color(color.opacity(0.55)), lineWidth: k == 0.96 ? 1.6 : 0.7)
            }
            for i in 0..<96 {
                var line = Path()
                line.move(to: CGPoint(x: 0, y: -r * 0.96))
                line.addLine(to: CGPoint(x: 0, y: -r * (i % 4 == 0 ? 0.87 : 0.93)))
                ctx.stroke(line, with: .color(color.opacity(0.76)), lineWidth: 1)
                if i % 12 == 0 {
                    var petal = Path()
                    petal.move(to: CGPoint(x: 0, y: -r * 0.89))
                    petal.addLine(to: CGPoint(x: r * 0.35, y: -r * 0.33))
                    petal.addLine(to: CGPoint(x: 0, y: -r * 0.1))
                    petal.addLine(to: CGPoint(x: -r * 0.35, y: -r * 0.33))
                    petal.closeSubpath()
                    ctx.stroke(petal, with: .color(color.opacity(0.5)), lineWidth: 0.8)
                    ctx.draw(Text("✦").foregroundColor(color), at: CGPoint(x: 0, y: -r * 0.78))
                }
                ctx.rotate(by: .degrees(3.75))
            }
            ctx.draw(Text("✦").font(.system(size: r * 0.4)).foregroundColor(color), at: .zero)
        }
    }
}

struct FusionResults: View {
    let fusion: StarFusion
    let copy: VaultCopy
    let navigate: (AppRoute) -> Void
    @Environment(OnboardingStore.self) private var language
    @Environment(\.dismiss) private var dismiss

    private var subtitle: String {
        if !fusion.loaded && !fusion.failed { return copy("tag_constellation_fusion_loading") }
        if fusion.works.isEmpty { return copy("tag_constellation_fusion_zero") }
        if fusion.exactCount == fusion.works.count {
            return copy("tag_constellation_fusion_exact_count", String(fusion.exactCount))
        }
        return copy("tag_constellation_fusion_hybrid_count", String(fusion.exactCount), String(fusion.works.count))
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVStack(spacing: 12) {
                    Text(subtitle).font(.subheadline.bold()).foregroundStyle(Theme.brand)
                    HStack {
                        Button(copy("tag_constellation_fusion_save_channel")) { fusion.save(to: VaultChannelStore()) }
                            .buttonStyle(.borderedProminent).disabled(fusion.savedName != nil)
                        Button(copy("tag_constellation_fusion_pixiv_search")) { navigate(.searchResults(word: fusion.pair.query)) }
                            .buttonStyle(.bordered)
                    }.buttonBorderShape(.capsule).font(.footnote.bold())
                    if let name = fusion.savedName {
                        Text(copy("tag_constellation_channel_saved", name)).font(.footnote)
                    } else if fusion.saveFailed {
                        Text(copy("tag_constellation_error")).font(.footnote).foregroundStyle(.secondary)
                    }
                    if !fusion.works.isEmpty {
                        WaterfallGrid(items: fusion.works, columns: MuteStore.shared.waterfallColumns, spacing: 8,
                                      estimatedRelativeHeight: { $0.waterfallImageHeightRatio },
                                      aspectRatio: { $0.imageAspectRatio }) { work in
                            Button { navigate(.illustDetail(work.id)) } label: {
                                IllustWaterfallCell(illust: work)
                            }.buttonStyle(.plain)
                        }
                    } else if fusion.loaded && !fusion.hasMore {
                        ContentUnavailableView(copy("tag_constellation_fusion_empty"), systemImage: "sparkles")
                    }
                    if fusion.failed {
                        InlineError(message: copy("tag_constellation_error")) { Task { await fusion.load() } }
                    } else if fusion.hasMore || !fusion.loaded {
                        ProgressView().padding().task(id: fusion.page) { if fusion.loaded { await fusion.load() } }
                    }
                }.padding(10)
            }.nativeScrollEdges().refreshable { await fusion.load(reset: true) }
                .navigationTitle(fusion.pair.title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) {
                        Button { dismiss() } label: { Image(systemName: "xmark") }
                            .accessibilityLabel(copy("tag_constellation_card_dismiss"))
                    }
                }
        }
    }
}
