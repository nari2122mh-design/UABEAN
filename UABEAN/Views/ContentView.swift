import SwiftUI
import UniformTypeIdentifiers

struct NeonCard: ViewModifier {
    func body(content: Content) -> some View {
        content
            .padding(14)
            .background(Color.white.opacity(0.06))
            .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .stroke(Color.green.opacity(0.55), lineWidth: 1))
            .shadow(color: Color.green.opacity(0.25), radius: 6, x: 0, y: 0)
    }
}
extension View { func neonCard() -> some View { modifier(NeonCard()) } }

struct ShareItem: Identifiable { let id = UUID(); let url: URL }

struct ContentView: View {
    @StateObject private var session = BundleSession()
    @State private var showImporter = false
    @State private var errorText: String?
    @State private var showError = false
    @State private var shareItem: ShareItem?
    @State private var search = ""

    private var filtered: [BundleNode] {
        if search.isEmpty { return session.nodes }
        return session.nodes.filter { $0.path.localizedCaseInsensitiveContains(search) }
    }

    var body: some View {
        NavigationStack {
            ScrollView { mainColumn }
                .background(backgroundLayer)
                .navigationTitle("UABEAN").navigationBarTitleDisplayMode(.inline)
                .tint(.green)
                .fileImporter(isPresented: $showImporter, allowedContentTypes: [.data, .item],
                              allowsMultipleSelection: false) { result in
                    switch result {
                    case .success(let urls):
                        if let url = urls.first { load(url: url) }
                    case .failure(let e):
                        presentError(e.localizedDescription)
                    }
                }
                .alert("Erreur", isPresented: $showError) {
                    Button("OK") { showError = false }
                } message: {
                    Text(errorText ?? "")
                }
                .sheet(item: $shareItem) { item in
                    ShareSheet(url: item.url).ignoresSafeArea()
                }
        }
    }

    private var backgroundLayer: some View {
        ZStack {
            Color(red: 0.01, green: 0.03, blue: 0.02).ignoresSafeArea()
            Circle().fill(Color.green.opacity(0.12)).frame(width: 340, height: 340)
                .offset(x: 140, y: -260).blur(radius: 60)
        }
    }

    private var mainColumn: some View {
        VStack(alignment: .leading, spacing: 16) {
            headerView
            openButtonView
            if session.fileName.isEmpty {
                helpCard
            } else {
                summaryCard
                actionsRow
                searchField
                nodesList
            }
            Spacer(minLength: 20)
        }
        .padding(18)
    }

    private var headerView: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("UABEAN").font(.system(size: 38, weight: .black))
                .foregroundStyle(Color.green)
                .shadow(color: .green.opacity(0.8), radius: 8)
            Text("Unity Asset Bundle Extractor — v1 iOS").foregroundStyle(.secondary)
        }
    }

    private var openButtonView: some View {
        Button { showImporter = true } label: {
            Label("Ouvrir un bundle / fichier", systemImage: "folder.badge.plus")
                .font(.headline).frame(maxWidth: .infinity)
        }
        .tint(.green).buttonStyle(.borderedProminent)
        .controlSize(.large)
    }

    private var helpCard: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("Formats :").font(.headline)
            Text("• UnityFS : .bundle, .unity3d, .dat sans extension\n• Fichier seul : .assets, .ress, texte, image\n• Modifie les textes/phrases, exporte le fichier ou le bundle ré-encodé, remplace-le dans le jeu, puis signe avec ESign.")
                .font(.subheadline).foregroundStyle(.secondary)
        }.neonCard()
    }

    private var summaryCard: some View {
        VStack(alignment: .leading, spacing: 6) {
            Text(session.fileName).font(.headline).lineLimit(2)
            if session.isUnityFS {
                Text("UnityFS v\(session.bundleVersion) · player \(session.versionPlayer) · engine \(session.versionEngine)")
                    .font(.caption).foregroundStyle(.secondary)
            } else {
                Text("Fichier seul (pas un bundle)").font(.caption).foregroundStyle(.secondary)
            }
            Text("\(session.nodes.count) fichier(s)" + (session.isModifiedAny ? " · \(session.modifiedCount) modifié(s)" : ""))
                .font(.subheadline).foregroundStyle(Color.green)
        }.frame(maxWidth: .infinity, alignment: .leading).neonCard()
    }

    private var actionsRow: some View {
        HStack(spacing: 12) {
            Button { exportBundle() } label: {
                Label("Exporter le bundle", systemImage: "square.and.arrow.up")
            }
            .buttonStyle(.borderedProminent).tint(.green)
            .disabled(!session.isUnityFS)
            Button(role: .destructive) { session.reset(); search = "" } label: {
                Label("Fermer", systemImage: "xmark")
            }.buttonStyle(.bordered)
        }
    }

    private var searchField: some View {
        TextField("Rechercher un fichier…", text: $search)
            .textFieldStyle(.roundedBorder)
    }

    private var nodesList: some View {
        LazyVStack(spacing: 10) {
            ForEach(filtered) { node in
                NavigationLink {
                    AssetDetailView(session: session, nodeID: node.id)
                } label: {
                    nodeRow(node)
                }
                .foregroundStyle(.primary).neonCard()
            }
        }
    }

    private func nodeRow(_ node: BundleNode) -> some View {
        HStack(spacing: 10) {
            Image(systemName: icon(for: node.path)).foregroundStyle(Color.green)
            VStack(alignment: .leading, spacing: 2) {
                Text(node.path).font(.subheadline).lineLimit(1)
                Text("\(ByteCountFormatter.string(fromByteCount: Int64(node.data.count), countStyle: .file)) · flags \(node.flags)")
                    .font(.caption).foregroundStyle(.secondary)
            }
            Spacer()
            if node.isModified {
                Text("Modifié").font(.caption.weight(.bold)).padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Color.green.opacity(0.25))
                    .clipShape(Capsule())
            }
            Image(systemName: "chevron.right").foregroundStyle(.secondary)
        }
    }

    private func icon(for path: String) -> String {
        let p = path.lowercased()
        if p.hasSuffix(".png") || p.hasSuffix(".jpg") || p.hasSuffix(".jpeg") || p.hasSuffix(".tga") { return "photo" }
        if p.hasSuffix(".txt") || p.hasSuffix(".json") || p.hasSuffix(".xml") { return "doc.text" }
        if p.contains(".assets") || p.hasSuffix(".ress") { return "cube.box" }
        if p.hasSuffix(".mp3") || p.hasSuffix(".wav") || p.hasSuffix(".ogg") { return "speaker.wave.2" }
        return "doc"
    }

    private func presentError(_ msg: String) {
        errorText = msg
        showError = true
    }

    private func load(url: URL) {
        let accessed = url.startAccessingSecurityScopedResource()
        defer { if accessed { url.stopAccessingSecurityScopedResource() } }
        do {
            let data = try Data(contentsOf: url)
            search = ""
            Task { @MainActor in
                do { try await session.load(data: data, name: url.lastPathComponent) }
                catch { presentError(error.localizedDescription) }
            }
        } catch { presentError(error.localizedDescription) }
    }

    private func exportBundle() {
        do {
            let data = try session.repackedData()
            let base = (session.fileName as NSString).deletingPathExtension
            let url = try Exporter.temporaryFile(data: data, filename: "\(base.isEmpty ? "UABEAN" : base)_mod.bundle")
            shareItem = ShareItem(url: url)
        } catch { presentError(error.localizedDescription) }
    }
}
