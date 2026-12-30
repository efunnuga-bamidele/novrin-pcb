import Foundation

/// Outlines from DXF, and the board as DXF. Millimetres, y goes up in both.
public enum DXF {
    public struct Shapes: Sendable, Equatable {
        public var outline: [Pt] = []
        public var cutouts: [[Pt]] = []
        public var holes: [(Pt, Int)] = []
        /// What was not taken over, in words.
        public var notes: [String] = []
        public static func == (a: Shapes, b: Shapes) -> Bool { a.outline == b.outline && a.cutouts == b.cutouts && a.holes.elementsEqual(b.holes, by: ==) && a.notes == b.notes }
    }
    static let largest = 64 << 20

    /// The largest closed line is the outline, circles in it are holes, other closed lines are cut-outs.
    public static func read(_ data: Data) throws(Trouble) -> Shapes {
        let wrong = Trouble(.damaged, "This is not a DXF drawing in text form, or it is damaged.")
        guard data.count <= largest else { throw Trouble(.refused, "The drawing is too large.") }
        guard !data.starts(with: Data("AutoCAD Binary".utf8)) else { throw Trouble(.refused, "This is a binary DXF. Save it as a text DXF first.") }
        var out = Shapes(), codes: [Int] = [], values: [Substring] = []
        let text = String(decoding: data, as: UTF8.self).replacingOccurrences(of: "\r\n", with: "\n").replacingOccurrences(of: "\r", with: "\n"), lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var i = 0
        while i + 1 < lines.count {
            guard let c = Int(lines[i].trimmingCharacters(in: .whitespaces)) else { throw wrong }
            codes.append(c); values.append(lines[i + 1]); i += 2
        }
        func word(_ k: Int) -> String { values[k].trimmingCharacters(in: .whitespaces) }
        guard codes.indices.contains(where: { codes[$0] == 0 && word($0) == "SECTION" }) else { throw wrong }
        // Unit
        var unit = 1.0
        if let k = codes.indices.first(where: { codes[$0] == 9 && word($0) == "$INSUNITS" }), k + 1 < codes.count {
            switch Int(word(k + 1)) {
            case 1: unit = 25.4
            case 4: break
            case 5: unit = 10
            case 6: unit = 1000
            case 13: unit = 0.001
            case 0: out.notes.append("The drawing names no unit. It was read in millimetres: compare the size.")
            default: throw Trouble(.refused, "The drawing has a unit that is not known here.")
            }
        } else { out.notes.append("The drawing names no unit. It was read in millimetres: compare the size.") }
        guard let s = codes.indices.first(where: { codes[$0] == 2 && word($0) == "ENTITIES" }) else { throw Trouble(.refused, "There is nothing drawn in this file.") }

        typealias P = (x: Double, y: Double)
        func nm(_ p: P) throws(Trouble) -> Pt { let x = p.x * unit * 1e6, y = p.y * unit * 1e6; guard abs(x) <= Double(Lengths.farthest), abs(y) <= Double(Lengths.farthest) else { throw Trouble(.refused, "The drawing reaches farther than \(Lengths.farthest / mm) mm from its zero. Move it nearer to the zero, and compare its unit.") }; return Pt(Int(x.rounded()), Int(y.rounded())) }
        var open: [[Pt]] = [], closed: [[Pt]] = [], left: [String: Int] = [:], total = 0
        func bulged(_ p: [(P, Double)], closed isClosed: Bool) throws(Trouble) -> [Pt] {
            guard let f = p.first else { return [] }
            var o = [try nm(f.0)]
            for i in 0..<(isClosed ? p.count : p.count - 1) {
                let (a, b) = p[i], e = p[(i + 1) % p.count].0
                if abs(b) > 1e-7, abs(b) < 1000, a.x != e.x || a.y != e.y {
                    // A bulge is the tangent of a quarter of the angle
                    let sweep = 4 * atan(b), dx = e.x - a.x, dy = e.y - a.y, k = (1 - b * b) / (4 * b), c = P((a.x + e.x) / 2 - dy * k, (a.y + e.y) / 2 + dx * k), r = hypot(a.x - c.x, a.y - c.y)
                    let u = unit * 1e6
                    var q = Geo.arc((c.x * u, c.y * u), r * u, from: atan2(a.y - c.y, a.x - c.x), sweep: sweep)
                    q[q.count - 1] = try nm(e)
                    guard q.allSatisfy({ abs($0.x) <= Lengths.farthest && abs($0.y) <= Lengths.farthest }) else { throw Trouble(.refused, "An arc in the drawing is too large.") }
                    o += q
                } else { o.append(try nm(e)) }
                guard o.count < 200_000 else { throw Trouble(.refused, "The drawing has too many points.") }
            }
            return o
        }
        var k = s + 1, poly: [(P, Double)]?, polyClosed = false, polyFlip = 1.0
        while k < codes.count {
            guard codes[k] == 0 else { k += 1; continue }
            let kind = word(k)
            if kind == "ENDSEC" || kind == "EOF" { break }
            var n = k + 1
            while n < codes.count, codes[n] != 0 { n += 1 }
            let at = k + 1..<n
            func num(_ c: Int) throws(Trouble) -> Double? { guard let i = at.first(where: { codes[$0] == c }) else { return nil }; guard let v = Double(word(i)), v.isFinite else { throw wrong }; return v }
            func need(_ c: Int) throws(Trouble) -> Double { guard let v = try num(c) else { throw wrong }; return v }
            func flags() throws(Trouble) -> Int { let v = try num(70) ?? 0; guard abs(v) < 1e6 else { throw wrong }; return Int(v) }
            let flip = (try num(230) ?? 1) < 0 ? -1.0 : 1.0
            total += 1
            guard total < 50_000 else { throw Trouble(.refused, "The drawing has too many things in it for an outline.") }
            switch kind {
            case "LINE": open.append([try nm((try need(10), try need(20))), try nm((try need(11), try need(21)))])
            case "CIRCLE":
                let r = try need(40)
                guard r > 0, r * unit <= 500 else { throw wrong }
                let d = Int((r * unit * 1e6).rounded()) * 2
                guard d > 0 else { throw wrong }
                out.holes.append((try nm((flip * (try need(10)), try need(20))), d))
            case "ARC":
                let c = P(flip * (try need(10)), try need(20)), r = try need(40)
                guard r > 0, r < 1e6 else { throw wrong }
                var a = try need(50) * .pi / 180, e = try need(51) * .pi / 180
                if flip < 0 { (a, e) = (.pi - e, .pi - a) }
                var w = (e - a).truncatingRemainder(dividingBy: 2 * .pi); if w <= 0 { w += 2 * .pi }
                let u = unit * 1e6, first = try nm((c.x + r * cos(a), c.y + r * sin(a)))
                _ = try nm((c.x + r * cos(a + w), c.y + r * sin(a + w)))
                open.append([first] + Geo.arc((c.x * u, c.y * u), r * u, from: a, sweep: w))
            case "LWPOLYLINE":
                var p: [(P, Double)] = []
                for i in at { guard [10, 20, 42].contains(codes[i]) else { continue }; guard let v = Double(word(i)), v.isFinite else { throw wrong }; if codes[i] == 10 { p.append(((flip * v, 0), 0)) } else if !p.isEmpty { if codes[i] == 20 { p[p.count - 1].0.y = v } else { p[p.count - 1].1 = flip * v } } }
                let isClosed = (try flags() & 1) == 1, q = try bulged(p, closed: isClosed)
                if isClosed { closed.append(q) } else if q.count > 1 { open.append(q) }
            case "POLYLINE":
                poly = []; polyClosed = (try flags() & 1) == 1; polyFlip = flip
                if try flags() & 0x58 != 0 { left["surface", default: 0] += 1; poly = nil }
            case "VERTEX": if poly != nil { poly!.append(((polyFlip * (try need(10)), try need(20)), polyFlip * (try num(42) ?? 0))) }
            case "SEQEND": if let p = poly { let q = try bulged(p, closed: polyClosed); if polyClosed { closed.append(q) } else if q.count > 1 { open.append(q) } }; poly = nil
            default: left[kind.prefix(20).lowercased(), default: 0] += 1
            }
            k = n
        }
        // Lines whose ends meet within 10 µm belong together
        let near = 10_000
        var ends: [(Pt, Int)] = [], used = [Bool](repeating: false, count: open.count)
        for (i, l) in open.enumerated() { ends.append((l[0], i)); ends.append((l[l.count - 1], i)) }
        let grid = Grid(ends.map { Box($0.0, $0.0) })
        for i in open.indices where !used[i] {
            used[i] = true
            var l = open[i]
            for _ in 0..<2 {
                while true {
                    var next: (Int, Bool)?
                    let e = l[l.count - 1]
                    grid.each(Box(e, e).grown(near)) { q in let j = ends[q].1; if next == nil, !used[j] { next = (j, q % 2 == 0) } }
                    guard let (j, isStart) = next else { break }
                    used[j] = true
                    l += (isStart ? open[j] : open[j].reversed()).dropFirst()
                }
                l.reverse()
            }
            if l.count > 2, l[0].distance(l[l.count - 1]) <= Double(near) { closed.append(Array(l.dropLast())) } else { out.notes.append("A line that is not closed was left out, near \(Lengths.text(l[0].x)), \(Lengths.text(l[0].y)).") }
        }
        var loops = closed.map(Geo.tidy).filter { $0.count > 2 }
        guard loops.allSatisfy({ $0.count <= Board.mostPoints }) else { throw Trouble(.refused, "The outline has too many points.") }
        if loops.isEmpty, let big = out.holes.indices.max(by: { out.holes[$0].1 < out.holes[$1].1 }) {
            // A round board
            let (c, d) = out.holes.remove(at: big)
            loops = [Geo.tidy(Geo.arc((Double(c.x), Double(c.y)), Double(d) / 2, from: 0, sweep: 2 * .pi))]
        }
        guard let big = loops.indices.max(by: { abs(Geo.area2(loops[$0])) < abs(Geo.area2(loops[$1])) }) else { throw Trouble(.refused, "There is no closed line in this drawing, so there is no outline to take.") }
        out.outline = loops.remove(at: big)
        for l in loops { if l != out.outline { out.cutouts.append(l) } else { out.notes.append("The outline is there twice; one was taken.") } }
        out.outline = Geo.area2(out.outline) < 0 ? out.outline.reversed() : out.outline
        if out.notes.count > 20 { out.notes = out.notes.prefix(20) + ["And \(out.notes.count - 20) more."] }
        out.notes += left.sorted { $0.key < $1.key }.map { "Left out: \($0.value) × \($0.key)." }
        return out
    }

    public static func write(_ b: Board, _ c: Copper, _ f: Fill) -> Data {
        var out = ""
        func put(_ c: Int, _ s: String) { out += "\(c)\r\n\(s)\r\n" }
        func put(_ c: Int, _ v: Int) { let s = Lengths.text(v); put(c, s.contains(".") ? s : s + ".0") }
        func put(_ c: Int, _ p: Pt) { put(c, p.x); put(c + 10, p.y); put(c + 20, 0) }
        let layers = ["OUTLINE": 7, "HOLES": 1, "BODIES": 3, "NAMES": 2, "COPPER_TOP": 30, "COPPER_INNER1": 4, "COPPER_INNER2": 6, "COPPER_BOTTOM": 5, "PRINT_TOP": 8, "PRINT_BOTTOM": 9]
        put(999, "Novrin PCB. Millimetres, seen from the top. For looking and for the case, not for making the board.")
        put(0, "SECTION"); put(2, "HEADER"); put(9, "$ACADVER"); put(1, "AC1009"); put(9, "$INSUNITS"); put(70, "4"); put(0, "ENDSEC")
        put(0, "SECTION"); put(2, "TABLES")
        put(0, "TABLE"); put(2, "LTYPE"); put(70, "1"); put(0, "LTYPE"); put(2, "CONTINUOUS"); put(70, "0"); put(3, "Solid line"); put(72, "65"); put(73, "0"); put(40, 0); put(0, "ENDTAB")
        put(0, "TABLE"); put(2, "LAYER"); put(70, "\(layers.count)")
        for (n, c) in layers.sorted(by: { $0.key < $1.key }) { put(0, "LAYER"); put(2, n); put(70, "0"); put(62, "\(c)"); put(6, "CONTINUOUS") }
        put(0, "ENDTAB"); put(0, "ENDSEC"); put(0, "SECTION"); put(2, "ENTITIES")
        func line(_ p: [Pt], _ l: String, closed: Bool, width: Int = 0) {
            put(0, "POLYLINE"); put(8, l); put(66, "1"); put(10, Pt.zero); put(70, closed ? "1" : "0")
            if width > 0 { put(40, width); put(41, width) }
            for q in p { put(0, "VERTEX"); put(8, l); put(10, q) }
            put(0, "SEQEND"); put(8, l)
        }
        for p in [b.outline] + b.cutouts.map(\.points) where p.count > 2 { line(p, "OUTLINE", closed: true) }
        for d in c.drills { if d.blob.core.count == 1 { put(0, "CIRCLE"); put(8, "HOLES"); put(10, d.blob.core[0]); put(40, d.blob.r) } else { line(d.blob.around(0), "HOLES", closed: true) } }
        for p in b.parts { if let f = p.footprint.flatMap({ c.footprints[$0] }), !p.isOff { line(f.body.corners.map { p.place($0) }, "BODIES", closed: true); put(0, "TEXT"); put(8, "NAMES"); put(10, p.at); put(40, mm); put(1, safe(p.name)) } }
        let names = ["COPPER_TOP", "COPPER_INNER1", "COPPER_INNER2", "COPPER_BOTTOM"]
        for i in c.items { for l in b.copper where i.layers & l.bit != 0 { if i.isTrack, i.blob.core.count == 2 { line(i.blob.core, names[l.rawValue], closed: false, width: 2 * i.blob.r) } else { line(i.blob.around(0, rough: 2000), names[l.rawValue], closed: true) } } }
        for z in f.zones { for a in z.pieces { for q in [a.outer] + a.holes { line(q, names[z.layer.rawValue], closed: true, width: 2 * a.r) } } }
        let ink = Print(b, c)
        for (s, n) in [(ink.top, "PRINT_TOP"), (ink.bottom, "PRINT_BOTTOM")] { for l in s { line([l.stroke.a, l.stroke.b], n, closed: false, width: l.stroke.width) } }
        put(0, "ENDSEC"); put(0, "EOF")
        return Data(out.utf8)
    }
    static func safe(_ s: String) -> String {
        s.utf16.map { u in u == 94 ? "^ " : u == 37 ? "%%%" : u < 32 || u == 127 ? " " : u < 127 ? String(UnicodeScalar(UInt8(u))) : "\\U+" + String(format: "%04X", Int(u)) }.joined()
    }
}
