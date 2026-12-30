import Foundation

/// Writes one Gerber X2 file. Numbers in the file are nanometres (format 4.6 in millimetres).
struct GerberWriter {
    enum Hold: Hashable { case none, net(String), pad(String, String, String), part(String) }
    private var apertures: [String: Int] = [:]
    private var defs = "", body = ""
    private var current = -1, hold = Hold.none, at: Pt?
    private var macros = 0
    private let head: String

    init(function: String, isNegative: Bool = false, date: String) {
        head = """
        %TF.GenerationSoftware,Novrin,Novrin PCB,\(Factory.version)*%
        %TF.CreationDate,\(date)*%
        %TF.SameCoordinates,NovrinPCB*%
        %TF.FileFunction,\(function)*%
        %TF.FilePolarity,\(isNegative ? "Negative" : "Positive")*%
        %TF.Part,Single*%
        %FSLAX46Y46*%
        %MOMM*%

        """
    }
    static func escape(_ s: String) -> String {
        var o = ""
        for u in s.utf16 {
            if u >= 32, u < 127, ![37, 42, 44, 92].contains(u) { o.unicodeScalars.append(Unicode.Scalar(UInt8(u))) } else { o += "\\u" + String(format: "%04X", u) }
        }
        return o
    }
    private func dec(_ v: Int) -> String { Lengths.text(v) }

    /// The number of an aperture with this shape round its middle.
    private mutating func aperture(_ b: Blob, _ function: String?) -> Int {
        let c = b.core, d = 2 * b.r
        var shape: String
        if c.count == 1 { shape = "C,\(dec(d))" } else if c.count == 2, c[0].y == c[1].y { shape = "O,\(dec(abs(c[0].x - c[1].x) + d))X\(dec(d))" } else if c.count == 2, c[0].x == c[1].x { shape = "O,\(dec(d))X\(dec(abs(c[0].y - c[1].y) + d))" } else if b.r == 0, let x = Box(c), Set(c) == Set(x.corners), x.x0 == -x.x1, x.y0 == -x.y1 { shape = "R,\(dec(x.width))X\(dec(x.height))" } else {
            // The core and its rim, exactly as the check sees it
            var m = ""
            if c.count > 2 { m += "4,1,\(c.count)," + (c + [c[0]]).map { "\(dec($0.x)),\(dec($0.y))" }.joined(separator: ",") + ",0*\n" }
            if b.r > 0 {
                for p in c { m += "1,1,\(dec(d)),\(dec(p.x)),\(dec(p.y))*\n" }
                for i in 0..<(c.count > 2 ? c.count : 1) { let p = c[i], q = c[(i + 1) % c.count]; m += "20,1,\(dec(d)),\(dec(p.x)),\(dec(p.y)),\(dec(q.x)),\(dec(q.y)),0*\n" }
            }
            shape = m
        }
        let key = shape + "|" + (function ?? "")
        if let n = apertures[key] { return n }
        let n = 10 + apertures.count
        apertures[key] = n
        if shape.contains("*") {
            macros += 1
            defs += "%AMSHAPE\(macros)*\n\(shape.dropLast())%\n"
            shape = "SHAPE\(macros)"
        }
        if let function { defs += "%TA.AperFunction,\(function)*%\n" }
        defs += "%ADD\(n)\(shape)*%\n"
        if function != nil { defs += "%TD*%\n" }
        return n
    }
    private mutating func select(_ n: Int) { if n != current { body += "D\(n)*\n"; current = n } }
    private mutating func attach(_ h: Hold) {
        guard h != hold else { return }
        if hold != .none { body += "%TD*%\n" }
        hold = h
        switch h {
        case .none: break
        case .net(let n): body += "%TO.N,\(Self.escape(n))*%\n"
        case .pad(let part, let number, let net): body += "%TO.P,\(Self.escape(part)),\(Self.escape(number))*%\n%TO.N,\(Self.escape(net))*%\n"
        case .part(let p): body += "%TO.C,\(Self.escape(p))*%\n"
        }
    }
    private func xy(_ p: Pt) -> String { "X\(p.x)Y\(p.y)" }

    mutating func flash(_ shape: Blob, at p: Pt, _ function: String?, _ h: Hold = .none) { let n = aperture(shape, function); attach(h); select(n); body += xy(p) + "D03*\n"; at = p }
    mutating func draw(_ a: Pt, _ b: Pt, width: Int, _ function: String?, _ h: Hold = .none) {
        if a == b { flash(Blob([.zero], width / 2), at: a, function, h); return }
        let n = aperture(Blob([.zero], width / 2), function)
        attach(h); select(n)
        if at != a { body += xy(a) + "D02*\n" }
        body += xy(b) + "D01*\n"
        at = b
    }
    /// Filled polygons with holes; the holes clear what is there.
    mutating func regions(_ all: [(outer: [Pt], holes: [[Pt]], net: String)]) {
        func contour(_ p: [Pt]) -> String { "G36*\n" + xy(p[0]) + "D02*\n" + p.dropFirst().map { xy($0) + "D01*\n" }.joined() + xy(p[0]) + "D01*\nG37*\n" }
        for r in all {
            attach(.none)
            body += "%TA.AperFunction,Conductor*%\n%TO.N,\(Self.escape(r.net))*%\n" + contour(r.outer)
            if !r.holes.isEmpty { body += "%LPC*%\n" + r.holes.map(contour).joined() + "%LPD*%\n" }
            body += "%TD*%\n"
        }
        at = nil
    }
    func text() -> String {
        var end = ""
        if hold != .none { end = "%TD*%\n" }
        return head + defs + "%LPD*%\nG01*\n" + body + end + "M02*\n"
    }
}

/// Writes a drill file the XNC way: decimal millimetres, slots as routes.
enum DrillWriter {
    struct Hole { let a, b: Pt; let size: Int; let function: String }
    static func text(_ holes: [Hole], function: String, date: String) -> String {
        var o = "M48\n; Novrin PCB \(Factory.version)\n; #@! TF.CreationDate,\(date)\n; #@! TF.GenerationSoftware,Novrin,Novrin PCB,\(Factory.version)\n; #@! TF.FileFunction,\(function)\nMETRIC\n"
        struct Tool: Hashable { let size: Int; let function: String }
        let tools = Dictionary(grouping: holes) { Tool(size: $0.size, function: $0.function) }.sorted { ($0.key.size, $0.key.function) < ($1.key.size, $1.key.function) }
        for (i, t) in tools.enumerated() { o += "; #@! TA.AperFunction,\(t.key.function)\nT\(name(i))C\(point(t.key.size))\n" }
        if !tools.isEmpty { o += "; #@! TD\n" }
        o += "%\nG05\n"
        func xy(_ p: Pt) -> String { "X\(point(p.x))Y\(point(p.y))" }
        for (i, t) in tools.enumerated() {
            o += "T\(name(i))\n"
            for h in t.value where h.a == h.b { o += xy(h.a) + "\n" }
            for h in t.value where h.a != h.b { o += "G00\(xy(h.a))\nM15\nG01\(xy(h.b))\nM16\nG05\n" }
        }
        return o + "M30\n"
    }
    private static func name(_ i: Int) -> String { i < 9 ? "0\(i + 1)" : "\(i + 1)" }
    /// Always with a decimal point, so that nobody has to guess.
    static func point(_ v: Int) -> String { let s = Lengths.text(v); return s.contains(".") ? s : s + ".0" }
}
