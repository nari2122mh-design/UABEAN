import Foundation

struct ParsedNode {
    var path: String
    var flags: UInt32
    var data: Data
}

struct ParsedBundle {
    var version: UInt32
    var versionPlayer: String
    var versionEngine: String
    var nodes: [ParsedNode]
}

/// Parser UnityFS (signature "UnityFS") — même structure que UnityPy BundleFile.read_fs().
enum UnityFSParser {
    private static let maxTotalUncompressed = 1_500_000_000

    static func parse(data: Data) throws -> ParsedBundle {
        var r = ByteReader(data)
        let signature = try r.readCString()
        guard signature == "UnityFS" else {
            throw BundleError.unsupported("signature '\(signature)' — seul UnityFS est lu en v1 (UnityWeb/UnityRaw = roadmap)")
        }
        let version = try r.readU32BE()
        let versionPlayer = try r.readCString()
        let versionEngine = try r.readCString()
        _ = try r.readI64BE() // taille totale déclarée
        let compressedBI = try r.readU32BE()
        let uncompressedBI = try r.readU32BE()
        let flags = try r.readU32BE()

        if EngineVersion.usesAlignment(version: version, engine: versionEngine) {
            r.align(16)
        }
        let startAfterHeader = r.pos

        let newScheme = EngineVersion.usesNewArchiveFlags(versionEngine)
        if newScheme {
            if flags & 0x1400 != 0 {
                throw BundleError.unsupported("bundle chiffré (UnityCN, flag 0x1400) — déchiffrement = roadmap v2")
            }
        } else if flags & 0x200 != 0 {
            throw BundleError.unsupported("bundle chiffré (ancien flag 0x200) — déchiffrement = roadmap v2")
        }

        // BlocksInfo : à la fin si 0x80, sinon juste après le header.
        let compType = Int(flags & 0x3F)
        let blocksInfoCompressed: [UInt8]
        if flags & 0x80 != 0 {
            let at = r.count - Int(compressedBI)
            guard at >= startAfterHeader else { throw BundleError.corrupt("BlocksInfo à la fin : offset invalide") }
            r.pos = at
            blocksInfoCompressed = try r.readBytes(Int(compressedBI))
            r.pos = startAfterHeader
        } else {
            blocksInfoCompressed = try r.readBytes(Int(compressedBI))
        }
        let needsPadding = newScheme && (flags & 0x200 != 0)
        if needsPadding { r.align(16) }
        let dataStart = r.pos

        let biBytes = try decompressUnityBlock(blocksInfoCompressed, expected: Int(uncompressedBI),
                                               compFlag: compType, what: "BlocksInfo")
        var br = ByteReader(bytes: biBytes)
        _ = try br.readBytes(16) // hash
        let blockCount = try br.readI32BE()
        guard blockCount >= 0, blockCount <= 1_000_000 else {
            throw BundleError.corrupt("nombre de blocs invalide : \(blockCount)")
        }
        struct BI { var uncomp: UInt32; var comp: UInt32; var flags: UInt16; var offset: UInt64? }
        var blocks: [BI] = []
        blocks.reserveCapacity(Int(blockCount))
        for _ in 0..<blockCount {
            let u = try br.readU32BE()
            let c = try br.readU32BE()
            let f = try br.readU16BE()
            let off: UInt64? = version >= 9 ? try br.readU64BE() : nil
            blocks.append(BI(uncomp: u, comp: c, flags: f, offset: off))
        }
        let nodeCount = try br.readI32BE()
        guard nodeCount >= 0, nodeCount <= 1_000_000 else {
            throw BundleError.corrupt("nombre de fichiers invalide : \(nodeCount)")
        }
        struct DN { var offset: Int64; var size: Int64; var flags: UInt32; var path: String }
        var dirs: [DN] = []
        dirs.reserveCapacity(Int(nodeCount))
        for _ in 0..<nodeCount {
            dirs.append(DN(offset: try br.readI64BE(), size: try br.readI64BE(),
                           flags: try br.readU32BE(), path: try br.readCString()))
        }

        // Décompression séquentielle des blocs de données.
        let total = blocks.reduce(0) { $0 + Int($1.uncomp) }
        guard total <= maxTotalUncompressed else {
            throw BundleError.unsupported("bundle décompressé trop gros (\(total) octets, max \(maxTotalUncompressed))")
        }
        var stream: [UInt8] = []
        stream.reserveCapacity(total)
        var cursor = dataStart
        for b in blocks {
            let blockPos: Int
            if version >= 9, let off = b.offset {
                guard off <= UInt64(Int.max) else { throw BundleError.corrupt("offset de bloc invalide") }
                blockPos = dataStart + Int(off)
            } else {
                blockPos = cursor
            }
            guard blockPos >= 0, blockPos + Int(b.comp) <= r.count else {
                throw BundleError.corrupt("bloc hors limites (pos \(blockPos), \(b.comp) octets, fichier \(r.count))")
            }
            let slice = Array(r.bytes[blockPos..<(blockPos + Int(b.comp))])
            let dec = try decompressUnityBlock(slice, expected: Int(b.uncomp),
                                               compFlag: Int(b.flags & 0x3F), what: "bloc de données")
            stream.append(contentsOf: dec)
            cursor = blockPos + Int(b.comp)
        }

        var nodes: [ParsedNode] = []
        nodes.reserveCapacity(dirs.count)
        for d in dirs {
            guard d.offset >= 0, d.size >= 0, d.offset + d.size <= Int64(stream.count) else {
                throw BundleError.corrupt("fichier '\(d.path)' hors limites dans le stream")
            }
            let s = Int(d.offset), e = s + Int(d.size)
            nodes.append(ParsedNode(path: d.path, flags: d.flags, data: Data(Array(stream[s..<e]))))
        }

        return ParsedBundle(version: version, versionPlayer: versionPlayer,
                            versionEngine: versionEngine, nodes: nodes)
    }

    static func isUnityFS(_ data: Data) -> Bool {
        let magic: [UInt8] = [0x55, 0x6E, 0x69, 0x74, 0x79, 0x46, 0x53, 0x00] // "UnityFS\0"
        let head = [UInt8](data.prefix(8))
        return head == magic
    }
}

/// Réécriture UnityFS sans compression (data_flag=64, comme UnityPy save "none" — le plus sûr).
enum UnityFSWriter {
    static func repack(version: UInt32, versionPlayer: String, versionEngine: String,
                       nodes: [(path: String, flags: UInt32, data: Data)]) throws -> Data {
        var fileData: [UInt8] = []
        var offsets: [Int64] = []
        for n in nodes {
            offsets.append(Int64(fileData.count))
            fileData.append(contentsOf: [UInt8](n.data))
        }

        // BlocksInfo (non compressé)
        var bi = ByteWriter()
        bi.writeBytes([UInt8](repeating: 0, count: 16)) // hash
        bi.writeI32BE(1)
        bi.writeU32BE(UInt32(fileData.count))
        bi.writeU32BE(UInt32(fileData.count))
        bi.writeU16BE(0)
        if version >= 9 { bi.writeU64BE(0) }
        bi.writeI32BE(Int32(nodes.count))
        for (i, n) in nodes.enumerated() {
            bi.writeI64BE(offsets[i])
            bi.writeI64BE(Int64(n.data.count))
            bi.writeU32BE(n.flags)
            bi.writeCString(n.path)
        }

        var w = ByteWriter()
        w.writeCString("UnityFS")
        w.writeU32BE(version)
        w.writeCString(versionPlayer)
        w.writeCString(versionEngine)
        let sizePos = w.bytes.count
        w.writeI64BE(0) // taille totale, patchée à la fin
        w.writeU32BE(UInt32(bi.bytes.count))
        w.writeU32BE(UInt32(bi.bytes.count))
        w.writeU32BE(64) // 0x40 BlocksInfo combiné + compression 0 (none)
        if EngineVersion.usesAlignment(version: version, engine: versionEngine) { w.align(16) }
        w.writeBytes(bi.bytes)
        w.writeBytes(fileData)
        w.patchI64BE(at: sizePos, Int64(w.bytes.count))
        return Data(w.bytes)
    }
}
