import SwiftUI
import MetalKit
import simd

private typealias Vector = StarOrbits.V
private typealias RGBA = SIMD4<Float>

private extension SIMD4 where Scalar == Float {
    static let ice = Self(0.49, 0.827, 0.988, 1)
    static let gold = Self(0.984, 0.749, 0.141, 1)
    static let violet = Self(0.655, 0.545, 0.98, 1)
    static let white = Self(repeating: 1)

    init(_ color: UIColor) {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        color.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(Float(r), Float(g), Float(b), Float(a))
    }

    func alpha(_ value: Double) -> Self { Self(x, y, z, Float(value)) }
}

struct ConstellationCanvas: View {
    let graph: StarChart?
    let orbits: StarOrbits
    let focused: String?
    let sonar, paused: Bool
    let copy: VaultCopy
    @Binding var contact: StarOrbits.Contact?
    let tap: (TagStar?) -> Void
    let fuse: (TagStar, TagStar) -> Void
    @Environment(\.accessibilityReduceMotion) private var reduced
    @State private var photos: [URL: StarPhoto] = [:]
    private var urls: Set<URL> { Set(graph?.nodes.compactMap(\.preview) ?? []) }

    var body: some View {
        StarSurface(canvas: self, photos: photos, reduced: reduced)
            .accessibilityRepresentation {
                ForEach(graph?.nodes ?? []) { star in Button(star.title) { tap(star) } }
            }
            .sensoryFeedback(.impact(weight: .medium), trigger: contact?.locked) { _, value in
                value == true && AppSettingsStore.shared.hapticControlsEnable
            }
            .task(id: urls) {
                let wanted = urls
                photos = photos.filter { wanted.contains($0.key) }
                await withTaskGroup(of: (URL, StarPhoto?).self) { tasks in
                    for url in wanted where photos[url] == nil {
                        tasks.addTask {
                            guard let image = await PixivImageCache.shared.load(url), !Task.isCancelled else {
                                return (url, nil)
                            }
                            return (url, StarPhoto(image))
                        }
                    }
                    for await (url, photo) in tasks where !Task.isCancelled { photos[url] = photo }
                }
            }
    }
}

private func pixels(_ width: Int, _ height: Int, draw: (CGContext) -> Void) -> Data {
    var bytes = Data(count: width * height * 4)
    bytes.withUnsafeMutableBytes { storage in
        guard let cg = CGContext(data: storage.baseAddress, width: width, height: height, bitsPerComponent: 8,
                                 bytesPerRow: width * 4, space: CGColorSpaceCreateDeviceRGB(),
                                 bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return }
        draw(cg)
    }
    return bytes
}

private struct StarPhoto: Sendable {
    static let side = 224
    let bytes: Data
    let accent: RGBA?

    init?(_ image: UIImage) {
        guard let cg = image.cgImage else { return nil }
        let side = CGFloat(Self.side)
        let scale = side / CGFloat(max(1, min(cg.width, cg.height)))
        let w = CGFloat(cg.width) * scale, h = CGFloat(cg.height) * scale
        bytes = pixels(Self.side, Self.side) { context in
            context.draw(cg, in: CGRect(x: (side - w) / 2, y: (side - h) / 2, width: w, height: h))
        }
        accent = ArtlistStage.imageAccent(cg).map(RGBA.init)
    }
}

private struct StarSurface: UIViewRepresentable {
    let canvas: ConstellationCanvas
    let photos: [URL: StarPhoto]
    let reduced: Bool

    func makeUIView(context: Context) -> OrbitView { OrbitView(engine: canvas.orbits) }
    func sizeThatFits(_ proposal: ProposedViewSize, uiView: OrbitView, context: Context) -> CGSize? {
        proposal.replacingUnspecifiedDimensions()
    }
    func updateUIView(_ view: OrbitView, context: Context) {
        view.update(canvas, photos: photos, reduced: reduced)
    }
    static func dismantleUIView(_ view: OrbitView, coordinator: ()) {
        view.isPaused = true
        view.delegate = nil
        view.canvas = nil
    }
}

// CPU and GPU share four float4s for each sprite. No per-frame text layout,
// SwiftUI geometry observation, view state updates or full-size image uploads.
private struct StarSprite {
    var rect, color, fx, extra: RGBA
}

private struct StarUniforms {
    var viewport, movement, primary, secondary: RGBA
}

private final class StarGPU {
    static let shared = MTLCreateSystemDefaultDevice().flatMap(StarGPU.init)
    let device: MTLDevice
    let queue: MTLCommandQueue
    let sky, sprites: MTLRenderPipelineState

    private init?(_ device: MTLDevice) {
        guard let library = device.makeDefaultLibrary(), let queue = device.makeCommandQueue() else { return nil }
        func pipeline(_ name: String, blend: Bool) -> MTLRenderPipelineState? {
            let desc = MTLRenderPipelineDescriptor()
            desc.vertexFunction = library.makeFunction(name: name + "Vertex")
            desc.fragmentFunction = library.makeFunction(name: name + "Fragment")
            let color = desc.colorAttachments[0]!
            color.pixelFormat = .bgra8Unorm
            color.isBlendingEnabled = blend
            color.sourceRGBBlendFactor = .one
            color.destinationRGBBlendFactor = .oneMinusSourceAlpha
            color.sourceAlphaBlendFactor = .one
            color.destinationAlphaBlendFactor = .oneMinusSourceAlpha
            return try? device.makeRenderPipelineState(descriptor: desc)
        }
        guard let sky = pipeline("shaftSky", blend: false), let sprites = pipeline("shaftStar", blend: true) else { return nil }
        self.sky = sky
        self.sprites = sprites
        self.device = device
        self.queue = queue
    }

    func atlas(width: Int, height: Int, count: Int) -> MTLTexture? {
        let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .rgba8Unorm, width: width, height: height, mipmapped: false)
        desc.textureType = .type2DArray
        desc.arrayLength = max(1, count)
        desc.storageMode = .shared
        desc.usage = .shaderRead
        return device.makeTexture(descriptor: desc)
    }
}

private extension MTLTexture {
    func upload(_ data: Data, at index: Int) {
        data.withUnsafeBytes { buffer in
            guard let base = buffer.baseAddress, index < arrayLength else { return }
            replace(region: MTLRegionMake2D(0, 0, width, height), mipmapLevel: 0, slice: index,
                    withBytes: base, bytesPerRow: 4 * width, bytesPerImage: 4 * width * height)
        }
    }
}

private final class OrbitView: MTKView, MTKViewDelegate, UIGestureRecognizerDelegate {
    var canvas: ConstellationCanvas?
    private let engine: StarOrbits
    private let gpu = StarGPU.shared
    private var sky, photos, labels: MTLTexture?
    private var uploaded = Set<Int>()
    private var sizes: [Vector] = []
    private var keys: [String] = []
    private var primary = RGBA.ice, secondary = RGBA.violet
    private var skyTime = -1.0
    private var painter = StarPainter()
    private var buffers: [MTLBuffer] = []
    private let inFlight = DispatchSemaphore(value: 3)
    private var bufferIndex = 0
    private var previousContact: StarOrbits.Contact?
    private var grabbed: Int?
    private var manipulating = false
    private var lastEmptyTap = -1.0
    private var centerPoint: Vector { Vector(bounds.width * 0.5, bounds.height * 0.48) }

    init(engine: StarOrbits) {
        self.engine = engine
        super.init(frame: .zero, device: StarGPU.shared?.device)
        autoResizeDrawable = false
        isPaused = true
        isOpaque = true
        framebufferOnly = true
        colorPixelFormat = .bgra8Unorm
        delegate = self
        let drag = UIPanGestureRecognizer(target: self, action: #selector(pan))
        drag.maximumNumberOfTouches = 1
        let pinch = UIPinchGestureRecognizer(target: self, action: #selector(zoom))
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped))
        for gesture in [drag, pinch, tap] {
            gesture.delegate = self
            addGestureRecognizer(gesture)
        }
    }
    required init(coder: NSCoder) { fatalError("Use init(engine:)") }

    override func didMoveToWindow() {
        super.didMoveToWindow()
        isPaused = window == nil || canvas?.paused != false
        setNeedsLayout()
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        // SwiftUI may probe the representable with an unbounded size during layout.
        guard let screen = window?.screen, !bounds.isEmpty,
              bounds.width.isFinite, bounds.height.isFinite else { return }
        let scale = min(screen.scale, 2.5)
        let size = CGSize(width: ceil(bounds.width * scale), height: ceil(bounds.height * scale))
        if drawableSize != size { drawableSize = size }
    }

    func update(_ value: ConstellationCanvas, photos images: [URL: StarPhoto], reduced: Bool) {
        let previous = canvas
        canvas = value
        engine.reduced = reduced
        isPaused = window == nil || value.paused
        let nodes = value.graph?.nodes ?? []
        let rebound = previous?.graph?.nodes != nodes
        if rebound, let graph = value.graph {
            let ids = nodes.map(\.id)
            if ids != keys { grabbed = nil; manipulating = false; previousContact = nil }
            keys = ids
            engine.bind(graph)
            // Match the Java String.hashCode hue of the Android sky.
            let hash = graph.core.tag.utf16.reduce(UInt32(0)) { $0 &* 31 &+ UInt32($1) }
            secondary = RGBA(UIColor(hue: CGFloat((hash & 0x7fff_ffff) % 360) / 360,
                                     saturation: 0.76, brightness: 0.9032, alpha: 1))
            skyTime = -1
        }
        if photos == nil || previous?.graph?.nodes.map(\.preview) != nodes.map(\.preview) {
            photos = gpu?.atlas(width: StarPhoto.side, height: StarPhoto.side, count: nodes.count)
            uploaded.removeAll()
        }
        if labels == nil || rebound || previous?.sonar != value.sonar || previous?.copy.tag != value.copy.tag {
            labels = gpu?.atlas(width: 512, height: 112, count: nodes.count)
            sizes = nodes.enumerated().map { i, star in
                bakeLabel(star, index: i, sonar: value.sonar, copy: value.copy)
            }
        }
        for (i, star) in nodes.enumerated() where !uploaded.contains(i) {
            guard let url = star.preview, let image = images[url] else { continue }
            photos?.upload(image.bytes, at: i)
            uploaded.insert(i)
        }
        let accent = nodes.first?.preview.flatMap { images[$0]?.accent } ?? RGBA(UIColor(Theme.brand))
        if primary != accent { primary = accent; skyTime = -1 }
    }

    private func bakeLabel(_ star: TagStar, index: Int, sonar: Bool, copy: VaultCopy) -> Vector {
        let core = index == 0
        let color = star.soul || (sonar && !star.explored) ? StarInk.gold : star.explored ? StarInk.ice : StarInk.fog
        let hue = UIColor(color)
        let title = star.title.count > 12 ? String(star.title.prefix(11)) + "…" : star.title
        var sub = ""
        if core {
            sub = [star.tag == star.title ? "" : star.tag, TagStar.count(star.works)].filter { !$0.isEmpty }.joined(separator: " · ")
        } else if star.soul { sub = copy("tag_constellation_badge_soul") }
        else if !star.explored { sub = copy("tag_constellation_badge_fog") }
        let style = NSMutableParagraphStyle()
        style.lineBreakMode = .byTruncatingTail
        style.alignment = .center
        func line(_ text: String, _ size: CGFloat, _ weight: UIFont.Weight, _ ink: UIColor) -> NSAttributedString {
            NSAttributedString(string: text, attributes: [.font: UIFont.systemFont(ofSize: size, weight: weight),
                .foregroundColor: ink, .paragraphStyle: style])
        }
        let text = line(title, core ? 13.5 : 11.2, .bold, .white)
        let extra = line(sub, core ? 10 : 9.2, .semibold, hue)
        let a = text.size(), b = sub.isEmpty ? .zero : extra.size()
        let w = min(170, ceil(max(a.width, b.width)) + 14), h = min(37, ceil(a.height + b.height) + 7)
        let bytes = pixels(512, 112) { cg in
            cg.translateBy(x: 0, y: 112)
            cg.scaleBy(x: 3, y: -3)
            UIGraphicsPushContext(cg)
            defer { UIGraphicsPopContext() }
            let rect = CGRect(x: 0.5, y: 0.5, width: w - 1, height: h - 1)
            let pill = UIBezierPath(roundedRect: rect, cornerRadius: min(12, h / 2))
            UIColor(StarInk.midnight).withAlphaComponent(0.86).setFill()
            pill.fill()
            hue.withAlphaComponent(0.55).setStroke()
            pill.lineWidth = 0.65
            pill.stroke()
            text.draw(in: CGRect(x: 6, y: 3, width: w - 12, height: ceil(a.height)))
            extra.draw(in: CGRect(x: 6, y: 3 + a.height, width: w - 12, height: ceil(b.height)))
        }
        labels?.upload(bytes, at: index)
        return Vector(w, h)
    }

    func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        touch.location(in: self).x > 16 && canvas?.graph != nil
    }

    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool {
        other.view === self && (gesture is UIPinchGestureRecognizer || other is UIPinchGestureRecognizer)
    }

    private func location(_ gesture: UIGestureRecognizer) -> Vector {
        let p = gesture.location(in: self)
        return Vector(p.x, p.y) - centerPoint
    }

    @objc private func tapped(_ tap: UITapGestureRecognizer) {
        guard let canvas, let graph = canvas.graph else { return }
        if let i = engine.hit(location(tap)), graph.nodes.indices.contains(i) {
            canvas.tap(graph.nodes[i])
        } else {
            canvas.tap(nil)
            let now = CACurrentMediaTime()
            if now - lastEmptyTap < 0.32 { engine.resetCamera() }
            lastEmptyTap = now
        }
    }

    @objc private func pan(_ drag: UIPanGestureRecognizer) {
        guard let canvas, let graph = canvas.graph else { return }
        let p = location(drag), offset = drag.translation(in: self)
        let delta = Vector(offset.x, offset.y)
        switch drag.state {
        case .began, .changed:
            if drag.state == .began { grabbed = engine.hit(p - delta); manipulating = true }
            guard manipulating else { return }
            if let grabbed { engine.drag(grabbed, to: p) } else { engine.pan(delta) }
            drag.setTranslation(.zero, in: self)
        default:
            let pair = engine.release()
            let released = manipulating && drag.state == .ended
            manipulating = false
            if released, let pair, graph.nodes.indices.contains(pair.from), graph.nodes.indices.contains(pair.to) {
                engine.burst(pair)
                canvas.fuse(graph.nodes[pair.from], graph.nodes[pair.to])
            } else if released && grabbed == nil {
                let v = drag.velocity(in: self)
                engine.coast(Vector(v.x, v.y))
            }
            grabbed = nil
            publishContact()
        }
    }

    @objc private func zoom(_ pinch: UIPinchGestureRecognizer) {
        switch pinch.state {
        case .began, .changed:
            if pinch.state == .began {
                _ = engine.release()
                grabbed = nil
                publishContact()
            }
            manipulating = true
            engine.pinch(pinch.scale, at: location(pinch))
            pinch.scale = 1
        default: manipulating = false
        }
    }

    private func publishContact() {
        guard previousContact != engine.contact else { return }
        previousContact = engine.contact
        canvas?.contact = engine.contact
    }

    func mtkView(_ view: MTKView, drawableSizeWillChange size: CGSize) { sky = nil }

    func draw(in view: MTKView) {
        guard let gpu, let canvas, let labels, let photos, !bounds.isEmpty, !isPaused,
              bounds.width.isFinite, bounds.height.isFinite else { return }
        engine.tick(CACurrentMediaTime())
        publishContact()
        let active = manipulating || engine.needsFastUpdates
        let maximum = window?.screen.maximumFramesPerSecond ?? 60
        let rate = engine.reduced ? 30 : active ? maximum : min(maximum, 60)
        if preferredFramesPerSecond != rate { preferredFramesPerSecond = rate }
        guard inFlight.wait(timeout: .now()) == .success else { return }
        var committed = false
        defer { if !committed { inFlight.signal() } }
        guard let command = gpu.queue.makeCommandBuffer() else { return }
        let size = Vector(bounds.width, bounds.height)
        var u = StarUniforms(viewport: RGBA(Float(size.x), Float(size.y), Float(engine.time), Float(engine.zoom)),
                             movement: RGBA(Float(engine.camera.x * 0.00055), Float(engine.camera.y * 0.00055),
                                            Float(engine.charge), Float(engine.glide)), primary: primary, secondary: secondary)
        if sky == nil {
            let factor = min(1, 960 / max(size.x, size.y))
            let desc = MTLTextureDescriptor.texture2DDescriptor(pixelFormat: .bgra8Unorm,
                width: max(1, Int(size.x * factor)), height: max(1, Int(size.y * factor)), mipmapped: false)
            desc.usage = [.renderTarget, .shaderRead]
            desc.storageMode = .private
            sky = gpu.device.makeTexture(descriptor: desc)
            skyTime = -1
        }
        guard let sky else { return }
        guard let pass = currentRenderPassDescriptor, let drawable = currentDrawable else { return }
        if engine.time - skyTime >= (active ? 1.0 / 30 : 1.0 / 15) {
            let background = MTLRenderPassDescriptor()
            background.colorAttachments[0].texture = sky
            background.colorAttachments[0].loadAction = .dontCare
            background.colorAttachments[0].storeAction = .store
            guard let encoder = command.makeRenderCommandEncoder(descriptor: background) else { return }
            var skyInputs = u
            skyInputs.viewport.x = Float(sky.width)
            skyInputs.viewport.y = Float(sky.height)
            encoder.setRenderPipelineState(gpu.sky)
            encoder.setFragmentBytes(&skyInputs, length: MemoryLayout<StarUniforms>.stride, index: 0)
            encoder.drawPrimitives(type: .triangle, vertexStart: 0, vertexCount: 3)
            encoder.endEncoding()
            skyTime = engine.time
        }
        painter.build(engine: engine, size: size, canvas: canvas, keys: keys, sizes: sizes, uploaded: uploaded)
        let bytes = painter.items.count * MemoryLayout<StarSprite>.stride
        if buffers.count <= bufferIndex || buffers[bufferIndex].length < bytes {
            guard let buffer = gpu.device.makeBuffer(length: max(32768, bytes * 2), options: .storageModeShared) else { return }
            if bufferIndex == buffers.count { buffers.append(buffer) } else { buffers[bufferIndex] = buffer }
        }
        let buffer = buffers[bufferIndex]
        painter.items.withUnsafeBytes { raw in
            if let base = raw.baseAddress { buffer.contents().copyMemory(from: base, byteCount: bytes) }
        }
        pass.colorAttachments[0].loadAction = .dontCare
        guard let encoder = command.makeRenderCommandEncoder(descriptor: pass) else { return }
        encoder.setRenderPipelineState(gpu.sprites)
        encoder.setVertexBytes(&u, length: MemoryLayout<StarUniforms>.stride, index: 0)
        encoder.setVertexBuffer(buffer, offset: 0, index: 1)
        encoder.setFragmentTexture(sky, index: 0)
        encoder.setFragmentTexture(photos, index: 1)
        encoder.setFragmentTexture(labels, index: 2)
        encoder.drawPrimitives(type: .triangleStrip, vertexStart: 0, vertexCount: 26, instanceCount: painter.items.count)
        encoder.endEncoding()
        command.present(drawable)
        command.addCompletedHandler { [inFlight] _ in inFlight.signal() }
        committed = true
        bufferIndex = (bufferIndex + 1) % 3
        command.commit()
    }
}

private struct StarPainter {
    var items: [StarSprite] = []
    private static let dust: [(Vector, Double, Double)] = (1...96).map { i in
        func noise(_ scale: Double) -> Double {
            let n = sin(Double(i) * scale) * 43758.5453
            return n - floor(n)
        }
        return (Vector(noise(127.1), noise(311.7)), [0.14, 0.34, 0.58][i % 3], 0.85 + noise(74.7) * 1.45)
    }

    @MainActor mutating func build(engine: StarOrbits, size: Vector, canvas: ConstellationCanvas,
                                   keys: [String], sizes: [Vector], uploaded: Set<Int>) {
        items.removeAll(keepingCapacity: true)
        let z = engine.zoom, t = engine.time
        let center = size * Vector(0.5, 0.48)
        func at(_ p: Vector) -> Vector { center + engine.screen(p) }
        func position(_ i: Int) -> Vector { at(engine.bodies[i].p) }
        func quad(_ a: Vector, _ b: Vector, _ color: RGBA, _ fx: RGBA, _ extra: RGBA = .zero) {
            items.append(StarSprite(rect: RGBA(Float(a.x), Float(a.y), Float(b.x), Float(b.y)),
                                    color: color, fx: fx, extra: extra))
        }
        func dot(_ p: Vector, _ r: Double, _ color: RGBA, glow: Bool = false) {
            quad(p, Vector(repeating: r), color, RGBA(glow ? 1 : 2, 0, 0, 0))
        }
        func ring(_ p: Vector, _ r: Double, _ stretch: Double, _ color: RGBA,
                  _ width: Double, phase: Double = -1, dash: Bool = false) {
            quad(p, Vector(r + 1.5, (r + 1.5) * stretch), color, RGBA(4, Float(r + 1.5), Float(width / 2), Float(phase)),
                 RGBA(dash ? Float(r * 0.65) : 0, 0, 0, 0))
        }
        func line(_ a: Vector, _ b: Vector, _ color: RGBA, _ width: Double,
                  control: Vector? = nil, dash: Bool = false, fade: Bool = false) {
            let p = control ?? (a + b) * 0.5
            quad(a, b, color, RGBA(3, Float(width * 0.5), dash ? Float(distance(a, b) / 7) : 0, fade ? 1 : 0),
                 RGBA(Float(p.x), Float(p.y), 0, 0))
        }
        quad(size * 0.5, size * 0.5, .white, .zero)
        for (i, dust) in Self.dust.enumerated() {
            let (uv, depth, r) = dust
            let xy = uv - engine.camera * (z * depth) / size
            let p = (xy - Vector(floor(xy.x), floor(xy.y))) * size
            let alpha = (0.38 + depth) * (0.63 + 0.3 * sin(t * (1.1 + depth) + Double(i)))
            dot(p, r * 0.7, (i % 4 == 0 ? RGBA.ice : .white).alpha(alpha))
        }
        let u = t.truncatingRemainder(dividingBy: 5.4) / 1.2
        if !engine.reduced && u < 1 {
            let p = size * Vector(0.96 - u, 0.14 + u * 0.32)
            let alpha = sin(.pi * u) * 0.85
            line(p + Vector(78, -51), p, .ice.alpha(alpha), 1.25, fade: true)
            dot(p, 6, .white.alpha(alpha), glow: true)
        }
        guard let graph = canvas.graph, graph.nodes.count == engine.bodies.count else { return }
        for (i, r) in [152.0, 266, 378].enumerated() {
            let phase = (t * 0.025 + Double(i) * 0.34).truncatingRemainder(dividingBy: 1)
            ring(at(.zero), r * z, 1.22, (i == 1 ? RGBA.gold : .ice).alpha(0.22), 0.85, phase: phase, dash: i == 1)
        }
        for e in graph.edges {
            let a = position(e.a), b = position(e.b), delta = b - a
            let main = e.a == 0
            let bend = (main ? 0.08 : 0.14) * (e.b.isMultiple(of: 2) ? 1 : -1)
            let control = (a + b) * 0.5 + Vector(-delta.y, delta.x) * bend
            let fog = engine.bodies[e.b].fog > 0.5
            let color: RGBA = fog ? (canvas.sonar ? .gold : .violet) : .ice
            let active = canvas.focused == keys[e.b] || engine.dragged == e.b ||
                canvas.focused == keys[e.a] || engine.dragged == e.a
            let opacity = active ? 0.92 : main ? 0.28 + e.weight * 0.38 : 0.18
            line(a, b, color.alpha(opacity), main ? 0.7 + e.weight : 0.7, control: control, dash: !main || fog)
            if main {
                let u = (t * (0.18 + 0.07 * e.weight) + Double(e.b) * 0.381).truncatingRemainder(dividingBy: 1)
                let p = a * ((1 - u) * (1 - u)) + control * (2 * u * (1 - u)) + b * (u * u)
                dot(p, 5.5, color, glow: true)
                dot(p, 1.4, .white)
            }
        }
        for i in engine.trail.indices.dropFirst() {
            let u = Double(i) / Double(engine.trail.count)
            let color: RGBA = engine.contact?.locked == true ? .gold : .ice
            let end = at(engine.trail[i])
            line(at(engine.trail[i - 1]), end, color.alpha(u * 0.78), u * 5)
            if i.isMultiple(of: 3) { dot(end, 2.8 * u, .white) }
        }
        if let contact = engine.contact {
            let a = position(contact.from), b = position(contact.to)
            let color: RGBA = contact.locked ? .gold : .ice
            var previous = a
            for i in 1...12 {
                let u = Double(i) / 12
                let p = a + (b - a) * u + Vector(0, sin(u * 28 + t * 46) * 4)
                line(previous, p, color, 2.5)
                previous = p
            }
            dot((a + b) * 0.5, 66, color.alpha(0.6), glow: true)
        }
        for wave in engine.waves {
            let u = wave.age / wave.duration
            let r = wave.radius * z * (1 - pow(1 - u, 3))
            let color = (wave.gold ? RGBA.gold : .ice).alpha(1 - u)
            let p = at(wave.center)
            ring(p, r, 1, color, 2 * (1 - u))
            for i in 0..<wave.sparks {
                let angle = Double(i) * 2.39996
                dot(p + Vector(cos(angle), sin(angle)) * r * (0.42 + 0.1 * Double(i % 6)), 2.2 - u, color)
            }
        }
        func node(_ i: Int) {
            let star = graph.nodes[i], body = engine.bodies[i], p = position(i)
            let r = body.radius * body.scale * z
            let core = i == 0, selected = keys[i] == canvas.focused
            let highlight = selected || engine.contact?.to == i
            let color: RGBA = star.soul || (canvas.sonar && !star.explored) ? .gold : body.fog > 0.5 ? .violet : .ice
            dot(p, r * ((core ? 2.25 : 1.85) + body.pulse), color.alpha(highlight || core ? 0.86 : 0.55), glow: true)
            quad(p, Vector(repeating: r + 10), color.alpha(core || highlight ? 1.6 : 0.95),
                 RGBA(5, Float(r), uploaded.contains(i) ? Float(i) : -1, Float(body.fog)),
                 RGBA(core || highlight || star.soul ? 1 : 0, canvas.sonar ? 1 : 0, Float(t * 0.5), 0))
            if star.explored { dot(p + Vector(0.707, -0.707) * r, 2.75, .white) }
            guard core || selected || z >= 0.5 && body.scale > 0.55 else { return }
            let glyph = sizes[i], halfSize = glyph * (0.5 * min(1.18, max(0.76, z)))
            let pos = p + Vector(0, r + (core ? 10 : 5) + halfSize.y)
            quad(pos, halfSize, .white, RGBA(6, Float(i), 0, 0),
                 RGBA(Float(glyph.x * 3 / 512), Float(glyph.y * 3 / 112), 0, 0))
        }
        for i in graph.nodes.indices where i != engine.dragged { node(i) }
        if let i = engine.dragged { node(i) }
    }
}
