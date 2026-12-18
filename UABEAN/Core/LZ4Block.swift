import Foundation

/// Décompresseur LZ4 "block" pur Swift (format utilisé par Unity : lz4.block, sans en-tête de frame).
/// LZ4 et LZ4HC partagent le même format de décompression.
enum LZ4Block {
    static func decompress(_ src: [UInt8], expected: Int) throws -> [UInt8] {
        if expected == 0 { return [] }
        if expected < 0 { throw BundleError.corrupt("LZ4 : taille attendue négative") }

        var out: [UInt8] = []
        out.reserveCapacity(expected)
        var i = 0

        while i < src.count {
            let token = src[i]; i += 1

            var litLen = Int(token >> 4)
            if litLen == 15 {
                while true {
                    guard i < src.count else { throw BundleError.corrupt("LZ4 : longueur littérale tronquée") }
                    let b = src[i]; i += 1
                    litLen += Int(b)
                    if b != 255 { break }
                }
            }
            guard i + litLen <= src.count else {
                throw BundleError.corrupt("LZ4 : littéraux au-delà de la source")
            }
            if litLen > 0 { out.append(contentsOf: src[i..<(i + litLen)]); i += litLen }

            if i >= src.count { break } // dernier bloc : pas de match

            guard i + 2 <= src.count else { throw BundleError.corrupt("LZ4 : offset tronqué") }
            let offset = Int(src[i]) | (Int(src[i + 1]) << 8); i += 2
            guard offset > 0, offset <= out.count else {
                throw BundleError.corrupt("LZ4 : offset invalide \(offset)")
            }

            var matchLen = Int(token & 0x0F)
            if matchLen == 15 {
                while true {
                    guard i < src.count else { throw BundleError.corrupt("LZ4 : longueur de match tronquée") }
                    let b = src[i]; i += 1
                    matchLen += Int(b)
                    if b != 255 { break }
                }
            }
            matchLen += 4
            guard out.count + matchLen <= expected else {
                throw BundleError.corrupt("LZ4 : sortie dépasse la taille attendue")
            }
            let start = out.count - offset
            for k in 0..<matchLen { out.append(out[start + k]) }
        }

        guard out.count == expected else {
            throw BundleError.corrupt("LZ4 : \(out.count) octets obtenus, \(expected) attendus")
        }
        return out
    }
}

func decompressUnityBlock(_ bytes: [UInt8], expected: Int, compFlag: Int, what: String) throws -> [UInt8] {
    switch compFlag {
    case 0:
        guard bytes.count == expected else {
            throw BundleError.corrupt("\(what) : bloc non compressé \(bytes.count) != \(expected)")
        }
        return bytes
    case 1:
        throw BundleError.unsupported("compression LZMA (\(what)) — roadmap v2")
    case 2, 3:
        return try LZ4Block.decompress(bytes, expected: expected)
    case 4:
        throw BundleError.unsupported("compression LZHAM/Brotli (\(what)) — roadmap v2")
    default:
        throw BundleError.unsupported("compression inconnue flag=\(compFlag) (\(what))")
    }
}
