import Foundation
@testable import PCBCore
import Testing

@Suite struct FactoryTests {
    static let date = "2026-12-30T12:00:00Z"
    static func make(_ b: Board, _ change: ((inout [(name: String, data: Data)]) -> Void)? = nil) throws -> Factory.Made {
        let r = try run(b)
        return try #require(try Factory.make(b, r.copper, r.fill, r.check, date: date, change: change))
    }
    @Test(arguments: ["blinker", "sensor", "single"]) func theFilesAreTheBoard(_ n: String) throws {
        let b = CheckTests.sample(n), t = Date(), m = try Self.make(b)
        print("\(n): \(m.names.count) files, \(m.zip.count) bytes, \(Int(Date().timeIntervalSince(t) * 1000)) ms")
        let back = try #require(Readback(b, m.package))
        #expect(back.wrong.isEmpty && back.open.isEmpty && back.short.isEmpty)
        #expect(m.package.sheets.count { if case .copper = $0.kind { true } else { false } } == b.layers)
        #expect(m.names.contains("read-me.txt") && m.names.contains { $0.hasSuffix("-placing-list.csv") })
        // An other program can open it
        let dir = FileManager.default.temporaryDirectory.appending(path: "novrin-pcb-\(UUID())")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let z = dir.appending(path: "a.zip")
        try m.zip.write(to: z)
        let p = Process(); p.executableURL = URL(filePath: "/usr/bin/unzip"); p.arguments = ["-t", z.path]; p.standardOutput = Pipe()
        try p.run(); p.waitUntilExit()
        #expect(p.terminationStatus == 0)
    }
    /// Every change of a file that would cost a board is found.
    @Test func wrongFilesAreRefused() throws {
        let b = Samples.blinker
        func refused(_ end: String, _ f: @escaping (String) -> String) -> Bool {
            var hit = false
            do { _ = try Self.make(b) { all in for i in all.indices where all[i].name.hasSuffix(end) { let s = String(decoding: all[i].data, as: UTF8.self), t = f(s); hit = hit || s != t; all[i].data = Data(t.utf8) } } } catch { return hit }
            return false
        }
        func dropLast(_ mark: String) -> (String) -> String { { s in var l = s.components(separatedBy: "\n"); if let i = l.lastIndex(where: { $0.contains(mark) }) { l.remove(at: i) }; return l.joined(separator: "\n") } }
        /// Mirrors every place.
        func mirror(_ s: String) -> String { s.components(separatedBy: "\n").map { l in l.first == "X" && l.contains("D0") ? (l.hasPrefix("X-") ? "X" + l.dropFirst(2) : "X-" + l.dropFirst()) : l }.joined(separator: "\n") }
        #expect(refused(".gtl", dropLast("D03")))
        #expect(refused(".gtl", dropLast("D01")))
        #expect(refused(".gbl", mirror))
        #expect(refused(".gtl", { $0.replacingOccurrences(of: "%LPC*%", with: "%LPD*%") }))
        #expect(refused(".gtl", { $0.replacingOccurrences(of: "C,0.8*%", with: "C,0.81*%") }))
        #expect(refused("-plated.drl", { $0.replacingOccurrences(of: "C0.4\n", with: "C0.5\n") }))
        #expect(refused("-plated.drl", dropLast("X")))
        #expect(refused(".gts", dropLast("D03")))
        #expect(refused(".gtp", dropLast("D03")))
        #expect(refused(".gm1", dropLast("D01")))
        #expect(refused(".gbl", { $0.replacingOccurrences(of: "M02*", with: "") }))
        #expect(refused(".gbl", { $0.replacingOccurrences(of: "MOMM", with: "MOIN") }))
        #expect(refused(".gbl", { $0.replacingOccurrences(of: "G36*", with: "G74*") }))
        #expect(!refused(".gbl", { $0 }))
    }
    /// Shorts and open connections are found in the files alone.
    @Test func theNetlistIsFoundAgainInTheFiles() throws {
        var b = Samples.sensor
        let r = try run(b), files = Factory.write(b, r.copper, r.fill, r.check, date: Self.date)
        // The files stay, the list of connections changes
        let i = b.nets.firstIndex { $0.name == "SDA" }!, k = b.nets.firstIndex { $0.name == "SCL" }!
        let p = b.nets[i].pins.removeLast(), q = b.nets[k].pins.removeLast()
        b.nets[i].pins.append(q); b.nets[k].pins.append(p)
        let back = try #require(Readback(b, try Package(Zip.write(files))))
        #expect(back.open == ["SDA", "SCL"] && back.short == [["SDA", "SCL"]])
        #expect(!back.wrong.isEmpty)
    }
    @Test func theBoardIsRefusedWhenPartsWereMirrored() throws {
        let good = Samples.sensor, r = try run(good), files = Factory.write(good, r.copper, r.fill, r.check, date: Self.date)
        for (n, f) in [("side", { (p: inout Part) in p.isBack.toggle() }), ("turn", { $0.angle = 1800 }), ("place", { $0.at.x += 10 })] as [(String, (inout Part) -> Void)] {
            var b = good
            f(&b.parts[b.parts.firstIndex { $0.name == "C3" }!])
            #expect(!(try #require(Readback(b, try Package(Zip.write(files))))).wrong.isEmpty, "\(n)")
        }
        var b = good
        // Two pads change their numbers
        let i = b.footprints.firstIndex { $0.id == "tssop-8" }!
        b.footprints[i].pads[0].number = "2"; b.footprints[i].pads[1].number = "1"
        #expect(!(try #require(Readback(b, try Package(Zip.write(files))))).wrong.isEmpty)
    }
    /// The cut into lines agrees with distances, place by place.
    @Test func rowsShowTheCopper() throws {
        let b = Samples.sensor, m = try Self.make(b), c = Copper(b), back = try #require(Readback(b, m.package))
        let f = try #require(Fill(b, c))
        #expect(Factory.places(b, c, f, back).isEmpty)
        var other = b
        other.tracks.removeAll { $0.width > 0 && $0.id == b.tracks.max { $0.a.distance($0.b) < $1.a.distance($1.b) }!.id }
        let c2 = Copper(other), f2 = try #require(Fill(other, c2))
        #expect(!Factory.places(other, c2, f2, back).isEmpty)
    }
    @Test func pinOneOnBothSides() throws {
        // By hand: SOT-23 at 10, 10. Pin 1 is at -0.95, 0.95 on top; from the bottom, seen from the top, at +0.95, 0.95
        for (isBack, angle, x, y) in [(false, 0, 9_050_000, 10_950_000), (true, 0, 10_950_000, 10_950_000), (false, 900, 9_050_000, 9_050_000), (true, 900, 9_050_000, 10_950_000), (true, 1800, 9_050_000, 9_050_000)] {
            var b = Board()
            b.outline = Box(0, 0, 20 * mm, 20 * mm).corners
            var p = Part(id: b.newID(), name: "Q1", at: Pt(10 * mm, 10 * mm)); p.angle = angle; p.isBack = isBack
            b.parts = [p]; b.setFootprint(p.id, Library.byID["sot-23"]!)
            let m = try Self.make(b), s = try #require(m.package.sheet(.copper(isBack ? .bottom : .top))), o = s.image.ops.filter { $0.part == "Q1" && $0.pin == "1" }
            #expect(o.count == 1 && o[0].a == Pt(x, y), "\(isBack) \(angle)")
            #expect(m.package.sheet(.copper(isBack ? .top : .bottom))!.image.ops.isEmpty)
        }
    }
    @Test func listsAreProper() throws {
        var b = Samples.blinker
        b.parts[0].value = "=1+1, \"x\""
        let s = Lists.places(b), l = s.components(separatedBy: "\r\n")
        #expect(l[0].hasPrefix("Designator,Value"))
        #expect(s.contains("\"'=1+1, \"\"x\"\"\""))
        #expect(l.count == b.parts.count + 2)
        #expect(Lists.parts(b).contains("C3 C4,2,100n,"))
    }
    @Test func aLargeBoardIsRead() throws {
        let b = Samples.large(parts: 600, tracks: 6000), r = try run(b)
        var t = Date()
        let files = Factory.write(b, r.copper, r.fill, r.check, date: Self.date)
        print("600 parts: write \(Int(Date().timeIntervalSince(t) * 1000)) ms, \(files.reduce(0) { $0 + $1.data.count } / 1024) KB"); t = Date()
        let p = try Package(Zip.write(files))
        print("600 parts: ZIP and parse \(Int(Date().timeIntervalSince(t) * 1000)) ms"); t = Date()
        let back = try #require(Readback(b, p))
        print("600 parts: compare \(Int(Date().timeIntervalSince(t) * 1000)) ms", back.wrong.prefix(3))
        #expect(back.wrong.isEmpty)
    }
}
