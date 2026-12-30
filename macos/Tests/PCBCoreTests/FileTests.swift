import Foundation
@testable import PCBCore
import Testing

@Suite struct FileTests {
    static func full() -> Board {
        var b = Samples.sensor
        b.parts[0].pins = ["x": "1"]; b.parts[1].isLocked = true; b.parts[2].isOff = true; b.parts[3].value = "4 µF \"x\" \\ é"; b.parts[4].order = "A,1"; b.parts[4].showsName = false; b.parts[5].isNameUpright = true
        b.footprints[0].isCompared = true; b.opensVias = true
        var c = NetClass("Mains"); c.clearance = 6 * mm; b.classes.append(c); b.nets[0].group = "Mains"
        var n = Note(id: b.newID(), "Hällo", at: Pt(1, -2)); n.isBack = true; n.angle = 455; b.notes.append(n)
        var l = Rule(id: b.newID(), Pt(0, 0), Pt(5, 5)); l.isBack = true; b.lines.append(l)
        b.keepouts.append(Keepout(id: b.newID(), Box(0, 0, 5, 5).corners, layer: .inner2))
        b.zones[0].hasSpokes = false
        return b
    }
    @Test func everythingComesBack() throws {
        for b in [Board(), Self.full(), Samples.blinker, Samples.single] {
            #expect(b.problem() == nil)
            let d = FileFormat.write(b), r = try FileFormat.read(d)
            #expect(r == b && FileFormat.write(r) == d)
        }
    }
    @Test func damagedFilesAreRefused() throws {
        let d = FileFormat.write(Self.full()), s = String(decoding: d, as: UTF8.self)
        func kind(_ t: String) -> Trouble.Kind? { do { _ = try FileFormat.read(Data(t.utf8)); return nil } catch { return error.kind } }
        #expect(kind("") == .damaged && kind("[]") == .notOurs && kind(String(s.dropLast(4))) == .damaged)
        #expect(kind(s.replacingOccurrences(of: "\"version\":1", with: "\"version\":2")) == .newer)
        #expect(kind(s.replacingOccurrences(of: "novrin-pcb", with: "novrin-cad")) == .notOurs)
        for (a, b) in [("\"layers\":4", "\"layers\":3"), ("\"layers\":4", "\"layers\":4,\"new\":1"), ("\"layer\":\"top\"", "\"layer\":\"up\""), ("\"width\":200000", "\"width\":200001"), ("\"width\":200000", "\"width\":2.5"), ("\"width\":200000", "\"width\":\"2\""), ("\"class\":\"Mains\"", "\"class\":\"Main\""), ("\"footprint\":\"sot-23\"", "\"footprint\":\"sot-24\""), ("\"kind\":\"smd\"", "\"kind\":\"flat\""), ("\"back\":true", "\"back\":1"), ("\"nextID\":", "\"nextID\":-"), ("\"angle\":3000", "\"angle\":3600"), ("\"Hällo\"", "\"H\\u202ello\"")] {
            #expect(s.contains(a), "\(a)")
            let r = s.range(of: a)!
            #expect(kind(s.replacingCharacters(in: r, with: b)) == .damaged, "\(b)")
        }
        // Any byte lost: an error or the same kind of board, never a crash
        var dice = Dice(5)
        for _ in 0..<300 { var x = d; let i = dice.int(0...x.count - 1); if dice.int(0...1) == 0 { x.remove(at: i) } else { x[i] = UInt8(dice.int(32...126)) }; if let b = try? FileFormat.read(x) { #expect(b.problem() == nil) } }
    }
    @Test func savingIsSafe() throws {
        let dir = FileManager.default.temporaryDirectory.appending(path: "novrin-pcb-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let u = dir.appending(path: "a.npcb"), b = Samples.blinker
        let s = try Store.save(b, to: u, over: .anything)
        #expect(try Store.load(u).0 == b)
        var c = b; c.title = "Two"
        let s2 = try Store.save(c, to: u, over: .known(s))
        // Something else has written
        let other = Data("other".utf8)
        try other.write(to: u)
        do { _ = try Store.save(b, to: u, over: .known(s2)); Issue.record("written over") } catch { #expect(error.kind == .changedOutside) }
        #expect(try Data(contentsOf: u) == other)
        try FileManager.default.removeItem(at: u)
        do { _ = try Store.save(b, to: u, over: .known(s2)); Issue.record("made again") } catch { #expect(error.kind == .gone) }
        // What could not be read again is never written
        var bad = b; bad.tracks[0].width = 3
        do { _ = try Store.save(bad, to: u, over: .anything); Issue.record("written") } catch { #expect(!FileManager.default.fileExists(atPath: u.path)) }
        #expect(try FileManager.default.contentsOfDirectory(atPath: dir.path).isEmpty)
        let r = try #require(Recovery(dir.appending(path: "copies"))), slot = Recovery.newSlot()
        #expect(Recovery(dir.appending(path: "copies")) == nil)
        try r.keep(c, path: "/x/a.npcb", slot: slot)
        #expect(r.left().kept.map(\.board) == [c] && r.left().kept[0].path == "/x/a.npcb")
        r.forget(slot)
        #expect(r.left().kept.isEmpty)
    }
    static func dxf(_ e: String, unit: String = "4") -> Data { Data("0\nSECTION\n2\nHEADER\n9\n$INSUNITS\n70\n\(unit)\n0\nENDSEC\n0\nSECTION\n2\nENTITIES\n\(e)0\nENDSEC\n0\nEOF\n".utf8) }
    @Test func outlinesFromDXF() throws {
        func line(_ a: (Double, Double), _ b: (Double, Double)) -> String { "0\nLINE\n8\n0\n10\n\(a.0)\n20\n\(a.1)\n11\n\(b.0)\n21\n\(b.1)\n" }
        // Mixed order and direction, one arc, a hole, a slot-like cut-out with bulges, and a text
        let e = line((0, 0), (30, 0)) + line((40, 30), (0, 30)) + "0\nARC\n8\n0\n10\n30\n20\n10\n40\n10\n50\n270\n51\n0\n" + line((40, 30), (40, 10)) + line((0, 0), (0, 30))
            + "0\nCIRCLE\n8\n0\n10\n5\n20\n5\n40\n1.6\n" + "0\nLWPOLYLINE\n8\n0\n90\n4\n70\n1\n10\n10\n20\n20\n10\n20\n20\n20\n42\n1\n10\n20\n20\n24\n10\n10\n20\n24\n42\n1\n" + "0\nTEXT\n8\n0\n1\nx\n"
        let s = try DXF.read(Self.dxf(e))
        #expect(Box(s.outline)! == Box(0, 0, 40 * mm, 30 * mm) && Geo.selfCrossing(s.outline) == nil)
        #expect(abs(Geo.area2(s.outline) / 2e12 - (1200 - 100 + 25 * .pi)) < 0.05)
        #expect(s.holes.count == 1 && s.holes[0] == (Pt(5 * mm, 5 * mm), 3_200_000))
        #expect(s.cutouts.count == 1 && abs(abs(Geo.area2(s.cutouts[0])) / 2e12 - (40 + 4 * .pi)) < 0.02 && Box(s.cutouts[0])! == Box(8 * mm, 20 * mm, 22 * mm, 24 * mm))
        #expect(s.notes == ["Left out: 1 × text."])
        func fails(_ d: Data) -> Bool { (try? DXF.read(d)) == nil }
        #expect(fails(Self.dxf(e, unit: "1")) && fails(Self.dxf("")) && fails(Data("x\n".utf8)) && fails(Self.dxf(line((0, 0), (1, 0)))) && fails(Self.dxf(e.replacingOccurrences(of: "\n30.0\n", with: "\nnan\n"))))
        // A round board
        let round = try DXF.read(Self.dxf("0\nCIRCLE\n10\n50\n20\n50\n40\n20\n"))
        let rb = Box(round.outline)!
        #expect(abs(rb.width - 40 * mm) < 5000 && abs(rb.height - 40 * mm) < 5000 && rb.middle.distance(Pt(50 * mm, 50 * mm)) < 3000 && round.holes.isEmpty)
    }
    @Test func theBoardAsDXFComesBack() throws {
        let b = Samples.sensor, r = try run(b), d = DXF.write(b, r.copper, r.fill)
        var only = String(decoding: d, as: UTF8.self)
        #expect(only.contains("COPPER_INNER1") && only.contains("$INSUNITS"))
        // The outline alone, through the reader
        var x = b; x.parts = []; x.tracks = []; x.vias = []; x.zones = []; x.holes = [x.holes[1]]
        let c = Copper(x)
        only = String(decoding: DXF.write(x, c, Fill.none), as: UTF8.self)
        let s = try DXF.read(Data(only.utf8))
        #expect(Set(s.outline) == Set(b.outline) && s.cutouts.map(Set.init) == b.cutouts.map { Set($0.points) } && s.holes.count == 1 && s.notes.isEmpty)
    }
}
