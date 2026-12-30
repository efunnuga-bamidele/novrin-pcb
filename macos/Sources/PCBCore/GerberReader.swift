import Foundation

/// Reads the Gerber and drill files this app writes, and refuses everything else. It uses nothing of the code that writes them.
public struct GerberImage: Sendable {
    public enum Shape: Sendable { case disc(Pt, Double), line(Pt, Pt, Double), poly([Pt]) }
    public enum Kind: Sendable { case flash, draw, region }
    public struct Op: Sendable {
        public let isDark: Bool
        public let kind: Kind
        public let shapes: [Shape]
        /// Where it was flashed, or the ends of the line.
        public let a, b: Pt
        /// Width of a line.
        public let width: Int
        public let part, pin, net: String?
    }
    public struct Bad: Error, Sendable { public let text: String; init(_ t: String) { text = t } }
    public private(set) var function = "", isNegative = false
    public private(set) var ops: [Op] = []

    private enum Prim { case disc(Int, Int, Int), line(Int, Int, Int, Int, Int), poly([Pt]) }

    public init(_ data: Data) throws(Bad) {
        guard let s = String(data: data, encoding: .ascii) else { throw Bad("It is not plain text.") }
        var hasFormat = false, hasUnit = false, isDone = false, isDark = true, inRegion = false
        var macros: [String: [Prim]] = [:], tools: [Int: [Prim]] = [:], widths: [Int: Int] = [:]
        var tool: Int?, at: Pt?, contour: [Pt] = [], names: [String: String] = [:]
        func number(_ t: some StringProtocol) throws(Bad) -> Int {
            // Millimetres with up to six digits behind the point
            var t = Substring(t), sign = 1
            if t.first == "-" { sign = -1; t = t.dropFirst() }
            let p = t.split(separator: ".", omittingEmptySubsequences: false)
            guard (1...2).contains(p.count), !p[0].isEmpty, p[0].count < 5, p.allSatisfy({ $0.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } }), p.count == 1 || (1...6).contains(p[1].count) else { throw Bad("A number is wrong: \(t).") }
            let frac = p.count == 2 ? String(p[1]) + String(repeating: "0", count: 6 - p[1].count) : "0"
            return sign * (Int(p[0])! * 1_000_000 + Int(frac)!)
        }
        func plain(_ t: Substring) -> String {
            var o: [UInt16] = [], u = Array(t.utf16)[...]
            while let c = u.first { if c == 92, u.count >= 6, u[u.startIndex + 1] == 117, let v = UInt16(String(decoding: u[(u.startIndex + 2)..<(u.startIndex + 6)], as: UTF16.self), radix: 16) { o.append(v); u = u.dropFirst(6) } else { o.append(c); u = u.dropFirst() } }
            return String(decoding: o, as: UTF16.self)
        }
        func put(_ kind: Kind, _ shapes: [Shape], _ a: Pt, _ b: Pt, _ w: Int = 0) { ops.append(Op(isDark: isDark, kind: kind, shapes: shapes, a: a, b: b, width: w, part: names[".P"] ?? names[".C"], pin: names[".P#"], net: names[".N"])) }
        func extended(_ all: [Substring]) throws(Bad) {
            guard let c = all.first else { throw Bad("An empty command.") }
            if c.hasPrefix("AM") {
                let name = String(c.dropFirst(2))
                guard macros[name] == nil else { throw Bad("A shape twice.") }
                var prims: [Prim] = []
                for line in all.dropFirst() {
                    var v: [Int] = []
                    let f = line.split(separator: ",", omittingEmptySubsequences: false)
                    guard f.count > 4, f[1] == "1" else { throw Bad("A shape is wrong.") }
                    switch f[0] {
                    case "1":
                        for x in f[2...] { v.append(try number(x)) }
                        guard v.count == 3 else { throw Bad("A circle is wrong.") }
                        prims.append(.disc(v[1], v[2], v[0]))
                    case "20":
                        for x in f[2...] { v.append(try number(x)) }
                        guard v.count == 6, v[5] == 0 else { throw Bad("A line is wrong.") }
                        prims.append(.line(v[1], v[2], v[3], v[4], v[0]))
                    case "4":
                        guard let n = Int(f[2]), f.count == 2 * n + 6, f.last == "0" else { throw Bad("An outline is wrong.") }
                        for x in f[3...].dropLast() { v.append(try number(x)) }
                        let p = (0...n).map { Pt(v[2 * $0], v[2 * $0 + 1]) }
                        guard p.first == p.last else { throw Bad("An outline is open.") }
                        prims.append(.poly(Array(p.dropLast())))
                    default: throw Bad("An unknown shape: \(f[0]).")
                    }
                }
                guard !prims.isEmpty else { throw Bad("An empty shape.") }
                macros[name] = prims
                return
            }
            guard all.count == 1 else { throw Bad("Several commands in one.") }
            switch c.prefix(2) {
            case "FS": guard c == "FSLAX46Y46" else { throw Bad("Another number format.") }; hasFormat = true
            case "MO": guard c == "MOMM" else { throw Bad("Another unit.") }; hasUnit = true
            case "LP": guard c == "LPD" || c == "LPC" else { throw Bad("Another polarity.") }; isDark = c == "LPD"
            case "TF":
                if c.hasPrefix("TF.FileFunction,") { function = String(c.dropFirst(16)) }
                if c.hasPrefix("TF.FilePolarity,") { isNegative = c.hasSuffix("Negative") }
            case "TA": break
            case "TO":
                let f = c.dropFirst(2).split(separator: ",", omittingEmptySubsequences: false)
                guard f.count > 1 else { throw Bad("An attribute without a value.") }
                names[String(f[0])] = plain(f[1])
                if f[0] == ".P" { guard f.count == 3 else { throw Bad("A pad without a number.") }; names[".P#"] = plain(f[2]) }
            case "TD": guard c == "TD" else { throw Bad("Another TD.") }; names = [:]
            case "AD":
                let t = c.dropFirst(3), n = t.prefix { $0.isNumber }
                guard c.hasPrefix("ADD"), let k = Int(n), k >= 10, tools[k] == nil else { throw Bad("An aperture is wrong.") }
                let f = t.dropFirst(n.count).split(separator: ",", omittingEmptySubsequences: false)
                if f.count == 1 { guard let m = macros[String(f[0])] else { throw Bad("An unknown aperture.") }; tools[k] = m; return }
                guard f.count == 2 else { throw Bad("An aperture is wrong.") }
                var v: [Int] = []
                for x in f[1].split(separator: "X", omittingEmptySubsequences: false) { v.append(try number(x)) }
                guard v.allSatisfy({ $0 > 0 && $0 % 2 == 0 }) else { throw Bad("An aperture has a wrong size.") }
                switch (f[0], v.count) {
                case ("C", 1): tools[k] = [.disc(0, 0, v[0])]; widths[k] = v[0]
                case ("R", 2): tools[k] = [.poly([Pt(-v[0] / 2, -v[1] / 2), Pt(v[0] / 2, -v[1] / 2), Pt(v[0] / 2, v[1] / 2), Pt(-v[0] / 2, v[1] / 2)])]
                case ("O", 2): let e = (v[0] - v[1]) / 2; tools[k] = e > 0 ? [.line(-e, 0, e, 0, v[1])] : [.line(0, e, 0, -e, v[0])]
                default: throw Bad("An unknown aperture.")
                }
            default: throw Bad("An unknown command: \(c.prefix(8)).")
            }
        }
        func word(_ c: Substring) throws(Bad) {
            guard !isDone else { throw Bad("Something behind the end.") }
            switch c {
            case "G01": return
            case "M02": guard !inRegion else { throw Bad("It ends in a region.") }; isDone = true; return
            case "G36": guard !inRegion else { throw Bad("A region in a region.") }; inRegion = true; contour = []; return
            case "G37":
                guard inRegion, contour.count > 3, contour.first == contour.last else { throw Bad("A region is open.") }
                put(.region, [.poly(Array(contour.dropLast()))], contour[0], contour[0])
                inRegion = false
                return
            default: break
            }
            if c.first == "D", let n = Int(c.dropFirst()), n >= 10 { guard tools[n] != nil else { throw Bad("An aperture that is not there.") }; tool = n; return }
            guard hasFormat, hasUnit, c.first == "X", let y = c.firstIndex(of: "Y"), let d = c.lastIndex(of: "D"), y < d, let px = Int(c[c.index(after: c.startIndex)..<y]), let py = Int(c[c.index(after: y)..<d]), abs(px) < 2_000_000_000, abs(py) < 2_000_000_000 else { throw Bad("An unknown command: \(c.prefix(12)).") }
            let p = Pt(px, py)
            switch c[d...] {
            case "D02": if inRegion { guard contour.isEmpty else { throw Bad("Two outlines in one region.") }; contour = [p] }
            case "D01":
                guard let from = at else { throw Bad("A line from nowhere.") }
                if inRegion { guard !contour.isEmpty else { throw Bad("A region without a start.") }; contour.append(p) } else {
                    guard let tool, let w = widths[tool] else { throw Bad("A line without a round aperture.") }
                    put(.draw, [.line(from, p, Double(w) / 2)], from, p, w)
                }
            case "D03":
                guard !inRegion, let tool else { throw Bad("A flash without an aperture.") }
                put(.flash, tools[tool]!.map { switch $0 { case .disc(let x, let y, let d): .disc(p + Pt(x, y), Double(d) / 2); case .line(let x, let y, let u, let v, let w): .line(p + Pt(x, y), p + Pt(u, v), Double(w) / 2); case .poly(let q): .poly(q.map { $0 + p }) } }, p, p)
            default: throw Bad("An unknown operation.")
            }
            at = p
        }
        var rest = Substring(s.filter { $0 != "\n" && $0 != "\r" && $0 != "\r\n" })
        while let f = rest.first {
            if f == "%" {
                guard let e = rest.dropFirst().firstIndex(of: "%") else { throw Bad("A command without an end.") }
                let t = rest[rest.index(after: rest.startIndex)..<e]
                guard t.last == "*" else { throw Bad("A command without an end.") }
                try extended(t.dropLast().split(separator: "*", omittingEmptySubsequences: false))
                rest = rest[rest.index(after: e)...]
            } else {
                guard let e = rest.firstIndex(of: "*") else { throw Bad("A command without an end.") }
                try word(rest[..<e])
                rest = rest[rest.index(after: e)...]
            }
        }
        guard isDone, !function.isEmpty else { throw Bad("The file ends too early.") }
    }
}

public struct DrillImage: Sendable {
    public struct Hole: Sendable, Hashable { public let a, b: Pt; public let size: Int }
    public private(set) var function = ""
    public private(set) var holes: [Hole] = []
    public init(_ data: Data) throws(GerberImage.Bad) {
        guard let s = String(data: data, encoding: .ascii) else { throw .init("It is not plain text.") }
        func mm(_ t: Substring) throws(GerberImage.Bad) -> Int {
            let m = t.hasPrefix("-"), p = (m ? t.dropFirst() : t).split(separator: ".", omittingEmptySubsequences: false)
            guard p.count == 2, let w = Int(p[0]), (1...6).contains(p[1].count), let f = Int(p[1] + String(repeating: "0", count: 6 - p[1].count)), w >= 0, w < 2000, f >= 0 else { throw .init("A number is wrong: \(t).") }
            return (m ? -1 : 1) * (w * 1_000_000 + f)
        }
        func place(_ t: Substring) throws(GerberImage.Bad) -> Pt {
            guard t.first == "X", let y = t.firstIndex(of: "Y") else { throw .init("A place is wrong: \(t).") }
            return Pt(try mm(t[t.index(after: t.startIndex)..<y]), try mm(t[t.index(after: y)...]))
        }
        var tools: [String: Int] = [:], tool: Int?, phase = 0, route: Pt?, isDown = false, isDrill = false, isMetric = false
        for l in s.split(separator: "\n") {
            if l.hasPrefix(";") { if let r = l.range(of: "TF.FileFunction,") { function = String(l[r.upperBound...]) }; continue }
            guard phase < 3 else { throw .init("Something behind the end.") }
            if phase == 0 { guard l == "M48" else { throw .init("It does not begin with M48.") }; phase = 1; continue }
            if phase == 1 {
                if l == "METRIC" { isMetric = true } else if l == "%" { phase = 2 } else if l.hasPrefix("T"), let c = l.firstIndex(of: "C"), isMetric { tools[String(l[..<c])] = try mm(l[l.index(after: c)...]) } else { throw .init("An unknown line: \(l).") }
                continue
            }
            if l == "M30" { guard route == nil, !isDown else { throw .init("It ends in a slot.") }; phase = 3 } else if l == "G05" { guard !isDown else { throw .init("It drills in a slot.") }; isDrill = true; route = nil } else if l == "M15" { guard route != nil else { throw .init("A slot without a start.") }; isDown = true } else if l == "M16" { isDown = false } else if l.hasPrefix("T") {
                guard let t = tools[String(l)] else { throw .init("A tool that is not there.") }
                tool = t
            } else if l.hasPrefix("G00") { route = try place(l.dropFirst(3)); isDrill = false } else if l.hasPrefix("G01") {
                guard let r = route, isDown, let tool else { throw .init("A slot without a start.") }
                let e = try place(l.dropFirst(3)); holes.append(Hole(a: r, b: e, size: tool)); route = e
            } else { guard isDrill, let tool else { throw .init("A hole without a tool.") }; let p = try place(l); holes.append(Hole(a: p, b: p, size: tool)) }
        }
        guard phase == 3, !function.isEmpty else { throw .init("The file ends too early.") }
    }
}

/// The picture of a file, cut into level lines. Shows what hangs together.
public struct Rows: Sendable {
    struct Run { var x0, x1: Int32; var id: Int32 }
    let y0: Int, step: Int
    private var start: [Int32] = [0]
    private var runs: [Run] = []
    private var up: [Int32] = []
    /// Numbers of pieces are below this.
    public var pieces: Int { up.count }
    public private(set) var count = 0

    /// Nil when stopped.
    public init?(_ g: GerberImage, step: Int, isStopped: () -> Bool = { false }) {
        self.step = step
        struct Live { let from, to: Int; let op: Int; let shape: GerberImage.Shape; var cuts: [[Double]] }
        func range(_ s: GerberImage.Shape) -> (Double, Double) {
            switch s {
            case .disc(let c, let r): (Double(c.y) - r, Double(c.y) + r)
            case .line(let a, let b, let r): (Double(min(a.y, b.y)) - r, Double(max(a.y, b.y)) + r)
            case .poly(let p): (Double(p.map(\.y).min()!), Double(p.map(\.y).max()!))
            }
        }
        let all = g.ops.enumerated().flatMap { i, o in o.shapes.map { (i, $0, range($0)) } }
        guard !all.isEmpty else { y0 = 0; return }
        let low = Int(all.map(\.2.0).min()!.rounded(.down)), high = all.map(\.2.1).max()!
        y0 = low
        // Half a nanometre beside every corner
        func y(_ k: Int) -> Double { Double(low + k * step) + Double(step / 2) + 0.5 }
        func row(_ v: Double) -> Int { Int(((v - Double(low) - Double(step / 2) - 0.5) / Double(step)).rounded(.up)) }
        let rows = max(0, row(high)) + 1
        var begin = [[Int]](repeating: [], count: rows + 1), live: [Live] = [], pool: [Live] = []
        for (i, s, r) in all {
            let f = max(0, row(r.0)), t = min(rows - 1, row(r.1) - 1)
            guard f <= t else { continue }
            begin[f].append(pool.count)
            pool.append(Live(from: f, to: t, op: i, shape: s, cuts: []))
        }
        func cut(_ p: [Pt], _ f: Int, _ t: Int) -> [[Double]] {
            var c = [[Double]](repeating: [], count: t - f + 1)
            for i in p.indices {
                let a = p[i], b = p[(i + 1) % p.count]
                guard a.y != b.y else { continue }
                let (u, v) = a.y < b.y ? (a, b) : (b, a), k = Double(v.x - u.x) / Double(v.y - u.y)
                for q in max(f, row(Double(u.y)))...max(max(f, row(Double(u.y))), min(t, row(Double(v.y)))) { let h = y(q); if h > Double(u.y), h < Double(v.y), q <= t { c[q - f].append(Double(u.x) + (h - Double(u.y)) * k) } }
            }
            for i in c.indices { c[i].sort() }
            return c
        }
        func span(_ l: Live, _ k: Int, _ out: inout [(Double, Double)]) {
            let h = y(k)
            func disc(_ c: Pt, _ r: Double) -> (Double, Double)? { let d = h - Double(c.y), q = r * r - d * d; return q > 0 ? (Double(c.x) - q.squareRoot(), Double(c.x) + q.squareRoot()) : nil }
            switch l.shape {
            case .disc(let c, let r): if let s = disc(c, r) { out.append(s) }
            case .line(let a, let b, let r):
                var lo = Double.infinity, hi = -Double.infinity
                for c in [a, b] { if let s = disc(c, r) { lo = min(lo, s.0); hi = max(hi, s.1) } }
                let dx = Double(b.x - a.x), dy = Double(b.y - a.y), n = (dx * dx + dy * dy).squareRoot()
                if n > 0 {
                    let ox = -dy / n * r, oy = dx / n * r, q = [(Double(a.x) + ox, Double(a.y) + oy), (Double(b.x) + ox, Double(b.y) + oy), (Double(b.x) - ox, Double(b.y) - oy), (Double(a.x) - ox, Double(a.y) - oy)]
                    for i in 0..<4 { let u = q[i], v = q[(i + 1) % 4]; if (u.1 > h) != (v.1 > h) { let x = u.0 + (h - u.1) / (v.1 - u.1) * (v.0 - u.0); lo = min(lo, x); hi = max(hi, x) } }
                }
                if lo < hi { out.append((lo, hi)) }
            case .poly:
                let c = l.cuts[k - l.from]
                var i = 0
                while i + 1 < c.count { if c[i] < c[i + 1] { out.append((c[i], c[i + 1])) }; i += 2 }
            }
        }
        func merged(_ s: [(Double, Double)]) -> [(Double, Double)] {
            var o: [(Double, Double)] = []
            for r in s.sorted(by: { $0.0 < $1.0 }) { if let l = o.last, r.0 <= l.1 { o[o.count - 1].1 = max(l.1, r.1) } else { o.append(r) } }
            return o
        }
        func minus(_ s: [(Double, Double)], _ c: [(Double, Double)]) -> [(Double, Double)] {
            var o: [(Double, Double)] = [], i = 0
            for r in s {
                var at = r.0
                while i > 0, c[i - 1].1 > at { i -= 1 }
                while i < c.count, c[i].1 <= at { i += 1 }
                while i < c.count, c[i].0 < r.1 { if c[i].0 > at { o.append((at, c[i].0)) }; at = max(at, c[i].1); if at >= r.1 { break }; i += 1 }
                if at < r.1 { o.append((at, r.1)) }
            }
            return o
        }
        for k in 0..<rows {
            if k & 63 == 0, isStopped() { return nil }
            if !begin[k].isEmpty {
                for i in begin[k] { var l = pool[i]; if case .poly(let p) = l.shape { l.cuts = cut(p, l.from, l.to) }; live.append(l) }
                live.sort { $0.op < $1.op }
            }
            // In the order of the file: dark adds, clear takes away
            var here: [(Double, Double)] = [], pack: [(Double, Double)] = [], isDark = true
            func close() { if isDark { here = merged(here + pack) } else { here = minus(here, merged(pack)) }; pack.removeAll(keepingCapacity: true) }
            for l in live { let d = g.ops[l.op].isDark; if d != isDark { close(); isDark = d }; span(l, k, &pack) }
            close()
            let before = Int(start[start.count - 1]), first = start.count > 1 ? Int(start[start.count - 2]) : before
            var j = first
            for r in here {
                let n = Run(x0: Int32(r.0.rounded(.up)), x1: Int32(r.1.rounded(.down)), id: Int32(up.count))
                guard n.x0 <= n.x1 else { continue }
                up.append(n.id)
                while j < before, runs[j].x1 < n.x0 { j += 1 }
                var q = j
                while q < before, runs[q].x0 <= n.x1 { join(Int(runs[q].id), Int(n.id)); q += 1 }
                runs.append(n)
            }
            start.append(Int32(runs.count))
            live.removeAll { $0.to <= k }
        }
        for i in up.indices { up[i] = Int32(root(i)) }
        count = Set(up).count
    }
    private mutating func root(_ i: Int) -> Int { var i = i; while up[i] != i { up[i] = up[Int(up[i])]; i = Int(up[i]) }; return i }
    private mutating func join(_ a: Int, _ b: Int) { let a = root(a), b = root(b); if a != b { up[max(a, b)] = Int32(min(a, b)) } }

    /// The number of the piece of copper at this place.
    public func piece(at p: Pt) -> Int? {
        let k = (p.y - y0) / step
        guard p.y >= y0, k + 1 < start.count else { return nil }
        var lo = Int(start[k]), hi = Int(start[k + 1])
        while lo < hi { let m = (lo + hi) / 2; if Int(runs[m].x1) < p.x { lo = m + 1 } else { hi = m } }
        return lo < Int(start[k + 1]) && Int(runs[lo].x0) <= p.x ? Int(up[Int(runs[lo].id)]) : nil
    }
}
