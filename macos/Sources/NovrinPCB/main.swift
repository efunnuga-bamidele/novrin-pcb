import AppKit
import NovrinKit
import NovrinUI
import PCBCore
import UniformTypeIdentifiers

@MainActor final class AppDelegate: NSObject, NSApplicationDelegate, NSMenuItemValidation {
    private(set) var documents: [DocumentWindow] = []
    private(set) var recovery: Recovery?
    private var waiting: [URL] = []
    private var isReady = false
    private var look: NSKeyValueObservation?

    func applicationDidFinishLaunching(_ notification: Notification) {
        NSApp.mainMenu = menu()
        #if DEBUG
        if Demo.runIfAsked(self) { return }
        #endif
        start(AppFolder(app: "Novrin PCB").url)
    }
    /// Opens what a crash has left, then what was asked for, or else an empty board.
    func start(_ folder: URL, shows: Bool = true) {
        recovery = Recovery(folder.appendingPathComponent("Recovery", isDirectory: true))
        isReady = true
        look = NSApp.observe(\.effectiveAppearance) { [weak self] _, _ in Task { @MainActor in self?.followLook() } }
        let left = recovery?.left()
        for k in left?.kept ?? [] {
            let d = open(BoardModel(k.board), slot: k.slot, proposal: (k.path.map { URL(fileURLWithPath: $0).deletingPathExtension().lastPathComponent } ?? "Board") + " recovered", unsaved: true, shows: shows)
            d.model.say("The app stopped before this was saved in a file. Please save it now.")
        }
        waiting.forEach { open($0) }
        waiting = []
        if documents.isEmpty { new(shows: shows) }
        if let bad = left?.unreadable, !bad.isEmpty, shows { alert("One kept board could not be read.", "It is still there, in “\(bad[0].deletingLastPathComponent().path)”.") }
        if shows { NSApp.activate() }
    }

    /// The board is light or dark like the Mac; the window around it is always dark.
    func followLook() {
        let light = NSApp.effectiveAppearance.bestMatch(from: [.aqua, .darkAqua]) == .aqua
        for d in documents where d.model.isLight != light { d.model.isLight = light }
    }

    // MARK: Documents

    var current: DocumentWindow? { documents.first { $0.window.isKeyWindow } ?? documents.first { $0.window.isMainWindow } ?? documents.last }
    @discardableResult func new(shows: Bool = true) -> DocumentWindow {
        open(BoardModel(Board()), shows: shows)
    }
    @discardableResult func open(_ model: BoardModel, url: URL? = nil, stamp: Store.Stamp? = nil, slot: String = Recovery.newSlot(), proposal: String = "Board", unsaved: Bool = false, shows: Bool = true) -> DocumentWindow {
        let d = DocumentWindow(model, Keeper(model, url: url, stamp: stamp, recovery: recovery, slot: slot, proposal: proposal, unsaved: unsaved))
        d.onClose = { [weak self] d in self?.documents.removeAll { $0 === d } }
        d.isOpenElsewhere = { [weak self, weak d] url in self?.document(url).map { $0 !== d } ?? false }
        let last = documents.last
        documents.append(d)
        followLook()
        if shows { d.show(after: last?.window) }
        return d
    }
    private func document(_ url: URL) -> DocumentWindow? {
        func id(_ u: URL) -> NSObject? { try? u.resolvingSymlinksInPath().resourceValues(forKeys: [.fileResourceIdentifierKey]).fileResourceIdentifier as? NSObject }
        return documents.first { d in d.keeper.url.map { $0.resolvingSymlinksInPath().path == url.resolvingSymlinksInPath().path || (id($0) != nil && id($0) == id(url)) } ?? false }
    }
    /// Nil when the file cannot be opened; it is not touched then.
    @discardableResult func open(_ url: URL, shows: Bool = true) -> Trouble? {
        guard isReady else { waiting.append(url); return nil }
        if let d = document(url) { if shows { d.window.makeKeyAndOrderFront(nil) }; return nil }
        do throws(Trouble) {
            let (board, stamp) = try Store.load(url)
            // An empty window that nobody has used makes room
            let empty = documents.count == 1 && documents[0].keeper.url == nil && !documents[0].keeper.hasUnsaved ? documents[0] : nil
            open(BoardModel(board), url: url, stamp: stamp, shows: shows)
            empty?.window.close()
            return nil
        } catch {
            if shows { alert("“\(url.lastPathComponent)” could not be opened.", error.text) }
            return error
        }
    }
    private func alert(_ title: String, _ text: String) { let a = NSAlert(); a.messageText = title; a.informativeText = text; a.runModal() }

    func application(_ application: NSApplication, open urls: [URL]) { urls.filter(\.isFileURL).forEach { open($0) } }
    func applicationShouldHandleReopen(_ sender: NSApplication, hasVisibleWindows flag: Bool) -> Bool { if documents.isEmpty { new() }; return true }
    func applicationShouldTerminateAfterLastWindowClosed(_ sender: NSApplication) -> Bool { true }
    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        for d in documents { guard d.mayClose() else { return .terminateCancel } }
        // Only now, when all agreed
        documents.forEach { $0.keeper.finish() }
        return .terminateNow
    }

    // MARK: Menu

    private func menu() -> NSMenu {
        func item(_ title: String, _ action: Selector, _ key: String = "", _ flags: NSEvent.ModifierFlags = .command) -> NSMenuItem { let i = NSMenuItem(title: title, action: action, keyEquivalent: key); i.keyEquivalentModifierMask = flags; return i }
        let file = NSMenu(title: "File"), recent = NSMenu(title: "Open Recent"), holder = NSMenuItem(), recentItem = NSMenuItem(title: "Open Recent", action: nil, keyEquivalent: "")
        recent.delegate = self
        recentItem.submenu = recent
        for i in [item("New", #selector(newBoard), "n"), item("Open…", #selector(openBoard), "o"), recentItem, .separator(), item("Save…", #selector(saveBoard), "s"), item("Save As…", #selector(saveBoardAs), "s", [.command, .shift]), Command.goBack.item(), .separator(),
                  item("Compare with a Diagram…", #selector(readDiagram), "i"), item("Outline from DXF…", #selector(readOutline)), .separator(),
                  item("Factory Files…", #selector(factoryFiles), "e"), item("Export PDF…", #selector(exportPDF), "e", [.command, .shift]), item("Export DXF…", #selector(exportDXF))] { file.addItem(i) }
        holder.submenu = file
        let main = MainMenu.make(app: "Novrin PCB", extra: [holder] + Command.menus())
        // The family has Edit after our menus; here it comes second, as usual on the Mac
        if let edit = main.items.first(where: { $0.submenu?.title == "Edit" }) {
            main.removeItem(edit)
            main.insertItem(edit, at: 2)
            let m = edit.submenu!
            m.item(withTitle: "Undo")?.action = #selector(undoBoard(_:))
            m.item(withTitle: "Redo")?.action = #selector(redoBoard(_:))
        }
        return main
    }
    /// Whether the keyboard writes text now.
    /// Also true while a panel is in front: its keys are never meant for the board.
    var isTyping: Bool {
        if let key = NSApp.keyWindow, !documents.contains(where: { $0.window === key }) { return true }
        guard let w = current?.window else { return false }
        return w.attachedSheet != nil || w.firstResponder is NSText
    }

    @objc func command(_ sender: NSMenuItem) { if let c = Command(rawValue: sender.tag), let d = current, c.isPossible(d.model, typing: isTyping) { c.run(d.model, d) } }
    @objc func newBoard() { new() }
    @objc func openBoard() {
        let p = NSOpenPanel()
        p.allowedContentTypes = [DocumentWindow.type]
        p.allowsMultipleSelection = true
        if p.runModal() == .OK { p.urls.forEach { open($0) } }
    }
    @objc func openRecent(_ sender: NSMenuItem) { if let u = sender.representedObject as? URL { open(u) } }
    @objc func saveBoard() { current?.save() }
    @objc func saveBoardAs() { current?.saveAs() }
    @objc func exportPDF() { current?.export(.pdf) }
    @objc func readDiagram() { current?.readDiagram() }
    @objc func readOutline() { current?.readOutline() }
    @objc func factoryFiles() { current?.saveFiles() }
    @objc func exportDXF() { current?.export(.dxf) }
    @objc func undoBoard(_ sender: Any?) { if isTyping { NSApp.sendAction(Selector(("undo:")), to: nil, from: sender) } else { current?.model.undo() } }
    @objc func redoBoard(_ sender: Any?) { if isTyping { NSApp.sendAction(Selector(("redo:")), to: nil, from: sender) } else { current?.model.redo() } }

    func validateMenuItem(_ i: NSMenuItem) -> Bool {
        guard let d = current else { return [#selector(newBoard), #selector(openBoard), #selector(openRecent(_:))].contains(i.action) }
        switch i.action {
        case #selector(command(_:)):
            guard let c = Command(rawValue: i.tag) else { return false }
            i.state = c.isOn(d.model) == true ? .on : .off
            return c.isPossible(d.model, typing: isTyping)
        case #selector(undoBoard(_:)): i.title = isTyping ? "Undo" : "Undo" + (d.model.undoTitle.map { " \($0)" } ?? ""); return isTyping || d.model.undoTitle != nil
        case #selector(redoBoard(_:)): i.title = isTyping ? "Redo" : "Redo" + (d.model.redoTitle.map { " \($0)" } ?? ""); return isTyping || d.model.redoTitle != nil
        case #selector(saveBoard): i.title = d.keeper.url == nil ? "Save…" : "Save"; return true
        default: return true
        }
    }
}
extension AppDelegate: NSMenuDelegate {
    func menuNeedsUpdate(_ menu: NSMenu) {
        menu.removeAllItems()
        for u in NSDocumentController.shared.recentDocumentURLs { let i = NSMenuItem(title: u.lastPathComponent, action: #selector(openRecent(_:)), keyEquivalent: ""); i.representedObject = u; i.target = self; menu.addItem(i) }
        if menu.items.isEmpty { let i = NSMenuItem(title: "None yet", action: nil, keyEquivalent: ""); i.isEnabled = false; menu.addItem(i) }
    }
}

IconExport.runIfAsked(emblem: .board, palette: .copper)
let delegate = AppDelegate()
NSApplication.shared.delegate = delegate
NSApp.setActivationPolicy(.regular)
NSApp.run()
