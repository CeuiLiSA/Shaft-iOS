import Foundation
import simd

/// ConstellationPhysicsEngine.kt. World units are dp, screen units are points.
/// The simulation stays outside Observation. Only discrete HUD changes re-layout the page.
final class StarOrbits {
    typealias V = SIMD2<Double>
    final class Body {
        let key: String
        var p = V.zero, v = V.zero
        var radius = 48.0, orbit = 0.0, angle = 0.0, speed = 0.0
        var scale = 1.0, delay = 0.0, progress = 1.0, lift = 0.0, pulse = 0.0
        var fog: Double
        var explored: Bool

        init(_ node: TagStar) {
            key = node.id
            explored = node.explored
            fog = explored ? 0 : 1
        }

        func slot(offset: Double = 0) -> V {
            V(cos(angle), sin(angle) * 1.22) * (orbit + offset)
        }
    }

    struct Contact: Equatable {
        let from, to: Int
        let locked: Bool
    }

    struct Wave {
        var center: V
        let radius, duration: Double
        let gold: Bool
        var sparks = 0
        var age = 0.0
    }

    private(set) var bodies: [Body] = []
    private(set) var waves: [Wave] = []
    private(set) var camera = V.zero, zoom = 1.0
    private(set) var time = 0.0, glide = 0.0, charge = 0.0
    private(set) var trail: [V] = []
    private(set) var dragged: Int?
    private(set) var contact: Contact?
    private var target = V.zero, fling = V.zero, finger = V.zero
    private var targetZoom = 1.0
    private var defaultZoom: Double { bodies.count > 14 ? 0.56 : bodies.count > 7 ? 0.68 : 0.88 }
    private var last: TimeInterval?
    var reduced = false
    var needsFastUpdates: Bool {
        !reduced && (dragged != nil || length(fling) > 6 || glide > 0 || !waves.isEmpty
            || distance(camera, target) > 0.2 || abs(zoom - targetZoom) > 0.001)
    }

    func bind(_ graph: StarChart) {
        if graph.nodes.map(\.id) == bodies.map(\.key) {
            for (i, node) in graph.nodes.enumerated() where node.explored && !bodies[i].explored {
                let b = bodies[i]
                b.explored = true
                b.pulse = 1
                waves.append(Wave(center: b.p, radius: b.radius * 5.2, duration: 0.75, gold: true, sparks: 18))
            }
            return
        }
        let animate = !bodies.isEmpty && !reduced
        let previous = Dictionary(uniqueKeysWithValues: bodies.map { ($0.key, $0) })
        let anchor = previous[graph.core.id]
        let core = Body(graph.core)
        let sats = graph.nodes.dropFirst()
        let count = sats.count, inner = min(5, count / 2)
        let rings = count <= 6 ? [count] : count <= 13 ? [inner, count - inner] : [5, 6, count - 11]
        let low = sats.map(\.score).min() ?? 0
        let span = max(0.0001, (sats.map(\.score).max() ?? 1) - low)
        bodies = [core]
        for (ring, n) in rings.enumerated() {
            for slot in 0..<n {
                let i = bodies.count - 1, node = graph.nodes[i + 1]
                let body = Body(node)
                let affinity = count == 1 ? 0.85 : (node.score - low) / span
                let workScale = min(1, log1p(Double(max(1, node.works))) / 12)
                body.radius = 24 + 11 * (0.45 * affinity + 0.55 * workScale)
                body.angle = [-0.30, 0.18, -0.52][ring] + 2 * .pi * Double(slot) / Double(n)
                body.orbit = [152.0, 266, 378][ring] + Double(i * 53 % 21 - 10)
                body.speed = [0.016, 0.010, 0.006][ring]
                body.p = body.slot()
                if animate {
                    if let anchor, let old = previous[body.key] {
                        body.p = old.p - anchor.p
                        body.scale = min(1.35, max(0.65, old.radius * old.scale / body.radius))
                    } else {
                        body.p = previous[body.key].map { $0.p * 0.45 } ?? body.p * 0.2
                        body.v = body.slot() * (115 / body.orbit)
                        body.scale = 0.08
                        body.delay = 0.05 + Double(i) * 0.032
                        body.progress = 0
                    }
                }
                bodies.append(body)
            }
        }
        _ = release()
        resetCamera()
        if animate {
            glide = 1.05
            core.pulse = 0.9
            if let anchor {
                core.scale = min(0.96, max(0.45, anchor.scale * anchor.radius / 48))
                // Rebase the entire scene, not just the promoted node. Do not
                // clamp here: a far-panned viewport must preserve frame zero.
                camera -= anchor.p
                for i in waves.indices { waves[i].center -= anchor.p }
            } else {
                zoom = defaultZoom + 0.14
                core.scale = 0.54
                core.progress = 0.25
            }
            waves.append(Wave(center: .zero, radius: 440, duration: 0.92, gold: false))
        } else {
            camera = .zero
            zoom = defaultZoom
            waves.removeAll()
        }
    }

    func ping() {
        waves.append(Wave(center: .zero, radius: 480, duration: 1.15, gold: true))
        for b in bodies where !b.explored { b.pulse = 1 }
    }

    func burst(_ pair: Contact) {
        let p = (bodies[pair.from].p + bodies[pair.to].p) * 0.5
        waves.append(Wave(center: p, radius: 380, duration: 0.72, gold: true, sparks: 26))
        waves.append(Wave(center: p, radius: 240, duration: 0.52, gold: false, sparks: 18))
    }

    func world(_ point: V) -> V { point / zoom + camera }
    func screen(_ world: V) -> V { (world - camera) * zoom }

    func hit(_ point: V) -> Int? {
        let p = world(point)
        return bodies.indices.reversed().filter {
            distance(bodies[$0].p, p) <= bodies[$0].radius * bodies[$0].scale + max(16, 10 / zoom)
        }.min { distance_squared(bodies[$0].p, p) < distance_squared(bodies[$1].p, p) }
    }

    func drag(_ index: Int, to point: V) {
        guard bodies.indices.contains(index) else { return }
        dragged = index
        finger = world(point)
        fling = .zero
    }

    func release() -> Contact? {
        defer { dragged = nil; contact = nil; charge = 0; trail.removeAll(keepingCapacity: true) }
        return contact?.locked == true ? contact : nil
    }

    private func clamp(_ value: V, _ limit: Double = 640) -> V {
        simd_clamp(value, V(repeating: -limit), V(repeating: limit))
    }

    func pan(_ delta: V) {
        camera = clamp(camera - delta / zoom)
        target = camera
        fling = .zero
    }

    func coast(_ velocity: V) {
        if !reduced { fling = clamp(-velocity / zoom, 1400) }
    }

    func pinch(_ factor: Double, at point: V) {
        let before = world(point)
        targetZoom = min(2.15, max(0.4, zoom * factor))
        zoom = targetZoom
        camera = clamp(before - point / zoom)
        target = camera
        fling = .zero
    }

    func focus(_ id: String, zoom: Double = 1.04) {
        guard let b = bodies.first(where: { $0.key == id }) else { return }
        target = clamp(b.p * 0.42)
        targetZoom = zoom
        fling = .zero
    }

    func resetCamera() {
        target = .zero
        targetZoom = defaultZoom
        fling = .zero
    }

    func tick(_ now: TimeInterval) {
        defer { last = now }
        step(now - (last ?? now - 1 / 60))
    }

    func step(_ raw: Double) {
        let dt = min(0.033, max(0.001, raw))
        if !reduced { time += dt }
        glide = max(0, glide - dt)
        if length(fling) > 6 {
            target = clamp(target + fling * dt)
            fling *= exp(-5.4 * dt)
        }
        let alpha = reduced ? 1 : 1 - exp(-(glide > 0 ? 4.6 : 10.5) * dt)
        camera += (target - camera) * alpha
        zoom += (targetZoom - zoom) * alpha
        for (i, b) in bodies.enumerated() {
            if b.delay > 0 { b.delay -= dt }
            else { b.progress = min(1, b.progress + dt * 2.15) }
            b.fog += ((b.explored ? 0.0 : 1.0) - b.fog) * (1 - exp(-5.6 * dt))
            b.pulse = max(0, b.pulse - dt * 1.05)
            b.lift += ((dragged == i ? 1.0 : 0.0) - b.lift) * (1 - exp(-16 * dt))
            let u = b.progress - 1
            let scale = (1 + 2.45 * u * u * u + 1.45 * u * u) * (1 + 0.2 * b.lift)
            b.scale += (scale - b.scale) * (1 - exp(-(glide > 0 ? 6.5 : 14) * dt))
            if dragged == i {
                let move = (finger - b.p) * (1 - exp(-28 * dt))
                b.v = move / dt
                b.p += move
            } else if i == 0 {
                b.v = (b.v - b.p * (36 * dt)) * exp(-9.5 * dt)
                b.p += b.v * dt
            } else {
                if !reduced { b.angle += b.speed * dt }
                let breath = reduced ? 0 : sin(time * 1.25 + Double(i - 1) * 0.73) * 5
                let k = glide > 0 ? 6.2 : 10.5
                b.v = (b.v + (b.slot(offset: breath) - b.p) * (k * dt)) * exp(-5.6 * dt)
            }
        }
        if !reduced, let dragged {
            let point = bodies[dragged].p
            if trail.last.map({ distance($0, point) > 3 }) ?? true {
                trail.append(point)
                if trail.count > 16 { trail.removeFirst() }
            } else if !trail.isEmpty { trail.removeFirst() }
        }
        magnetism(dt)
        for (i, a) in bodies.enumerated() {
            for j in bodies.indices.dropFirst(i + 1) {
                if let c = contact, min(c.from, c.to) == i && max(c.from, c.to) == j { continue }
                let b = bodies[j], delta = b.p - a.p
                let d = max(0.5, length(delta / V(1, 1.16)))
                let overlap = a.radius + b.radius + 56 - d
                if overlap <= 0 { continue }
                let impulse = delta * (overlap * 40 * dt / d)
                if i > 0 && i != dragged { a.v -= impulse }
                if j != dragged { b.v += impulse }
            }
        }
        for i in bodies.indices.dropFirst() where dragged != i { bodies[i].p += bodies[i].v * dt }
        for i in waves.indices { waves[i].age += dt }
        waves.removeAll { $0.age >= $0.duration || reduced }
    }

    private func magnetism(_ dt: Double) {
        contact = nil
        charge = 0
        guard let dragged else { return }
        let b = bodies[dragged]
        var nearest = Double.infinity
        for (i, other) in bodies.enumerated() where i != dragged {
            let d = distance(b.p, other.p), combined = b.radius + other.radius
            let attract = combined * 2.25, lock = combined * 1.28
            guard d < attract, d < nearest else { continue }
            nearest = d
            charge = min(1, (attract - d) / (attract - lock * 0.65))
            contact = Contact(from: dragged, to: i, locked: d <= lock)
        }
        if let contact, contact.to != 0 {
            let other = bodies[contact.to]
            other.v += (b.p - other.p) * (charge * 48 * dt / max(1, nearest))
        }
    }
}
