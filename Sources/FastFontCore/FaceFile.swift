import Foundation
import Synchronization

/// The library's fonts in one compact file: every text once, then a short record for each style.
/// It is mapped, not loaded, so licences and descriptions take no memory until somebody looks at them.
final class FaceFile: Sendable {
    static let magic: UInt32 = 0x46_46_4C_33 // "FFL3"
    private let data: Data
    private let count: Int, pool: Int, offsets: Int, records: Int, faceCount: Int

    /// Thousands of styles share the same few licences, so each is read once.
    private let licences = Mutex<[UInt64: FontLicence?]>([:])

    enum Problem: Error { case unreadable }

    init(_ data: Data) throws {
        self.data = data
        guard data.count >= 24, data.load(0) == Self.magic else { throw Problem.unreadable }
        faceCount = Int(data.load(4)); count = Int(data.load(8)); let poolSize = Int(data.load(12)); let recordSize = Int(data.load(16))
        offsets = 24; pool = offsets + (count + 1) * 4; records = pool + poolSize
        guard data.count == records + recordSize, Int(data.load(offsets + count * 4)) == poolSize else { throw Problem.unreadable }
    }

    private func bytes<T>(_ index: UInt32, _ use: (UnsafeRawBufferPointer) -> T) -> T? {
        let i = Int(index)
        guard i < count else { return nil }
        let from = Int(data.load(offsets + i * 4)), to = Int(data.load(offsets + i * 4 + 4))
        guard from <= to, pool + to <= records else { return nil }
        return data.withUnsafeBytes { use(UnsafeRawBufferPointer(rebasing: $0[(pool + from)..<(pool + to)])) }
    }
    private func string(_ index: UInt32) -> String { bytes(index) { String(decoding: $0, as: UTF8.self) } ?? "" }

    func texts(_ at: Int) -> FontTexts {
        var texts = FontTexts()
        for (i, field) in FontTexts.fields.enumerated() where at + i * 4 + 4 <= data.count {
            let index = data.load(at + i * 4)
            if index != .max { texts[keyPath: field] = string(index) }
        }
        return texts
    }

    func licence(_ at: Int) -> FontLicence? {
        func index(_ field: WritableKeyPath<FontTexts, String?> & Sendable) -> UInt32 { let i = at + FontTexts.fields.firstIndex { $0 == field }! * 4; return i + 4 <= data.count ? data.load(i) : .max }
        func words(_ i: UInt32) -> String? { i == .max ? nil : string(i) }
        func once(_ key: UInt64, _ read: () -> FontLicence?) -> FontLicence? {
            if let known = licences.withLock({ $0[key] }) { return known }
            let new = read(); licences.withLock { $0[key] = .some(new) }
            return new
        }
        let text = index(\.license), link = index(\.licenseURL), rights = index(\.copyright)
        let said = text == .max && link == .max ? nil : once(UInt64(text) << 32 | UInt64(link)) { FontLicence.read(words(text), link: words(link)) }
        if let said, said != .own { return said }
        // Some only name their licence in the copyright.
        let more = rights == .max ? nil : once(UInt64(rights) | 1 << 63) { FontLicence.read(nil, link: nil, copyright: words(rights)) }
        return more == .open ? .open : said ?? more
    }

    func faces() throws -> [FontFace] {
        // Texts many styles share, such as a family's name, are made once.
        var made = [String?](repeating: nil, count: count)
        func text(_ i: UInt32) -> String {
            guard Int(i) < count else { return "" }
            if let ready = made[Int(i)] { return ready }
            let new = string(i); made[Int(i)] = new
            return new
        }
        var lists: [UInt32: [String]] = [:]
        func list(_ i: UInt32) -> [String] {
            if let ready = lists[i] { return ready }
            let new = text(i).split(separator: "\u{1}").map(String.init); lists[i] = new
            return new
        }
        var sources: [UInt32: UUID] = [:]
        var at = records, result: [FontFace] = []
        result.reserveCapacity(faceCount)
        func next() throws -> UInt32 { guard at + 4 <= data.count else { throw Problem.unreadable }; defer { at += 4 }; return data.load(at) }
        func double() throws -> Double { let low = UInt64(try next()), high = UInt64(try next()); return Double(bitPattern: high << 32 | low) }
        for _ in 0..<faceCount {
            let s = try next()
            if sources[s] == nil { guard let id = UUID(uuidString: text(s)) else { throw Problem.unreadable }; sources[s] = id }
            let root = text(try next()), relative = text(try next()), index = Int(try next()), family = text(try next()), style = text(try next()), full = text(try next()), ps = try next()
            let format = text(try next()), flags = try next(), glyphs = Int(try next()), tables = list(try next()), scripts = list(try next()), axes = try next()
            let familyKey = text(try next()), styleKey = text(try next()), search = try next()
            let added = try double(), size = Int64(try double()), modified = try double()
            let textsAt = at
            at += FontTexts.fields.count * 4
            guard at <= data.count else { throw Problem.unreadable }
            result.append(FontFace(source: sources[s]!, path: root + relative, relativePath: relative, faceIndex: index, family: family, style: style, fullName: full, postScriptName: ps == .max ? nil : text(ps), format: format,
                                   isVariable: flags & 1 == 1, glyphCount: glyphs, health: FontHealth(code: Int(flags >> 1 & 3)), tables: tables, scripts: scripts, axes: axes == .max ? [] : Self.axes(text(axes)),
                                   added: added == 0 ? nil : Date(timeIntervalSinceReferenceDate: added), size: size, modified: modified, texts: .stored(self, textsAt),
                                   fast: (StyleTraits(rawValue: UInt8(flags >> 8 & 0xff)), Int(flags >> 16), familyKey, styleKey, bytes(search) { Array($0) } ?? [])))
        }
        return result
    }

    static func write(_ faces: [FontFace]) -> Data {
        var known: [String: UInt32] = [:], offsets: [UInt32] = [0], pool = Data(), records = Data()
        pool.reserveCapacity(faces.count * 300); records.reserveCapacity(faces.count * 128)
        func add(_ bytes: some Collection<UInt8>) -> UInt32 { pool.append(contentsOf: bytes); offsets.append(UInt32(pool.count)); return UInt32(offsets.count - 2) }
        func text(_ s: String) -> UInt32 { if let i = known[s] { return i }; let i = add(s.utf8); known[s] = i; return i }
        func put(_ v: UInt32) { withUnsafeBytes(of: v.littleEndian) { records.append(contentsOf: $0) } }
        func put(_ v: Double) { put(UInt32(truncatingIfNeeded: v.bitPattern)); put(UInt32(v.bitPattern >> 32)) }
        for f in faces {
            put(text(f.sourceID.uuidString)); put(text(String(f.path.dropLast(f.relativePath.count)))); put(text(f.relativePath)); put(UInt32(f.faceIndex)); put(text(f.family)); put(text(f.style)); put(text(f.fullName))
            put(f.postScriptName.map(text) ?? .max); put(text(f.format))
            put((f.isVariable ? 1 : 0) | UInt32(f.health.code) << 1 | UInt32(f.traits.rawValue) << 8 | UInt32(f.weight) << 16)
            put(UInt32(f.glyphCount)); put(text(f.tables.joined(separator: "\u{1}"))); put(text(f.scripts.joined(separator: "\u{1}")))
            put(f.axes.isEmpty ? .max : text(f.axes.map { "\($0.name)\u{2}\($0.identifier)\u{2}\($0.minimum)\u{2}\($0.maximum)\u{2}\($0.defaultValue)" }.joined(separator: "\u{1}")))
            put(text(f.familyKey)); put(text(f.styleKey)); put(add(f.search))
            put(f.added?.timeIntervalSinceReferenceDate ?? 0); put(Double(f.size)); put(f.modified)
            let t = f.details
            for field in FontTexts.fields { put(t[keyPath: field].map(text) ?? .max) }
        }
        var file = Data()
        for v in [Self.magic, UInt32(faces.count), UInt32(offsets.count - 1), UInt32(pool.count), UInt32(records.count), 0] { withUnsafeBytes(of: v.littleEndian) { file.append(contentsOf: $0) } }
        offsets.withUnsafeBytes { file.append(contentsOf: $0) }
        file.append(pool); file.append(records)
        return file
    }

    private static func axes(_ text: String) -> [FontAxisMetadata] {
        text.split(separator: "\u{1}").compactMap { one in
            let p = one.split(separator: "\u{2}", omittingEmptySubsequences: false)
            guard p.count == 5, let id = Int(p[1]), let low = Double(p[2]), let high = Double(p[3]), let usual = Double(p[4]) else { return nil }
            return FontAxisMetadata(name: String(p[0]), identifier: id, minimum: low, maximum: high, defaultValue: usual)
        }
    }
}

private extension Data {
    func load(_ at: Int) -> UInt32 { withUnsafeBytes { UInt32(littleEndian: $0.loadUnaligned(fromByteOffset: at, as: UInt32.self)) } }
}

extension FontHealth {
    var code: Int { switch self { case .valid: 0; case .warning: 1; case .broken: 2; case .missing: 3 } }
    init(code: Int) { self = [.valid, .warning, .broken, .missing][code] }
}
