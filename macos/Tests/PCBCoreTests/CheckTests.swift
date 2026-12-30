import Foundation
@testable import PCBCore
import Testing

func run(_ b: Board) throws -> (copper: Copper, fill: Fill, joins: Joins, check: Check) { try #require(Check.run(b)) }

@Suite struct CheckTests {
    @Test(arguments: ["blinker", "sensor", "single"]) func samplesHaveNoFaults(_ n: String) throws {
        let b = Self.sample(n), r = try run(b)
        for f in r.check.findings where f.isFault { print("FAULT", f.text) }
        #expect(r.check.faults == 0)
        #expect(r.check.findings.contains { $0.kind == .compare })
    }
    static func sample(_ n: String) -> Board { n == "blinker" ? Samples.blinker : n == "sensor" ? Samples.sensor : Samples.single }

    /// Random copper; every pair is looked at with the slow distance.
    @Test(arguments: 0..<24) func pairsAgreeWithTheSlowOnes(_ seed: Int) throws {
        var d = Dice(UInt64(seed + 500)), b = Board()
        b.layers = [1, 2, 4][seed % 3]
        b.outline = Box(-12 * mm, -12 * mm, 12 * mm, 12 * mm).corners
        var wide = NetClass("Wide"); wide.clearance = 400_000; b.classes.append(wide)
        let nets = (0..<5).map { b.addNet("N\($0)", group: $0 == 1 ? "Wide" : NetClass.standard) }
        for k in 0..<7 {
            var p = Part(id: b.newID(), name: "P\(k)", at: d.pt(8 * mm))
            p.angle = d.int(0...3599); p.isBack = d.int(0...1) == 1
            b.parts.append(p)
            let f = Library.byID[["soic-8", "chip-0805", "sot-23", "pins-2x3", "to-220-3"][d.int(0...4)]]!
            b.setFootprint(p.id, f)
            for q in f.pads where d.int(0...2) > 0 { b.setNet(Net.Pin(p.id, q.number), nets[d.int(0...4)]) }
        }
        for _ in 0..<25 { let a = d.pt(9 * mm); b.tracks.append(Track(id: b.newID(), net: nets[d.int(0...4)], layer: b.copper[d.int(0...b.copper.count - 1)], a, a + d.pt(3 * mm), width: d.int(50...500) * 2000)) }
        if b.layers > 1 { for _ in 0..<8 { b.vias.append(Via(id: b.newID(), net: nets[d.int(0...4)], at: d.pt(9 * mm), size: 800_000, hole: 400_000)) } }
        let r = try run(b), items = r.copper.items
        var said: [Set<Ref>: Check.Kind] = [:]
        for f in r.check.findings where f.kind == .short || f.kind == .distance { #expect(f.isFault); said[Set(f.refs)] = f.kind }
        var pairs = 0
        for i in items.indices {
            for k in items.indices where k > i && items[i].net != items[k].net && items[i].layers & items[k].layers != 0 {
                let a = items[i], o = items[k]
                guard a.blob.box.grown(mm).touches(o.blob.box) else { continue }
                pairs += 1
                let inside = (a.blob.core.count > 2 && o.blob.core.contains { Geo.holds(a.blob.core, $0) }) || (o.blob.core.count > 2 && a.blob.core.contains { Geo.holds(o.blob.core, $0) })
                let gap = (inside ? 0 : slowDistance(a.blob.core, o.blob.core, 60)) - Double(a.blob.r + o.blob.r)
                let need = [a.net, o.net].contains(nets[1]) ? 400_000.0 : 200_000, k = said[[a.ref, o.ref]]
                // The slow way finds at most a little too much
                let blur = 6000.0
                if gap < -blur { #expect(k == .short, "\(seed) \(a.ref) \(o.ref) \(gap)") }
                if gap > blur, gap < need - blur { #expect(k == .distance, "\(seed) \(a.ref) \(o.ref) \(gap)") }
                if gap > need + 90_000 { #expect(k == nil, "\(seed) \(a.ref) \(o.ref) \(gap)") }
            }
        }
        #expect(pairs > 20)
    }

    /// Areas looked at place by place, with distances from the board itself.
    @Test(arguments: ["blinker", "sensor"], 0..<4) func areasKeepTheirDistance(_ n: String, _ which: Int) throws {
        let b = Self.sample(n)
        guard which < b.zones.count else { return }
        let c = Copper(b), f = try #require(Fill(b, c)), z = b.zones[which], g = f.zones[which], rim = Check.Rim(b)
        #expect(!g.pieces.isEmpty)
        let all = c.items.filter { $0.layers & z.layer.bit != 0 }, others = all.filter { $0.net != z.net }, own = all.filter { $0.net == z.net }
        func slow(_ p: Pt, _ o: [Pt]) -> Double { o.count > 2 && Geo.holds(o, p) ? 0 : (0..<(o.count > 2 ? o.count : 1)).map { Geo.distance(p, o[$0], o[($0 + 1) % o.count]) }.min()! }
        /// How far the place is from the nearest thing, minus the distance it needs.
        func room(_ p: Pt) -> Double {
            var m = Double.infinity
            for o in others where o.blob.box.grown(2 * mm).holds(p) { m = min(m, slow(p, o.blob.core) - Double(o.blob.r + max(c.distance(z.net, o.net), z.clearance))) }
            for d in c.drills where !d.isPlated && d.blob.box.grown(2 * mm).holds(p) { m = min(m, slow(p, d.blob.core) - Double(d.blob.r + max(b.rules.bare, z.clearance))) }
            for q in [b.outline] + b.cutouts.map(\.points) { for i in q.indices { m = min(m, Geo.distance(p, q[i], q[(i + 1) % q.count]) - Double(b.rules.edge)) } }
            for k in b.keepouts where k.layer == nil || k.layer == z.layer { m = min(m, slow(p, k.points)) }
            return rim.isOn(p) ? m : -1
        }
        func hasCopper(_ p: Pt) -> Bool { g.pieces.contains { a in
            let w = windingByAngle(a.outer, (Double(p.x), Double(p.y))) + a.holes.reduce(0) { Box($1)!.holds(p) ? $0 + windingByAngle($1, (Double(p.x), Double(p.y))) : $0 }
            return w > 0 || a.ends.contains { Geo.distance(p, $0.0, $0.1) <= Double(a.r) }
        } }
        var d = Dice(UInt64(which + 77)), box = Box(b.outline)!, full = 0, empty = 0
        box = box.grown(mm)
        for _ in 0..<1500 {
            let p = Pt(d.int(box.x0...box.x1), d.int(box.y0...box.y1)), r = room(p), has = hasCopper(p)
            if has { full += 1; #expect(r >= -3, "\(p) \(r)") } else {
                empty += 1
                // Enough room for the whole width, and no spoke ring: only a piece without connection may be empty here
                let ring = own.contains { slow(p, $0.blob.core) < Double($0.blob.r + z.spokeGap + z.least) }
                if r > Double(z.least / 2) + 6000, !ring {
                    // It must be cut off: walking in steps from here meets no copper of the net
                    var seen: Set<Pt> = [p], next = [p], hits = false
                    while let q = next.popLast(), !hits, seen.count < 3000 {
                        for s in [Pt(150_000, 0), Pt(-150_000, 0), Pt(0, 150_000), Pt(0, -150_000)] { let t = q + s; if !seen.contains(t), room(t) > Double(z.least / 2) + 6000 { seen.insert(t); next.append(t); if own.contains(where: { slow(t, $0.blob.core) < Double($0.blob.r) }) { hits = true } } }
                    }
                    #expect(!hits, "\(n) \(z.layer.word) \(p)")
                }
            }
        }
        #expect(full > 300 && empty > 100)
    }

    /// One fault at a time, and the check names it.
    @Test func everyRuleFindsItsFault() throws {
        let good = Samples.blinker
        func kinds(_ change: (inout Board) -> Void) throws -> Set<Check.Kind> { var b = good; change(&b); return Set(try run(b).check.findings.filter(\.isFault).map(\.kind)) }
        func id(_ n: String) -> Int { good.nets.first { $0.name == n }!.id }
        func part(_ n: String) -> Int { good.parts.firstIndex { $0.name == n }! }
        #expect(try kinds { _ in }.isEmpty)
        #expect(try kinds { b in b.tracks.removeAll { $0.net == id("LED") } } == [.open])
        #expect(try kinds { b in b.tracks.append(Track(id: 9000, net: id("LED"), layer: .top, b.parts[part("U1")].place(b.footprints.first { $0.id == "soic-8" }!.pads[0].at), Pt(20 * mm, 17 * mm), width: 250_000)) }.contains(.short))
        #expect(try kinds { $0.tracks[0].width = 100_000 }.contains(.size))
        #expect(try kinds { $0.vias[0].hole = 200_000 } == [.size])
        #expect(try kinds { $0.vias[0].size = 500_000 }.contains(.size))
        #expect(try kinds { b in b.holes.append(Hole(id: 9000, b.holes[0].a + Pt(3_300_000, 0), size: 3_200_000)) }.contains(.holes))
        #expect(try kinds { b in b.holes.append(Hole(id: 9000, b.vias[0].at, size: mm)) }.contains(.holes))
        #expect(try kinds { b in b.outline = Box(0, 0, 38 * mm, 32 * mm).corners }.contains(.edge))
        #expect(try kinds { b in b.keepouts.append(Keepout(id: 9000, Box(b.vias[0].at, b.vias[0].at).grown(100_000).corners)) } == [.keepout])
        #expect(try kinds { $0.outline = [] }.contains(.outline))
        #expect(try kinds { $0.outline.swapAt(0, $0.outline.count / 2) }.contains(.outline))
        #expect(try kinds { b in b.cutouts.append(Cutout(id: 9000, Box(-mm, 10 * mm, 2 * mm, 12 * mm).corners)) }.contains(.outline))
        #expect(try kinds { b in b.parts[part("R1")].footprint = nil }.contains(.parts))
        #expect(try kinds { b in b.parts[part("D1")].footprint = "gone" }.contains(.parts))
        #expect(try kinds { b in b.nets[0].pins.append(Net.Pin(b.parts[part("R1")].id, "7")) } == [.parts])
        #expect(try kinds { b in b.nets[0].pins.append(Net.Pin(b.parts[part("D1")].id, "A")) }.contains(.parts))
        #expect(try kinds { b in b.parts[part("C4")].at = b.parts[part("J1")].place(Pt(2_540_000, 0)) }.contains(.parts))
        #expect(try kinds { $0.layers = 1 }.contains(.layers))
        #expect(try kinds { b in b.zones[0].points = [Pt(0, 0), Pt(20 * mm, 20 * mm), Pt(20 * mm, 0), Pt(0, 20 * mm)] }.contains(.area))
        #expect(try kinds { b in b.parts[part("R1")].name = "R2" }.contains(.parts))
        #expect(try kinds { b in b.tracks[0].net = 12345 }.contains(.other))
        #expect(try kinds { $0.rules.mask = 200_000 }.contains(.size))
        #expect(try kinds { $0.nets[0].group = "?" }.contains(.other))
    }
    @Test func pinsArePutOnTheirPads() throws {
        var b = Samples.blinker
        let d = b.parts.first { $0.name == "D1" }!, i = b.nets.firstIndex { $0.name == "LED" }!
        b.nets[i].pins = b.nets[i].pins.map { $0.part == d.id ? Net.Pin(d.id, "+") : $0 }
        #expect(try run(b).check.findings.contains { $0.isFault && $0.text == "D1: there is no pad for pin +." })
        b.parts[b.parts.firstIndex { $0.id == d.id }!].pins = ["+": "A"]
        #expect(try run(b).check.faults == 0)
    }
    @Test func aCutPlaneIsAnOpenConnection() throws {
        var b = Samples.sensor
        // Without the areas nothing holds the supply together
        b.zones.removeAll()
        #expect(try run(b).joins.open.count > 3)
    }
    @Test func theLargeBoard() throws {
        let b = Samples.large(parts: 2000, tracks: 20_000)
        let m = Fill.Memory()
        for k in 0..<2 {
            var t = Date()
            func lap(_ s: String) { print("large \(k) \(s): \(Int(Date().timeIntervalSince(t) * 1000)) ms"); t = Date() }
            let c = Copper(b); lap("copper")
            let f = try #require(Fill(b, c, memory: m)); lap("areas")
            let j = Joins(c, f); lap("joins, \(j.open.count) open")
            let r = try #require(Check(b, c, f, j)); lap("check, \(r.faults) faults")
            #expect(f.zones.allSatisfy { $0.failed == nil })
        }
    }
}
