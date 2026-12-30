import Foundation
import Testing
@testable import PCBCore

/// What a reviewer found in the first version.
@Suite struct ReviewTests {
    static func empty(_ layers: Int = 2) -> Board { var b = Board(); b.layers = layers; b.outline = [Pt(0, 0), Pt(50 * mm, 0), Pt(50 * mm, 50 * mm), Pt(0, 50 * mm)]; return b }
    static func refusal(_ b: Board, _ change: ((inout [(name: String, data: Data)]) -> Void)? = nil) throws -> String? {
        let r = try run(b)
        do { _ = try Factory.make(b, r.copper, r.fill, r.check, date: "d", change: change); return nil } catch { return error.text }
    }
    /// A short the user has accepted must not hide another one in the files.
    @Test func aKnownShortHidesNoOther() throws {
        var b = Self.empty()
        b.footprints = [Library.byID["point-wire"]!]
        for (i, n) in ["A", "B", "C"].enumerated() {
            var p = Part(id: b.newID(), name: "P\(n)", at: Pt((10 + 10 * i) * mm, 10 * mm)); p.footprint = "point-wire"
            b.parts.append(p); b.nets.append(Net(id: b.newID(), name: n, pins: [.init(p.id, "1")]))
        }
        b.tracks = [Track(id: b.newID(), net: b.nets[0].id, layer: .top, b.parts[0].at, b.parts[1].at, width: 250_000)]
        #expect(try run(b).check.findings.contains { $0.kind == .short })
        #expect(try Self.refusal(b) == nil)
        let text = try Self.refusal(b) { f in
            for i in f.indices where f[i].name.hasSuffix(".gbl") {
                var l = String(decoding: f[i].data, as: UTF8.self).components(separatedBy: "\n")
                let k = l.lastIndex { $0.contains("M02") }!
                l.insert(contentsOf: ["%ADD99C,0.06*%", "D99*", "G01*", "X20000000Y10000000D02*", "X30000000Y10000000D01*"], at: k)
                f[i].data = Data(l.joined(separator: "\n").utf8)
            }
        }
        #expect(text?.contains("B and C touch.") == true, "\(text ?? "written")")
    }
    /// Much copper in one place: it ends soon, takes little memory, and says that not everything was looked at.
    @Test(arguments: ["two nets", "one net", "parts", "vias"]) func heapsAreLimited(_ kind: String) throws {
        var b = Self.empty()
        let n = b.newID(), m = b.newID()
        b.nets = [Net(id: n, name: "A"), Net(id: m, name: "B")]
        switch kind {
        case "parts":
            let f = Library.byID["chip-0805"]!; b.footprints = [f]
            for i in 0..<20_000 { var p = Part(id: b.newID(), name: "R\(i)", at: Pt(20 * mm, 20 * mm)); p.footprint = f.id; p.showsName = false; b.parts.append(p) }
        case "vias": b.vias = (0..<30_000).map { Via(id: b.newID(), net: $0 % 2 == 0 ? n : m, at: Pt(20 * mm, 20 * mm), size: 800_000, hole: 400_000) }
        default: b.tracks = (0..<60_000).map { Track(id: b.newID(), net: kind == "one net" || $0 % 2 == 0 ? n : m, layer: .top, Pt(10 * mm, 10 * mm), Pt(20 * mm, 10 * mm + $0 % 7), width: 250_000) }
        }
        #expect(b.problem() == nil)
        let t = Date(), r = try run(b)
        #expect(r.check.findings.count <= 2 * Check.most + 20)
        #expect(r.check.findings.contains { $0.kind == .incomplete && $0.isFault })
        print("heap", kind, Date().timeIntervalSince(t), r.check.findings.count)
        #expect(Date().timeIntervalSince(t) < 60)
        #expect(throws: Trouble.self) { try Factory.make(b, r.copper, r.fill, r.check, date: "d") }
    }
    @Test func stopIsHeard() {
        var b = Self.empty()
        let n = b.newID(), m = b.newID()
        b.nets = [Net(id: n, name: "A"), Net(id: m, name: "B")]
        b.tracks = (0..<30_000).map { Track(id: b.newID(), net: $0 % 2 == 0 ? n : m, layer: .top, Pt(10 * mm, 10 * mm), Pt(20 * mm, 10 * mm), width: 250_000) }
        let end = Date().addingTimeInterval(0.4)
        #expect(Check.run(b, isStopped: { Date() > end }) == nil)
        #expect(Date().timeIntervalSince(end) < 3)
    }
    @Test func smallFilesForManyThingsAreRefused() {
        var b = Self.empty(), f = Library.byID["chip-0805"]!
        f.pads = (0..<2000).map { Pad("\($0)", .smd, at: Pt($0 % 50 * 100_000, $0 / 50 * 100_000), 50_000, 50_000, corner: 0) }
        b.footprints = [f]
        for i in 0..<101 { var p = Part(id: b.newID(), name: "P\(i)", at: .zero); p.footprint = f.id; b.parts.append(p) }
        #expect(b.problem() == "the number of pads")
        b.parts.removeLast()
        #expect(b.problem() == nil)
        b.tracks = [Track(id: b.newID(), net: 0, layer: .top, .zero, .zero, width: 250_000)]
        #expect(b.problem() == "a track")
    }
    @Test func viasOnOneLayerAreNamed() {
        var b = Samples.single
        b.vias = [Via(id: b.newID(), net: b.nets[0].id, at: Pt(10 * mm, 10 * mm), size: 800_000, hole: 400_000)]
        do { _ = try Factory.make(b, date: "d"); Issue.record("written") } catch { #expect(error.text.contains("cannot have vias")) }
    }
    /// Paste, print and lists are compared too.
    @Test func everyFileIsCompared() throws {
        let b = Samples.sensor
        func change(_ end: String, _ f: @escaping (String) -> String) throws -> String? {
            var hit = false
            let t = try Self.refusal(b) { all in for i in all.indices where all[i].name.hasSuffix(end) { let s = String(decoding: all[i].data, as: UTF8.self), t = f(s); hit = hit || s != t; all[i].data = Data(t.utf8) } }
            #expect(hit, "nothing changed in \(end)")
            return t
        }
        func shift(_ mark: String) -> (String) -> String { { s in var l = s.components(separatedBy: "\n"); let i = l.lastIndex { $0.contains(mark) && $0.hasPrefix("X") && $0.contains("Y") }!; l[i] = "X1000000" + l[i][l[i].firstIndex(of: "Y")!...]; return l.joined(separator: "\n") } }
        for e in [".gtp", ".gbp"] { #expect(try change(e, shift("D03"))?.contains("Paste") == true) }
        for e in [".gto", ".gbo"] { #expect(try change(e, shift("D01"))?.contains("print") == true) }
        for e in ["placing-list.csv", "part-list.csv"] {
            #expect(try change(e, { var l = $0.components(separatedBy: "\r\n"); l.remove(at: 2); return l.joined(separator: "\r\n") })?.contains("list") == true)
        }
        #expect(try change("placing-list.csv", { $0.replacingOccurrences(of: ",Bottom,", with: ",Top,") })?.contains("placing list") == true)
        #expect(try change("placing-list.csv", { $0.replacingOccurrences(of: "25,20,Top,0,0", with: "25,20,Top,90,90") })?.contains("placing list") == true)
        #expect(try Self.refusal(b) == nil)
    }
    /// Names that a table program could misread, and very many equal parts.
    @Test func strangeNamesInTheLists() throws {
        var b = Self.empty()
        b.footprints = [Library.byID["chip-0402"]!]
        for i in 0..<400 { var p = Part(id: b.newID(), name: "Capacitor\(i)", at: Pt((2 + i % 20 * 2) * mm, (2 + i / 20 * 2) * mm)); p.footprint = "chip-0402"; p.value = "=1+\"a\",b"; p.showsName = false; b.parts.append(p) }
        b.parts[3].name = "-X"; b.parts[4].name = "'=q"; b.parts[5].name = "a b"
        #expect(try Self.refusal(b) == nil)
        #expect(Lists.parts(b).contains("Capacitor399"))
    }
    /// Random boards full of faults: the files are never called wrong, so what the check says and what the files hold agree.
    @Test(arguments: 0..<8) func randomBoardsAgree(_ seed: Int) throws {
        var x = UInt64(seed + 1) &* 0x9E37_79B9_7F4A_7C15
        func r(_ a: Int, _ b: Int) -> Int { x ^= x << 13; x ^= x >> 7; x ^= x << 17; return a + Int(x % UInt64(b - a + 1)) }
        let kinds = ["chip-0805", "soic-8", "pins-1x3", "qfn-16", "to-92", "sot-23", "led-5"]
        func at() -> Pt { Pt(r(2_000_000, 48_000_000), r(2_000_000, 48_000_000)) }
        for round in 0..<20 {
            var b = Self.empty([1, 2, 4][r(0, 2)])
            b.footprints = kinds.map { Library.byID[$0]! }; b.opensVias = r(0, 1) == 0
            for i in 0..<6 { var p = Part(id: b.newID(), name: "P\(i)", at: Pt(r(8_000_000, 42_000_000), r(8_000_000, 42_000_000))); p.footprint = kinds[r(0, 6)]; p.angle = r(0, 1) == 0 ? r(0, 3599) : r(0, 3) * 900; p.isBack = b.layers == 1 || r(0, 1) == 0; b.parts.append(p) }
            for i in 0..<3 { b.nets.append(Net(id: b.newID(), name: "N\(i)", pins: b.parts.map { .init($0.id, "\(i + 1)") })) }
            for _ in 0..<r(0, 10) { b.tracks.append(Track(id: b.newID(), net: r(0, 6) == 0 ? 0 : b.nets[r(0, 2)].id, layer: b.copper[r(0, b.copper.count - 1)], at(), at(), width: r(1, 10) * 100_000)) }
            if b.layers > 1 { for _ in 0..<r(0, 4) { b.vias.append(Via(id: b.newID(), net: b.nets[r(0, 2)].id, at: at(), size: 800_000, hole: 400_000)) } }
            for _ in 0..<r(0, 2) { let q = Pt(r(1_000_000, 20_000_000), r(1_000_000, 20_000_000)), s = r(8, 27) * mm; b.zones.append(Zone(id: b.newID(), net: b.nets[r(0, 2)].id, layer: b.copper[r(0, b.copper.count - 1)], [q, q + Pt(s, 0), q + Pt(s, s), q + Pt(0, s)])) }
            #expect(b.problem() == nil)
            let t = try Self.refusal(b)
            #expect(t == nil, "seed \(seed), board \(round): \(t ?? "")")
        }
    }
}
