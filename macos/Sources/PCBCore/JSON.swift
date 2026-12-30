import Foundation

/// A small, strict reader for JSON: numbers come out exactly, a name twice is an error, and nothing can be nested without end.
enum JSON {
    case object([String: JSON]), list([JSON]), text(String), number(Double), bool(Bool), null
    struct Bad: Error {}
    static let deepest = 32

    static func read(_ data: Data) throws(Bad) -> JSON {
        do { return try data.withUnsafeBytes { raw in var r = Reader(raw.bindMemory(to: UInt8.self)); let v = try r.value(0); r.space(); guard r.i == r.b.count else { throw Bad() }; return v } } catch { throw Bad() }
    }
    private struct Reader {
        let b: UnsafeBufferPointer<UInt8>
        var i = 0
        init(_ b: UnsafeBufferPointer<UInt8>) { self.b = b }
        mutating func space() { while i < b.count, b[i] == 32 || b[i] == 10 || b[i] == 13 || b[i] == 9 { i += 1 } }
        mutating func take(_ c: UInt8) throws(Bad) { guard i < b.count, b[i] == c else { throw Bad() }; i += 1 }
        mutating func word(_ w: StaticString, _ v: JSON) throws(Bad) -> JSON {
            guard i + w.utf8CodeUnitCount <= b.count, memcmp(b.baseAddress! + i, w.utf8Start, w.utf8CodeUnitCount) == 0 else { throw Bad() }
            i += w.utf8CodeUnitCount
            return v
        }
        mutating func value(_ depth: Int) throws(Bad) -> JSON {
            space()
            guard i < b.count, depth <= JSON.deepest else { throw Bad() }
            switch b[i] {
            case UInt8(ascii: "{"):
                i += 1
                var all: [String: JSON] = [:]
                space()
                if i < b.count, b[i] == UInt8(ascii: "}") { i += 1; return .object(all) }
                while true {
                    space()
                    let k = try text()
                    space()
                    try take(UInt8(ascii: ":"))
                    guard all.updateValue(try value(depth + 1), forKey: k) == nil else { throw Bad() }
                    space()
                    if i < b.count, b[i] == UInt8(ascii: ",") { i += 1; continue }
                    try take(UInt8(ascii: "}"))
                    return .object(all)
                }
            case UInt8(ascii: "["):
                i += 1
                var all: [JSON] = []
                space()
                if i < b.count, b[i] == UInt8(ascii: "]") { i += 1; return .list(all) }
                while true {
                    all.append(try value(depth + 1))
                    space()
                    if i < b.count, b[i] == UInt8(ascii: ",") { i += 1; continue }
                    try take(UInt8(ascii: "]"))
                    return .list(all)
                }
            case UInt8(ascii: "\""): return .text(try text())
            case UInt8(ascii: "t"): return try word("true", .bool(true))
            case UInt8(ascii: "f"): return try word("false", .bool(false))
            case UInt8(ascii: "n"): return try word("null", .null)
            default: return .number(try number())
            }
        }
        mutating func number() throws(Bad) -> Double {
            let s = i
            if i < b.count, b[i] == UInt8(ascii: "-") { i += 1 }
            let first = i
            func digits(_ i: inout Int) -> Int { let s = i; while i < b.count, b[i] >= 48, b[i] <= 57 { i += 1 }; return i - s }
            let whole = digits(&i)
            guard whole > 0, whole == 1 || b[first] != 48 else { throw Bad() }
            if i < b.count, b[i] == UInt8(ascii: ".") { i += 1; guard digits(&i) > 0 else { throw Bad() } }
            if i < b.count, b[i] | 32 == UInt8(ascii: "e") { i += 1; if i < b.count, b[i] == UInt8(ascii: "+") || b[i] == UInt8(ascii: "-") { i += 1 }; guard digits(&i) > 0 else { throw Bad() } }
            guard i - s <= 400, let d = Double(String(decoding: b[s..<i], as: UTF8.self)), d.isFinite else { throw Bad() }
            return d
        }
        mutating func text() throws(Bad) -> String {
            try take(UInt8(ascii: "\""))
            var out: [UInt8] = [], s = i
            while true {
                guard i < b.count, b[i] >= 32 else { throw Bad() }
                if b[i] == UInt8(ascii: "\"") { out += b[s..<i]; i += 1; break }
                guard b[i] == UInt8(ascii: "\\") else { i += 1; continue }
                out += b[s..<i]
                i += 1
                guard i < b.count else { throw Bad() }
                switch b[i] {
                case UInt8(ascii: "n"): out.append(10)
                case UInt8(ascii: "t"): out.append(9)
                case UInt8(ascii: "r"): out.append(13)
                case UInt8(ascii: "b"): out.append(8)
                case UInt8(ascii: "f"): out.append(12)
                case UInt8(ascii: "\""), UInt8(ascii: "\\"), UInt8(ascii: "/"): out.append(b[i])
                case UInt8(ascii: "u"):
                    var u = try hex()
                    if u >> 10 == 0x36 { guard i + 2 < b.count, b[i + 1] == UInt8(ascii: "\\"), b[i + 2] == UInt8(ascii: "u") else { throw Bad() }; i += 2; let l = try hex(); guard l >> 10 == 0x37 else { throw Bad() }; u = 0x10000 + (u & 0x3FF) << 10 + l & 0x3FF }
                    guard let c = UnicodeScalar(u) else { throw Bad() }
                    out += Array(String(Character(c)).utf8)
                default: throw Bad()
                }
                i += 1
                s = i
            }
            guard let t = String(bytes: out, encoding: .utf8) else { throw Bad() }
            return t
        }
        /// i stands on the u, and afterwards on the last digit.
        mutating func hex() throws(Bad) -> UInt32 {
            guard i + 4 < b.count, let v = UInt32(String(decoding: b[i + 1...i + 4], as: UTF8.self), radix: 16) else { throw Bad() }
            i += 4
            return v
        }
    }

    static func quote(_ s: String) -> String {
        var out = "\""
        for u in s.unicodeScalars {
            switch u {
            case "\"": out += "\\\""
            case "\\": out += "\\\\"
            case "\n": out += "\\n"
            case _ where u.value < 0x20 || u.value == 0x7F || u.value == 0x2028 || u.value == 0x2029: out += String(format: "\\u%04x", u.value)
            default: out.unicodeScalars.append(u)
            }
        }
        return out + "\""
    }
}
