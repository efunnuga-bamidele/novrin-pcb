import CoreGraphics
import CoreText
import Foundation

/// Measures and fits texts. Results are kept, because the board is drawn again and again.
public final class Letters: @unchecked Sendable {
    public struct Fit: Sendable { public let lines: [String]; public let size: Double; /// Something was left out, and ends with “…”
        public let isCut: Bool }
    private struct Key: Hashable { let text: String, width, height, largest, smallest: Double, bold: Bool }
    private let lock = NSLock()
    private var kept: [Key: Fit] = [:]
    public static let shared = Letters()
    /// Height of a capital letter, as a part of the size.
    public static let cap = 0.72

    public static func font(_ size: Double, bold: Bool) -> CTFont { CTFontCreateWithName((bold ? "Helvetica-Bold" : "Helvetica") as CFString, size, nil) }
    private static func line(_ s: String, _ size: Double, _ bold: Bool, _ colour: CGColor?) -> CTLine {
        var a: [NSAttributedString.Key: Any] = [.init(kCTFontAttributeName as String): font(size, bold: bold)]
        if let colour { a[.init(kCTForegroundColorAttributeName as String)] = colour }
        return CTLineCreateWithAttributedString(NSAttributedString(string: s, attributes: a))
    }
    /// Measured at a large size, since hinting makes small ones uneven.
    public static func width(_ s: String, _ size: Double, bold: Bool = false) -> Double { s.isEmpty ? 0 : CTLineGetTypographicBounds(line(s, 100, bold, nil), nil, nil, nil) * size / 100 }

    /// The largest size at which the text fits, in as many lines as there is room for.
    public func fit(_ text: String, width: Double, height: Double, largest: Double, smallest: Double, bold: Bool = false) -> Fit {
        let key = Key(text: text, width: width, height: height, largest: largest, smallest: smallest, bold: bold)
        lock.lock(); defer { lock.unlock() }
        if let f = kept[key] { return f }
        let f = Self.work(key)
        if kept.count > 20_000 { kept = [:] }
        kept[key] = f
        return f
    }
    private static func work(_ k: Key) -> Fit {
        let text = k.text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return Fit(lines: [], size: k.largest, isCut: false) }
        var size = k.largest
        while true {
            let isLast = size <= k.smallest * 1.0001, most = max(1, Int(k.height / (size * 1.15) + 1e-6))
            let (lines, broke) = wrap(text, width: k.width, size: size, bold: k.bold)
            if lines.count <= most, !broke || isLast { return Fit(lines: lines, size: size, isCut: false) }
            if isLast {
                var some = Array(lines.prefix(most))
                var last = some[most - 1] + "…"
                while last.count > 1, width(last, size, bold: k.bold) > k.width { last = String(last.dropLast(2)) + "…" }
                some[most - 1] = last
                return Fit(lines: some, size: size, isCut: true)
            }
            size = max(k.smallest, size * 0.93)
        }
    }
    /// Lines no wider than `width`. A word that is too wide alone is broken, and `broke` says so.
    public static func wrap(_ text: String, width: Double, size: Double, bold: Bool) -> (lines: [String], broke: Bool) {
        var lines: [String] = [], now = "", broke = false
        for paragraph in text.split(separator: "\n", omittingEmptySubsequences: false) {
            for word in paragraph.split(separator: " ") {
                let longer = now.isEmpty ? String(word) : now + " " + word
                if Self.width(longer, size, bold: bold) <= width { now = longer; continue }
                if !now.isEmpty { lines.append(now); now = "" }
                var rest = word[...]
                while Self.width(String(rest), size, bold: bold) > width, rest.count > 1 {
                    broke = true
                    // The longest piece that fits, found by halves
                    var low = 1, high = rest.count - 1
                    while low < high { let m = (low + high + 1) / 2; if Self.width(String(rest.prefix(m)), size, bold: bold) <= width { low = m } else { high = m - 1 } }
                    lines.append(String(rest.prefix(low)))
                    rest = rest.dropFirst(low)
                }
                now = String(rest)
            }
            lines.append(now); now = ""
        }
        while lines.last?.isEmpty == true { lines.removeLast() }
        return (lines, broke)
    }

    public enum Side: Sendable { case left, centre, right }
    /// One line; `at.y` is the base line. The context's y goes up.
    public static func draw(_ s: String, in c: CGContext, at p: CGPoint, size: Double, side: Side = .left, bold: Bool = false, colour: CGColor) {
        guard !s.isEmpty else { return }
        let w = side == .left ? 0 : width(s, size, bold: bold)
        c.textMatrix = .identity
        c.textPosition = CGPoint(x: side == .left ? p.x : side == .centre ? p.x - w / 2 : p.x - w, y: p.y)
        CTLineDraw(line(s, size, bold, colour), c)
    }
    /// A text in a box, in the middle from top to bottom.
    @discardableResult public static func draw(_ s: String, in c: CGContext, box: CGRect, largest: Double, smallest: Double, side: Side = .centre, bold: Bool = false, colour: CGColor) -> Fit {
        let f = shared.fit(s, width: box.width, height: box.height, largest: largest, smallest: smallest, bold: bold)
        let all = Double(f.lines.count) * f.size * 1.15
        for (i, l) in f.lines.enumerated() {
            let y = box.midY + all / 2 - (Double(i) + 0.5) * f.size * 1.15 - f.size * 0.35
            draw(l, in: c, at: CGPoint(x: side == .left ? box.minX : side == .centre ? box.midX : box.maxX, y: y), size: f.size, side: side, bold: bold, colour: colour)
        }
        return f
    }
}
