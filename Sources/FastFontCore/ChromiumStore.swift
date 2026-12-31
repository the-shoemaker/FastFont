import Foundation

/// Reads what an Electron app keeps in Chromium's IndexedDB, without Chromium. Only reads, and only what it understands.
/// Always give it a copy of the folder: the app it belongs to may be writing at the same time.
public enum ChromiumStore {
    /// A value as JavaScript had it. Dates are numbers.
    public indirect enum Value: Sendable {
        case none, bool(Bool), number(Double), text(String), list([Value]), object([String: Value])
        public subscript(_ key: String) -> Value { if case .object(let o) = self { o[key] ?? .none } else { .none } }
        public var string: String? { if case .text(let s) = self { s } else { nil } }
        public var double: Double? { if case .number(let n) = self { n } else { nil } }
        public var isTrue: Bool { if case .bool(true) = self { true } else { false } }
        public var items: [Value] { switch self { case .list(let l): l; case .object(let o): Array(o.values); default: [] } }
        public var fields: [String: Value] { if case .object(let o) = self { o } else { [:] } }
    }

    /// Everything with a name as its key. `folder` holds the folders ending in `.indexeddb.leveldb` and `.indexeddb.blob`.
    public static func read(_ folder: URL) throws -> [String: Value] {
        let fm = FileManager.default
        guard let base = try fm.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil).first(where: { $0.lastPathComponent.hasSuffix(".indexeddb.leveldb") }) else { throw CocoaError(.fileReadNoSuchFile) }
        let blobs = base.deletingPathExtension().appendingPathExtension("blob")
        var newest: [[UInt8]: (UInt64, [UInt8]?)] = [:]
        func take(_ key: [UInt8], _ number: UInt64, _ value: [UInt8]?) { if let old = newest[key], old.0 > number { return }; newest[key] = (number, value) }
        for file in try fm.contentsOfDirectory(at: base, includingPropertiesForKeys: nil) {
            switch file.pathExtension {
            case "log": log([UInt8](try Data(contentsOf: file)), take)
            case "ldb", "sst": table([UInt8](try Data(contentsOf: file)), take)
            default: break
            }
        }
        var values: [String: Value] = [:], links: [[UInt8]: [UInt8]] = [:]
        for (key, (_, value)) in newest where key.count > 4 { if let value, let p = Prefix(key), p.index == 3 { links[p.same + p.rest] = value } }
        for (key, (_, value)) in newest {
            guard let value, let p = Prefix(key), p.index == 1, let name = p.name else { continue }
            var r = Reader(value); _ = r.varint()
            var bytes = Array(value[min(r.at, value.count)...])
            // Large ones lie in a file of their own.
            if bytes.starts(with: [0xff, 0x11, 0x01]) {
                guard let link = links[p.same + p.rest], let number = blob(link) else { continue }
                let file = blobs.appendingPathComponent(String(p.base, radix: 16)).appendingPathComponent(hex(number >> 8 & 0xff, 2)).appendingPathComponent(String(number, radix: 16))
                guard let data = try? Data(contentsOf: file) else { continue }
                bytes = [UInt8](data)
            }
            if bytes.starts(with: [0xff, 0x11, 0x02]) { guard let b = Snappy.unpack(bytes[3...]) else { continue }; bytes = b }
            var script = Script(bytes)
            if let v = script.all() { values[name] = v }
        }
        return values
    }
    private static func hex(_ n: Int, _ digits: Int) -> String { let s = String(n, radix: 16); return String(repeating: "0", count: max(0, digits - s.count)) + s }
    /// The first file belonging to a value: kind, number, type, size.
    private static func blob(_ link: [UInt8]) -> Int? { var r = Reader(link); guard r.byte() != nil else { return nil }; return r.varint() }

    // MARK: Keys

    private struct Prefix {
        let base: Int, store: Int, index: Int, rest: [UInt8]
        init?(_ key: [UInt8]) {
            guard let first = key.first else { return nil }
            let a = Int(first >> 5 & 7) + 1, b = Int(first >> 2 & 7) + 1, c = Int(first & 3) + 1
            guard key.count >= 1 + a + b + c else { return nil }
            func number(_ from: Int, _ n: Int) -> Int { (0..<min(n, 7)).reduce(0) { $0 | Int(key[from + $1]) << (8 * $1) } }
            base = number(1, a); store = number(1 + a, b); index = number(1 + a + b, c); rest = Array(key[(1 + a + b + c)...])
        }
        var same: [UInt8] { Array("\(base)/\(store)/".utf8) }
        /// Only keys that are a text.
        var name: String? {
            guard base > 0, store > 0, rest.first == 1 else { return nil }
            var r = Reader(rest); _ = r.byte()
            guard let n = r.varint(), n >= 0, r.at + n * 2 <= rest.count else { return nil }
            return String(decoding: (0..<n).map { UInt16(rest[r.at + $0 * 2]) << 8 | UInt16(rest[r.at + $0 * 2 + 1]) }, as: UTF16.self)
        }
    }

    // MARK: LevelDB

    private static func log(_ d: [UInt8], _ take: ([UInt8], UInt64, [UInt8]?) -> Void) {
        var at = 0, whole: [UInt8] = []
        while at + 7 <= d.count {
            let left = 32768 - at % 32768
            if left < 7 { at += left; continue }
            let n = Int(d[at + 4]) | Int(d[at + 5]) << 8, kind = d[at + 6]
            guard kind != 0 || n != 0 else { at += left; continue }
            guard at + 7 + n <= d.count else { return }
            let part = d[(at + 7)..<(at + 7 + n)]; at += 7 + n
            switch kind { case 1: batch(Array(part), take); whole = []; case 2: whole = Array(part); case 3: whole += part; case 4: batch(whole + part, take); whole = []; default: break }
        }
    }
    private static func batch(_ d: [UInt8], _ take: ([UInt8], UInt64, [UInt8]?) -> Void) {
        guard d.count >= 12 else { return }
        var number = (0..<8).reduce(UInt64(0)) { $0 | UInt64(d[$1]) << (8 * UInt64($1)) }, r = Reader(d); r.at = 12
        while let kind = r.byte() {
            guard let key = r.lump() else { return }
            if kind == 1 { guard let value = r.lump() else { return }; take(key, number, value) } else { take(key, number, nil) }
            number += 1
        }
    }
    private static func table(_ d: [UInt8], _ take: ([UInt8], UInt64, [UInt8]?) -> Void) {
        guard d.count > 48 else { return }
        var foot = Reader(Array(d[(d.count - 48)...])); _ = foot.varint(); _ = foot.varint()
        guard let at = foot.varint(), let n = foot.varint(), let index = block(d, at, n) else { return }
        for (_, handle) in entries(index) {
            var r = Reader(handle)
            guard let from = r.varint(), let size = r.varint(), let part = block(d, from, size) else { continue }
            for (key, value) in entries(part) where key.count >= 8 {
                let tail = key.suffix(8).reversed().reduce(UInt64(0)) { $0 << 8 | UInt64($1) }
                take(Array(key.dropLast(8)), tail >> 8, tail & 0xff == 1 ? value : nil)
            }
        }
    }
    private static func block(_ d: [UInt8], _ at: Int, _ n: Int) -> [UInt8]? {
        guard at >= 0, n >= 0, at <= d.count, n < d.count - at else { return nil }
        switch d[at + n] { case 0: return Array(d[at..<(at + n)]); case 1: return Snappy.unpack(d[at..<(at + n)]); default: return nil }
    }
    private static func entries(_ b: [UInt8]) -> [([UInt8], [UInt8])] {
        guard b.count >= 4 else { return [] }
        let restarts = (0..<4).reduce(0) { $0 | Int(b[b.count - 4 + $1]) << (8 * $1) }, end = b.count - 4 - restarts * 4
        guard end >= 0 else { return [] }
        var r = Reader(b), key: [UInt8] = [], all: [([UInt8], [UInt8])] = []
        while r.at < end {
            guard let same = r.varint(), let more = r.varint(), let size = r.varint(), same <= key.count, let tail = r.take(more), let value = r.take(size) else { break }
            key = Array(key.prefix(same)) + tail; all.append((key, value))
        }
        return all
    }

    struct Reader {
        let d: [UInt8]; var at = 0
        init(_ d: [UInt8]) { self.d = d }
        mutating func byte() -> UInt8? { guard at < d.count else { return nil }; defer { at += 1 }; return d[at] }
        mutating func varint() -> Int? {
            var v: UInt64 = 0, shift: UInt64 = 0
            while let b = byte() { v |= UInt64(b & 0x7f) << shift; if b & 0x80 == 0 { return Int(exactly: v) }; shift += 7; if shift > 63 { return nil } }
            return nil
        }
        mutating func take(_ n: Int) -> [UInt8]? { guard n >= 0, n <= d.count - at else { return nil }; defer { at += n }; return Array(d[at..<(at + n)]) }
        mutating func lump() -> [UInt8]? { varint().flatMap { take($0) } }
    }

    // MARK: V8

    private struct Script {
        var r: Reader, known: [Value] = [], depth = 0
        init(_ d: [UInt8]) { r = Reader(d) }
        mutating func all() -> Value? {
            // Blink's own version comes first, since version 21 with the place of a trailer, and then V8's.
            guard r.byte() == 0xff, let version = r.varint() else { return nil }
            if version >= 21, r.at < r.d.count, r.d[r.at] == 0xfe { r.at += 13 }
            if r.at < r.d.count, r.d[r.at] == 0xff { r.at += 1; _ = r.varint() }
            return value()
        }
        /// Objects are numbered in the order they begin.
        private mutating func keep() -> Int { known.append(.none); return known.count - 1 }
        mutating func value() -> Value? {
            depth += 1; defer { depth -= 1 }
            guard depth < 200 else { return nil }
            while r.at < r.d.count, r.d[r.at] == 0 { r.at += 1 }
            guard let tag = r.byte() else { return nil }
            switch UnicodeScalar(tag) {
            case "_", "0", "-": return Value.none
            case "T", "y": if tag == UInt8(ascii: "y") { _ = keep() }; return .bool(true)
            case "F", "x": if tag == UInt8(ascii: "x") { _ = keep() }; return .bool(false)
            case "I": return r.varint().map { .number(Double($0 >> 1 ^ -($0 & 1))) }
            case "U": return r.varint().map { .number(Double($0)) }
            case "N": return double().map(Value.number)
            case "D", "n": _ = keep(); return double().map(Value.number)
            case "\"": return r.lump().map { .text(String(String.UnicodeScalarView($0.map { UnicodeScalar($0) }))) }
            case "S": return r.lump().map { .text(String(decoding: $0, as: UTF8.self)) }
            case "c": return r.lump().map { b in .text(String(decoding: stride(from: 0, to: b.count - 1, by: 2).map { UInt16(b[$0]) | UInt16(b[$0 + 1]) << 8 }, as: UTF16.self)) }
            case "s": _ = keep(); return value()
            case "^": return r.varint().flatMap { known.indices.contains($0) ? known[$0] : nil }
            case "o": let id = keep(); guard let o = object(until: "{") else { return nil }; _ = r.varint(); known[id] = .object(o); return known[id]
            case "A":
                let id = keep(); guard let n = r.varint(), n <= r.d.count else { return nil }
                var list: [Value] = []; list.reserveCapacity(n)
                for _ in 0..<n { guard let v = value() else { return nil }; list.append(v) }
                guard object(until: "$") != nil else { return nil }
                _ = r.varint(); _ = r.varint(); known[id] = .list(list); return known[id]
            case "a":
                let id = keep(); _ = r.varint(); guard let o = object(until: "@") else { return nil }
                _ = r.varint(); _ = r.varint(); known[id] = .list(o.compactMap { k, v in Int(k).map { ($0, v) } }.sorted { $0.0 < $1.0 }.map(\.1)); return known[id]
            case ";":
                let id = keep(); var o: [String: Value] = [:]
                while let next = peek(), next != UInt8(ascii: ":") { guard let k = value(), let v = value() else { return nil }; o[Self.name(k)] = v }
                _ = r.byte(); _ = r.varint(); known[id] = .object(o); return known[id]
            case "'":
                let id = keep(); var l: [Value] = []
                while let next = peek(), next != UInt8(ascii: ",") { guard let v = value() else { return nil }; l.append(v) }
                _ = r.byte(); _ = r.varint(); known[id] = .list(l); return known[id]
            default: return nil
            }
        }
        private mutating func peek() -> UInt8? { while r.at < r.d.count, r.d[r.at] == 0 { r.at += 1 }; return r.at < r.d.count ? r.d[r.at] : nil }
        private static func name(_ v: Value) -> String { switch v { case .text(let s): s; case .number(let n): n == n.rounded() && abs(n) < 1e15 ? String(Int(n)) : String(n); default: "" } }
        private mutating func object(until end: UnicodeScalar) -> [String: Value]? {
            var o: [String: Value] = [:]
            while let next = peek() {
                if next == UInt8(ascii: end) { r.at += 1; return o }
                guard let key = value(), let v = value() else { return nil }
                o[Self.name(key)] = v
            }
            return nil
        }
        private mutating func double() -> Double? { r.take(8).map { b in Double(bitPattern: (0..<8).reduce(UInt64(0)) { $0 | UInt64(b[$1]) << (8 * UInt64($1)) }) } }
    }
}

enum Snappy {
    static func unpack(_ packed: ArraySlice<UInt8>) -> [UInt8]? {
        var r = ChromiumStore.Reader(Array(packed))
        guard let size = r.varint(), size < 1 << 30 else { return nil }
        var out: [UInt8] = []; out.reserveCapacity(size)
        while let tag = r.byte() {
            func number(_ n: Int) -> Int? { r.take(n).map { b in b.indices.reduce(0) { $0 | Int(b[$1]) << (8 * $1) } } }
            var length: Int, back: Int
            switch tag & 3 {
            case 0:
                length = Int(tag >> 2)
                if length >= 60 { guard let n = number(length - 59) else { return nil }; length = n }
                guard let plain = r.take(length + 1) else { return nil }
                out += plain; continue
            case 1: guard let low = r.byte() else { return nil }; length = Int(tag >> 2 & 7) + 4; back = Int(tag >> 5) << 8 | Int(low)
            case 2: guard let n = number(2) else { return nil }; length = Int(tag >> 2) + 1; back = n
            default: guard let n = number(4) else { return nil }; length = Int(tag >> 2) + 1; back = n
            }
            guard back > 0, back <= out.count, out.count + length <= size else { return nil }
            for _ in 0..<length { out.append(out[out.count - back]) }
        }
        return out.count == size ? out : nil
    }
}
