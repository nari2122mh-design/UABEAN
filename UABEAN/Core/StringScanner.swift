import Foundation

struct FoundString: Identifiable {
    enum Encoding: String { case utf8 = "UTF-8", utf16le = "UTF-16LE" }
    var id: String { "\(encoding.rawValue)-\(offset)" }
    var offset: Int
    var byteLength: Int
    var encoding: Encoding
    var text: String
}

/// Extraction des phrases/textes (UTF-8 et UTF-16LE) dans un fichier binaire ou texte.
/// Règle de sécurité binaire : remplacement accepté uniquement à longueur d'octets égale
/// (aucun décalage des offsets internes d'un .assets / serialized file).
enum StringScanner {
    static func scan(_ data: Data, minLength: Int = 4) -> [FoundString] {
        let bytes = [UInt8](data)
        var results: [FoundString] = []

        // --- UTF-8 ---
        var i = 0
        while i < bytes.count {
            if bytes[i] >= 0x20, bytes[i] != 0x7F {
                let start = i
                while i < bytes.count, bytes[i] >= 0x20, bytes[i] != 0x7F { i += 1 }
                let slice = Array(bytes[start..<i])
                if slice.count >= minLength,
                   let s = String(bytes: slice, encoding: .utf8),
                   s.count >= minLength,
                   s.rangeOfCharacter(from: .controlCharacters) == nil {
                    results.append(FoundString(offset: start, byteLength: slice.count, encoding: .utf8, text: s))
                }
            } else {
                i += 1
            }
        }

        // --- UTF-16LE (ASCII + arabe + cyrillique, fréquent dans les .assets Unity) ---
        func printable16(_ u: UInt16) -> Bool {
            (0x20...0x7E).contains(u) || (0x0600...0x06FF).contains(u) || (0x0400...0x04FF).contains(u)
        }
        var j = 0
        while j + 1 < bytes.count {
            let u = UInt16(bytes[j]) | (UInt16(bytes[j + 1]) << 8)
            if printable16(u) {
                let start = j
                var units: [UInt16] = []
                while j + 1 < bytes.count {
                    let v = UInt16(bytes[j]) | (UInt16(bytes[j + 1]) << 8)
                    if !printable16(v) { break }
                    units.append(v); j += 2
                }
                if units.count >= minLength {
                    results.append(FoundString(offset: start, byteLength: units.count * 2,
                                               encoding: .utf16le, text: String(decoding: units, as: UTF16.self)))
                }
            } else {
                j += 1
            }
        }

        return results.sorted { $0.offset < $1.offset }
    }

    static func encodedLength(of text: String, encoding: FoundString.Encoding) -> Int {
        switch encoding {
        case .utf8: return Array(text.utf8).count
        case .utf16le: return text.utf16.count * 2
        }
    }

    /// Remplacement à longueur égale uniquement. Retourne nil si la longueur diffère (refus sûr).
    static func replacing(in data: Data, found: FoundString, newText: String) -> Data? {
        let encoded: [UInt8]
        switch found.encoding {
        case .utf8: encoded = Array(newText.utf8)
        case .utf16le:
            var b: [UInt8] = []
            for u in newText.utf16 { b.append(UInt8(u & 0xFF)); b.append(UInt8((u >> 8) & 0xFF)) }
            encoded = b
        }
        guard encoded.count == found.byteLength else { return nil }
        var bytes = [UInt8](data)
        guard found.offset >= 0, found.offset + found.byteLength <= bytes.count else { return nil }
        bytes.replaceSubrange(found.offset..<(found.offset + found.byteLength), with: encoded)
        return Data(bytes)
    }

    private static let textExtensions: Set<String> = ["txt", "json", "xml", "csv", "lua", "md", "js", "ts", "shader", "cginc", "ini", "log"]

    static func isTextFile(path: String, data: Data) -> Bool {
        let ext = (path as NSString).pathExtension.lowercased()
        if textExtensions.contains(ext) { return String(data: data, encoding: .utf8) != nil }
        if data.contains(0) { return false }
        guard let s = String(data: data, encoding: .utf8), !s.isEmpty else { return false }
        return s.rangeOfCharacter(from: .controlCharacters) == nil
    }
}

extension Data {
    func hexPreview(maxBytes: Int = 512) -> String {
        let slice = prefix(maxBytes)
        var lines: [String] = []
        var idx = 0
        while idx < slice.count {
            let chunk = slice.dropFirst(idx).prefix(16)
            let hex = chunk.map { String(format: "%02X", $0) }.joined(separator: " ")
            let ascii = chunk.map { ($0 >= 0x20 && $0 != 0x7F) ? String(UnicodeScalar($0)) : "." }.joined()
            lines.append(String(format: "%08X  %-47@  %@", idx, hex as NSString, ascii as NSString))
            idx += 16
        }
        if count > maxBytes { lines.append("… (\(count - maxBytes) octets de plus)") }
        return lines.joined(separator: "\n")
    }
}
