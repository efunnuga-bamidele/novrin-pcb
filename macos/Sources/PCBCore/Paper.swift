import CoreGraphics
import Foundation

/// The board on paper in its true size: one page for each copper layer and one for the parts of each side.
public enum Paper {
    static let dot = 72 / 25.4e6
    public static func pdf(_ b: Board) throws(Trouble) -> Data {
        guard let box = b.box, b.outline.count > 2 else { throw Trouble(.refused, "The board needs an outline first.") }
        let x = Scene(b)
        guard let f = Fill(b, x.copper) else { throw Trouble(.refused, "The areas could not be worked out.") }
        // A4 when it fits, upright or lying, and a page of its own size when not
        let w = Double(box.width) * dot, h = Double(box.height) * dot, edge = 34.0, top = 40.0, foot = 74.0
        func fits(_ s: CGSize) -> Bool { w <= s.width - 2 * edge && h <= s.height - top - foot }
        let page = [CGSize(width: 595.276, height: 841.89), CGSize(width: 841.89, height: 595.276)].first(where: fits) ?? CGSize(width: max(420, w + 2 * edge), height: h + top + foot)
        let data = NSMutableData()
        var media = CGRect(origin: .zero, size: page)
        guard let c = CGContext(consumer: CGDataConsumer(data: data)!, mediaBox: &media, [kCGPDFContextTitle: b.title.isEmpty ? "Circuit board" : b.title, kCGPDFContextCreator: "Novrin PCB"] as CFDictionary) else { throw Trouble(.disk, "The PDF could not be made.") }
        let look = Look.paper, s = Stage(k: dot, origin: CGPoint(x: (page.width - w) / 2 - Double(box.x0) * dot, y: foot + (page.height - top - foot - h) / 2 - Double(box.y0) * dot), size: page)
        let q = Painter(look, s, Painter.Options()), name = b.title.isEmpty ? "Board" : b.title
        func sheet(_ title: String, _ draw: () -> Void) {
            c.beginPDFPage(nil)
            Letters.draw("\(name)\(b.revision.isEmpty ? "" : ", revision \(b.revision)"): \(title)", in: c, box: CGRect(x: edge, y: page.height - 32, width: page.width - 2 * edge, height: 18), largest: 13, smallest: 6, side: .left, bold: true, colour: look.ink)
            c.saveGState(); draw(); c.restoreGState()
            q.path(b.outline, c); for k in b.cutouts { q.path(k.points, c) }
            c.setStrokeColor(look.ink); c.setLineWidth(0.4); c.strokePath()
            // 50 mm to measure
            let y = 52.0, l = 50 / 25.4 * 72
            for i in 0...5 { c.move(to: CGPoint(x: edge + l * Double(i) / 5, y: y)); c.addLine(to: CGPoint(x: edge + l * Double(i) / 5, y: y + 6)) }
            c.move(to: CGPoint(x: edge, y: y)); c.addLine(to: CGPoint(x: edge + l, y: y)); c.setLineWidth(0.5); c.strokePath()
            Letters.draw("1:1, seen from the top. This line is 50 mm long. If not, print again at 100 %.", in: c, box: CGRect(x: edge + l + 8, y: y - 4, width: page.width - 2 * edge - l - 8, height: 14), largest: 8, smallest: 5, side: .left, colour: look.ink)
            Letters.draw("For looking and comparing, not for making the board. " + Board.words + "  ·  Novrin PCB", in: c, box: CGRect(x: edge, y: 14, width: page.width - 2 * edge, height: 30), largest: 8, smallest: 5, side: .left, colour: look.ink)
            c.endPDFPage()
        }
        for l in b.copper {
            sheet("copper, \(l.title.lowercased())") {
                var pen = Pen(s), holes = Pen(s)
                for z in f.zones where z.layer == l { for a in z.pieces { pen.fill([a.outer] + a.holes, a.r) } }
                for i in x.copper.items where i.layers & l.bit != 0 { pen.add(i.blob) }
                pen.draw(c, look.ink, least: 0)
                for d in x.copper.drills { holes.add(d.blob) }
                holes.draw(c, look.ground, least: 0)
            }
        }
        for isBack in [false, true] where !isBack || b.parts.contains(where: { $0.isBack && !$0.isOff }) || !x.ink.bottom.isEmpty {
            sheet("parts, \(isBack ? "bottom" : "top")") {
                let side = isBack ? Layer.bottom : .top
                var pads = Pen(s), ink = Pen(s)
                for i in x.copper.items where i.isPad && i.layers & side.bit != 0 { pads.add(i.blob) }
                pads.draw(c, Look.colour(0xC4C4C4), least: 0)
                for i in isBack ? x.ink.bottom : x.ink.top { ink.line(i.stroke.a, i.stroke.b, i.stroke.width / 2) }
                ink.draw(c, look.ink, least: 0)
            }
        }
        c.closePDF()
        return data as Data
    }
}
