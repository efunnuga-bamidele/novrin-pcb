import Foundation

/// Compares the board with its rules.
public struct Check: Sendable {
    public enum Kind: Int, Sendable, Hashable, CaseIterable {
        case short, distance, open, size, holes, edge, keepout, parts, outline, layers, area, incomplete, loose, print, compare, other
        public var title: String {
            ["Shorts", "Too near", "Not connected", "Too small", "Holes", "Edge", "Keep-out", "Parts", "Outline", "Layers", "Areas", "Not checked", "Loose ends", "Print", "Datasheet", "Other"][rawValue]
        }
    }
    public struct Finding: Sendable, Hashable, Identifiable {
        public var id = 0
        public let kind: Kind
        /// Otherwise it is a note, which does not stop an export.
        public let isFault: Bool
        public let text: String
        public let at: Pt?
        public let layer: Layer?
        public let refs: [Ref]
        /// Between copper of two nets: how far apart.
        var gap: Double?
    }
    public let findings: [Finding]
    public var faults: Int { findings.count { $0.isFault } }
    public var notes: Int { findings.count - faults }
    /// Turned corners are rounded to a nanometre.
    public static let slack = 2.0
    public static let most = 5000
    /// What no check here looks at.
    public static let unchecked = [
        "Currents and heat.", "Distances along the surface, round slots and through the board: important for mains voltage.", "Whether a footprint fits the real part.",
        "Solder bridges, and whether the parts can be assembled.", "Whether the circuit works.",
    ]

    /// Nil when stopped.
    public init?(_ b: Board, _ c: Copper, _ f: Fill, _ j: Joins, isStopped: @Sendable () -> Bool = { false }) {
        guard let found = withoutActuallyEscaping(isStopped, do: { Check.all(b, c, f, j, $0) }) else { return nil }
        findings = found
    }
    private static func all(_ b: Board, _ c: Copper, _ f: Fill, _ j: Joins, _ isStopped: @escaping () -> Bool) -> [Finding]? {
        var w = Work(b, c, f, j)
        let steps: [(inout Work) -> Void] = [{ $0.outline() }, { $0.parts() }, { $0.sizes() }, { $0.pairs() }, { $0.holes() }, { $0.edges() }, { $0.areas() }, { $0.connections() }, { $0.print() }, { $0.other() }]
        if !j.isWhole { w.unfinished("which copper hangs together") }
        for (step, what) in zip(steps, ["the outline", "the parts", "the sizes", "the distances", "the holes", "the edges", "the areas", "the connections", "the print", "the rest"]) {
            w.limit = Limit(isStopped)
            step(&w)
            if isStopped() { return nil }
            if w.limit.isOut { w.unfinished(what) }
        }
        return w.done()
    }
    /// Works out everything from a board.
    public static func run(_ b: Board, memory: Fill.Memory? = nil, isStopped: @Sendable () -> Bool = { false }) -> (copper: Copper, fill: Fill, joins: Joins, check: Check)? {
        let c = Copper(b)
        guard let f = Fill(b, c, memory: memory, isStopped: isStopped), !isStopped() else { return nil }
        let j = Joins(c, f, isStopped: isStopped)
        guard !isStopped(), let k = Check(b, c, f, j, isStopped: isStopped) else { return nil }
        return (c, f, j, k)
    }

    /// The edges of the board and of its cut-outs.
    public struct Rim: Sendable {
        let ends: [(Pt, Pt)]
        let grid: Grid
        let outline: [Pt], cutouts: [[Pt]]
        public init(_ b: Board) {
            outline = b.outline; cutouts = b.cutouts.map(\.points).filter { $0.count > 2 }
            ends = ([b.outline] + cutouts).flatMap { p in p.count > 2 ? p.indices.map { (p[$0], p[($0 + 1) % p.count]) } : [] }
            grid = Grid(ends.map { Box($0.0, $0.1) })
        }
        public func isOn(_ p: Pt) -> Bool { outline.count > 2 && Geo.holds(outline, p) && !cutouts.contains { Geo.holds($0, p) } }
        /// From the rim of the blob; infinite when farther than `reach`.
        public func distance(_ b: Blob, within reach: Int) -> Double {
            var d = Double.infinity
            grid.each(b.box.grown(reach)) { i in if d > -.infinity { d = min(d, Blob.cores(b.core, ends[i].0 == ends[i].1 ? [ends[i].0] : [ends[i].0, ends[i].1]) - Double(b.r)) } }
            return d
        }
        func distance(_ a: Area, within reach: Int) -> Double { ends.reduce(.infinity) { m, e in Box(e.0, e.1).touches(a.box.grown(reach)) ? min(m, a.distance([e.0, e.1], within: a.r + reach) - Double(a.r)) : m } }
    }

    private struct Work {
        let b: Board, c: Copper, f: Fill, j: Joins, rim: Rim
        var all: [Finding] = []
        var limit = Limit { false }
        /// Lines that were left out because there are too many.
        var left = (faults: 0, notes: 0), count = (faults: 0, notes: 0)
        let netNames: [Int: String]
        init(_ b: Board, _ c: Copper, _ f: Fill, _ j: Joins) {
            self.b = b; self.c = c; self.f = f; self.j = j; rim = Rim(b)
            netNames = Dictionary(b.nets.map { ($0.id, $0.name) }) { a, _ in a }
        }
        mutating func fault(_ k: Kind, _ t: String, _ at: Pt? = nil, _ l: Layer? = nil, _ r: [Ref] = [], gap: Double? = nil) {
            // Shorts are never crowded out by smaller things
            guard count.faults < Check.most || k == .short || k == .incomplete else { left.faults += 1; return }
            count.faults += 1
            all.append(Finding(kind: k, isFault: true, text: t, at: at, layer: l, refs: r, gap: gap))
        }
        mutating func note(_ k: Kind, _ t: String, _ at: Pt? = nil, _ l: Layer? = nil, _ r: [Ref] = []) {
            guard count.notes < Check.most else { left.notes += 1; return }
            count.notes += 1
            all.append(Finding(kind: k, isFault: false, text: t, at: at, layer: l, refs: r))
        }
        mutating func unfinished(_ what: String) { fault(.incomplete, "Not wholly checked: \(what). There is too much in one place.") }
        func done() -> [Finding] {
            var out = all.enumerated().sorted { ($0.element.isFault ? 0 : 1, $0.element.kind.rawValue, $0.offset) < ($1.element.isFault ? 0 : 1, $1.element.kind.rawValue, $1.offset) }.map(\.element)
            if left.faults > 0 { out.insert(Finding(kind: .incomplete, isFault: true, text: "\(left.faults) or more other faults are not shown. Repair the first ones and look again.", at: nil, layer: nil, refs: []), at: 0) }
            if left.notes > 0 { out.append(Finding(kind: .other, isFault: false, text: "\(left.notes) or more other notes are not shown.", at: nil, layer: nil, refs: [])) }
            for i in out.indices { out[i].id = i }
            return out
        }
        func net(_ n: Int) -> String { n > 0 ? netNames[n] ?? "?" : "no net" }
        func name(_ r: Ref) -> String { Check.name(r, b, c) }
        func mil(_ d: Double) -> String { Lengths.text(Int(d.rounded(.down)) / 1000 * 1000) + " mm" }
        func size(_ d: Int) -> String { Lengths.text(d) + " mm" }
        func layer(_ bits: UInt8) -> Layer? { b.copper.first { $0.bit & bits != 0 } }

        // MARK: Steps

        mutating func outline() {
            if b.outline.count < 3 { fault(.outline, "The board has no outline."); return }
            if let p = Geo.selfCrossing(b.outline) { fault(.outline, "The outline crosses or touches itself.", p, nil, [.outline]); return }
            for o in b.cutouts {
                guard limit.goes() else { return }
                let near = Box(o.points)
                guard o.points.count > 2 else { fault(.outline, "A cut-out has no size.", o.points.first, nil, [.cutout(o.id)]); continue }
                if let p = Geo.selfCrossing(o.points) { fault(.outline, "A cut-out crosses or touches itself.", p, nil, [.cutout(o.id)]); continue }
                func ends(_ p: [Pt]) -> [(Pt, Pt)] { p.indices.map { (p[$0], p[($0 + 1) % p.count]) } }
                func meets(_ p: [Pt]) -> Pt? { let e = ends(p), g = Grid(e.map { Box($0.0, $0.1) }); var hit: Pt?; for a in ends(o.points) { g.each(Box(a.0, a.1)) { if hit == nil, Geo.meet(a.0, a.1, e[$0].0, e[$0].1) { hit = a.0 } } }; return hit }
                if let p = meets(b.outline) { fault(.outline, "A cut-out crosses the outline.", p, nil, [.cutout(o.id)]) } else if !Geo.holds(b.outline, o.points[0]) { fault(.outline, "A cut-out is outside the board.", o.points[0], nil, [.cutout(o.id)]) }
                limit.spend(b.outline.count + b.cutouts.count)
                for q in b.cutouts where q.id > o.id && q.points.count > 2 && Box(q.points)!.touches(near!) && limit.goes() {
                    limit.spend(10 * (q.points.count + o.points.count))
                    if let p = meets(q.points) ?? (Geo.holds(q.points, o.points[0]) ? o.points[0] : Geo.holds(o.points, q.points[0]) ? q.points[0] : nil) { fault(.outline, "Two cut-outs lie on each other.", p, nil, [.cutout(o.id), .cutout(q.id)]) }
                }
            }
        }

        mutating func parts() {
            var bodies: [(Int, [Pt])] = [], names: [String: Int] = [:]
            for (i, p) in b.parts.enumerated() {
                if let o = names[Texts.key(p.name)] { fault(.parts, "Two parts are called \(p.name).", p.at, nil, [.part(p.id), .part(o)]) } else { names[Texts.key(p.name)] = p.id }
                if p.isOff { continue }
                guard let id = p.footprint else { fault(.parts, "\(p.name) has no footprint.", nil, nil, [.part(p.id)]); continue }
                guard let f = c.footprints[id] else { fault(.parts, "The footprint of \(p.name) is missing.", nil, nil, [.part(p.id)]); continue }
                bodies.append((i, f.body.grown(-10_000).corners.map { p.place($0) }))
                guard limit.goes() else { continue }
                limit.spend(1 + rim.ends.count / 8)
                if b.outline.count > 2, !f.body.corners.allSatisfy({ rim.isOn(p.place($0)) }) { note(.parts, "\(p.name) stands out over the edge.", p.at, nil, [.part(p.id)]) }
            }
            for x in c.clashes {
                let p = c.partIndex[x.part].map { b.parts[$0] }, n = p?.name ?? "A part that is not there"
                if p == nil { fault(.parts, "A connection goes to a part that is not there.") } else if x.isMissing { fault(.parts, "\(n): there is no pad for pin \(x.pin).", p!.at, nil, [.part(x.part)]) } else { fault(.parts, "\(n): pad \(x.pad) belongs to two nets.", p!.at, nil, [.part(x.part)]) }
            }
            let polys = bodies.map { b.parts[$0.0].isBack ? Array($0.1.reversed()) : $0.1 }, grid = Grid(polys.map { Box($0)! })
            for i in polys.indices where limit.goes() {
                let p = b.parts[bodies[i].0]
                var on: [Int] = []
                grid.each(Box(polys[i])!) { k in
                    limit.spend(4)
                    if k > i, p.isBack == b.parts[bodies[k].0].isBack, Blob.cores(polys[i], polys[k]) == 0 { on.append(k) }
                }
                for k in on { let q = b.parts[bodies[k].0]; guard count.faults < Check.most else { left.faults += 1; continue }; fault(.parts, "\(p.name) and \(q.name) lie on each other.", p.at, p.isBack ? .bottom : .top, [.part(p.id), .part(q.id)]) }
            }
            // Legs come out on the other side
            var hit: Set<[Int]> = []
            for d in c.pads {
                guard let it = d.item, case .pad(let pid, let k) = c.items[it].ref, c.footprints[b.parts[d.part].footprint ?? ""]?.pads[k].kind == .through else { continue }
                let p = b.parts[d.part]
                guard limit.goes() else { break }
                var on: [Int] = []
                grid.each(c.boxes[it]) { m in
                    limit.spend(4)
                    if b.parts[bodies[m].0].isBack != p.isBack, Blob.cores(polys[m], [d.at]) - Double(c.footprints[p.footprint!]!.pads[k].hole / 2) <= 0 { on.append(m) }
                }
                for m in on {
                    let q = b.parts[bodies[m].0]
                    guard count.faults < Check.most else { left.faults += 1; continue }
                    if hit.insert([q.id, pid]).inserted { fault(.parts, "\(q.name) lies on the legs of \(p.name).", d.at, q.isBack ? .bottom : .top, [.part(q.id), .part(pid)]) }
                }
            }
        }

        mutating func sizes() {
            let r = b.rules
            if r.mask >= r.clearance { fault(.size, "The mask margin must be smaller than the smallest distance. Otherwise the copper beside a pad lies open.") }
            if ![1, 2, 4].contains(b.layers) { fault(.layers, "A board has 1, 2 or 4 copper layers.") }
            for t in b.tracks {
                let at = Pt((t.a.x + t.b.x) / 2, (t.a.y + t.b.y) / 2)
                if t.width < r.width { fault(.size, "A track of \(net(t.net)) is \(size(t.width)) wide. The rule is \(size(r.width)).", at, t.layer, [.track(t.id)]) }
                if !b.copper.contains(t.layer) { fault(.layers, "A track lies on \(t.layer.title), which this board does not have.", at, nil, [.track(t.id)]) }
                if netNames[t.net] == nil { fault(.other, "A track belongs to no net.", at, t.layer, [.track(t.id)]) }
            }
            for v in b.vias {
                if v.hole < r.hole { fault(.size, "The hole of a via is \(size(v.hole)). The rule is \(size(r.hole)).", v.at, nil, [.via(v.id)]) }
                if (v.size - v.hole) / 2 < r.ring { fault(.size, "The ring of a via is \(size((v.size - v.hole) / 2)). The rule is \(size(r.ring)).", v.at, nil, [.via(v.id)]) }
                if b.layers == 1 { fault(.layers, "A via on a board with one copper layer.", v.at, nil, [.via(v.id)]) }
                if netNames[v.net] == nil { fault(.other, "A via belongs to no net.", v.at, nil, [.via(v.id)]) }
            }
            for h in b.holes where h.size < r.hole { fault(.size, "A hole is \(size(h.size)). The rule is \(size(r.hole)).", h.a, nil, [.hole(h.id)]) }
            var seen: Set<String> = []
            for d in c.pads {
                let p = b.parts[d.part], f = c.footprints[p.footprint!]!, q = f.pads[d.pad]
                if q.kind == .smd, d.item.map({ c.items[$0].layers == 0 }) == true { fault(.layers, "\(p.name) pad \(q.number) is on a side without copper.", d.at, nil, [.part(p.id)]) }
                guard q.kind != .smd, seen.insert("\(f.id) \(d.pad)").inserted else { continue }
                if q.hole < r.hole { fault(.size, "\(f.title), pad \(q.number): the hole is \(size(q.hole)). The rule is \(size(r.hole)).", d.at, nil, [.footprint(f.id), .part(p.id)]) }
                if q.kind == .through, (min(q.width, q.height) - q.hole) / 2 < r.ring { fault(.size, "\(f.title), pad \(q.number): the ring is \(size((min(q.width, q.height) - q.hole) / 2)). The rule is \(size(r.ring)).", d.at, nil, [.footprint(f.id), .part(p.id)]) }
            }
            for z in b.zones {
                if z.least < r.width { fault(.size, "The area of \(net(z.net)) can get as thin as \(size(z.least)). The rule is \(size(r.width)).", z.points.first, z.layer, [.zone(z.id)]) }
                if z.hasSpokes, z.spoke < z.least + 20_000 { fault(.size, "The spokes of the area of \(net(z.net)) must be wider than its thinnest place.", z.points.first, z.layer, [.zone(z.id)]) }
                if netNames[z.net] == nil { fault(.other, "An area belongs to no net.", z.points.first, z.layer, [.zone(z.id)]) }
            }
        }

        mutating func pairs() {
            let far = c.farthest
            // Shorts are kept apart, so that small distances cannot crowd them out
            var shorts: [(Int, Int, Double, Int)] = [], near: [(Int, Int, Double, Int)] = [], more = 0
            for i in c.items.indices where limit.goes() {
                let a = c.items[i]
                c.grid.each(c.boxes[i].grown(far)) { k in
                    limit.spend()
                    guard k > i else { return }
                    let o = c.items[k]
                    if a.net == 0, o.net == 0 { return }
                    guard a.net != o.net || a.net == 0, a.layers & o.layers != 0 else { return }
                    let g = a.blob.gap(o.blob), need = c.distance(a.net, o.net)
                    guard g < Double(need) - Check.slack else { return }
                    if g <= Check.slack, shorts.count < Check.most { shorts.append((i, k, g, need)) } else if g > Check.slack, near.count < Check.most { near.append((i, k, g, need)) } else { more += 1 }
                }
            }
            left.faults += more
            for (i, k, g, need) in shorts + near {
                let a = c.items[i], o = c.items[k], at = Check.between(a.blob, o.blob), l = layer(a.layers & o.layers)
                say(name(a.ref), a.net, name(o.ref), o.net, g, need, at, l, [a.ref, o.ref])
            }
        }
        mutating func say(_ x: String, _ xn: Int, _ y: String, _ yn: Int, _ g: Double, _ need: Int, _ at: Pt, _ l: Layer?, _ r: [Ref]) {
            if g <= Check.slack { fault(.short, "Short: \(x) (\(net(xn))) touches \(y) (\(net(yn))).", at, l, r, gap: g) } else { fault(.distance, "\(x) (\(net(xn))) and \(y) (\(net(yn))) are \(mil(g)) apart. The rule is \(size(need)).", at, l, r, gap: g) }
        }

        mutating func holes() {
            let r = b.rules, d = c.drills
            var found: [(Int, Int, Double)] = []
            var more = 0
            for i in d.indices where limit.goes() { c.drillGrid.each(d[i].blob.box.grown(r.between)) { k in limit.spend(); if k > i { let g = d[i].blob.gap(d[k].blob); if g < Double(r.between) - Check.slack { if found.count < Check.most { found.append((i, k, g)) } else { more += 1 } } } } }
            for (i, k, g) in found { fault(.holes, g <= 0 ? "Two holes lie on each other: \(name(d[i].ref)) and \(name(d[k].ref))." : "The holes of \(name(d[i].ref)) and \(name(d[k].ref)) are \(mil(g)) apart. The rule is \(size(r.between)).", Check.between(d[i].blob, d[k].blob), nil, [d[i].ref, d[k].ref]) }
            var near: [(Int, Int, Double)] = []
            for i in d.indices where !d[i].isPlated && limit.goes() { c.grid.each(d[i].blob.box.grown(r.bare)) { k in limit.spend(); if c.items[k].layers != 0 { let g = d[i].blob.gap(c.items[k].blob); if g < Double(r.bare) - Check.slack { if near.count < Check.most { near.append((i, k, g)) } else { more += 1 } } } } }
            left.faults += more
            for (i, k, g) in near { fault(.holes, g <= 0 ? "\(name(d[i].ref)) cuts into \(name(c.items[k].ref)) (\(net(c.items[k].net)))." : "\(name(c.items[k].ref)) (\(net(c.items[k].net))) is \(mil(g)) from \(name(d[i].ref)). The rule is \(size(r.bare)).", Check.between(d[i].blob, c.items[k].blob), layer(c.items[k].layers), [d[i].ref, c.items[k].ref]) }
            if b.layers == 1, d.contains(where: \.isPlated) { note(.layers, "With one copper layer the holes get no copper inside. The pads hold only on the bottom.") }
        }

        mutating func edges() {
            guard b.outline.count > 2 else { return }
            let r = b.rules
            let keep = b.keepouts.filter { $0.points.count > 2 }.map { ($0, Box($0.points)!) }
            for (i, a) in c.items.enumerated() where a.layers != 0 && limit.goes() {
                limit.spend(1 + rim.ends.count / 8 + keep.count / 8)
                let g = rim.distance(a.blob, within: r.edge)
                if !a.blob.core.allSatisfy(rim.isOn) || g <= 0 { fault(.edge, "\(name(a.ref)) (\(net(a.net))) is not wholly on the board.", a.at, layer(a.layers), [a.ref]) } else if g < Double(r.edge) - Check.slack { fault(.edge, "\(name(a.ref)) (\(net(a.net))) is \(mil(g)) from the edge. The rule is \(size(r.edge)).", a.at, layer(a.layers), [a.ref]) }
                for (k, box) in keep where (k.layer.map { $0.bit & a.layers != 0 } ?? true) && box.touches(c.boxes[i]) {
                    limit.spend(k.points.count)
                    if Check.reaches(a.blob, k.points) { fault(.keepout, "\(name(a.ref)) (\(net(a.net))) is in a keep-out area.", a.at, k.layer ?? layer(a.layers), [a.ref, .keepout(k.id)]) }
                }
            }
            for d in c.drills where !d.isPlated && limit.goes() {
                limit.spend(1 + rim.ends.count / 8)
                let g = rim.distance(d.blob, within: r.edge)
                if !d.blob.core.allSatisfy(rim.isOn) || g <= 0 { fault(.edge, "\(name(d.ref)) is not wholly on the board.", d.blob.core[0], nil, [d.ref]) } else if g < Double(r.edge) - Check.slack { fault(.edge, "\(name(d.ref)) is \(mil(g)) from the edge. The rule is \(size(r.edge)).", d.blob.core[0], nil, [d.ref]) }
            }
        }

        mutating func areas() {
            let r = b.rules
            for (n, z) in f.zones.enumerated() {
                let ref = Ref.zone(z.zone), first = b.zones[n].points.first
                if let why = z.failed { fault(.area, "An area of \(net(z.net)) is not filled: \(why).", first, z.layer, [ref]); continue }
                if z.pieces.isEmpty { note(.area, "An area of \(net(z.net)) has no copper: it reaches nothing of its net.", first, z.layer, [ref]) }
                for t in z.thin { let i = c.items[t]; note(.area, "\(name(i.ref)) (\(net(i.net))) has fewer than two whole spokes to its area.", i.at, z.layer, [i.ref, ref]) }
                for a in z.pieces where limit.goes() {
                    let corners = a.outer.count + a.holes.reduce(0) { $0 + $1.count }
                    limit.spend(corners)
                    var more = 0
                    var found: [(Int, Double, Int)] = []
                    c.grid.each(a.box.grown(c.farthest)) { k in
                        limit.spend()
                        let o = c.items[k]
                        guard !limit.isOut, o.layers & z.layer.bit != 0, o.net != z.net || z.net <= 0 else { return }
                        let need = c.distance(z.net, o.net), g = a.distance(o.blob.core, within: need + a.r + o.blob.r) - Double(a.r + o.blob.r)
                        if g < Double(need) - Check.slack { if found.count < Check.most { found.append((k, g, need)) } else { more += 1 } }
                    }
                    for (k, g, need) in found { say("the area", z.net, name(c.items[k].ref), c.items[k].net, g, need, c.items[k].at, z.layer, [ref, c.items[k].ref]) }
                    c.drillGrid.each(a.box.grown(r.bare)) { k in
                        let d = c.drills[k]
                        if !d.isPlated, a.distance(d.blob.core, within: r.bare + a.r + d.blob.r) - Double(a.r + d.blob.r) < Double(r.bare) - Check.slack { found.append((k, 0, 0)) }
                    }
                    left.faults += more
                    for (k, _, need) in found where need == 0 { fault(.holes, "The area of \(net(z.net)) is too near to \(name(c.drills[k].ref)).", c.drills[k].blob.core[0], z.layer, [ref, c.drills[k].ref]) }
                    if !rim.isOn(a.outer[0]) || rim.distance(a, within: r.edge) < Double(r.edge) - Check.slack { fault(.edge, "The area of \(net(z.net)) is too near to the edge.", a.outer[0], z.layer, [ref]) }
                    for k in b.keepouts where k.points.count > 2 && (k.layer == nil || k.layer == z.layer) && Box(k.points)!.touches(a.box) {
                        guard limit.goes() else { break }
                        limit.spend(20 * k.points.count + corners)
                        // Inside each other, or their edges too near
                        if a.coreHolds(k.points[0]) || Geo.holds(k.points, a.outer[0]) || k.points.indices.contains(where: { a.distance([k.points[$0], k.points[($0 + 1) % k.points.count]], within: a.r) < Double(a.r) - Check.slack }) { fault(.keepout, "The area of \(net(z.net)) is in a keep-out area.", k.points[0], z.layer, [ref, .keepout(k.id)]) }
                    }
                }
                for o in f.zones[(n + 1)...] where o.layer == z.layer {
                    let need = c.distance(z.net, o.net)
                    for a in z.pieces { for e in o.pieces where a.box.grown(need).touches(e.box) && limit.goes() {
                        limit.spend(20 * min(a.outer.count, e.outer.count))
                        let g = a.distance(e, within: need + a.r + e.r) - Double(a.r + e.r)
                        if g < Double(need) - Check.slack { say("the area", z.net, "another area", o.net, g, need, e.outer[0], z.layer, [ref, .zone(o.zone)]) }
                    } }
                }
            }
        }

        mutating func connections() {
            for o in j.open { fault(.open, "\(net(o.net)): \(name(c.items[o.from].ref)) and \(name(c.items[o.to].ref)) are not connected.", o.b, nil, [c.items[o.from].ref, c.items[o.to].ref]) }
            var alone: Set<Int> = []
            for (i, a) in c.items.enumerated() where !a.isPad && a.net > 0 && limit.goes() {
                if !j.withPad.contains(j.group[i]) { if alone.insert(j.group[i]).inserted { note(.loose, "\(name(a.ref)) (\(net(a.net))) is connected to no pad.", a.at, layer(a.layers), [a.ref]) }; continue }
                guard a.isTrack else { continue }
                for e in a.blob.core {
                    var isHeld = false
                    c.grid.each(Box(e, e)) { k in limit.spend(); if k != i, !isHeld, c.items[k].net == a.net, c.items[k].layers & a.layers != 0, c.items[k].blob.holds(e) { isHeld = true } }
                    if !isHeld, !f.zones.contains(where: { z in z.net == a.net && z.layer.bit & a.layers != 0 && z.pieces.contains { $0.holds(e) } }) { note(.loose, "A track of \(net(a.net)) ends in nothing.", e, layer(a.layers), [a.ref]) }
                }
            }
        }

        mutating func print() {
            let ink = Print(b, c)
            for s in ink.unknown { note(.print, "The print has no sign for a letter of “\(s.0)”. A box stands for it.", s.1, nil, [s.2]) }
            for isBack in [false, true] {
                let side = isBack ? Layer.bottom : .top
                var open: [(Blob, Ref)] = c.items.filter { $0.isPad && $0.layers & side.bit != 0 }.map { ($0.blob.grown(b.rules.mask), $0.ref) }
                open += c.drills.filter { !$0.isPlated }.map { ($0.blob, $0.ref) }
                if b.opensVias { open += b.vias.map { (Blob([$0.at], $0.size / 2 + b.rules.mask), .via($0.id)) } }
                let grid = Grid(open.map(\.0.box))
                var said: Set<[Ref]> = [], thin: Set<Ref> = []
                for s in isBack ? ink.bottom : ink.top {
                    guard limit.goes() else { return }
                    limit.spend(1 + rim.ends.count / 8)
                    let blob = Blob(s.stroke.a == s.stroke.b ? [s.stroke.a] : [s.stroke.a, s.stroke.b], s.stroke.width / 2)
                    if s.stroke.width < b.rules.print, thin.insert(s.ref).inserted { note(.print, "The print of \(name(s.ref)) is thinner than \(size(b.rules.print)).", s.stroke.a, side, [s.ref]) }
                    grid.each(blob.box) { k in limit.spend(); if blob.gap(open[k].0) < 0, said.insert([s.ref, open[k].1]).inserted { note(.print, "The print of \(name(s.ref)) lies on \(name(open[k].1)).", s.stroke.a, side, [s.ref, open[k].1]) } }
                    if b.outline.count > 2, !rim.isOn(s.stroke.a) || !rim.isOn(s.stroke.b), said.insert([s.ref]).inserted { note(.print, "The print of \(name(s.ref)) goes over the edge.", s.stroke.a, side, [s.ref]) }
                }
            }
        }

        mutating func other() {
            for f in b.footprints where !f.isCompared && b.parts.contains(where: { $0.footprint == f.id && !$0.isOff }) { note(.compare, "\(f.title): nobody has compared this footprint with the datasheet of the part.", nil, nil, [.footprint(f.id)]) }
            // Machines place a part by its middle
            for p in b.parts where !p.isOff { if let f = p.footprint.flatMap({ c.footprints[$0] }), f.isOwn, f.isSMD, let m = Box(f.pads.map(\.at))?.middle, max(abs(m.x), abs(m.y)) > 50_000 { note(.parts, "\(p.name): the zero of its own footprint is not in the middle of the pads. The placing list gives the zero.", p.at, nil, [.part(p.id), .footprint(f.id)]) } }
            if b.nets.allSatisfy({ $0.pins.count < 2 }) { note(.other, "There are no connections yet, so nothing can be said about missing ones.") }
            for n in b.nets where n.pins.count == 1 { note(.other, "\(n.name) has only one pin.", nil, nil, [.net(n.id)]) }
            for p in b.parts where p.isOff { note(.other, "\(p.name) is marked as not on the board.", nil, nil, [.part(p.id)]) }
            var names: Set<String> = []
            for n in b.nets where !names.insert(Texts.name(n.name)).inserted { fault(.other, "Two nets are called \(n.name).", nil, nil, [.net(n.id)]) }
            for n in b.nets where !b.classes.contains(where: { $0.name == n.group }) { fault(.other, "\(n.name) has a class that is not there.", nil, nil, [.net(n.id)]) }
        }
    }

    public static func reaches(_ a: Blob, _ p: [Pt]) -> Bool {
        if Geo.holds(p, a.core[0]) { return true }
        return p.indices.contains { Blob.cores(a.core, [p[$0], p[($0 + 1) % p.count]]) < Double(a.r) - slack }
    }
    static func between(_ a: Blob, _ b: Blob) -> Pt { let s = a.box.grown(mm / 4), t = b.box.grown(mm / 4); return Box(max(s.x0, t.x0), max(s.y0, t.y0), min(s.x1, t.x1), min(s.y1, t.y1)).middle }
    public static func name(_ r: Ref, _ b: Board, _ c: Copper) -> String {
        switch r {
        case .part(let i): return c.partIndex[i].map { b.parts[$0].name } ?? "a part"
        case .pad(let i, let k): guard let p = c.partIndex[i].map({ b.parts[$0] }), let f = p.footprint.flatMap({ c.footprints[$0] }) else { return "a pad" }; let d = f.pads[k]; return d.kind == .bare ? "the hole of \(p.name)" : "\(p.name) pad \(d.number)"
        case .track: return "a track"
        case .via: return "a via"
        case .zone: return "an area"
        case .keepout: return "a keep-out area"
        case .hole: return "a hole"
        case .cutout: return "a cut-out"
        case .note: return "a text"
        case .line: return "a line"
        case .net(let i): return b.net(i)?.name ?? "a net"
        case .footprint(let i): return c.footprints[i]?.title ?? "a footprint"
        case .outline: return "the outline"
        }
    }

    /// The first rule a new piece of copper would break. For drawing and for the router.
    public static func obstacle(_ x: Blob, net: Int, layers: UInt8, hole: Blob? = nil, _ b: Board, _ c: Copper, _ rim: Rim, except: (Ref) -> Bool = { _ in false }) -> Ref? {
        var bad: Ref?
        c.grid.each(x.box.grown(c.farthest)) { i in
            let o = c.items[i]
            guard bad == nil, o.net != net, o.layers & layers != 0, !except(o.ref) else { return }
            if x.gap(o.blob) < Double(c.distance(net, o.net)) { bad = o.ref }
        }
        if let bad { return bad }
        c.drillGrid.each(x.box.grown(max(b.rules.bare, b.rules.between))) { i in
            let d = c.drills[i]
            guard bad == nil, !except(d.ref) else { return }
            if !d.isPlated, x.gap(d.blob) < Double(b.rules.bare) { bad = d.ref }
            if let hole, hole.gap(d.blob) < Double(b.rules.between) { bad = d.ref }
        }
        if let bad { return bad }
        for k in b.keepouts where k.points.count > 2 && (k.layer.map { $0.bit & layers != 0 } ?? true) && reaches(x, k.points) { return .keepout(k.id) }
        if b.outline.count > 2, !x.core.allSatisfy(rim.isOn) || rim.distance(x, within: b.rules.edge) < Double(b.rules.edge) { return .outline }
        return nil
    }
}

/// Everything on the print layers.
public struct Print: Sendable {
    public struct Line: Sendable { public let stroke: Stroke; public let ref: Ref }
    public private(set) var top: [Line] = [], bottom: [Line] = []
    public private(set) var unknown: [(String, Pt, Ref)] = []
    public static let height = 1_000_000, width = 150_000

    public init(_ b: Board, _ c: Copper) {
        func add(_ s: [Stroke], _ r: Ref, _ isBack: Bool) { let l = s.map { Line(stroke: $0, ref: r) }; if isBack { bottom += l } else { top += l } }
        for p in b.parts {
            guard !p.isOff, let f = p.footprint.flatMap({ c.footprints[$0] }) else { continue }
            add(f.lines.map { Stroke(p.place($0.a), p.place($0.b), $0.width) }, .part(p.id), p.isBack)
            for (s, at) in Print.words(p) {
                add(Note.strokes(s, at: at, angle: p.isNameUpright ? 900 : 0, height: Print.height, width: Print.width, isBack: p.isBack), .part(p.id), p.isBack)
                if !Strokes.isKnown(s) { unknown.append((s, at, .part(p.id))) }
            }
        }
        for n in b.notes { add(n.strokes, .note(n.id), n.isBack); if !Strokes.isKnown(n.text) { unknown.append((n.text, n.at, .note(n.id))) } }
        for l in b.lines { add([l.stroke], .line(l.id), l.isBack) }
    }
    /// Name and value with their middles.
    public static func words(_ p: Part) -> [(String, Pt)] {
        let s = [p.showsName ? p.name : "", p.showsValue ? p.value : ""].filter { !$0.isEmpty }, step = 1_500_000
        return s.enumerated().map { ($1, p.at + p.nameAt + (p.isNameUpright ? Pt($0 * step, 0) : Pt(0, -$0 * step))) }
    }
}
