import CoreGraphics
import Foundation

public struct Look: @unchecked Sendable {
    public let ground, plate, grid, ink, faint, edge, hole, print, printBack, wired, open, mark, bad: CGColor
    let copper: [CGColor]
    public let isDark: Bool
    public static func colour(_ hex: UInt32, _ a: Double = 1) -> CGColor { CGColor(srgbRed: Double(hex >> 16 & 255) / 255, green: Double(hex >> 8 & 255) / 255, blue: Double(hex & 255) / 255, alpha: a) }
    private static func c(_ h: UInt32) -> CGColor { colour(h) }
    public static let light = Look(ground: c(0xE6EBE7), plate: c(0xFBFCFA), grid: c(0xDCE3DD), ink: c(0x17211C), faint: c(0x5D6B63), edge: c(0x2E3B34), hole: c(0x56645C), print: c(0x4B5A52), printBack: c(0x8A7F9C), wired: c(0xA97F14), open: c(0x7A6A00), mark: c(0x0A5FD0), bad: c(0xC2181A), copper: [c(0xD0453C), c(0x8A56C8), c(0x2D9A63), c(0x3672D2)], isDark: false)
    public static let dark = Look(ground: c(0x0C1210), plate: c(0x15201B), grid: c(0x1D2A24), ink: c(0xF1F6F2), faint: c(0x9FB0A6), edge: c(0xD9E4DC), hole: c(0x0C1210), print: c(0xCFD8D2), printBack: c(0x9B91AD), wired: c(0xD9AE45), open: c(0xF3E27A), mark: c(0x7FD0FF), bad: c(0xFF8478), copper: [c(0xE2584E), c(0xB183EC), c(0x47B87D), c(0x4F8FEF)], isDark: true)
    public static let paper = Look(ground: c(0xFFFFFF), plate: c(0xFFFFFF), grid: c(0xDDDDDD), ink: c(0), faint: c(0x444444), edge: c(0), hole: c(0xFFFFFF), print: c(0), printBack: c(0), wired: c(0), open: c(0x777777), mark: c(0), bad: c(0), copper: [c(0), c(0), c(0), c(0)], isDark: false)
    public func copper(_ l: Layer) -> CGColor { copper[l.rawValue] }
}

/// Where the board is on a page or in a window. y goes up.
public struct Stage: Sendable, Equatable {
    /// Points for a nanometre.
    public var k: Double
    public var origin: CGPoint
    public var size: CGSize
    public init(k: Double, origin: CGPoint, size: CGSize) { self.k = k; self.origin = origin; self.size = size }
    @inline(__always) public func at(_ p: Pt) -> CGPoint { CGPoint(x: origin.x + Double(p.x) * k, y: origin.y + Double(p.y) * k) }
    public func rect(_ b: Box) -> CGRect { let p = at(Pt(b.x0, b.y0)); return CGRect(x: p.x, y: p.y, width: Double(b.width) * k, height: Double(b.height) * k) }
    public func back(_ p: CGPoint) -> Pt {
        func v(_ x: Double) -> Int { Int(max(-2e9, min(2e9, (x / k).rounded()))) }
        return Pt(v(p.x - origin.x), v(p.y - origin.y))
    }
    public var box: Box { Box(back(.zero), back(CGPoint(x: size.width, y: size.height))) }
}

/// Collects copper of one colour and draws it in few steps.
struct Pen {
    private var discs = CGMutablePath(), lines: [Int: [CGMutablePath]] = [:], fills: [Int: CGMutablePath] = [:], polys: [Int: CGMutablePath] = [:], rims: [Int: [CGMutablePath]] = [:], points = 0, counts: [Int: Int] = [:]
    let s: Stage
    init(_ s: Stage) { self.s = s }
    mutating func add(_ b: Blob) {
        switch b.core.count {
        case 1: let p = s.at(b.core[0]), r = Double(b.r) * s.k; discs.addEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: 2 * r, height: 2 * r))
        case 2: line(b.core[0], b.core[1], b.r)
        default:
            // Pads may lie on each other, so these are not cut out of each other like the holes of an area
            let p = polys[b.r] ?? CGMutablePath()
            p.addLines(between: b.core.map(s.at)); p.closeSubpath()
            polys[b.r] = p
        }
    }
    mutating func line(_ a: Pt, _ b: Pt, _ r: Int) {
        if a == b { return add(Blob([a], r)) }
        // Many lines in one path get slow
        let n = counts[r, default: 0]
        if n % 300 == 0 { lines[r, default: []].append(CGMutablePath()) }
        counts[r] = n + 1
        let p = lines[r]!.last!
        p.move(to: s.at(a)); p.addLine(to: s.at(b))
    }
    /// `coarse`: on the screen, places nearer together than this many points are left out.
    mutating func fill(_ loops: [[Pt]], _ r: Int, coarse: Double = 0) {
        let p = fills[r] ?? CGMutablePath()
        for l in loops where l.count > 2 {
            var v = l.map(s.at)
            if coarse > 0 {
                var last = v[0], n = 1
                for i in 1..<v.count where abs(v[i].x - last.x) + abs(v[i].y - last.y) >= coarse { last = v[i]; v[n] = last; n += 1 }
                if n > 2 { v.removeLast(v.count - n) }
            }
            p.addLines(between: v); p.closeSubpath()
            // One long path takes far more time than many short ones
            if r > 0 {
                if rims[r] == nil || points > 1500 { rims[r, default: []].append(CGMutablePath()); points = 0 }
                rims[r]!.last!.addLines(between: v); rims[r]!.last!.closeSubpath(); points += v.count
            }
        }
        fills[r] = p
    }
    func draw(_ c: CGContext, _ colour: CGColor, least: Double = 0.6) {
        c.setFillColor(colour); c.setStrokeColor(colour); c.setLineCap(.round); c.setLineJoin(.round)
        for (_, p) in fills { c.addPath(p); c.fillPath(using: .evenOdd) }
        for (r, all) in rims { c.setLineWidth(2 * Double(r) * s.k); for p in all { c.addPath(p); c.strokePath() } }
        for (r, p) in polys { c.addPath(p); if r > 0 { c.setLineWidth(2 * Double(r) * s.k); c.drawPath(using: .fillStroke) } else { c.fillPath() } }
        for (r, all) in lines { c.setLineWidth(max(least, 2 * Double(r) * s.k)); for p in all { c.addPath(p); c.strokePath() } }
        c.addPath(discs); c.fillPath()
    }
}

/// Draws a board into a context whose y goes up.
public struct Painter: Sendable {
    public struct Options: Sendable, Equatable {
        public var layers: UInt8 = 15
        public var active = Layer.top
        public var print = true, areas = true, lines = true, names = true, grid = 0
        /// These are being moved, and are drawn elsewhere.
        public var without: Set<Ref> = []
        public init() {}
    }
    public let look: Look, s: Stage
    public var o: Options
    public init(_ look: Look, _ s: Stage, _ o: Options) { self.look = look; self.s = s; self.o = o }

    func path(_ p: [Pt], _ c: CGContext) { guard p.count > 1 else { return }; c.addLines(between: p.map(s.at)); c.closePath() }

    public func draw(_ x: Scene, _ fill: Fill, _ joins: Joins?, in c: CGContext) {
        let b = x.board, view = s.box, items = x.copper.grid.near(view)
        c.setFillColor(look.ground); c.fill(CGRect(origin: .zero, size: s.size))
        if b.outline.count > 2 { path(b.outline, c); for k in b.cutouts { path(k.points, c) }; c.setFillColor(look.plate); c.fillPath(using: .evenOdd) }
        if o.grid > 0 { grid(c, o.grid) }
        // The layer in hand comes last, so it lies on top
        for l in b.copper.filter({ $0 != o.active }).reversed() + [o.active] where b.copper.contains(l) && o.layers & l.bit != 0 {
            let on = l == o.active
            c.saveGState(); c.setAlpha(on ? 0.9 : 0.5); c.beginTransparencyLayer(auxiliaryInfo: nil)
            if o.areas {
                var pen = Pen(s)
                for z in fill.zones where z.layer == l && !o.without.contains(.zone(z.zone)) { for a in z.pieces where a.box.touches(view) { pen.fill([a.outer] + a.holes, a.r, coarse: 0.3) } }
                c.saveGState(); c.setAlpha(0.5); c.beginTransparencyLayer(auxiliaryInfo: nil); pen.draw(c, look.copper(l)); c.endTransparencyLayer(); c.restoreGState()
            }
            var pen = Pen(s)
            for i in items { let t = x.copper.items[i]; if t.layers == l.bit, !isAway(t.ref) { pen.add(t.blob) } }
            pen.draw(c, look.copper(l))
            c.endTransparencyLayer(); c.restoreGState()
        }
        if o.layers & b.copperBits != 0 {
            var pen = Pen(s)
            for i in items { let t = x.copper.items[i]; if !t.isTrack, t.layers.nonzeroBitCount > 1 || b.layers == 1 && t.isPad, !isAway(t.ref) { pen.add(t.blob) } }
            pen.draw(c, look.wired)
        }
        var holes = Pen(s)
        for i in x.copper.drillGrid.near(view) { let d = x.copper.drills[i]; if !isAway(d.ref) { holes.add(d.blob) } }
        holes.draw(c, look.hole)
        if o.print {
            for (l, colour) in [(x.ink.bottom, look.printBack), (x.ink.top, look.print)] {
                var pen = Pen(s)
                for i in l where !isAway(i.ref) && Box(i.stroke.a, i.stroke.b).touches(view) { pen.line(i.stroke.a, i.stroke.b, i.stroke.width / 2) }
                pen.draw(c, colour, least: 0.5)
            }
        }
        for i in x.roomGrid.near(view) where !o.without.contains(.part(b.parts[i].id)) { part(x, i, .zero, c) }
        // Outlines the user has drawn
        c.setLineWidth(1)
        for z in b.zones where o.areas && z.layer.bit & o.layers != 0 && !o.without.contains(.zone(z.id)) { path(z.points, c); c.setStrokeColor(look.copper(z.layer)); c.setLineDash(phase: 0, lengths: [5, 3]); c.strokePath() }
        for k in b.keepouts where !o.without.contains(.keepout(k.id)) { hatch(k.points, c) }
        c.setLineDash(phase: 0, lengths: [])
        if b.outline.count > 1 { c.setLineJoin(.round); path(b.outline, c); for k in b.cutouts { path(k.points, c) }; c.setStrokeColor(look.edge); c.setLineWidth(1.6); c.strokePath() }
        if o.names { numbers(x, items, c) }
        if o.lines, let joins { for l in joins.open where !isAway(x.copper.items[l.from].ref) && !isAway(x.copper.items[l.to].ref) { c.move(to: s.at(l.a)); c.addLine(to: s.at(l.b)) }; c.setStrokeColor(look.open); c.setLineWidth(1); c.strokePath() }
    }
    private func isAway(_ r: Ref) -> Bool { if o.without.isEmpty { return false }; if case .pad(let p, _) = r { return o.without.contains(.part(p)) }; return o.without.contains(r) }

    /// The body, thin; or a box when the part has no footprint yet.
    func part(_ x: Scene, _ i: Int, _ d: Pt, _ c: CGContext) {
        let p = x.board.parts[i], f = p.footprint.flatMap { x.copper.footprints[$0] }
        if p.isOff { return }
        c.setLineWidth(0.8); c.setStrokeColor(look.faint)
        if f == nil { c.setLineDash(phase: 0, lengths: [3, 3]); c.setStrokeColor(look.bad) }
        path((f?.body ?? Scene.empty).corners.map { p.place($0) + d }, c); c.strokePath()
        c.setLineDash(phase: 0, lengths: [])
        if f == nil || !o.print || !p.showsName {
            let r = s.rect(x.rooms[i]).offsetBy(dx: Double(d.x) * s.k, dy: Double(d.y) * s.k)
            if r.width > 16 { Letters.draw(p.name, in: c, box: r, largest: 12, smallest: 6, bold: true, colour: f == nil ? look.bad : look.faint) }
        }
    }
    private func hatch(_ p: [Pt], _ c: CGContext) {
        guard p.count > 2, let b = Box(p) else { return }
        let r = s.rect(b).intersection(CGRect(origin: .zero, size: s.size))
        c.saveGState(); path(p, c); c.clip(); c.setStrokeColor(look.bad.copy(alpha: 0.45)!); c.setLineWidth(1)
        if !r.isNull { var t = r.minX - r.height; while t < r.maxX { c.move(to: CGPoint(x: t, y: r.minY)); c.addLine(to: CGPoint(x: t + r.height, y: r.maxY)); t += 8 } }
        c.strokePath(); c.restoreGState()
        path(p, c); c.setStrokeColor(look.bad); c.setLineDash(phase: 0, lengths: [5, 3]); c.strokePath()
    }
    private func grid(_ c: CGContext, _ step: Int) {
        var g = step
        while Double(g) * s.k < 9 { g *= g == step ? 2 : 5 }
        let v = s.box, x0 = (v.x0 / g - 1) * g, y0 = (v.y0 / g - 1) * g
        for x in stride(from: x0, through: v.x1, by: g) { let p = s.at(Pt(x, 0)).x; c.move(to: CGPoint(x: p, y: 0)); c.addLine(to: CGPoint(x: p, y: s.size.height)) }
        for y in stride(from: y0, through: v.y1, by: g) { let p = s.at(Pt(0, y)).y; c.move(to: CGPoint(x: 0, y: p)); c.addLine(to: CGPoint(x: s.size.width, y: p)) }
        c.setStrokeColor(look.grid); c.setLineWidth(0.7); c.strokePath()
    }
    private func numbers(_ x: Scene, _ items: [Int], _ c: CGContext) {
        let nets = Dictionary(x.board.nets.map { ($0.id, $0.name) }) { a, _ in a }, white = Look.colour(0xFFFFFF)
        var most = 600
        for i in items {
            let t = x.copper.items[i]
            guard case .pad(let id, let k) = t.ref, t.layers & o.layers != 0, !isAway(t.ref), let n = x.copper.partIndex[id], let f = x.copper.footprints[x.board.parts[n].footprint ?? ""] else { continue }
            let r = s.rect(t.blob.box)
            guard r.width > 11, r.height > 9, most > 0 else { continue }
            most -= 1
            let net = nets[t.net] ?? "", two = r.height > 24 && !net.isEmpty, q = r.insetBy(dx: 1.5, dy: 1)
            Letters.draw(f.pads[k].number, in: c, box: two ? CGRect(x: q.minX, y: q.midY, width: q.width, height: q.height / 2) : q, largest: 13, smallest: 5, bold: true, colour: white)
            if two { Letters.draw(net, in: c, box: CGRect(x: q.minX, y: q.minY, width: q.width, height: q.height / 2), largest: 11, smallest: 5, colour: white) }
        }
    }

    // MARK: Marks and what is being moved

    public func shape(_ r: Ref, _ x: Scene, moved d: Pt = .zero) -> [[Pt]] {
        let b = x.board
        func at(_ p: [Pt]) -> [Pt] { p.map { $0 + d } }
        switch r {
        case .part(let i):
            guard let n = x.copper.partIndex[i] else { return [] }
            let p = b.parts[n]
            return [at((p.footprint.flatMap { x.copper.footprints[$0]?.room } ?? Scene.empty).grown(200_000).corners.map { p.place($0) })]
        case .pad, .track, .via: return x.item(r).map { [at($0.blob.around(60_000))] } ?? x.copper.drills.first { $0.ref == r }.map { [at($0.blob.around(60_000))] } ?? []
        case .hole(let i): return b.holes.first { $0.id == i }.map { [at($0.blob.around(60_000))] } ?? []
        case .zone(let i): return b.zones.first { $0.id == i }.map { [at($0.points)] } ?? []
        case .keepout(let i): return b.keepouts.first { $0.id == i }.map { [at($0.points)] } ?? []
        case .cutout(let i): return b.cutouts.first { $0.id == i }.map { [at($0.points)] } ?? []
        case .outline: return [at(b.outline)]
        case .note, .line: return x.box(r).map { [at($0.grown(150_000).corners)] } ?? []
        case .net, .footprint: return []
        }
    }
    public func mark(_ r: Ref, _ x: Scene, _ colour: CGColor, moved d: Pt = .zero, dashed: Bool = false, in c: CGContext) {
        for p in shape(r, x, moved: d) where p.count > 1 { path(p, c) }
        c.setStrokeColor(colour); c.setLineWidth(2); c.setLineJoin(.round); c.setLineDash(phase: 0, lengths: dashed ? [5, 3] : []); c.strokePath(); c.setLineDash(phase: 0, lengths: [])
    }
    /// All copper of a net in one colour.
    public func light(_ net: Int, _ x: Scene, _ colour: CGColor, in c: CGContext) {
        var pen = Pen(s)
        for i in x.copper.grid.near(s.box) { let t = x.copper.items[i]; if t.net == net, t.layers & o.layers != 0 { pen.add(t.blob) } }
        c.saveGState(); c.setAlpha(0.65); c.beginTransparencyLayer(auxiliaryInfo: nil); pen.draw(c, colour); c.endTransparencyLayer(); c.restoreGState()
    }
    /// Things in the hand, away from their old place.
    public func carried(_ refs: Set<Ref>, _ x: Scene, by d: Pt, _ joins: Joins?, in c: CGContext) {
        func isIn(_ r: Ref) -> Bool { if case .pad(let p, _) = r { refs.contains(.part(p)) } else { refs.contains(r) } }
        var pens: [Int: Pen] = [:], print = Pen(s), holes = Pen(s)
        for t in x.copper.items where isIn(t.ref) { let k = t.layers.nonzeroBitCount > 1 ? 9 : Int(t.layers); pens[k, default: Pen(s)].add(t.blob.moved(d)) }
        for (k, p) in pens.sorted(by: { $0.key > $1.key }) { p.draw(c, k == 9 ? look.wired : (Layer.allCases.first { Int($0.bit) == k }).map(look.copper) ?? look.faint) }
        for h in x.copper.drills where isIn(h.ref) { holes.add(h.blob.moved(d)) }
        holes.draw(c, look.hole)
        for l in x.ink.top + x.ink.bottom where refs.contains(l.ref) { print.line(l.stroke.a + d, l.stroke.b + d, l.stroke.width / 2) }
        print.draw(c, look.print, least: 0.5)
        for r in refs { if case .part(let i) = r, let n = x.copper.partIndex[i] { part(x, n, d, c) } }
        if let joins {
            for l in joins.open { let f = isIn(x.copper.items[l.from].ref), t = isIn(x.copper.items[l.to].ref); if f || t { c.move(to: s.at(l.a + (f ? d : .zero))); c.addLine(to: s.at(l.b + (t ? d : .zero))) } }
            c.setStrokeColor(look.open); c.setLineWidth(1.2); c.strokePath()
        }
    }
    /// New copper that is being drawn.
    public func piece(_ b: Blob, _ colour: CGColor, in c: CGContext) { var p = Pen(s); p.add(b); p.draw(c, colour) }

    // MARK: Files that were read back

    public func draw(_ g: GerberImage, _ colour: CGColor, in c: CGContext) {
        c.saveGState(); c.setAlpha(0.8); c.beginTransparencyLayer(auxiliaryInfo: nil)
        c.setFillColor(colour); c.setStrokeColor(colour); c.setLineCap(.round); c.setLineJoin(.round)
        func circle(_ p: Pt, _ r: Double) { let q = s.at(p), r = r * s.k; c.fillEllipse(in: CGRect(x: q.x - r, y: q.y - r, width: 2 * r, height: 2 * r)) }
        for o in g.ops {
            c.setBlendMode(o.isDark ? .normal : .clear)
            for h in o.shapes {
                switch h {
                case .disc(let p, let r): circle(p, r)
                case .line(let a, let b, let r): if a == b { circle(a, r) } else { c.setLineWidth(max(0.4, 2 * r * s.k)); c.move(to: s.at(a)); c.addLine(to: s.at(b)); c.strokePath() }
                case .poly(let p): path(p, c); c.fillPath()
                }
            }
        }
        c.endTransparencyLayer(); c.restoreGState()
    }
    public func draw(_ d: DrillImage, _ colour: CGColor, in c: CGContext) { var p = Pen(s); for h in d.holes { p.line(h.a, h.b, h.size / 2) }; p.draw(c, colour) }

    // MARK: A footprint by itself

    public func draw(_ f: Footprint, in c: CGContext, numbers: Bool = true) {
        var flat = Pen(s), wired = Pen(s), holes = Pen(s), print = Pen(s)
        for p in f.pads { if p.kind == .smd { flat.add(p.shape(0, mirrored: false).moved(p.at)) } else if p.kind == .through { wired.add(p.shape(0, mirrored: false).moved(p.at)) }; if p.hole > 0 { holes.add(Blob([p.at], p.hole / 2)) } }
        flat.draw(c, look.copper(.top)); wired.draw(c, look.wired); holes.draw(c, look.isDark ? look.ground : look.edge)
        for l in f.lines { print.line(l.a, l.b, l.width / 2) }
        print.draw(c, look.print, least: 0.6)
        path(f.body.corners, c); c.setStrokeColor(look.faint); c.setLineWidth(0.8); c.setLineDash(phase: 0, lengths: [3, 2]); c.strokePath(); c.setLineDash(phase: 0, lengths: [])
        guard numbers else { return }
        for p in f.pads where p.kind != .bare { let r = s.rect(Box(p.at, p.at).grown(1)).insetBy(dx: -Double(p.width) * s.k / 2 + 1.5, dy: -Double(p.height) * s.k / 2 + 1); if r.width > 9, r.height > 8 { Letters.draw(p.number, in: c, box: r, largest: 15, smallest: 5, bold: true, colour: Look.colour(0xFFFFFF)) } }
    }
}
