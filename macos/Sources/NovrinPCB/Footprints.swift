import NovrinUI
import PCBCore
import SwiftUI

/// All footprints with their sizes, and the editor for own ones.
struct FootprintsPage: View {
    let model: BoardModel
    @State private var search = ""
    private var now: Footprint? { model.footprint.flatMap { model.board.footprint($0) ?? Library.byID[$0] } ?? model.board.footprints.first ?? Library.all.first }
    var body: some View {
        HStack(spacing: 12) {
            list.frame(width: 200)
            if let f = now {
                VStack(spacing: 10) {
                    FootprintPicture(footprint: f, look: model.isLight ? .light : .dark, edge: 30).background(Color(cgColor: (model.isLight ? Look.light : .dark).plate)).clipShape(.rect(cornerRadius: 14)).overlay(RoundedRectangle(cornerRadius: 14).strokeBorder(Tone.edge))
                    PadTable(model: model, footprint: f).frame(height: 250).id(f.id)
                }
                ScrollView { DetailView(model: model, footprint: f).id(f.id).frame(width: 260, alignment: .leading).padding(.bottom, 10) }.scrollIndicators(.never).frame(width: 260)
            }
        }
    }
    private var list: some View {
        let words = search.trimmingCharacters(in: .whitespaces), here = model.board.footprints.sorted { Texts.before($0.title, $1.title) }
        let groups = ([("In this board", here)] + Library.groups.map { ($0.title, $0.all) }).map { ($0.0, words.isEmpty ? $0.1 : $0.1.filter { $0.title.localizedCaseInsensitiveContains(words) }) }
        return VStack(spacing: 8) {
            TextEntry(title: "Search footprints", text: search, hint: "Search footprints", hasTitle: false) { search = $0 }
            Button("New Own Footprint") { create() }.buttonStyle(.chip).frame(maxWidth: .infinity, alignment: .leading)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 3) {
                    ForEach(groups, id: \.0) { title, all in
                        if !all.isEmpty {
                            Text(title).font(.system(size: 12, weight: .semibold)).foregroundStyle(Tone.secondary).padding(.top, 8).accessibilityAddTraits(.isHeader)
                            // The same footprint can stand in two groups
                            ForEach(all.map { (id: title + $0.id, f: $0) }, id: \.id) { _, f in
                                let on = now?.id == f.id
                                Button { model.footprint = f.id } label: {
                                    HStack(spacing: 6) { Text(f.title).font(.system(size: 12.5)).lineLimit(1).truncationMode(.middle); Spacer(minLength: 0); if model.board.footprint(f.id)?.isCompared == true { Image(systemName: "checkmark.seal.fill").font(.system(size: 11)).accessibilityLabel("compared") } }
                                        .padding(.horizontal, 8).frame(height: 24).background(.white.opacity(on ? 0.28 : 0.07), in: .rect(cornerRadius: 7)).contentShape(Rectangle())
                                }
                                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                            }
                        }
                    }
                }
                .frame(width: 200)
            }
            .scrollIndicators(.never)
        }
    }
    private func create() {
        var id = ""
        let one = Pad("1", .smd, at: Pt(-mm, 0), mm, 1_200_000, corner: 200_000), two = Pad("2", .smd, at: Pt(mm, 0), mm, 1_200_000, corner: 200_000)
        var f = Footprint(id: "own-x", title: "Own footprint", note: "Drawn by hand.", pads: [one, two], lines: [], body: Box(-1_600_000, -800_000, 1_600_000, 800_000), tall: mm)
        f.printBody()
        if model.perform("New footprint", { b in id = b.ownCopy(f); if let i = b.footprints.firstIndex(where: { $0.id == id }) { b.footprints[i].title = "Own footprint \(id.dropFirst(4))" } }) { model.footprint = id }
    }
}
extension BoardModel {
    @discardableResult func change(footprint id: String, _ title: String, key: String? = nil, _ f: (inout Footprint) -> Void) -> String? {
        attempt(title, key: key.map { "foot\(id)\($0)" }) { b in if let i = b.footprints.firstIndex(where: { $0.id == id }) { f(&b.footprints[i]) } }
    }
}

private struct DetailView: View {
    let model: BoardModel, footprint: Footprint
    var body: some View {
        let f = footprint, id = f.id, own = f.isOwn, users = model.board.parts.filter { $0.footprint == id }.map(\.name).sorted(by: Texts.before), compared = model.board.footprint(id)?.isCompared == true
        VStack(alignment: .leading, spacing: 12) {
            if own { TextEntry(title: "Title", text: f.title) { t in model.change(footprint: id, "Title of a footprint", key: "t") { $0.title = t } } } else { Text(f.title).font(.system(size: 17, weight: .medium)).fixedSize(horizontal: false, vertical: true).accessibilityAddTraits(.isHeader) }
            if own { TextEntry(title: "Where the sizes come from", text: f.note, lines: 1...5) { t in model.change(footprint: id, "Note of a footprint", key: "n") { $0.note = t } } } else { Hint(f.note) }
            VStack(alignment: .leading, spacing: 6) {
                if !compared { Label(Library.check, systemImage: "exclamationmark.triangle.fill").font(.system(size: 13, weight: .medium)).foregroundStyle(Tone.warning) }
                Toggle("I compared it with the datasheet", isOn: Binding { compared } set: { v in model.perform("Compared with the datasheet") { b in b.take(f); if let i = b.footprints.firstIndex(where: { $0.id == id }) { b.footprints[i].isCompared = v }; b.dropUnused() } }).toggleStyle(.switch).controlSize(.small).font(.system(size: 12.5))
            }
            Text("Body \(Lengths.text(f.body.width)) × \(Lengths.text(f.body.height)) mm\nHeight \(Lengths.text(f.tall)) mm\n\(f.pads.count { $0.kind != .bare }) pads").font(.system(size: 13))
            if !users.isEmpty { Hint("Used by \(users.prefix(40).joined(separator: ", "))\(users.count > 40 ? " and \(users.count - 40) more" : "").") }
            if own {
                Heading("Body")
                HStack(alignment: .top, spacing: 8) {
                    ValueEntry("Width of the body", mm: f.body.width, in: 0...200 * mm, even: true) { v in model.change(footprint: id, "Body", key: "bw") { let m = $0.body.middle.x; $0.body = Box(m - v / 2, $0.body.y0, m + v / 2, $0.body.y1) } }
                    ValueEntry("Height of the body", mm: f.body.height, in: 0...200 * mm, even: true) { v in model.change(footprint: id, "Body", key: "bh") { let m = $0.body.middle.y; $0.body = Box($0.body.x0, m - v / 2, $0.body.x1, m + v / 2) } }
                }
                ValueEntry("Height above the board", mm: f.tall, in: 0...100 * mm) { v in model.change(footprint: id, "Height", key: "tall") { $0.tall = v } }
                Button("Draw the Body on the Print") { model.change(footprint: id, "Print of a footprint") { $0.printBody() } }.buttonStyle(.chip)
                Hint("Draws the outline with gaps at the pads, and a dot beside the first pad. Use it again after you moved pads.")
            }
            Button("Place on the Board") { model.page = .board; model.tool = .part(id) }.buttonStyle(.chip)
            Button(own ? "Make a Copy" : "Make an Own Copy to Change") { var n = ""; if model.perform("Copy a footprint", { n = $0.ownCopy(f) }) { model.footprint = n } }.buttonStyle(.chip)
            if own { Button("Delete This Footprint") { model.perform("Delete a footprint") { $0.footprints.removeAll { $0.id == id } } }.buttonStyle(.chip).disabled(!users.isEmpty) }
        }
    }
}

private struct PadTable: View {
    let model: BoardModel, footprint: Footprint
    private static let columns: [(String, Double)] = [("Number", 50), ("Kind", 86), ("X", 58), ("Y", 58), ("Width", 56), ("Height", 56), ("Corner", 50), ("Hole", 50), ("Paste", 80)]
    var body: some View {
        let own = footprint.isOwn
        VStack(spacing: 0) {
            HStack(spacing: 4) { ForEach(Self.columns, id: \.0) { Text($0.0).font(.system(size: 11.5, weight: .semibold)).frame(width: $0.1, alignment: .leading) }; Spacer(minLength: 0); if own { Button(action: add) { Image(systemName: "plus") }.controlSize(.small).accessibilityLabel("Add a Pad").help("Add a pad") } }
                .padding(.horizontal, 10).frame(height: 32).foregroundStyle(Tone.inkSecondary)
            Rectangle().fill(Tone.rule).frame(height: 1)
            ScrollView([.vertical]) {
                LazyVStack(spacing: own ? 4 : 2) { ForEach(Array(footprint.pads.enumerated()), id: \.offset) { i, p in if own { edit(i, p) } else { show(p) } } }.padding(.horizontal, 10).padding(.vertical, 6)
            }
        }
        .background(Tone.paper, in: .rect(cornerRadius: 12)).foregroundStyle(Tone.ink).environment(\.colorScheme, .light)
        .accessibilityElement(children: .contain).accessibilityLabel("Pads, millimetres")
    }
    private static func word(_ k: Pad.Kind) -> String { k == .smd ? "on top" : k == .through ? "with hole" : "bare hole" }
    private static func word(_ k: Pad.Paste) -> String { k == .full ? "full" : k == .windows ? "4 windows" : "none" }
    private func show(_ p: Pad) -> some View {
        let bare = p.kind == .bare
        let words = [p.number, Self.word(p.kind), Lengths.text(p.at.x), Lengths.text(p.at.y), bare ? "" : Lengths.text(p.width), bare ? "" : Lengths.text(p.height), bare ? "" : Lengths.text(p.corner), p.hole > 0 ? Lengths.text(p.hole) : "", p.kind == .smd ? Self.word(p.paste) : ""]
        return HStack(spacing: 4) { ForEach(Array(words.enumerated()), id: \.offset) { i, w in Text(w).font(.system(size: 12.5)).monospacedDigit().lineLimit(1).frame(width: Self.columns[i].1, alignment: .leading) }; Spacer(minLength: 0) }.frame(height: 20).accessibilityElement(children: .combine)
    }
    private func set(_ i: Int, _ key: String, _ f: (inout Pad) -> Void) -> String? { model.change(footprint: footprint.id, "Change a pad", key: "pad\(i)\(key)") { if $0.pads.indices.contains(i) { f(&$0.pads[i]) } } }
    private func length(_ title: String, _ i: Int, _ key: String, _ v: Int, _ range: ClosedRange<Int>, even: Bool = false, _ width: Double, off: Bool = false, _ f: @escaping (inout Pad, Int) -> Void) -> some View {
        ValueEntry("\(title) of pad \(i + 1)", mm: v, in: range, even: even, inTable: true, tell: { model.say($0) }) { v in set(i, key) { f(&$0, v) } }.frame(width: width).disabled(off).opacity(off ? 0.35 : 1)
    }
    private func edit(_ i: Int, _ p: Pad) -> some View {
        let bare = p.kind == .bare, far = 200 * mm, c = Self.columns
        return HStack(spacing: 4) {
            ValueEntry("Number of pad \(i + 1)", name: p.number, inTable: true, tell: { model.say($0) }) { t in set(i, "n") { $0.number = t } }.frame(width: c[0].1).disabled(bare)
            Pick("Kind of pad \(i + 1)", p.kind, Pad.Kind.allCases.map { (Self.word($0), $0) }, inTable: true) { k in _ = set(i, "k") { q in
                q.kind = k
                if k == .smd { q.hole = 0 } else if q.hole == 0 { q.hole = 800_000 }
                if k == .through { q.width = max(q.width, q.hole + 600_000); q.height = max(q.height, q.hole + 600_000) }
                if k != .bare, q.number.isEmpty { q.number = "\(i + 1)" }
            }; model.endStep() }.frame(width: c[1].1)
            length("X", i, "x", p.at.x, -far...far, c[2].1) { $0.at.x = $1 }
            length("Y", i, "y", p.at.y, -far...far, c[3].1) { $0.at.y = $1 }
            length("Width", i, "w", p.width, 100_000...50 * mm, even: true, c[4].1, off: bare) { $0.width = $1; $0.corner = min($0.corner, min($0.width, $0.height) / 2) }
            length("Height", i, "h", p.height, 100_000...50 * mm, even: true, c[5].1, off: bare) { $0.height = $1; $0.corner = min($0.corner, min($0.width, $0.height) / 2) }
            length("Corner", i, "c", p.corner, 0...max(0, min(p.width, p.height) / 2), c[6].1, off: bare) { $0.corner = $1 }
            length("Hole", i, "o", p.hole, 100_000...50 * mm, even: true, c[7].1, off: p.kind == .smd) { $0.hole = $1 }
            Pick("Paste of pad \(i + 1)", p.paste, Pad.Paste.allCases.map { (Self.word($0), $0) }, inTable: true) { k in _ = set(i, "p") { $0.paste = k }; model.endStep() }.frame(width: c[8].1).disabled(p.kind != .smd).opacity(p.kind == .smd ? 1 : 0.35)
            Button { model.change(footprint: footprint.id, "Delete a pad") { if $0.pads.indices.contains(i) { $0.pads.remove(at: i) } } } label: { Image(systemName: "trash").font(.system(size: 11)).frame(width: 24, height: 24).contentShape(Rectangle()) }.buttonStyle(.plain).accessibilityLabel("Delete pad \(i + 1)")
            Spacer(minLength: 0)
        }
    }
    /// Goes on as the last two pads did: the same step, and the next number.
    private func add() {
        model.change(footprint: footprint.id, "Add a pad") { f in
            let l = f.pads.last, q = f.pads.dropLast().last
            var p = l ?? Pad("1", .smd, at: .zero, mm, mm, corner: 0)
            if let l { p.at = q.map { l.at + (l.at - $0.at) } ?? Pt(l.at.x + l.width + 500_000, l.at.y) }
            if p.kind != .bare { let used = Set(f.pads.map { Texts.key($0.number) }); p.number = (1...).lazy.map(String.init).first { !used.contains($0) }! }
            f.pads.append(p)
        }
    }
}
