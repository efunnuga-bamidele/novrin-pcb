#if DEBUG
import AppKit
import PCBCore

/// `NOVRIN_SELFTEST=<empty folder>` drives the app with an invented circuit through its own canvas, keys, menu, fields and buttons, from the netlist to the files for the factory.
/// Nothing is shown and the user's files are not touched. Exit code 0 when everything was right.
@MainActor enum SelfTest {
    private static var bad = 0, checks = 0
    /// A lamp with its resistor. The diagram calls the pins of the lamp 1 and 2, the footprint K and A.
    static let netlist = """
    (export (version "E") (components
      (comp (ref "J1") (value "Supply")) (comp (ref "R1") (value "330")) (comp (ref "D1") (value "Red")))
     (nets (net (code "1") (name "PLUS") (node (ref "J1") (pin "1")) (node (ref "R1") (pin "1")))
      (net (code "2") (name "LED") (node (ref "R1") (pin "2")) (node (ref "D1") (pin "2")))
      (net (code "3") (name "GND") (node (ref "D1") (pin "1")) (node (ref "J1") (pin "2")))))
    """

    static func run(_ app: AppDelegate, _ folder: URL) {
        if ProcessInfo.processInfo.environment["NOVRIN_CRASH"] != nil { Task { await crash(app, folder) }; return }
        // Without a window in sight macOS would slow the app down
        let awake = ProcessInfo.processInfo.beginActivity(options: [.userInitiated, .latencyCritical], reason: "self-test")
        Task { try? await Task.sleep(for: .seconds(55)); say("done within a minute", false); exit(1) }
        Task {
            await all(app, folder)
            ProcessInfo.processInfo.endActivity(awake)
            print(bad == 0 ? "ok   all \(checks) checks" : "BAD  \(bad) of \(checks) wrong")
            exit(bad == 0 ? 0 : 1)
        }
    }
    private static func say(_ what: String, _ ok: Bool) { checks += 1; if !ok { bad += 1 }; print(ok ? "ok  " : "BAD ", what); fflush(stdout) }
    private static func expect(_ what: String, within seconds: Double = 6, _ check: () -> Bool) async {
        let end = Date().addingTimeInterval(seconds)
        while !check(), Date() < end { try? await Task.sleep(for: .milliseconds(20)) }
        say(what, check())
    }
    private static func rest(_ s: Double = 0.08) async { try? await Task.sleep(for: .seconds(s)) }

    /// A second copy of the app: makes a change, waits until it is kept, and dies.
    private static func crash(_ app: AppDelegate, _ folder: URL) async {
        app.start(folder, shows: false)
        let m = app.documents[0].model
        _ = m.setSize(30 * mm, 20 * mm)
        m.add(hole: Pt(5 * mm, 5 * mm), Pt(5 * mm, 5 * mm))
        try? await Task.sleep(for: .seconds(3.5))
        kill(getpid(), SIGKILL)
    }
    private static func press(_ code: UInt16, _ text: String, _ flags: NSEvent.ModifierFlags = [], in w: NSWindow) async {
        if flags.contains(.command) {
            // As the keyboard makes it: only then macOS compares it with the menu as usual
            let k = CGEvent(keyboardEventSource: nil, virtualKey: code, keyDown: true)!
            k.flags = flags.contains(.shift) ? [.maskCommand, .maskShift] : .maskCommand
            let e = NSEvent(cgEvent: k)!
            if !w.performKeyEquivalent(with: e) { _ = NSApp.mainMenu?.performKeyEquivalent(with: e) }
            return await rest()
        }
        let e = NSEvent.keyEvent(with: .keyDown, location: .zero, modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, characters: text, charactersIgnoringModifiers: text, isARepeat: false, keyCode: code)!
        NSApp.sendEvent(e)
        await rest()
    }
    /// Everything that VoiceOver finds in the window. Its buttons are pressed like VoiceOver does it.
    private static func elements(_ root: Any, _ depth: Int = 0) -> [NSObject] {
        guard depth < 60, let o = root as? NSObject else { return [] }
        return [o] + ((o.ask("accessibilityChildren") as? [Any]) ?? []).flatMap { elements($0, depth + 1) }
    }
    private static func find(_ label: String, in w: NSWindow) -> NSObject? { (w.contentView?.subviews ?? []).flatMap { elements($0) }.first { $0.ask("accessibilityLabel") as? String == label } }
    private static func push(_ label: String, in w: NSWindow) async {
        guard let b = find(label, in: w) else {
            print("     ", (w.contentView?.subviews ?? []).flatMap { elements($0) }.map { "\(type(of: $0)) \($0.ask("accessibilityLabel") as? String ?? "")" }.prefix(60))
            return say("there is a button “\(label)”", false)
        }
        _ = b.perform(NSSelectorFromString("accessibilityPerformPress"))
        await rest(0.12)
    }

    private static func all(_ app: AppDelegate, _ folder: URL) async {
        // The crash runs beside the other checks
        let crashFolder = folder.appendingPathComponent("crash"), child = Process()
        child.executableURL = Bundle.main.executableURL
        child.environment = ProcessInfo.processInfo.environment.merging(["NOVRIN_SELFTEST": crashFolder.path, "NOVRIN_CRASH": "1"]) { $1 }
        try? child.run()

        // SwiftUI makes its list of buttons only when something like VoiceOver asks
        _ = NSApp.perform(NSSelectorFromString("accessibilitySetValue:forAttribute:"), with: true as NSNumber, with: "AXEnhancedUserInterface")
        app.start(folder.appendingPathComponent("data"), shows: false)
        let d = app.documents[0], m = d.model, w = d.window
        w.setFrameAutosaveName("")
        w.setContentSize(NSSize(width: 1360, height: 850))
        w.alphaValue = 0
        // The real mouse passes over it while somebody works on this Mac
        w.ignoresMouseEvents = true
        w.orderFrontRegardless()
        w.makeKey()
        await rest(0.4)
        d.keeper.pause = 0.3
        guard let c = d.holder.canvas else { return say("there is a canvas", false) }
        d.ready()
        /// Through the canvas' own mouse handling: macOS ignores made-up events in a window that is not in front
        func mouse(_ kind: NSEvent.EventType, _ p: Pt, clicks: Int = 1, _ flags: NSEvent.ModifierFlags = []) {
            let e = NSEvent.mouseEvent(with: kind, location: c.convert(c.toView(p), to: nil), modifierFlags: flags, timestamp: ProcessInfo.processInfo.systemUptime, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: clicks, pressure: 1)!
            switch kind { case .mouseMoved: c.mouseMoved(with: e); case .leftMouseDown: c.mouseDown(with: e); case .leftMouseUp: c.mouseUp(with: e); default: c.mouseDragged(with: e) }
        }
        func click(_ p: Pt, clicks: Int = 1, _ flags: NSEvent.ModifierFlags = []) async { mouse(.mouseMoved, p, flags); mouse(.leftMouseDown, p, clicks: clicks, flags); mouse(.leftMouseUp, p, clicks: clicks, flags); await rest() }
        func pull(_ a: Pt, _ b: Pt) async { mouse(.leftMouseDown, a); for i in 1...6 { mouse(.leftMouseDragged, Pt(a.x + (b.x - a.x) * i / 6, a.y + (b.y - a.y) * i / 6)); await rest(0.01) }; mouse(.leftMouseUp, b); await rest() }
        func type(_ s: String) async { for ch in s { await press(["t": 17, "v": 9, "a": 0, "h": 4, "w": 13, "r": 15, "f": 3, "o": 31, "s": 1, " ": 49][String(ch)] ?? 0, String(ch), in: w) } }
        let enter = { await press(36, "\r", in: w) }, escape = { await press(53, "\u{1B}", in: w) }, undo = { await press(6, "z", .command, in: w) }
        func write(_ s: String) async { (w.firstResponder as? NSTextView)?.insertText(s, replacementRange: NSRange(location: NSNotFound, length: 0)); await rest() }
        func fields(_ v: NSView) -> [NSTextField] { (v as? NSTextField).map { [$0] } ?? [] + v.subviews.flatMap(fields) }
        func focus(_ label: String) async {
            d.holder.focus()
            await rest()
            guard let v = w.contentView, let f = fields(v).first(where: { $0.accessibilityLabel() == label }) else { print("     ", fields(w.contentView!).map { $0.accessibilityLabel() ?? "" }); return say("there is a field “\(label)”", false) }
            w.makeFirstResponder(f)
            f.currentEditor()?.selectAll(nil)
            await rest()
        }
        func p(_ x: Double, _ y: Double) -> Pt { Pt(Int(x * 1e6), Int(y * 1e6)) }
        func part(_ n: String) -> Part { m.board.parts.first { $0.name == n } ?? Part(id: -1, name: "?", at: .zero) }
        func pad(_ n: String, _ k: String) -> Pt { let q = part(n); return m.board.footprint(of: q)?.pads(k).first.map { q.place($0.at) } ?? .zero }
        func open() -> Int { m.joins?.open.count ?? -1 }

        // Outline and circuit
        say("the app begins with an empty board", m.board == Board())
        await push("50 × 40 mm", in: w)
        say("a button gives an outline", m.board.box == Box(0, 0, 50 * mm, 40 * mm) && c.window != nil)
        await focus("Width of the board"); await write("40"); await enter()
        say("the size can be typed", m.board.box?.width == 40 * mm && m.board.box?.height == 40 * mm)
        await focus("Height of the board"); await write("3"); await write("0"); await enter()
        say("key by key", m.board.box?.height == 30 * mm)
        d.holder.focus()
        await undo()
        say("⌘Z takes all keys of one field back together", m.board.box?.height == 40 * mm)
        await press(6, "z", [.command, .shift], in: w)
        let list = folder.appendingPathComponent("lamp.net")
        try? Data(netlist.utf8).write(to: list)
        d.askFile = { _ in list }
        await press(34, "i", .command, in: w)
        await expect("⌘I lists what is new before anything is changed") { w.attachedSheet != nil && m.board.parts.isEmpty && m.proposal?.changes.lines.count == 6 }
        await rest(0.4)
        if let sheet = w.attachedSheet { await press(36, "\r", in: sheet) }
        await expect("↩ takes them over, then the parts and nets are there") { m.board.parts.count == 3 && m.board.nets.count == 3 && w.attachedSheet == nil }
        guard m.board.parts.count == 3 else { return }
        w.makeKey()

        // GND is there already on the way to GND2: what is typed must not get mixed up
        m.tab = .nets; m.lit = m.board.nets.first { $0.name == "LED" }?.id
        await rest(0.2)
        await focus("Name")
        for ch in ["G", "N", "D"] { await write(ch) }
        say("a name that is taken is not used", m.board.nets.contains { $0.name == "LED" } && m.board.nets.count { $0.name == "GND" } == 1)
        await write("2"); await enter()
        say("the longer name is", m.board.nets.contains { $0.name == "GND2" })
        await focus("Name"); await write("LED"); await enter()
        m.lit = nil

        // Footprints and places
        for (n, f) in [("J1", "screw-5080-2"), ("R1", "axial-0207"), ("D1", "led-5")] { let id = part(n).id; m.perform("Choose a footprint") { $0.setFootprint(id, Library.byID[f]) } }
        await expect("pins without a pad are named, not guessed") { m.isChecked && m.findings.contains { $0.isFault && $0.text.contains("D1") } }
        m.change(part: part("D1").id, "Pad for a pin") { $0.pins = ["1": "K", "2": "A"] }
        await expect("two wires and a ground are missing") { open() == 3 }
        c.fit()
        await rest()
        m.pick([.part(part("J1").id)]); m.tab = .selected
        await rest(0.2)
        await focus("X"); await write("8"); await enter()
        await focus("Y"); await write("15"); await enter()
        await focus("Turned by"); await write("270"); await enter()
        say("place and turn can be typed", part("J1").at == p(8, 15) && part("J1").angle == 2700)
        await pull(part("R1").at, p(20, 22)); await pull(part("D1").at, p(33, 13))
        say("parts are pulled to the grid", part("R1").at == p(20, 22) && part("D1").at == p(33, 13))
        d.holder.focus()
        await type("r")
        say("R turns what is picked", part("D1").angle == 900)
        await type("f")
        let flipped = part("D1"), k = m.board.footprint(of: flipped)?.pads("K").first?.at ?? .zero
        say("F puts it on the other side, mirrored", flipped.isBack && flipped.place(k) == flipped.at + Geo.turn(Pt(-k.x, k.y), flipped.angle))
        await type("f")
        m.lock(true)
        await press(51, "\u{7F}", in: w)
        say("a locked part stays", m.board.parts.count == 3 && m.said.contains("Locked"))
        m.lock(false)

        // Tracks
        await type("t")
        await click(p(20, 36))
        say("a track begins only on copper", m.board.tracks.isEmpty && c.points.isEmpty && m.said.contains("Begin on a pad"))
        await click(pad("J1", "1"))
        say("it takes the net of the pad", m.board.net(c.net)?.name == "PLUS")
        mouse(.mouseMoved, pad("J1", "2"))
        await click(pad("J1", "2"))
        say("another net is refused, and named", m.board.tracks.isEmpty && c.blocked?.contains("J1 pad 2") == true)
        await click(pad("R1", "1"))
        let drawn = m.board.tracks
        say("a click on the pad ends it, in pieces of 45°", !drawn.isEmpty && c.points.isEmpty && drawn.allSatisfy { let x = abs($0.a.x - $0.b.x), y = abs($0.a.y - $0.b.y); return x == 0 || y == 0 || x == y })
        await expect("one connection less is missing") { open() == 2 }
        await click(pad("R1", "2")); mouse(.mouseMoved, p(29, 24)); await type("v")
        say("V adds a via and changes the layer", m.board.vias.count == 1 && m.layer == .bottom && !c.points.isEmpty)
        await click(pad("D1", "A"))
        await expect("the track goes on at the bottom to its pad") { open() == 1 && m.board.tracks.contains { $0.layer == .bottom } }
        await escape(); await escape()
        say("Esc ends the tool", m.tool == .select)

        // An area for the ground, then a short on purpose
        m.layer = .bottom
        await type("a")
        for q in [p(1, 1), p(39, 1), p(39, 29), p(1, 29)] { await click(q) }
        await enter()
        say("four corners and ↩ make an area of the ground", m.board.zones.count == 1 && m.board.net(m.board.zones[0].net)?.name == "GND")
        await expect("everything is connected, without a fault") { m.isChecked && open() == 0 && m.faults == 0 }
        for f in m.findings where f.isFault { print("      ", f.text) }
        let clean = m.board
        m.layer = .top
        await type("t"); await click(pad("J1", "1")); await click(pad("J1", "2"), .option)
        await expect("⌥ draws it anyway, and the check finds the short") { m.isChecked && m.findings.contains { $0.kind == .short } }
        await escape(); await escape()

        // Files of a board with a fault
        let zip = folder.appendingPathComponent("factory.zip")
        var asked = 0
        d.askPlace = { _ in zip }
        d.ask = { _ in asked += 1; return .alertFirstButtonReturn }
        await press(20, "3", .command, in: w)
        await expect("⌘3 makes the files and reads them back", within: 10) { m.page == .files && m.made != nil && m.isChecked }
        await rest(0.3)
        await push("Save Files with Faults…", in: w)
        say("with faults it asks, and Cancel saves nothing", asked == 1 && !FileManager.default.fileExists(atPath: zip.path))
        await undo()
        await expect("⌘Z removes the short, and the files are made again", within: 10) { m.board.tracks == clean.tracks && m.made != nil && m.isChecked && m.faults == 0 }
        await rest(0.3)
        await push("Save All as ZIP…", in: w)
        let package = (try? Data(contentsOf: zip)).flatMap { try? Package($0) }
        say("without faults it saves at once", asked == 1 && package != nil)
        if let package {
            say("the files hold all layers, holes and lists", package.sheet(.copper(.top)) != nil && package.sheet(.copper(.bottom)) != nil && package.sheet(.outline) != nil && package.drills.count >= 1 && package.texts.count >= 2)
            let back = Readback(m.board, package)
            say("read back, every net hangs together and none touches another", back?.wrong.isEmpty == true && back?.open.isEmpty == true && back?.short.isEmpty == true)
        }
        say("the picture shows the files", d.fileHolder.view?.package != nil)
        for (kind, name) in [(DocumentWindow.Kind.pdf, "a.pdf"), (.dxf, "a.dxf")] { let f = folder.appendingPathComponent(name); d.askPlace = { _ in f }; d.export(kind) }
        say("PDF and DXF are made", CGPDFDocument(folder.appendingPathComponent("a.pdf") as CFURL)?.numberOfPages == 3 && ((try? DXF.read(Data(contentsOf: folder.appendingPathComponent("a.dxf")))) != nil))

        // Automatic connections
        await press(18, "1", .command, in: w)
        await expect("back to the board") { m.page == .board && d.holder.canvas?.window != nil }
        guard let c2 = d.holder.canvas else { return }
        m.perform("x") { $0.tracks = []; $0.vias = []; $0.zones = [] }
        await expect("all wires are gone") { open() == 3 }
        m.tab = .nets
        await rest(0.2)
        await push("Connect All", in: w)
        await expect("the app finds ways that pass the check", within: 12) { m.routing == nil && open() == 0 && m.faults == 0 }
        await undo()
        say("one ⌘Z takes them back", m.board.tracks.isEmpty)
        await undo()

        // Hole and text; the canvas is a new one
        func tap(_ q: Pt) async { c2.fit(); for k in [NSEvent.EventType.mouseMoved, .leftMouseDown, .leftMouseUp] { let e = NSEvent.mouseEvent(with: k, location: c2.convert(c2.toView(q), to: nil), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 1)!; k == .mouseMoved ? c2.mouseMoved(with: e) : k == .leftMouseDown ? c2.mouseDown(with: e) : c2.mouseUp(with: e) }; await rest() }
        d.holder.focus()
        await type("h"); await tap(p(36, 26))
        say("H and a click add a hole", m.board.holes.count == 1 && m.board.holes[0].a == p(36, 26))
        await type("w"); await tap(p(20, 5))
        await expect("a new text can be typed at once") { w.firstResponder is NSTextView }
        await write("Lamp")
        say("and is there while typing", m.board.notes.last?.text == "Lamp")
        d.holder.focus()

        // Keys in a panel are not for the board
        m.pick([.part(part("R1").id)])
        let panel = NSWindow(contentRect: NSRect(x: 0, y: 0, width: 200, height: 60), styleMask: .titled, backing: .buffered, defer: false), field = NSTextField(frame: NSRect(x: 10, y: 10, width: 180, height: 24)), whole = m.board
        panel.alphaValue = 0
        panel.contentView?.addSubview(field)
        w.beginSheet(panel) { _ in }
        panel.makeKey()
        panel.makeFirstResponder(field)
        await press(15, "r", in: panel); await press(51, "\u{7F}", in: panel)
        say("keys in a panel stay there", m.board == whole)
        w.endSheet(panel)
        panel.orderOut(nil)
        w.makeKey()

        // An own footprint
        await press(19, "2", .command, in: w)
        await rest(0.3)
        await push("New Own Footprint", in: w)
        await rest(0.2)
        await push("Add a Pad", in: w)
        await rest(0.2)
        await focus("X of pad 3"); await write("5,08"); await enter()
        let own = m.board.footprint(m.footprint)
        say("an own footprint with a third pad", own?.isOwn == true && own?.pads.count == 3 && own?.pads.last?.number == "3" && own?.pads.last?.at.x == 5_080_000)
        await push("Place on the Board", in: w)
        say("it can be placed", m.page == .board && own.map { m.tool == .part($0.id) } == true)
        await rest(0.3)
        d.holder.focus()
        await escape()

        // Saving
        let file = folder.appendingPathComponent("Test.npcb")
        let kept = folder.path + "/data/Recovery/" + d.keeper.slot + ".npcb"
        await expect("without a file it is kept in the app's folder") { !d.keeper.isWaiting && FileManager.default.fileExists(atPath: kept) }
        d.ask = { _ in .alertSecondButtonReturn }
        say("closing asks, and Cancel stays", !d.mayClose())
        d.askPlace = { _ in file }
        await press(1, "s", .command, in: w)
        func isSaved(_ f: URL) -> Bool { (try? Store.load(f).0) == m.board && !d.keeper.hasUnsaved }
        await expect("⌘S saves") { isSaved(file) }
        await expect("the kept copy is gone") { !FileManager.default.fileExists(atPath: kept) }
        m.add(hole: p(3, 26), p(3, 26))
        await expect("changes go into the file by themselves") { isSaved(file) }
        let foreign = Data("something else".utf8)
        try? foreign.write(to: file)
        m.add(hole: p(3, 20), p(3, 20))
        await expect("a file changed by something else is not written over") { d.keeper.problem?.kind == .changedOutside }
        say("it is as it was", (try? Data(contentsOf: file)) == foreign)
        let second = folder.appendingPathComponent("Second.npcb")
        d.askPlace = { _ in second }
        say("saving under a new name works", d.saveAs() && d.keeper.problem == nil && d.keeper.name == "Second")

        // Files that must not be opened
        for (name, text, kind) in [("Newer", "{\"format\":\"novrin-pcb\",\"version\":2}", Trouble.Kind.newer), ("Damaged", "{\"format\":\"novrin-pcb\",\"ver", .damaged)] {
            let f = folder.appendingPathComponent(name + ".npcb")
            try? Data(text.utf8).write(to: f)
            let n = app.documents.count
            say("\(name): not opened, not touched", app.open(f, shows: false)?.kind == kind && app.documents.count == n && (try? Data(contentsOf: f)) == Data(text.utf8))
        }
        say("the same file is not opened twice", app.open(second, shows: false) == nil && app.documents.count == 1)
        let e = app.open(BoardModel(Samples.blinker), proposal: "Example", shows: false)
        e.ask = { _ in .alertThirdButtonReturn }
        e.window.performClose(nil)
        await expect("a window that nobody changed closes") { app.documents.count == 1 }

        // After the crash
        await expect("the second copy has died", within: 15) { !child.isRunning }
        let after = AppDelegate()
        after.start(crashFolder, shows: false)
        let found = after.documents.first
        say("after a crash the board is there again", after.documents.count == 1 && found?.model.board.holes.count == 1 && found?.model.board.box?.width == 30 * mm && found?.keeper.hasUnsaved == true && found?.keeper.url == nil)
    }
}
extension NSObject {
    fileprivate func ask(_ key: String) -> Any? { responds(to: NSSelectorFromString(key)) ? perform(NSSelectorFromString(key))?.takeUnretainedValue() : nil }
}
#endif
