import Foundation

/// A place on the board, seen from the top. y goes up.
public struct Pt: Hashable, Sendable, Comparable {
    public var x, y: Int
    @inlinable public init(_ x: Int, _ y: Int) { self.x = x; self.y = y }
    @inlinable public static func < (a: Pt, b: Pt) -> Bool { a.x != b.x ? a.x < b.x : a.y < b.y }
    @inlinable public static func + (a: Pt, b: Pt) -> Pt { Pt(a.x + b.x, a.y + b.y) }
    @inlinable public static func - (a: Pt, b: Pt) -> Pt { Pt(a.x - b.x, a.y - b.y) }
    public static let zero = Pt(0, 0)
    public func distance(_ b: Pt) -> Double { let dx = Double(x - b.x), dy = Double(y - b.y); return (dx * dx + dy * dy).squareRoot() }
}
/// More than 0 when a, b, c turn to the left. Exact within ±1 m.
@inlinable public func cross(_ a: Pt, _ b: Pt, _ c: Pt) -> Int { (b.x &- a.x) &* (c.y &- a.y) &- (b.y &- a.y) &* (c.x &- a.x) }

/// Edges included.
public struct Box: Hashable, Sendable {
    public var x0, y0, x1, y1: Int
    @inlinable public init(_ x0: Int, _ y0: Int, _ x1: Int, _ y1: Int) { self.x0 = x0; self.y0 = y0; self.x1 = x1; self.y1 = y1 }
    public init(_ a: Pt, _ b: Pt) { self.init(min(a.x, b.x), min(a.y, b.y), max(a.x, b.x), max(a.y, b.y)) }
    public init?(_ points: some Sequence<Pt>) {
        var it = points.makeIterator()
        guard let f = it.next() else { return nil }
        self.init(f.x, f.y, f.x, f.y)
        while let p = it.next() { x0 = min(x0, p.x); y0 = min(y0, p.y); x1 = max(x1, p.x); y1 = max(y1, p.y) }
    }
    public var width: Int { x1 - x0 }
    public var height: Int { y1 - y0 }
    public var middle: Pt { Pt((x0 + x1) / 2, (y0 + y1) / 2) }
    @inlinable public func grown(_ d: Int) -> Box { Box(x0 - d, y0 - d, x1 + d, y1 + d) }
    @inlinable public func union(_ b: Box) -> Box { Box(min(x0, b.x0), min(y0, b.y0), max(x1, b.x1), max(y1, b.y1)) }
    @inlinable public func touches(_ b: Box) -> Bool { x0 <= b.x1 && b.x0 <= x1 && y0 <= b.y1 && b.y0 <= y1 }
    @inlinable public func holds(_ p: Pt) -> Bool { x0 <= p.x && p.x <= x1 && y0 <= p.y && p.y <= y1 }
    public func holds(_ b: Box) -> Bool { x0 <= b.x0 && y0 <= b.y0 && x1 >= b.x1 && y1 >= b.y1 }
    public var corners: [Pt] { [Pt(x0, y0), Pt(x1, y0), Pt(x1, y1), Pt(x0, y1)] }
}

public enum Geo {
    /// Quarter turns are exact; other angles are rounded to a nanometre.
    public static func turn(_ p: Pt, _ tenths: Int) -> Pt {
        switch Lengths.angle(tenths) {
        case 0: return p
        case 900: return Pt(-p.y, p.x)
        case 1800: return Pt(-p.x, -p.y)
        case 2700: return Pt(p.y, -p.x)
        case let a:
            let r = Double(a) * .pi / 1800, c = cos(r), s = sin(r), x = Double(p.x), y = Double(p.y)
            return Pt(Int((x * c - y * s).rounded()), Int((x * s + y * c).rounded()))
        }
    }
    /// Distance of a point from a stretch.
    @inlinable public static func distance(_ p: Pt, _ a: Pt, _ b: Pt) -> Double {
        let dx = Double(b.x - a.x), dy = Double(b.y - a.y), px = Double(p.x - a.x), py = Double(p.y - a.y), l = dx * dx + dy * dy
        if l == 0 { return (px * px + py * py).squareRoot() }
        let t = px * dx + py * dy
        if t <= 0 { return (px * px + py * py).squareRoot() }
        if t >= l { let qx = Double(p.x - b.x), qy = Double(p.y - b.y); return (qx * qx + qy * qy).squareRoot() }
        // Whole numbers: near a line, two large products are almost the same
        return Double(cross(a, b, p).magnitude) / l.squareRoot()
    }
    /// They share at least one point.
    @inlinable public static func meet(_ a: Pt, _ b: Pt, _ c: Pt, _ d: Pt) -> Bool {
        if max(a.x, b.x) < min(c.x, d.x) || max(c.x, d.x) < min(a.x, b.x) || max(a.y, b.y) < min(c.y, d.y) || max(c.y, d.y) < min(a.y, b.y) { return false }
        let p = cross(a, b, c).signum(), q = cross(a, b, d).signum(), r = cross(c, d, a).signum(), s = cross(c, d, b).signum()
        return p * q <= 0 && r * s <= 0
    }
    @inlinable public static func distance(_ a: Pt, _ b: Pt, _ c: Pt, _ d: Pt) -> Double {
        if meet(a, b, c, d) { return 0 }
        return min(min(distance(a, c, d), distance(b, c, d)), min(distance(c, a, b), distance(d, a, b)))
    }
    /// Twice the area; more than 0 when it runs to the left. Coordinates are taken from the first corner, so that it cannot run over for a board.
    public static func area2(_ p: [Pt]) -> Double {
        guard p.count > 2 else { return 0 }
        var s = 0.0
        for i in 1..<p.count - 1 { s += Double(cross(p[0], p[i], p[i + 1])) }
        return s
    }
    /// Even and odd crossings; points on the edge count as inside.
    public static func holds(_ poly: [Pt], _ p: Pt) -> Bool {
        var inside = false, a = poly[poly.count - 1]
        for b in poly {
            if (a.y > p.y) != (b.y > p.y) {
                let c = cross(a, b, p)
                if c == 0 { return true }
                if (c > 0) == (b.y > a.y) { inside.toggle() }
            } else if cross(a, b, p) == 0, min(a.x, b.x) <= p.x, p.x <= max(a.x, b.x), min(a.y, b.y) <= p.y, p.y <= max(a.y, b.y) { return true }
            a = b
        }
        return inside
    }
    /// The first two edges that touch where they should not.
    public static func selfCrossing(_ p: [Pt]) -> Pt? {
        let n = p.count
        guard n > 3 else { return n == 3 && cross(p[0], p[1], p[2]) == 0 ? p[0] : nil }
        let boxes = (0..<n).map { Box(p[$0], p[($0 + 1) % n]) }, grid = Grid(boxes)
        for i in 0..<n {
            let a = p[i], b = p[(i + 1) % n]
            if a == b { return a }
            var bad: Pt?
            grid.each(boxes[i]) { j in
                guard j > i, bad == nil else { return }
                let c = p[j], d = p[(j + 1) % n]
                if j == i + 1 || (i == 0 && j == n - 1) {
                    // Neighbours may share their corner only
                    let (u, v, w) = j == i + 1 ? (a, b, d) : (b, a, c)
                    if cross(u, v, w) == 0, (u.x - v.x) * (w.x - v.x) >= 0, (u.y - v.y) * (w.y - v.y) >= 0 { bad = v }
                } else if meet(a, b, c, d) { bad = c }
            }
            if let bad { return bad }
        }
        return nil
    }
    /// Without corners on a straight line and without the same point twice.
    public static func tidy(_ p: [Pt]) -> [Pt] {
        var out: [Pt] = []
        for q in p where out.last != q { out.append(q) }
        while out.count > 1, out.first == out.last { out.removeLast() }
        var i = 0
        while out.count > 2, i < out.count {
            let a = out[(i + out.count - 1) % out.count], c = out[(i + 1) % out.count]
            if cross(a, out[i], c) == 0 { out.remove(at: i); i = max(0, i - 1) } else { i += 1 }
        }
        return out
    }
    /// Points on an arc, not the first one. No point between them is farther than `near` from the arc.
    public static func arc(_ c: (x: Double, y: Double), _ r: Double, from: Double, sweep: Double, near: Double = 2000) -> [Pt] {
        let step = 2 * acos(max(0.5, 1 - near / max(r, near * 2))), turns = abs(sweep) / step, n = turns.isFinite ? Int(min(2000, max(1, turns.rounded(.up)))) : 2000
        // Numbers from files can be anything; far away is refused by whoever asked
        func whole(_ v: Double) -> Int { v.isNaN ? 0 : Int(min(1e15, max(-1e15, v)).rounded()) }
        return (1...n).map { let a = from + sweep * Double($0) / Double(n); return Pt(whole(c.x + r * cos(a)), whole(c.y + r * sin(a))) }
    }
    /// A rectangle with round corners, to the left.
    public static func rounded(_ b: Box, _ r: Int) -> [Pt] {
        let r = min(r, min(b.width, b.height) / 2)
        guard r > 0 else { return b.corners }
        var p: [Pt] = []
        for (c, a, s) in [(Pt(b.x1 - r, b.y0 + r), -90.0, Pt(b.x1 - r, b.y0)), (Pt(b.x1 - r, b.y1 - r), 0.0, Pt(b.x1, b.y1 - r)), (Pt(b.x0 + r, b.y1 - r), 90.0, Pt(b.x0 + r, b.y1)), (Pt(b.x0 + r, b.y0 + r), 180.0, Pt(b.x0, b.y0 + r))] {
            p.append(s)
            p += arc((Double(c.x), Double(c.y)), Double(r), from: a * .pi / 180, sweep: .pi / 2)
        }
        return tidy(p)
    }
}

/// All points not farther than `r` from the core. The core is a point, a line, or a convex polygon that runs to the left.
public struct Blob: Hashable, Sendable {
    public var core: [Pt]
    public var r: Int
    public init(_ core: [Pt], _ r: Int) { self.core = core; self.r = r }
    public var box: Box { Box(core)!.grown(r) }
    public func moved(_ d: Pt) -> Blob { Blob(core.map { $0 + d }, r) }
    public func grown(_ d: Int) -> Blob { Blob(core, r + d) }

    /// Distance of the cores; 0 when they touch.
    public static func cores(_ a: [Pt], _ b: [Pt]) -> Double {
        if a.count == 1 {
            if b.count == 1 { return a[0].distance(b[0]) }
            if b.count == 2 { return Geo.distance(a[0], b[0], b[1]) }
        } else if a.count == 2 {
            if b.count == 1 { return Geo.distance(b[0], a[0], a[1]) }
            if b.count == 2 { return Geo.distance(a[0], a[1], b[0], b[1]) }
        }
        if a.count > 2, Geo.holds(a, b[0]) { return 0 }
        if b.count > 2, Geo.holds(b, a[0]) { return 0 }
        var d = Double.infinity
        for i in 0..<(a.count > 2 ? a.count : 1) {
            for k in 0..<(b.count > 2 ? b.count : 1) {
                d = min(d, Geo.distance(a[i], a[(i + 1) % a.count], b[k], b[(k + 1) % b.count]))
                if d == 0 { return 0 }
            }
        }
        return d
    }
    /// Free room between them; less than 0 when they lie on each other.
    public func gap(_ b: Blob) -> Double { Blob.cores(core, b.core) - Double(r) - Double(b.r) }
    /// Connected well enough to count on it: the middle of one is in the copper of the other.
    public func joins(_ b: Blob) -> Bool { Blob.cores(core, b.core) <= Double(max(r, b.r)) }
    public func holds(_ p: Pt) -> Bool { Blob.cores(core, [p]) <= Double(r) }

    /// A polygon around the blob grown by `d`: nowhere nearer than that, and at most `rough` farther.
    public func around(_ d: Int, rough: Double = 5000) -> [Pt] {
        let R = Double(r + d) + 3
        guard r + d > 0 else { return core }
        let n = max(8, Int((.pi / acos(1 - min(0.29, rough / (R + rough)))).rounded(.up))), out = R / cos(.pi / Double(n))
        // The corners of a regular polygon at every point of the core, and then the hull round them
        let ring = (0..<n).map { i -> Pt in let a = (Double(i) + 0.5) * 2 * .pi / Double(n); return Pt(Int((out * cos(a)).rounded()), Int((out * sin(a)).rounded())) }
        if core.count == 1 { return ring.map { $0 + core[0] } }
        return Blob.hull(core.flatMap { c in ring.map { $0 + c } })
    }
    static func hull(_ p: [Pt]) -> [Pt] {
        let s = p.sorted()
        func half(_ s: some Sequence<Pt>) -> [Pt] {
            var h: [Pt] = []
            for q in s { while h.count > 1, cross(h[h.count - 2], h[h.count - 1], q) <= 0 { h.removeLast() }; h.append(q) }
            h.removeLast()
            return h
        }
        return half(s) + half(s.reversed())
    }
}

/// Finds things near a place. Made once for a set of boxes.
public struct Grid: Sendable {
    let boxes: [Box]
    private let x0, y0, size, nx, ny: Int
    private var start: [Int32] = [], items: [Int32] = []

    public init(_ boxes: [Box]) {
        self.boxes = boxes
        guard var all = boxes.first else { x0 = 0; y0 = 0; size = 1; nx = 0; ny = 0; return }
        var sum = 0.0
        for b in boxes { all = all.union(b); sum += Double(b.width + b.height) }
        // About as large as the things, and not many more cells than things
        let mean = sum / Double(boxes.count) / 2, w = Double(all.width) + 1, h = Double(all.height) + 1
        var s = max(mean * 1.5, (w * h / Double(boxes.count * 2)).squareRoot(), max(w, h) / 4000, 1)
        // Many very large things among small ones must not fill the memory
        while boxes.reduce(0.0, { $0 + (Double($1.width) / s + 1) * (Double($1.height) / s + 1) }) > Double(boxes.count) * 24 + 4096 { s *= 2 }
        x0 = all.x0; y0 = all.y0; size = Int(s.rounded(.up))
        nx = all.width / size + 1; ny = all.height / size + 1
        var count = [Int32](repeating: 0, count: nx * ny + 1)
        for b in boxes { for cy in (b.y0 - y0) / size...(b.y1 - y0) / size { for cx in (b.x0 - x0) / size...(b.x1 - x0) / size { count[cy * nx + cx + 1] += 1 } } }
        for i in 1..<count.count { count[i] += count[i - 1] }
        start = count
        items = [Int32](repeating: 0, count: Int(count[count.count - 1]))
        for (i, b) in boxes.enumerated() { for cy in (b.y0 - y0) / size...(b.y1 - y0) / size { for cx in (b.x0 - x0) / size...(b.x1 - x0) / size { let c = cy * nx + cx; items[Int(count[c])] = Int32(i); count[c] += 1 } } }
    }
    /// Everything whose box touches this one, each once.
    @inline(__always) public func each(_ q: Box, _ visit: (Int) -> Void) {
        guard nx > 0, q.x1 >= x0, q.y1 >= y0 else { return }
        let ax = max(0, (q.x0 - x0) / size), ay = max(0, (q.y0 - y0) / size), bx = min(nx - 1, (q.x1 - x0) / size), by = min(ny - 1, (q.y1 - y0) / size)
        guard ax <= bx, ay <= by else { return }
        for cy in ay...by {
            for cx in ax...bx {
                let c = cy * nx + cx
                for k in Int(start[c])..<Int(start[c + 1]) {
                    let i = Int(items[k]), b = boxes[i]
                    guard b.touches(q) else { continue }
                    // It is in several cells: only the first one that both share counts
                    if max(ax, (b.x0 - x0) / size) == cx, max(ay, (b.y0 - y0) / size) == cy { visit(i) }
                }
            }
        }
    }
    public func near(_ q: Box) -> [Int] { var all: [Int] = []; each(q) { all.append($0) }; return all }
}

/// Copper with any outline: polygons with holes, grown by `r`.
public struct Area: Sendable {
    /// Runs to the left.
    public let outer: [Pt]
    /// Run to the right.
    public let holes: [[Pt]]
    public let r: Int
    public let box: Box
    let ends: [(Pt, Pt)]
    let grid: Grid

    public init(outer: [Pt], holes: [[Pt]], r: Int) {
        self.outer = outer; self.holes = holes; self.r = r
        var e: [(Pt, Pt)] = []
        for l in [outer] + holes { for i in l.indices { e.append((l[i], l[(i + 1) % l.count])) } }
        ends = e
        grid = Grid(e.map { Box($0.0, $0.1) })
        box = Box(outer)!.grown(r)
    }
    /// Inside the core or on its edge.
    public func coreHolds(_ p: Pt) -> Bool {
        guard box.holds(p) else { return false }
        var inside = false, on = false
        // Straight to the right
        grid.each(Box(p.x, p.y, box.x1, p.y)) { i in
            let (a, b) = ends[i], c = cross(a, b, p)
            if c == 0, Box(a, b).holds(p) { on = true }
            if (a.y > p.y) != (b.y > p.y), c != 0, (c > 0) == (b.y > a.y) { inside.toggle() }
        }
        return on || inside
    }
    /// Distance of the cores, exact when it is less than `reach`.
    public func distance(_ core: [Pt], within reach: Int) -> Double {
        if coreHolds(core[0]) { return 0 }
        // The area can lie inside the other one
        if core.count > 2, Geo.holds(core, outer[0]) { return 0 }
        var d = Double.infinity
        grid.each(Box(core)!.grown(reach)) { i in
            guard d > 0 else { return }
            let e = ends[i]
            for k in 0..<(core.count > 2 ? core.count : 1) { d = min(d, core.count == 1 ? Geo.distance(core[0], e.0, e.1) : Geo.distance(core[k], core[(k + 1) % core.count], e.0, e.1)) }
        }
        return d
    }
    public func distance(_ other: Area, within reach: Int) -> Double {
        if coreHolds(other.outer[0]) || other.coreHolds(outer[0]) { return 0 }
        var d = Double.infinity
        for e in other.ends { grid.each(Box(e.0, e.1).grown(reach)) { i in if d > 0 { d = min(d, Geo.distance(e.0, e.1, ends[i].0, ends[i].1)) } } }
        return d
    }
    public func joins(_ b: Blob) -> Bool { let m = max(r, b.r); return distance(b.core, within: m + 1) <= Double(m) }
    public func holds(_ p: Pt) -> Bool { distance([p], within: r + 1) <= Double(r) }
}
