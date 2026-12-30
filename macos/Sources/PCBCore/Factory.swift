import Foundation

/// Writes all files for the factory, reads them back and compares them.
public enum Factory {
    public static let version = "0.1.0"
    public struct Made: Sendable { public let zip: Data; public let package: Package; public let names: [String] }

    /// A name that every system can write.
    public static func plainName(_ s: String) -> String {
        let t = s.folding(options: [.diacriticInsensitive, .widthInsensitive], locale: Locale(identifier: "en")).lowercased().map { $0.isASCII && ($0.isLetter || $0.isNumber) ? $0 : "-" }
        let o = String(t).split(separator: "-").joined(separator: "-")
        return o.isEmpty ? "board" : String(o.prefix(40))
    }

    static func write(_ b: Board, _ c: Copper, _ f: Fill, _ k: Check, date: String) -> [(name: String, data: Data)] {
        let base = plainName(b.title)
        var out: [(String, Data)] = []
        func add(_ n: String, _ s: String) { out.append((base + n, Data(s.utf8))) }
        let nets = Dictionary(b.nets.map { ($0.id, $0.name) }) { a, _ in a }
        func net(_ n: Int) -> String { n > 0 ? nets[n] ?? "" : "N/C" }
        func pad(_ r: Ref) -> (Part, Pad)? { if case .pad(let i, let j) = r, let p = c.partIndex[i].map({ b.parts[$0] }), let f = c.footprints[p.footprint ?? ""] { (p, f.pads[j]) } else { nil } }
        // One layer is the bottom, and the top is always L1
        let count = max(2, b.layers)
        for (n, l) in b.copper.enumerated() {
            let number = b.layers == 1 ? 2 : n + 1
            var g = GerberWriter(function: "Copper,L\(number),\(l == .top ? "Top" : l == .bottom ? "Bot" : "Inr")", date: date)
            // Large ones first, so that clearing a hole does not take away an area that lies in it
            let areas = f.zones.filter { $0.layer == l }.flatMap { z in z.pieces.map { (z.net, $0, abs(Geo.area2($0.outer))) } }.sorted { $0.2 > $1.2 }
            g.regions(areas.map { ($0.1.outer, $0.1.holes, net($0.0)) })
            for (n, a, _) in areas { for q in [a.outer] + a.holes { for i in q.indices { g.draw(q[i], q[(i + 1) % q.count], width: 2 * a.r, "Conductor", .net(net(n))) } } }
            for t in b.tracks where t.layer == l { g.draw(t.a, t.b, width: t.width, "Conductor", .net(net(t.net))) }
            for v in b.vias { g.flash(Blob([.zero], v.size / 2), at: v.at, "ViaPad", .net(net(v.net))) }
            for i in c.items where i.isPad && i.layers & l.bit != 0 {
                guard let (p, d) = pad(i.ref) else { continue }
                g.flash(d.shape(p.angle, mirrored: p.isBack), at: p.place(d.at), d.kind == .through ? "ComponentPad" : d.paste == .windows ? "HeatsinkPad" : "SMDPad,CuDef", .pad(p.name, d.number, net(i.net)))
            }
            add(["-top-copper.gtl", "-inner-1.g1", "-inner-2.g2", "-bottom-copper.gbl"][l.rawValue], g.text())
        }
        let ink = Print(b, c)
        for isBack in [false, true] {
            let side: Layer = isBack ? .bottom : .top, word = isBack ? "Bot" : "Top", n = isBack ? "-bottom" : "-top"
            let here = c.items.filter { $0.isPad && $0.layers & side.bit != 0 }.compactMap { pad($0.ref) }
            if b.copper.contains(side) {
                var m = GerberWriter(function: "Soldermask,\(word)", isNegative: true, date: date)
                for (p, d) in here { m.flash(d.shape(p.angle, mirrored: p.isBack).grown(b.rules.mask), at: p.place(d.at), nil, .part(p.name)) }
                if b.opensVias { for v in b.vias { m.flash(Blob([.zero], v.size / 2 + b.rules.mask), at: v.at, nil) } }
                add(n + "-mask" + (isBack ? ".gbs" : ".gts"), m.text())
            }
            let flat = here.filter { $0.1.kind == .smd && $0.1.paste != .none }
            if !flat.isEmpty {
                var m = GerberWriter(function: "Paste,\(word)", date: date)
                for (p, d) in flat {
                    if d.paste == .full { m.flash(d.shape(p.angle, mirrored: p.isBack), at: p.place(d.at), nil, .part(p.name)); continue }
                    // Four windows with about two thirds of the area
                    for (x, y) in [(-1, 1), (1, 1), (1, -1), (-1, -1)] { m.flash(Pad.shape(d.width * 2 / 5 / 2 * 2, d.height * 2 / 5 / 2 * 2, 0, p.angle, mirrored: p.isBack), at: p.place(d.at + Pt(x * d.width / 4, y * d.height / 4)), nil, .part(p.name)) }
                }
                add(n + "-paste" + (isBack ? ".gbp" : ".gtp"), m.text())
            }
            let lines = isBack ? ink.bottom : ink.top
            if !lines.isEmpty {
                var m = GerberWriter(function: "Legend,\(word)", date: date)
                for l in lines { var h = GerberWriter.Hold.none; if case .part(let i) = l.ref, let p = c.partIndex[i] { h = .part(b.parts[p].name) }; m.draw(l.stroke.a, l.stroke.b, width: l.stroke.width, nil, h) }
                add(n + "-print" + (isBack ? ".gbo" : ".gto"), m.text())
            }
        }
        var o = GerberWriter(function: "Profile,NP", date: date)
        for q in [b.outline] + b.cutouts.map(\.points) { for i in q.indices { o.draw(q[i], q[(i + 1) % q.count], width: 100_000, "Profile") } }
        add("-outline.gm1", o.text())

        var plated: [DrillWriter.Hole] = [], bare: [DrillWriter.Hole] = []
        for d in c.drills {
            let a = d.blob.core[0], e = d.blob.core.last!, isVia = if case .via = d.ref { true } else { false }
            if d.isPlated, b.layers > 1 { plated.append(.init(a: a, b: e, size: 2 * d.blob.r, function: isVia ? "Plated,PTH,ViaDrill" : "Plated,PTH,ComponentDrill")) } else { bare.append(.init(a: a, b: e, size: 2 * d.blob.r, function: d.isPlated ? "NonPlated,NPTH,ComponentDrill" : "NonPlated,NPTH,MechanicalDrill")) }
        }
        if !plated.isEmpty { add("-plated.drl", DrillWriter.text(plated, function: "Plated,1,\(count),PTH", date: date)) }
        if !bare.isEmpty { add("-not-plated.drl", DrillWriter.text(bare, function: "NonPlated,1,\(count),NPTH", date: date)) }
        add("-part-list.csv", Lists.parts(b))
        add("-placing-list.csv", Lists.places(b))
        let names = out.map(\.0)
        out.append(("read-me.txt", Data(readMe(b, k, names, date).utf8)))
        return out
    }

    static func readMe(_ b: Board, _ k: Check, _ names: [String], _ date: String) -> String {
        let x = b.box ?? Box(0, 0, 0, 0)
        func list(_ s: [String]) -> String { s.map { "- \($0)\n" }.joined() }
        let what = ["-top-copper.gtl": "Copper, top (layer 1)", "-inner-1.g1": "Copper, inner layer (layer 2)", "-inner-2.g2": "Copper, inner layer (layer 3)", "-bottom-copper.gbl": b.layers == 1 ? "Copper, bottom. This is the only copper layer." : "Copper, bottom (layer \(b.layers))", "-top-mask.gts": "Solder mask openings, top", "-bottom-mask.gbs": "Solder mask openings, bottom", "-top-paste.gtp": "Solder paste, top", "-bottom-paste.gbp": "Solder paste, bottom", "-top-print.gto": "Print, top", "-bottom-print.gbo": "Print, bottom", "-outline.gm1": "Outline and cut-outs", "-plated.drl": "Plated holes, finished size", "-not-plated.drl": "Holes without copper, finished size; slots are routed", "-part-list.csv": "Part list", "-placing-list.csv": "Places of the parts"]
        var s = "\(b.title.isEmpty ? "Board" : b.title)\(b.revision.isEmpty ? "" : ", revision \(b.revision)")\nWritten by Novrin PCB \(version), \(date)\n\n"
        s += "Size: \(Lengths.text(x.width)) x \(Lengths.text(x.height)) mm\nThickness: \(Lengths.text(b.thickness)) mm\nCopper layers: \(b.layers)\n"
        if b.layers == 1 { s += "THIS BOARD HAS COPPER ON THE BOTTOM ONLY. There is no file for copper on top, and no hole is plated.\n" }
        s += "Smallest distance in the rules: \(Lengths.text(min(b.rules.clearance, b.classes.map { max($0.clearance, b.rules.clearance) }.min() ?? b.rules.clearance))) mm. Thinnest track: \(Lengths.text(b.tracks.map(\.width).min() ?? b.rules.width)) mm. Smallest hole: \(Lengths.text((b.vias.map(\.hole) + b.holes.map(\.size) + b.footprints.flatMap { $0.pads.map(\.hole).filter { $0 > 0 } }).min() ?? 0)) mm.\n\n"
        s += "All files are in millimetres, have the same zero, and are seen from the top.\nVias are \(b.opensVias ? "open" : "covered by the mask").\n\nFiles\n"
        s += list(names.map { n in "\(n): \(what.first { n.hasSuffix($0.key) }?.value ?? "")" })
        s += "\nPlacing list\nThe turn is counter-clockwise. “Rotation seen from top” is seen from the top for both sides. “Rotation seen from its side” is what you see when you look at the side the part is on. 0 degrees: pin 1 at the upper left, or left. “Mid X” and “Mid Y” are the zero of the footprint; for the footprints of the library that is the middle of the pads. Assemblers count differently: compare the preview of the assembler part by part.\n"
        s += "\nCheck\n" + (k.faults == 0 ? "No faults found.\n" : "\(k.faults) FAULTS WERE ACCEPTED BY THE USER:\n" + list(k.findings.filter(\.isFault).prefix(200).map(\.text)))
        let notes = k.findings.filter { !$0.isFault }
        if !notes.isEmpty { s += "\nNotes\n" + list(notes.prefix(200).map(\.text)) }
        return s + "\nNot checked\n" + list(Check.unchecked) + "\n" + Board.words + "\n"
    }

    /// Nil when stopped. Throws when what was written is not the board.
    public static func make(_ b: Board, memory: Fill.Memory? = nil, date: String, isStopped: @Sendable () -> Bool = { false }) throws(Trouble) -> Made? {
        guard b.outline.count > 2, Geo.selfCrossing(b.outline) == nil else { throw Trouble(.refused, "The board needs an outline that does not cross itself.") }
        if b.layers == 1, !b.vias.isEmpty { throw Trouble(.refused, "A board with one copper layer cannot have vias. Delete the vias or choose two layers.") }
        guard let r = Check.run(b, memory: memory, isStopped: isStopped) else { return nil }
        return try make(b, r.copper, r.fill, r.check, date: date, isStopped: isStopped)
    }
    static func make(_ b: Board, _ c: Copper, _ f: Fill, _ k: Check, date: String, change: ((inout [(name: String, data: Data)]) -> Void)? = nil, isStopped: () -> Bool = { false }) throws(Trouble) -> Made? {
        if let f = k.findings.first(where: { $0.kind == .incomplete }) { throw Trouble(.refused, "There are no files, because the check could not look at everything. " + f.text) }
        var files = write(b, c, f, k, date: date)
        change?(&files)
        if isStopped() { return nil }
        let zip = Zip.write(files), package = try Package(zip)
        guard let back = Readback(b, package, isStopped: isStopped) else { return nil }
        var wrong = back.wrong
        let items = Dictionary(c.items.indices.map { (c.items[$0].ref, $0) }) { a, _ in a }, names = Dictionary(b.nets.map { ($0.id, $0.name) }) { a, _ in a }
        let known = Set(k.findings.filter { $0.kind == .open }.flatMap(\.refs).compactMap { r -> String? in items[r].flatMap { names[c.items[$0].net] } })
        for n in back.open.subtracting(known).sorted() { wrong.append("\(n) does not hang together.") }
        wrong += unknown(back.short, b, c, f, k, items, names).map { $0.sorted().map(Readback.word).joined(separator: " and ") + " touch." }.sorted()
        wrong += places(b, c, f, back)
        if !wrong.isEmpty { throw Trouble(.damaged, "The written files are not the same as the board, so nothing was saved. This is a fault of the app.\n\n" + wrong.prefix(5).joined(separator: "\n")) }
        return isStopped() ? nil : Made(zip: zip, package: package, names: files.map(\.name))
    }
    /// Nets that touch in the files, although the check has not said so. One known short never hides another one.
    static func unknown(_ short: Set<Set<String>>, _ b: Board, _ c: Copper, _ f: Fill, _ k: Check, _ items: [Ref: Int], _ names: [Int: String]) -> Set<Set<String>> {
        guard !short.isEmpty else { return [] }
        var up: [String: String] = [:]
        func root(_ s: String) -> String { var s = s; while let n = up[s] { s = n }; return s }
        func join(_ x: String, _ y: String) { let x = root(x), y = root(y); if x != y { up[x] = y } }
        // Named as in Readback; copper without any net stands for itself
        func name(_ r: Ref) -> String? {
            if case .zone(let i) = r { return f.zones.first { $0.zone == i }.map { names[$0.net] ?? "\u{2}zone \(i)" } }
            guard let i = items[r] else { return nil }
            if let n = names[c.items[i].net] { return n }
            guard case .pad(let p, let j) = r, let part = c.partIndex[p].map({ b.parts[$0] }), let d = part.footprint.flatMap({ c.footprints[$0] })?.pads[j] else { return "\u{2}\(i)" }
            return "\u{1}\(part.name) \(d.number)"
        }
        // The files are read in lines up to 0.01 mm apart; copper nearer than that is seen as touching
        for x in k.findings where x.refs.count == 2 && (x.gap ?? .infinity) < 12_000 { if let p = name(x.refs[0]), let q = name(x.refs[1]) { join(p, q) } }
        for (i, a) in c.items.enumerated() where a.net == 0 { c.grid.each(c.boxes[i].grown(12_000)) { j in if c.items[j].net == 0, c.items[j].layers & a.layers != 0, a.blob.gap(c.items[j].blob) < 12_000 { join("\u{2}\(i)", "\u{2}\(j)") } } }
        return short.filter { Set($0.map(root)).count > 1 }
    }
    /// Looks at many places: copper on the board must be copper in the file, and the other way round.
    static func places(_ b: Board, _ c: Copper, _ f: Fill, _ back: Readback) -> [String] {
        var out: [String] = []
        let margin = 25_000.0
        for l in b.copper {
            guard let rows = back.layers[l], let box = b.box else { continue }
            let areas = f.zones.filter { $0.layer == l }.flatMap(\.pieces), step = max(100_000, Int((Double(box.width) * Double(box.height) / 60_000).squareRoot()))
            var y = box.y0 + 3
            while y < box.y1 {
                var x = box.x0 + (y - box.y0) * 7 % step
                while x < box.x1 {
                    let p = Pt(x, y)
                    // How far inside the copper; less than 0 is outside
                    var deep = -Double.infinity
                    c.grid.each(Box(p, p).grown(30_000)) { i in if c.items[i].layers & l.bit != 0 { deep = max(deep, Double(c.items[i].blob.r) - Blob.cores(c.items[i].blob.core, [p])) } }
                    for a in areas where a.box.grown(30_000).holds(p) { deep = max(deep, Double(a.r) - a.distance([p], within: a.r + 30_000)) }
                    let has = rows.piece(at: p) != nil
                    if deep > margin && !has || deep < -margin && has { out.append("\(l.title): the copper at \(Lengths.text(x)), \(Lengths.text(y)) is not as on the board."); if out.count > 5 { return out } }
                    x += step
                }
                y += step
            }
        }
        return out
    }
}
