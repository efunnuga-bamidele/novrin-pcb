import Foundation

/// Parts and connections from a circuit diagram.
public struct Circuit: Sendable, Equatable {
    public struct Item: Sendable, Equatable { public var name, value, order, kind, wish: String; public var pins: [String] }
    public struct Line: Sendable, Equatable {
        public var name: String
        /// Made up here because the diagram gives none.
        public var isMadeUp: Bool
        public var pins: [Pin]
    }
    public struct Pin: Sendable, Hashable { public var part, pin: String; public init(_ part: String, _ pin: String) { self.part = part; self.pin = pin } }
    public var title = ""
    public var items: [Item] = []
    public var lines: [Line] = []
    static let largest = 64 << 20

    public static func read(_ data: Data) throws(Trouble) -> Circuit {
        guard data.count <= largest else { throw Trouble(.refused, "The file is too large.") }
        let first = data.first { ![32, 9, 10, 13].contains($0) }
        if first == UInt8(ascii: "(") { return try KiCadNet.read(data) }
        if first == UInt8(ascii: "{") { return try Diagram.read(data) }
        throw Trouble(.notOurs, "This is neither a drawing of Novrin Schematic nor a KiCad netlist.")
    }
    /// Common to both: nothing twice, and names for nets that have none.
    mutating func finish() throws(Trouble) {
        var names: Set<String> = []
        for i in items where !names.insert(Texts.key(i.name)).inserted { throw Trouble(.refused, "Two parts are called \(i.name). Give them different names in the diagram, then read it again.") }
        var used = Set(lines.filter { !$0.isMadeUp }.map { Texts.name($0.name) }), seen: Set<Pin> = []
        for i in lines.indices {
            lines[i].pins.sort { $0.part != $1.part ? Texts.before($0.part, $1.part) : Texts.before($0.pin, $1.pin) }
            for p in lines[i].pins {
                guard names.contains(Texts.key(p.part)) else { throw Trouble(.refused, "A connection goes to \(p.part), which is not in the list of parts.") }
                guard seen.insert(Pin(Texts.key(p.part), Texts.key(p.pin))).inserted else { throw Trouble(.refused, "\(p.part) pin \(p.pin) is in two connections.") }
            }
            if lines[i].isMadeUp, let p = lines[i].pins.first {
                var n = "\(p.part)-\(p.pin)", k = 2
                while !used.insert(Texts.name(n)).inserted { n = "\(p.part)-\(p.pin) (\(k))"; k += 1 }
                lines[i].name = n
            }
        }
        items.sort { Texts.before($0.name, $1.name) }
        lines.sort { Texts.before($0.name, $1.name) }
    }
}

/// Reads the drawings of Novrin Schematic and works out their connections, by the rule of that app: what touches is connected, except two lines that cross without a dot; equal names connect everywhere.
enum Diagram {
    struct Kind { let title: String; let role: Character; let pins: [(id: String, number: String, tip: Pt, root: Pt)] }
    static let kinds: [String: Kind] = {
        var all: [String: Kind] = [:]
        for l in DiagramSymbols.table.split(separator: "\n") {
            let f = l.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
            all[f[0]] = Kind(title: f[1], role: f[2].first!, pins: f[3].split(separator: " ").map { p in
                let q = p.split(separator: ",").map(String.init), n = q[2...].map { Int($0)! }
                return (q[0], q[1], Pt(n[0], n[1]), Pt(n[2], n[3]))
            })
        }
        return all
    }()

    struct Placed { let kind: Kind; let name, value, order: String; let numbers: [String]; let ends: [(Pt, Pt)] }
    struct Sheet { var parts: [Placed] = []; var wires: [[Pt]] = []; var labels: [(String, Pt)] = [] }

    static func read(_ data: Data) throws(Trouble) -> Circuit {
        func bad(_ s: String) -> Trouble { Trouble(.damaged, "The diagram cannot be read: \(s).") }
        guard let json = try? JSON.read(data), case .object(let top) = json else { throw bad("it is not whole") }
        guard case .text("novrin-schematic")? = top["format"] else { throw Trouble(.notOurs, "This is not a drawing of Novrin Schematic.") }
        guard case .number(let v)? = top["version"], v >= 1 else { throw bad("it has no version") }
        guard v == 1 else { throw Trouble(.newer, "This diagram was made with a newer version of Novrin Schematic. Update Novrin PCB to read it.") }
        func only(_ o: [String: JSON], _ keys: Set<String>) throws(Trouble) { if let k = o.keys.filter({ !keys.contains($0) }).min() { throw bad("“\(k.prefix(40))” is not known") } }
        func text(_ o: [String: JSON], _ k: String) throws(Trouble) -> String { switch o[k] { case nil: return ""; case .text(let t)? where t.utf8.count <= 100_000: return t; default: throw bad("“\(k)” is wrong") } }
        func list(_ o: [String: JSON], _ k: String) throws(Trouble) -> [JSON] { switch o[k] { case nil: return []; case .list(let l)? where l.count <= 50_000: return l; default: throw bad("“\(k)” is wrong") } }
        func whole(_ j: JSON?) throws(Trouble) -> Int { guard case .number(let d)? = j, d == d.rounded(), abs(d) <= 5000 else { throw bad("a place is wrong") }; return Int(d) }
        func yes(_ j: JSON?) throws(Trouble) -> Bool { switch j { case nil: return false; case .bool(let b)?: return b; default: throw bad("a yes or no is wrong") } }
        func object(_ j: JSON) throws(Trouble) -> [String: JSON] { guard case .object(let o) = j else { throw bad("an entry is wrong") }; return o }
        try only(top, ["format", "version", "titleBlock", "pages"])
        var c = Circuit(), sheets: [Sheet] = []
        if case .object(let t)? = top["titleBlock"] { c.title = Texts.line(try text(t, "title")) }
        for p in try list(top, "pages") {
            let o = try object(p)
            try only(o, ["name", "paper", "upright", "parts", "wires", "labels", "notes"])
            var s = Sheet()
            for j in try list(o, "parts") {
                let q = try object(j)
                try only(q, ["symbol", "x", "y", "name", "value", "order", "turn", "mirrored", "pins", "open", "text"])
                let word = try text(q, "symbol")
                guard let kind = kinds[word] else { throw bad("the symbol “\(word.prefix(60))” is not known to this version") }
                let at = Pt(try whole(q["x"]), try whole(q["y"])), turn = q["turn"] == nil ? 0 : try whole(q["turn"]), isMirrored = try yes(q["mirrored"])
                guard [0, 90, 180, 270].contains(turn) else { throw bad("a turn is wrong") }
                // Mirrored left to right, then quarter turns clockwise; y goes down here
                func place(_ p: Pt) -> Pt {
                    let x = isMirrored ? -p.x : p.x, y = p.y
                    return at + (turn == 0 ? Pt(x, y) : turn == 90 ? Pt(-y, x) : turn == 180 ? Pt(-x, -y) : Pt(y, -x))
                }
                var printed: [String: JSON] = [:]
                if let n = q["pins"] { printed = try object(n); try only(printed, Set(kind.pins.map(\.id))) }
                var numbers: [String] = []
                for d in kind.pins { let n = printed[d.id] == nil ? d.number : Texts.key(try text(printed, d.id)); numbers.append(n.isEmpty ? d.id : Texts.key(n)) }
                // The same number twice says nothing; the id does
                let twice = Set(numbers.filter { n in numbers.count { $0 == n } > 1 })
                numbers = zip(kind.pins, numbers).map { twice.contains($1) ? Texts.key($0.id) : $1 }
                guard Set(numbers).count == numbers.count else { throw Trouble(.refused, "\(try text(q, "name")) has two pins with one number. Give them different numbers in the diagram.") }
                let name = try text(q, "name")
                guard !Texts.hasHidden(name) else { throw bad("a name has hidden signs") }
                s.parts.append(Placed(kind: kind, name: name, value: Texts.line(try text(q, "value")), order: Texts.line(try text(q, "order")), numbers: numbers, ends: kind.pins.map { (place($0.tip), place($0.root)) }))
            }
            for j in try list(o, "wires") {
                guard case .list(let l) = j, l.count >= 2, l.count <= 50_000 else { throw bad("a line is wrong") }
                var w: [Pt] = []
                for q in l { guard case .list(let xy) = q, xy.count == 2 else { throw bad("a line is wrong") }; w.append(Pt(try whole(xy[0]), try whole(xy[1]))) }
                guard zip(w, w.dropFirst()).allSatisfy({ ($0.x == $1.x) != ($0.y == $1.y) }) else { throw bad("a line is slanted") }
                s.wires.append(w)
            }
            for j in try list(o, "labels") { let q = try object(j); try only(q, ["name", "x", "y", "side"]); s.labels.append((try text(q, "name"), Pt(try whole(q["x"]), try whole(q["y"])))) }
            sheets.append(s)
        }
        try connect(sheets, &c)
        try c.finish()
        return c
    }

    private static func connect(_ sheets: [Sheet], _ c: inout Circuit) throws(Trouble) {
        // Every line of every page, and which part or wire it belongs to
        struct Seg { let a, b: Pt; let page: Int }
        var segs: [Seg] = [], wires: [Range<Int>] = [], leads: [[Range<Int>]] = []
        for (n, s) in sheets.enumerated() {
            for w in s.wires { let k = segs.count; for (p, q) in zip(w, w.dropFirst()) { segs.append(Seg(a: min(p, q), b: max(p, q), page: n)) }; wires.append(k..<segs.count) }
            leads.append(s.parts.map { p in let k = segs.count; for e in p.ends { segs.append(Seg(a: min(e.0, e.1), b: max(e.0, e.1), page: n)) }; return k..<segs.count })
        }
        guard segs.count < 2_000_000 else { throw Trouble(.refused, "The diagram is too large.") }
        var u = Union(segs.count)
        for w in wires { for i in w.dropFirst() { u.join(w.lowerBound, i) } }
        var named: [String: Int] = [:], names: [(Int, String, Bool)] = []
        func name(_ s: String, _ seg: Int, isLabel: Bool) { let k = Texts.name(s); guard !k.isEmpty else { return }; if let o = named[k] { u.join(o, seg) } else { named[k] = seg }; names.append((seg, k, isLabel)) }
        for (n, s) in sheets.enumerated() {
            let mine = segs.indices.filter { segs[$0].page == n }, grid = Grid(mine.map { Box(segs[$0].a, segs[$0].b) })
            func through(_ p: Pt) -> [Int] { grid.near(Box(p, p)).map { mine[$0] } }
            var work = 0
            for p in Set(mine.flatMap { [segs[$0].a, segs[$0].b] } + s.labels.map(\.1)) {
                let here = through(p)
                work += here.count
                guard work < 50_000_000 else { throw Trouble(.refused, "The diagram has too many lines on each other.") }
                for i in here.dropFirst() { u.join(here[0], i) }
            }
            for l in s.labels { if let i = through(l.1).first { name(l.0, i, isLabel: true) } }
            for (i, p) in s.parts.enumerated() where p.kind.role == "s" { name(p.name, leads[n][i].lowerBound, isLabel: false) }
        }
        // Contacts belong to the device of the same name
        var at: [String: Int] = [:], isDevice: [Bool] = [], pins: [Int: [Circuit.Pin]] = [:]
        let order = sheets.enumerated().flatMap { n, s in s.parts.indices.map { (n, $0) } }.filter { sheets[$0.0].parts[$0.1].kind.role != "s" }.sorted { a, b in (sheets[a.0].parts[a.1].kind.role == "c" ? 1 : 0) < (sheets[b.0].parts[b.1].kind.role == "c" ? 1 : 0) }
        for (n, i) in order {
            let p = sheets[n].parts[i], k = Texts.name(p.name)
            guard !k.isEmpty else { throw Trouble(.refused, "A part without a name is in the diagram (\(p.kind.title)). Give every part a name there, then read it again.") }
            let slot: Int
            if let o = at[k] {
                guard p.kind.role == "c" else { throw Trouble(.refused, "Two parts are called \(k). Give them different names in the diagram, then read it again.") }
                guard isDevice[o] else { throw Trouble(.refused, "\(k) is the name of a contact and of a part it cannot belong to.") }
                slot = o
            } else {
                slot = c.items.count
                at[k] = slot
                isDevice.append(p.kind.role != "p")
                c.items.append(Circuit.Item(name: k, value: p.value, order: p.order, kind: p.kind.title, wish: "", pins: []))
            }
            for (j, number) in p.numbers.enumerated() {
                guard !c.items[slot].pins.contains(number) else { throw Trouble(.refused, "\(k) has two pins with the number \(number). Give them different numbers in the diagram, then read it again.") }
                c.items[slot].pins.append(number)
                pins[u.root(leads[n][i].lowerBound + j), default: []].append(Circuit.Pin(k, number))
            }
        }
        var called: [Int: [(String, Bool)]] = [:]
        for (seg, s, isLabel) in names { called[u.root(seg), default: []].append((s, isLabel)) }
        for (r, p) in pins {
            // A supply names a net before a label does
            let n = called[r]?.min { ($0.1 ? 1 : 0, $0.0) < ($1.1 ? 1 : 0, $1.0) }?.0
            if n == nil, p.count < 2 { continue }
            c.lines.append(Circuit.Line(name: n ?? "", isMadeUp: n == nil, pins: p))
        }
    }
}

/// Reads the netlist KiCad writes: `(export (version …) … (components …) … (nets …))`.
enum KiCadNet {
    indirect enum Node { case word(String), list([Node])
        var words: [Node] { if case .list(let l) = self { l } else { [] } }
        var text: String? { if case .word(let s) = self { s } else { nil } }
        var head: String? { words.first?.text }
        func all(_ k: String) -> [Node] { words.filter { $0.head == k } }
        /// The value of `(k value)`.
        func value(_ k: String) -> String? { let a = all(k); return a.count == 1 && a[0].words.count == 2 ? a[0].words[1].text : nil }
    }
    static func parse(_ d: Data) throws(Trouble) -> Node {
        let b = [UInt8](d), wrong = Trouble(.damaged, "The netlist is damaged: its brackets or quotes do not match.")
        var stack: [[Node]] = [], i = 0, done: Node?
        while i < b.count {
            let c = b[i]
            if [32, 9, 10, 13].contains(c) { i += 1; continue }
            guard done == nil else { throw wrong }
            if c == UInt8(ascii: "(") { guard stack.count < 40 else { throw wrong }; stack.append([]); i += 1 } else if c == UInt8(ascii: ")") {
                guard let l = stack.popLast() else { throw wrong }
                if stack.isEmpty { done = .list(l) } else { stack[stack.count - 1].append(.list(l)) }
                i += 1
            } else {
                guard !stack.isEmpty else { throw wrong }
                var s: [UInt8] = []
                if c == UInt8(ascii: "\"") {
                    i += 1
                    while true {
                        guard i < b.count else { throw wrong }
                        if b[i] == UInt8(ascii: "\"") { i += 1; break }
                        if b[i] == UInt8(ascii: "\\") { i += 1; guard i < b.count else { throw wrong } }
                        s.append(b[i]); i += 1
                    }
                } else { while i < b.count, ![32, 9, 10, 13, UInt8(ascii: "("), UInt8(ascii: ")"), UInt8(ascii: "\"")].contains(b[i]) { s.append(b[i]); i += 1 } }
                guard let t = String(bytes: s, encoding: .utf8) else { throw wrong }
                stack[stack.count - 1].append(.word(t))
            }
        }
        guard let done else { throw wrong }
        return done
    }
    static func read(_ d: Data) throws(Trouble) -> Circuit {
        let top = try parse(d), other = Trouble(.notOurs, "This is not a netlist in the form KiCad writes, so it is not read.")
        guard top.head == "export", let v = top.value("version"), top.all("components").count == 1, top.all("nets").count == 1 else { throw other }
        guard v == "D" || v == "E" else { throw Trouble(.newer, "This netlist has the version \(v.prefix(20)). Only D and E are known.") }
        func clean(_ s: String?) -> String { let t = Texts.line(s ?? ""); return t == "~" ? "" : t }
        var c = Circuit()
        for p in top.all("components")[0].words.dropFirst() {
            guard p.head == "comp", let ref = p.value("ref"), !Texts.key(ref).isEmpty, !Texts.hasHidden(ref), c.items.count < 20_000 else { throw other }
            c.items.append(Circuit.Item(name: Texts.key(ref), value: clean(p.value("value")), order: "", kind: "", wish: clean(p.value("footprint")), pins: []))
        }
        let index = Dictionary(c.items.enumerated().map { ($1.name, $0) }) { a, _ in a }
        for n in top.all("nets")[0].words.dropFirst() {
            guard n.head == "net", let name = n.value("name"), c.lines.count < 100_000 else { throw other }
            var pins: [Circuit.Pin] = []
            for q in n.all("node") {
                guard let r = q.value("ref"), let p = q.value("pin"), !Texts.key(p).isEmpty else { throw other }
                pins.append(Circuit.Pin(Texts.key(r), Texts.key(p)))
                if let i = index[Texts.key(r)] { c.items[i].pins.append(Texts.key(p)) }
            }
            // One pin alone is not a connection
            if pins.count < 2, name.isEmpty || name.hasPrefix("unconnected-") || name.hasPrefix("Net-(") { continue }
            if pins.isEmpty { continue }
            c.lines.append(Circuit.Line(name: Texts.line(name), isMadeUp: name.isEmpty, pins: pins))
        }
        try c.finish()
        return c
    }
}
