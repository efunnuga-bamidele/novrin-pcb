import Foundation

struct Union {
    private var up: [Int32]
    init(_ n: Int) { up = (0..<Int32(n)).map { $0 } }
    mutating func root(_ i: Int) -> Int { var i = Int32(i); while up[Int(i)] != i { up[Int(i)] = up[Int(up[Int(i)])]; i = up[Int(i)] }; return Int(i) }
    mutating func join(_ a: Int, _ b: Int) { let a = root(a), b = root(b); if a != b { up[max(a, b)] = Int32(min(a, b)) } }
}

/// How much work may be done for one board. Files come from strangers, and a small one can hold very much in one place.
final class Limit {
    static let most = 100_000_000
    private var left: Int, calls = 0
    private let stop: () -> Bool
    private(set) var isStopped = false
    init(work n: Int = most, _ stop: @escaping () -> Bool) { left = n; self.stop = stop }
    var isOut: Bool { left <= 0 }
    @inline(__always) func spend(_ n: Int = 1) { left -= n }
    /// Asked before each thing: whether there is work left and nobody has pressed Stop.
    func goes() -> Bool { calls += 1; if calls % 64 == 0, stop() { isStopped = true }; return !isStopped && left > 0 }
}

/// What is connected by copper, and what is still missing.
public struct Joins: Sendable {
    public struct Open: Sendable, Hashable {
        public let net: Int
        /// Index in the items of the copper: always pads.
        public let from, to: Int
        public let a, b: Pt
    }
    /// Group of each item; areas come after the items.
    public let group: [Int]
    public let open: [Open]
    /// Groups with at least one pad.
    public let withPad: Set<Int>

    /// False when there was too much copper in one place to look at all of it.
    public let isWhole: Bool

    public init(_ c: Copper, _ f: Fill, isStopped: @Sendable () -> Bool = { false }) { self = withoutActuallyEscaping(isStopped) { Joins(c, f, Limit($0)) } }
    init(_ c: Copper, _ f: Fill, _ limit: Limit) {
        let n = c.items.count, areas = f.zones.flatMap { z in z.pieces.map { (z, $0) } }
        var u = Union(n + areas.count)
        for i in 0..<n {
            let a = c.items[i]
            guard a.net != 0, limit.goes() else { continue }
            c.grid.each(c.boxes[i]) { j in
                limit.spend()
                guard j > i else { return }
                let b = c.items[j]
                if a.net == b.net, a.layers & b.layers != 0, a.blob.joins(b.blob) { u.join(i, j) }
            }
        }
        for (k, (z, a)) in areas.enumerated() where z.net > 0 && limit.goes() {
            c.grid.each(a.box) { j in
                let b = c.items[j]
                if b.net == z.net, b.layers & z.layer.bit != 0, a.joins(b.blob) { u.join(n + k, j) }
            }
        }
        let group = (0..<n + areas.count).map { u.root($0) }
        self.group = group
        var pads: [Int: [Int]] = [:], with: Set<Int> = []
        for i in 0..<n where c.items[i].isPad { with.insert(group[i]); if c.items[i].net > 0 { pads[c.items[i].net, default: []].append(i) } }
        withPad = with
        isWhole = limit.goes()
        open = pads.keys.sorted().flatMap { Self.missing($0, pads[$0]!, c, group) }
    }
    /// The shortest lines that connect all groups of one net: grown from the first pad.
    static func missing(_ net: Int, _ pads: [Int], _ c: Copper, _ group: [Int]) -> [Open] {
        let g = pads.map { group[$0] }
        guard let first = g.first, g.contains(where: { $0 != first }) else { return [] }
        let at = pads.map { c.items[$0].at }, n = pads.count
        if n > 10_000 {
            // Too many for the shortest lines: one line to each group
            var seen: Set<Int> = [first], out: [Open] = []
            for i in 0..<n where seen.insert(g[i]).inserted { out.append(Open(net: net, from: pads[0], to: pads[i], a: at[0], b: at[i])) }
            return out
        }
        var near = [Double](repeating: .infinity, count: n), from = [Int](repeating: -1, count: n), isIn = [Bool](repeating: false, count: n), out: [Open] = []
        func take(_ k: Int) {
            // The whole group comes along
            for i in 0..<n where !isIn[i] && g[i] == g[k] { isIn[i] = true }
        }
        func look(_ k: Int) { for i in 0..<n where g[i] == g[k] { for j in 0..<n where !isIn[j] { let d = at[i].distance(at[j]); if d < near[j] { near[j] = d; from[j] = i } } } }
        take(0); look(0)
        while true {
            var best = -1
            for i in 0..<n where !isIn[i] && (best < 0 || near[i] < near[best]) { best = i }
            guard best >= 0 else { return out }
            let o = from[best]
            out.append(Open(net: net, from: pads[o], to: pads[best], a: at[o], b: at[best]))
            take(best); look(best)
        }
    }
}
