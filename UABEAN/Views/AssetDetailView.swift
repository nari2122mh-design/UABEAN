import SwiftUI
import UIKit

struct AssetDetailView: View {
    @ObservedObject var session: BundleSession
    let nodeID: UUID

    @State private var found: [FoundString] = []
    @State private var isScanning = false
    @State private var textBuffer: String = ""
    @State private var shareURL: URL?
    @State private var errorText: String?
    @State private var scanToken = 0

    private var node: BundleNode? { session.node(id: nodeID) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 16) {
                if let node {
                    VStack(alignment: .leading, spacing: 4) {
                        Text(node.path).font(.headline)
                        Text("\(ByteCountFormatter.string(fromByteCount: Int64(node.data.count), countStyle: .file)) · flags \(node.flags)" + (node.isModified ? " · Modifié" : ""))
                            .font(.caption).foregroundStyle(.secondary)
                    }.frame(maxWidth: .infinity, alignment: .leading).neonCard()

                    if let ui = UIImage(data: node.data), isImageData(node.data) {
                        Image(uiImage: ui).resizable().scaledToFit()
                            .frame(maxHeight: 260).clipShape(RoundedRectangle(cornerRadius: 12))
                            .overlay(RoundedRectangle(cornerRadius: 12).stroke(Color.green.opacity(0.5)))
                    }

                    if StringScanner.isTextFile(path: node.path, data: node.data) {
                        sectionTitle("Édition texte (longueur libre)")
                        TextEditor(text: $textBuffer).frame(minHeight: 160)
                            .font(.system(.body, design: .monospaced))
                            .scrollContentBackground(.hidden)
                            .padding(8).background(Color.white.opacity(0.06))
                            .clipShape(RoundedRectangle(cornerRadius: 12))
                        Button("Enregistrer le texte") {
                            session.replace(id: node.id, data: Data(textBuffer.utf8))
                            rescan()
                        }.buttonStyle(.borderedProminent).tint(.green)
                    }

                    sectionTitle("Phrases / textes détectés (\(found.count))")
                    if isScanning { ProgressView().frame(maxWidth: .infinity) }
                    Text("Dans un binaire (.assets…), le remplacement est accepté seulement à longueur d'octets égale — c'est la règle sûre, aucun offset ne bouge.")
                        .font(.caption).foregroundStyle(.secondary)

                    if found.isEmpty && !isScanning {
                        Text("Aucun texte détecté (min. 4 caractères).").font(.subheadline).foregroundStyle(.secondary)
                    }
                    ForEach(found) { f in
                        FoundStringRow(found: f, data: node.data) { newText in
                            if let newData = StringScanner.replacing(in: node.data, found: f, newText: newText) {
                                session.replace(id: node.id, data: newData)
                                rescan()
                            }
                        }
                        .id("\(f.id)-\(scanToken)")
                    }

                    sectionTitle("Aperçu hexadécimal")
                    Text(node.data.hexPreview())
                        .font(.system(size: 11, design: .monospaced))
                        .textSelection(.enabled)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(10).background(Color.black.opacity(0.35))
                        .clipShape(RoundedRectangle(cornerRadius: 12))

                    Button { exportNode(node) } label: {
                        Label("Exporter ce fichier", systemImage: "square.and.arrow.up")
                    }.buttonStyle(.borderedProminent).tint(.green)
                } else {
                    Text("Fichier introuvable.").foregroundStyle(.secondary)
                }
            }.padding(18)
        }
        .background(Color(red: 0.01, green: 0.03, blue: 0.02).ignoresSafeArea())
        .navigationTitle("Fichier").navigationBarTitleDisplayMode(.inline)
        .task { rescan(); if let n = node { textBuffer = String(data: n.data, encoding: .utf8) ?? "" } }
        .alert("Erreur", isPresented: Binding(get: { errorText != nil }, set: { if !$0 { errorText = nil } })) {
            Button("OK") { errorText = nil }
        } message: { Text(errorText ?? "") }
        .sheet(item: Binding<ShareItem?>(get: { shareURL.map(ShareItem.init) }, set: { shareURL = $0?.url })) { item in
            ShareSheet(url: item.url).ignoresSafeArea()
        }
    }

    private func sectionTitle(_ s: String) -> some View {
        Text(s).font(.headline).foregroundStyle(Color.green)
    }

    private func isImageData(_ d: Data) -> Bool {
        let h = [UInt8](d.prefix(4))
        return (h.count >= 4 && h[0] == 0x89 && h[1] == 0x50 && h[2] == 0x4E && h[3] == 0x47) // PNG
            || (h.count >= 3 && h[0] == 0xFF && h[1] == 0xD8 && h[2] == 0xFF)              // JPEG
            || (h.count >= 4 && h[0] == 0x47 && h[1] == 0x49 && h[2] == 0x46 && h[3] == 0x38) // GIF
    }

    private func rescan() {
        guard let n = node else { return }
        isScanning = true
        let data = n.data
        Task {
            let task = Task.detached(priority: .userInitiated) { StringScanner.scan(data) }
            let result = await task.value
            found = result; isScanning = false; scanToken += 1
        }
    }

    private func exportNode(_ node: BundleNode) {
        do { shareURL = try Exporter.temporaryFile(data: node.data, filename: node.path) }
        catch { errorText = error.localizedDescription }
    }
}

private struct FoundStringRow: View {
    let found: FoundString
    let data: Data
    let onApply: (String) -> Void
    @State private var edited: String = ""

    private var newLen: Int { StringScanner.encodedLength(of: edited, encoding: found.encoding) }
    private var valid: Bool { newLen == found.byteLength && edited != found.text }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack {
                Text("\(found.encoding.rawValue) · @\(found.offset) · \(found.byteLength) octets")
                    .font(.caption2).foregroundStyle(.secondary)
                Spacer()
                Text("\(newLen) octets").font(.caption2)
                    .foregroundStyle(newLen == found.byteLength ? Color.green : Color.orange)
            }
            TextField(found.text, text: $edited, axis: .vertical).lineLimit(1...4)
                .textFieldStyle(.roundedBorder).autocorrectionDisabled()
            Button("Appliquer") { onApply(edited) }
                .buttonStyle(.bordered).tint(.green).disabled(!valid)
        }
        .padding(10).background(Color.white.opacity(0.05))
        .clipShape(RoundedRectangle(cornerRadius: 12))
        .onAppear { edited = found.text }
    }
}
