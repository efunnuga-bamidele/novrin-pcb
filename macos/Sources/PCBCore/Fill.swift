import Foundation

/// The copper of the areas.
public struct Fill: Sendable {
    public struct Filled: Sendable {
        public let zone: Int
        public let layer: Layer
        public let net: Int
        public let pieces: [Area]
        /// Why there is nothing, when it could not be worked out.
        public let failed: String?
        /// Pads of the net with fewer than two spokes: index in the items of the copper.
        public let thin: [Int]
    }
    public let zones: [Filled]
    public static let none = Fill(zones: [])

    /// Everything an area depends on. The same input gives the same area, so it is not worked out twice.
    struct Input: Equatable, Sendable {
        var zone: Zone
        var insides: [[Pt]] = []
        var away: [Obstacle] = []
        var closed: [[Pt]] = []
        var spoked: [Obstacle] = []
        var joined: [Blob] = []
    }
    struct Obstacle: Equatable, Sendable { var blob: Blob; var distance: Int; var item = 0; var axes: [Pt] = [] }
    public final class Memory: @unchecked Sendable {
        private let lock = NSLock()
        private var all: [Int: (Input, [Area], String?, [Int])] = [:]
        public init() {}
        func find(_ i: Input) -> ([Area], String?, [Int])? { lock.withLock { all[i.zone.id].flatMap { $0.0 == i ? ($0.1, $0.2, $0.3) : nil } } }
        func keep(_ i: Input, _ a: [Area], _ f: String?, _ t: [Int]) { lock.withLock { all[i.zone.id] = (i, a, f, t) } }
        func only(_ ids: Set<Int>) { lock.withLock { all = all.filter { ids.contains($0.key) } } }
    }

    public init(zones: [Filled]) { self.zones = zones }
    /// Nil when stopped.
    public init?(_ b: Board, _ c: Copper, memory: Memory? = nil, isStopped: @Sendable () -> Bool = { false }) {
        var out: [Filled] = []
        for (i, z) in b.zones.enumerated() {
            if isStopped() { return nil }
            func add(_ a: [Area], _ f: String?, _ t: [Int]) { out.append(Filled(zone: z.id, layer: z.layer, net: z.net, pieces: a, failed: f, thin: t)) }
            guard b.copper.contains(z.layer) else { add([], "its layer is not on this board", []); continue }
            guard z.points.count > 2, Geo.selfCrossing(z.points) == nil else { add([], "its outline crosses itself", []); continue }
            guard b.outline.count > 2, Geo.selfCrossing(b.outline) == nil else { add([], "the board has no proper outline", []); continue }
            let input = Self.input(b, c, i)
            if let m = memory?.find(input) { add(m.0, m.1, m.2); continue }
            do {
                let (a, t) = try Self.work(input, isStopped)
                memory?.keep(input, a, nil, t)
                add(a, nil, t)
            } catch Region.Failed.stopped { return nil } catch {
                let why = "it is too much to work out"
                memory?.keep(input, [], why, [])
                add([], why, [])
            }
        }
        memory?.only(Set(b.zones.map(\.id)))
        zones = out
    }

    static func input(_ b: Board, _ c: Copper, _ index: Int) -> Input {
        let z = b.zones[index], box = Box(z.points)!, half = z.least / 2
        var n = Input(zone: z)
        n.insides = [z.points, b.outline]
        func edges(_ p: [Pt], _ d: Int) { for i in p.indices { let a = p[i], e = p[(i + 1) % p.count]; if Box(a, e).grown(d + half + mm).touches(box) { n.away.append(Obstacle(blob: Blob([a, e], 0), distance: d)) } } }
        edges(z.points, 0)
        let edge = b.rules.edge
        edges(b.outline, edge)
        for o in b.cutouts where Box(o.points)?.grown(edge).touches(box) == true { n.closed.append(o.points); edges(o.points, edge) }
        for k in b.keepouts where k.layer == nil || k.layer == z.layer { if Box(k.points)?.touches(box) == true { n.closed.append(k.points); edges(k.points, 0) } }
        for o in b.zones[..<index] where o.layer == z.layer && Box(o.points)?.grown(2 * c.farthest + o.clearance + z.clearance).touches(box) == true {
            n.closed.append(o.points); edges(o.points, max(c.distance(z.net, o.net), z.clearance, o.clearance))
        }
        let look = max(c.farthest, z.clearance, z.spokeGap)
        for i in c.grid.near(box.grown(look + half)).sorted() {
            let t = c.items[i]
            guard t.layers & z.layer.bit != 0 else { continue }
            if t.net != z.net || z.net <= 0 { n.away.append(Obstacle(blob: t.blob, distance: max(c.distance(z.net, t.net), z.clearance))) } else {
                n.joined.append(t.blob)
                if z.hasSpokes, case .pad(let part, let k) = t.ref, let pi = c.partIndex[part], let f = b.parts[pi].footprint.flatMap({ c.footprints[$0] }) {
                    let p = b.parts[pi]
                    // Along the sides of the pad
                    let d = f.pads[k], long = z.spokeGap + half + 20_000
                    n.spoked.append(Obstacle(blob: t.blob, distance: z.spokeGap, item: i, axes: [Pt(d.width / 2 + long, 0), Pt(0, d.height / 2 + long), Pt(-d.width / 2 - long, 0), Pt(0, -d.height / 2 - long)].map { Geo.turn($0, p.angle) }))
                }
            }
        }
        for i in c.drillGrid.near(box.grown(max(b.rules.bare, z.clearance) + half)).sorted() where !c.drills[i].isPlated { n.away.append(Obstacle(blob: c.drills[i].blob, distance: max(b.rules.bare, z.clearance))) }
        return n
    }

    static func work(_ n: Input, _ isStopped: () -> Bool) throws(Region.Failed) -> ([Area], [Int]) {
        let z = n.zone, half = z.least / 2
        var r = Region()
        // Both outlines are simple, so inside both is 2
        for p in n.insides { r.add(p, kind: 0) }
        for o in n.away { r.add(o.blob.around(o.distance + half), kind: 1) }
        for p in n.closed { r.add(p, kind: 1) }
        for o in n.spoked {
            r.add(o.blob.around(o.distance + half), kind: 2)
            let m = Box(o.blob.core)!.middle, side = max(z.spoke - z.least, 20_000) / 2
            for a in o.axes {
                let l = a.distance(.zero), s = Pt(Int((Double(-a.y) * Double(side) / l).rounded()), Int((Double(a.x) * Double(side) / l).rounded()))
                r.add([m - s, m + a - s, m + a + s, m + s], kind: 3)
            }
        }
        let all = try r.pieces(most: 6_000_000, isStopped: isStopped) { $0[0] == 2 && $0[1] == 0 && ($0[2] == 0 || $0[3] > 0) }
        var pieces: [Area] = []
        for p in all {
            if isStopped() { throw .stopped }
            let a = Area(outer: p.outer, holes: p.holes, r: half)
            // Copper without a connection is left out
            if n.joined.contains(where: { $0.box.touches(a.box) && a.joins($0) }) { pieces.append(a) }
        }
        var thin: [Int] = []
        for o in n.spoked {
            let m = Box(o.blob.core)!.middle
            let whole = o.axes.count { a in
                let e = m + a, h = Pt(m.x + a.x / 2, m.y + a.y / 2)
                return pieces.contains { $0.box.holds(e) && $0.coreHolds(e) && $0.coreHolds(h) }
            }
            if whole < 2, pieces.contains(where: { $0.box.touches(o.blob.box) }) { thin.append(o.item) }
        }
        return (pieces, thin)
    }
}
