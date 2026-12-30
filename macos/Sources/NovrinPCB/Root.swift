import NovrinUI
import PCBCore
import SwiftUI

struct RootView: View {
    @Bindable var model: BoardModel
    let keeper: Keeper
    let holder: CanvasHolder, fileHolder: FileHolder
    let actions: DocumentActions

    var body: some View {
        ZStack(alignment: .top) {
            Backdrop(.copper)
            VStack(spacing: 9) {
                if let p = keeper.problem { ProblemView(problem: p, actions: actions) }
                switch model.page {
                case .board:
                    HStack(spacing: 12) {
                        SideView(model: model, holder: holder).frame(width: 196)
                        VStack(spacing: 9) { Bar(model: model, holder: holder); BoardPage(model: model, holder: holder, actions: actions); words }
                        Inspector(model: model, holder: holder, actions: actions).frame(width: 284)
                    }
                case .footprints: VStack(spacing: 9) { Bar(model: model, holder: holder); FootprintsPage(model: model); words }
                case .files: VStack(spacing: 9) { Bar(model: model, holder: holder); FilesPage(model: model, holder: fileHolder, actions: actions); words }
                }
                HStack(spacing: 7) {
                    Image(systemName: "exclamationmark.shield.fill").foregroundStyle(Tone.warning).accessibilityHidden(true)
                    Text(Board.words).font(.system(size: 11.5)).lineLimit(2).fixedSize(horizontal: false, vertical: true)
                }
                .frame(maxWidth: .infinity).accessibilityElement(children: .combine)
            }
            .padding(EdgeInsets(top: 42, leading: 14, bottom: 10, trailing: 14))
            HStack(spacing: 6) {
                Text(keeper.name).font(.system(size: 13, weight: .semibold)).lineLimit(1).truncationMode(.middle)
                Text(state).font(.system(size: 12)).foregroundStyle(keeper.problem == nil ? Tone.secondary : Tone.warning)
            }
            .frame(maxWidth: 460).frame(height: 40).accessibilityElement(children: .combine)
        }
        .ignoresSafeArea()
        .sheet(item: $model.proposal) { p in ChangesView(proposal: p, take: { model.take(p, removeGone: $0) }, cancel: { model.proposal = nil }) }
        .foregroundStyle(.white)
        .tint(Palette.copper.bright)
        .environment(\.palette, .copper)
        .environment(\.colorScheme, .dark)
    }
    private var words: some View {
        HStack(spacing: 10) {
            if let r = model.routing { ProgressView().controlSize(.small); Text(r).font(.system(size: 12.5)); Button("Stop") { model.stopRouting() }.buttonStyle(.chip) } else {
                Text(model.said.isEmpty ? Self.usual(model) : model.said).font(.system(size: 12.5)).foregroundStyle(model.said.isEmpty ? Tone.secondary : .white).lineLimit(2)
            }
        }
        .frame(maxWidth: .infinity, minHeight: 32, alignment: .leading)
    }
    private static func usual(_ m: BoardModel) -> String {
        switch m.page {
        case .board: break
        case .footprints: return "The sizes come from published standards. Makers differ: compare each footprint with the datasheet of your part."
        case .files: return "You see what was read back from the finished files, not the drawing."
        }
        switch m.tool {
        case .select: return m.board.outline.isEmpty ? "Begin with the outline: type the size in “Board”, or draw it with O." : "Click something to change it, or drag it. R turns, F puts it on the other side. Pull a frame around several things."
        case .track: return "Click a pad, then corner by corner. V adds a via and changes the layer, Space bends the other way, Esc ends."
        case .via: return "Click a track or an area of the net. Hold ⇧ to add several."
        case .area: return "Click the corners. A double click or ↩ closes the area. Choose its net above."
        case .keepout: return "Click the corners. No copper may be in this area. A double click or ↩ closes it."
        case .outline: return "Click the corners of the board. A double click or ↩ closes the outline. It replaces the old one."
        case .cutout: return "Click the corners of the opening. A double click or ↩ closes it."
        case .hole: return "Click where the hole goes. It gets no copper. Hold ⇧ to add several."
        case .slot: return "Click where the slot begins, then where it ends."
        case .text: return "Click where the middle of the text is. It goes on the side of the layer in hand."
        case .line: return "Click from corner to corner. Esc ends the line."
        case .part: return "Click where the part goes. R turns it. Hold ⇧ to place several."
        }
    }
    private var state: String {
        if keeper.problem != nil { return "not in its file" }
        if keeper.url == nil { return keeper.hasUnsaved ? "not saved in a file yet" : "" }
        return keeper.hasUnsaved ? "saving…" : "saved"
    }
}

/// What the document window can do. Set by the window.
@MainActor final class DocumentActions {
    var save: () -> Void = {}, saveAs: () -> Void = {}, replace: () -> Void = {}, readAgain: () -> Void = {}, diagram: () -> Void = {}, outline: () -> Void = {}, files: () -> Void = {}
    var export: (DocumentWindow.Kind) -> Void = { _ in }
}

private struct ProblemView: View {
    let problem: Keeper.Problem
    let actions: DocumentActions
    var body: some View {
        VStack(alignment: .leading, spacing: 9) {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: "exclamationmark.triangle.fill").foregroundStyle(Tone.warning).accessibilityHidden(true)
                Text(problem.text).font(.system(size: 13, weight: .medium)).fixedSize(horizontal: false, vertical: true).textSelection(.enabled)
            }
            HStack(spacing: 8) {
                Button("Save as New File…", action: actions.saveAs).buttonStyle(.chip)
                switch problem.kind {
                case .changedOutside:
                    Button("Open the File’s Version", action: actions.readAgain).buttonStyle(.chip)
                    Button("Replace the File", action: actions.replace).buttonStyle(.chip)
                case .gone: Button("Save There Again", action: actions.replace).buttonStyle(.chip)
                default: Button("Try Again", action: actions.save).buttonStyle(.chip)
                }
            }
        }
        .padding(12).frame(maxWidth: .infinity, alignment: .leading)
        .background(Palette.copper.dark.opacity(0.75), in: .rect(cornerRadius: 12))
    }
}

/// What is different in the diagram. Nothing was changed yet.
private struct ChangesView: View {
    let proposal: BoardModel.Proposal
    let take: (Bool) -> Void
    let cancel: () -> Void
    @State private var removes = false
    var body: some View {
        let c = proposal.changes
        VStack(alignment: .leading, spacing: 12) {
            Text("Changes in “\(proposal.name)”").font(.system(size: 17, weight: .semibold)).accessibilityAddTraits(.isHeader)
            Text("Nothing is changed yet. Placed parts, their footprints and tracks stay.").font(.system(size: 13)).foregroundStyle(.secondary)
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 5) {
                    ForEach(Array(c.lines.enumerated()), id: \.offset) { _, l in
                        HStack(alignment: .top, spacing: 8) {
                            Image(systemName: l.kind == .new ? "plus.circle.fill" : l.kind == .gone ? "minus.circle.fill" : l.kind == .net ? "point.topleft.down.to.point.bottomright.curvepath" : "pencil.circle.fill").font(.system(size: 12)).frame(width: 16).accessibilityHidden(true)
                            Text(l.text).font(.system(size: 13)).fixedSize(horizontal: false, vertical: true)
                        }
                    }
                }
                .frame(width: 480, alignment: .leading).padding(10)
            }
            .frame(width: 500, height: min(340, Double(c.lines.count) * 22 + 24)).background(.quaternary, in: .rect(cornerRadius: 8))
            if !c.gone.isEmpty { Toggle("Also remove the \(c.gone.count) \(c.gone.count == 1 ? "part that is" : "parts that are") not in the diagram", isOn: $removes) }
            HStack { Spacer(); Button("Cancel", action: cancel).keyboardShortcut(.cancelAction); Button("Take Over") { take(removes) }.keyboardShortcut(.defaultAction) }
        }
        .padding(20)
    }
}

// MARK: Bar

private struct Bar: View {
    let model: BoardModel
    let holder: CanvasHolder
    var body: some View {
        HStack(spacing: 6) {
            HStack(spacing: 2) {
                ForEach(BoardModel.Page.allCases, id: \.self) { p in
                    let on = model.page == p
                    Button { model.page = p } label: { Text(p.rawValue).font(.system(size: 13, weight: .semibold)).fixedSize().padding(.horizontal, 11).frame(height: 28).background(.white.opacity(on ? 0.3 : 0), in: .rect(cornerRadius: 8)).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Page \(p.rawValue)").accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .padding(2).background(.white.opacity(0.1), in: .rect(cornerRadius: 10))
            Spacer(minLength: 4)
            StateView(model: model)
            IconButton(symbol: "arrow.uturn.backward", help: "Undo" + (model.undoTitle.map { " \($0)" } ?? "")) { model.undo(); holder.focus() }.disabled(model.undoTitle == nil)
            IconButton(symbol: "arrow.uturn.forward", help: "Redo" + (model.redoTitle.map { " \($0)" } ?? "")) { model.redo(); holder.focus() }.disabled(model.redoTitle == nil)
            if model.page == .board {
                IconButton(symbol: "minus.magnifyingglass", help: "Zoom out (⌘−)") { holder.canvas?.zoom(by: 0.8) }
                IconButton(symbol: "plus.magnifyingglass", help: "Zoom in (⌘+)") { holder.canvas?.zoom(by: 1.25) }
                IconButton(symbol: "arrow.up.left.and.down.right.and.arrow.up.right.and.down.left", help: "Whole board (⌘0)") { holder.canvas?.fit() }
            }
        }
        .frame(height: 32)
    }
}
/// How the check stands. It never says that a board is ready.
private struct StateView: View {
    let model: BoardModel
    var body: some View {
        let n = model.faults, open = model.joins?.open.count ?? 0
        Button { model.page = .board; model.tab = .checks } label: {
            HStack(spacing: 6) {
                if model.board == Board() { Text("Empty board") } else if !model.isChecked { ProgressView().controlSize(.mini); Text("Checking…") } else {
                    Image(systemName: n > 0 ? "xmark.octagon.fill" : "magnifyingglass").foregroundStyle(n > 0 ? Color(hex: 0xFF9C8C) : .white)
                    Text(n > 0 ? "\(n) \(n == 1 ? "fault" : "faults")\(open > 0 ? ", \(open) open" : "")" : "No faults found")
                }
            }
            .font(.system(size: 12, weight: .medium)).lineLimit(1).fixedSize().padding(.horizontal, 10).frame(height: 28).background(.white.opacity(0.1), in: .rect(cornerRadius: 9)).contentShape(Rectangle())
        }
        .buttonStyle(.plain).help("Show the checks")
    }
}

// MARK: Parts and library on the left

private struct SideView: View {
    let model: BoardModel
    let holder: CanvasHolder
    @State private var search = ""
    @State private var library = false
    @State private var open: Set<String> = ["Chip parts"]
    private var words: String { search.trimmingCharacters(in: .whitespaces) }
    var body: some View {
        VStack(spacing: 8) {
            Choice("List", ["Parts", "Library"], library ? 1 : 0, hasTitle: false) { library = $0 == 1 }.padding(.top, 2)
            TextEntry(title: library ? "Search footprints" : "Search parts", text: search, hint: library ? "Search footprints" : "Search parts", hasTitle: false) { search = $0 }
            ScrollView { Group { if library { footprints } else { parts } }.frame(width: 196, alignment: .leading).padding(.bottom, 8) }.scrollIndicators(.never)
        }
        .accessibilityElement(children: .contain).accessibilityLabel(library ? "Library" : "Parts")
    }
    @ViewBuilder private var parts: some View {
        let all = model.board.parts.filter { words.isEmpty || $0.name.localizedCaseInsensitiveContains(words) || $0.value.localizedCaseInsensitiveContains(words) }.sorted { Texts.before($0.name, $1.name) }
        if model.board.parts.isEmpty { Hint("No parts yet. Take them from a diagram (File, Compare with a Diagram), or place footprints from the library.") } else if all.isEmpty { Hint("No part has this name or value.") }
        LazyVStack(spacing: 3) {
            ForEach(all) { p in
                let on = model.picked.contains(.part(p.id))
                Button { model.page = .board; model.tool = .select; if NSEvent.modifierFlags.contains(.command) || NSEvent.modifierFlags.contains(.shift) { model.toggle(.part(p.id)) } else { model.pick([.part(p.id)]); holder.canvas?.look(at: .part(p.id)) }; model.tab = .selected } label: {
                    HStack(spacing: 6) {
                        Text(p.name).font(.system(size: 12.5, weight: .semibold)).lineLimit(1)
                        Text(p.value).font(.system(size: 12)).foregroundStyle(Tone.secondary).lineLimit(1)
                        Spacer(minLength: 0)
                        if p.isLocked { Image(systemName: "lock.fill").font(.system(size: 9)).accessibilityLabel("locked") }
                        if p.isOff { Text("off").font(.system(size: 10)) } else if p.footprint == nil { Image(systemName: "exclamationmark.triangle.fill").font(.system(size: 10)).foregroundStyle(Tone.warning).accessibilityLabel("no footprint") }
                    }
                    .padding(.horizontal, 8).frame(height: 24).background(.white.opacity(on ? 0.28 : 0.07), in: .rect(cornerRadius: 7)).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
            }
        }
    }
    @ViewBuilder private var footprints: some View {
        let own = model.board.footprints.filter(\.isOwn)
        LazyVStack(alignment: .leading, spacing: 4) {
            if words.isEmpty {
                ForEach((own.isEmpty ? [] : [("Own", own)]) + Library.groups.map { ($0.title, $0.all) }, id: \.0) { title, all in
                    let on = open.contains(title)
                    Button { if on { open.remove(title) } else { open.insert(title) } } label: {
                        HStack { Text(title).font(.system(size: 13, weight: .semibold)); Spacer(); Image(systemName: "chevron.right").font(.system(size: 10, weight: .bold)).rotationEffect(.degrees(on ? 90 : 0)) }.frame(height: 26).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("\(title), \(on ? "open" : "closed")")
                    if on { ForEach(all) { tile($0) } }
                }
            } else {
                let found = (own + Library.all).filter { $0.title.localizedCaseInsensitiveContains(words) || $0.id.localizedCaseInsensitiveContains(words) }
                if found.isEmpty { Hint("No footprint has this name. You can make your own on the page “Footprints”.") }
                ForEach(found) { tile($0) }
            }
        }
    }
    private func tile(_ f: Footprint) -> some View {
        let on = model.tool == .part(f.id)
        return Button { model.tool = on ? .select : .part(f.id); holder.focus() } label: {
            HStack(spacing: 8) { FootprintPicture(footprint: f, look: .dark, numbers: false).frame(width: 40, height: 34).background(.black.opacity(0.25), in: .rect(cornerRadius: 6)); Text(f.title).font(.system(size: 11.5)).lineLimit(2).multilineTextAlignment(.leading); Spacer(minLength: 0) }
                .padding(4).background(.white.opacity(on ? 0.32 : 0.08), in: .rect(cornerRadius: 8)).overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.white.opacity(on ? 0.7 : 0))).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Place \(f.title)").accessibilityAddTraits(on ? .isSelected : []).help("Click, then click on the board. \(f.note)")
    }
}
struct FootprintPicture: View {
    let footprint: Footprint, look: Look
    var numbers = true, edge = 4.0
    var body: some View {
        SwiftUI.Canvas { context, size in
            let b = footprint.lines.reduce(footprint.room) { $0.union(Box($1.a, $1.b).grown($1.width / 2)) }
            let k = min((size.width - 2 * edge) / Double(max(1, b.width)), (size.height - 2 * edge) / Double(max(1, b.height)))
            context.withCGContext { c in
                c.translateBy(x: 0, y: size.height); c.scaleBy(x: 1, y: -1)
                let s = Stage(k: k, origin: CGPoint(x: size.width / 2 - Double(b.middle.x) * k, y: size.height / 2 - Double(b.middle.y) * k), size: size)
                Painter(look, s, .init()).draw(footprint, in: c, numbers: numbers)
            }
        }
        .accessibilityHidden(true)
    }
}

// MARK: Board

private struct BoardPage: View {
    @Bindable var model: BoardModel
    let holder: CanvasHolder
    let actions: DocumentActions
    private static let tools: [(Tool, String, String, String)] = [
        (.select, "cursorarrow", "Select", "Select and move (S)"), (.track, "point.topleft.down.to.point.bottomright.curvepath", "Track", "Draw a track (T)"), (.via, "smallcircle.filled.circle", "Via", "Add a via (V)"), (.area, "square.fill.on.square.fill", "Area", "Draw a copper area (A)"),
        (.outline, "rectangle", "Outline", "Draw the outline (O)"), (.cutout, "rectangle.dashed", "Cut-out", "Draw a cut-out (C)"), (.hole, "circle", "Hole", "Add a hole without copper (H)"), (.slot, "capsule", "Slot", "Add a slot"), (.keepout, "nosign", "Keep-out", "Draw an area without copper (K)"),
        (.text, "textformat", "Text", "Add a text on the print (W)"), (.line, "line.diagonal", "Line", "Add a line on the print (L)"),
    ]
    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 3) {
                ForEach(Self.tools, id: \.0) { t, symbol, name, help in
                    let on = model.tool == t
                    Button { model.tool = t; holder.focus() } label: {
                        VStack(spacing: 2) { Image(systemName: symbol).font(.system(size: 14)).frame(height: 18); Text(name).font(.system(size: 10, weight: on ? .semibold : .regular)).lineLimit(1).minimumScaleFactor(0.8) }
                            .frame(maxWidth: 60).frame(height: 40).background(.white.opacity(on ? 0.32 : 0.09), in: .rect(cornerRadius: 9)).overlay(RoundedRectangle(cornerRadius: 9).strokeBorder(.white.opacity(on ? 0.6 : 0.08))).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).help(help).accessibilityLabel(help).accessibilityAddTraits(on ? .isSelected : []).disabled(t == .via && model.board.layers == 1)
                }
                Spacer(minLength: 0)
            }
            HStack(spacing: 5) { ViewThatFits(in: .horizontal) { layers(short: false); layers(short: true) }; Spacer(minLength: 4); choices }.frame(height: 26)
            ZStack {
                CanvasView(model: model, holder: holder)
                if model.board == Board() { BeginView(model: model, actions: actions, holder: holder) }
            }
            .clipShape(.rect(cornerRadius: 14, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(Tone.edge))
        }
    }
    private func layers(short: Bool) -> some View {
        HStack(spacing: 5) {
            ForEach(model.board.copper, id: \.self) { l in
                let on = model.layer == l, away = model.hidden.contains(l)
                HStack(spacing: 0) {
                    Button { model.layer = l } label: { HStack(spacing: 5) { Circle().fill(Color(cgColor: Look.dark.copper(l))).frame(width: 9, height: 9); Text(short ? ["Top", "In 1", "In 2", "Bot"][l.rawValue] : l.title).font(.system(size: 11.5, weight: on ? .semibold : .regular)).fixedSize() }.padding(.leading, 8).frame(height: 24).contentShape(Rectangle()) }
                        .buttonStyle(.plain).accessibilityLabel("Layer \(l.title)").accessibilityAddTraits(on ? .isSelected : []).help("Draw on this layer (\((model.board.copper.firstIndex(of: l) ?? 0) + 1))")
                    Button { if away { model.hidden.remove(l) } else if !on { model.hidden.insert(l) } } label: { Image(systemName: away ? "eye.slash" : "eye").font(.system(size: 10)).opacity(on ? 0.25 : 0.8).frame(width: 22, height: 24).contentShape(Rectangle()) }
                        .buttonStyle(.plain).disabled(on).accessibilityLabel("\(away ? "Show" : "Hide") \(l.title)")
                }
                .background(.white.opacity(on ? 0.3 : 0.08), in: .rect(cornerRadius: 7))
            }
            if short {
                Menu { Toggle("Print", isOn: $model.showsPrint); Toggle("Copper Areas", isOn: $model.showsAreas); Toggle("Missing Connections", isOn: $model.showsOpen) } label: { Text("Show").font(.system(size: 11.5)).fixedSize().padding(.horizontal, 8).frame(height: 24).background(.white.opacity(0.08), in: .rect(cornerRadius: 7)).contentShape(Rectangle()) }.menuStyle(.button).buttonStyle(.plain).fixedSize()
            } else { show("Print", \.showsPrint); show("Areas", \.showsAreas); show("Open", \.showsOpen) }
        }
    }
    private func show(_ name: String, _ path: ReferenceWritableKeyPath<BoardModel, Bool>) -> some View {
        let on = model[keyPath: path]
        return Button { model[keyPath: path].toggle() } label: { HStack(spacing: 4) { Image(systemName: on ? "eye" : "eye.slash").font(.system(size: 10)); Text(name).font(.system(size: 11.5)).fixedSize() }.opacity(on ? 1 : 0.6).padding(.horizontal, 7).frame(height: 24).background(.white.opacity(0.08), in: .rect(cornerRadius: 7)).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel("\(on ? "Hide" : "Show") \(name)").help(name == "Open" ? "Lines for connections that are still missing" : name)
    }
    @ViewBuilder private var choices: some View {
        switch model.tool {
        case .track: Pick("Width", model.trackWidth, [("By class", nil)] + [100_000, 150_000, 200_000, 250_000, 300_000, 400_000, 500_000, 800_000, mm, 1_500_000, 2 * mm, 3 * mm].map { ("\(Lengths.text($0)) mm", Optional($0)) }, inTable: true) { model.trackWidth = $0; holder.focus() }.frame(width: 92)
        case .area: Pick("Net of the area", model.bestAreaNet, model.board.nets.map { ($0.name, Optional($0.id)) }, inTable: true) { model.areaNet = $0; holder.focus() }.frame(width: 110)
        case .hole, .slot: ValueEntry("Diameter of the hole", mm: model.holeSize, in: 200_000...50 * mm, even: true, inTable: true, tell: { model.say($0) }) { model.holeSize = $0; return nil }.frame(width: 70)
        default: EmptyView()
        }
        Pick("Grid", model.grid, BoardModel.grids.map { ("\(Lengths.text($0)) mm", $0) }, inTable: true) { model.grid = $0; holder.focus() }.frame(width: 88).help("Grid the pointer catches on. ⌥ switches it off")
    }
}
private struct BeginView: View {
    let model: BoardModel, actions: DocumentActions, holder: CanvasHolder
    var body: some View {
        VStack(spacing: 14) {
            Text("A new board").font(.system(size: 26, weight: .light)).accessibilityAddTraits(.isHeader)
            Text("Begin with a circuit diagram, or with the size of the board.").font(.system(size: 13.5)).foregroundStyle(Tone.secondary).multilineTextAlignment(.center)
            HStack(spacing: 8) {
                Button("Take Parts from a Diagram…", action: actions.diagram).buttonStyle(.chip)
                Button("Outline from DXF…", action: actions.outline).buttonStyle(.chip)
                Button("50 × 40 mm") { _ = model.setSize(50 * mm, 40 * mm); holder.canvas?.fit(); model.tab = .board }.buttonStyle(.chip)
            }
        }
        .padding(26).background(Palette.copper.dark.opacity(0.82), in: .rect(cornerRadius: 16)).foregroundStyle(.white)
    }
}
