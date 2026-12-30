import AppKit
import PCBCore

/// Everything in the menu bar that belongs to the board. The File menu is made in main.swift.
enum Command: Int, CaseIterable {
    case delete = 1, selectAll, turn, turnBack, flip, lock, unlock, connectPart, connectAll, stop
    case select, track, via, area, keepout, outline, cutout, hole, slot, text, line, fillBoard
    case board, footprints, files, selected, settings, nets, checks
    case print, areas, open, zoomIn, zoomOut, fit, goBack

    private var look: (String, String, NSEvent.ModifierFlags) {
        switch self {
        case .delete: ("Delete", "\u{8}", [])
        case .selectAll: ("Select Everything", "a", [.command, .shift])
        case .turn: ("Turn Left by 90°", "r", .command)
        case .turnBack: ("Turn Right by 90°", "r", [.command, .shift])
        case .flip: ("Put on the Other Side", "f", [.command, .shift])
        case .lock: ("Lock", "l", .command)
        case .unlock: ("Unlock", "l", [.command, .shift])
        case .connectPart: ("Connect This Part by Itself", "", [])
        case .connectAll: ("Connect Everything by Itself", "", [])
        case .stop: ("Stop Looking for Ways", ".", .command)
        case .select: ("Select and Move", "", [])
        case .track: ("Draw a Track", "", [])
        case .via: ("Add a Via", "", [])
        case .area: ("Draw a Copper Area", "", [])
        case .keepout: ("Draw a Keep-Out Area", "", [])
        case .outline: ("Draw the Outline", "", [])
        case .cutout: ("Draw a Cut-Out", "", [])
        case .hole: ("Add a Hole", "", [])
        case .slot: ("Add a Slot", "", [])
        case .text: ("Add a Text", "", [])
        case .line: ("Add a Line on the Print", "", [])
        case .fillBoard: ("Copper Area over the Whole Board", "", [])
        case .board: ("Board", "1", .command)
        case .footprints: ("Footprints", "2", .command)
        case .files: ("Files", "3", .command)
        case .selected: ("Show Selected", "1", [.command, .option])
        case .settings: ("Show Board and Rules", "2", [.command, .option])
        case .nets: ("Show Nets", "3", [.command, .option])
        case .checks: ("Show Checks", "4", [.command, .option])
        case .print: ("Print Layer", "", [])
        case .areas: ("Copper Areas", "", [])
        case .open: ("Missing Connections", "", [])
        case .zoomIn: ("Zoom In", "+", .command)
        case .zoomOut: ("Zoom Out", "-", .command)
        case .fit: ("Whole Board", "0", .command)
        case .goBack: ("Go Back to How It Was Opened", "", [])
        }
    }
    @MainActor func item() -> NSMenuItem {
        let (title, key, flags) = look, i = NSMenuItem(title: title, action: #selector(AppDelegate.command(_:)), keyEquivalent: key)
        i.keyEquivalentModifierMask = flags
        i.tag = rawValue
        return i
    }
    @MainActor static func menus() -> [NSMenuItem] {
        func menu(_ title: String, _ groups: [[Command]]) -> NSMenuItem {
            let m = NSMenu(title: title)
            for (n, g) in groups.enumerated() { if n > 0 { m.addItem(.separator()) }; g.forEach { m.addItem($0.item()) } }
            let holder = NSMenuItem()
            holder.submenu = m
            return holder
        }
        return [menu("Draw", [[.select], [.track, .via, .area, .fillBoard, .keepout], [.outline, .cutout, .hole, .slot], [.text, .line]]),
                menu("Board", [[.selectAll], [.turn, .turnBack, .flip], [.lock, .unlock], [.connectPart, .connectAll, .stop], [.delete]]),
                menu("View", [[.board, .footprints, .files], [.selected, .settings, .nets, .checks], [.print, .areas, .open], [.zoomIn, .zoomOut, .fit]])]
    }
    private var tool: Tool? {
        switch self { case .select: .select; case .track: .track; case .via: .via; case .area: .area; case .keepout: .keepout; case .outline: .outline; case .cutout: .cutout; case .hole: .hole; case .slot: .slot; case .text: .text; case .line: .line; default: nil }
    }
    /// A tick in the menu; nil when it is not something that is on or off.
    @MainActor func isOn(_ m: BoardModel) -> Bool? {
        switch self {
        case .print: m.showsPrint
        case .areas: m.showsAreas
        case .open: m.showsOpen
        default: tool.map { m.page == .board && m.tool == $0 }
        }
    }
    @MainActor private func openOf(_ m: BoardModel) -> [Joins.Open] {
        let ids = Set(m.pickedParts), items = m.scene.copper.items
        func isIn(_ i: Int) -> Bool { if case .pad(let p, _) = items[i].ref { ids.contains(p) } else { false } }
        return ids.isEmpty ? [] : m.joins?.open.filter { isIn($0.from) || isIn($0.to) } ?? []
    }
    @MainActor func isPossible(_ m: BoardModel, typing: Bool) -> Bool {
        // Delete belongs to the text that is being typed
        if typing, [.delete, .selectAll, .turn, .turnBack, .flip].contains(self) { return false }
        let onBoard = m.page == .board
        switch self {
        case .delete: return onBoard && !m.picked.isEmpty
        case .turn, .turnBack: return onBoard && m.picked.contains { if case .part = $0 { true } else if case .note = $0 { true } else { m.picked.count > 1 } }
        case .flip: return onBoard && m.canFlip
        case .lock: return onBoard && m.pickedParts.contains { m.board.part($0)?.isLocked == false }
        case .unlock: return onBoard && m.pickedParts.contains { m.board.part($0)?.isLocked == true }
        case .connectPart: return onBoard && m.routing == nil && !openOf(m).isEmpty
        case .connectAll: return m.routing == nil && m.joins?.open.isEmpty == false
        case .stop: return m.routing != nil
        case .via: return m.board.layers > 1
        case .zoomIn, .zoomOut, .fit: return onBoard
        case .goBack: return m.canGoBack
        default: return true
        }
    }
    @MainActor func run(_ m: BoardModel, _ d: DocumentWindow) {
        if let tool { m.page = .board; m.tool = tool; d.holder.focus(); return }
        let canvas = d.holder.canvas
        switch self {
        case .delete: m.delete()
        case .selectAll: m.pickAll()
        case .turn: m.turn(900)
        case .turnBack: m.turn(-900)
        case .flip: m.flip()
        case .lock: m.lock(true)
        case .unlock: m.lock(false)
        case .connectPart: m.connect(openOf(m), "Connecting this part…")
        case .connectAll: m.connectAll()
        case .stop: m.stopRouting()
        case .fillBoard: m.page = .board; m.fillBoard()
        case .board: m.page = .board
        case .footprints: m.page = .footprints
        case .files: m.page = .files
        case .selected: m.page = .board; m.tab = .selected
        case .settings: m.page = .board; m.tab = .board
        case .nets: m.page = .board; m.tab = .nets
        case .checks: m.page = .board; m.tab = .checks
        case .print: m.showsPrint.toggle()
        case .areas: m.showsAreas.toggle()
        case .open: m.showsOpen.toggle()
        case .zoomIn: canvas?.zoom(by: 1.25)
        case .zoomOut: canvas?.zoom(by: 0.8)
        case .fit: canvas?.fit()
        case .goBack: m.goBackToOpened()
        default: break
        }
    }
}
