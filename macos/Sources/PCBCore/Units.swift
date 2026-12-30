import Foundation

/// A millimetre in nanometres. All lengths are whole numbers of nanometres.
public let mm = 1_000_000

public enum Lengths {
    /// Farthest place from the zero point, in every direction.
    public static let farthest = 500 * mm

    /// `1.27`, without zeros at the end. Exact.
    public static func text(_ nm: Int) -> String {
        let a = nm.magnitude, whole = a / 1_000_000, part = a % 1_000_000
        var s = (nm < 0 ? "-" : "") + String(whole)
        if part > 0 {
            var d = String(part)
            d = String(repeating: "0", count: 6 - d.count) + d
            while d.last == "0" { d.removeLast() }
            s += "." + d
        }
        return s
    }
    public enum Read: Equatable, Sendable { case value(Int), empty, bad(String) }
    /// Millimetres, or with `mil` or `in` behind it. A comma is a point. Exact to the nanometre.
    public static func read(_ text: String, in range: ClosedRange<Int> = -farthest...farthest, even: Bool = false) -> Read {
        var s = text.trimmingCharacters(in: .whitespaces).lowercased().replacingOccurrences(of: ",", with: ".").replacingOccurrences(of: "−", with: "-")
        if s.isEmpty { return .empty }
        var unit = 1_000_000
        for (end, u) in [("mil", 25_400), ("mm", 1_000_000), ("µm", 1000), ("um", 1000), ("in", 25_400_000), ("\"", 25_400_000)] where s.hasSuffix(end) {
            unit = u
            s = String(s.dropLast(end.count)).trimmingCharacters(in: .whitespaces)
            break
        }
        guard var v = decimal(s, times: unit) else { return .bad("Write a length, like 0.25 or 10 mil.") }
        if even, v % 2 != 0 { v += v > 0 ? 1 : -1 }
        guard range.contains(v) else { return .bad("Write \(Lengths.text(range.lowerBound)) to \(Lengths.text(range.upperBound)) mm.") }
        return .value(v)
    }
    /// A decimal number times a whole one, rounded to a whole one, without binary fractions in between.
    static func decimal(_ s: String, times unit: Int) -> Int? {
        var digits = Substring(s), minus = false
        if digits.first == "-" || digits.first == "+" { minus = digits.first == "-"; digits = digits.dropFirst() }
        let parts = digits.split(separator: ".", omittingEmptySubsequences: false)
        guard parts.count <= 2, let first = parts.first, first.count <= 9, first.count + (parts.count > 1 ? parts[1].count : 0) > 0, parts.allSatisfy({ $0.utf8.allSatisfy { $0 >= 48 && $0 <= 57 } }) else { return nil }
        let whole = first.isEmpty ? 0 : Int(first)!
        var part = 0, scale = 1
        // Ten digits behind the point are more than a nanometre in inches needs
        for c in (parts.count > 1 ? parts[1] : "").utf8.prefix(10) { part = part * 10 + Int(c - 48); scale *= 10 }
        let v = whole.multipliedReportingOverflow(by: unit)
        guard !v.overflow else { return nil }
        let p = part.multipliedFullWidth(by: unit), q = scale.dividingFullWidth((p.high, p.low)), r = q.quotient + (q.remainder * 2 >= scale ? 1 : 0)
        return minus ? -(v.partialValue + r) : v.partialValue + r
    }

    /// Tenths of a degree, 0 to 3599.
    public static func angle(_ a: Int) -> Int { ((a % 3600) + 3600) % 3600 }
    public static func angleText(_ a: Int) -> String { a % 10 == 0 ? String(a / 10) : "\(a / 10).\(abs(a % 10))" }
}

public enum Texts {
    public static let longest = 2000
    static func isHidden(_ s: Unicode.Scalar) -> Bool {
        switch s.properties.generalCategory {
        case .control, .format, .lineSeparator, .paragraphSeparator, .surrogate, .privateUse: true
        default: s.properties.isDefaultIgnorableCodePoint
        }
    }
    /// One line without signs that nobody sees.
    public static func line(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { !isHidden($0) }.prefix(longest / 4))) }
    /// The same, however long it is.
    static func visible(_ s: String) -> String { String(String.UnicodeScalarView(s.unicodeScalars.filter { !isHidden($0) })) }
    public static func hasHidden(_ s: String) -> Bool { s.unicodeScalars.contains(where: isHidden) }
    /// Two names are the same when these are the same. The long minus of a diagram is the short one.
    public static func key(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping.replacingOccurrences(of: "−", with: "-") }
    /// The same rule as Novrin Schematic has for the names of nets: here the long minus is another sign.
    public static func name(_ s: String) -> String { s.trimmingCharacters(in: .whitespacesAndNewlines).precomposedStringWithCanonicalMapping }
    /// R2 comes before R10.
    public static func before(_ a: String, _ b: String) -> Bool { a.compare(b, options: [.numeric, .caseInsensitive]) == .orderedAscending }
}

/// What went wrong, in words for the user.
public struct Trouble: Error, Equatable, LocalizedError, Sendable {
    public enum Kind: Equatable, Sendable { case damaged, newer, notOurs, changedOutside, gone, disk, slow, refused }
    public let kind: Kind
    public let text: String
    public init(_ kind: Kind, _ text: String) { self.kind = kind; self.text = text }
    public var errorDescription: String? { text }
}
