import Foundation

/// What is different between a diagram and the board. Nothing is changed before the user says so.
public struct Changes: Sendable {
    public struct Line: Sendable, Hashable { public enum Kind: Sendable { case new, gone, other, net }; public let kind: Kind; public let text: String }
    public private(set) var lines: [Line] = []
    /// Parts of the board that are not in the diagram.
    public private(set) var gone: [String] = []
    private let circuit: Circuit
    public var isEmpty: Bool { lines.isEmpty }

    /// Parts are found by their names, so no two may have the same one.
    public init(_ b: Board, _ c: Circuit) throws(Trouble) {
        circuit = c
        var names: Set<String> = []
        for p in b.parts where !names.insert(Texts.key(p.name)).inserted { throw Trouble(.refused, p.name.isEmpty ? "Two parts on the board have no name. Give them names, then read the diagram again." : "Two parts on the board are called \(p.name). Give one of them another name, then read the diagram again.") }
        let old = Dictionary(b.parts.map { (Texts.key($0.name), $0) }) { a, _ in a }, new = Set(c.items.map { Texts.key($0.name) })
        for i in c.items {
            guard let p = old[Texts.key(i.name)] else { lines.append(Line(kind: .new, text: "New part \(i.name)\(i.value.isEmpty ? "" : ", \(i.value)")")); continue }
            func differs(_ word: String, _ a: String, _ b: String) { if a != b { lines.append(Line(kind: .other, text: "\(i.name): \(word) \(b.isEmpty ? "removed" : "“\(b)”")\(a.isEmpty ? "" : ", was “\(a)”")")) } }
            differs("value", p.value, i.value); differs("order number", p.order, i.order); differs("kind", p.kind, i.kind); differs("footprint asked for", p.wish, i.wish)
        }
        gone = b.parts.filter { !new.contains(Texts.key($0.name)) }.map(\.name).sorted(by: Texts.before)
        lines += gone.map { Line(kind: .gone, text: "\($0) is not in the diagram any more") }
        // Pins that change their net
        let after = apply(to: b, removeGone: false, follow: false)
        func where_(_ b: Board) -> [Circuit.Pin: Net] { var m: [Circuit.Pin: Net] = [:]; let n = Dictionary(b.parts.map { ($0.id, $0.name) }) { a, _ in a }; for x in b.nets { for p in x.pins { m[Circuit.Pin(n[p.part] ?? "?", p.pin)] = x } }; return m }
        let from = where_(b), to = where_(after), before = Dictionary(b.nets.map { ($0.id, $0) }) { a, _ in a }, still = Set(after.nets.map(\.id))
        for n in after.nets { if let o = before[n.id], o.name != n.name { lines.append(Line(kind: .net, text: "Net \(o.name) is called \(n.name) now")) } }
        for p in Set(from.keys).union(to.keys).sorted(by: { $0.part != $1.part ? Texts.before($0.part, $1.part) : Texts.before($0.pin, $1.pin) }) where from[p]?.id != to[p]?.id {
            guard old[Texts.key(p.part)] != nil else { continue }
            lines.append(Line(kind: .net, text: "\(p.part) pin \(p.pin): \(from[p].map { "from \($0.name)" } ?? "new") \(to[p].map { "to \($0.name)" } ?? "to no net")\(from[p].flatMap { o in to[p].flatMap { o.group == $0.group ? nil : ". Its class was \(o.group) and is \($0.group) now" } } ?? "")"))
        }
        for n in after.nets where before[n.id] == nil { lines.append(Line(kind: .new, text: "New net \(n.name) with \(n.pins.count) \(n.pins.count == 1 ? "pin" : "pins")\(n.group == NetClass.standard ? "" : ", class \(n.group)")")) }
        for n in b.nets where !still.contains(n.id) { lines.append(Line(kind: .gone, text: "Net \(n.name) goes away")) }
    }

    /// The board with all changes. Places, footprints and tracks stay.
    public func apply(to old: Board, removeGone: Bool) -> Board { apply(to: old, removeGone: removeGone, follow: true) }
    private func apply(to old: Board, removeGone: Bool, follow: Bool) -> Board {
        var b = old
        var ids: [String: Int] = [:]
        var index: [Int: Int] = [:]
        for (i, p) in b.parts.enumerated() { ids[Texts.key(p.name)] = p.id; index[p.id] = i }
        var fresh: [Int] = []
        for i in circuit.items {
            if ids[Texts.key(i.name)] == nil { let p = Part(id: b.newID(), name: i.name, at: .zero); ids[Texts.key(i.name)] = p.id; index[p.id] = b.parts.count; b.parts.append(p); fresh.append(p.id) }
            let k = index[ids[Texts.key(i.name)]!]!
            b.parts[k].value = i.value; b.parts[k].order = i.order; b.parts[k].kind = i.kind; b.parts[k].wish = i.wish
        }
        if b.title.isEmpty { b.title = circuit.title }
        b.park(fresh)
        // Which old net goes on as which new one: the same name first, then most pins in common
        let known = Set(circuit.items.map { ids[Texts.key($0.name)]! })
        let new = circuit.lines.map { l in (l, l.pins.map { Net.Pin(ids[Texts.key($0.part)]!, $0.pin) }) }
        var taken: Set<Int> = [], match = [Int?](repeating: nil, count: new.count)
        let byName = Dictionary(old.nets.map { (Texts.name($0.name), $0.id) }) { a, _ in a }
        for (i, n) in new.enumerated() where !n.0.isMadeUp { if let o = byName[Texts.name(n.0.name)], !taken.contains(o) { match[i] = o; taken.insert(o) } }
        var holder: [Net.Pin: Int] = [:]
        for n in old.nets { for p in n.pins { holder[p] = n.id } }
        for (i, n) in new.enumerated() where match[i] == nil {
            var count: [Int: Int] = [:]
            for p in n.1 { if let h = holder[p], !taken.contains(h) { count[h, default: 0] += 1 } }
            if let best = count.max(by: { ($0.value, -$0.key) < ($1.value, -$1.key) }) { match[i] = best.key; taken.insert(best.key) }
        }
        var nets: [Net] = [], kept: Set<Int> = [], names = Set(new.map { Texts.name($0.0.name) })
        let was = Dictionary(old.nets.map { ($0.id, $0) }) { a, _ in a }, classes = Dictionary(old.classes.map { ($0.name, $0) }) { a, _ in a }
        for o in old.nets where !taken.contains(o.id) {
            // Only pins of parts the diagram does not know stay
            var o = o
            o.pins.removeAll { known.contains($0.part) }
            guard !o.pins.isEmpty else { continue }
            // Its name can belong to another net now
            if !names.insert(Texts.name(o.name)).inserted { var k = 2; while !names.insert(Texts.name("\(o.name)_\(k)")).inserted { k += 1 }; o.name += "_\(k)" }
            kept.insert(o.id); nets.append(o)
        }
        for (i, n) in new.enumerated() {
            let o = match[i].flatMap { was[$0] }
            // A net split off from others keeps the largest distance of them, so that mains stays mains
            let group = o?.group ?? n.1.compactMap { holder[$0].flatMap { was[$0] }.flatMap { classes[$0.group] } }.max { $0.clearance < $1.clearance }?.name ?? NetClass.standard
            nets.append(Net(id: match[i] ?? b.newID(), name: n.0.name, group: group, pins: n.1 + (o?.pins.filter { !known.contains($0.part) } ?? [])))
        }
        b.nets = nets.sorted { Texts.before($0.name, $1.name) }
        if removeGone { let g = Set(gone.map(Texts.key)); for i in b.parts.indices where g.contains(Texts.key(b.parts[i].name)) { b.parts[i].isLocked = false }; b.remove(Set(b.parts.filter { g.contains(Texts.key($0.name)) }.map { .part($0.id) })); b.nets.removeAll { kept.contains($0.id) && $0.pins.isEmpty } }
        if follow { b.followPads(from: old) }
        return b
    }
}

extension Board {
    /// Puts parts in rows below the board.
    public mutating func park(_ ids: [Int]) {
        guard !ids.isEmpty else { return }
        let set = Set(ids), x0 = box?.x0 ?? 0, width = max(100 * mm, box?.width ?? 0)
        var y = (box?.y0 ?? 0) - 8 * mm
        for p in parts where !set.contains(p.id) && !p.isOff { if p.at.y < (box?.y0 ?? 0), let f = footprint(of: p) { y = min(y, p.at.y - f.room.height / 2 - 4 * mm) } }
        var x = x0, deep = 0
        for i in parts.indices where set.contains(parts[i].id) {
            let r = footprint(of: parts[i])?.room ?? Box(-2 * mm, -2 * mm, 2 * mm, 2 * mm)
            if x + r.width > x0 + width { x = x0; y -= deep + 4 * mm; deep = 0 }
            let up = mm / 2
            parts[i].at = Pt((x - r.x0 + up / 2) / up * up, max(-Lengths.farthest, (y - r.y1) / up * up))
            x += r.width + 3 * mm; deep = max(deep, r.height)
        }
    }
    /// Tracks, vias and areas take the net of the pads they are connected to, when these have another one now.
    public mutating func followPads(from old: Board) {
        let c = Copper(old)
        guard let f = Fill(old, c) else {
            let alive = Set(nets_: self.nets)
            for i in tracks.indices where !alive.contains(tracks[i].net) { tracks[i].net = 0 }
            for i in vias.indices where !alive.contains(vias[i].net) { vias[i].net = 0 }
            for i in zones.indices where !alive.contains(zones[i].net) { zones[i].net = 0 }
            return
        }
        let j = Joins(c, f), now = Copper(self)
        var padNet: [Ref: Int] = [:]
        for i in now.items where i.isPad { padNet[i.ref] = i.net }
        var nets: [Int: Set<Int>] = [:]
        for (i, x) in c.items.enumerated() where x.isPad { if let n = padNet[x.ref] { nets[j.group[i], default: []].insert(max(0, n)) } }
        var to: [Ref: Int] = [:]
        for (i, x) in c.items.enumerated() where !x.isPad { if let n = nets[j.group[i]], n.count == 1, let one = n.first, one != 0 { to[x.ref] = one } }
        var at = c.items.count, zones_: [Int: Set<Int>] = [:]
        for z in f.zones { for _ in z.pieces { zones_[z.zone, default: []].formUnion(nets[j.group[at]] ?? []); at += 1 } }
        let alive = Set(nets_: self.nets)
        for i in tracks.indices { tracks[i].net = to[.track(tracks[i].id)] ?? (alive.contains(tracks[i].net) ? tracks[i].net : 0) }
        for i in vias.indices { vias[i].net = to[.via(vias[i].id)] ?? (alive.contains(vias[i].net) ? vias[i].net : 0) }
        // An area keeps its net while there is one with this number
        for i in zones.indices where !alive.contains(zones[i].net) { let n = zones_[zones[i].id] ?? []; zones[i].net = n.count == 1 ? n.first! : 0 }
    }
}
private extension Set where Element == Int { init(nets_ n: [Net]) { self = Set(n.map(\.id)) } }
