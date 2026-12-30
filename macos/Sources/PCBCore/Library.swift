import Foundation

/// Footprints worked out from published body sizes. Lengths are written in micrometres.
public enum Library {
    public struct Group: Sendable, Identifiable { public let title: String; public let all: [Footprint]; public var id: String { title } }
    public static let groups: [Group] = [
        Group(title: "Chip parts", all: chips), Group(title: "Small transistors", all: small), Group(title: "SOIC and TSSOP", all: rowsOfTwo), Group(title: "QFP and QFN", all: fourSides),
        Group(title: "DIP and TO", all: dips), Group(title: "Wired parts", all: wired), Group(title: "Pin headers", all: headers), Group(title: "Screw terminals", all: terminals), Group(title: "Test points", all: points),
    ]
    public static let all = groups.flatMap(\.all)
    public static let byID = Dictionary(uniqueKeysWithValues: all.map { ($0.id, $0) })
    public static let check = "Check against the datasheet."

    // MARK: Solder lands

    struct Span { let low, high: Double; init(_ l: Double, _ h: Double) { low = l; high = h }; var room: Double { high - low } }
    struct Goal { let toe, heel, side: Double }
    static func round50(_ v: Double) -> Int { Int((v / 50).rounded()) * 50_000 }
    /// `span`: over the ends of the leads; `lead`: how long a lead lies on the board; `wide`: how wide it is. Middle, length and width of the land.
    static func land(_ span: Span, _ lead: Span, _ wide: Span, _ g: Goal) -> (at: Int, length: Int, width: Int) {
        // Making the board and placing the part: 0.1 and 0.05 mm
        func with(_ a: Double) -> Double { (a * a + 100 * 100 + 50 * 50).squareRoot() }
        let outer = span.low + 2 * g.toe + with(span.room)
        let sLow = span.low - 2 * lead.high, sHigh = span.high - 2 * lead.low, all = sHigh - sLow, likely = (span.room * span.room + 2 * lead.room * lead.room).squareRoot()
        let inner = sHigh - (all - likely) / 2 - 2 * g.heel - with(likely)
        return (round50((outer + inner) / 4), round50((outer - inner) / 2), round50(wide.low + 2 * g.side + with(wide.room)))
    }
    static let chip = Goal(toe: 350, heel: -50, side: 0), tiny = Goal(toe: 200, heel: 0, side: 0), gull = Goal(toe: 350, heel: 350, side: 30), fine = Goal(toe: 350, heel: 350, side: -20), flat = Goal(toe: 300, heel: 0, side: -40)

    static func smd(_ n: String, _ x: Int, _ y: Int, _ w: Int, _ h: Int) -> Pad {
        // Round corners let the solder paste come off better
        Pad(n, .smd, at: Pt(x, y), w, h, corner: min(250_000, min(w, h) / 4 / 10_000 * 10_000))
    }
    static func wire(_ n: String, _ x: Int, _ y: Int, _ size: Int, _ hole: Int, long: Int? = nil, first: Bool = false) -> Pad { Pad(n, .through, at: Pt(x * 1000, y * 1000), size * 1000, (long ?? size) * 1000, corner: first ? 0 : size * 500, hole: hole * 1000) }

    // MARK: Print

    static let thin = 150_000
    /// The sides of a box, with gaps where pads are.
    static func box(_ b: Box, _ pads: [Pad]) -> [Stroke] {
        let c = b.corners
        return (0..<4).flatMap { cut(c[$0], c[($0 + 1) % 4], pads) }
    }
    static func cut(_ a: Pt, _ b: Pt, _ pads: [Pad]) -> [Stroke] {
        let free = 200_000 + thin / 2, level = a.y == b.y, lo = level ? min(a.x, b.x) : min(a.y, b.y), hi = level ? max(a.x, b.x) : max(a.y, b.y)
        var gaps: [(Int, Int)] = []
        for p in pads {
            let w = max(p.width, p.hole) / 2 + free, h = max(p.height, p.hole) / 2 + free
            if level ? abs(p.at.y - a.y) < h : abs(p.at.x - a.x) < w { gaps.append(level ? (p.at.x - w, p.at.x + w) : (p.at.y - h, p.at.y + h)) }
        }
        var out: [Stroke] = [], at = lo
        func add(_ u: Int, _ v: Int) { if v - u >= 200_000 { out.append(level ? Stroke(Pt(u, a.y), Pt(v, a.y), thin) : Stroke(Pt(a.x, u), Pt(a.x, v), thin)) } }
        for g in gaps.sorted(by: { $0.0 < $1.0 }) { add(at, min(g.0, hi)); at = max(at, g.1) }
        add(at, hi)
        return out
    }
    static func dot(_ x: Int, _ y: Int, _ size: Int = 400_000) -> Stroke { Stroke(Pt(x, y), Pt(x, y), size) }
    static func body(_ w: Int, _ h: Int) -> Box { Box(-w * 500, -h * 500, w * 500, h * 500) }

    // MARK: Chips

    static let chips: [Footprint] = [
        ("0402", "1005", Span(950, 1050), Span(100, 300), Span(450, 550), 1000, 500, 350, tiny), ("0603", "1608", Span(1500, 1700), Span(100, 500), Span(700, 900), 1600, 800, 450, chip),
        ("0805", "2012", Span(1800, 2200), Span(200, 700), Span(1100, 1400), 2000, 1250, 600, chip), ("1206", "3216", Span(3000, 3400), Span(250, 750), Span(1450, 1750), 3200, 1600, 600, chip),
    ].flatMap { inch, metric, l, t, w, long, wide, tall, goal -> [Footprint] in
        let p = land(l, t, w, goal), note = "\(metric) metric: body \(size(long)) × \(size(wide)) mm, ends \(size(Int(t.low))) to \(size(Int(t.high))) mm. \(check)"
        func make(_ id: String, _ title: String, _ a: String, _ b: String, mark: Bool) -> Footprint {
            let pads = [smd(a, -p.at, 0, p.length, p.width), smd(b, p.at, 0, p.length, p.width)], y = p.width / 2 + 275_000, x = p.at + p.length / 2
            var lines = [Stroke(Pt(mark ? -x : -p.at / 2, y), Pt(p.at / 2, y), thin), Stroke(Pt(mark ? -x : -p.at / 2, -y), Pt(p.at / 2, -y), thin)]
            // A bar beside the cathode
            if mark { let e = -x - 325_000; lines += [Stroke(Pt(e, -y), Pt(e, y), 250_000), Stroke(Pt(e, y), Pt(-x, y), thin), Stroke(Pt(e, -y), Pt(-x, -y), thin)] }
            return Footprint(id: id, title: title, note: note, pads: pads, lines: lines, body: body(long, wide), tall: tall * 1000)
        }
        return [make("chip-\(inch)", "Chip \(inch), resistor or capacitor", "1", "2", mark: false), make("diode-\(inch)", "Chip \(inch), LED or diode (K, A)", "K", "A", mark: true)]
    }
    static func size(_ um: Int) -> String { Lengths.text(um * 1000) }

    // MARK: Gull wings

    static let small: [Footprint] = {
        let a = land(Span(2100, 2640), Span(400, 600), Span(300, 510), gull)
        let three = [smd("1", -a.at, 950_000, a.length, a.width), smd("2", -a.at, -950_000, a.length, a.width), smd("3", a.at, 0, a.length, a.width)]
        let b = land(Span(2600, 3000), Span(300, 600), Span(300, 500), gull)
        func col(_ n: [String?], _ x: Int, up: Bool) -> [Pad] { n.enumerated().compactMap { i, s in s.map { smd($0, x, (up ? i - 1 : 1 - i) * 950_000, b.length, b.width) } } }
        let six = col(["1", "2", "3"], -b.at, up: false) + col(["4", "5", "6"], b.at, up: true), five = col(["1", "2", "3"], -b.at, up: false) + col(["4", nil, "5"], b.at, up: true)
        func mark(_ p: Pad) -> Stroke { dot(p.at.x - p.width / 2 - 450_000, p.at.y) }
        return [
            Footprint(id: "sot-23", title: "SOT-23", note: "TO-236: body 2.9 × 1.3 mm, over the leads 2.1 to 2.64 mm, pitch 0.95 mm. \(check)", pads: three, lines: box(body(1300, 2900), three) + [mark(three[0])], body: body(1300, 2900), tall: 1_100_000),
            Footprint(id: "sot-23-5", title: "SOT-23-5", note: "MO-178: body 2.9 × 1.6 mm, over the leads 2.6 to 3 mm, pitch 0.95 mm. \(check)", pads: five, lines: box(body(1600, 2900), five) + [mark(five[0])], body: body(1600, 2900), tall: 1_450_000),
            Footprint(id: "sot-23-6", title: "SOT-23-6", note: "MO-178: body 2.9 × 1.6 mm, over the leads 2.6 to 3 mm, pitch 0.95 mm. \(check)", pads: six, lines: box(body(1600, 2900), six) + [mark(six[0])], body: body(1600, 2900), tall: 1_450_000),
        ]
    }()
    /// Two columns: down on the left, up on the right.
    static func two(_ n: Int, _ pitch: Int, _ make: (Int, Int, Int) -> Pad) -> [Pad] {
        (0..<n).map { i in let row = i < n / 2 ? i : n - 1 - i; return make(i + 1, i < n / 2 ? -1 : 1, (n / 2 - 1) * pitch / 2 - row * pitch) }
    }
    static let rowsOfTwo: [Footprint] = {
        func make(_ id: String, _ title: String, _ std: String, _ n: Int, _ pitch: Int, _ span: Span, _ lead: Span, _ wide: Span, _ b: (Int, Int), _ tall: Int) -> Footprint {
            let l = land(span, lead, wide, gull), pads = two(n, pitch * 1000) { smd("\($0)", $1 * l.at, $2, l.length, l.width) }, r = body(b.0, b.1)
            return Footprint(id: id, title: title, note: "\(std): body \(size(b.0)) × \(size(b.1)) mm, over the leads \(size(Int(span.low))) to \(size(Int(span.high))) mm, pitch \(size(pitch)) mm. \(check)", pads: pads,
                             lines: box(r, pads) + [dot(-l.at - l.length / 2 - 450_000, pads[0].at.y)], body: r, tall: tall * 1000)
        }
        let lead = Span(400, 1270), wide = Span(310, 510), tLead = Span(450, 750), tWide = Span(190, 300)
        return [(8, 4900), (14, 8650), (16, 9900)].map { n, d in make("soic-\(n)", "SOIC-\(n), narrow", "MS-012", n, 1270, Span(5800, 6200), lead, wide, (3900, d), 1750) }
            + [(16, 10300), (18, 11550), (20, 12800), (24, 15400), (28, 17900)].map { n, d in make("soic-\(n)w", "SOIC-\(n), wide", "MS-013", n, 1270, Span(10000, 10650), lead, wide, (7500, d), 2650) }
            + [(8, 3000), (14, 5000), (16, 5000), (20, 6500), (24, 7800), (28, 9700)].map { n, d in make("tssop-\(n)", "TSSOP-\(n)", "MO-153", n, 650, Span(6200, 6600), tLead, tWide, (4400, d), 1200) }
    }()
    /// Four sides, to the left round, beginning at the upper left.
    static func four(_ n: Int, _ pitch: Int, _ l: (at: Int, length: Int, width: Int)) -> [Pad] {
        let k = n / 4
        return (0..<n).map { i in
            let s = i / k, along = (k - 1) * pitch / 2 - i % k * pitch
            return switch s { case 0: smd("\(i + 1)", -l.at, along, l.length, l.width); case 1: smd("\(i + 1)", -along, -l.at, l.width, l.length); case 2: smd("\(i + 1)", l.at, -along, l.length, l.width); default: smd("\(i + 1)", along, l.at, l.width, l.length) }
        }
    }
    static let fourSides: [Footprint] = {
        let q = [(32, 7000, 800), (44, 10000, 800), (48, 7000, 500), (64, 10000, 500), (100, 14000, 500)].map { n, b, pitch -> Footprint in
            let l = land(Span(Double(b) + 1800, Double(b) + 2200), Span(450, 750), pitch == 800 ? Span(300, 450) : Span(170, 270), pitch == 800 ? gull : fine), pads = four(n, pitch * 1000, l), r = body(b, b)
            return Footprint(id: "qfp-\(n)", title: "LQFP or TQFP-\(n), \(b / 1000) × \(b / 1000) mm", note: "MS-026: body \(size(b)) mm, over the leads \(size(b + 1800)) to \(size(b + 2200)) mm, pitch \(size(pitch)) mm. \(check)", pads: pads, lines: box(r, pads) + [dot(-l.at - l.length / 2 - 450_000, pads[0].at.y)], body: r, tall: 1_600_000)
        }
        let f = [(16, 3000, 1600), (20, 4000, 2500), (24, 4000, 2500), (32, 5000, 3400), (48, 7000, 5400)].map { n, b, middle -> Footprint in
            let l = land(Span(Double(b) - 100, Double(b) + 100), Span(300, 500), Span(180, 300), flat), r = body(b, b)
            var pads = four(n, 500_000, l)
            pads.append(Pad("\(n + 1)", .smd, at: .zero, middle * 1000, middle * 1000, corner: 0, paste: .windows))
            return Footprint(id: "qfn-\(n)", title: "QFN-\(n), \(b / 1000) × \(b / 1000) mm", note: "MO-220: body \(size(b)) mm, pitch 0.5 mm, contacts 0.3 to 0.5 mm. The pad in the middle is number \(n + 1); its size of \(size(middle)) mm differs from maker to maker. \(check)", pads: pads, lines: box(r, pads) + [dot(-l.at - l.length / 2 - 450_000, pads[0].at.y)], body: r, tall: 900_000)
        }
        return q + f
    }()

    // MARK: Wires through the board

    static let dips: [Footprint] = {
        var all: [Footprint] = []
        for (n, row) in [(6, 7620), (8, 7620), (14, 7620), (16, 7620), (18, 7620), (20, 7620), (24, 15240), (28, 15240), (40, 15240)] {
            let pads = two(n, 2_540_000) { i, side, y in Pad("\(i)", .through, at: Pt(side * row * 500, y), 1_600_000, 1_600_000, corner: i == 1 ? 0 : 800_000, hole: 800_000) }
            let b = body(row == 7620 ? 6350 : 13700, n / 2 * 2540 - 300)
            let print = Box(b.x0 + 100_000, b.y0, b.x1 - 100_000, b.y1)
            all.append(Footprint(id: "dip-\(n)", title: "DIP-\(n)", note: "MS-001 or MS-011: rows \(size(row)) mm apart, pitch 2.54 mm, legs up to 0.56 × 0.38 mm, hole 0.8 mm. \(check)", pads: pads, lines: box(print, pads) + [dot(b.x0 - 900_000, b.y1 + 300_000)], body: b, tall: 4_500_000))
        }
        // Three legs, seen from the top, the metal tab above
        let t = [wire("1", -2540, 0, 1900, 1200, long: 2500, first: true), wire("2", 0, 0, 1900, 1200, long: 2500), wire("3", 2540, 0, 1900, 1200, long: 2500)], tb = Box(-5_100_000, -1_500_000, 5_100_000, 3_200_000)
        all.append(Footprint(id: "to-220-3", title: "TO-220, 3 legs, standing", note: "TO-220AB: legs 2.54 mm apart, up to 1.02 × 0.61 mm, hole 1.2 mm. The metal tab is on the upper side and often connected to leg 2. \(check)", pads: t, lines: box(Box(tb.x0, -1_600_000, tb.x1, tb.y1), t) + cut(Pt(tb.x0, 1_900_000), Pt(tb.x1, 1_900_000), t) + [dot(-4_300_000, -2_200_000)], body: tb, tall: 19_000_000))
        let t2 = [wire("1", -2540, 0, 1900, 1200, long: 2500, first: true), wire("2", 2540, 0, 1900, 1200, long: 2500)]
        all.append(Footprint(id: "to-220-2", title: "TO-220, 2 legs, standing", note: "TO-220AC: legs 5.08 mm apart, up to 1.02 × 0.61 mm, hole 1.2 mm. The metal tab is on the upper side. \(check)", pads: t2, lines: box(Box(tb.x0, -1_600_000, tb.x1, tb.y1), t2) + cut(Pt(tb.x0, 1_900_000), Pt(tb.x1, 1_900_000), t2) + [dot(-4_300_000, -2_200_000)], body: tb, tall: 19_000_000))
        let s = [wire("1", -2540, 0, 1600, 800, first: true), wire("2", 0, 0, 1600, 800), wire("3", 2540, 0, 1600, 800)], sb = Box(-2_400_000, -1_300_000, 2_400_000, 2_300_000)
        all.append(Footprint(id: "to-92", title: "TO-92, legs spread to 2.54 mm", note: "TO-226: body 4.8 mm, legs up to 0.56 mm thick, bent to 2.54 mm. Which leg is which differs from type to type. The flat side is the lower one. \(check)", pads: s, lines: [Stroke(Pt(-1_900_000, -1_300_000), Pt(1_900_000, -1_300_000), thin)] + arc(.zero, 2_600_000, 25, 155) + [dot(-3_400_000, -1_300_000)], body: sb, tall: 5_000_000))
        return all
    }()
    static func arc(_ c: Pt, _ r: Int, _ from: Double, _ to: Double) -> [Stroke] {
        let a = from * .pi / 180, first = Pt(c.x + Int((Double(r) * cos(a)).rounded()), c.y + Int((Double(r) * sin(a)).rounded())), p = [first] + Geo.arc((Double(c.x), Double(c.y)), Double(r), from: a, sweep: (to - from) * .pi / 180, near: 20_000)
        return zip(p, p.dropFirst()).map { Stroke($0, $1, thin) }
    }
    static func ring(_ c: Pt, _ r: Int) -> [Stroke] { arc(c, r, 0, 360) }
    static let wired: [Footprint] = {
        func axial(_ id: String, _ title: String, _ note: String, _ names: (String, String), _ pitch: Int, _ pad: Int, _ hole: Int, _ b: (Int, Int), bar: Bool) -> Footprint {
            let p = [wire(names.0, -pitch / 2, 0, pad, hole, first: bar), wire(names.1, pitch / 2, 0, pad, hole)], r = body(b.0, b.1)
            return Footprint(id: id, title: title, note: "\(note) \(check)", pads: p, lines: box(r, p) + (bar ? [Stroke(Pt(r.x0 + 700_000, r.y0), Pt(r.x0 + 700_000, r.y1), 250_000)] : []), body: r, tall: b.1 * 1000)
        }
        func round(_ d: Int, _ pitch: Int, _ hole: Int, _ tall: Int) -> Footprint {
            let pad = pitch < 2500 ? 1400 : hole + 800, p = [wire("1", -pitch / 2, 0, pad, hole, first: true), wire("2", pitch / 2, 0, pad, hole)], r = d * 500 + 150_000, x = -r - 700_000
            return Footprint(id: "radial-\(d / 1000)", title: "Round capacitor, \(size(d)) mm", note: "Body \(size(d)) mm, legs \(size(pitch)) mm apart, hole \(size(hole)) mm. Leg 1 is plus. \(check)", pads: p, lines: ring(.zero, r) + [Stroke(Pt(x - 450_000, 0), Pt(x + 450_000, 0), thin), Stroke(Pt(x, -450_000), Pt(x, 450_000), thin)], body: body(d, d), tall: tall * 1000)
        }
        let led = [wire("K", -1270, 0, 1800, 900, first: true), wire("A", 1270, 0, 1800, 900)]
        return [
            axial("axial-0207", "Resistor with wires, 10.16 mm", "Body 6.3 × 2.5 mm (0207), wires 0.6 mm.", ("1", "2"), 10160, 1600, 800, (6300, 2500), bar: false),
            axial("do-41", "Diode with wires, DO-41 (K, A)", "DO-41: body up to 5.2 × 2.7 mm, wires up to 0.86 mm. K is the side with the ring.", ("K", "A"), 10160, 2000, 1100, (5200, 2700), bar: true),
            axial("do-35", "Diode with wires, DO-35 (K, A)", "DO-35: body up to 4 × 2 mm, wires up to 0.56 mm. K is the side with the ring.", ("K", "A"), 7620, 1600, 800, (4000, 2000), bar: true),
            { let p = [wire("1", -2540, 0, 1600, 800), wire("2", 2540, 0, 1600, 800)], r = body(7000, 2500); return Footprint(id: "disc-508", title: "Capacitor with wires, 5.08 mm", note: "Legs 5.08 mm apart, up to 0.6 mm thick, body up to 7 × 2.5 mm. \(check)", pads: p, lines: box(Box(r.x0, r.y0, r.x1, r.y1), p), body: r, tall: 7_000_000) }(),
            round(5000, 2000, 800, 11000), round(6300, 2500, 800, 11000), round(8000, 3500, 800, 12000), round(10000, 5000, 900, 16000),
            Footprint(id: "led-5", title: "LED, 5 mm (K, A)", note: "Body 5 mm, collar 5.8 mm, legs 2.54 mm apart, 0.5 mm square. K is the short leg at the flat side. \(check)", pads: led, lines: arc(.zero, 3_050_000, -145, 145) + [Stroke(Pt(-2_498_000, -1_749_000), Pt(-2_498_000, -1_200_000), thin), Stroke(Pt(-2_498_000, 1_200_000), Pt(-2_498_000, 1_749_000), thin)], body: body(5800, 5800), tall: 8_600_000),
        ]
    }()
    static let headers: [Footprint] = (1...20).map { header($0, 1) } + (2...20).map { header($0, 2) }
    private static func header(_ n: Int, _ rows: Int) -> Footprint {
        let h = (n - 1) * 1270
        let pads = (0..<n * rows).map { i in wire("\(i + 1)", rows == 1 ? 0 : i % 2 * 2540 - 1270, h - i / rows * 2540, 1700, 1000, first: i == 0) }, b = body(rows * 2540, n * 2540), print = b.grown(200_000)
        return Footprint(id: "pins-\(rows)x\(n)", title: rows == 1 ? "Pin header, \(n)" : "Pin header, 2 × \(n)", note: "Pitch 2.54 mm, pins 0.64 mm square, hole 1 mm." + (rows == 2 ? " Odd numbers on the left, even ones on the right." : "") + " \(check)", pads: pads, lines: box(print, pads) + [dot(print.x0 - 450_000, pads[0].at.y)], body: b, tall: 8_500_000)
    }
    static let terminals: [Footprint] = [(5000, "5"), (5080, "5.08"), (3500, "3.5")].flatMap { pitch, name in
        [2, 3, 4, 6, 8].map { n in
            let pads = (0..<n).map { wire("\($0 + 1)", (2 * $0 - n + 1) * pitch / 2, 0, pitch == 3500 ? 2200 : 2600, pitch == 3500 ? 1100 : 1300, first: $0 == 0) }, deep = pitch == 3500 ? 7000 : 8200, b = body(n * pitch + 200, deep)
            return Footprint(id: "screw-\(pitch)-\(n)", title: "Screw terminal \(name) mm, \(n)", note: "Pitch \(name) mm, pins up to \(pitch == 3500 ? "0.9" : "1.1") mm, body about \(size(deep)) mm deep. The wires come in at the lower side. Makers differ much. \(check)", pads: pads, lines: box(b, pads) + cut(Pt(b.x0, b.y0 + 1_200_000), Pt(b.x1, b.y0 + 1_200_000), pads) + [dot(b.x0 - 500_000, 0)], body: b, tall: 10_000_000)
        }
    }
    static let points: [Footprint] = [
        Footprint(id: "point-smd", title: "Test point, 1.5 mm", note: "A round pad for a probe, or for a wire that is soldered on.", pads: [Pad("1", .smd, at: .zero, 1_500_000, 1_500_000, corner: 750_000, paste: .none)], lines: [], body: body(1500, 1500), tall: 0),
        Footprint(id: "point-wire", title: "Hole for a wire, 1 mm", note: "Hole 1 mm, pad 2 mm. The user knows the wire.", pads: [wire("1", 0, 0, 2000, 1000)], lines: [], body: body(2000, 2000), tall: 0),
        Footprint(id: "point-wire-large", title: "Hole for a wire, 1.6 mm", note: "Hole 1.6 mm, pad 3.2 mm. The user knows the wire.", pads: [wire("1", 0, 0, 3200, 1600)], lines: [], body: body(3200, 3200), tall: 0),
    ]
    /// Holes for screws: free fit of the usual sizes.
    public static let screws: [(title: String, size: Int)] = [("M2", 2_200_000), ("M2.5", 2_700_000), ("M3", 3_200_000), ("M4", 4_300_000), ("M5", 5_300_000)]
}
