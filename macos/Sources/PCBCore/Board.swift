import Foundation

/// The copper layers, from the top down.
public enum Layer: Int, CaseIterable, Sendable, Hashable {
    case top, inner1, inner2, bottom
    public var word: String { ["top", "inner1", "inner2", "bottom"][rawValue] }
    public var title: String { ["Top", "Inner 1", "Inner 2", "Bottom"][rawValue] }
    public init?(word: String) { guard let l = Layer.allCases.first(where: { $0.word == word }) else { return nil }; self = l }
    public var bit: UInt8 { 1 << UInt8(rawValue) }
}

public struct Pad: Hashable, Sendable {
    public enum Kind: String, Sendable, CaseIterable { case smd, through, /// A hole without copper
        bare }
    public enum Paste: String, Sendable, CaseIterable { case full, /// Four windows, for large pads under a part
        windows, none }
    public var number: String
    public var kind: Kind
    public var at: Pt
    public var width, height: Int
    /// Radius of the corners: 0 is a rectangle, half the smaller side is round.
    public var corner: Int
    public var hole: Int
    public var paste: Paste
    public init(_ number: String, _ kind: Kind, at: Pt, _ width: Int, _ height: Int, corner: Int, hole: Int = 0, paste: Paste = .full) {
        self.number = number; self.kind = kind; self.at = at; self.width = width; self.height = height; self.corner = corner; self.hole = hole; self.paste = paste
    }
    /// The copper round its own middle, seen from the side of the part, turned.
    public func shape(_ angle: Int, mirrored: Bool) -> Blob { Pad.shape(width, height, corner, angle, mirrored: mirrored) }
    static func shape(_ width: Int, _ height: Int, _ corner: Int, _ angle: Int, mirrored: Bool) -> Blob {
        let x = width / 2 - corner, y = height / 2 - corner
        let core: [Pt] = x == 0 && y == 0 ? [.zero] : y == 0 ? [Pt(-x, 0), Pt(x, 0)] : x == 0 ? [Pt(0, -y), Pt(0, y)] : [Pt(-x, -y), Pt(x, -y), Pt(x, y), Pt(-x, y)]
        // A mirrored rectangle is the same rectangle
        return Blob(core.map { Geo.turn($0, angle) }, corner)
    }
}
public struct Stroke: Hashable, Sendable {
    public var a, b: Pt
    public var width: Int
    public init(_ a: Pt, _ b: Pt, _ width: Int) { self.a = a; self.b = b; self.width = width }
}

/// What a part needs on the board, seen from the side it is on, at 0°.
public struct Footprint: Hashable, Sendable, Identifiable {
    public var id: String
    public var title: String
    /// Where the sizes come from, for the user.
    public var note: String
    public var pads: [Pad]
    public var lines: [Stroke]
    public var body: Box
    public var tall: Int
    /// Somebody has compared it with the datasheet of the part.
    public var isCompared = false
    public init(id: String, title: String, note: String, pads: [Pad], lines: [Stroke], body: Box, tall: Int) {
        self.id = id; self.title = title; self.note = note; self.pads = pads; self.lines = lines; self.body = body; self.tall = tall
    }
    public var isOwn: Bool { id.hasPrefix("own-") }
    /// The body and all pads.
    public var room: Box { pads.reduce(body) { let w = max($1.width, $1.hole) / 2, h = max($1.height, $1.hole) / 2; return $0.union(Box($1.at.x - w, $1.at.y - h, $1.at.x + w, $1.at.y + h)) } }
    public func pads(_ number: String) -> [Pad] { let k = Texts.key(number); return pads.filter { $0.kind != .bare && Texts.key($0.number) == k } }
    public var isSMD: Bool { pads.contains { $0.kind == .smd } }
}

public struct Part: Hashable, Sendable, Identifiable {
    public var id: Int
    public var name: String
    public var value = "", order = "", kind = ""
    /// Nil until the user has chosen.
    public var footprint: String?
    /// What the diagram asks for, in its own words.
    public var wish = ""
    public var at: Pt
    public var angle = 0
    public var isBack = false, isLocked = false
    /// The user says that this one is not on the board.
    public var isOff = false
    /// Pads for pins whose names differ.
    public var pins: [String: String] = [:]
    public var showsName = true, showsValue = false
    /// Middle of the name, from the middle of the part, seen from the top, not turned with the part.
    public var nameAt = Pt.zero
    public var isNameUpright = false
    public init(id: Int, name: String, at: Pt) { self.id = id; self.name = name; self.at = at }

    /// From the footprint to the board.
    public func place(_ p: Pt) -> Pt { at + Geo.turn(isBack ? Pt(-p.x, p.y) : p, angle) }
    public func pad(for pin: String) -> String { pins[pin] ?? pin }
}

public struct Net: Hashable, Sendable, Identifiable {
    public struct Pin: Hashable, Sendable { public var part: Int; public var pin: String; public init(_ part: Int, _ pin: String) { self.part = part; self.pin = pin } }
    public var id: Int
    public var name: String
    public var group: String
    public var pins: [Pin]
    public init(id: Int, name: String, group: String = NetClass.standard, pins: [Pin] = []) { self.id = id; self.name = name; self.group = group; self.pins = pins }
}
public struct NetClass: Hashable, Sendable, Identifiable {
    public static let standard = "Standard"
    public var name: String
    public var clearance = 200_000, width = 250_000, via = 800_000, viaHole = 400_000
    public init(_ name: String) { self.name = name }
    public var id: String { name }
}

public struct Track: Hashable, Sendable, Identifiable {
    public var id, net: Int
    public var layer: Layer
    public var a, b: Pt
    public var width: Int
    public init(id: Int, net: Int, layer: Layer, _ a: Pt, _ b: Pt, width: Int) { self.id = id; self.net = net; self.layer = layer; self.a = a; self.b = b; self.width = width }
    public var blob: Blob { Blob(a == b ? [a] : [a, b], width / 2) }
}
public struct Via: Hashable, Sendable, Identifiable {
    public var id, net: Int
    public var at: Pt
    public var size, hole: Int
    public init(id: Int, net: Int, at: Pt, size: Int, hole: Int) { self.id = id; self.net = net; self.at = at; self.size = size; self.hole = hole }
}
/// Copper that fills an outline.
public struct Zone: Hashable, Sendable, Identifiable {
    public var id, net: Int
    public var layer: Layer
    public var points: [Pt]
    /// Beside the rules; the larger one counts.
    public var clearance = 250_000
    /// Nothing gets thinner than this.
    public var least = 250_000
    public var hasSpokes = true
    public var spoke = 400_000, spokeGap = 300_000
    public init(id: Int, net: Int, layer: Layer, _ points: [Pt]) { self.id = id; self.net = net; self.layer = layer; self.points = points }
}
public struct Keepout: Hashable, Sendable, Identifiable {
    public var id: Int
    public var points: [Pt]
    /// Nil is all layers.
    public var layer: Layer?
    public init(id: Int, _ points: [Pt], layer: Layer? = nil) { self.id = id; self.points = points; self.layer = layer }
}
/// Without copper. A slot when a and b differ.
public struct Hole: Hashable, Sendable, Identifiable {
    public var id: Int
    public var a, b: Pt
    public var size: Int
    public init(id: Int, _ a: Pt, _ b: Pt? = nil, size: Int) { self.id = id; self.a = a; self.b = b ?? a; self.size = size }
    public var blob: Blob { Blob(a == b ? [a] : [a, b], size / 2) }
}
public struct Cutout: Hashable, Sendable, Identifiable {
    public var id: Int
    public var points: [Pt]
    public init(id: Int, _ points: [Pt]) { self.id = id; self.points = points }
}
/// Text on the print layer. `at` is its middle.
public struct Note: Hashable, Sendable, Identifiable {
    public var id: Int
    public var text: String
    public var at: Pt
    public var angle = 0
    public var height = 1_500_000, width = 200_000
    public var isBack = false
    public init(id: Int, _ text: String, at: Pt) { self.id = id; self.text = text; self.at = at }
    public var strokes: [Stroke] { Note.strokes(text, at: at, angle: angle, height: height, width: width, isBack: isBack) }
    static func strokes(_ s: String, at: Pt, angle: Int, height: Int, width: Int, isBack: Bool) -> [Stroke] {
        Strokes.lines(s, height: height).flatMap { l in
            let p = l.map { at + Geo.turn(isBack ? Pt(-$0.x, $0.y) : $0, angle) }
            return p.count == 1 ? [Stroke(p[0], p[0], width)] : zip(p, p.dropFirst()).map { Stroke($0, $1, width) }
        }
    }
}
/// A line on the print layer.
public struct Rule: Hashable, Sendable, Identifiable {
    public var id: Int
    public var a, b: Pt
    public var width = 200_000
    public var isBack = false
    public init(id: Int, _ a: Pt, _ b: Pt) { self.id = id; self.a = a; self.b = b }
    public var stroke: Stroke { Stroke(a, b, width) }
}

public struct Rules: Hashable, Sendable {
    public var clearance = 200_000, width = 200_000, hole = 300_000, ring = 150_000, edge = 300_000, between = 250_000, bare = 250_000, print = 150_000, mask = 50_000
    public init() {}
    public static let fields: [(key: String, title: String, path: WritableKeyPath<Rules, Int> & Sendable, range: ClosedRange<Int>)] = [
        ("clearance", "Smallest distance", \.clearance, 50_000...20 * mm), ("width", "Thinnest track", \.width, 50_000...20 * mm), ("hole", "Smallest hole", \.hole, 100_000...6 * mm), ("ring", "Ring round a hole", \.ring, 20_000...5 * mm),
        ("edge", "Copper to the edge", \.edge, 0...20 * mm), ("between", "Hole to hole", \.between, 50_000...20 * mm), ("bare", "Copper to a bare hole", \.bare, 50_000...20 * mm), ("print", "Thinnest print line", \.print, 50_000...mm), ("mask", "Mask margin", \.mask, 0...500_000),
    ]
}

/// A whole document. Plain values: a copy is a safe snapshot for undo and saving.
public struct Board: Hashable, Sendable {
    public var title = "", revision = "", date = ""
    /// 1, 2 or 4 copper layers.
    public var layers = 2
    public var thickness = 1_600_000
    public var opensVias = false
    public var rules = Rules()
    public var classes = [NetClass(NetClass.standard)]
    public var outline: [Pt] = []
    public var cutouts: [Cutout] = []
    public var holes: [Hole] = []
    public var footprints: [Footprint] = []
    public var parts: [Part] = []
    public var nets: [Net] = []
    public var tracks: [Track] = []
    public var vias: [Via] = []
    public var zones: [Zone] = []
    public var keepouts: [Keepout] = []
    public var notes: [Note] = []
    public var lines: [Rule] = []
    /// Never used twice, so that a number means one thing for undo too.
    public var nextID = 1
    public init() {}

    public mutating func newID() -> Int { nextID += 1; return nextID - 1 }
    public var copper: [Layer] { layers == 1 ? [.bottom] : layers == 2 ? [.top, .bottom] : Layer.allCases }
    public var copperBits: UInt8 { copper.reduce(0) { $0 | $1.bit } }
    public func part(_ id: Int?) -> Part? { parts.first { $0.id == id } }
    public func net(_ id: Int?) -> Net? { nets.first { $0.id == id } }
    public func footprint(_ id: String?) -> Footprint? { id.flatMap { i in footprints.first { $0.id == i } } }
    public func footprint(of p: Part) -> Footprint? { p.isOff ? nil : footprint(p.footprint) }
    public func group(of net: Int) -> NetClass { let n = self.net(net)?.group; return classes.first { $0.name == n } ?? classes[0] }
    public var box: Box? { Box(outline) }

    static let caution = "The check compares the drawing with your rules. It does not certify safety. A board for mains voltage needs a qualified person."
    public static var words: String { caution }

    /// The middle of the name when nobody has moved it: above the part, and readable.
    public static func usualName(_ f: Footprint?, _ p: Part) -> Pt {
        guard let f, let b = Box(f.room.corners.map { p.place($0) - p.at }) else { return Pt(0, 1_200_000) }
        return Pt(b.middle.x, b.y1 + 900_000)
    }
}
