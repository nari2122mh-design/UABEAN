import Foundation
import SwiftUI

struct BundleNode: Identifiable {
    let id = UUID()
    var path: String
    var flags: UInt32
    var data: Data
    var isModified: Bool = false
}

@MainActor
final class BundleSession: ObservableObject {
    @Published var fileName: String = ""
    @Published var isUnityFS: Bool = false
    @Published var bundleVersion: UInt32 = 0
    @Published var versionPlayer: String = ""
    @Published var versionEngine: String = ""
    @Published var nodes: [BundleNode] = []

    var isModifiedAny: Bool { nodes.contains { $0.isModified } }
    var modifiedCount: Int { nodes.filter { $0.isModified }.count }

    func load(data: Data, name: String) async throws {
        var parsed: ParsedBundle? = nil
        if UnityFSParser.isUnityFS(data) {
            let task = Task.detached(priority: .userInitiated) { try UnityFSParser.parse(data: data) }
            parsed = try await task.value
        }

        fileName = name
        if let p = parsed {
            isUnityFS = true
            bundleVersion = p.version
            versionPlayer = p.versionPlayer
            versionEngine = p.versionEngine
            nodes = p.nodes.map { BundleNode(path: $0.path, flags: $0.flags, data: $0.data) }
        } else {
            // Fichier seul (.assets, .ress, texte, image…) : 1 nœud = le fichier entier.
            isUnityFS = false
            bundleVersion = 0
            versionPlayer = ""
            versionEngine = ""
            nodes = [BundleNode(path: name, flags: 0, data: data)]
        }
    }

    func node(id: UUID) -> BundleNode? { nodes.first { $0.id == id } }

    func replace(id: UUID, data: Data) {
        guard let i = nodes.firstIndex(where: { $0.id == id }) else { return }
        nodes[i].data = data
        nodes[i].isModified = true
    }

    /// Bundle UnityFS ré-encodé (compression none) avec les fichiers modifiés.
    func repackedData() throws -> Data {
        guard isUnityFS else { throw BundleError.unsupported("ré-export bundle impossible : fichier seul, exportez le fichier") }
        return try UnityFSWriter.repack(
            version: bundleVersion, versionPlayer: versionPlayer, versionEngine: versionEngine,
            nodes: nodes.map { (path: $0.path, flags: $0.flags, data: $0.data) })
    }

    func reset() {
        fileName = ""; isUnityFS = false; bundleVersion = 0
        versionPlayer = ""; versionEngine = ""; nodes = []
    }
}

enum Exporter {
    static func temporaryFile(data: Data, filename rawName: String) throws -> URL {
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("UABEAN", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let safe = sanitized(rawName)
        let url = dir.appendingPathComponent(safe)
        try data.write(to: url, options: .atomic)
        return url
    }

    static func sanitized(_ raw: String) -> String {
        let last = (raw as NSString).lastPathComponent
        let cleaned = last.map { ch -> Character in
            ch.isLetter || ch.isNumber || ch == "." || ch == "_" || ch == "-" ? ch : "_"
        }
        let s = String(cleaned)
        return s.isEmpty ? "export.bin" : s
    }
}
