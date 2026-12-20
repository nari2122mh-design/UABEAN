import Foundation

enum BundleError: LocalizedError {
    case truncated(String)
    case corrupt(String)
    case unsupported(String)

    var errorDescription: String? {
        switch self {
        case .truncated(let m): return "Fichier tronqué : \(m)"
        case .corrupt(let m): return "Bundle corrompu : \(m)"
        case .unsupported(let m): return "Non supporté en v1 : \(m)"
        }
    }
}

/// Lecteur big-endian (format UnityFS) avec vérification systématique des bornes.
struct ByteReader {
    let bytes: [UInt8]
    var pos: Int = 0

    init(_ data: Data) { bytes = [UInt8](data) }
    init(bytes: [UInt8]) { self.bytes = bytes }

    var count: Int { bytes.count }

    func require(_ n: Int, _ what: String) throws {
        if n < 0 || pos < 0 || pos + n > bytes.count {
            throw BundleError.truncated("\(what) — demande \(n) octets à \(pos), fichier \(bytes.count) octets")
        }
    }

    mutating func align(_ a: Int) {
        if a > 0 { pos = ((pos + a - 1) / a) * a }
    }

    mutating func readBytes(_ n: Int) throws -> [UInt8] {
        try require(n, "readBytes")
        defer { pos += n }
        if n == 0 { return [] }
        return Array(bytes[pos..<(pos + n)])
    }

    mutating func readU8() throws -> UInt8 { try readBytes(1)[0] }

    mutating func readU16BE() throws -> UInt16 {
        let b = try readBytes(2)
        return (UInt16(b[0]) << 8) | UInt16(b[1])
    }

    mutating func readU32BE() throws -> UInt32 {
        let b = try readBytes(4)
        return (UInt32(b[0]) << 24) | (UInt32(b[1]) << 16) | (UInt32(b[2]) << 8) | UInt32(b[3])
    }

    mutating func readI32BE() throws -> Int32 { Int32(bitPattern: try readU32BE()) }

    mutating func readU64BE() throws -> UInt64 {
        let b = try readBytes(8)
        var v: UInt64 = 0
        for x in b { v = (v << 8) | UInt64(x) }
        return v
    }

    mutating func readI64BE() throws -> Int64 { Int64(bitPattern: try readU64BE()) }

    mutating func readCString() throws -> String {
        var end = pos
        while end < bytes.count, bytes[end] != 0 { end += 1 }
        if end >= bytes.count { throw BundleError.truncated("chaîne C sans terminateur nul") }
        let slice = Array(bytes[pos..<end])
        pos = end + 1
        return String(bytes: slice, encoding: .utf8) ?? String(decoding: slice, as: UTF8.self)
    }
}

struct ByteWriter {
    private(set) var bytes: [UInt8] = []

    mutating func writeBytes(_ b: [UInt8]) { bytes.append(contentsOf: b) }
    mutating func writeU8(_ v: UInt8) { bytes.append(v) }

    mutating func writeU16BE(_ v: UInt16) {
        bytes.append(UInt8((v >> 8) & 0xFF)); bytes.append(UInt8(v & 0xFF))
    }
    mutating func writeU32BE(_ v: UInt32) {
        bytes.append(UInt8((v >> 24) & 0xFF)); bytes.append(UInt8((v >> 16) & 0xFF))
        bytes.append(UInt8((v >> 8) & 0xFF)); bytes.append(UInt8(v & 0xFF))
    }
    mutating func writeI32BE(_ v: Int32) { writeU32BE(UInt32(bitPattern: v)) }
    mutating func writeU64BE(_ v: UInt64) {
        for s in stride(from: 56, through: 0, by: -8) { bytes.append(UInt8((v >> UInt64(s)) & 0xFF)) }
    }
    mutating func writeI64BE(_ v: Int64) { writeU64BE(UInt64(bitPattern: v)) }

    mutating func writeCString(_ s: String) {
        bytes.append(contentsOf: Array(s.utf8)); bytes.append(0)
    }
    mutating func align(_ a: Int) {
        if a <= 0 { return }
        while bytes.count % a != 0 { bytes.append(0) }
    }
    mutating func patchI64BE(at offset: Int, _ v: Int64) {
        let u = UInt64(bitPattern: v)
        for i in 0..<8 {
            bytes[offset + i] = UInt8((u >> UInt64(56 - 8 * i)) & 0xFF)
        }
    }
}

enum EngineVersion {
    /// "2019.4.31f1" -> [2019, 4, 31]
    static func tuple(_ s: String) -> [Int] {
        s.split(separator: ".").map { part in
            var digits = ""
            for ch in part {
                if ch.isNumber { digits.append(ch) } else { break }
            }
            return Int(digits) ?? 0
        }
    }

    static func compare(_ a: [Int], _ b: [Int]) -> Int {
        for i in 0..<max(a.count, b.count) {
            let x = i < a.count ? a[i] : 0
            let y = i < b.count ? b[i] : 0
            if x != y { return x < y ? -1 : 1 }
        }
        return 0
    }

    static func atLeast(_ t: [Int], _ major: Int, _ minor: Int, _ patch: Int) -> Bool {
        compare(t, [major, minor, patch]) >= 0
    }

    /// Même logique qu'UnityPy : nouvel ensemble de flags à partir de 2020.3.34 / 2021.3.2 / 2022.1.1
    static func usesNewArchiveFlags(_ engine: String) -> Bool {
        let t = tuple(engine)
        if t.isEmpty { return false }
        if (t.first ?? 0) > 2020 { return true }
        if (t.first ?? 0) == 2020 { return compare(t, [2020, 3, 34]) >= 0 }
        if (t.first ?? 0) == 2021 { return compare(t, [2021, 3, 2]) >= 0 }
        if (t.first ?? 0) == 2022 { return compare(t, [2022, 1, 1]) >= 0 }
        return false
    }

    static func usesAlignment(version: UInt32, engine: String) -> Bool {
        if version >= 7 { return true }
        let t = tuple(engine)
        return (t.first ?? 0) == 2019 && atLeast(t, 2019, 4, 15)
    }
}
