import NovrinUI
import PCBCore
import SwiftUI

struct Inspector: View {
    let model: BoardModel
    let holder: CanvasHolder
    let actions: DocumentActions
    var body: some View {
        VStack(spacing: 10) {
            HStack(spacing: 2) {
                ForEach(BoardModel.Tab.allCases, id: \.self) { t in
                    let on = model.tab == t, n = t == .checks && model.isChecked && model.board != Board() ? model.faults : 0
                    Button { model.tab = t } label: {
                        HStack(spacing: 4) { Text(t.rawValue).font(.system(size: 12, weight: on ? .semibold : .regular)); if n > 0 { Text(n > 99 ? "99+" : "\(n)").font(.system(size: 10, weight: .bold)).padding(.horizontal, 5).padding(.vertical, 1).background(Color(hex: 0xB4261C), in: .capsule) } }
                            .lineLimit(1).fixedSize().frame(maxWidth: .infinity).frame(height: 27).background(.white.opacity(on ? 0.3 : 0), in: .rect(cornerRadius: 8)).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Show \(t.rawValue)\(n > 0 ? ", \(n) faults" : "")").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(2).background(.white.opacity(0.1), in: .rect(cornerRadius: 10))
            switch model.tab {
            case .selected: scrolled { SelectedView(model: model, holder: holder) }
            case .board: scrolled { SettingsView(model: model, holder: holder, actions: actions) }
            case .nets: NetsView(model: model)
            case .checks: ChecksView(model: model)
            }
        }
        .frame(maxHeight: .infinity, alignment: .top)
    }
    private func scrolled(@ViewBuilder _ content: () -> some View) -> some View {
        ScrollView { content().frame(width: 284, alignment: .leading).padding(.bottom, 10) }.scrollIndicators(.never)
    }
}

// MARK: What is selected

private struct SelectedView: View {
    let model: BoardModel
    let holder: CanvasHolder
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            if let r = model.one {
                switch r {
                case .part: if let p = model.part { PartView(model: model, part: p).id(p.id) }
                case .track(let i): if let t = model.board.tracks.first(where: { $0.id == i }) { track(t).id(i) }
                case .via(let i): if let v = model.board.vias.first(where: { $0.id == i }) { via(v).id(i) }
                case .zone(let i): if let z = model.board.zones.first(where: { $0.id == i }) { zone(z).id(i) }
                case .keepout(let i): if let k = model.board.keepouts.first(where: { $0.id == i }) { keepout(k).id(i) }
                case .hole(let i): if let h = model.board.holes.first(where: { $0.id == i }) { hole(h).id(i) }
                case .cutout(let i): if let c = model.board.cutouts.first(where: { $0.id == i }) { heading("Cut-out"); extent(c.points); remove }
                case .outline: heading("Outline of the board"); extent(model.board.outline); Hint("Pull the squares at the corners. A double click on the line adds a corner. The size can be typed in “Board”."); remove
                case .note(let i): if let n = model.board.notes.first(where: { $0.id == i }) { NoteView(model: model, note: n, remove: AnyView(remove)).id(i) }
                case .line(let i): if let l = model.board.lines.first(where: { $0.id == i }) { line(l).id(i) }
                case .pad, .net, .footprint: EmptyView()
                }
            } else if model.picked.count > 1 { several } else {
                heading("Nothing is selected")
                Hint("Click a part, a track or an area to see and change it. Pull a frame around several things.")
                let b = model.board, off = b.parts.count { $0.footprint == nil && !$0.isOff }
                if off > 0 { Hint("\(off) \(off == 1 ? "part has" : "parts have") no footprint yet. Select several of the same kind to give them one together.") }
                if b.parts.isEmpty == false { Text("\(b.parts.count) parts, \(b.nets.count) nets, \(b.tracks.count) tracks, \(b.vias.count) vias").font(.system(size: 12.5)) }
            }
        }
    }
    private func heading(_ s: String) -> some View { Text(s).font(.system(size: 17, weight: .medium)).accessibilityAddTraits(.isHeader) }
    private var remove: some View { Button("Delete") { model.delete(); holder.focus() }.buttonStyle(.chip) }
    private func netName(_ i: Int) -> String { model.board.net(i)?.name ?? "no net" }
    private func extent(_ p: [Pt]) -> some View { Text(Box(p).map { "\(Lengths.text($0.width)) × \(Lengths.text($0.height)) mm, \(p.count) corners" } ?? "").font(.system(size: 13)) }

    @ViewBuilder private var several: some View {
        let ids = model.pickedParts, parts = ids.compactMap(model.board.part)
        heading("\(model.picked.count) things")
        if !parts.isEmpty {
            FieldTitle("Footprint for \(parts.count) \(parts.count == 1 ? "part" : "parts")")
            FootprintMenu(model: model, parts: parts)
            let locked = parts.allSatisfy(\.isLocked)
            Toggle("Locked in place", isOn: Binding { locked } set: { model.lock($0) }).toggleStyle(.switch).controlSize(.small)
        }
        HStack(spacing: 6) { Button("Turn") { model.turn(900); holder.focus() }.buttonStyle(.chip); Button("Other Side") { model.flip(); holder.focus() }.buttonStyle(.chip).disabled(!model.canFlip); remove }
        let tracks = model.board.tracks.filter { model.picked.contains(.track($0.id)) }
        if !tracks.isEmpty {
            let w = tracks[0].width, same = tracks.allSatisfy { $0.width == w }
            ValueEntry("Width of \(tracks.count) tracks", mm: same ? w : nil, in: 50_000...20 * mm, even: true) { v in let r = model.picked; return model.attempt("Width of tracks", key: "widths") { b in for i in b.tracks.indices where r.contains(.track(b.tracks[i].id)) { b.tracks[i].width = v } } }
        }
    }
    @ViewBuilder private func track(_ t: Track) -> some View {
        heading("Track of \(netName(t.net))")
        ValueEntry("Width", mm: t.width, in: 50_000...20 * mm, even: true) { v in change(t.id, "Width of a track", "w") { $0.width = v } }
        if model.board.layers > 1 { Pick("Layer", t.layer, model.board.copper.map { ($0.title, $0) }) { l in _ = change(t.id, "Layer of a track", nil) { $0.layer = l }; model.layer = l } }
        Text("Length \(Lengths.text(Int(t.a.distance(t.b).rounded()) / 1000 * 1000)) mm").font(.system(size: 13))
        HStack(spacing: 6) {
            Button("Select the Whole Net") { model.pick(Set(model.board.tracks.filter { $0.net == t.net }.map { .track($0.id) } + model.board.vias.filter { $0.net == t.net }.map { .via($0.id) })) }.buttonStyle(.chip).disabled(t.net == 0)
            remove
        }
    }
    private func change(_ id: Int, _ title: String, _ key: String?, _ f: (inout Track) -> Void) -> String? { model.attempt(title, key: key.map { "track\(id)\($0)" }) { b in if let i = b.tracks.firstIndex(where: { $0.id == id }) { f(&b.tracks[i]) } } }
    @ViewBuilder private func via(_ v: Via) -> some View {
        heading("Via of \(netName(v.net))")
        ValueEntry("Diameter", mm: v.size, in: 200_000...10 * mm, even: true) { x in model.attempt("Size of a via", key: "via\(v.id)s") { b in if let i = b.vias.firstIndex(where: { $0.id == v.id }) { b.vias[i].size = x } } }
        ValueEntry("Hole", mm: v.hole, in: 100_000...6 * mm, even: true) { x in model.attempt("Hole of a via", key: "via\(v.id)h") { b in if let i = b.vias.firstIndex(where: { $0.id == v.id }) { b.vias[i].hole = x } } }
        Pick("Net", v.net, (v.net == 0 ? [("no net", 0)] : []) + model.board.nets.map { ($0.name, $0.id) }) { n in model.perform("Net of a via") { b in if let i = b.vias.firstIndex(where: { $0.id == v.id }) { b.vias[i].net = n } } }
        remove
    }
    @ViewBuilder private func zone(_ z: Zone) -> some View {
        let set = { (title: String, key: String, f: (inout Zone) -> Void) in model.attempt(title, key: "zone\(z.id)\(key)") { b in if let i = b.zones.firstIndex(where: { $0.id == z.id }) { f(&b.zones[i]) } } }
        heading("Copper area of \(netName(z.net))")
        Pick("Net", z.net, (z.net == 0 ? [("no net", 0)] : []) + model.board.nets.map { ($0.name, $0.id) }) { n in _ = set("Net of an area", "n") { $0.net = n }; model.endStep() }
        if model.board.layers > 1 { Pick("Layer", z.layer, model.board.copper.map { ($0.title, $0) }) { l in _ = set("Layer of an area", "l") { $0.layer = l }; model.endStep(); model.layer = l } }
        ValueEntry("Distance to other copper", mm: z.clearance, in: 0...20 * mm) { v in set("Distance of an area", "c") { $0.clearance = v } }
        ValueEntry("Thinnest place", mm: z.least, in: 50_000...20 * mm, even: true) { v in set("Thinnest place of an area", "m") { $0.least = v } }
        Toggle("Spokes to pads, for easy soldering", isOn: Binding { z.hasSpokes } set: { on in _ = set("Spokes", "s") { $0.hasSpokes = on } }).toggleStyle(.switch).controlSize(.small)
        if z.hasSpokes {
            HStack(alignment: .top, spacing: 8) {
                ValueEntry("Width of a spoke", mm: z.spoke, in: 50_000...20 * mm, even: true) { v in set("Spokes", "sw") { $0.spoke = v } }
                ValueEntry("Gap round the pad", mm: z.spokeGap, in: 0...20 * mm) { v in set("Spokes", "sg") { $0.spokeGap = v } }
            }
        }
        extent(z.points)
        remove
    }
    @ViewBuilder private func keepout(_ k: Keepout) -> some View {
        heading("Keep-out area")
        Pick("No copper on", k.layer, [("All layers", nil)] + model.board.copper.map { ($0.title, Optional($0)) }) { l in model.perform("Layer of a keep-out area") { b in if let i = b.keepouts.firstIndex(where: { $0.id == k.id }) { b.keepouts[i].layer = l } } }
        extent(k.points)
        remove
    }
    @ViewBuilder private func hole(_ h: Hole) -> some View {
        let set = { (key: String, f: (inout Hole) -> Void) in model.attempt("Change a hole", key: "hole\(h.id)\(key)") { b in if let i = b.holes.firstIndex(where: { $0.id == h.id }) { f(&b.holes[i]) } } }
        heading(h.a == h.b ? "Hole without copper" : "Slot without copper")
        ValueEntry(h.a == h.b ? "Diameter" : "Width", mm: h.size, in: 200_000...50 * mm, even: true) { v in set("s") { $0.size = v } }
        HStack(spacing: 4) { ForEach(Library.screws, id: \.title) { s in Button(s.title) { _ = set("q") { $0.size = s.size }; model.endStep() }.buttonStyle(.chip).help("\(Lengths.text(s.size)) mm, for a screw \(s.title)") } }
        HStack(alignment: .top, spacing: 8) {
            ValueEntry("X", mm: h.a.x) { v in set("x") { $0.b.x += v - $0.a.x; $0.a.x = v } }
            ValueEntry("Y", mm: h.a.y) { v in set("y") { $0.b.y += v - $0.a.y; $0.a.y = v } }
        }
        remove
    }
    @ViewBuilder private func line(_ l: Rule) -> some View {
        let set = { (key: String, f: (inout Rule) -> Void) in model.attempt("Change a line", key: "line\(l.id)\(key)") { b in if let i = b.lines.firstIndex(where: { $0.id == l.id }) { f(&b.lines[i]) } } }
        heading("Line on the print")
        ValueEntry("Width", mm: l.width, in: 50_000...5 * mm, even: true) { v in set("w") { $0.width = v } }
        Choice("Side", ["Top", "Bottom"], l.isBack ? 1 : 0) { n in _ = set("b") { $0.isBack = n == 1 } }
        remove
    }
}

private struct NoteView: View {
    let model: BoardModel, note: Note, remove: AnyView
    @FocusState private var writes: Bool
    var body: some View {
        let set = { (key: String, f: (inout Note) -> Void) in model.attempt("Change a text", key: "note\(note.id)\(key)") { b in if let i = b.notes.firstIndex(where: { $0.id == note.id }) { f(&b.notes[i]) } } }
        VStack(alignment: .leading, spacing: 12) {
            Text("Text on the print").font(.system(size: 17, weight: .medium)).accessibilityAddTraits(.isHeader)
            TextEntry(title: "Text", text: note.text) { t in _ = set("t") { $0.text = t } }.focused($writes)
            HStack(alignment: .top, spacing: 8) {
                ValueEntry("Height", mm: note.height, in: 200_000...50 * mm) { v in set("h") { $0.height = v } }
                ValueEntry("Line width", mm: note.width, in: 50_000...5 * mm, even: true) { v in set("w") { $0.width = v } }
            }
            ValueEntry("Turned by", angle: note.angle) { v in set("a") { $0.angle = v } }
            Choice("Side", ["Top", "Bottom"], note.isBack ? 1 : 0) { n in if (n == 1) != note.isBack { model.flip() } }
            Hint("On the bottom side the text is mirrored, so that it reads right when the board is turned over.")
            remove
        }
        .onAppear { take() }.onChange(of: model.wants) { take() }
    }
    private func take() { if model.wants == .text { model.wants = nil; writes = true } }
}

/// Footprints in groups; those without a pad for every pin come apart, and say so.
struct FootprintMenu: View {
    let model: BoardModel, parts: [Part]
    var body: some View {
        let ids = Set(parts.map(\.footprint)), now = ids.count == 1 ? ids.first! : nil
        let name = ids.count > 1 ? "different ones" : model.board.footprint(now)?.title ?? "none yet"
        Menu {
            let own = model.board.footprints.filter(\.isOwn)
            let groups = (own.isEmpty ? [] : [("Own", own)]) + Library.groups.map { ($0.title, $0.all) }
            let fits = { (f: Footprint) in parts.allSatisfy { model.board.fits(f, $0) } }
            ForEach(groups, id: \.0) { title, all in let good = all.filter(fits); if !good.isEmpty { Menu(title) { ForEach(good) { item($0) } } } }
            Divider()
            Menu("Pad numbers do not match") { ForEach(groups, id: \.0) { title, all in let rest = all.filter { !fits($0) }; if !rest.isEmpty { Menu(title) { ForEach(rest) { item($0) } } } } }
            if now != nil || ids.count > 1 { Divider(); Button("No Footprint") { set(nil) } }
        } label: {
            HStack(spacing: 4) { Text(name).lineLimit(1).truncationMode(.middle); Spacer(minLength: 0); Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .semibold)).opacity(0.7) }
                .font(.system(size: 13)).padding(.horizontal, 9).frame(height: 28).background(.white.opacity(0.13), in: .rect(cornerRadius: 7)).overlay(RoundedRectangle(cornerRadius: 7).strokeBorder(now == nil ? Tone.warning.opacity(0.8) : .white.opacity(0.16))).contentShape(Rectangle())
        }
        .menuStyle(.button).buttonStyle(.plain).accessibilityLabel("Footprint: \(name)")
    }
    private func item(_ f: Footprint) -> some View { Button(f.title) { set(f) } }
    private func set(_ f: Footprint?) { let ids = parts.map(\.id); model.perform("Choose a footprint") { b in for i in ids { b.setFootprint(i, f) } } }
}

private struct PartView: View {
    let model: BoardModel, part: Part
    @FocusState private var writes: Bool
    var body: some View {
        let p = part, id = p.id, f = model.board.footprint(p.footprint)
        VStack(alignment: .leading, spacing: 12) {
            HStack { Text(p.name.isEmpty ? "Part" : p.name).font(.system(size: 17, weight: .medium)).lineLimit(1).accessibilityAddTraits(.isHeader); if p.isLocked { Image(systemName: "lock.fill").font(.system(size: 11)).accessibilityLabel("locked") } }
            HStack(alignment: .top, spacing: 8) {
                TextEntry(title: "Name", text: p.name) { t in model.change(part: id, "Name of a part", key: "part\(id)n") { $0.name = t } }.focused($writes)
                TextEntry(title: "Value", text: p.value) { t in model.change(part: id, "Value of a part", key: "part\(id)v") { $0.value = t } }
            }
            VStack(alignment: .leading, spacing: 4) {
                FieldTitle("Footprint")
                FootprintMenu(model: model, parts: [p])
                if !p.wish.isEmpty { Hint("The diagram asks for: \(p.wish)") }
                if let f, !f.isCompared { Button { model.footprint = f.id; model.page = .footprints } label: { Label("Check against the datasheet", systemImage: "exclamationmark.triangle.fill").font(.system(size: 12)).foregroundStyle(Tone.warning).contentShape(Rectangle()) }.buttonStyle(.plain).help("Shows the footprint with its sizes") }
            }
            HStack(alignment: .top, spacing: 8) {
                ValueEntry("X", mm: p.at.x) { v in model.change(part: id, "Place of a part", key: "part\(id)x") { $0.at.x = v } }
                ValueEntry("Y", mm: p.at.y) { v in model.change(part: id, "Place of a part", key: "part\(id)y") { $0.at.y = v } }
                ValueEntry("Turned by", angle: p.angle) { v in model.attempt("Turn", key: "part\(id)a") { b in if let i = b.parts.firstIndex(where: { $0.id == id }) { b.turnPart(i, by: v - b.parts[i].angle) } } }
            }
            .disabled(p.isLocked)
            Choice("Side", ["Top", "Bottom"], p.isBack ? 1 : 0) { n in if (n == 1) != p.isBack { model.flip() } }.disabled(p.isLocked)
            VStack(alignment: .leading, spacing: 7) {
                Toggle("Locked in place", isOn: Binding { p.isLocked } set: { model.lock($0) })
                Toggle("Name on the print", isOn: Binding { p.showsName } set: { v in model.change(part: id, "Print of a part") { $0.showsName = v } })
                Toggle("Value on the print", isOn: Binding { p.showsValue } set: { v in model.change(part: id, "Print of a part") { $0.showsValue = v } })
                Toggle("Not on this board", isOn: Binding { p.isOff } set: { v in model.change(part: id, "Part on the board") { $0.isOff = v } }).help("For parts beside the board. Their pins are not checked")
            }
            .toggleStyle(.switch).controlSize(.small).font(.system(size: 12.5))
            TextEntry(title: "Order number", text: p.order) { t in model.change(part: id, "Order number", key: "part\(id)o") { $0.order = t } }
            if let f, !p.isOff { PinsView(model: model, part: p, footprint: f) }
            Button("Delete") { model.delete() }.buttonStyle(.chip).disabled(p.isLocked)
        }
        .onAppear { take() }.onChange(of: model.wants) { take() }
    }
    private func take() { if model.wants == .name { model.wants = nil; writes = true } }
}

/// Each pad with its net. Pins of the diagram without a pad come first: they are named, never guessed.
private struct PinsView: View {
    let model: BoardModel, part: Part, footprint: Footprint
    private struct Row: Identifiable { let id: String; let pins: [String]; let net: Int? }
    var body: some View {
        let b = model.board, mine = b.nets.flatMap { n in n.pins.filter { $0.part == part.id }.map { (pin: $0.pin, net: n.id) } }
        var seen: Set<String> = []
        let numbers = footprint.pads.filter { $0.kind != .bare && seen.insert(Texts.key($0.number)).inserted }.map(\.number).sorted(by: Texts.before)
        let by = Dictionary(grouping: mine) { Texts.key(part.pad(for: $0.pin)) }
        let lost = mine.filter { !seen.contains(Texts.key(part.pad(for: $0.pin))) }.sorted { Texts.before($0.pin, $1.pin) }
        let rows = numbers.map { n in Row(id: n, pins: by[Texts.key(n)]?.map(\.pin) ?? [], net: by[Texts.key(n)]?.first?.net) }
        VStack(alignment: .leading, spacing: 6) {
            Heading("Pads and nets")
            if !lost.isEmpty {
                Hint("These pins of the diagram have no pad. Choose the pad from the datasheet of the part.")
                ForEach(lost, id: \.pin) { l in
                    HStack(spacing: 6) {
                        Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 11)).foregroundStyle(Tone.warning).accessibilityHidden(true)
                        Text("Pin \(l.pin)").font(.system(size: 12.5, weight: .medium)).lineLimit(1); Spacer(minLength: 4)
                        Pick("Pad for pin \(l.pin)", String?.none, [("choose", nil)] + numbers.map { ($0, Optional($0)) }, inTable: true) { n in if let n { model.change(part: part.id, "Pad for a pin") { $0.pins[l.pin] = n } } }.frame(width: 96)
                    }
                }
            }
            LazyVStack(spacing: 4) {
                ForEach(rows) { r in
                    HStack(spacing: 6) {
                        Text(r.id).font(.system(size: 12.5, weight: .semibold)).monospacedDigit().lineLimit(1).frame(width: 40, alignment: .leading)
                        if let n = r.pins.first, r.pins.count > 1 || Texts.key(n) != Texts.key(r.id) {
                            Button { model.change(part: part.id, "Pad for a pin") { q in for x in r.pins { q.pins[x] = nil } } } label: { Text("pin \(r.pins.joined(separator: ", "))").font(.system(size: 11)).lineLimit(1).foregroundStyle(Tone.secondary).contentShape(Rectangle()) }.buttonStyle(.plain).help("Take the pin off this pad again")
                        }
                        Spacer(minLength: 2)
                        Pick("Net of pad \(r.id)", r.net, [("no net", nil)] + b.nets.map { ($0.name, Optional($0.id)) } + [("New net", -1)], inTable: true) { set(r, $0) }.frame(width: 140)
                    }
                }
            }
        }
    }
    private func set(_ r: Row, _ n: Int?) {
        let id = part.id
        model.perform("Net of a pad") { b in
            let net = n == -1 ? b.addNet(b.freeNet()) : n
            for p in r.pins.isEmpty ? [r.id] : r.pins { b.setNet(Net.Pin(id, p), net) }
        }
    }
}
extension Board {
    func freeNet() -> String { let used = Set(nets.map { Texts.name($0.name) }); return (1...).lazy.map { "NET\($0)" }.first { !used.contains($0) }! }
}

// MARK: Board and rules

private struct SettingsView: View {
    let model: BoardModel
    let holder: CanvasHolder
    let actions: DocumentActions
    var body: some View {
        let b = model.board
        VStack(alignment: .leading, spacing: 12) {
            TextEntry(title: "Title", text: b.title) { t in model.perform("Title", key: "title") { $0.title = t } }
            HStack(alignment: .top, spacing: 8) {
                TextEntry(title: "Revision", text: b.revision) { t in model.perform("Revision", key: "revision") { $0.revision = t } }
                TextEntry(title: "Date", text: b.date, hint: "today") { t in model.perform("Date", key: "date") { $0.date = t } }
            }
            Choice("Copper layers", ["1", "2", "4"], [1, 2, 4].firstIndex(of: b.layers)) { n in setLayers([1, 2, 4][n]) }
            if b.layers == 1 { Hint("The only copper is at the bottom. Wired parts go on the top, soldered parts on the bottom.") }
            size
            ValueEntry("Thickness of the board", mm: b.thickness, in: 200_000...10 * mm) { v in model.attempt("Thickness", key: "thickness") { $0.thickness = v } }
            Toggle("Vias without solder mask", isOn: Binding { b.opensVias } set: { v in model.perform("Mask of vias") { $0.opensVias = v } }).toggleStyle(.switch).controlSize(.small).font(.system(size: 12.5))
            Heading("Rules").padding(.top, 4)
            Hint("Take these from the page of your factory. For mains voltage a qualified person has to choose the distances.")
            LazyVGrid(columns: [GridItem(.fixed(138), spacing: 8, alignment: .top), GridItem(.fixed(138), alignment: .top)], spacing: 10) {
                ForEach(Rules.fields, id: \.key) { f in ValueEntry(f.title, mm: b.rules[keyPath: f.path], in: f.range, even: f.key == "width") { v in model.attempt(f.title, key: "rule-\(f.key)") { $0.rules[keyPath: f.path] = v } } }
            }
            Heading("Classes of nets").padding(.top, 4)
            Hint("The larger distance counts. Give each net its class in “Nets”.")
            ForEach(Array(b.classes.enumerated()), id: \.offset) { i, c in ClassView(model: model, index: i, group: c) }
            Button("Add a Class") { model.perform("Add a class") { b in let used = Set(b.classes.map(\.name)); var c = b.classes[0]; c.name = (1...).lazy.map { "Class \($0)" }.first { !used.contains($0) }!; b.classes.append(c) } }.buttonStyle(.chip)
        }
    }
    private func setLayers(_ n: Int) {
        guard n != model.board.layers else { return }
        let bits = n == 1 ? Layer.bottom.bit : n == 2 ? Layer.top.bit | Layer.bottom.bit : 15, b = model.board
        let lost = b.tracks.count { $0.layer.bit & bits == 0 } + b.zones.count { $0.layer.bit & bits == 0 }
        guard lost == 0 else { return model.say("\(lost) \(lost == 1 ? "track or area is" : "tracks or areas are") on a layer that would go. Move or delete \(lost == 1 ? "it" : "them") first.") }
        model.perform("Number of copper layers") { b in b.layers = n; for i in b.keepouts.indices { if let l = b.keepouts[i].layer, l.bit & bits == 0 { b.keepouts[i].layer = nil } } }
    }
    @ViewBuilder private var size: some View {
        let o = model.board.outline, box = model.board.box, isBox = o.isEmpty || o.count == 4 && box.map { Set($0.corners) == Set(o) } == true
        if isBox {
            HStack(alignment: .top, spacing: 8) {
                ValueEntry("Width of the board", mm: box?.width ?? 0, in: mm...Lengths.farthest) { v in model.setSize(v, max(mm, box?.height ?? v), key: "width") }
                ValueEntry("Height of the board", mm: box?.height ?? 0, in: mm...Lengths.farthest) { v in model.setSize(max(mm, box?.width ?? v), v, key: "height") }
            }
        } else if let box { FieldTitle("Outline"); Text("\(Lengths.text(box.width)) × \(Lengths.text(box.height)) mm, drawn with \(o.count) corners").font(.system(size: 13)) }
        Button("Outline from DXF…", action: actions.outline).buttonStyle(.chip)
    }
}
private struct ClassView: View {
    let model: BoardModel, index: Int, group: NetClass
    var body: some View {
        let set = { (key: String, f: (inout NetClass) -> Void) in model.attempt("Change a class", key: "class\(index)\(key)") { b in if b.classes.indices.contains(index) { f(&b.classes[index]) } } }
        VStack(alignment: .leading, spacing: 8) {
            HStack {
                if index == 0 { Text(group.name).font(.system(size: 13, weight: .semibold)) } else {
                    ValueEntry("Name of the class", name: group.name) { t in
                        if model.board.classes.indices.contains(where: { $0 != index && model.board.classes[$0].name == t }) { return "There is a class with this name." }
                        let old = group.name
                        return model.attempt("Name of a class", key: "class\(index)n") { b in guard b.classes.indices.contains(index) else { return }; let was = b.classes[index].name; b.classes[index].name = t; for i in b.nets.indices where b.nets[i].group == was || b.nets[i].group == old { b.nets[i].group = t } }
                    }
                    IconButton(symbol: "trash", help: "Delete the class \(group.name)") { model.perform("Delete a class") { b in b.classes.remove(at: index); for i in b.nets.indices where b.nets[i].group == group.name { b.nets[i].group = NetClass.standard } } }
                }
            }
            LazyVGrid(columns: [GridItem(.fixed(125), spacing: 8, alignment: .top), GridItem(.fixed(125), alignment: .top)], spacing: 8) {
                ValueEntry("Distance", mm: group.clearance, in: 50_000...20 * mm) { v in set("c") { $0.clearance = v } }
                ValueEntry("Track", mm: group.width, in: 50_000...20 * mm, even: true) { v in set("w") { $0.width = v } }
                ValueEntry("Via", mm: group.via, in: 200_000...10 * mm, even: true) { v in set("v") { $0.via = v } }
                ValueEntry("Hole of the via", mm: group.viaHole, in: 100_000...6 * mm, even: true) { v in set("h") { $0.viaHole = v } }
            }
        }
        .padding(10).background(.white.opacity(0.07), in: .rect(cornerRadius: 10)).accessibilityElement(children: .contain).accessibilityLabel("Class \(group.name)")
    }
}

// MARK: Nets

private struct NetsView: View {
    let model: BoardModel
    @State private var search = ""
    var body: some View {
        let words = search.trimmingCharacters(in: .whitespaces), all = model.board.nets.filter { words.isEmpty || $0.name.localizedCaseInsensitiveContains(words) }
        let open = Dictionary(grouping: model.joins?.open ?? [], by: \.net).mapValues(\.count), sum = open.values.reduce(0, +)
        VStack(alignment: .leading, spacing: 10) {
            Text(!model.isChecked ? "Checking…" : sum == 0 ? (model.board.nets.isEmpty ? "No nets yet" : "Everything is connected") : "\(sum) \(sum == 1 ? "connection is" : "connections are") missing").font(.system(size: 16, weight: .medium))
            HStack(spacing: 6) {
                Button("Connect All") { model.connectAll() }.buttonStyle(.chip).disabled(sum == 0 || model.routing != nil).help("Looks for a way for each missing connection. Only what passes the whole check is taken")
                Button("Add a Net") { var id = 0; if model.perform("Add a net", { id = $0.addNet($0.freeNet()) }) { model.lit = id } }.buttonStyle(.chip)
            }
            TextEntry(title: "Search nets", text: search, hint: "Search nets", hasTitle: false) { search = $0 }
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(all) { n in
                        let on = model.lit == n.id
                        VStack(alignment: .leading, spacing: 8) {
                            Button { model.lit = on ? nil : n.id; model.page = .board; model.tool = .select } label: {
                                HStack(spacing: 6) {
                                    Text(n.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1); Spacer(minLength: 2)
                                    if let k = open[n.id] { Text("\(k) open").font(.system(size: 11)).foregroundStyle(Tone.warning) }
                                    Text("\(n.pins.count) \(n.pins.count == 1 ? "pin" : "pins")").font(.system(size: 11)).foregroundStyle(Tone.secondary)
                                }
                                .frame(height: 20).contentShape(Rectangle())
                            }
                            .buttonStyle(.plain).accessibilityLabel("Net \(n.name), \(n.pins.count) pins\(open[n.id].map { ", \($0) open" } ?? "")").accessibilityAddTraits(on ? .isSelected : [])
                            if on { details(n, open[n.id] ?? 0) }
                        }
                        .padding(.horizontal, 9).padding(.vertical, 4).background(.white.opacity(on ? 0.16 : 0.07), in: .rect(cornerRadius: 8))
                    }
                }
                .frame(width: 284).padding(.bottom, 10)
            }
            .scrollIndicators(.never)
        }
    }
    @ViewBuilder private func details(_ n: Net, _ open: Int) -> some View {
        ValueEntry("Name", name: n.name) { t in
            if model.board.nets.contains(where: { $0.id != n.id && Texts.name($0.name) == Texts.name(t) }) { return "There is a net with this name." }
            return model.attempt("Name of a net", key: "net\(n.id)") { b in if let i = b.nets.firstIndex(where: { $0.id == n.id }) { b.nets[i].name = t } }
        }.id(n.id)
        Pick("Class", n.group, model.board.classes.map { ($0.name, $0.name) }) { g in model.perform("Class of a net") { b in if let i = b.nets.firstIndex(where: { $0.id == n.id }) { b.nets[i].group = g } } }
        let names = Dictionary(model.board.parts.map { ($0.id, $0.name) }) { a, _ in a }
        Text(n.pins.map { "\(names[$0.part] ?? "?")·\($0.pin)" }.sorted(by: Texts.before).joined(separator: "  ")).font(.system(size: 12)).foregroundStyle(Tone.secondary).fixedSize(horizontal: false, vertical: true)
        HStack(spacing: 6) {
            Button("Connect This Net") { model.connect(net: n.id) }.buttonStyle(.chip).disabled(open == 0 || model.routing != nil)
            Button("Delete Net") {
                guard !model.board.tracks.contains(where: { $0.net == n.id }), !model.board.vias.contains(where: { $0.net == n.id }), !model.board.zones.contains(where: { $0.net == n.id }) else { return model.say("\(n.name) still has tracks, vias or areas. Delete them first.") }
                model.perform("Delete a net") { $0.nets.removeAll { $0.id == n.id } }
            }.buttonStyle(.chip)
        }
        .padding(.bottom, 4)
    }
}

// MARK: Checks

private struct ChecksView: View {
    let model: BoardModel
    private var summary: String {
        if !model.isChecked { return "Checking…" }
        let f = model.faults, n = model.findings.count - f
        if f + n == 0 { return "Nothing found by these checks" }
        return [f > 0 ? "\(f) \(f == 1 ? "fault" : "faults")" : "", n > 0 ? "\(n) to look at" : ""].filter { !$0.isEmpty }.joined(separator: ", ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 7) {
                Text(summary).font(.system(size: 16, weight: .medium)).fixedSize(horizontal: false, vertical: true)
                if !model.isChecked { ProgressView().controlSize(.mini) }
            }
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(model.findings) { f in
                        Button { model.show(f); if model.page == .board, model.tab != .nets { model.tab = .checks } } label: {
                            HStack(alignment: .top, spacing: 8) {
                                Image(systemName: f.isFault ? "xmark.octagon.fill" : "exclamationmark.triangle.fill").foregroundStyle(f.isFault ? Color(hex: 0xFF9C8C) : Tone.warning).font(.system(size: 12)).padding(.top, 1)
                                VStack(alignment: .leading, spacing: 2) {
                                    Text(f.text).font(.system(size: 12.5)).multilineTextAlignment(.leading).fixedSize(horizontal: false, vertical: true)
                                    Text(f.kind.title + (f.layer.map { ", \($0.title.lowercased())" } ?? "")).font(.system(size: 11)).foregroundStyle(Tone.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .padding(9).background(.white.opacity(0.08), in: .rect(cornerRadius: 9)).contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("\(f.isFault ? "Fault" : "To look at"): \(f.text)").accessibilityHint("Shows the place")
                    }
                    VStack(alignment: .leading, spacing: 5) {
                        Heading("Not checked")
                        ForEach(Check.unchecked, id: \.self) { Hint("• " + $0) }
                    }
                    .padding(.top, 8)
                }
                .frame(width: 284).padding(.bottom, 10)
            }
            .scrollIndicators(.never)
        }
    }
}
