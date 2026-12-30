import Foundation
@testable import PCBCore
import Testing

@Suite struct LibraryTests {
    static func um(_ v: Double) -> Int { Int((v * 1000).rounded()) * 1000 }
    /// Pads, distance of the two columns, pitch, land length and width, body width and height: written down by hand from the sums on paper.
    static let two: [(String, Int, Double, Double, Double, Double, Double, Double)] = [
        ("soic-8", 8, 4.9, 1.27, 1.95, 0.6, 3.9, 4.9), ("soic-14", 14, 4.9, 1.27, 1.95, 0.6, 3.9, 8.65), ("soic-16", 16, 4.9, 1.27, 1.95, 0.6, 3.9, 9.9),
        ("soic-16w", 16, 9.3, 1.27, 2.05, 0.6, 7.5, 10.3), ("soic-18w", 18, 9.3, 1.27, 2.05, 0.6, 7.5, 11.55), ("soic-20w", 20, 9.3, 1.27, 2.05, 0.6, 7.5, 12.8), ("soic-24w", 24, 9.3, 1.27, 2.05, 0.6, 7.5, 15.4), ("soic-28w", 28, 9.3, 1.27, 2.05, 0.6, 7.5, 17.9),
        ("tssop-8", 8, 5.8, 0.65, 1.55, 0.4, 4.4, 3), ("tssop-14", 14, 5.8, 0.65, 1.55, 0.4, 4.4, 5), ("tssop-16", 16, 5.8, 0.65, 1.55, 0.4, 4.4, 5), ("tssop-20", 20, 5.8, 0.65, 1.55, 0.4, 4.4, 6.5), ("tssop-24", 24, 5.8, 0.65, 1.55, 0.4, 4.4, 7.8), ("tssop-28", 28, 5.8, 0.65, 1.55, 0.4, 4.4, 9.7),
        ("dip-6", 6, 7.62, 2.54, 1.6, 1.6, 6.35, 7.32), ("dip-8", 8, 7.62, 2.54, 1.6, 1.6, 6.35, 9.86), ("dip-14", 14, 7.62, 2.54, 1.6, 1.6, 6.35, 17.48), ("dip-16", 16, 7.62, 2.54, 1.6, 1.6, 6.35, 20.02), ("dip-18", 18, 7.62, 2.54, 1.6, 1.6, 6.35, 22.56), ("dip-20", 20, 7.62, 2.54, 1.6, 1.6, 6.35, 25.1),
        ("dip-24", 24, 15.24, 2.54, 1.6, 1.6, 13.7, 30.18), ("dip-28", 28, 15.24, 2.54, 1.6, 1.6, 13.7, 35.26), ("dip-40", 40, 15.24, 2.54, 1.6, 1.6, 13.7, 50.5),
    ]
    @Test func twoRows() throws {
        for (id, n, across, pitch, long, wide, w, h) in Self.two {
            let f = try #require(Library.byID[id], "\(id)")
            #expect(f.pads.count == n && f.body.width == Self.um(w) && f.body.height == Self.um(h), "\(id)")
            for k in 1...n {
                let p = f.pads.filter { $0.number == String(k) }
                #expect(p.count == 1)
                // Down on the left, up on the right, 1 at the upper left
                let left = k <= n / 2, row = left ? k - 1 : n - k, y = (Double(n / 2 - 1) / 2 - Double(row)) * pitch
                #expect(p[0].at == Pt(Self.um(across / 2) * (left ? -1 : 1), Self.um(y)), "\(id) \(k)")
                #expect(p[0].width == Self.um(long) && p[0].height == Self.um(wide))
                #expect(p[0].hole == (id.hasPrefix("dip") ? 800_000 : 0))
            }
        }
    }
    /// Pads, middle of the rows, pitch, land, body, pad in the middle.
    @Test func fourSides() throws {
        for (id, n, at, pitch, long, wide, b, middle) in [("qfp-32", 32, 4.2, 0.8, 1.55, 0.55, 7.0, 0.0), ("qfp-44", 44, 5.7, 0.8, 1.55, 0.55, 10, 0), ("qfp-48", 48, 4.2, 0.5, 1.55, 0.3, 7, 0), ("qfp-64", 64, 5.7, 0.5, 1.55, 0.3, 10, 0), ("qfp-100", 100, 7.7, 0.5, 1.55, 0.3, 14, 0),
                                                          ("qfn-16", 16, 1.45, 0.5, 0.85, 0.25, 3, 1.6), ("qfn-20", 20, 1.95, 0.5, 0.85, 0.25, 4, 2.5), ("qfn-24", 24, 1.95, 0.5, 0.85, 0.25, 4, 2.5), ("qfn-32", 32, 2.45, 0.5, 0.85, 0.25, 5, 3.4), ("qfn-48", 48, 3.45, 0.5, 0.85, 0.25, 7, 5.4)] {
            let f = try #require(Library.byID[id])
            #expect(f.pads.count == n + (middle > 0 ? 1 : 0) && f.body.width == Self.um(b) && f.body.height == Self.um(b))
            let q = n / 4, half = Double(q - 1) / 2 * pitch
            for k in 0..<n {
                let p = f.pads[k], along = half - Double(k % q) * pitch
                #expect(p.number == String(k + 1))
                let want = [Pt(Self.um(-at), Self.um(along)), Pt(Self.um(-along), Self.um(-at)), Pt(Self.um(at), Self.um(-along)), Pt(Self.um(along), Self.um(at))][k / q]
                #expect(p.at == want, "\(id) \(k + 1)")
                #expect((k / q) % 2 == 0 ? p.width == Self.um(long) && p.height == Self.um(wide) : p.height == Self.um(long) && p.width == Self.um(wide))
            }
            if middle > 0 { #expect(f.pads[n].at == .zero && f.pads[n].width == Self.um(middle) && f.pads[n].paste == .windows && f.pads[n].number == String(n + 1)) }
        }
    }
    @Test func twoPads() throws {
        for (id, at, w, h, hole, names) in [
            ("chip-0402", 0.5, 0.55, 0.6, 0.0, "12"), ("chip-0603", 0.8, 0.8, 0.95, 0, "12"), ("chip-0805", 0.95, 1.05, 1.4, 0, "12"), ("chip-1206", 1.5, 1.1, 1.75, 0, "12"), ("diode-0402", 0.5, 0.55, 0.6, 0, "KA"), ("diode-0603", 0.8, 0.8, 0.95, 0, "KA"), ("diode-0805", 0.95, 1.05, 1.4, 0, "KA"), ("diode-1206", 1.5, 1.1, 1.75, 0, "KA"),
            ("axial-0207", 5.08, 1.6, 1.6, 0.8, "12"), ("do-41", 5.08, 2, 2, 1.1, "KA"), ("do-35", 3.81, 1.6, 1.6, 0.8, "KA"), ("disc-508", 2.54, 1.6, 1.6, 0.8, "12"), ("radial-5", 1, 1.4, 1.4, 0.8, "12"), ("radial-6", 1.25, 1.6, 1.6, 0.8, "12"), ("radial-8", 1.75, 1.6, 1.6, 0.8, "12"), ("radial-10", 2.5, 1.7, 1.7, 0.9, "12"), ("led-5", 1.27, 1.8, 1.8, 0.9, "KA"), ("to-220-2", 2.54, 1.9, 2.5, 1.2, "12"),
        ] {
            let f = try #require(Library.byID[id], "\(id)")
            #expect(f.pads.map(\.number) == names.map(String.init) && f.pads.map(\.at) == [Pt(Self.um(-at), 0), Pt(Self.um(at), 0)], "\(id)")
            #expect(f.pads.allSatisfy { $0.width == Self.um(w) && $0.height == Self.um(h) && $0.hole == Self.um(hole) }, "\(id)")
        }
    }
    @Test func threeAndMore() throws {
        func at(_ id: String) throws -> [String] { try #require(Library.byID[id]).pads.map { "\($0.number) \(Lengths.text($0.at.x)) \(Lengths.text($0.at.y))" } }
        #expect(try at("sot-23") == ["1 -0.95 0.95", "2 -0.95 -0.95", "3 0.95 0"])
        #expect(try at("sot-23-5") == ["1 -1.15 0.95", "2 -1.15 0", "3 -1.15 -0.95", "4 1.15 -0.95", "5 1.15 0.95"])
        #expect(try at("sot-23-6") == ["1 -1.15 0.95", "2 -1.15 0", "3 -1.15 -0.95", "4 1.15 -0.95", "5 1.15 0", "6 1.15 0.95"])
        #expect(try at("to-220-3") == ["1 -2.54 0", "2 0 0", "3 2.54 0"])
        #expect(try at("to-92") == ["1 -2.54 0", "2 0 0", "3 2.54 0"])
        for n in 1...20 {
            let f = try #require(Library.byID["pins-1x\(n)"])
            #expect(f.pads.count == n && f.pads.allSatisfy { $0.hole == mm && $0.width == 1_700_000 && $0.height == 1_700_000 })
            for (i, p) in f.pads.enumerated() { #expect(p.number == "\(i + 1)" && p.at == Pt(0, (n - 1) * 1_270_000 - i * 2_540_000)) }
            guard n > 1 else { continue }
            let g = try #require(Library.byID["pins-2x\(n)"])
            for (i, p) in g.pads.enumerated() { #expect(p.number == "\(i + 1)" && p.at == Pt(i % 2 == 0 ? -1_270_000 : 1_270_000, (n - 1) * 1_270_000 - i / 2 * 2_540_000)) }
        }
        for (pitch, pad, hole) in [(5000, 2600, 1300), (5080, 2600, 1300), (3500, 2200, 1100)] {
            for n in [2, 3, 4, 6, 8] {
                let f = try #require(Library.byID["screw-\(pitch)-\(n)"])
                for (i, p) in f.pads.enumerated() { #expect(p.number == "\(i + 1)" && p.at.x - f.pads[0].at.x == i * pitch * 1000 && p.at.y == 0 && p.width == pad * 1000 && p.hole == hole * 1000) }
                #expect(f.pads.count == n && f.pads[0].at.x == -f.pads[n - 1].at.x)
            }
        }
    }
    /// The leads of the smallest and of the largest part lie on the lands.
    @Test func leadsLieOnTheLands() throws {
        for (id, low, high, short, wide) in [("chip-0402", 0.95, 1.05, 0.1, 0.55), ("chip-0603", 1.5, 1.7, 0.1, 0.9), ("chip-0805", 1.8, 2.2, 0.2, 1.4), ("chip-1206", 3.0, 3.4, 0.25, 1.75), ("sot-23", 2.1, 2.64, 0.4, 0.51), ("sot-23-6", 2.6, 3.0, 0.3, 0.5), ("soic-8", 5.8, 6.2, 0.4, 0.51), ("soic-28w", 10.0, 10.65, 0.4, 0.51), ("tssop-20", 6.2, 6.6, 0.45, 0.3), ("qfp-32", 8.8, 9.2, 0.45, 0.45), ("qfp-64", 11.8, 12.2, 0.45, 0.27), ("qfn-32", 4.9, 5.1, 0.3, 0.25)] {
            let f = try #require(Library.byID[id]), p = f.pads[0], out = Double(-p.at.x + p.width / 2) / 1e6, inner = Double(-p.at.x - p.width / 2) / 1e6
            #expect(out > high / 2, "\(id) toe")
            #expect(inner < low / 2 - short, "\(id) heel")
            #expect(Double(p.height) / 1e6 >= wide - 1e-9, "\(id) side")
        }
    }
    @Test func allAreProper() {
        #expect(Set(Library.all.map(\.id)).count == Library.all.count && Library.all.count > 100)
        for f in Library.all {
            #expect(!f.note.isEmpty)
            #expect(f.id.hasPrefix("point") || f.note.hasSuffix(Library.check), "\(f.id)")
            for (i, p) in f.pads.enumerated() {
                #expect(p.width % 2 == 0 && p.height % 2 == 0 && p.hole % 2 == 0 && 2 * p.corner <= min(p.width, p.height))
                #expect((p.kind == .smd) == (p.hole == 0))
                if p.hole > 0 { #expect((min(p.width, p.height) - p.hole) / 2 >= 300_000, "\(f.id) ring") }
                for q in f.pads[(i + 1)...] { #expect(p.shape(0, mirrored: false).moved(p.at).gap(q.shape(0, mirrored: false).moved(q.at)) >= 199_999, "\(f.id) \(p.number) \(q.number)") }
                // The print keeps away from the pads
                for l in f.lines { #expect(Blob([l.a, l.b], l.width / 2).gap(p.shape(0, mirrored: false).moved(p.at)) >= 50_000, "\(f.id) \(p.number)") }
            }
        }
    }
    @Test func mirroredAndTurned() {
        var p = Part(id: 1, name: "U1", at: Pt(10 * mm, 5 * mm))
        #expect(p.place(Pt(mm, 0)) == Pt(11 * mm, 5 * mm))
        p.angle = 900
        #expect(p.place(Pt(mm, 0)) == Pt(10 * mm, 6 * mm))
        // On the bottom, seen from the top: left and right change places, then it turns to the left
        p.isBack = true; p.angle = 0
        #expect(p.place(Pt(-mm, 2 * mm)) == Pt(11 * mm, 7 * mm))
        p.angle = 900
        #expect(p.place(Pt(-mm, 2 * mm)) == Pt(8 * mm, 6 * mm))
        // Seen from the bottom, the numbers run the same way as on top
        let f = Library.byID["soic-8"]!
        for a in [0, 300, 900, 2700] {
            p.angle = a
            p.isBack = false; let top = Geo.area2(f.pads.map { p.place($0.at) })
            p.isBack = true; let bottom = Geo.area2(f.pads.map { p.place($0.at) })
            #expect(top > 0 && bottom < 0)
        }
    }
    @Test func lettersAreThere() {
        for c in "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789.,:;!?\"'#$%&()*+-/<=>@[\\]^_`{|}~ΩµμäöüÄÖÜßé°±−" { #expect(Strokes.isKnown(String(c)), "\(c)") }
        #expect(!Strokes.isKnown("中") && Strokes.lines("中", height: mm).count == 1)
        let l = Strokes.lines("R12", height: mm).joined(), s = Strokes.size("R12", height: mm)
        #expect(Box(l)! == Box(-s.width / 2, -mm / 2, s.width / 2, mm / 2))
    }
}
