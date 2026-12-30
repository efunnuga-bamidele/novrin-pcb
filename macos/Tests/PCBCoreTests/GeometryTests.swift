import Foundation
@testable import PCBCore
import Testing

/// The same numbers in every run.
struct Dice: RandomNumberGenerator {
    var s: UInt64
    init(_ seed: UInt64) { s = seed &* 0x9E37_79B9_7F4A_7C15 | 1 }
    mutating func next() -> UInt64 { s ^= s << 13; s ^= s >> 7; s ^= s << 17; return s &* 0x2545_F491_4F6C_DD1D }
    mutating func int(_ r: ClosedRange<Int>) -> Int { Int.random(in: r, using: &self) }
    mutating func pt(_ m: Int) -> Pt { Pt(int(-m...m), int(-m...m)) }
}
/// Winding by adding up angles: slow, and nothing like the code under test.
func windingByAngle(_ p: [Pt], _ q: (Double, Double)) -> Int {
    var s = 0.0
    for i in p.indices {
        let a = p[i], b = p[(i + 1) % p.count], ax = Double(a.x) - q.0, ay = Double(a.y) - q.1, bx = Double(b.x) - q.0, by = Double(b.y) - q.1
        s += atan2(ax * by - ay * bx, ax * bx + ay * by)
    }
    return Int((s / (2 * .pi)).rounded())
}
/// Distance by walking along both cores in small steps.
func slowDistance(_ a: [Pt], _ b: [Pt], _ n: Int = 400) -> Double {
    func walk(_ c: [Pt]) -> [(Double, Double)] {
        if c.count == 1 { return [(Double(c[0].x), Double(c[0].y))] }
        return (0..<(c.count > 2 ? c.count : 1)).flatMap { i in let p = c[i], q = c[(i + 1) % c.count]; return (0...n).map { let t = Double($0) / Double(n); return (Double(p.x) + Double(q.x - p.x) * t, Double(p.y) + Double(q.y - p.y) * t) } }
    }
    let v = walk(b)
    return walk(a).map { p in v.map { hypot($0.0 - p.0, $0.1 - p.1) }.min()! }.min()!
}

@Suite struct GeometryTests {
    @Test func lengthsAreExact() {
        #expect(Lengths.read("0.25") == .value(250_000))
        #expect(Lengths.read("1,27 mm") == .value(1_270_000))
        #expect(Lengths.read("10 mil") == .value(254_000))
        #expect(Lengths.read("0.1in") == .value(2_540_000))
        #expect(Lengths.read("-0.000001") == .value(-1))
        #expect(Lengths.read(".5") == .value(500_000))
        #expect(Lengths.read("") == .empty)
        for bad in ["a", "1.2.3", "--1", ".", "1e3", "501", "99999999999"] { if case .bad = Lengths.read(bad) {} else { Issue.record("\(bad)") } }
        var d = Dice(1)
        for _ in 0..<2000 { let v = d.int(-500 * mm...500 * mm); #expect(Lengths.read(Lengths.text(v)) == .value(v)) }
    }
    @Test func distancesAgreeWithTheSlowOnes() {
        var d = Dice(2)
        for _ in 0..<400 {
            func core() -> [Pt] {
                switch d.int(0...2) {
                case 0: return [d.pt(3 * mm)]
                case 1: return [d.pt(3 * mm), d.pt(3 * mm)]
                default: let c = d.pt(3 * mm), w = d.int(1...mm), h = d.int(1...mm), a = d.int(0...3599); return [Pt(-w, -h), Pt(w, -h), Pt(w, h), Pt(-w, h)].map { Geo.turn($0, a) + c }
                }
            }
            let a = core(), b = core(), fast = Blob.cores(a, b)
            #expect(abs(fast - Blob.cores(b, a)) < 1e-3)
            let slow = slowDistance(a, b)
            if fast > 0 { #expect(slow >= fast - 1e-3 && slow - fast < 30_000) } else {
                // They meet, or one is inside the other
                let inside = (a.count > 2 && b.allSatisfy { Geo.holds(a, $0) }) || (b.count > 2 && a.allSatisfy { Geo.holds(b, $0) })
                #expect(slow < 30_000 || inside)
            }
        }
    }
    @Test func turns() {
        #expect(Geo.turn(Pt(3, 1), 900) == Pt(-1, 3))
        #expect(Geo.turn(Pt(3, 1), -900) == Pt(1, -3))
        #expect(Geo.turn(Pt(1_000_000, 0), 450) == Pt(707_107, 707_107))
    }
    @Test func aroundIsNeverTooNear() {
        var d = Dice(3)
        for _ in 0..<200 {
            let b = Blob([d.pt(mm), d.pt(mm)], d.int(50_000...600_000)), g = d.int(0...400_000), p = b.around(g)
            #expect(Geo.area2(p) > 0)
            for i in p.indices {
                let far = Blob.cores([p[i], p[(i + 1) % p.count]], b.core) - Double(b.r + g)
                #expect(far >= 0 && far < 5100, "\(far)")
            }
        }
    }
    @Test func crossingOutlinesAreFound() {
        let q = Box(0, 0, 10, 10).corners
        #expect(Geo.selfCrossing(q) == nil)
        #expect(Geo.selfCrossing([Pt(0, 0), Pt(10, 10), Pt(10, 0), Pt(0, 10)]) != nil)
        #expect(Geo.selfCrossing([Pt(0, 0), Pt(10, 0), Pt(4, 0), Pt(4, 9)]) != nil)
        #expect(Geo.selfCrossing([Pt(0, 0), Pt(10, 0), Pt(10, 5), Pt(5, 0), Pt(0, 5)]) != nil)
        #expect(Geo.selfCrossing(Geo.rounded(Box(0, 0, 50 * mm, 30 * mm), 3 * mm)) == nil)
    }
}

@Suite struct RegionTests {
    /// Random polygons, also crossing themselves, against winding numbers at random places.
    @Test(arguments: 0..<60) func agreesWithWinding(_ seed: Int) throws {
        var d = Dice(UInt64(seed + 10))
        // Small whole numbers make many corners on edges and edges on each other
        let m = [6, 12, 40, 3 * mm][seed % 4]
        var all: [([Pt], Int)] = [], r = Region()
        for _ in 0..<d.int(1...14) {
            let k = d.int(0...3)
            var p: [Pt]
            if d.int(0...1) == 0 { p = (0..<d.int(3...7)).map { _ in d.pt(m) } } else { let c = d.pt(m), w = d.int(1...m); p = Box(c.x, c.y, c.x + w, c.y + d.int(1...m)).corners }
            guard Geo.area2(p) != 0 else { continue }
            if Geo.area2(p) < 0 { p.reverse() }
            all.append((p, k)); r.add(p, kind: k)
        }
        func inside(_ c: Region.Count) -> Bool { c[0] > 0 && c[1] == 0 || c[2] > 0 && c[3] <= 1 }
        let pieces = try r.pieces(where: inside)
        for p in pieces {
            #expect(Geo.area2(p.outer) > 0)
            for l in [p.outer] + p.holes { #expect(Geo.selfCrossing(l) == nil, "seed \(seed) touches itself") }
            for h in p.holes { #expect(Geo.area2(h) < 0) }
        }
        var checked = 0
        for _ in 0..<600 {
            let q = (Double.random(in: -Double(m) * 1.2...Double(m) * 2, using: &d), Double.random(in: -Double(m) * 1.2...Double(m) * 2, using: &d))
            // Crossings are rounded, so places close to an edge say nothing
            let near = all.map(\.0).flatMap { p in p.indices.map { i -> Double in let a = p[i], b = p[(i + 1) % p.count], dx = Double(b.x - a.x), dy = Double(b.y - a.y), l = dx * dx + dy * dy, t = l == 0 ? 0 : min(1, max(0, ((q.0 - Double(a.x)) * dx + (q.1 - Double(a.y)) * dy) / l)); return hypot(q.0 - Double(a.x) - dx * t, q.1 - Double(a.y) - dy * t) } }.min() ?? 9
            guard near > 1.5 else { continue }
            checked += 1
            var c = Region.Count.zero
            for (p, k) in all { c[k] += Int32(windingByAngle(p, q)) }
            let got = pieces.reduce(0) { n, p in n + windingByAngle(p.outer, q) + p.holes.reduce(0) { $0 + windingByAngle($1, q) } }
            #expect(got == (inside(c) ? 1 : 0), "seed \(seed) at \(q)")
            // Every hole lies in its own piece
            #expect(pieces.allSatisfy { p in let n = windingByAngle(p.outer, q) + p.holes.reduce(0) { $0 + windingByAngle($1, q) }; return n == 0 || n == 1 })
        }
        if m > 30 { #expect(checked > 100) }
    }
    @Test func aPlaneWithManyHoles() throws {
        var r = Region()
        r.add(Box(0, 0, 100 * mm, 100 * mm).corners, kind: 0)
        for x in 0..<100 { for y in 0..<100 { r.add(Blob([Pt(x * mm + mm / 2, y * mm + mm / 2)], 200_000).around(100_000), kind: 1) } }
        let t = Date(), p = try r.pieces { $0[0] > 0 && $0[1] == 0 }
        #expect(p.count == 1 && p[0].holes.count == 10_000)
        print("plane with 10,000 holes: \(Date().timeIntervalSince(t)) s, \(r.size) edges")
        let a = Area(outer: p[0].outer, holes: p[0].holes, r: 100_000)
        #expect(a.coreHolds(Pt(mm, mm)) && !a.coreHolds(Pt(mm / 2, mm / 2)))
        #expect(abs(a.distance([Pt(mm / 2, mm / 2)], within: mm) - 300_000) < 5100)
    }
}
