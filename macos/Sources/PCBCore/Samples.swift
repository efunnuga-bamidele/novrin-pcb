#if DEBUG
import Foundation

/// Invented boards for tests and pictures.
public enum Samples {
    static func build(_ size: (Int, Int), layers: Int, _ parts: [(String, String, String, Int, Int, Int, Bool)], _ nets: [(String, String)]) -> Board {
        var b = Board()
        b.layers = layers
        b.outline = Geo.rounded(Box(0, 0, size.0 * mm, size.1 * mm), 3 * mm)
        for (name, value, f, x, y, a, back) in parts {
            var p = Part(id: b.newID(), name: name, at: Pt(x * mm / 100, y * mm / 100))
            p.value = value; p.angle = a * 10; p.isBack = back
            b.parts.append(p)
            b.setFootprint(p.id, Library.byID[f]!)
        }
        for (n, pins) in nets {
            b.addNet(n, pins.split(separator: " ").map { s in let q = s.split(separator: "."); return Net.Pin(b.parts.first { $0.name == q[0] }!.id, String(q[1])) })
        }
        return b
    }
    public static func routed(_ b: Board, last: [String] = []) -> Board {
        var b = b
        let late = Set(b.nets.filter { last.contains($0.name) }.map(\.id))
        let m = Fill.Memory()
        var skip: Set<[Int]> = []
        for _ in 0..<400 {
            guard let r = Check.run(b, memory: m), let o = r.joins.open.filter({ !skip.contains([$0.from, $0.to]) }).min(by: { (late.contains($0.net) ? 1 : 0, $0.a.distance($0.b)) < (late.contains($1.net) ? 1 : 0, $1.a.distance($1.b)) }) else { break }
            if let n = Router.connect(o, b, r.copper, r.fill, r.joins, faults: r.check.faults, memory: m) { b = n } else { skip.insert([o.from, o.to]) }
        }
        return b
    }
    /// A lamp that blinks: two layers, wired and flat parts.
    public static let blinker: Board = {
        var b = build((44, 32), layers: 2, [
            ("J1", "Supply 9 V", "screw-5080-2", 700, 1600, 270, false), ("U1", "NE555", "soic-8", 2100, 1700, 0, false), ("R1", "10k", "chip-0805", 2100, 2350, 0, false), ("R2", "68k", "chip-0805", 2900, 2100, 90, false),
            ("C1", "10u", "radial-5", 3000, 1000, 0, false), ("C2", "10n", "chip-0603", 2650, 1350, 90, false), ("C3", "100n", "chip-0805", 1500, 2300, 90, false), ("R3", "330", "chip-0805", 2050, 800, 0, false), ("D1", "Red", "led-5", 3800, 1700, 90, false), ("C4", "100n", "chip-0805", 2100, 1700, 0, true),
        ], [
            ("9V", "J1.1 U1.8 U1.4 R1.1 C3.1 C4.1"), ("GND", "J1.2 U1.1 C1.2 C2.2 C3.2 C4.2 D1.K"), ("OUT", "U1.3 R3.1"), ("LED", "R3.2 D1.A"), ("DIS", "U1.7 R1.2 R2.1"), ("TIME", "U1.2 U1.6 R2.2 C1.1"), ("CTRL", "U1.5 C2.1"),
        ])
        b.title = "Blinker"; b.revision = "A"; b.date = "2026-12-30"
        for p in [Pt(4, 4), Pt(40, 4), Pt(4, 28), Pt(40, 28)] { b.holes.append(Hole(id: b.newID(), Pt(p.x * mm, p.y * mm), size: 3_200_000)) }
        var n = Note(id: b.newID(), "Blinker A", at: Pt(20 * mm, 29 * mm)); n.height = 1_800_000; n.width = 250_000; b.notes.append(n)
        n = Note(id: b.newID(), "9 V only", at: Pt(20 * mm, 4 * mm)); n.isBack = true; b.notes.append(n)
        b = routed(b)
        let gnd = b.nets.first { $0.name == "GND" }!.id
        for l in [Layer.top, .bottom] { b.zones.append(Zone(id: b.newID(), net: gnd, layer: l, Box(0, 0, 44 * mm, 32 * mm).corners)) }
        return b
    }()
    /// Four layers, a QFN, a slot, a cut-out, turned parts and parts on both sides.
    public static let sensor: Board = {
        var b = build((50, 40), layers: 4, [
            ("U1", "Controller", "qfn-32", 2500, 2000, 0, false), ("U2", "Regulator", "sot-23", 1000, 3000, 0, false), ("U3", "Sensor", "tssop-8", 4000, 2900, 90, false), ("J1", "Bus", "pins-1x4", 500, 1600, 0, false), ("J2", "Debug", "pins-2x3", 4400, 900, 0, false),
            ("C1", "1u", "chip-0603", 1600, 3000, 90, false), ("C2", "1u", "chip-0603", 600, 3000, 90, false), ("C3", "100n", "chip-0402", 2500, 2650, 0, true), ("C4", "100n", "chip-0402", 3200, 2000, 90, true), ("C5", "100n", "chip-0603", 3400, 3400, 0, false),
            ("R1", "4k7", "chip-0603", 1300, 2100, 0, false), ("R2", "4k7", "chip-0603", 1300, 1800, 0, false), ("R3", "1k", "chip-0603", 2100, 800, 300, false), ("D1", "Green", "diode-0603", 2800, 700, 0, false),
        ], [
            ("GND", "J1.1 U1.33 U1.5 U1.21 U2.1 C1.2 C2.2 C3.2 C4.2 C5.2 U3.4 J2.6 D1.K"), ("5V", "J1.4 U2.3 C2.1"), ("3V3", "U2.2 C1.1 C3.1 C4.1 C5.1 U1.1 U1.17 U3.8 R1.1 R2.1 J2.1"), ("SDA", "J1.2 R1.2 U1.2 U3.1"), ("SCL", "J1.3 R2.2 U1.3 U3.2"), ("LED", "U1.12 R3.1"), ("LED_A", "R3.2 D1.A"), ("DIO", "U1.24 J2.2"), ("CLK", "U1.23 J2.4"), ("RESET", "U1.19 J2.3"),
        ])
        b.title = "Sensor"; b.revision = "1"; b.date = "2026-12-30"
        b.classes[0].width = 200_000; b.classes[0].clearance = 150_000; b.classes[0].via = 600_000; b.classes[0].viaHole = 300_000
        b.rules.clearance = 150_000
        b.cutouts.append(Cutout(id: b.newID(), Box(33 * mm, 24 * mm, 35 * mm, 32 * mm).corners))
        b.holes = [Hole(id: b.newID(), Pt(20 * mm, 37 * mm), Pt(24 * mm, 37 * mm), size: 2 * mm), Hole(id: b.newID(), Pt(46 * mm, 36 * mm), size: 2_200_000)]
        b.keepouts.append(Keepout(id: b.newID(), Box(36 * mm, 34 * mm, 43 * mm, 39 * mm).corners))
        let net = { (n: String) in b.nets.first { $0.name == n }!.id }, all = Box(0, 0, 50 * mm, 40 * mm).corners, gnd = net("GND"), plus = net("3V3")
        b.zones = [Zone(id: b.newID(), net: gnd, layer: .inner1, all), Zone(id: b.newID(), net: plus, layer: .inner2, all)]
        b = routed(b, last: ["GND", "5V"])
        b.zones += [Zone(id: b.newID(), net: gnd, layer: .top, all), Zone(id: b.newID(), net: gnd, layer: .bottom, all)]
        return b
    }()
    /// Copper on one side only, wired parts.
    public static let single: Board = {
        var b = build((40, 26), layers: 1, [("J1", "In", "screw-5000-2", 600, 1300, 270, false), ("R1", "1k", "axial-0207", 2000, 2000, 0, false), ("D1", "Lamp", "led-5", 3400, 1300, 90, false), ("Q1", "BC547", "to-92", 2000, 1200, 0, false), ("R2", "10k", "axial-0207", 2000, 600, 0, false)], [("PLUS", "J1.1 R1.1"), ("A", "R1.2 D1.A"), ("K", "D1.K Q1.1"), ("B", "Q1.2 R2.2"), ("GND", "Q1.3 J1.2 R2.1")])
        b.title = "One side"
        b.classes[0].width = 500_000
        return routed(b)
    }()
    /// Many parts and tracks, for measuring.
    public static func large(parts: Int, tracks: Int) -> Board {
        var b = Board(), id = 1
        func new() -> Int { id += 1; return id - 1 }
        let across = Int(Double(parts).squareRoot().rounded(.up)), step = 6 * mm
        b.outline = Box(0, 0, (across + 1) * step, (across + 1) * step).corners
        let f = [Library.byID["chip-0603"]!, Library.byID["soic-8"]!, Library.byID["sot-23"]!].map { f in var f = f; f.body = f.body.grown(-100_000); return f }
        b.footprints = f
        let gnd = new()
        b.nets.append(Net(id: gnd, name: "GND"))
        for i in 0..<parts {
            var p = Part(id: new(), name: "X\(i + 1)", at: Pt((i % across + 1) * step, (i / across + 1) * step))
            p.footprint = f[i % 3].id; p.angle = i % 4 * 900; p.showsName = false; p.isBack = i % 5 == 0
            b.parts.append(p); b.nets[0].pins.append(Net.Pin(p.id, "1"))
            let n = new()
            b.nets.append(Net(id: n, name: "N\(i + 1)", pins: [Net.Pin(p.id, "2")]))
        }
        // Rows of short pieces between the parts
        let per = max(1, tracks / (across + 1))
        for k in 0..<tracks {
            let row = k / per, y = row * step + step / 2 + (k % 2) * 100_000, w = ((across + 1) * step - 4 * mm) / per
            b.tracks.append(Track(id: new(), net: b.nets[1 + row % parts].id, layer: row % 2 == 0 ? .top : .bottom, Pt(2 * mm + k % per * w, y), Pt(2 * mm + (k % per + 1) * w, y + (k % 2 == 0 ? 100_000 : -100_000)), width: 200_000))
        }
        for l in [Layer.top, .bottom] { b.zones.append(Zone(id: new(), net: gnd, layer: l, b.outline)) }
        b.nextID = id
        return b
    }
}
#endif
