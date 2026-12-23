import SwiftUI

/// What the app's files take up, by kind, with a way to clear what can go.
struct StorageView: View {
    struct Sizes { var notes: Int64 = 0, versions: Int64 = 0, copies: Int64 = 0, sound: Int64 = 0, trash: Int64 = 0; var books: [(id: String, name: String, n: Int64)] = []
        var all: Int64 { notes + versions + copies + sound + trash } }
    @State private var s: Sizes?
    @State private var ask: String?
    @State private var free: Int64 = 0
    @EnvironmentObject var set: Settings
    static func text(_ n: Int64) -> String { ByteCountFormatter.string(fromByteCount: n, countStyle: .file) }
    var body: some View {
        Section {
            row("Notebooks, pictures and PDFs", s?.notes)
            row("Recordings", s?.sound)
            row("Earlier versions", s?.versions) { Button("Keep only the newest", role: .destructive) { ask = "versions" } }
            row("PDF copies in Files", s?.copies) { Button("Delete copies", role: .destructive) { ask = "copies" } }
            row("Recently Deleted", s?.trash) { Button("Empty", role: .destructive) { ask = "trash" } }
            HStack { Text("Total").fontWeight(.semibold); Spacer(); if let s { Text(Self.text(s.all)).fontWeight(.semibold) } else { ProgressView() } }
        } header: { Text("On this iPad") } footer: { if free > 0 { Text("\(Self.text(free)) free on the iPad.") } }
        .confirmationDialog(title, isPresented: Binding(get: { ask != nil }, set: { if !$0 { ask = nil } }), titleVisibility: .visible) {
            Button("Delete", role: .destructive) { if let a = ask { clear(a) } }
        }
        .task { await load() }
        if let b = s?.books, !b.isEmpty {
            Section("Biggest notebooks") { ForEach(b, id: \.id) { x in HStack { Text(x.name).lineLimit(1); Spacer(); Text(Self.text(x.n)).foregroundStyle(.secondary) } } }
        }
    }
    var title: String {
        switch ask {
        case "versions": return "Delete every earlier version except each notebook's newest? This can't be undone."
        case "copies": return "Delete the PDF copies? Your notebooks stay. Copies are made again when you change a notebook, unless you turn them off."
        default: return "Delete everything in Recently Deleted? This can't be undone."
        }
    }
    @ViewBuilder func row(_ t: String, _ n: Int64?) -> some View { row(t, n) { EmptyView() } }
    func row<B: View>(_ t: String, _ n: Int64?, @ViewBuilder _ b: () -> B) -> some View {
        HStack { Text(t); Spacer(); Text(n.map(Self.text) ?? "").foregroundStyle(.secondary); if (n ?? 0) > 0 { b().buttonStyle(.borderless) } }
    }
    func load() async {
        let root = Library.shared.root, names = Library.shared.items.mapValues(\.name)
        s = await Task.detached(priority: .userInitiated) { Self.measure(root, names) }.value
        free = (try? root.resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?.volumeAvailableCapacityForImportantUsage ?? 0
    }
    nonisolated static func measure(_ root: URL, _ names: [String: String]) -> Sizes {
        var s = Sizes(), per: [String: Int64] = [:]
        let base = root.standardizedFileURL.path
        let e = FileManager.default.enumerator(at: root, includingPropertiesForKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey], options: [])
        while let u = e?.nextObject() as? URL {
            guard let v = try? u.resourceValues(forKeys: [.isRegularFileKey, .totalFileAllocatedSizeKey]), v.isRegularFile == true else { continue }
            let n = Int64(v.totalFileAllocatedSize ?? 0), rel = String(u.standardizedFileURL.path.dropFirst(base.count + 1))
            if rel.hasPrefix(".Trash/") { s.trash += n; continue }
            guard let r = rel.range(of: ".snote/") else {
                // a PDF beside the notebook it was made from
                if rel.hasSuffix(".pdf"), names[String(rel.dropLast(4)) + ".snote"] != nil { s.copies += n } else { s.notes += n }
                continue
            }
            let inside = rel[r.upperBound...]
            if inside.hasPrefix("versions/") { s.versions += n } else if inside.hasPrefix("audio/") { s.sound += n } else { s.notes += n }
            per[String(rel[..<rel.index(before: r.upperBound)]), default: 0] += n
        }
        s.books = per.sorted { $0.value > $1.value }.prefix(6).map { ($0.key, names[$0.key] ?? $0.key, $0.value) }
        return s
    }
    func clear(_ a: String) {
        let docs = Library.shared.allDocs.map(\.url)
        if a == "trash" { Library.shared.emptyTrash(); Task { await load() }; return }
        s = nil
        Task {
            await Task.detached {
                NotebookFile.queue.sync {
                    for u in docs {
                        if a == "versions" { for v in NotebookFile.versions(u).dropFirst() { try? FileManager.default.removeItem(at: v.url) } }
                        else { try? FileManager.default.removeItem(at: u.deletingPathExtension().appendingPathExtension("pdf")) }
                    }
                }
            }.value
            await load()
        }
    }
}
