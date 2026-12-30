import Foundation

extension Board {
    static let mostParts = 20_000, mostTracks = 200_000, mostAreas = 2000, mostPoints = 20_000, mostNets = 100_000, mostPins = 400_000, mostFootprints = 2000, mostPads = 2000
    /// Together, for all parts that are placed; a small file could ask for many millions.
    static let mostPlaced = 200_000, mostInk = 1_000_000, mostCorners = 400_000

    /// Why this board could not be read again; nil when all is in order. Asked before a change is accepted and after a file was read.
    public func problem() -> String? {
        func place(_ p: Pt) -> Bool { abs(p.x) <= Lengths.farthest && abs(p.y) <= Lengths.farthest }
        func size(_ v: Int, _ r: ClosedRange<Int>) -> Bool { r.contains(v) && v % 2 == 0 }
        func word(_ s: String) -> Bool { s.utf8.count <= Texts.longest && !Texts.hasHidden(s) }
        func poly(_ p: [Pt]) -> Bool { p.count <= Board.mostPoints && p.allSatisfy(place) }
        let small = 2...100 * mm
        guard [1, 2, 4].contains(layers) else { return "the number of layers" }
        guard (100_000...10 * mm).contains(thickness) else { return "the thickness" }
        guard [title, revision, date].allSatisfy(word) else { return "a title" }
        for f in Rules.fields where !f.range.contains(rules[keyPath: f.path]) { return "the rule “\(f.title)”" }
        guard rules.width % 2 == 0 else { return "the thinnest track" }
        guard !classes.isEmpty, classes.count <= 200, Set(classes.map(\.name)).count == classes.count, classes[0].name == NetClass.standard else { return "the classes" }
        for c in classes { guard word(c.name), !c.name.isEmpty, (50_000...20 * mm).contains(c.clearance), size(c.width, 50_000...20 * mm), size(c.via, 200_000...10 * mm), size(c.viaHole, 100_000...6 * mm) else { return "the class \(c.name)" } }
        guard poly(outline) else { return "the outline" }
        guard parts.count <= Board.mostParts, tracks.count <= Board.mostTracks, vias.count <= Board.mostTracks, zones.count <= Board.mostAreas, keepouts.count <= Board.mostAreas, cutouts.count <= Board.mostAreas, holes.count <= Board.mostParts, notes.count <= Board.mostParts, lines.count <= Board.mostTracks, nets.count <= Board.mostNets, footprints.count <= Board.mostFootprints else { return "the number of things" }
        var ids: Set<Int> = []
        func fresh(_ i: Int) -> Bool { i > 0 && i < nextID && ids.insert(i).inserted }
        guard nextID <= 1 << 50 else { return "the numbers" }
        let groups = Set(classes.map(\.name)), prints = Set(footprints.map(\.id))
        guard prints.count == footprints.count else { return "a footprint that is there twice" }
        for f in footprints {
            guard word(f.id), !f.id.isEmpty, word(f.title), word(f.note), f.pads.count <= Board.mostPads, f.lines.count <= Board.mostPoints, place(Pt(f.body.x0, f.body.y0)), place(Pt(f.body.x1, f.body.y1)), f.body.x0 <= f.body.x1, f.body.y0 <= f.body.y1, (0...100 * mm).contains(f.tall) else { return "the footprint \(f.title)" }
            for p in f.pads {
                guard word(p.number), place(p.at), p.kind == .bare || !Texts.key(p.number).isEmpty else { return "a pad of \(f.title)" }
                guard p.kind == .smd ? p.hole == 0 : size(p.hole, 100_000...50 * mm) else { return "a hole of \(f.title)" }
                guard p.kind == .bare || (size(p.width, small) && size(p.height, small) && p.corner >= 0 && 2 * p.corner <= min(p.width, p.height)) else { return "a pad of \(f.title)" }
            }
            guard f.lines.allSatisfy({ place($0.a) && place($0.b) && size($0.width, small) }) else { return "a line of \(f.title)" }
        }
        for p in parts {
            guard fresh(p.id), word(p.name), word(p.value), word(p.order), word(p.kind), word(p.wish), place(p.at), (0..<3600).contains(p.angle), place(p.nameAt), p.footprint.map(prints.contains) ?? true, p.pins.count <= 5000, p.pins.allSatisfy({ word($0.key) && word($0.value) }) else { return "the part \(p.name)" }
            // Pads and holes stay in the range where all sums are exact
            guard abs(p.at.x) + abs(p.at.y) <= 2 * Lengths.farthest else { return "the part \(p.name)" }
        }
        var names: Set<String> = [], known: Set<Int> = [0], all = 0
        for n in nets { guard fresh(n.id), word(n.name), !Texts.name(n.name).isEmpty, names.insert(Texts.name(n.name)).inserted, groups.contains(n.group), n.pins.allSatisfy({ word($0.pin) }) else { return "the net \(n.name)" }; known.insert(n.id); all += n.pins.count }
        guard all <= Board.mostPins else { return "the number of pins" }
        for t in tracks { guard fresh(t.id), known.contains(t.net), place(t.a), place(t.b), t.a != t.b, size(t.width, small) else { return "a track" } }
        for v in vias { guard fresh(v.id), known.contains(v.net), place(v.at), size(v.size, small), size(v.hole, small) else { return "a via" } }
        for z in zones { guard fresh(z.id), known.contains(z.net), poly(z.points), z.points.count > 2, (0...20 * mm).contains(z.clearance), size(z.least, 50_000...20 * mm), size(z.spoke, 50_000...20 * mm), (0...20 * mm).contains(z.spokeGap) else { return "an area" } }
        for k in keepouts { guard fresh(k.id), poly(k.points), k.points.count > 2 else { return "a keep-out area" } }
        for c in cutouts { guard fresh(c.id), poly(c.points), c.points.count > 2 else { return "a cut-out" } }
        for h in holes { guard fresh(h.id), place(h.a), place(h.b), size(h.size, small) else { return "a hole" } }
        let sizes = Dictionary(footprints.map { ($0.id, ($0.pads.count, $0.lines.count)) }) { a, _ in a }
        var pads = 0, ink = lines.count + 6 * notes.reduce(0) { $0 + $1.text.utf8.count }
        for p in parts { ink += 6 * ((p.showsName ? p.name.utf8.count : 0) + (p.showsValue ? p.value.utf8.count : 0)); if let s = p.footprint.flatMap({ sizes[$0] }) { pads += s.0; ink += s.1 } }
        guard pads <= Board.mostPlaced else { return "the number of pads" }
        guard ink <= Board.mostInk else { return "the number of lines on the print" }
        guard zones.reduce(0, { $0 + $1.points.count }) + keepouts.reduce(0, { $0 + $1.points.count }) + cutouts.reduce(0, { $0 + $1.points.count }) <= Board.mostCorners else { return "the number of corners" }
        for n in notes { guard fresh(n.id), word(n.text), place(n.at), (0..<3600).contains(n.angle), (200_000...50 * mm).contains(n.height), size(n.width, small) else { return "a text" } }
        for l in lines { guard fresh(l.id), place(l.a), place(l.b), size(l.width, small) else { return "a line" } }
        return nil
    }
}

/// The documented JSON of a board, see docs/design.md. One line for each thing; lengths are whole nanometres.
public enum FileFormat {
    public static let word = "novrin-pcb", version = 1, ending = "npcb"
    static let largest = 64 << 20

    // MARK: Writing

    private struct Out {
        var f: [String] = []
        mutating func text(_ k: String, _ v: String, unless: String? = "") { if v != unless { f.append("\"\(k)\":\(JSON.quote(v))") } }
        mutating func int(_ k: String, _ v: Int, unless: Int? = nil) { if v != unless { f.append("\"\(k)\":\(v)") } }
        mutating func yes(_ k: String, _ v: Bool) { if v { f.append("\"\(k)\":true") } }
        mutating func pt(_ k: String, _ p: Pt) { f.append("\"\(k)\":[\(p.x),\(p.y)]") }
        mutating func pts(_ k: String, _ p: [Pt]) { f.append("\"\(k)\":[" + p.map { "\($0.x),\($0.y)" }.joined(separator: ",") + "]") }
        mutating func raw(_ k: String, _ v: String) { f.append("\"\(k)\":\(v)") }
        var object: String { "{" + f.joined(separator: ",") + "}" }
    }
    private static func row(_ make: (inout Out) -> Void) -> String { var o = Out(); make(&o); return o.object }
    static func strokes(_ s: [Stroke]) -> String { "[" + s.map { "[\($0.a.x),\($0.a.y),\($0.b.x),\($0.b.y),\($0.width)]" }.joined(separator: ",") + "]" }

    public static func write(_ b: Board) -> Data {
        var top = Out()
        top.text("format", word); top.int("version", version)
        top.text("title", b.title); top.text("revision", b.revision); top.text("date", b.date)
        top.int("layers", b.layers); top.int("thickness", b.thickness); top.yes("opensVias", b.opensVias); top.int("nextID", b.nextID)
        top.raw("rules", row { o in for f in Rules.fields { o.int(f.key, b.rules[keyPath: f.path]) } })
        top.pts("outline", b.outline)
        func list<T>(_ k: String, _ all: [T], _ make: (inout Out, T) -> Void) { top.raw(k, all.isEmpty ? "[]" : "[\n" + all.map { t in "  " + row { make(&$0, t) } }.joined(separator: ",\n") + "\n]") }
        list("classes", b.classes) { o, c in o.text("name", c.name); o.int("clearance", c.clearance); o.int("width", c.width); o.int("via", c.via); o.int("viaHole", c.viaHole) }
        list("cutouts", b.cutouts) { o, c in o.int("id", c.id); o.pts("points", c.points) }
        list("holes", b.holes) { o, h in o.int("id", h.id); o.pt("a", h.a); if h.b != h.a { o.pt("b", h.b) }; o.int("size", h.size) }
        list("footprints", b.footprints) { o, f in
            o.text("id", f.id, unless: nil); o.text("title", f.title); o.text("note", f.note); o.yes("compared", f.isCompared); o.int("tall", f.tall); o.pts("body", [Pt(f.body.x0, f.body.y0), Pt(f.body.x1, f.body.y1)])
            o.raw("pads", "[" + f.pads.map { p in row { q in
                q.text("number", p.number); q.text("kind", p.kind.rawValue); q.pt("at", p.at); q.int("width", p.width); q.int("height", p.height); q.int("corner", p.corner, unless: 0); q.int("hole", p.hole, unless: 0); q.text("paste", p.paste.rawValue, unless: "full")
            } }.joined(separator: ",") + "]")
            o.raw("lines", strokes(f.lines))
        }
        list("parts", b.parts) { o, p in
            o.int("id", p.id); o.text("name", p.name); o.text("value", p.value); o.text("order", p.order); o.text("kind", p.kind); if let f = p.footprint { o.text("footprint", f, unless: nil) }
            o.text("wish", p.wish); o.pt("at", p.at); o.int("angle", p.angle, unless: 0); o.yes("back", p.isBack); o.yes("locked", p.isLocked); o.yes("off", p.isOff)
            if !p.pins.isEmpty { o.raw("pins", "{" + p.pins.sorted { $0.key < $1.key }.map { "\(JSON.quote($0.key)):\(JSON.quote($0.value))" }.joined(separator: ",") + "}") }
            o.yes("hidesName", !p.showsName); o.yes("showsValue", p.showsValue); o.pt("nameAt", p.nameAt); o.yes("nameUpright", p.isNameUpright)
        }
        list("nets", b.nets) { o, n in o.int("id", n.id); o.text("name", n.name); o.text("class", n.group, unless: NetClass.standard); o.raw("pins", "[" + n.pins.map { "[\($0.part),\(JSON.quote($0.pin))]" }.joined(separator: ",") + "]") }
        list("tracks", b.tracks) { o, t in o.int("id", t.id); o.int("net", t.net); o.text("layer", t.layer.word); o.pt("a", t.a); o.pt("b", t.b); o.int("width", t.width) }
        list("vias", b.vias) { o, v in o.int("id", v.id); o.int("net", v.net); o.pt("at", v.at); o.int("size", v.size); o.int("hole", v.hole) }
        list("areas", b.zones) { o, z in o.int("id", z.id); o.int("net", z.net); o.text("layer", z.layer.word); o.int("clearance", z.clearance); o.int("least", z.least); o.yes("spokes", z.hasSpokes); o.int("spoke", z.spoke); o.int("spokeGap", z.spokeGap); o.pts("points", z.points) }
        list("keepouts", b.keepouts) { o, k in o.int("id", k.id); if let l = k.layer { o.text("layer", l.word) }; o.pts("points", k.points) }
        list("texts", b.notes) { o, n in o.int("id", n.id); o.text("text", n.text); o.pt("at", n.at); o.int("angle", n.angle, unless: 0); o.int("height", n.height); o.int("width", n.width); o.yes("back", n.isBack) }
        list("lines", b.lines) { o, l in o.int("id", l.id); o.pt("a", l.a); o.pt("b", l.b); o.int("width", l.width); o.yes("back", l.isBack) }
        return Data(("{\n" + top.f.joined(separator: ",\n") + "\n}\n").utf8)
    }

    // MARK: Reading

    /// Every field is asked for once; what is left over is unknown, and then nothing is read.
    private final class In {
        var f: [String: JSON]
        let title: String
        init(_ j: JSON, _ title: String) throws(Trouble) { guard case .object(let o) = j else { throw In.bad(title) }; f = o; self.title = title }
        static func bad(_ s: String) -> Trouble { Trouble(.damaged, "The file is damaged or was changed by hand: \(s) is wrong. The file was not changed.") }
        func whole(_ j: JSON) throws(Trouble) -> Int { guard case .number(let d) = j, d == d.rounded(), abs(d) < 9e15 else { throw In.bad(title) }; return Int(d) }
        func int(_ k: String, or: Int? = nil) throws(Trouble) -> Int { guard let v = f.removeValue(forKey: k) else { if let or { return or }; throw In.bad(title) }; return try whole(v) }
        func text(_ k: String, or: String = "") throws(Trouble) -> String { guard let v = f.removeValue(forKey: k) else { return or }; guard case .text(let s) = v else { throw In.bad(title) }; return s }
        func yes(_ k: String) throws(Trouble) -> Bool { guard let v = f.removeValue(forKey: k) else { return false }; guard case .bool(let b) = v else { throw In.bad(title) }; return b }
        func list(_ k: String, most: Int) throws(Trouble) -> [JSON] { guard case .list(let l)? = f.removeValue(forKey: k), l.count <= most else { throw In.bad(title) }; return l }
        func pts(_ k: String) throws(Trouble) -> [Pt] {
            let l = try list(k, most: 2 * Board.mostPoints)
            guard l.count % 2 == 0 else { throw In.bad(title) }
            var out: [Pt] = []
            out.reserveCapacity(l.count / 2)
            for i in stride(from: 0, to: l.count, by: 2) { out.append(Pt(try whole(l[i]), try whole(l[i + 1]))) }
            return out
        }
        func pt(_ k: String) throws(Trouble) -> Pt { let p = try pts(k); guard p.count == 1 else { throw In.bad(title) }; return p[0] }
        func layer() throws(Trouble) -> Layer { guard let l = Layer(word: try text("layer")) else { throw In.bad(title) }; return l }
        func done() throws(Trouble) { if let k = f.keys.min() { throw Trouble(.damaged, "The file has something this version does not know: “\(k.prefix(40))” in \(title). The file was not changed.") } }
    }

    public static func read(_ data: Data) throws(Trouble) -> Board {
        guard data.count <= largest else { throw Trouble(.damaged, "The file is too big for a board.") }
        guard let json = try? JSON.read(data) else { throw Trouble(.damaged, data.isEmpty ? "The file is empty." : "The file is damaged, or it is not a board. It was not changed.") }
        guard case .object(let head) = json, case .text(word)? = head["format"] else { throw Trouble(.notOurs, "This is not a board of Novrin PCB.") }
        let t = try In(json, "the head")
        _ = try t.text("format")
        let v = try t.int("version")
        guard v >= 1 else { throw In.bad("the version") }
        guard v == version else { throw Trouble(.newer, "The board was made with a newer version of Novrin PCB. Update the app to open it. The file was not changed.") }
        var b = Board()
        b.title = try t.text("title"); b.revision = try t.text("revision"); b.date = try t.text("date")
        b.layers = try t.int("layers"); b.thickness = try t.int("thickness"); b.opensVias = try t.yes("opensVias"); b.nextID = try t.int("nextID")
        guard let rules = t.f.removeValue(forKey: "rules") else { throw In.bad("the list of rules") }
        let r = try In(rules, "the rules")
        for f in Rules.fields { b.rules[keyPath: f.path] = try r.int(f.key) }
        try r.done()
        b.outline = try t.pts("outline")
        func list<T>(_ k: String, _ name: String, _ most: Int, _ make: (In) throws(Trouble) -> T) throws(Trouble) -> [T] {
            var out: [T] = []
            for (i, j) in try t.list(k, most: most).enumerated() { let n = try In(j, "\(name) \(i + 1)"); out.append(try make(n)); try n.done() }
            return out
        }
        b.classes = try list("classes", "class", 200) { n throws(Trouble) in var c = NetClass(try n.text("name")); c.clearance = try n.int("clearance"); c.width = try n.int("width"); c.via = try n.int("via"); c.viaHole = try n.int("viaHole"); return c }
        b.cutouts = try list("cutouts", "cut-out", Board.mostAreas) { n throws(Trouble) in Cutout(id: try n.int("id"), try n.pts("points")) }
        b.holes = try list("holes", "hole", Board.mostParts) { n throws(Trouble) in let a = try n.pt("a"); return Hole(id: try n.int("id"), a, n.f["b"] == nil ? a : try n.pt("b"), size: try n.int("size")) }
        b.footprints = try list("footprints", "footprint", Board.mostFootprints) { n throws(Trouble) in
            let q = try n.pts("body")
            guard q.count == 2 else { throw In.bad(n.title) }
            var pads: [Pad] = [], lines: [Stroke] = []
            for j in try n.list("pads", most: Board.mostPads) {
                let p = try In(j, "a pad of \(n.title)")
                guard let kind = Pad.Kind(rawValue: try p.text("kind")), let paste = Pad.Paste(rawValue: try p.text("paste", or: "full")) else { throw In.bad(p.title) }
                pads.append(Pad(try p.text("number"), kind, at: try p.pt("at"), try p.int("width"), try p.int("height"), corner: try p.int("corner", or: 0), hole: try p.int("hole", or: 0), paste: paste))
                try p.done()
            }
            for j in try n.list("lines", most: Board.mostPoints) { guard case .list(let l) = j, l.count == 5 else { throw In.bad(n.title) }; lines.append(Stroke(Pt(try n.whole(l[0]), try n.whole(l[1])), Pt(try n.whole(l[2]), try n.whole(l[3])), try n.whole(l[4]))) }
            var f = Footprint(id: try n.text("id"), title: try n.text("title"), note: try n.text("note"), pads: pads, lines: lines, body: Box(q[0].x, q[0].y, q[1].x, q[1].y), tall: try n.int("tall"))
            f.isCompared = try n.yes("compared")
            return f
        }
        b.parts = try list("parts", "part", Board.mostParts) { n throws(Trouble) in
            var p = Part(id: try n.int("id"), name: try n.text("name"), at: try n.pt("at"))
            p.value = try n.text("value"); p.order = try n.text("order"); p.kind = try n.text("kind"); p.footprint = n.f["footprint"] == nil ? nil : try n.text("footprint"); p.wish = try n.text("wish")
            p.angle = try n.int("angle", or: 0); p.isBack = try n.yes("back"); p.isLocked = try n.yes("locked"); p.isOff = try n.yes("off")
            if let m = n.f.removeValue(forKey: "pins") { guard case .object(let o) = m else { throw In.bad(n.title) }; for (k, v) in o { guard case .text(let s) = v else { throw In.bad(n.title) }; p.pins[k] = s } }
            p.showsName = !(try n.yes("hidesName")); p.showsValue = try n.yes("showsValue"); p.nameAt = try n.pt("nameAt"); p.isNameUpright = try n.yes("nameUpright")
            return p
        }
        b.nets = try list("nets", "net", Board.mostNets) { n throws(Trouble) in
            var pins: [Net.Pin] = []
            for j in try n.list("pins", most: Board.mostPins) { guard case .list(let l) = j, l.count == 2, case .text(let s) = l[1] else { throw In.bad(n.title) }; pins.append(Net.Pin(try n.whole(l[0]), s)) }
            return Net(id: try n.int("id"), name: try n.text("name"), group: try n.text("class", or: NetClass.standard), pins: pins)
        }
        b.tracks = try list("tracks", "track", Board.mostTracks) { n throws(Trouble) in Track(id: try n.int("id"), net: try n.int("net"), layer: try n.layer(), try n.pt("a"), try n.pt("b"), width: try n.int("width")) }
        b.vias = try list("vias", "via", Board.mostTracks) { n throws(Trouble) in Via(id: try n.int("id"), net: try n.int("net"), at: try n.pt("at"), size: try n.int("size"), hole: try n.int("hole")) }
        b.zones = try list("areas", "area", Board.mostAreas) { n throws(Trouble) in
            var z = Zone(id: try n.int("id"), net: try n.int("net"), layer: try n.layer(), try n.pts("points"))
            z.clearance = try n.int("clearance"); z.least = try n.int("least"); z.hasSpokes = try n.yes("spokes"); z.spoke = try n.int("spoke"); z.spokeGap = try n.int("spokeGap")
            return z
        }
        b.keepouts = try list("keepouts", "keep-out area", Board.mostAreas) { n throws(Trouble) in Keepout(id: try n.int("id"), try n.pts("points"), layer: n.f["layer"] == nil ? nil : try n.layer()) }
        b.notes = try list("texts", "text", Board.mostParts) { n throws(Trouble) in var x = Note(id: try n.int("id"), try n.text("text"), at: try n.pt("at")); x.angle = try n.int("angle", or: 0); x.height = try n.int("height"); x.width = try n.int("width"); x.isBack = try n.yes("back"); return x }
        b.lines = try list("lines", "line", Board.mostTracks) { n throws(Trouble) in var l = Rule(id: try n.int("id"), try n.pt("a"), try n.pt("b")); l.width = try n.int("width"); l.isBack = try n.yes("back"); return l }
        try t.done()
        if let p = b.problem() { throw In.bad(p) }
        return b
    }
}
