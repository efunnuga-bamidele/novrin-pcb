import CoreGraphics
import Foundation
@testable import PCBCore
import Testing

@Suite struct PictureTests {
    static func context(_ w: Int, _ h: Int) -> CGContext { CGContext(data: nil, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4, space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipLast.rawValue)! }
    static func bytes(_ c: CGContext) -> [UInt8] { Array(UnsafeBufferPointer(start: c.data!.assumingMemoryBound(to: UInt8.self), count: c.width * c.height * 4)) }
    static let only: Look = .paper
    /// What the window draws and what the factory file draws are the same picture, layer by layer.
    @Test(arguments: ["blinker", "sensor", "single"]) func theScreenIsTheFile(_ name: String) throws {
        let b = CheckTests.sample(name), r = try run(b), box = b.box!, k = 1 / 25_000.0
        let made = try #require(try Factory.make(b, date: "2026-12-30"))
        let w = Int(Double(box.width) * k) + 40, h = Int(Double(box.height) * k) + 40
        let s = Stage(k: k, origin: CGPoint(x: 20 - Double(box.x0) * k, y: 20 - Double(box.y0) * k), size: CGSize(width: w, height: h)), q = Painter(.paper, s, Painter.Options())
        for l in b.copper {
            let one = Self.context(w, h), two = Self.context(w, h)
            for c in [one, two] { c.setFillColor(Look.paper.ground); c.fill(CGRect(x: 0, y: 0, width: w, height: h)) }
            var pen = Pen(s)
            for z in r.fill.zones where z.layer == l { for a in z.pieces { pen.fill([a.outer] + a.holes, a.r) } }
            for i in r.copper.items where i.layers & l.bit != 0 { pen.add(i.blob) }
            pen.draw(one, Look.paper.ink)
            // At full strength
            let sheet = try #require(made.package.sheet(.copper(l)))
            q.draw(sheet.image, Look.paper.ink, in: two)
            let a = Self.bytes(one), z = Self.bytes(two)
            var bad = 0, black = 0
            for i in stride(from: 0, to: a.count, by: 4) { let x = a[i] < 128, y = z[i] < 153; if x { black += 1 }; if x != y { bad += 1 } }
            #expect(black > 5000 && bad < black / 200, "\(name) \(l): \(bad) of \(black)")
        }
    }
    @Test func thePDFHasAllPages() throws {
        let d = try Paper.pdf(CheckTests.sample("sensor")), p = try #require(CGPDFDocument(CGDataProvider(data: d as CFData)!))
        #expect(p.numberOfPages == 6)
        #expect(throws: Trouble.self) { try Paper.pdf(Board()) }
        var big = Board(); big.outline = Box(-400 * mm, 0, 400 * mm, 300 * mm).corners
        #expect(abs(CGPDFDocument(CGDataProvider(data: try Paper.pdf(big) as CFData)!)!.page(at: 1)!.getBoxRect(.mediaBox).width - (800 / 25.4 * 72 + 68)) < 0.1)
    }
    @Test func whatIsUnderThePointer() throws {
        let b = CheckTests.sample("blinker"), x = Scene(b), all = Scene.Seen(layers: 15)
        let u = b.parts.first { $0.name == "U1" }!
        #expect(x.hits(u.at, reach: 100_000, layer: .top, all).first == .part(u.id))
        for t in b.tracks { let m = Pt((t.a.x + t.b.x) / 2, (t.a.y + t.b.y) / 2); #expect(x.hits(m, reach: 50_000, layer: t.layer, all).contains(.track(t.id))) }
        #expect(x.hits(Pt(0, 16 * mm), reach: 100_000, layer: .top, all).first == .outline)
        #expect(x.hits(Pt(4 * mm, 4 * mm), reach: 100_000, layer: .top, all).first == .hole(b.holes[0].id))
        #expect(x.inside(b.box!.grown(9 * mm), all).count == b.parts.count + b.holes.count + b.notes.count + b.lines.count + b.tracks.count + b.vias.count)
        var m = b
        m.parts[0].isLocked = true
        #expect(m.move([.part(b.parts[0].id), .part(b.parts[1].id), .outline], by: Pt(5, 6)) == 1)
        #expect(m.parts[0].at == b.parts[0].at && m.parts[1].at == b.parts[1].at + Pt(5, 6) && m.outline[0] == b.outline[0] + Pt(5, 6))
    }
    @Test func bends() {
        for (a, b) in [(Pt(0, 0), Pt(10, 4)), (Pt(3, 3), Pt(-10, 40)), (Pt(0, 0), Pt(5, 5)), (Pt(0, 0), Pt(5, 0))] { for f in [true, false] {
            let w = Bend.way(a, b, slantFirst: f)
            #expect(w.first == a && w.last == b)
            for (p, q) in zip(w, w.dropFirst()) { let dx = abs(p.x - q.x), dy = abs(p.y - q.y); #expect(p != q && (dx == 0 || dy == 0 || dx == dy)) }
        } }
        #expect(Bend.nearest(Pt(5, 9), Pt(0, 0), Pt(10, 0)) == Pt(5, 0) && Bend.nearest(Pt(-5, 9), Pt(0, 0), Pt(10, 0)) == Pt(0, 0))
    }
}
