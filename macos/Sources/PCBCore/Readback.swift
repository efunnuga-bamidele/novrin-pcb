import Foundation

/// The files as they were read back from the ZIP.
public struct Package: Sendable {
    public enum Kind: Hashable, Sendable { case copper(Layer), mask(isBack: Bool), paste(isBack: Bool), print(isBack: Bool), outline }
    public struct Sheet: Sendable, Identifiable { public let name: String; public let kind: Kind; public let image: GerberImage; public var id: String { name } }
    public struct Drill: Sendable, Identifiable { public let name: String; public let isPlated: Bool; public let image: DrillImage; public var id: String { name } }
    public private(set) var sheets: [Sheet] = []
    public private(set) var drills: [Drill] = []
    public private(set) var texts: [(name: String, text: String)] = []

    /// Reads a ZIP this app has written.
    public init(_ zip: Data) throws(Trouble) {
        guard zip.count < 256 << 20, let files = Zip.read(zip) else { throw Trouble(.damaged, "This is not a ZIP this app has written, or it is damaged.") }
        guard files.reduce(0, { $0 + $1.data.count }) < 1 << 30 else { throw Trouble(.refused, "The files in it are too large.") }
        for f in files {
            do throws(GerberImage.Bad) {
                if f.name.hasSuffix(".drl") {
                    let d = try DrillImage(f.data)
                    drills.append(Drill(name: f.name, isPlated: d.function.hasPrefix("Plated"), image: d))
                } else if f.name.hasSuffix(".csv") || f.name.hasSuffix(".txt") {
                    guard let t = String(data: f.data, encoding: .utf8) else { throw .init("It is not plain text.") }
                    texts.append((f.name, t))
                } else {
                    let g = try GerberImage(f.data), w = g.function.split(separator: ",").map(String.init)
                    let kind: Kind
                    switch (w.first, w.last) {
                    case ("Copper", "Top"): kind = .copper(.top)
                    case ("Copper", "Bot"): kind = .copper(.bottom)
                    case ("Copper", "Inr"): kind = .copper(w[1] == "L2" ? .inner1 : .inner2)
                    case ("Soldermask", let s): kind = .mask(isBack: s == "Bot")
                    case ("Paste", let s): kind = .paste(isBack: s == "Bot")
                    case ("Legend", let s): kind = .print(isBack: s == "Bot")
                    case ("Profile", _): kind = .outline
                    default: throw .init("It does not say what it is for.")
                    }
                    sheets.append(Sheet(name: f.name, kind: kind, image: g))
                }
            } catch { throw Trouble(.damaged, "\(f.name): \(error.text)") }
        }
        guard !sheets.isEmpty else { throw Trouble(.damaged, "There are no Gerber files in it.") }
    }
    public func sheet(_ k: Kind) -> Sheet? { sheets.first { $0.kind == k } }
}

/// Compares the files with the board. It works out the places of pads and holes itself and uses nothing of the code that made the files or the check.
public struct Readback: Sendable {
    /// What is not as on the board.
    public private(set) var wrong: [String] = []
    /// Nets whose pads do not hang together, and pads of two nets that do.
    public private(set) var open: Set<String> = [], short: Set<Set<String>> = []
    public private(set) var layers: [Layer: Rows] = [:]

    private struct Spot { let part, number, net: String; let x, y, cos, sin: Double; let pad: Pad; let isBack: Bool }

    /// Nil when stopped.
    public init?(_ b: Board, _ p: Package, isStopped: () -> Bool = { false }) {
        var wrong: [String] = []
        func say(_ s: String) { if wrong.count < 20 { wrong.append(s) } }
        // Pads from the board, worked out here
        var spots: [Spot] = [], pins: [Int: [(pin: String, net: String)]] = [:]
        for n in b.nets { for q in n.pins { pins[q.part, default: []].append((q.pin, n.name)) } }
        for part in b.parts where !part.isOff {
            guard let f = b.footprints.first(where: { $0.id == part.footprint }) else { continue }
            var nets: [String: String] = [:]
            for q in pins[part.id] ?? [] { nets[Texts.key(part.pins[q.pin] ?? q.pin)] = q.net }
            let a = Double(part.angle) / 10 * Double.pi / 180, c = cos(a), s = sin(a)
            for d in f.pads {
                let x = part.isBack ? -Double(d.at.x) : Double(d.at.x), y = Double(d.at.y)
                spots.append(Spot(part: part.name, number: d.number, net: d.kind == .bare ? "" : nets[Texts.key(d.number)] ?? "\u{1}\(part.name) \(d.number)", x: Double(part.at.x) + x * c - y * s, y: Double(part.at.y) + x * s + y * c, cos: c, sin: s, pad: d, isBack: part.isBack))
            }
        }
        func near(_ a: Pt, _ s: Spot) -> Bool { abs(Double(a.x) - s.x) < 2 && abs(Double(a.y) - s.y) < 2 }
        let copper: [Layer] = b.layers == 1 ? [.bottom] : b.layers == 2 ? [.top, .bottom] : [.top, .inner1, .inner2, .bottom]

        // Holes
        struct Bore { let x, y, u, v: Double; let size: Int; let isPlated: Bool }
        var bores: [Bore] = spots.filter { $0.pad.kind != .smd }.map { Bore(x: $0.x, y: $0.y, u: $0.x, v: $0.y, size: $0.pad.hole, isPlated: $0.pad.kind == .through && b.layers > 1) }
        bores += b.vias.map { Bore(x: Double($0.at.x), y: Double($0.at.y), u: Double($0.at.x), v: Double($0.at.y), size: $0.hole, isPlated: true) }
        bores += b.holes.map { Bore(x: Double($0.a.x), y: Double($0.a.y), u: Double($0.b.x), v: Double($0.b.y), size: $0.size, isPlated: false) }
        for isPlated in [true, false] {
            let have = p.drills.filter { $0.isPlated == isPlated }.flatMap(\.image.holes), want = bores.filter { $0.isPlated == isPlated }
            if have.count != want.count { say("\(have.count) holes instead of \(want.count) in the drill file for \(isPlated ? "plated" : "bare") holes.") }
            let grid = Grid(have.map { Box($0.a, $0.b) })
            var used = Set<Int>()
            for w in want {
                var hit: Int?
                grid.each(Box(Pt(Int(w.x), Int(w.y)), Pt(Int(w.u), Int(w.v))).grown(2)) { i in let h = have[i]; if hit == nil, !used.contains(i), h.size == w.size, abs(Double(h.a.x) - w.x) < 2, abs(Double(h.a.y) - w.y) < 2, abs(Double(h.b.x) - w.u) < 2, abs(Double(h.b.y) - w.v) < 2 { hit = i } }
                if let hit { used.insert(hit) } else { say("A hole of \(Lengths.text(w.size)) mm at \(Lengths.text(Int(w.x))), \(Lengths.text(Int(w.y))) is not in the drill files.") }
            }
        }

        // Pads on copper, mask and paste
        func inside(_ o: GerberImage.Op, _ x: Double, _ y: Double) -> Bool {
            o.shapes.contains { s in
                switch s {
                case .disc(let c, let r): return hypot(x - Double(c.x), y - Double(c.y)) <= r
                case .line(let a, let e, let r):
                    let dx = Double(e.x - a.x), dy = Double(e.y - a.y), l = dx * dx + dy * dy, t = l == 0 ? 0 : min(1, max(0, ((x - Double(a.x)) * dx + (y - Double(a.y)) * dy) / l))
                    return hypot(x - Double(a.x) - t * dx, y - Double(a.y) - t * dy) <= r
                case .poly(let q):
                    var i = false
                    for k in q.indices { let u = q[k], v = q[(k + 1) % q.count]; if (Double(u.y) > y) != (Double(v.y) > y), x < Double(u.x) + (y - Double(u.y)) / Double(v.y - u.y) * Double(v.x - u.x) { i.toggle() } }
                    return i
                }
            }
        }
        /// The shape reaches exactly to the sides of the pad and to its round corners.
        func fits(_ o: GerberImage.Op, _ s: Spot, more: Double) -> Bool {
            let w = Double(s.pad.width) / 2 + more, h = Double(s.pad.height) / 2 + more, r = Double(s.pad.corner) + more, k = 1 - 0.5.squareRoot()
            for (sx, sy) in [(1.0, 0.0), (-1, 0), (0, 1), (0, -1), (1, 1), (1, -1), (-1, 1), (-1, -1)] {
                for d in [-1500.0, 1500] {
                    let e = sx != 0 && sy != 0 ? d * 0.5.squareRoot() - r * k : d, x = sx * (w + e), y = sy * (h + e)
                    if inside(o, s.x + x * s.cos - y * s.sin, s.y + x * s.sin + y * s.cos) != (d < 0) { return false }
                }
            }
            return true
        }
        func pads(_ image: GerberImage, _ want: [Spot], _ vias: [(Pt, Double)], _ more: Double, _ where_: String, named: Bool) {
            let ops = image.ops.filter { $0.kind == .flash && $0.isDark }, grid = Grid(ops.map { Box($0.a, $0.a) })
            if ops.count != want.count + vias.count { say("\(where_): \(ops.count) pads instead of \(want.count + vias.count).") }
            var used = Set<Int>()
            for s in want {
                var hit: Int?
                grid.each(Box(Pt(Int(s.x), Int(s.y)), Pt(Int(s.x), Int(s.y))).grown(2)) { i in if hit == nil, !used.contains(i), near(ops[i].a, s), !named || (ops[i].part == s.part && ops[i].pin == s.number && ops[i].net == (s.net.first == "\u{1}" ? "N/C" : s.net)), fits(ops[i], s, more: more) { hit = i } }
                if let hit { used.insert(hit) } else { say("\(where_): \(s.part) pad \(s.number) is not as on the board.") }
            }
            for (v, r) in vias {
                var hit: Int?
                grid.each(Box(v, v)) { i in if hit == nil, !used.contains(i), case .disc(_, let q)? = ops[i].shapes.first, ops[i].shapes.count == 1, abs(q - r) < 1 { hit = i } }
                if let hit { used.insert(hit) } else { say("\(where_): a via at \(Lengths.text(v.x)), \(Lengths.text(v.y)) is not as on the board.") }
            }
        }
        let real = spots.filter { $0.pad.kind != .bare }
        for l in copper {
            if isStopped() { return nil }
            guard let sheet = p.sheet(.copper(l)) else { say("The file for the copper of \(l.title) is missing."); continue }
            pads(sheet.image, real.filter { $0.pad.kind == .through || ($0.isBack ? .bottom : .top) == l }, b.vias.map { ($0.at, Double($0.size) / 2) }, 0, l.title, named: true)
            // Every track, as often as it is on the board
            var lines: [[Int]: Int] = [:]
            func key(_ a: Pt, _ e: Pt, _ w: Int) -> [Int] { (a.x, a.y) <= (e.x, e.y) ? [a.x, a.y, e.x, e.y, w] : [e.x, e.y, a.x, a.y, w] }
            for o in sheet.image.ops where o.kind != .region { if o.kind == .draw { lines[key(o.a, o.b, o.width), default: 0] += 1 } }
            for t in b.tracks where t.layer == l && t.a != t.b { let k = key(t.a, t.b, t.width); if let n = lines[k], n > 0 { lines[k] = n - 1 } else { say("\(l.title): a track at \(Lengths.text(t.a.x)), \(Lengths.text(t.a.y)) is missing.") } }
        }
        for isBack in [false, true] {
            let side: Layer = isBack ? .bottom : .top, name = isBack ? "Bottom" : "Top"
            let here = real.filter { ($0.pad.kind == .through && (b.layers > 1 || isBack)) || ($0.pad.kind == .smd && $0.isBack == isBack && copper.contains(side)) }
            if copper.contains(side) {
                guard let m = p.sheet(.mask(isBack: isBack)) else { say("The mask of the \(name) is missing."); continue }
                if !m.image.isNegative { say("The mask of the \(name) is not marked as openings.") }
                pads(m.image, here, b.opensVias ? b.vias.map { ($0.at, Double($0.size) / 2 + Double(b.rules.mask)) } : [], Double(b.rules.mask), "Mask \(name)", named: false)
            }
            // Paste: the whole pad, or four windows in it
            let paste = here.filter { $0.pad.kind == .smd }.flatMap { s -> [Spot] in
                switch s.pad.paste {
                case .none: return []
                case .full: return [s]
                case .windows:
                    return [(-1.0, -1.0), (-1, 1), (1, -1), (1, 1)].map { u, v in
                        var d = s.pad
                        let x = u * Double(d.width / 4) * (s.isBack ? -1 : 1), y = v * Double(d.height / 4)
                        d.width = d.width * 2 / 5 / 2 * 2; d.height = d.height * 2 / 5 / 2 * 2; d.corner = 0
                        return Spot(part: s.part, number: s.number, net: s.net, x: s.x + x * s.cos - y * s.sin, y: s.y + x * s.sin + y * s.cos, cos: s.cos, sin: s.sin, pad: d, isBack: s.isBack)
                    }
                }
            }
            if let s = p.sheet(.paste(isBack: isBack)) { pads(s.image, paste, [], 0, "Paste \(name)", named: false) } else if !paste.isEmpty { say("The paste of the \(name) is missing.") }
        }
        // The print, line by line
        let ink = Print(b, Copper(b))
        for isBack in [false, true] {
            var want: [[Int]: Int] = [:]
            func key(_ a: Pt, _ e: Pt, _ w: Int) -> [Int] { (a.x, a.y) <= (e.x, e.y) ? [a.x, a.y, e.x, e.y, w] : [e.x, e.y, a.x, a.y, w] }
            for l in isBack ? ink.bottom : ink.top { want[key(l.stroke.a, l.stroke.b, l.stroke.width), default: 0] += 1 }
            for o in p.sheet(.print(isBack: isBack))?.image.ops ?? [] {
                var w = o.width
                if o.kind == .flash, case .disc(_, let r)? = o.shapes.first { w = Int((2 * r).rounded()) }
                want[key(o.a, o.b, w), default: 0] -= 1
            }
            if want.contains(where: { $0.value != 0 }) { say("The print of the \(isBack ? "Bottom" : "Top") is not as on the board.") }
        }
        for t in Self.lists(b, p) { say(t) }
        // The outline, line by line
        var edges: Set<[Int]> = []
        func edge(_ a: Pt, _ e: Pt) -> [Int] { (a.x, a.y) < (e.x, e.y) ? [a.x, a.y, e.x, e.y] : [e.x, e.y, a.x, a.y] }
        for q in [b.outline] + b.cutouts.map(\.points) { for i in q.indices { edges.insert(edge(q[i], q[(i + 1) % q.count])) } }
        let drawn = p.sheet(.outline)?.image.ops ?? []
        if drawn.isEmpty || Set(drawn.map { edge($0.a, $0.b) }) != edges || drawn.contains(where: { $0.kind != .draw }) { say("The outline is not as on the board.") }

        // What hangs together
        let step = min(10_000, max(4000, b.rules.clearance / 5))
        for l in copper {
            guard let s = p.sheet(.copper(l)) else { continue }
            guard let r = Rows(s.image, step: step, isStopped: isStopped) else { return nil }
            layers[l] = r
        }
        var base: [Layer: Int] = [:], total = 0
        for l in copper { base[l] = total; total += (layers[l]?.pieces ?? 0) }
        var up = Array(0..<total)
        func root(_ i: Int) -> Int { var i = i; while up[i] != i { up[i] = up[up[i]]; i = up[i] }; return i }
        func piece(_ l: Layer, _ q: Pt) -> Int? { layers[l]?.piece(at: q).map { $0 + base[l]! } }
        for h in p.drills.filter(\.isPlated).flatMap(\.image.holes) {
            let all = copper.map { piece($0, h.a) }
            if all.contains(nil) { say("A plated hole at \(Lengths.text(h.a.x)), \(Lengths.text(h.a.y)) has no copper on a layer.") }
            let have = all.compactMap { $0 }
            for x in have.dropFirst() { up[root(x)] = root(have[0]) }
        }
        var ofNet: [String: Set<Int>] = [:], ofPiece: [Int: Set<String>] = [:]
        for s in real {
            for l in copper where s.pad.kind == .through || (s.isBack ? .bottom : .top) == l {
                guard let q = piece(l, Pt(Int(s.x.rounded()), Int(s.y.rounded()))) else { say("\(l.title): no copper at \(s.part) pad \(s.number)."); continue }
                ofNet[s.net, default: []].insert(root(q)); ofPiece[root(q), default: []].insert(s.net)
            }
        }
        open = Set(ofNet.filter { $0.key.first != "\u{1}" && $0.value.count > 1 }.keys)
        for (_, n) in ofPiece where n.count > 1 { let s = n.sorted(); for i in s.indices { for k in s.indices where k > i { short.insert([s[i], s[k]]) } } }
        let legs = real.filter { $0.pad.kind == .through }, legGrid = Grid(legs.map { Box(Pt(Int($0.x), Int($0.y)), Pt(Int($0.x), Int($0.y))) })
        func isLeg(_ q: Pt) -> Bool { var hit = false; legGrid.each(Box(q, q).grown(2)) { if near(q, legs[$0]) { hit = true } }; return hit }
        // Bare holes must not meet copper; the holes of pads on a board with one layer are meant to
        for h in p.drills.filter({ !$0.isPlated }).flatMap(\.image.holes) where !(b.layers == 1 && isLeg(h.a)) {
            let r = Double(h.size) / 2
            for q in [h.a, h.b] { for k in 0..<24 { let a = Double(k) * Double.pi / 12, e = Pt(q.x + Int(r * cos(a)), q.y + Int(r * sin(a))); if copper.contains(where: { piece($0, e) != nil }) { say("A bare hole at \(Lengths.text(h.a.x)), \(Lengths.text(h.a.y)) cuts copper."); break } } }
        }
        self.wrong = wrong
    }
    /// Reads a table as a table program would.
    static func table(_ s: String) -> [[String]] {
        var rows: [[String]] = [], row: [String] = [], cell = "", isQuoted = false, wasQuote = false
        for u in s.unicodeScalars {
            if isQuoted { if u == "\"" { isQuoted = false; wasQuote = true } else { cell.unicodeScalars.append(u) }; continue }
            switch u {
            case "\"": if wasQuote { cell += "\"" }; isQuoted = true
            case ",": row.append(cell); cell = ""
            case "\r": break
            case "\n": rows.append(row + [cell]); row = []; cell = ""
            default: cell.unicodeScalars.append(u)
            }
            wasQuote = false
        }
        return rows
    }
    /// The two lists, compared with the board.
    static func lists(_ b: Board, _ p: Package) -> [String] {
        // The mark that keeps a table program from taking a name for a formula
        func plain(_ s: String) -> String { let c = Array(s.prefix(2)); return c.count == 2 && c[0] == "'" && "=@+-".contains(c[1]) ? String(s.dropFirst()) : s }
        func same(_ x: [[String]], _ y: [[String]]) -> Bool { let f = { (r: [[String]]) in r.map { $0.map { Texts.visible($0) }.joined(separator: "\u{1}") }.sorted() }; return f(x) == f(y) }
        func number(_ s: String, _ k: Double) -> String { Double(s).map { String(Int(($0 * k).rounded())) } ?? "?" }
        let titles = Dictionary(b.footprints.map { ($0.id, $0.title) }) { a, _ in a }, used = b.parts.filter { !$0.isOff && $0.footprint.map { titles[$0] != nil } == true }
        var out: [String] = []
        if let t = p.texts.first(where: { $0.name.hasSuffix("-placing-list.csv") }) {
            let have = table(t.text).dropFirst().map { r in r.count == 9 ? [plain(r[0]), plain(r[1]), plain(r[2]), number(r[3], 1e6), number(r[4], 1e6), r[5], number(r[6], 10), number(r[7], 10)] : r }
            let want = used.map { q in [q.name, q.value, titles[q.footprint!]!, String(q.at.x), String(q.at.y), q.isBack ? "Bottom" : "Top", String(q.angle), String(q.isBack ? (3600 - q.angle) % 3600 : q.angle)] }
            if !same(have.map { $0.map { $0 } }, want.map { $0.enumerated().map { $0.offset < 3 ? plain($0.element) : $0.element } }) { out.append("The placing list is not as on the board.") }
        } else { out.append("The placing list is missing.") }
        if let t = p.texts.first(where: { $0.name.hasSuffix("-part-list.csv") }) {
            func words(_ s: String) -> String { s.split(separator: " ").sorted().joined(separator: " ") }
            let have = table(t.text).dropFirst().map { r in r.count == 5 ? [words(plain(r[0])), r[1], plain(r[2]), plain(r[3]), plain(r[4])] : r }
            let want = Dictionary(grouping: used) { [$0.value, titles[$0.footprint!]!, $0.order] }.map { k, v in [words(plain(v.map(\.name).sorted(by: Texts.before).map(Texts.visible).joined(separator: " "))), String(v.count)] + k.map(plain) }
            if !same(have, want) { out.append("The part list is not as on the board.") }
        } else { out.append("The part list is missing.") }
        return out
    }
    /// Names of pads without a net, for people.
    public static func word(_ n: String) -> String { n.first == "\u{1}" ? String(n.dropFirst()) + " (no net)" : n }
}
