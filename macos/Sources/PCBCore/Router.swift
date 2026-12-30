import Foundation

/// Looks for a way for one connection. What it finds is only a proposal until the check has passed it.
public struct Router: Sendable {
    public struct Way: Sendable { public var tracks: [Track] = []; public var vias: [Via] = [] }
    let b: Board, c: Copper, rim: Check.Rim, net: Int, group: NetClass
    let isStopped: @Sendable () -> Bool

    /// One missing connection, tried from both ends. The result has the new tracks and passes the check at least as well as before, or there is none.
    public static func connect(_ open: Joins.Open, _ b: Board, _ c: Copper, _ f: Fill, _ j: Joins, faults: Int, memory: Fill.Memory? = nil, isStopped: @escaping @Sendable () -> Bool = { false }) -> Board? {
        let r = Router(b: b, c: c, rim: Check.Rim(b), net: open.net, group: b.group(of: open.net), isStopped: isStopped)
        // Parts beside the board: there is no way to them
        guard r.rim.isOn(c.items[open.from].at), r.rim.isOn(c.items[open.to].at) else { return nil }
        for step in [100_000, 50_000] {
            // Short tries from both ends first: an end that is walled in shows quickly
            var isWalled = false
            for (s, t, most) in [(open.to, open.from, 60_000), (open.from, open.to, 60_000), (open.to, open.from, 4_000_000)] where !isWalled {
                if isStopped() { return nil }
                let goal = Set(c.items.indices.filter { j.group[$0] == j.group[t] && c.items[$0].net == open.net })
                var at = c.items.count, areas: [(Layer, Area)] = []
                for z in f.zones { for a in z.pieces { if j.group[at] == j.group[t] { areas.append((z.layer, a)) }; at += 1 } }
                guard let way = r.way(from: s, to: goal, areas, step: step, most: most, &isWalled) else { continue }
                var n = b
                for var x in way.tracks { x.id = n.newID(); n.tracks.append(x) }
                for var x in way.vias { x.id = n.newID(); n.vias.append(x) }
                guard let after = Check.run(n, memory: memory, isStopped: isStopped) else { return nil }
                if after.check.faults < faults, after.joins.open.count < j.open.count { return n }
            }
        }
        return nil
    }

    private func isFree(_ x: Blob, _ layers: UInt8, hole: Blob? = nil) -> Bool { Check.obstacle(x, net: net, layers: layers, hole: hole, b, c, rim) == nil }

    func way(from start: Int, to goal: Set<Int>, _ areas: [(Layer, Area)], step: Int, most: Int, _ isWalled: inout Bool) -> Way? {
        guard let all = b.box, b.outline.count > 2 else { return nil }
        let s = c.items[start].at, half = group.width / 2, layers = b.copper
        guard all.holds(s) else { return nil }
        let x0 = -(s.x - all.x0) / step, y0 = -(s.y - all.y0) / step, nx = (all.x1 - s.x) / step - x0 + 1, ny = (all.y1 - s.y) / step - y0 + 1
        guard nx > 1, ny > 1, nx * ny * layers.count <= 6_000_000, nx * ny > 0 else { return nil }
        let plane = nx * ny
        func pt(_ i: Int) -> Pt { let k = i % plane; return Pt(s.x + (k % nx + x0) * step, s.y + (k / nx + y0) * step) }
        // 1 blocked, 2 narrow, 3 free
        var state = [UInt8](repeating: 0, count: plane * layers.count), viaState = [UInt8](repeating: 0, count: layers.count > 1 ? plane : 0)
        func look(_ i: Int) -> UInt8 {
            if state[i] == 0 { let p = pt(i), l = layers[i / plane].bit; state[i] = !isFree(Blob([p], half), l) ? 1 : isFree(Blob([p], half + step / 8), l) ? 3 : 2 }
            return state[i]
        }
        func canVia(_ k: Int) -> Bool {
            if viaState[k] == 0 {
                let p = pt(k), v = Blob([p], group.via / 2)
                var ok = isFree(v, b.copperBits, hole: Blob([p], group.viaHole / 2))
                // Solder would run away through a hole in a pad
                if ok { c.grid.each(v.box) { i in if ok, c.items[i].isPad, c.items[i].net == net, v.gap(c.items[i].blob) < 0 { ok = false } } }
                viaState[k] = ok ? 2 : 1
            }
            return viaState[k] == 2
        }
        let goals = goal.map { c.items[$0] }, goalGrid = Grid(goals.map(\.blob.box))
        guard var target = goals.first?.blob.box else { return nil }
        for g in goals { target = target.union(g.blob.box) }
        for a in areas { target = target.union(a.1.box) }
        /// Index of what is there; -1 is an area.
        func isGoal(_ i: Int) -> Int? { let p = pt(i), l = layers[i / plane].bit; var hit: Int?; goalGrid.each(Box(p, p)) { k in if hit == nil, goals[k].layers & l != 0, goals[k].blob.holds(p) { hit = k } }; return hit ?? (areas.contains { $0.0 == layers[i / plane] && $0.1.coreHolds(p) } ? -1 : nil) }
        func guess(_ i: Int) -> Int32 { let p = pt(i), dx = max(target.x0 - p.x, p.x - target.x1, 0) / step, dy = max(target.y0 - p.y, p.y - target.y1, 0) / step; return Int32(10 * max(dx, dy) + 4 * min(dx, dy)) }
        var cost = [Int32](repeating: .max, count: state.count), from = [Int32](repeating: -1, count: state.count), done = [Bool](repeating: false, count: state.count), heap = Heap()
        let home = -y0 * nx - x0, moves = [(1, 0), (1, 1), (0, 1), (-1, 1), (-1, 0), (-1, -1), (0, -1), (1, -1)]
        for (k, l) in layers.enumerated() where c.items[start].layers & l.bit != 0 { let i = k * plane + home; cost[i] = 0; heap.push(guess(i), Int32(i)) }
        let viaCost = Int32(max(60, 6 * mm / step))
        var work = 0, end: (Int, Int)?
        while let top = heap.pop() {
            let i = Int(top)
            if done[i] { continue }
            done[i] = true
            work += 1
            if work & 1023 == 0, isStopped() || work > most { return nil }
            if let g = isGoal(i) { end = (i, g); break }
            let k = i % plane, kx = k % nx, ky = k / nx, here = pt(i), l = layers[i / plane], back = Int(from[i])
            let came = back >= 0 && back / plane == i / plane ? (kx - back % plane % nx, ky - back % plane / nx) : (0, 0)
            for (m, d) in moves.enumerated() {
                let x = kx + d.0, y = ky + d.1
                guard x >= 0, y >= 0, x < nx, y < ny else { continue }
                let n = i + d.0 + d.1 * nx
                guard !done[n], look(n) != 1 else { continue }
                var price = cost[i] + (m & 1 == 0 ? 10 : 14)
                if came != (0, 0), came != d { price += came.0 * d.0 + came.1 * d.1 > 0 ? 3 : 25 }
                guard price < cost[n] else { continue }
                if look(n) == 2 || state[i] != 3, !isFree(Blob([here, pt(n)], half), l.bit) { continue }
                cost[n] = price; from[n] = Int32(i)
                heap.push(price + guess(n), Int32(n))
            }
            if layers.count > 1, cost[i] + viaCost < .max, (0..<layers.count).contains(where: { !done[$0 * plane + k] }), canVia(k) {
                for q in 0..<layers.count { let n = q * plane + k; if !done[n], look(n) != 1, cost[i] + viaCost < cost[n] { cost[n] = cost[i] + viaCost; from[n] = Int32(i); heap.push(cost[n] + guess(n), Int32(n)) } }
            }
        }
        guard let (last, hit) = end else { isWalled = true; return nil }
        var path = [last]
        while from[path.last!] >= 0 { path.append(Int(from[path.last!])) }
        path.reverse()
        var way = Way(), a = path[0]
        func add(_ p: Pt, _ q: Pt, _ l: Layer) { if p != q { way.tracks.append(Track(id: 0, net: net, layer: l, p, q, width: group.width)) } }
        for (n, i) in path.enumerated().dropFirst() {
            let p = path[n - 1]
            if p / plane != i / plane { add(pt(a), pt(p), layers[p / plane]); way.vias.append(Via(id: 0, net: net, at: pt(i), size: group.via, hole: group.viaHole)); a = i } else if n + 1 == path.count || i - p != path[n + 1] - i { add(pt(a), pt(i), layers[i / plane]); a = i }
        }
        // To the middle of what it has reached; that lies in its copper
        if hit >= 0 { let p = pt(last); add(p, goals[hit].isTrack ? nearest(p, goals[hit].blob.core) : goals[hit].at, layers[last / plane]) }
        guard way.tracks.allSatisfy({ isFree($0.blob, $0.layer.bit) }), way.vias.allSatisfy({ isFree(Blob([$0.at], $0.size / 2), b.copperBits, hole: Blob([$0.at], $0.hole / 2)) }) else { return nil }
        return way
    }
    private func nearest(_ p: Pt, _ c: [Pt]) -> Pt {
        guard c.count == 2 else { return c[0] }
        let dx = Double(c[1].x - c[0].x), dy = Double(c[1].y - c[0].y), t = min(1, max(0, (Double(p.x - c[0].x) * dx + Double(p.y - c[0].y) * dy) / (dx * dx + dy * dy)))
        return Pt(c[0].x + Int((dx * t).rounded()), c[0].y + Int((dy * t).rounded()))
    }

    private struct Heap {
        var a: [(Int32, Int32)] = []
        mutating func push(_ p: Int32, _ i: Int32) {
            a.append((p, i))
            var k = a.count - 1
            while k > 0, a[(k - 1) / 2].0 > a[k].0 { a.swapAt(k, (k - 1) / 2); k = (k - 1) / 2 }
        }
        mutating func pop() -> Int32? {
            guard let f = a.first else { return nil }
            let l = a.removeLast()
            if !a.isEmpty {
                a[0] = l
                var k = 0
                while true {
                    var m = k
                    for c in [2 * k + 1, 2 * k + 2] where c < a.count && a[c].0 < a[m].0 { m = c }
                    if m == k { break }
                    a.swapAt(k, m); k = m
                }
            }
            return f.1
        }
    }
}
