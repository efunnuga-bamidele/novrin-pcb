import AppKit
import NovrinUI
import PCBCore
import SwiftUI

struct CanvasView: NSViewRepresentable {
    let model: BoardModel
    let holder: CanvasHolder
    func makeNSView(context: Context) -> Canvas { let c = Canvas(model); holder.canvas = c; return c }
    func updateNSView(_ view: Canvas, context: Context) { holder.canvas = view }
}
/// Lets buttons, menus and the library reach the canvas.
@MainActor final class CanvasHolder {
    weak var canvas: Canvas?
    func focus() { if let canvas { canvas.window?.makeFirstResponder(canvas) } }
}

/// The board, seen from the top, with the tools to draw it. y goes up, as on the board.
final class Canvas: NSView, NSMenuItemValidation {
    let model: BoardModel
    private(set) var k = 2e-5
    private(set) var origin = CGPoint(x: 100, y: 100)
    private var isFitted = true

    /// Corners already clicked with the tool in hand; for a track only where it goes on.
    private(set) var points: [Pt] = []
    /// Where the pointer is on the board, and the place it catches.
    private(set) var pointer: Pt?
    private(set) var spot: Pt?
    /// The net of the track that is being drawn, and what was drawn of it.
    private(set) var net = 0
    private var mine: Set<Ref> = []
    private var slantFirst = true
    /// The track would end on copper of its net.
    private var isGoal = false
    /// Why the next piece is not possible.
    private(set) var blocked: String?
    private var turned = 0
    private var isFree = false

    private enum Grab { case move(Set<Ref>), frame, corner(Ref, Int), name(Int) }
    private var pressed: (grab: Grab, at: Pt, view: CGPoint, wasPicked: Bool, ref: Ref?)?
    private var hasMoved = false
    private var shift: Pt?
    private(set) var frameRect: CGRect?

    init(_ model: BoardModel) {
        self.model = model
        super.init(frame: .zero)
        clipsToBounds = true
        watch()
    }
    required init?(coder: NSCoder) { fatalError("made in code only") }
    override var isFlipped: Bool { false }
    override var acceptsFirstResponder: Bool { true }

    private func watch() {
        let tool = model.tool, was = model.revision, layer = model.layer
        withObservationTracking {
            _ = (model.revision, model.picked, model.isLight, model.result?.revision, model.tool, model.layer, model.hidden)
            _ = (model.showsPrint, model.showsAreas, model.showsOpen, model.grid, model.lit, model.goTo, model.trackWidth, model.holeSize)
        } onChange: { [weak self] in
            Task { @MainActor in
                guard let self else { return }
                if self.model.tool != tool { self.reset() }
                // Undone, or another layer: the last corner may not be there any more
                if self.model.revision != was, !self.points.isEmpty, !self.isDrawing { self.reset() }
                if self.model.layer != layer, self.model.tool == .track, !self.points.isEmpty, !self.isDrawing { self.reset() }
                self.isDrawing = false
                if let b = self.model.goTo { self.model.goTo = nil; self.show(b) }
                if let p = self.pointer { self.seek(p) }
                self.needsDisplay = true
                self.watch()
            }
        }
    }
    /// The change that is on its way was made by the tool in hand.
    private var isDrawing = false
    private func reset() { points = []; net = 0; mine = []; pressed = nil; shift = nil; frameRect = nil; blocked = nil; isGoal = false; window?.invalidateCursorRects(for: self); needsDisplay = true }

    // MARK: Zoom

    static let zooms = 4e-7...2e-3
    var stage: Stage { Stage(k: k, origin: origin, size: bounds.size) }
    func toView(_ p: Pt) -> CGPoint { stage.at(p) }
    func toBoard(_ p: CGPoint) -> Pt { stage.back(p) }
    private var reach: Int { Int(6 / k) }
    var centre: Pt { toBoard(CGPoint(x: bounds.midX, y: bounds.midY)) }
    func zoom(to new: Double, around p: CGPoint? = nil) {
        let p = p ?? CGPoint(x: bounds.midX, y: bounds.midY), x = (p.x - origin.x) / k, y = (p.y - origin.y) / k
        k = min(Self.zooms.upperBound, max(Self.zooms.lowerBound, new))
        origin = CGPoint(x: p.x - x * k, y: p.y - y * k)
        isFitted = false
        settle()
    }
    func zoom(by f: Double) { zoom(to: k * f) }
    private var content: Box? {
        let s = model.scene, all = s.rooms + (s.board.box.map { [$0] } ?? []) + s.copper.boxes + s.board.holes.map(\.blob.box)
        return all.first.map { f in all.reduce(f) { $0.union($1) } }
    }
    private func frame(_ b: Box, most: Double) {
        guard bounds.width > 60, bounds.height > 60 else { return }
        k = min(most, max(Self.zooms.lowerBound, min((bounds.width - 60) / Double(max(1, b.width)), (bounds.height - 60) / Double(max(1, b.height)))))
        origin = CGPoint(x: bounds.midX - Double(b.middle.x) * k, y: bounds.midY - Double(b.middle.y) * k)
        needsDisplay = true
    }
    func fit() { isFitted = true; frame(content ?? Box(-10 * mm, -10 * mm, 90 * mm, 60 * mm), most: 6e-5) }
    private func show(_ b: Box) { isFitted = false; frame(b.grown(4 * mm), most: 6e-5) }
    /// Brings a thing into sight without changing the zoom.
    func look(at r: Ref) {
        guard let b = model.scene.box(r) else { return }
        if !bounds.insetBy(dx: 30, dy: 30).contains(stage.rect(b)) { origin = CGPoint(x: bounds.midX - Double(b.middle.x) * k, y: bounds.midY - Double(b.middle.y) * k); isFitted = false; settle() }
    }
    /// A part of the board stays in sight.
    private func settle() {
        if let b = content {
            let edge = 60.0
            origin.x = min(bounds.width - edge - Double(b.x0) * k, max(edge - Double(b.x1) * k, origin.x))
            origin.y = min(bounds.height - edge - Double(b.y0) * k, max(edge - Double(b.y1) * k, origin.y))
        }
        needsDisplay = true
    }
    override func setFrameSize(_ size: NSSize) { super.setFrameSize(size); if isFitted { fit() } else { needsDisplay = true } }

    // MARK: Drawing

    private var look: Look { model.isLight ? .light : .dark }
    private var options: Painter.Options {
        var o = Painter.Options()
        o.layers = model.seen.layers; o.active = model.layer; o.print = model.showsPrint; o.areas = model.showsAreas; o.lines = model.showsOpen; o.grid = model.grid
        if shift != nil, case .move(let r) = pressed?.grab { o.without = r }
        return o
    }
    /// The board as it was drawn last. Moving the pointer only draws on top of it.
    struct Key: Equatable, Sendable { let stage: Stage, revision: Int, result: Int?, options: Painter.Options, light: Bool, dots: Double }
    private var kept: (key: Key, image: CGImage, cost: Double)?
    /// A large board is drawn beside the window; until then the last picture is moved along.
    private var isPainting = false
    private static let queue = DispatchQueue(label: "org.novrin.pcb.draw", qos: .userInteractive)
    static let patience = 0.03
    private nonisolated static func paint(_ key: Key, _ scene: PCBCore.Scene, _ fill: Fill, _ joins: Joins?) -> CGImage? {
        let w = Int(key.stage.size.width * key.dots), h = Int(key.stage.size.height * key.dots)
        guard w > 0, h > 0, w < 20_000, h < 20_000, let c = CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) else { return nil }
        c.scaleBy(x: key.dots, y: key.dots)
        Painter(key.light ? .light : .dark, key.stage, key.options).draw(scene, fill, joins, in: c)
        return c.makeImage()
    }
    /// True when the picture belongs to the board and the view as they are now.
    var isCrisp: Bool { kept?.key == key(Double(window?.backingScaleFactor ?? 2)) }
    private func key(_ dots: Double) -> Key { Key(stage: stage, revision: model.revision, result: model.result?.revision, options: options, light: model.isLight, dots: dots) }
    private func ground(_ c: CGContext, _ dots: Double) {
        let key = key(dots)
        if kept?.key != key {
            if let kept, kept.cost > Self.patience, kept.key.light == key.light { later(key) } else {
                let t = CACurrentMediaTime()
                if let i = Self.paint(key, model.scene, model.fill, model.joins) { kept = (key, i, CACurrentMediaTime() - t) }
            }
        }
        guard let kept else { return }
        if kept.key.stage == stage { c.interpolationQuality = .none; c.draw(kept.image, in: bounds); return }
        let old = kept.key.stage, f = k / old.k
        c.setFillColor(look.ground); c.fill(bounds)
        c.interpolationQuality = .low
        c.draw(kept.image, in: CGRect(x: origin.x - old.origin.x * f, y: origin.y - old.origin.y * f, width: old.size.width * f, height: old.size.height * f))
    }
    private func later(_ key: Key) {
        guard !isPainting else { return }
        isPainting = true
        let scene = model.scene, fill = model.fill, joins = model.joins
        Self.queue.async { [weak self] in
            let t = CACurrentMediaTime(), i = Self.paint(key, scene, fill, joins), cost = CACurrentMediaTime() - t
            Task { @MainActor in
                guard let self else { return }
                self.isPainting = false
                if let i { self.kept = (key, i, cost) }
                // Draws again, and asks for the next picture when something has changed meanwhile
                self.needsDisplay = true
            }
        }
    }
    override func draw(_ dirty: NSRect) {
        guard let c = NSGraphicsContext.current?.cgContext else { return }
        let q = Painter(look, stage, options), x = model.scene
        ground(c, Double(window?.backingScaleFactor ?? 2))
        if let n = net > 0 ? net : model.lit { q.light(n, x, look.mark, in: c) }
        if let d = shift, case .move(let r) = pressed?.grab { q.carried(r, x, by: d, model.joins, in: c); for t in r { q.mark(t, x, look.mark, moved: d, in: c) } } else {
            if model.isChecked { for f in model.findings.prefix(400) where f.isFault && f.kind != .open { if let p = f.at { ring(p, c) } } }
            for r in model.picked { q.mark(r, x, look.mark, in: c) }
            if model.tool == .select, let r = model.one { for (_, p) in grips(r) { let v = toView(p), b = CGRect(x: v.x - 4, y: v.y - 4, width: 8, height: 8); c.setFillColor(look.plate); c.fill(b); c.setStrokeColor(look.mark); c.setLineWidth(1.5); c.stroke(b) } }
        }
        if let g = pressed?.grab, let d = shift {
            if case .corner(let r, let i) = g, var p = corners(r) { let n = p.count; p[i] = d; line(p, c, closed: isLoop(r) && n > 2) }
            if case .name = g { cross(d, c) }
        }
        tool(c, q)
        if let r = frameRect { c.setFillColor(look.mark.copy(alpha: 0.12)!); c.fill(r); c.setStrokeColor(look.mark); c.setLineWidth(1); c.stroke(r) }
        ruler(c)
    }
    private func ring(_ p: Pt, _ c: CGContext) { let v = toView(p); c.setStrokeColor(look.bad); c.setLineWidth(2); c.strokeEllipse(in: CGRect(x: v.x - 9, y: v.y - 9, width: 18, height: 18)) }
    private func line(_ p: [Pt], _ c: CGContext, closed: Bool = false, _ colour: CGColor? = nil) {
        guard p.count > 1 else { return }
        c.addLines(between: p.map(toView)); if closed { c.closePath() }
        c.setStrokeColor(colour ?? look.mark); c.setLineWidth(1.8); c.setLineJoin(.round); c.strokePath()
    }
    private func cross(_ p: Pt, _ c: CGContext, _ colour: CGColor? = nil) {
        let v = toView(p)
        c.move(to: CGPoint(x: v.x - 7, y: v.y)); c.addLine(to: CGPoint(x: v.x + 7, y: v.y)); c.move(to: CGPoint(x: v.x, y: v.y - 7)); c.addLine(to: CGPoint(x: v.x, y: v.y + 7))
        c.setStrokeColor(colour ?? look.mark); c.setLineWidth(1.5); c.strokePath()
    }
    private func label(_ s: String, _ p: Pt, _ c: CGContext, _ colour: CGColor) {
        guard !s.isEmpty else { return }
        let v = toView(p), w = Letters.width(s, 12, bold: true) + 12
        let r = CGRect(x: min(max(4, v.x + 14), bounds.width - w - 4), y: min(max(4, v.y + 12), bounds.height - 24), width: w, height: 20)
        c.setFillColor(look.plate.copy(alpha: 0.92)!); c.addPath(CGPath(roundedRect: r, cornerWidth: 5, cornerHeight: 5, transform: nil)); c.fillPath()
        Letters.draw(s, in: c, at: CGPoint(x: r.minX + 6, y: r.minY + 6), size: 12, bold: true, colour: colour)
    }
    private func size(_ a: Pt, _ b: Pt) -> String { "\(Lengths.text(abs(b.x - a.x))) × \(Lengths.text(abs(b.y - a.y))) mm" }
    private func tool(_ c: CGContext, _ q: Painter) {
        guard let p = spot, model.tool != .select else { return }
        switch model.tool {
        case .track:
            guard let a = points.last else { cross(p, c); return }
            let colour = blocked == nil ? look.copper(model.layer) : look.bad
            for (u, v) in pairs(Bend.way(a, p, slantFirst: slantFirst)) { q.piece(Blob([u, v], model.width(for: net) / 2), colour, in: c) }
            if isGoal { ring(p, c, look.mark) }
            label(blocked ?? model.board.net(net)?.name ?? "", p, c, blocked == nil ? look.ink : look.bad)
        case .via:
            let v = model.via(at: p, net: net)
            q.piece(Blob([p], v.size / 2), blocked == nil ? look.wired : look.bad, in: c); q.piece(Blob([p], v.hole / 2), look.hole, in: c)
            label(blocked ?? model.board.net(net)?.name ?? "", p, c, blocked == nil ? look.ink : look.bad)
        case .hole, .slot:
            let r = Blob([points.last ?? p, p], model.holeSize / 2)
            q.piece(r.core[0] == r.core[1] ? Blob([p], r.r) : r, look.edge, in: c)
        case .line: if let a = points.last { line([a, p], c) }; cross(p, c)
        case .text: cross(p, c)
        case .part(let id):
            guard let f = model.board.footprint(id) ?? Library.byID[id] else { return }
            var n = Part(id: 1, name: "", at: p); n.angle = turned; n.isBack = model.isBack
            for d in f.pads where d.kind != .bare { q.piece(d.shape(n.angle, mirrored: n.isBack).moved(n.place(d.at)), d.kind == .smd ? look.copper(n.isBack ? .bottom : .top) : look.wired, in: c) }
            for l in f.lines { line([n.place(l.a), n.place(l.b)], c, look.print) }
        case .area, .keepout, .outline, .cutout:
            line(points + [p], c, closed: points.count > 1)
            for d in points { cross(d, c) }
            cross(p, c)
            if let a = points.last { label(size(a, p), p, c, look.ink) }
        case .select: break
        }
    }
    private func ring(_ p: Pt, _ c: CGContext, _ colour: CGColor) { let v = toView(p); c.setStrokeColor(colour); c.setLineWidth(2); c.strokeEllipse(in: CGRect(x: v.x - 8, y: v.y - 8, width: 16, height: 16)) }
    private func ruler(_ c: CGContext) {
        guard bounds.width > 260 else { return }
        let l = [10_000, 50_000, 100_000, 500_000, mm, 2 * mm, 5 * mm, 10 * mm, 20 * mm, 50 * mm, 100 * mm, 200 * mm, 500 * mm].first { Double($0) * k >= 60 } ?? 1000 * mm, w = Double(l) * k, at = CGPoint(x: 14, y: 14)
        c.move(to: CGPoint(x: at.x, y: at.y + 5)); c.addLine(to: at); c.addLine(to: CGPoint(x: at.x + w, y: at.y)); c.addLine(to: CGPoint(x: at.x + w, y: at.y + 5))
        c.setStrokeColor(look.faint); c.setLineWidth(1.4); c.strokePath()
        let r = shift.map { d in if case .move = pressed?.grab { return "moved \(Lengths.text(d.x)), \(Lengths.text(d.y))" }; return "" } ?? (spot ?? pointer).map { "x \(Lengths.text($0.x))  y \(Lengths.text($0.y))" } ?? ""
        Letters.draw("\(Lengths.text(l)) mm   \(r)", in: c, at: CGPoint(x: at.x + 5, y: at.y + 9), size: 11.5, colour: look.faint)
    }
    private func pairs(_ p: [Pt]) -> [(Pt, Pt)] { Array(zip(p, p.dropFirst())) }

    // MARK: Corners that can be pulled

    private func isLoop(_ r: Ref) -> Bool { switch r { case .outline, .cutout, .zone, .keepout: true; default: false } }
    func corners(_ r: Ref) -> [Pt]? {
        let b = model.board
        switch r {
        case .outline: return b.outline
        case .cutout(let i): return b.cutouts.first { $0.id == i }?.points
        case .zone(let i): return b.zones.first { $0.id == i }?.points
        case .keepout(let i): return b.keepouts.first { $0.id == i }?.points
        case .track(let i): return b.tracks.first { $0.id == i }.map { [$0.a, $0.b] }
        case .line(let i): return b.lines.first { $0.id == i }.map { [$0.a, $0.b] }
        case .hole(let i): return b.holes.first { $0.id == i }.flatMap { $0.a == $0.b ? nil : [$0.a, $0.b] }
        default: return nil
        }
    }
    private func setCorners(_ r: Ref, _ p: [Pt], _ title: String) {
        if isLoop(r), Geo.selfCrossing(p) != nil { return model.say("The line would cross itself, so it stays as it was.") }
        model.perform(title) { b in
            switch r {
            case .outline: b.outline = p
            case .cutout(let i): if let n = b.cutouts.firstIndex(where: { $0.id == i }) { b.cutouts[n].points = p }
            case .zone(let i): if let n = b.zones.firstIndex(where: { $0.id == i }) { b.zones[n].points = p }
            case .keepout(let i): if let n = b.keepouts.firstIndex(where: { $0.id == i }) { b.keepouts[n].points = p }
            case .track(let i): if let n = b.tracks.firstIndex(where: { $0.id == i }) { b.tracks[n].a = p[0]; b.tracks[n].b = p[1] }
            case .line(let i): if let n = b.lines.firstIndex(where: { $0.id == i }) { b.lines[n].a = p[0]; b.lines[n].b = p[1] }
            case .hole(let i): if let n = b.holes.firstIndex(where: { $0.id == i }) { b.holes[n].a = p[0]; b.holes[n].b = p[1] }
            default: break
            }
        }
    }
    private func grips(_ r: Ref) -> [(Grab, Pt)] {
        if case .part(let i) = r, let p = model.part, model.showsPrint, p.footprint != nil, p.showsName || p.showsValue { return [(.name(i), p.at + p.nameAt)] }
        guard let p = corners(r), p.count <= 300 else { return [] }
        return p.enumerated().map { (.corner(r, $0), $1) }
    }

    // MARK: Tools

    /// The middle of a pad or via, or the nearest place on a track.
    private func middle(_ i: Int, _ p: Pt) -> Pt { let t = model.scene.copper.items[i]; return t.isTrack && t.blob.core.count == 2 ? onTrack(p, t.blob) : t.at }
    private func onTrack(_ p: Pt, _ b: Blob) -> Pt {
        for e in b.core where e.distance(p) < Double(max(b.r, reach)) { return e }
        // A place on the grid when it lies on the track, or else the nearest one
        let g = model.free(p), n = Bend.nearest(p, b.core[0], b.core[1])
        return Geo.distance(g, b.core[0], b.core[1]) < 1 && g.distance(p) < Double(b.r + reach) ? g : n
    }
    private func seek(_ p: Pt) {
        pointer = p
        guard model.tool != .select else { spot = nil; return }
        let s = model.scene, grid = isFree ? p : model.free(p)
        spot = grid; blocked = nil; isGoal = false
        switch model.tool {
        case .track:
            if points.isEmpty { if let i = s.copper(at: p, reach: reach, layer: model.layer), s.copper.items[i].net != 0 { spot = middle(i, p) }; break }
            if let i = s.copper(at: p, reach: reach / 2, layer: model.layer, others: false), s.copper.items[i].net == net, !mine.contains(s.copper.items[i].ref) { let m = middle(i, p); if m != points.last { spot = m; isGoal = true } }
            check()
        case .via:
            net = 0
            if let i = s.copper(at: p, reach: reach, layer: model.layer), s.copper.items[i].net > 0 { net = s.copper.items[i].net; if s.copper.items[i].isTrack { spot = middle(i, p) } }
            else if let z = s.board.zones.first(where: { $0.net > 0 && model.seen.layers & $0.layer.bit != 0 && Geo.holds($0.points, p) }) { net = z.net }
            let v = model.via(at: spot!, net: net)
            blocked = net == 0 ? "A via needs a track, a pad or an area under it." : model.obstacle(Blob([v.at], v.size / 2), net: net, layers: s.board.copperBits, hole: Blob([v.at], v.hole / 2))
        case .area, .keepout, .outline, .cutout:
            if let f = points.first, points.count > 2, toView(f).distance(toView(p)) < 10 { spot = f }
        default: break
        }
        needsDisplay = true
    }
    private func check() {
        blocked = nil
        guard let a = points.last, let p = spot, a != p else { return }
        let w = model.width(for: net) / 2
        for (u, v) in pairs(Bend.way(a, p, slantFirst: slantFirst)) where blocked == nil { blocked = model.obstacle(Blob([u, v], w), net: net, layers: model.layer.bit) }
    }
    private func click(_ p: Pt, stay: Bool, twice: Bool) {
        seek(p)
        guard let q = spot else { return }
        needsDisplay = true
        switch model.tool {
        case .track: track(q, p, twice: twice)
        case .via:
            if let blocked, !(isFree && net > 0) { return model.say(blocked) }
            _ = model.add(way: [], net: net, layer: model.layer, via: model.via(at: q, net: net))
            if !stay { model.tool = .select }
        case .hole: model.add(hole: q, q); if !stay { model.tool = .select }
        case .slot, .line:
            guard let a = points.last else { points = [q]; return }
            guard a != q else { return }
            isDrawing = true
            if model.tool == .slot { model.add(hole: a, q); points = [] } else { model.add(line: a, q); points = [q] }
            if model.tool == .slot, !stay { model.tool = .select } else if twice { points = [] }
        case .text: model.add(text: q)
        case .part(let id): if let f = model.board.footprint(id) ?? Library.byID[id] { model.place(f, at: q, angle: turned, stay: stay) }
        case .area, .keepout, .outline, .cutout:
            if points.count > 2, twice || q == points[0] { return close() }
            if points.last != q { points.append(q) }
        case .select: break
        }
    }
    private func close() {
        let t = model.tool, p = points
        points = []
        model.add(t, p)
        if model.tool == t { model.tool = .select }
    }
    private func track(_ q: Pt, _ p: Pt, twice: Bool) {
        let s = model.scene
        guard let a = points.last else {
            guard let i = s.copper(at: p, reach: reach, layer: model.layer) else { return model.say("Begin on a pad, a track or a via. The track takes its net from there.") }
            let t = s.copper.items[i]
            guard t.net > 0 else { return model.say(t.net == 0 ? "This track belongs to no net. Delete it and draw it again." : "\(Check.name(t.ref, model.board, s.copper).capitalizedFirst) belongs to no net. Select the part and choose a net for the pad first.") }
            if t.layers & model.layer.bit == 0, let l = model.board.copper.first(where: { t.layers & $0.bit != 0 }) { isDrawing = true; model.layer = l }
            net = t.net; mine = []; points = [q]; model.endStep(); model.say("")
            return
        }
        if a == q { if twice { finish() }; return }
        // Nothing is pushed aside, and nothing is drawn that breaks a rule, unless ⌥ says so
        if let blocked, !isFree { return model.say("\(blocked) Go round it, or change the layer with V. With ⌥ it is drawn anyway, and the check shows it.") }
        let end = isGoal || twice
        isDrawing = true
        let new = model.add(way: Bend.way(a, q, slantFirst: slantFirst), net: net, layer: model.layer)
        guard !new.isEmpty else { isDrawing = false; return }
        mine.formUnion(new)
        if end { finish() } else { points = [q] }
    }
    /// A via where the pointer is, and on with the track on the next layer.
    func change() {
        guard model.tool == .track, let a = points.last, let q = spot else { return }
        let all = model.board.copper
        guard all.count > 1, let i = all.firstIndex(of: model.layer) else { return model.say("This board has only one copper layer.") }
        let v = model.via(at: q, net: net), next = all.count == 2 ? all[1 - i] : all[(i + 1) % all.count]
        if let bad = blocked ?? model.obstacle(Blob([q], v.size / 2), net: net, layers: model.board.copperBits, hole: Blob([q], v.hole / 2)) { return model.say("There is no room for a via here. \(bad)") }
        isDrawing = true
        let new = model.add(way: Bend.way(a, q, slantFirst: slantFirst), net: net, layer: model.layer, via: v)
        guard !new.isEmpty else { isDrawing = false; return }
        mine.formUnion(new); points = [q]; model.layer = next
        seek(q)
    }
    private func finish() { points = []; net = 0; mine = []; blocked = nil; isGoal = false; if let p = pointer { seek(p) }; needsDisplay = true }

    // MARK: Mouse

    private func place(_ e: NSEvent) -> CGPoint { convert(e.locationInWindow, from: nil) }
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        trackingAreas.forEach(removeTrackingArea)
        addTrackingArea(NSTrackingArea(rect: .zero, options: [.mouseMoved, .mouseEnteredAndExited, .activeInKeyWindow, .inVisibleRect], owner: self))
    }
    override func resetCursorRects() { addCursorRect(bounds, cursor: model.tool == .select ? .arrow : .crosshair) }
    override func acceptsFirstMouse(for event: NSEvent?) -> Bool { true }
    override func mouseMoved(with e: NSEvent) { isFree = e.modifierFlags.contains(.option); seek(toBoard(place(e))); needsDisplay = true }
    override func mouseExited(with e: NSEvent) { pointer = nil; spot = nil; needsDisplay = true }
    override func mouseDown(with e: NSEvent) {
        window?.makeFirstResponder(self)
        isFree = e.modifierFlags.contains(.option)
        let v = place(e), p = toBoard(v), more = !e.modifierFlags.isDisjoint(with: [.shift, .command])
        hasMoved = false
        guard model.tool == .select else { return click(p, stay: e.modifierFlags.contains(.shift), twice: e.clickCount > 1) }
        if !more, let r = model.one, let g = grips(r).first(where: { toView($0.1).distance(v) <= 8 }) { pressed = (g.0, p, v, true, r); return }
        guard let r = model.scene.hits(p, reach: reach, layer: model.layer, model.seen).first else { pressed = (.frame, p, v, false, nil); return }
        if e.clickCount == 2, model.one == r, isLoop(r), var c = corners(r), let i = c.indices.min(by: { Geo.distance(p, c[$0], c[($0 + 1) % c.count]) < Geo.distance(p, c[$1], c[($1 + 1) % c.count]) }), Geo.distance(p, c[i], c[(i + 1) % c.count]) < Double(reach) {
            // A new corner to pull
            let n = model.free(p)
            if !c.contains(n) { c.insert(n, at: i + 1); setCorners(r, c, "Add a corner") }
            return
        }
        let was = model.picked.contains(r)
        // Pulling at the inside of an area, or at the edge of the board, would move it by mistake
        let isGround = { switch r { case .outline: true; case .zone, .keepout: !was; default: false } }()
        if more { model.toggle(r); if !model.picked.contains(r) { return } } else if !was, !isGround { model.pick([r]) }
        if isGround { pressed = (.frame, p, v, was, r); return }
        model.tab = .selected
        if e.clickCount == 2 { if case .note = r { model.wants = .text } else if case .part = r { model.wants = .name }; return }
        pressed = (.move(model.picked), p, v, was, r)
    }
    override func mouseDragged(with e: NSEvent) {
        isFree = e.modifierFlags.contains(.option)
        let v = place(e), p = toBoard(v)
        guard let g = pressed else { return seek(p) }
        // A click with a trembling hand is still a click
        guard hasMoved || v.distance(g.view) > 3 else { return }
        hasMoved = true
        let d = p - g.at
        switch g.grab {
        case .frame: frameRect = CGRect(x: min(v.x, g.view.x), y: min(v.y, g.view.y), width: abs(v.x - g.view.x), height: abs(v.y - g.view.y))
        case .move(let r):
            var t = isFree ? d : model.free(d)
            // One part goes onto the grid with its middle
            if r.count == 1, case .part(let i) = r.first!, let q = model.board.part(i) { if q.isLocked { model.say("\(q.name) is locked."); shift = nil; return }; if !isFree { t = model.free(q.at + d) - q.at } }
            shift = t
        case .corner, .name: shift = isFree ? p : model.free(p)
        }
        needsDisplay = true
    }
    override func mouseUp(with e: NSEvent) {
        guard let g = pressed else { return }
        let to = shift
        pressed = nil; shift = nil
        defer { needsDisplay = true }
        let more = !e.modifierFlags.isDisjoint(with: [.shift, .command])
        switch g.grab {
        case .frame:
            if let r = frameRect {
                frameRect = nil
                let found = model.scene.inside(Box(toBoard(r.origin), toBoard(CGPoint(x: r.maxX, y: r.maxY))), model.seen)
                model.pick(more ? model.picked.union(found) : found)
            } else if !more || g.ref == nil { model.pick(g.ref.map { [$0] } ?? []) }
            if !model.picked.isEmpty { model.tab = .selected }
        case .move: if hasMoved, let to { model.move(by: to) } else if !hasMoved, g.wasPicked, model.picked.count > 1, let r = g.ref, !more { model.pick([r]) }
        case .corner(let r, let i): if hasMoved, let to, var p = corners(r) { p[i] = to; setCorners(r, p, "Move a corner") }
        case .name(let i): if hasMoved, let to { model.change(part: i, "Move the name") { $0.nameAt = to - $0.at } }
        }
    }
    override func rightMouseDragged(with e: NSEvent) { pan(e.deltaX, -e.deltaY) }
    override func otherMouseDragged(with e: NSEvent) { pan(e.deltaX, -e.deltaY) }
    private func pan(_ x: Double, _ y: Double) { origin.x += x; origin.y += y; isFitted = false; settle() }
    override func scrollWheel(with e: NSEvent) {
        if e.modifierFlags.contains(.command) || !e.hasPreciseScrollingDeltas { return zoom(to: k * exp(e.scrollingDeltaY * (e.hasPreciseScrollingDeltas ? 1 : 12) * 0.006), around: place(e)) }
        pan(e.scrollingDeltaX, -e.scrollingDeltaY)
    }
    override func magnify(with e: NSEvent) { zoom(to: k * (1 + e.magnification), around: place(e)) }
    override func menu(for e: NSEvent) -> NSMenu? {
        window?.makeFirstResponder(self)
        guard model.tool == .select else { if points.isEmpty { model.tool = .select } else { finish() }; return nil }
        guard let r = model.scene.hits(toBoard(place(e)), reach: reach, layer: model.layer, model.seen).first else { return nil }
        if !model.picked.contains(r) { model.pick([r]) }
        model.tab = .selected
        let m = NSMenu()
        for c in [Command.turn, .turnBack, .flip, .lock, .unlock, .connectPart, .delete] where c.isPossible(model, typing: false) { m.addItem(c.item()) }
        return m.items.isEmpty ? nil : m
    }
    func validateMenuItem(_ item: NSMenuItem) -> Bool { true }

    // MARK: Keys

    override func keyDown(with e: NSEvent) {
        guard e.modifierFlags.isDisjoint(with: [.command, .control]) else { return super.keyDown(with: e) }
        let far = e.modifierFlags.contains(.shift)
        switch e.keyCode {
        case 123: return model.nudge(-1, 0, far: far)
        case 124: return model.nudge(1, 0, far: far)
        case 125: return model.nudge(0, -1, far: far)
        case 126: return model.nudge(0, 1, far: far)
        case 53:
            if pressed != nil { pressed = nil; shift = nil; frameRect = nil; needsDisplay = true } else if !points.isEmpty { finish() } else { model.escape() }
            return
        case 36, 76:
            if model.tool.isPolygon, points.count > 2 { close() } else if !points.isEmpty { finish() } else if model.part != nil { model.tab = .selected; model.wants = .name }
            return
        case 51, 117:
            if model.tool.isPolygon, !points.isEmpty { points.removeLast(); needsDisplay = true } else if model.tool == .select { model.delete() }
            return
        default: break
        }
        guard let s = e.characters, s.count == 1, let ch = s.lowercased().first else { return super.keyDown(with: e) }
        if let n = ch.wholeNumberValue, (1...model.board.layers).contains(n) { if points.isEmpty { model.layer = model.board.copper[n - 1] }; return }
        switch ch {
        case " ":
            if model.tool == .track { slantFirst.toggle(); check() } else if case .part = model.tool { turned = Lengths.angle(turned + 900) } else if model.tool == .select { model.turn(900) }
            needsDisplay = true
        case "r": if case .part = model.tool { turned = Lengths.angle(turned + (far ? -900 : 900)); needsDisplay = true } else if model.tool == .select { model.turn(far ? -900 : 900) }
        case "f": if model.tool == .select { model.flip() }
        case "v" where model.tool == .track && !points.isEmpty: change()
        default:
            if let t = Self.keys[ch], points.isEmpty { model.tool = model.tool == t ? .select : t; turned = 0; return }
            super.keyDown(with: e)
        }
    }
    static let keys: [Character: Tool] = ["s": .select, "t": .track, "v": .via, "a": .area, "k": .keepout, "o": .outline, "c": .cutout, "h": .hole, "w": .text, "l": .line]

    // MARK: VoiceOver

    override func isAccessibilityElement() -> Bool { true }
    override func accessibilityRole() -> NSAccessibility.Role? { .group }
    override func accessibilityLabel() -> String? { let b = model.board; return "Board seen from the top. \(b.parts.count) parts, \(b.nets.count) nets, \(b.tracks.count) tracks, \(b.vias.count) vias, \(b.zones.count) areas, \(b.holes.count) holes." }
    override func accessibilityChildren() -> [Any]? {
        guard let window else { return nil }
        let b = model.board, s = model.scene
        func element(_ r: Ref, _ words: String) -> NSAccessibilityElement? {
            guard let x = s.box(r) else { return nil }
            let e = ObjectElement()
            e.setAccessibilityParent(self); e.setAccessibilityRole(.button); e.setAccessibilityLabel(words)
            e.setAccessibilityFrame(window.convertToScreen(convert(stage.rect(x), to: nil)))
            e.press = { [weak model] in model?.tool = .select; model?.pick([r]); model?.tab = .selected }
            return e
        }
        var all: [NSAccessibilityElement?] = []
        for p in b.parts.prefix(1000) { all.append(element(.part(p.id), "Part \(p.name)\(p.value.isEmpty ? "" : ", \(p.value)"), \(p.isBack ? "bottom" : "top")")) }
        for h in b.holes.prefix(200) { all.append(element(.hole(h.id), "Hole \(Lengths.text(h.size)) mm")) }
        for z in b.zones.prefix(200) { all.append(element(.zone(z.id), "Area of \(b.net(z.net)?.name ?? "no net"), \(z.layer.title)")) }
        for n in b.notes.prefix(200) { all.append(element(.note(n.id), "Text \(n.text)")) }
        return all.compactMap { $0 }
    }
    private final class ObjectElement: NSAccessibilityElement {
        var press: () -> Void = {}
        override func accessibilityPerformPress() -> Bool { press(); return true }
    }
}
extension CGPoint { func distance(_ b: CGPoint) -> Double { hypot(x - b.x, y - b.y) } }
extension String { var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() } }
