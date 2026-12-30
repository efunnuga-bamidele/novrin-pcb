import AppKit
import PCBCore
import NovrinUI
import UniformTypeIdentifiers

/// A window with one board.
@MainActor final class DocumentWindow: NSObject, NSWindowDelegate {
    let model: BoardModel
    let keeper: Keeper
    let holder = CanvasHolder(), fileHolder = FileHolder()
    let window: NSWindow
    var onClose: (DocumentWindow) -> Void = { _ in }
    /// Asks for a place. Tests answer by themselves.
    var askPlace: (NSSavePanel) -> URL? = { $0.runModal() == .OK ? $0.url : nil }
    var askFile: (NSOpenPanel) -> URL? = { $0.runModal() == .OK ? $0.url : nil }
    var ask: (NSAlert) -> NSApplication.ModalResponse = { $0.runModal() }
    /// Is this file open in another window?
    var isOpenElsewhere: (URL) -> Bool = { _ in false }
    static let type = UTType(filenameExtension: FileFormat.ending) ?? .json

    init(_ model: BoardModel, _ keeper: Keeper) {
        self.model = model
        self.keeper = keeper
        let actions = DocumentActions()
        window = AppWindow.make(title: "Novrin PCB", minimum: NSSize(width: 1160, height: 700), content: RootView(model: model, keeper: keeper, holder: holder, fileHolder: fileHolder, actions: actions))
        super.init()
        window.delegate = self
        window.tabbingMode = .disallowed
        actions.save = { [weak self] in self?.save() }
        actions.saveAs = { [weak self] in self?.saveAs() }
        actions.replace = { [weak self] in guard let self, let url = keeper.url else { return }; keeper.save(as: url); named() }
        actions.readAgain = { [weak self] in self?.readAgain() }
        actions.export = { [weak self] in self?.export($0) }
        actions.diagram = { [weak self] in self?.readDiagram() }
        actions.outline = { [weak self] in self?.readOutline() }
        actions.files = { [weak self] in self?.saveFiles() }
        named()
    }
    func show(after other: NSWindow? = nil) {
        if let other { window.setFrameOrigin(NSPoint(x: other.frame.minX + 26, y: other.frame.minY - 26)) }
        window.makeKeyAndOrderFront(nil)
        ready()
    }
    func ready() {
        window.contentView?.layoutSubtreeIfNeeded()
        holder.canvas?.fit()
        holder.focus()
    }
    private func named() {
        window.title = keeper.name
        window.representedURL = keeper.url
        if let url = keeper.url { NSDocumentController.shared.noteNewRecentDocumentURL(url) }
    }

    // MARK: Saving

    /// Text that is still being composed goes into the board first.
    private func endTyping() { if window.firstResponder is NSText { window.makeFirstResponder(nil) } }
    @discardableResult func save() -> Bool {
        endTyping()
        if keeper.url == nil || keeper.problem?.kind == .gone { return saveAs() }
        return keeper.saveNow()
    }
    @discardableResult func saveAs() -> Bool {
        endTyping()
        let p = NSSavePanel()
        p.allowedContentTypes = [Self.type]
        p.nameFieldStringValue = keeper.name
        if let url = keeper.url { p.directoryURL = url.deletingLastPathComponent() }
        guard let url = askPlace(p) else { return false }
        guard !isOpenElsewhere(url) else { alert("“\(url.lastPathComponent)” is open in another window.", "Choose another name, or close that window first."); return false }
        let done = keeper.save(as: url)
        if done { named() }
        return done
    }
    private func readAgain() {
        do throws(Trouble) { try keeper.readAgain() } catch { alert("The file cannot be opened.", error.text + " Your board is still here.") }
    }
    private func alert(_ title: String, _ text: String) {
        let a = NSAlert()
        a.messageText = title
        a.informativeText = text
        _ = ask(a)
    }

    /// True when the window may go: everything is in a file, or the user does not want it.
    func mayClose() -> Bool {
        endTyping()
        if keeper.url != nil, keeper.saveNow() { return true }
        guard keeper.hasUnsaved else { return true }
        let a = NSAlert()
        a.messageText = "Save “\(keeper.name)”?"
        a.informativeText = keeper.problem?.text ?? "The board is not in a file yet. If you do not save it, it will be lost."
        a.addButton(withTitle: "Save…")
        a.addButton(withTitle: "Cancel")
        a.addButton(withTitle: "Delete Changes").hasDestructiveAction = true
        window.deminiaturize(nil)
        return switch ask(a) { case .alertFirstButtonReturn: saveAs(); case .alertThirdButtonReturn: true; default: false }
    }
    func windowShouldClose(_ sender: NSWindow) -> Bool { mayClose() }
    func windowWillClose(_ notification: Notification) { keeper.finish(); onClose(self) }

    // MARK: From outside

    private func choose(_ endings: [String], _ words: String) -> URL? {
        endTyping()
        let p = NSOpenPanel()
        p.allowedContentTypes = endings.compactMap { UTType(filenameExtension: $0) }
        p.message = words
        return askFile(p)
    }
    private func bytes(_ url: URL, most: Int) throws(Trouble) -> Data {
        do {
            if let n = try url.resourceValues(forKeys: [.fileSizeKey]).fileSize, n > most { throw Trouble(.refused, "The file is too large.") }
            return try Data(contentsOf: url)
        } catch let t as Trouble { throw t } catch { throw Trouble(.disk, error.localizedDescription) }
    }
    func readDiagram() {
        guard let url = choose(["nsch", "net", "xml"], "Choose a diagram of Novrin Schematic (.nsch) or a KiCad netlist (.net).") else { return }
        do throws(Trouble) { try model.propose(bytes(url, most: 64 << 20), name: url.lastPathComponent) } catch { alert("“\(url.lastPathComponent)” cannot be used.", error.text) }
    }
    func readOutline() {
        guard let url = choose(["dxf"], "Choose a DXF drawing. Its largest closed line becomes the outline; the outline, cut-outs and holes of the board are replaced.") else { return }
        do throws(Trouble) { model.take(try DXF.read(bytes(url, most: 64 << 20)), name: url.lastPathComponent); model.page = .board } catch { alert("“\(url.lastPathComponent)” cannot be used.", error.text) }
    }

    // MARK: Export

    enum Kind { case pdf, dxf }
    func data(_ k: Kind) throws(Trouble) -> Data {
        let b = model.board
        if k == .pdf { return try Paper.pdf(b) }
        let c = Copper(b)
        guard let f = Fill(b, c) else { throw Trouble(.refused, "The areas could not be worked out.") }
        return DXF.write(b, c, f)
    }
    private func write(_ d: Data, _ type: UTType, _ name: String) throws {
        let p = NSSavePanel()
        p.allowedContentTypes = [type]
        p.nameFieldStringValue = name
        guard let url = askPlace(p) else { return }
        try d.write(to: url, options: .atomic)
        // What is on the disk is what was made
        guard try Data(contentsOf: url) == d else { throw Trouble(.disk, "The file could not be read back. Please save it again.") }
        model.say("Saved as “\(url.lastPathComponent)”.")
    }
    func export(_ k: Kind) {
        endTyping()
        do { try write(data(k), k == .pdf ? .pdf : UTType(filenameExtension: "dxf") ?? .data, keeper.name) } catch { alert("The export did not work.", (error as? Trouble)?.text ?? error.localizedDescription) }
    }
    /// Only files that belong to the board as it is now, and with faults only after a clear yes.
    func saveFiles() {
        endTyping()
        guard model.isChecked, let made = model.made else { return model.page = .files }
        let n = model.faults
        if n > 0 {
            let a = NSAlert()
            a.alertStyle = .critical
            a.messageText = "The board has \(n) \(n == 1 ? "fault" : "faults")."
            a.informativeText = model.findings.filter(\.isFault).prefix(4).map { "• " + $0.text }.joined(separator: "\n") + (n > 4 ? "\n• and \(n - 4) more" : "") + "\n\nA factory makes the board as the files say. It would probably not work."
            a.addButton(withTitle: "Cancel")
            a.addButton(withTitle: "Save Files with Faults").hasDestructiveAction = true
            guard ask(a) == .alertSecondButtonReturn else { return }
        }
        do { try write(made.zip, .zip, Factory.plainName(model.board.title.isEmpty ? keeper.name : model.board.title) + "-factory") } catch { alert("The files were not saved.", (error as? Trouble)?.text ?? error.localizedDescription) }
    }
}
