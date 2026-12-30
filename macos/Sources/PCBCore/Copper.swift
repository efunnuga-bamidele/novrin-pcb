import Foundation

/// A thing on the board, to select it or to show it.
public enum Ref: Hashable, Sendable {
    case part(Int), pad(part: Int, index: Int), track(Int), via(Int), zone(Int), keepout(Int), hole(Int), cutout(Int), note(Int), line(Int), net(Int), footprint(String), outline
}

/// All copper and all holes of a board, with their places worked out. Made again from the board after each change.
public struct Copper: Sendable {
    public struct Item: Sendable {
        public let ref: Ref
        /// Pads without a net have a number below 0 of their own; a track without a net has 0.
        public let net: Int
        public let layers: UInt8
        public let blob: Blob
        public var isPad: Bool { if case .pad = ref { true } else { false } }
        public var isTrack: Bool { if case .track = ref { true } else { false } }
        /// A place in the middle of it.
        public var at: Pt { blob.core.count == 2 ? Pt((blob.core[0].x + blob.core[1].x) / 2, (blob.core[0].y + blob.core[1].y) / 2) : Box(blob.core)!.middle }
    }
    public struct Drill: Sendable {
        public let ref: Ref
        public let blob: Blob
        /// Belongs to a pad or via.
        public let isPlated: Bool
    }
    public struct PadInfo: Sendable {
        /// Index in the parts of the board and in the pads of the footprint.
        public let part, pad: Int
        public let at: Pt
        public let item: Int?
    }
    public struct Clash: Sendable { public let part: Int; public let pin: String; public let pad: String; public let isMissing: Bool }

    public private(set) var items: [Item] = []
    public private(set) var drills: [Drill] = []
    public private(set) var pads: [PadInfo] = []
    /// Pins whose pad is not there, or whose pad has another net already.
    public private(set) var clashes: [Clash] = []
    public let boxes: [Box]
    public let grid: Grid
    public let drillGrid: Grid
    /// Smallest distance for each net.
    private var distances: [Int: Int] = [:]
    private let least: Int
    /// Place in the parts of the board, by number.
    public let partIndex: [Int: Int]
    public let footprints: [String: Footprint]

    public init(_ b: Board) {
        least = b.rules.clearance
        let bits = b.copperBits
        let groups = Dictionary(b.classes.map { ($0.name, $0) }) { a, _ in a }
        for n in b.nets { distances[n.id] = max(least, (groups[n.group] ?? b.classes[0]).clearance) }
        // Pin to net
        struct Key: Hashable { let part: Int; let pad: String }
        var nets: [Key: Int] = [:], known: [Int: Int] = [:]
        for (i, p) in b.parts.enumerated() { known[p.id] = i }
        partIndex = known
        let prints = Dictionary(b.footprints.map { ($0.id, $0) }) { a, _ in a }
        footprints = prints
        let numbers = prints.mapValues { Set($0.pads.filter { $0.kind != .bare }.map { Texts.key($0.number) }) }
        for n in b.nets {
            for pin in n.pins {
                guard let i = known[pin.part] else { clashes.append(Clash(part: pin.part, pin: pin.pin, pad: "", isMissing: true)); continue }
                let p = b.parts[i]
                guard !p.isOff, let f = p.footprint, let have = numbers[f] else { continue }
                let k = Key(part: p.id, pad: Texts.key(p.pad(for: pin.pin)))
                if !have.contains(k.pad) { clashes.append(Clash(part: p.id, pin: pin.pin, pad: k.pad, isMissing: true)) }
                else if let o = nets[k], o != n.id { clashes.append(Clash(part: p.id, pin: pin.pin, pad: k.pad, isMissing: false)) } else { nets[k] = n.id }
            }
        }
        var free: [Key: Int] = [:]
        for (i, p) in b.parts.enumerated() {
            guard !p.isOff, let f = p.footprint.flatMap({ prints[$0] }) else { continue }
            for (j, d) in f.pads.enumerated() {
                let at = p.place(d.at), ref = Ref.pad(part: p.id, index: j)
                if d.kind == .bare {
                    pads.append(PadInfo(part: i, pad: j, at: at, item: nil))
                    drills.append(Drill(ref: ref, blob: Blob([at], d.hole / 2), isPlated: false))
                    continue
                }
                let k = Key(part: p.id, pad: Texts.key(d.number))
                let net = nets[k] ?? { if let n = free[k] { return n }; free[k] = -1 - free.count; return free[k]! }()
                let side = p.isBack ? Layer.bottom.bit : Layer.top.bit
                pads.append(PadInfo(part: i, pad: j, at: at, item: items.count))
                items.append(Item(ref: ref, net: net, layers: d.kind == .smd ? side & bits : bits, blob: d.shape(p.angle, mirrored: p.isBack).moved(at)))
                if d.kind == .through { drills.append(Drill(ref: ref, blob: Blob([at], d.hole / 2), isPlated: true)) }
            }
        }
        for v in b.vias {
            items.append(Item(ref: .via(v.id), net: v.net, layers: bits, blob: Blob([v.at], v.size / 2)))
            drills.append(Drill(ref: .via(v.id), blob: Blob([v.at], v.hole / 2), isPlated: true))
        }
        for t in b.tracks { items.append(Item(ref: .track(t.id), net: t.net, layers: t.layer.bit & bits, blob: t.blob)) }
        for h in b.holes { drills.append(Drill(ref: .hole(h.id), blob: h.blob, isPlated: false)) }
        boxes = items.map(\.blob.box)
        grid = Grid(boxes)
        drillGrid = Grid(drills.map(\.blob.box))
    }
    /// The larger distance counts.
    public func distance(_ a: Int, _ b: Int) -> Int { max(distances[a] ?? least, distances[b] ?? least) }
    /// The largest distance of all nets, for looking round.
    public var farthest: Int { max(least, distances.values.max() ?? 0) }
}
