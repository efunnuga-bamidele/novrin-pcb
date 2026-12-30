#if DEBUG
import AppKit
import NovrinKit
import NovrinUI
import PCBCore

/// Invented boards for pictures, trials and tests, in folders of their own.
@MainActor enum Demo {
    /// The sensor board with a few things that are wrong.
    static func wrong() -> Board {
        var b = Samples.sensor
        let n = b.tracks.count
        if n > 6 { b.tracks[n / 2].width = 100_000; b.tracks.remove(at: n / 3) }
        if let i = b.parts.firstIndex(where: { $0.name.hasPrefix("C") }) { b.parts[i].at.x += 900_000 }
        if let p = b.parts.first { b.parts[0].at = Pt(p.at.x, p.at.y + 200_000) }
        return b
    }
    /// What a diagram gives: parts without footprints, beside an outline.
    static func fresh() -> Board {
        var b = Samples.blinker
        b.tracks = []; b.vias = []; b.zones = []
        let ids = b.parts.map(\.id)
        for i in ids.dropLast(3) { b.setFootprint(i, nil) }
        b.park(ids)
        return b
    }
    static func runIfAsked(_ app: AppDelegate) -> Bool {
        let e = ProcessInfo.processInfo.environment
        if let path = e["NOVRIN_SELFTEST"] { SelfTest.run(app, URL(fileURLWithPath: path, isDirectory: true)); return true }
        guard e["NOVRIN_DEMO"] != nil || e["NOVRIN_SNAPSHOT"] != nil || e["NOVRIN_DATA"] != nil else { return false }
        let folder = e["NOVRIN_DATA"].map { URL(fileURLWithPath: $0, isDirectory: true) } ?? FileManager.default.temporaryDirectory.appendingPathComponent("novrin-pcb-demo-\(getpid())"), scene = e["NOVRIN_SCENE"] ?? ""
        app.start(folder, shows: e["NOVRIN_DATA"] != nil && e["NOVRIN_SNAPSHOT"] == nil)
        if e["NOVRIN_DEMO"] == nil, e["NOVRIN_SNAPSHOT"] == nil { return true }
        let board = switch scene { case "checks", "faults": wrong(); case "blinker": Samples.blinker; case "single": Samples.single; case "large": Samples.large(parts: 2000, tracks: 20_000); case "fresh", "several", "changes": fresh(); default: Samples.sensor }
        let d = scene == "start" ? app.documents[0] : app.open(BoardModel(board), proposal: "Example board", shows: e["NOVRIN_SNAPSHOT"] == nil)
        if scene != "start" { app.documents.first?.window.close() }
        if let path = e["NOVRIN_SNAPSHOT"] { Task { await snapshot(d, path, e, folder); if e["NOVRIN_DATA"] == nil { try? FileManager.default.removeItem(at: folder) }; exit(0) } }
        return true
    }
    /// `NOVRIN_SCENE`: `start`, `board`, `part`, `track`, `blocked`, `area`, `via`, `zone`, `place`, `several`, `drag`, `close`, `bottom`, `checks`, `settings`, `nets`, `library`, `footprint`, `own`, `files`, `faults`, `list`, `changes`, `blinker`, `single`, `fresh`, `large` or `problem`.
    /// `NOVRIN_SIZE`: `1400x900` or `smallest`; `NOVRIN_LOOK`: `light` or `dark`.
    private static func snapshot(_ d: DocumentWindow, _ path: String, _ e: [String: String], _ folder: URL) async {
        let w = d.window, m = d.model, scene = e["NOVRIN_SCENE"] ?? ""
        if let look = e["NOVRIN_LOOK"] { NSApp.appearance = NSAppearance(named: look == "light" ? .aqua : .darkAqua) }
        w.setFrameAutosaveName("")
        let size = e["NOVRIN_SIZE"] == "smallest" ? [w.contentMinSize.width, w.contentMinSize.height] : (e["NOVRIN_SIZE"] ?? "1440x900").split(separator: "x").compactMap { Double($0) }
        w.setContentSize(NSSize(width: size[0], height: size[1]))
        w.alphaValue = 0
        w.ignoresMouseEvents = true
        w.orderFrontRegardless()
        d.ready()
        try? await Task.sleep(for: .seconds(0.8))
        while !m.isChecked { try? await Task.sleep(for: .milliseconds(50)) }
        let b = m.board, c = d.holder.canvas
        func event(_ kind: NSEvent.EventType, _ p: Pt) -> NSEvent { NSEvent.mouseEvent(with: kind, location: c!.convert(c!.toView(p), to: nil), modifierFlags: [], timestamp: 0, windowNumber: w.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: 0)! }
        func move(_ p: Pt) { c?.mouseMoved(with: event(.mouseMoved, p)) }
        func click(_ p: Pt) { move(p); c?.mouseDown(with: event(.leftMouseDown, p)); c?.mouseUp(with: event(.leftMouseUp, p)) }
        func tool(_ t: Tool) async { m.tool = t; try? await Task.sleep(for: .seconds(0.2)) }
        let u = b.parts.first { $0.name == "U1" } ?? b.parts.first
        switch scene {
        case "part": if let u { m.pick([.part(u.id)]) }
        case "track", "blocked":
            m.perform("x") { b in b.tracks = [] }
            await tool(.track)
            if let i = m.scene.copper.items.first(where: { i in if case .pad(let p, _) = i.ref { p == u?.id && i.net > 0 } else { false } }) { click(i.at); try? await Task.sleep(for: .seconds(0.3)); move(scene == "track" ? i.at + Pt(-3 * mm, -5 * mm) : i.at + Pt(5 * mm, -200_000)) }
        case "area": await tool(.area); if let x = b.box { click(Pt(x.x0 + 3 * mm, x.y0 + 3 * mm)); click(Pt(x.x1 - 3 * mm, x.y0 + 3 * mm)); move(Pt(x.x1 - 8 * mm, x.y1 - 6 * mm)) }
        case "via": if let v = b.vias.first { m.pick([.via(v.id)]) }
        case "zone": if let z = b.zones.first { m.layer = z.layer; m.pick([.zone(z.id)]) }
        case "place": await tool(.part("soic-8")); if let x = b.box { move(x.middle) }
        case "several": m.pick(Set(b.parts.filter { $0.name.hasPrefix("R") }.map { .part($0.id) }))
        case "drag": if let u, let c { m.pick([.part(u.id)]); c.mouseDown(with: event(.leftMouseDown, u.at)); c.mouseDragged(with: event(.leftMouseDragged, u.at + Pt(4 * mm, 3 * mm))) }
        case "close": if let u { m.goTo = Box(u.at, u.at).grown(5 * mm); m.pick([]) }
        case "bottom": m.layer = .bottom
        case "checks": m.tab = .checks; if let x = m.findings.first(where: { $0.at != nil }) { m.show(x); m.tab = .checks }
        case "library": m.tab = .board; m.perform("x") { $0.classes.append(NetClass("Mains")) }
        case "settings": m.tab = .board
        case "nets": m.tab = .nets; m.lit = b.nets.first { $0.name == "GND" }?.id
        case "footprint": m.page = .footprints; m.footprint = u?.footprint
        case "own": m.page = .footprints; var n = ""; if let f = b.footprint(u?.footprint) { m.perform("x") { n = $0.ownCopy(f) } }; m.footprint = n
        case "files", "faults", "list": m.page = .files; for _ in 0..<200 where m.made == nil || !m.isChecked { try? await Task.sleep(for: .milliseconds(50)) }
        case "changes":
            let net = "(export (version \"E\") (components (comp (ref \"R1\") (value \"47k\")) (comp (ref \"R9\") (value \"1k\"))) (nets (net (code \"1\") (name \"VCC\") (node (ref \"R1\") (pin \"1\")) (node (ref \"R9\") (pin \"1\")))))"
            do { try m.propose(Data(net.utf8), name: "blinker.net") } catch { print(error) }
        case "problem":
            let f = folder.appendingPathComponent("Example board.npcb")
            d.keeper.save(as: f)
            try? Data("changed".utf8).write(to: f)
            m.perform("x") { $0.revision = "B" }
            d.keeper.saveNow()
        default: break
        }
        try? await Task.sleep(for: .seconds(1.6))
        if let sheet = w.attachedSheet { write(sheet, to: path) } else { write(w, to: path) }
    }
    static func write(_ window: NSWindow, to path: String) {
        guard let view = window.contentView, let rep = view.bitmapImageRepForCachingDisplay(in: view.bounds) else { return }
        // The ground of a sheet is drawn by the system, not by the view
        if window.sheetParent != nil, let c = NSGraphicsContext(bitmapImageRep: rep) { NSGraphicsContext.saveGraphicsState(); NSGraphicsContext.current = c; window.effectiveAppearance.performAsCurrentDrawingAppearance { NSColor.windowBackgroundColor.setFill(); view.bounds.fill() }; NSGraphicsContext.restoreGraphicsState() }
        view.cacheDisplay(in: view.bounds, to: rep)
        try? rep.representation(using: .png, properties: [:])?.write(to: URL(fileURLWithPath: path))
    }
}
#endif
