import Compression
import Foundation

/// A plain ZIP, written and read here.
public enum Zip {
    static let table: [UInt32] = (0..<256).map { i in (0..<8).reduce(UInt32(i)) { c, _ in c & 1 == 1 ? 0xEDB8_8320 ^ (c >> 1) : c >> 1 } }
    static func crc(_ d: Data) -> UInt32 { ~d.reduce(~UInt32(0)) { table[Int(($0 ^ UInt32($1)) & 255)] ^ ($0 >> 8) } }
    private static func code(_ d: Data, _ op: compression_stream_operation, room: Int) -> Data? {
        guard !d.isEmpty else { return Data() }
        var out = Data(count: room)
        let n = out.withUnsafeMutableBytes { o in d.withUnsafeBytes { i in
            op == COMPRESSION_STREAM_ENCODE ? compression_encode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, room, i.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB) : compression_decode_buffer(o.bindMemory(to: UInt8.self).baseAddress!, room, i.bindMemory(to: UInt8.self).baseAddress!, d.count, nil, COMPRESSION_ZLIB)
        } }
        return n > 0 ? out.prefix(n) : nil
    }
    public static func write(_ files: [(name: String, data: Data)]) -> Data {
        var out = Data(), list = Data()
        func put(_ d: inout Data, _ v: Int, _ n: Int) { for k in 0..<n { d.append(UInt8(v >> (8 * k) & 255)) } }
        for f in files {
            let small = code(f.data, COMPRESSION_STREAM_ENCODE, room: f.data.count + 64), isSmall = (small?.count ?? .max) < f.data.count, d = isSmall ? small! : f.data, name = Data(f.name.utf8), start = out.count
            var h = Data()
            // Names are UTF-8; the date is 1 January 1980: the time of writing stands in the files
            put(&h, 20, 2); put(&h, 0x800, 2); put(&h, isSmall ? 8 : 0, 2); put(&h, 0, 2); put(&h, 0x21, 2); put(&h, Int(crc(f.data)), 4); put(&h, d.count, 4); put(&h, f.data.count, 4); put(&h, name.count, 2); put(&h, 0, 2)
            put(&out, 0x0403_4B50, 4); out += h; out += name; out += d
            put(&list, 0x0201_4B50, 4); put(&list, 20, 2); list += h; put(&list, 0, 2); put(&list, 0, 2); put(&list, 0, 2); put(&list, 0, 4); put(&list, start, 4); list += name
        }
        let at = out.count
        out += list
        put(&out, 0x0605_4B50, 4); put(&out, 0, 4); put(&out, files.count, 2); put(&out, files.count, 2); put(&out, list.count, 4); put(&out, at, 4); put(&out, 0, 2)
        return out
    }
    /// Only what `write` makes. Nil when anything is not as it should be.
    public static func read(_ z: Data) -> [(name: String, data: Data)]? {
        let z = [UInt8](z)
        func get(_ i: Int, _ n: Int) -> Int? { i >= 0 && i + n <= z.count ? (0..<n).reduce(0) { $0 | Int(z[i + $1]) << (8 * $1) } : nil }
        let end = z.count - 22
        guard get(end, 4) == 0x0605_4B50, let n = get(end + 10, 2), n < 1000, var at = get(end + 16, 4) else { return nil }
        var out: [(String, Data)] = []
        for _ in 0..<n {
            guard get(at, 4) == 0x0201_4B50, let kind = get(at + 10, 2), let sum = get(at + 16, 4), let packed = get(at + 20, 4), let size = get(at + 24, 4), let long = get(at + 28, 2), let start = get(at + 42, 4), get(start, 4) == 0x0403_4B50, get(start + 26, 2) == long,
                  size <= 512 << 20, start + 30 + long + packed <= z.count, at + 46 + long <= z.count, let name = String(bytes: z[(at + 46)..<(at + 46 + long)], encoding: .utf8) else { return nil }
            let raw = Data(z[(start + 30 + long)..<(start + 30 + long + packed)])
            guard let d = kind == 0 ? raw : kind == 8 ? code(raw, COMPRESSION_STREAM_DECODE, room: size + 1) : nil, d.count == size, Int(crc(Data(d))) == sum else { return nil }
            out.append((name, Data(d)))
            at += 46 + long
        }
        return out
    }
}
