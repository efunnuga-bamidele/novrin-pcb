import Foundation
import Observation
import PCBCore

/// What a click on the board does.
enum Tool: Hashable {
    case select, track, via, area, keepout, outline, cutout, hole, slot, text, line, part(String)
    /// Corner by corner, closed at the end.
    var isPolygon: Bool { switch self { case .area, .keepout, .outline, .cutout: true; default: false } }
}

/// One open board and what is being done to it. The window only shows this and passes on clicks and keys.
@MainActor @Observable final class BoardModel {
    enum Page: String, CaseIterable { case board = "Board", footprints = "Footprints", files = "Files" }
    enum Tab: String, CaseIterable { case selected = "Selected", board = "Board", nets = "Nets", checks = "Checks" }
    enum Field: Hashable { case name, text }

    private(set) var board: Board
    private(set) var scene: Scene
    /// Changes with every change of the board.
    private(set) var revision = 0
    /// What was worked out in the background, and for which revision.
    struct Result: Sendable { let revision: Int; let fill: Fill; let joins: Joins; let check: Check }
    private(set) var result: Result?
    /// The findings belong to the board as it is now.
    var isChecked: Bool { result?.revision == revision }
    /// Only when they belong to the board as it is now: the numbers in it mean nothing for another one.
    var joins: Joins? { isChecked ? result?.joins : nil }
    var fill: Fill { result?.fill ?? .none }
    var findings: [Check.Finding] { result?.check.findings ?? [] }
    var faults: Int { result?.check.faults ?? 0 }

    var page = Page.board { didSet { if page != oldValue { tool = .select } } }
    var tab = Tab.selected
    var tool = Tool.select { didSet { if tool != oldValue { if tool != .select { picked = [] }; endStep() } } }
    var wants: Field?
    private(set) var said = ""
    /// The board follows the look of the Mac.
    var isLight = false
    private(set) var picked: Set<Ref> = []
    /// The net that is lit.
    var lit: Int?
    /// The copper layer in hand.
    var layer = Layer.top { didSet { if !board.copper.contains(layer) { layer = board.copper[0] }; hidden.remove(layer) } }
    var hidden: Set<Layer> = []
    var showsPrint = true
    var showsAreas = true
    var showsOpen = true
    /// Prints go on the other side when the bottom layer is in hand.
    var isBack: Bool { layer == .bottom && board.layers > 1 }
    static let grids = [2_540_000, 1_270_000, 1_000_000, 635_000, 500_000, 250_000, 200_000, 127_000, 100_000, 50_000, 25_000, 10_000]
    var grid = 500_000
    /// For the next track; nil is the width of its class.
    var trackWidth: Int?
    /// For the next area.
    var areaNet: Int?
    var holeSize = 3_200_000
    /// The footprint on its own page.
    var footprint: String?
    /// The canvas goes there.
    var goTo: Box?
    /// Differences to a diagram, waiting for a yes.
    struct Proposal: Identifiable { let id = UUID(); let name: String; let changes: Changes; let revision: Int }
    var proposal: Proposal?

    var onChange: () -> Void = {}
    private let memory = Fill.Memory()
    private var checking: Stop?

    init(_ board: Board) {
        self.board = board
        scene = Scene(board)
        opened = board
        layer = board.copper[0]
        check()
    }

    var seen: Scene.Seen { Scene.Seen(layers: board.copper.filter { !hidden.contains($0) }.reduce(0) { $0 | $1.bit }, print: showsPrint, areas: showsAreas) }
    var one: Ref? { picked.count == 1 ? picked.first : nil }
    var part: Part? { if case .part(let i) = one { scene.copper.partIndex[i].map { board.parts[$0] } } else { nil } }
    var pickedParts: [Int] { picked.compactMap { if case .part(let i) = $0 { i } else { nil } } }

    // MARK: Changing, undo

    private struct Step { let title: String; let board: Board; let picked: Set<Ref> }
    private var undos: [Step] = []
    private var redos: [Step] = []
    private var lastKey: String?
    private(set) var opened: Board
    var undoTitle: String? { undos.last?.title }
    var redoTitle: String? { redos.last?.title }
    static let steps = 200

    /// The only way the board changes. Changes with the same `key` one after another are one step for undo.
    /// What is not possible is refused as a whole; then the words say why.
    @discardableResult func attempt(_ title: String, key: String? = nil, _ change: (inout Board) throws -> Void) -> String? {
        // While typing goes on, each key press counts from how it was before: “2” on the way to “24” must not leave its marks
        let goesOn = key != nil && key == lastKey && !undos.isEmpty, base = goesOn ? undos.last!.board : board
        var new = base
        do { try change(&new) } catch { let why = (error as? Trouble)?.text ?? error.localizedDescription; said = "Not changed. \(why)"; return why }
        if let p = new.problem() { let why = "This is not possible: \(p) would be wrong."; said = "Not changed. \(why)"; return why }
        guard new != board else { return nil }
        if goesOn, base == new {
            // Typed back to what it was: no step is left
            undos.removeLast()
            lastKey = nil
        } else {
            if !goesOn { undos.append(Step(title: title, board: board, picked: picked)); if undos.count > Self.steps { undos.removeFirst() } }
            lastKey = key
        }
        redos = []
        said = ""
        set(new)
        return nil
    }
    @discardableResult func perform(_ title: String, key: String? = nil, _ change: (inout Board) throws -> Void) -> Bool { attempt(title, key: key, change) == nil }
    private func set(_ new: Board) {
        board = new
        scene = Scene(new)
        revision += 1
        if !new.copper.contains(layer) { layer = new.copper[0] }
        hidden.formIntersection(new.copper)
        if let n = areaNet, new.net(n) == nil { areaNet = nil }
        if let n = lit, new.net(n) == nil { lit = nil }
        if let f = footprint, new.footprint(f) == nil, Library.byID[f] == nil { footprint = nil }
        keepPicks()
        check()
        onChange()
    }
    private func keepPicks() {
        guard !picked.isEmpty else { return }
        let left = picked.filter { scene.box($0) != nil }
        if left != picked { picked = left }
    }
    func undo() { step(back: true) }
    func redo() { step(back: false) }
    private func step(back: Bool) {
        guard let s = back ? undos.popLast() : redos.popLast() else { return }
        let here = Step(title: s.title, board: board, picked: picked)
        if back { redos.append(here) } else { undos.append(here) }
        lastKey = nil
        picked = s.picked
        // A number is never given twice, also not after going back
        var b = s.board
        b.nextID = max(b.nextID, board.nextID)
        set(b)
        said = "\(back ? "Undone" : "Done again"): \(s.title)"
    }
    var canGoBack: Bool { !same(opened, board) }
    private func same(_ a: Board, _ b: Board) -> Bool { var a = a; a.nextID = b.nextID; return a == b }
    func goBackToOpened() { let o = opened; perform("Go back to how it was opened") { let n = $0.nextID; $0 = o; $0.nextID = max(n, o.nextID) } }
    /// After another version was read from the file.
    func replace(_ b: Board) { perform("Read the file again") { let n = $0.nextID; $0 = b; $0.nextID = max(n, b.nextID) }; opened = b }
    func say(_ s: String) { said = s }
    /// The next change is a step of its own.
    func endStep() { lastKey = nil }

    // MARK: Check

    /// Can be asked from any thread whether somebody still wants the answer.
    final class Stop: @unchecked Sendable { private let lock = NSLock(); private var is_ = false; var isSet: Bool { lock.withLock { is_ } }; func set() { lock.withLock { is_ = true } } }
    /// Threads of their own: long sums must not hold up saving or anything else that waits for a free one.
    static let queue = DispatchQueue(label: "org.novrin.pcb.check", qos: .userInitiated)
    static let slow = DispatchQueue(label: "org.novrin.pcb.slow", qos: .userInitiated, attributes: .concurrent)
    private func check() {
        checking?.set()
        let stop = Stop(), b = board, n = revision, memory = memory
        checking = stop
        Self.queue.async { [weak self] in
            guard !stop.isSet, let r = Check.run(b, memory: memory, isStopped: { stop.isSet }) else { return }
            let result = Result(revision: n, fill: r.fill, joins: r.joins, check: r.check)
            Task { @MainActor in if let self, self.revision == n { self.result = result } }
        }
    }

    // MARK: Automatic connections

    private(set) var routing: String?
    @ObservationIgnored private var router: Stop?
    func stopRouting() { router?.set() }
    /// Looks for a way for these connections, one after another. Each one is taken only when the whole check has no new fault.
    func connect(_ wanted: [Joins.Open], _ words: String) {
        guard routing == nil, isChecked, let r = result, !wanted.isEmpty else { return }
        let b = board, n = revision, stop = Stop(), memory = Fill.Memory(), nets = Set(wanted.map(\.net)), pair = wanted.count == 1 ? wanted[0] : nil
        routing = words; router = stop
        tool = .select
        let copper = scene.copper
        Self.slow.async { [weak self] in
            var now = b, c = copper, f = r.fill, j = r.joins, faults = r.check.faults, done = 0, failed: Set<[Ref]> = []
            while !stop.isSet {
                let open = pair.map { done + failed.count == 0 ? [$0] : [] } ?? j.open.filter { nets.contains($0.net) && !failed.contains([c.items[$0.from].ref, c.items[$0.to].ref]) }
                guard let o = open.min(by: { $0.a.distance($0.b) < $1.a.distance($1.b) }) else { break }
                guard let next = Router.connect(o, now, c, f, j, faults: faults, memory: memory, isStopped: { stop.isSet }), let k = Check.run(next, memory: memory, isStopped: { stop.isSet }) else { failed.insert([c.items[o.from].ref, c.items[o.to].ref]); continue }
                now = next; c = k.copper; f = k.fill; j = k.joins; faults = k.check.faults; done += 1
            }
            let end = now, made = done, not = failed.count, wasStopped = stop.isSet
            Task { @MainActor in
                guard let self else { return }
                self.routing = nil; self.router = nil
                guard self.revision == n else { return self.say("The board was changed meanwhile, so nothing was connected.") }
                if made > 0 { self.perform(made == 1 ? "Connect by itself" : "Connect \(made) by themselves") { $0 = end } }
                self.say(wasStopped ? "Stopped. \(made) connected." : not == 0 ? "\(made) connected. Every one passed the check." : "\(made) connected. For \(not) no way was found that passes the check: move something, or draw it by hand. Parts beside the board have to be put on it first.")
            }
        }
    }
    func connect(net: Int) { connect(joins?.open.filter { $0.net == net } ?? [], "Connecting \(board.net(net)?.name ?? "")…") }
    func connectAll() { connect(joins?.open ?? [], "Looking for ways…") }

    // MARK: Picking

    func pick(_ r: Set<Ref>) { if picked != r { picked = r; endStep() }; if !r.isEmpty { lit = nil } }
    func toggle(_ r: Ref) { if picked.contains(r) { picked.remove(r) } else { picked.insert(r) }; endStep() }
    func pickAll() { page = .board; tool = .select; pick(scene.inside(Box(-Lengths.farthest, -Lengths.farthest, Lengths.farthest, Lengths.farthest).grown(Lengths.farthest), seen)) }
    func escape() { if tool != .select { tool = .select } else { picked = []; lit = nil } }
    /// Goes where a finding is.
    func show(_ f: Check.Finding) {
        page = .board; tool = .select
        for r in f.refs { if case .footprint(let i) = r, f.at == nil, f.refs.count == 1 { footprint = i; page = .footprints; return } }
        if let l = f.layer, board.copper.contains(l) { layer = l }
        var mine: Set<Ref> = [], boxes: [Box] = []
        for r in f.refs {
            if case .net(let n) = r { lit = n; tab = .nets; return }
            if case .pad(let p, _) = r { mine.insert(.part(p)) } else { mine.insert(r) }
            if let b = scene.box(r) { boxes.append(b) }
        }
        picked = mine.filter { scene.box($0) != nil }
        endStep()
        if let p = f.at { goTo = Box(p, p).grown(3 * mm) } else if let b = boxes.first { goTo = boxes.dropFirst().reduce(b) { $0.union($1) }.grown(2 * mm) }
        said = f.text
    }

    // MARK: Changes of what is picked

    func delete() {
        guard !picked.isEmpty else { return }
        let r = picked
        let held = pickedParts.contains { board.part($0)?.isLocked == true }
        perform(r.count == 1 ? "Delete" : "Delete \(r.count) things") { b in b.remove(r); if r.contains(.outline) { b.outline = [] } }
        if held { say("Locked parts stay. Unlock them first.") }
    }
    func move(by d: Pt, key: String? = nil) {
        guard !picked.isEmpty, d != .zero else { return }
        let r = picked
        var held = 0
        let ok = perform("Move", key: nil) { held = $0.move(r, by: d) }
        if ok, held > 0 { say("\(held) locked \(held == 1 ? "part stays" : "parts stay") in place.") }
    }
    func nudge(_ x: Int, _ y: Int, far: Bool) { let s = far ? grid * 10 : grid; move(by: Pt(x * s, y * s)) }
    /// Turning again and again goes round the same place, so that four turns bring everything back.
    @ObservationIgnored private var pivot: (revision: Int, picked: Set<Ref>, at: Pt)?
    private func middle(_ r: Set<Ref>) -> Pt? {
        guard r.count > 1 else { return nil }
        if let pivot, pivot.revision == revision, pivot.picked == r { return pivot.at }
        let boxes = r.compactMap(scene.box)
        return boxes.first.map { f in free(boxes.dropFirst().reduce(f) { $0.union($1) }.middle) }
    }
    func turn(_ a: Int) {
        let r = picked, m = middle(r)
        guard !r.isEmpty else { return }
        var held = 0
        perform("Turn") { b in
            for i in b.parts.indices where r.contains(.part(b.parts[i].id)) { if b.parts[i].isLocked { held += 1 } else { b.turnPart(i, by: a, round: m) } }
            for i in b.notes.indices where r.contains(.note(b.notes[i].id)) { b.notes[i].angle = Lengths.angle(b.notes[i].angle + a); if let m { b.notes[i].at = m + Geo.turn(b.notes[i].at - m, a) } }
            // Single tracks do not turn: their ends would be nowhere
            if let m, a % 900 == 0 {
                func go(_ p: Pt) -> Pt { m + Geo.turn(p - m, a) }
                for i in b.tracks.indices where r.contains(.track(b.tracks[i].id)) { b.tracks[i].a = go(b.tracks[i].a); b.tracks[i].b = go(b.tracks[i].b) }
                for i in b.vias.indices where r.contains(.via(b.vias[i].id)) { b.vias[i].at = go(b.vias[i].at) }
                for i in b.holes.indices where r.contains(.hole(b.holes[i].id)) { b.holes[i].a = go(b.holes[i].a); b.holes[i].b = go(b.holes[i].b) }
                for i in b.lines.indices where r.contains(.line(b.lines[i].id)) { b.lines[i].a = go(b.lines[i].a); b.lines[i].b = go(b.lines[i].b) }
            }
        }
        if let m { pivot = (revision, r, m) }
        if held > 0 { say("Locked parts were not turned.") }
    }
    var canFlip: Bool { board.layers > 0 && picked.contains { if case .part = $0 { true } else if case .note = $0 { true } else if case .line = $0 { true } else { false } } }
    /// To the other side of the board.
    func flip() {
        let r = picked, m = middle(r)
        var held = 0
        perform("Other side") { b in
            for i in b.parts.indices where r.contains(.part(b.parts[i].id)) { if b.parts[i].isLocked { held += 1 } else { b.flipPart(i, over: m?.x) } }
            for i in b.notes.indices where r.contains(.note(b.notes[i].id)) { b.notes[i].isBack.toggle(); b.notes[i].angle = Lengths.angle(-b.notes[i].angle) }
            for i in b.lines.indices where r.contains(.line(b.lines[i].id)) { b.lines[i].isBack.toggle() }
        }
        if let m { pivot = (revision, r, m) }
        if held > 0 { say("Locked parts were not changed.") }
    }
    func lock(_ on: Bool) { let r = picked; perform(on ? "Lock" : "Unlock") { b in for i in b.parts.indices where r.contains(.part(b.parts[i].id)) { b.parts[i].isLocked = on } } }
    @discardableResult func change(part id: Int, _ title: String, key: String? = nil, _ f: (inout Part) -> Void) -> String? { attempt(title, key: key) { b in if let i = b.parts.firstIndex(where: { $0.id == id }) { f(&b.parts[i]) } } }

    // MARK: New things

    func free(_ p: Pt) -> Pt { func r(_ v: Int) -> Int { Int((Double(v) / Double(grid)).rounded()) * grid }; return Pt(r(p.x), r(p.y)) }
    @discardableResult func place(_ f: Footprint, at p: Pt, angle: Int, stay: Bool) -> Int? {
        var id = 0
        let back = isBack
        let ok = perform("Add \(f.title)") { b in
            var n = Part(id: b.newID(), name: b.freeName(Board.letters(f)), at: p)
            id = n.id
            n.isBack = back; n.angle = angle
            b.parts.append(n)
            b.setFootprint(n.id, f)
        }
        guard ok else { return nil }
        if !stay { tool = .select; pick([.part(id)]); tab = .selected }
        return id
    }
    /// The class of a net says how wide its tracks are.
    func width(for net: Int) -> Int { trackWidth ?? board.group(of: net).width }
    /// The rule a new piece would break, in words; nil when it is free.
    func obstacle(_ x: Blob, net: Int, layers: UInt8, hole: Blob? = nil) -> String? {
        Check.obstacle(x, net: net, layers: layers, hole: hole, board, scene.copper, scene.rim).map { "Too near to \(Check.name($0, board, scene.copper))." }
    }
    /// Gives back the new things; empty when nothing was drawn.
    func add(way: [Pt], net: Int, layer l: Layer, via v: Via? = nil) -> Set<Ref> {
        let w = width(for: net)
        var new: Set<Ref> = []
        let ok = perform(way.count > 1 ? "Draw a track" : "Add a via") { b in
            for (p, q) in zip(way, way.dropFirst()) where p != q { let t = Track(id: b.newID(), net: net, layer: l, p, q, width: w); new.insert(.track(t.id)); b.tracks.append(t) }
            if var v { v.id = b.newID(); new.insert(.via(v.id)); b.vias.append(v) }
        }
        return ok ? new : []
    }
    func via(at p: Pt, net: Int) -> Via { let g = board.group(of: net); return Via(id: 0, net: net, at: p, size: g.via, hole: g.viaHole) }
    var bestAreaNet: Int? { areaNet ?? board.nets.first { $0.name.uppercased() == "GND" }?.id ?? board.nets.max { $0.pins.count < $1.pins.count }?.id }
    func add(_ t: Tool, _ points: [Pt]) {
        let p = Geo.tidy(points), l = layer
        guard p.count > 2 else { return say("That has no size.") }
        guard Geo.selfCrossing(p) == nil else { return say("The line crosses itself, so nothing was added.") }
        switch t {
        case .outline: perform("Draw the outline") { $0.outline = Geo.area2(p) < 0 ? p.reversed() : p }
        case .cutout: perform("Add a cut-out") { $0.cutouts.append(Cutout(id: $0.newID(), p)) }
        case .keepout: perform("Add a keep-out area") { $0.keepouts.append(Keepout(id: $0.newID(), p)) }
        case .area:
            guard let net = bestAreaNet else { return say("An area needs a net. Add one in “Nets” first.") }
            var id = 0
            if perform("Add an area", { b in var z = Zone(id: b.newID(), net: net, layer: l, p); id = z.id; z.clearance = max(z.clearance, b.rules.clearance); z.least = max(z.least, b.rules.width); z.spoke = max(z.spoke, z.least + 100_000); b.zones.append(z) }) { tool = .select; pick([.zone(id)]); tab = .selected }
        default: break
        }
    }
    func fillBoard() { guard board.outline.count > 2 else { return say("Draw the outline first.") }; add(.area, board.outline) }
    @discardableResult func setSize(_ w: Int, _ h: Int, key: String = "size") -> String? {
        let o = board.box.map { Pt($0.x0, $0.y0) } ?? .zero
        return attempt("Size of the board", key: key) { $0.outline = Box(o.x, o.y, o.x + w, o.y + h).corners }
    }
    func add(hole a: Pt, _ b: Pt) { let s = holeSize; perform(a == b ? "Add a hole" : "Add a slot") { $0.holes.append(Hole(id: $0.newID(), a, b, size: s)) } }
    func add(text p: Pt) {
        var id = 0
        let back = isBack
        if perform("Add a text", { b in var n = Note(id: b.newID(), "Text", at: p); id = n.id; n.isBack = back; b.notes.append(n) }) { tool = .select; pick([.note(id)]); tab = .selected; wants = .text }
    }
    func add(line a: Pt, _ b: Pt) { let back = isBack; perform("Add a line") { var l = Rule(id: $0.newID(), a, b); l.isBack = back; $0.lines.append(l) } }

    // MARK: From outside

    /// Reads a diagram or a netlist and lists what is different. Nothing is changed yet.
    func propose(_ data: Data, name: String) throws(Trouble) {
        let c = try Circuit.read(data), x = try Changes(board, c)
        guard !x.isEmpty else { return say("“\(name)” has the same parts and connections as the board.") }
        proposal = Proposal(name: name, changes: x, revision: revision)
    }
    func take(_ p: Proposal, removeGone: Bool) {
        proposal = nil
        guard p.revision == revision else { return say("The board was changed meanwhile. Read the diagram again.") }
        let first = board.parts.isEmpty
        perform("Take over from “\(p.name)”") { $0 = p.changes.apply(to: $0, removeGone: removeGone) }
        say(first ? "The parts lie below the board. Choose a footprint for each, then move it to its place." : "Taken over. New parts lie below the board.")
        if first { goTo = scene.rooms.reduce(board.box ?? scene.rooms.first ?? Box(0, 0, mm, mm)) { $0.union($1) } }
    }
    func take(_ s: DXF.Shapes, name: String) {
        perform("Outline from “\(name)”") { b in
            b.outline = s.outline
            b.cutouts = s.cutouts.map { Cutout(id: b.newID(), $0) }
            b.holes = s.holes.map { Hole(id: b.newID(), $0.0, size: $0.1) }
        }
        if let x = Box(s.outline) { goTo = x; say((["The outline is \(Lengths.text(x.width)) × \(Lengths.text(x.height)) mm, with \(s.holes.count) holes and \(s.cutouts.count) cut-outs."] + s.notes).joined(separator: " ")) }
    }

    // MARK: Factory files

    enum Files { case none, working, ready(Factory.Made, revision: Int), failed(String) }
    private(set) var files = Files.none
    @ObservationIgnored private var making: Stop?
    /// The files that belong to the board as it is now.
    var made: Factory.Made? { if case .ready(let m, let n) = files, n == revision { m } else { nil } }
    func makeFiles() {
        making?.set()
        let stop = Stop(), b = board, n = revision, date = b.date.isEmpty ? Date.now.formatted(.iso8601.year().month().day()) : b.date
        making = stop
        files = .working
        Self.slow.async { [weak self] in
            var out: Files
            do throws(Trouble) { guard let m = try Factory.make(b, date: date, isStopped: { stop.isSet }) else { return }; out = .ready(m, revision: n) } catch { out = .failed(error.text) }
            Task { @MainActor in if let self, self.making === stop { self.files = out } }
        }
    }
    func stopFiles() { making?.set(); making = nil; files = .none }
}
