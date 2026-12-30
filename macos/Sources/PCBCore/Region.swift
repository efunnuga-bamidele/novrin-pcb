import Foundation

/// Unions and differences of polygons, in whole nanometres.
///
/// 1. All edges are cut where they cross, and the crossings are rounded. Rounding can make new crossings, so this is done again until there are none.
/// 2. Then edges only meet at their ends, and every comparison is exact. Each field between them gets its winding numbers.
/// 3. The border between fields that belong to the result and fields that do not is the result.
public struct Region {
    public static let kinds = 4
    /// How often a polygon of each kind goes round a field.
    public typealias Count = SIMD4<Int32>
    public struct Loop: Sendable { public var points: [Pt]; public var isHole: Bool }
    public struct Piece: Sendable { public var outer: [Pt]; public var holes: [[Pt]] }
    public enum Failed: Error { case tooMuch, notSettled, stopped }

    private struct Edge { var a, b: Pt; var w: Count }
    private var edges: [Edge] = []
    public init() {}

    /// Direction counts: to the left is +1. With `fill`, a polygon counts as +1 whichever way it runs.
    public mutating func add(_ p: [Pt], kind: Int) {
        guard p.count > 2 else { return }
        var one = Count(repeating: 0)
        one[kind] = Geo.area2(p) >= 0 ? 1 : -1
        for i in p.indices {
            let a = p[i], b = p[(i + 1) % p.count]
            if a < b { edges.append(Edge(a: a, b: b, w: one)) } else if b < a { edges.append(Edge(a: b, b: a, w: .zero &- one)) }
        }
    }
    public var size: Int { edges.count }

    /// `most` limits the number of edges after cutting.
    public func pieces(most: Int = 12_000_000, isStopped: () -> Bool = { false }, where inside: (Count) -> Bool) throws(Failed) -> [Piece] {
        let e = try Self.cut(edges, most: most, isStopped)
        if isStopped() { throw .stopped }
        return Self.trace(e, inside)
    }

    // MARK: Cutting

    private static func merged(_ e: inout [Edge]) {
        e.sort { $0.a != $1.a ? $0.a < $1.a : $0.b < $1.b }
        var n = 0
        for i in e.indices {
            if n > 0, e[n - 1].a == e[i].a, e[n - 1].b == e[i].b { e[n - 1].w = e[n - 1].w &+ e[i].w } else {
                if n > 0, e[n - 1].w == .zero { n -= 1 }
                e[n] = e[i]; n += 1
            }
        }
        if n > 0, e[n - 1].w == .zero { n -= 1 }
        e.removeLast(e.count - n)
    }
    private static func cut(_ start: [Edge], most: Int, _ isStopped: () -> Bool) throws(Failed) -> [Edge] {
        var e = start
        merged(&e)
        // Only what changed in the last round can cross something new
        var fresh = [Bool](repeating: true, count: e.count)
        for _ in 0..<40 {
            if isStopped() { throw .stopped }
            let boxes = e.map { Box($0.a, $0.b) }, grid = Grid(boxes)
            var cuts: [(Int, Pt)] = [], work = 0, isTooMuch = false
            for i in e.indices where fresh[i] {
                if i & 1023 == 0, isTooMuch || isStopped() { break }
                let p = e[i]
                grid.each(boxes[i]) { j in
                    guard j != i, !(fresh[j] && j < i) else { return }
                    work += 1
                    let q = e[j]
                    let c = cross(p.a, p.b, q.a), d = cross(p.a, p.b, q.b), f = cross(q.a, q.b, p.a), g = cross(q.a, q.b, p.b)
                    if (c > 0 && d > 0) || (c < 0 && d < 0) || (f > 0 && g > 0) || (f < 0 && g < 0) { return }
                    var touched = false
                    // An end on the other edge cuts it there
                    if c == 0, q.a != p.a, q.a != p.b, boxes[i].holds(q.a) { cuts.append((i, q.a)); touched = true }
                    if d == 0, q.b != p.a, q.b != p.b, boxes[i].holds(q.b) { cuts.append((i, q.b)); touched = true }
                    if f == 0, p.a != q.a, p.a != q.b, boxes[j].holds(p.a) { cuts.append((j, p.a)); touched = true }
                    if g == 0, p.b != q.a, p.b != q.b, boxes[j].holds(p.b) { cuts.append((j, p.b)); touched = true }
                    if touched || c == 0 || d == 0 || f == 0 || g == 0 { return }
                    let t = Double(f) / (Double(f) - Double(g))
                    let x = Pt(p.a.x + Int((Double(p.b.x - p.a.x) * t).rounded()), p.a.y + Int((Double(p.b.y - p.a.y) * t).rounded()))
                    if x != p.a, x != p.b { cuts.append((i, x)) }
                    if x != q.a, x != q.b { cuts.append((j, x)) }
                }
                if work > 400_000_000 || cuts.count > most { isTooMuch = true }
            }
            if isTooMuch { throw .tooMuch }
            if isStopped() { throw .stopped }
            if cuts.isEmpty { return e }
            cuts.sort { $0.0 < $1.0 }
            var next: [Edge] = [], k = 0
            next.reserveCapacity(e.count + cuts.count)
            var isNew: [Bool] = []
            isNew.reserveCapacity(e.count + cuts.count)
            for i in e.indices {
                guard k < cuts.count, cuts[k].0 == i else { next.append(e[i]); isNew.append(false); continue }
                let p = e[i], dx = Double(p.b.x - p.a.x), dy = Double(p.b.y - p.a.y)
                var on: [Pt] = []
                while k < cuts.count, cuts[k].0 == i { on.append(cuts[k].1); k += 1 }
                func along(_ q: Pt) -> Double { Double(q.x - p.a.x) * dx + Double(q.y - p.a.y) * dy }
                on.sort { let u = along($0), v = along($1); return u != v ? u < v : $0 < $1 }
                var last = p.a
                for q in on + [p.b] where q != last {
                    next.append(last < q ? Edge(a: last, b: q, w: p.w) : Edge(a: q, b: last, w: .zero &- p.w))
                    isNew.append(true)
                    last = q
                }
            }
            if next.count > most { throw .tooMuch }
            // Same edges together, and remember what is new
            var order = Array(next.indices)
            order.sort { let a = next[$0], b = next[$1]; return a.a != b.a ? a.a < b.a : a.b < b.b }
            e.removeAll(keepingCapacity: true); fresh.removeAll(keepingCapacity: true)
            for i in order {
                if let l = e.last, l.a == next[i].a, l.b == next[i].b { e[e.count - 1].w = l.w &+ next[i].w; fresh[fresh.count - 1] = fresh[fresh.count - 1] || isNew[i] } else {
                    if let l = e.last, l.w == .zero { e.removeLast(); fresh.removeLast() }
                    e.append(next[i]); fresh.append(isNew[i])
                }
            }
            if let l = e.last, l.w == .zero { e.removeLast(); fresh.removeLast() }
        }
        throw .notSettled
    }

    // MARK: Fields

    /// Half edges: 2i runs from a to b, 2i+1 back. The field of a half edge is the one to its left.
    private static func trace(_ e: [Edge], _ inside: (Count) -> Bool) -> [Piece] {
        guard !e.isEmpty else { return [] }
        let n = e.count * 2
        func from(_ h: Int) -> Pt { h & 1 == 0 ? e[h >> 1].a : e[h >> 1].b }
        func to(_ h: Int) -> Pt { h & 1 == 0 ? e[h >> 1].b : e[h >> 1].a }
        // Round every corner, to the left, beginning at the left end of a level line
        func half(_ d: Pt) -> Int { d.y > 0 || (d.y == 0 && d.x > 0) ? 0 : 1 }
        var order = Array(0..<n)
        order.sort {
            let p = from($0), q = from($1)
            if p != q { return p < q }
            let u = to($0) - p, v = to($1) - p, hu = half(u), hv = half(v)
            if hu != hv { return hu < hv }
            return u.x * v.y - u.y * v.x > 0
        }
        var place = [Int32](repeating: 0, count: n), first = [Int32](repeating: 0, count: n), last = [Int32](repeating: 0, count: n)
        var s = 0
        while s < n {
            var t = s
            while t < n, from(order[t]) == from(order[s]) { t += 1 }
            for k in s..<t { place[order[k]] = Int32(k); first[order[k]] = Int32(s); last[order[k]] = Int32(t) }
            s = t
        }
        /// The next one to the right of h, round its first corner.
        func right(_ h: Int) -> Int { let k = Int(place[h]); return order[k == Int(first[h]) ? Int(last[h]) - 1 : k - 1] }
        func next(_ h: Int) -> Int { right(h ^ 1) }

        // Fields
        var field = [Int32](repeating: -1, count: n), fields = 0
        for h in 0..<n where field[h] < 0 { var g = h; repeat { field[g] = Int32(fields); g = next(g) } while g != h; fields += 1 }
        // Winding numbers: across an edge they change by its weight. Separate groups of edges start with what is around them
        var count = [Count?](repeating: nil, count: fields), stack: [Int] = []
        // Half edges of each field, one after another
        var rows: XBuckets?
        var seen = [Bool](repeating: false, count: e.count)
        // Edges are sorted by their left end, so the first one not seen starts at the leftmost corner of its group
        for i in e.indices where !seen[i] {
            let v = e[i].a
            // All edges at v run to the right or straight up. The field left of v is right of the lowest and left of the highest of them
            var top = 2 * i
            for k in Int(first[2 * i])..<Int(last[2 * i]) { let h = order[k], d = to(h) - v, t = to(top) - v; if t.x * d.y - t.y * d.x > 0 { top = h } }
            if rows == nil { rows = XBuckets(e.map { ($0.a, $0.b) }) }
            var w = Count.zero
            rows!.below(v) { w = w &+ e[$0].w }
            guard count[Int(field[top])] == nil else { continue }
            count[Int(field[top])] = w
            stack.append(top)
            while let h = stack.popLast() {
                let here = count[Int(field[h])]!
                var g = h
                repeat {
                    let k = g >> 1
                    if !seen[k] {
                        seen[k] = true
                        // Left of a→b is higher by w than right of it
                        let other = Int(field[g ^ 1])
                        if count[other] == nil { count[other] = g & 1 == 0 ? here &- e[k].w : here &+ e[k].w; stack.append(g ^ 1) }
                    }
                    g = next(g)
                } while g != h
            }
        }
        let isIn = count.map { $0.map(inside) ?? false }
        func border(_ h: Int) -> Bool { isIn[Int(field[h])] && !isIn[Int(field[h ^ 1])] }

        // Loops with the inside to the left
        var used = [Bool](repeating: false, count: n), loops: [[Pt]] = [], owner = [Int32](repeating: -1, count: e.count)
        for h in 0..<n where border(h) && !used[h] {
            // A loop that comes back to one of its corners is cut there: no loop touches itself
            var l: [(Pt, Int)] = [], at: [Pt: Int] = [:], g = h
            func close(_ part: ArraySlice<(Pt, Int)>) { for x in part { owner[x.1 >> 1] = Int32(loops.count) }; loops.append(part.map(\.0)) }
            repeat {
                used[g] = true
                let p = from(g)
                if let k = at[p] {
                    close(l[k...])
                    for x in l[k...] { at[x.0] = nil }
                    l.removeSubrange(k...)
                }
                at[p] = l.count
                l.append((p, g))
                g = next(g)
                while !border(g) { g = right(g) }
            } while g != h
            close(l[...])
        }
        return assemble(e, loops, owner)
    }
    private static func assemble(_ e: [Edge], _ loops: [[Pt]], _ owner: [Int32]) -> [Piece] {
        let area = loops.map { l -> Double in var s = 0.0; let o = l[0]; for i in l.indices { let a = l[i], b = l[(i + 1) % l.count]; s += Double(a.x - o.x) * Double(b.y - o.y) - Double(b.x - o.x) * Double(a.y - o.y) }; return s }
        var pieces: [Piece] = [], piece = [Int](repeating: -1, count: loops.count)
        for i in loops.indices where area[i] > 0 { piece[i] = pieces.count; pieces.append(Piece(outer: loops[i], holes: [])) }
        let holes = loops.indices.filter { area[$0] <= 0 }.map { ($0, loops[$0].min()!) }.sorted { $0.1 < $1.1 }
        if !holes.isEmpty {
            let keep = e.indices.filter { owner[$0] >= 0 }, rows = XBuckets(keep.map { (e[$0].a, e[$0].b) })
            for (i, v) in holes {
                // What is straight below the leftmost corner is the outside of the piece, or another hole of it
                guard let below = rows.highest(under: v) else { continue }
                let o = Int(owner[keep[below]])
                piece[i] = piece[o]
                if piece[i] >= 0 { pieces[piece[i]].holes.append(loops[i]) }
            }
        }
        return pieces.compactMap { p in
            let o = Geo.tidy(p.outer)
            return o.count > 2 ? Piece(outer: o, holes: p.holes.map(Geo.tidy).filter { $0.count > 2 }) : nil
        }
    }

    /// Edges by columns, to look straight down from a point.
    private struct XBuckets {
        let e: [(Pt, Pt)]
        var x0 = 0, size = 1, start: [Int32] = [], items: [Int32] = []
        init(_ e: [(Pt, Pt)]) {
            self.e = e
            guard let f = e.first else { return }
            var lo = f.0.x, hi = f.1.x, sum = 0.0
            for s in e { lo = min(lo, s.0.x); hi = max(hi, s.1.x); sum += Double(s.1.x - s.0.x) }
            x0 = lo
            size = max(1, Int(sum / Double(e.count)), (hi - lo) / max(1, e.count * 2))
            let n = (hi - lo) / size + 1
            start = [Int32](repeating: 0, count: n + 1)
            for s in e where s.0.x < s.1.x { for c in (s.0.x - lo) / size...(s.1.x - lo) / size { start[c + 1] += 1 } }
            for i in 1...n { start[i] += start[i - 1] }
            var at = start
            items = [Int32](repeating: 0, count: Int(start[n]))
            for (i, s) in e.enumerated() where s.0.x < s.1.x { for c in (s.0.x - lo) / size...(s.1.x - lo) / size { items[Int(at[c])] = Int32(i); at[c] += 1 } }
        }
        /// Edges below the point, a hair to the right of it.
        func below(_ v: Pt, _ visit: (Int) -> Void) {
            let c = (v.x - x0) / size
            guard v.x >= x0, c + 1 < start.count else { return }
            for k in Int(start[c])..<Int(start[c + 1]) { let i = Int(items[k]), (a, b) = e[i]; if a.x <= v.x, v.x < b.x, cross(a, b, v) > 0 { visit(i) } }
        }
        func highest(under v: Pt) -> Int? {
            var best: Int?
            below(v) { i in
                guard let j = best else { best = i; return }
                let (a, b) = e[i], (c, d) = e[j]
                func y(_ a: Pt, _ b: Pt) -> Double { Double(b.y - a.y) * Double(v.x - a.x) / Double(b.x - a.x) + Double(a.y - v.y) }
                let p = y(a, b), q = y(c, d)
                if a == c ? cross(a, d, b) > 0 : p > q { best = i }
            }
            return best
        }
    }
}
