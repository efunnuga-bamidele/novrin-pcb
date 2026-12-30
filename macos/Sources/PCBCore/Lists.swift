import Foundation

/// Part list and placing list.
enum Lists {
    static func field(_ s: String) -> String {
        var s = Texts.visible(s)
        // A table program must not take a name for a formula
        if let c = s.first, "=@+-\t".contains(c), Double(s.replacingOccurrences(of: ",", with: ".")) == nil { s = "'" + s }
        return s.contains(where: { ",;\"".contains($0) }) ? "\"" + s.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : s
    }
    static func row(_ f: [String]) -> String { f.map(field).joined(separator: ",") + "\r\n" }
    static func parts(_ b: Board) -> String {
        struct Same: Hashable { let value, order, print: String }
        let used = b.parts.filter { !$0.isOff && $0.footprint != nil }, titles = Dictionary(b.footprints.map { ($0.id, $0.title) }) { a, _ in a }
        let groups = Dictionary(grouping: used) { Same(value: $0.value, order: $0.order, print: titles[$0.footprint!] ?? "") }
            .map { ($0.key, $0.value.sorted { Texts.before($0.name, $1.name) }) }.sorted { Texts.before($0.1[0].name, $1.1[0].name) }
        return row(["Designators", "Quantity", "Value", "Footprint", "Order number"]) + groups.map { row([$0.1.map(\.name).joined(separator: " "), String($0.1.count), $0.0.value, $0.0.print, $0.0.order]) }.joined()
    }
    static func places(_ b: Board) -> String {
        let titles = Dictionary(b.footprints.map { ($0.id, $0) }) { a, _ in a }
        var o = row(["Designator", "Value", "Footprint", "Mid X (mm)", "Mid Y (mm)", "Layer", "Rotation seen from top", "Rotation seen from its side", "Mounting"])
        for p in b.parts.sorted(by: { Texts.before($0.name, $1.name) }) where !p.isOff {
            guard let f = p.footprint.flatMap({ titles[$0] }) else { continue }
            o += row([p.name, p.value, f.title, Lengths.text(p.at.x), Lengths.text(p.at.y), p.isBack ? "Bottom" : "Top", Lengths.angleText(p.angle), Lengths.angleText(p.isBack ? Lengths.angle(-p.angle) : p.angle), f.isSMD ? "SMD" : "Through hole"])
        }
        return o
    }
}
