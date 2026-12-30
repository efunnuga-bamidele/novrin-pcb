import Foundation

/// A board with its copper and print worked out, for drawing it and for finding what is under the pointer.
public struct Scene: Sendable {
    public let board: Board, copper: Copper, ink: Print, rim: Check.Rim
    /// Around the body and the pads, in the order of the parts; parts without a footprint get a small box.
    public let rooms: [Box]
    public let roomGrid: Grid
    public init(_ b: Board) {
        board = b; copper = Copper(b); ink = Print(b, copper); rim = Check.Rim(b)
        let f = copper.footprints
        rooms = b.parts.map { p in Box((p.footprint.flatMap { f[$0]?.room } ?? Scene.empty).corners.map { p.place($0) })! }
        roomGrid = Grid(rooms)
    }
    static let empty = Box(-2 * mm, -mm, 2 * mm, mm)

    public func item(_ r: Ref) -> Copper.Item? { copper.items.first { $0.ref == r } }
    /// The piece of copper under the pointer: on this layer first, small things before large ones. Pads of a part in hand do not count.
    public func copper(at p: Pt, reach: Int, layer: Layer, others: Bool = true) -> Int? {
        var best: (Int, Double)?
        copper.grid.each(Box(p, p).grown(reach)) { i in
            let x = copper.items[i], on = x.layers & layer.bit != 0
            guard on || others && x.layers != 0 else { return }
            let d = max(0, Blob.cores(x.blob.core, [p]) - Double(x.blob.r))
            guard d <= Double(reach) else { return }
            let rank = d + (on ? 0 : 1e9) + (x.isTrack ? 1e6 : 0)
            if best == nil || rank < best!.1 { best = (i, rank) }
        }
        return best?.0
    }
    public struct Seen: Sendable {
        public var layers: UInt8, print = true, areas = true
        public init(layers: UInt8, print: Bool = true, areas: Bool = true) { self.layers = layers; self.print = print; self.areas = areas }
    }
    /// Everything under the pointer, the nearest to the user first.
    public func hits(_ p: Pt, reach: Int, layer: Layer, _ seen: Seen) -> [Ref] {
        let b = board, near = Double(reach)
        var out: [Ref] = []
        func add(_ r: Ref) { if !out.contains(r) { out.append(r) } }
        func edge(_ q: [Pt]) -> Bool { q.indices.contains { Geo.distance(p, q[$0], q[($0 + 1) % q.count]) <= near } }
        if seen.print {
            for n in b.notes where n.strokes.contains(where: { Geo.distance(p, $0.a, $0.b) <= near + Double(n.height) / 3 }) { add(.note(n.id)) }
            for l in b.lines where Geo.distance(p, l.a, l.b) <= near + Double(l.width / 2) { add(.line(l.id)) }
        }
        for v in b.vias where v.at.distance(p) <= Double(v.size / 2) + near / 2 { add(.via(v.id)) }
        var tracks: [(Int, Int)] = [], parts: [Int] = []
        copper.grid.each(Box(p, p).grown(reach)) { i in
            let x = copper.items[i]
            guard x.layers & seen.layers != 0, Blob.cores(x.blob.core, [p]) <= Double(x.blob.r) + near / 2 else { return }
            if case .track(let t) = x.ref { tracks.append((x.layers & layer.bit != 0 ? 0 : 1, t)) } else if case .pad(let q, _) = x.ref, x.blob.holds(p) { parts.append(q) }
        }
        for q in parts { add(.part(q)) }
        tracks.sort { $0 < $1 }
        for t in tracks where t.0 == 0 { add(.track(t.1)) }
        let front: (Part) -> Bool = { $0.isBack == (layer == .bottom) }
        var bodies: [(Int, Int, Int)] = []
        roomGrid.each(Box(p, p)) { i in let q = b.parts[i]; bodies.append((front(q) ? 0 : 1, rooms[i].width / 1000 * (rooms[i].height / 1000), q.id)) }
        for q in bodies.sorted(by: { $0 < $1 }) { add(.part(q.2)) }
        for t in tracks where t.0 == 1 { add(.track(t.1)) }
        for h in b.holes where h.blob.gap(Blob([p], reach)) <= 0 { add(.hole(h.id)) }
        for k in b.keepouts where k.points.count > 2 && edge(k.points) { add(.keepout(k.id)) }
        for k in b.cutouts where k.points.count > 2 && (edge(k.points) || Geo.holds(k.points, p)) { add(.cutout(k.id)) }
        if b.outline.count > 1, edge(b.outline) { add(.outline) }
        if seen.areas {
            for z in b.zones where z.points.count > 2 && z.layer.bit & seen.layers != 0 && edge(z.points) { add(.zone(z.id)) }
            for z in b.zones.sorted(by: { ($0.layer == layer ? 0 : 1) < ($1.layer == layer ? 0 : 1) }) where z.points.count > 2 && z.layer.bit & seen.layers != 0 && Geo.holds(z.points, p) { add(.zone(z.id)) }
        }
        for k in b.keepouts where k.points.count > 2 && Geo.holds(k.points, p) { add(.keepout(k.id)) }
        return out
    }
    /// The place of a thing, for moving the view there and for its mark.
    public func box(_ r: Ref) -> Box? {
        let b = board
        switch r {
        case .part(let i): return copper.partIndex[i].map { rooms[$0] }
        case .pad, .track, .via: return item(r)?.blob.box ?? copper.drills.first { $0.ref == r }?.blob.box
        case .zone(let i): return b.zones.first { $0.id == i }.flatMap { Box($0.points) }
        case .keepout(let i): return b.keepouts.first { $0.id == i }.flatMap { Box($0.points) }
        case .cutout(let i): return b.cutouts.first { $0.id == i }.flatMap { Box($0.points) }
        case .hole(let i): return b.holes.first { $0.id == i }?.blob.box
        case .note(let i): return b.notes.first { $0.id == i }.flatMap { n in Box(n.strokes.flatMap { [$0.a, $0.b] } + [n.at])?.grown(n.width) }
        case .line(let i): return b.lines.first { $0.id == i }.map { Box($0.a, $0.b).grown($0.width / 2) }
        case .outline: return b.box
        case .net, .footprint: return nil
        }
    }
    /// Everything that lies wholly in a frame. Areas, keep-outs and the outline have to be clicked.
    public func inside(_ f: Box, _ seen: Seen) -> Set<Ref> {
        let b = board
        var out: Set<Ref> = []
        roomGrid.each(f) { if f.holds(rooms[$0]) { out.insert(.part(b.parts[$0].id)) } }
        copper.grid.each(f) { i in let x = copper.items[i]; if !x.isPad, x.layers & seen.layers != 0, f.holds(copper.boxes[i]) { out.insert(x.ref) } }
        for h in b.holes where f.holds(h.blob.box) { out.insert(.hole(h.id)) }
        if seen.print { for r in b.notes.map({ Ref.note($0.id) }) + b.lines.map({ Ref.line($0.id) }) { if let x = box(r), f.holds(x) { out.insert(r) } } }
        return out
    }
}

/// How a hand-drawn track goes from one place to another: one straight and one slanted piece.
public enum Bend {
    public static func way(_ a: Pt, _ b: Pt, slantFirst: Bool) -> [Pt] {
        let dx = b.x - a.x, dy = b.y - a.y, d = min(abs(dx), abs(dy))
        guard d > 0, abs(dx) != abs(dy) else { return a == b ? [a] : [a, b] }
        let s = Pt(dx.signum() * d, dy.signum() * d)
        return slantFirst ? [a, a + s, b] : [a, b - s, b]
    }
    /// The nearest place on a line, rounded to a nanometre.
    public static func nearest(_ p: Pt, _ a: Pt, _ b: Pt) -> Pt {
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y), l = dx * dx + dy * dy
        guard l > 0 else { return a }
        let t = min(1, max(0, (Double(p.x - a.x) * dx + Double(p.y - a.y) * dy) / l))
        return Pt(a.x + Int((dx * t).rounded()), a.y + Int((dy * t).rounded()))
    }
}

extension Board {
    /// Moves things. Locked parts stay, and the result says how many.
    @discardableResult public mutating func move(_ r: Set<Ref>, by d: Pt) -> Int {
        var held = 0
        func go(_ p: inout [Pt]) { for i in p.indices { p[i] = p[i] + d } }
        for i in parts.indices where r.contains(.part(parts[i].id)) { if parts[i].isLocked { held += 1 } else { parts[i].at = parts[i].at + d } }
        for i in tracks.indices where r.contains(.track(tracks[i].id)) { tracks[i].a = tracks[i].a + d; tracks[i].b = tracks[i].b + d }
        for i in vias.indices where r.contains(.via(vias[i].id)) { vias[i].at = vias[i].at + d }
        for i in zones.indices where r.contains(.zone(zones[i].id)) { go(&zones[i].points) }
        for i in keepouts.indices where r.contains(.keepout(keepouts[i].id)) { go(&keepouts[i].points) }
        for i in cutouts.indices where r.contains(.cutout(cutouts[i].id)) { go(&cutouts[i].points) }
        for i in holes.indices where r.contains(.hole(holes[i].id)) { holes[i].a = holes[i].a + d; holes[i].b = holes[i].b + d }
        for i in notes.indices where r.contains(.note(notes[i].id)) { notes[i].at = notes[i].at + d }
        for i in lines.indices where r.contains(.line(lines[i].id)) { lines[i].a = lines[i].a + d; lines[i].b = lines[i].b + d }
        if r.contains(.outline) { go(&outline) }
        return held
    }
    /// The next free name with these letters: R1, R2, …
    public func freeName(_ letters: String) -> String {
        let used = Set(parts.map { Texts.key($0.name).uppercased() })
        return (1...).lazy.map { "\(letters)\($0)" }.first { !used.contains($0.uppercased()) }!
    }
    /// Letters for the name of a part, from its footprint.
    public static func letters(_ f: Footprint) -> String {
        if f.pads.allSatisfy({ $0.kind == .bare || $0.number.isEmpty }) { return "H" }
        for (start, l) in [("chip-", "R"), ("diode-", "D"), ("do-", "D"), ("led-", "D"), ("axial-", "R"), ("disc-", "C"), ("radial-", "C"), ("pins-", "J"), ("screw-", "J"), ("point-", "TP"), ("sot-", "Q"), ("to-", "Q")] where f.id.hasPrefix(start) { return l }
        return "U"
    }
    /// Does it have a pad for every pin of the part?
    public func fits(_ f: Footprint, _ p: Part) -> Bool {
        let have = Set(f.pads.filter { $0.kind != .bare }.map { Texts.key($0.number) })
        return nets.allSatisfy { $0.pins.allSatisfy { $0.part != p.id || have.contains(Texts.key(p.pad(for: $0.pin))) } }
    }
    /// A copy that can be changed.
    public mutating func ownCopy(_ f: Footprint) -> String {
        let used = Set(footprints.map(\.id))
        var n = f
        n.id = (1...).lazy.map { "own-\($0)" }.first { !used.contains($0) }!
        n.title = f.isOwn ? f.title + " copy" : "Own: " + f.title
        n.isCompared = false
        footprints.append(n)
        return n.id
    }
}
extension Footprint {
    /// The body on the print, with gaps at the pads, and a dot beside the first pad.
    public mutating func printBody() {
        lines = Library.box(body, pads)
        if let p = pads.first(where: { $0.kind != .bare }) { lines.append(Library.dot(p.at.x - p.width / 2 - 450_000, p.at.y)) }
    }
}
