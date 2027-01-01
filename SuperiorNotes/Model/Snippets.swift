import UIKit

/// A saved copy (strokes, text, pictures) that can be pasted into any notebook. Grouped into collections.
struct Snippet: Codable, Identifiable, Equatable {
    var id = UID.make()
    var name = "Snippet"
    var coll = "General"
    var created = Date()
    var ss: [Stroke] = []
    var ims: [PageObject] = []
}

/// Snippets live in Documents/.snippets/<id>/ (hidden from the library): snippet.json, thumb.png, images/.
final class SnippetStore: ObservableObject {
    static let shared = SnippetStore()
    @Published private(set) var all: [Snippet] = []
    private let fm = FileManager.default
    var root: URL { fm.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(".snippets", isDirectory: true) }
    func dir(_ id: String) -> URL { root.appendingPathComponent(id, isDirectory: true) }

    init() { load() }

    func load() {
        let ids = (try? fm.contentsOfDirectory(atPath: root.path)) ?? []
        all = ids.compactMap { id in
            (try? Data(contentsOf: dir(id).appendingPathComponent("snippet.json"))).flatMap { try? JSONDecoder.sn.decode(Snippet.self, from: $0) }
        }.sorted { $0.created > $1.created }
    }
    var collections: [String] { Array(Set(all.map(\.coll))).sorted { $0.localizedStandardCompare($1) == .orderedAscending } }
    func thumb(_ s: Snippet) -> UIImage? { UIImage(contentsOfFile: dir(s.id).appendingPathComponent("thumb.png").path) }

    /// Saves a copy as a new snippet (or renames/moves an existing one when `existing` is given).
    func save(_ c: ClipData, name: String, coll: String, existing: String? = nil) {
        if let id = existing, var s = all.first(where: { $0.id == id }) {
            s.name = name; s.coll = coll; write(s); load(); return
        }
        // from a whiteboard: kept at the size it looks on a normal page
        var s = Snippet(name: name, coll: coll, ss: c.ss, ims: c.ims)
        if c.u != 1 {
            let u = c.u
            let at: (Double, Double) -> (Double, Double) = { x, y in (x * u, y * u) }
            s.ss = c.ss.map { Geo.xf($0, at, sc: u, scaleWidth: true) }
            s.ims = c.ims.map { Geo.xf($0, at, sc: u) }
        }
        s.created = Date()
        let d = dir(s.id), imgs = d.appendingPathComponent("images", isDirectory: true)
        try? fm.createDirectory(at: imgs, withIntermediateDirectories: true)
        if let src = c.src { for o in c.ims { if let b = o.blob { try? fm.copyItem(at: src.appendingPathComponent(b), to: imgs.appendingPathComponent(b)) } } }
        if let im = c.image { try? im.pngData()?.write(to: d.appendingPathComponent("thumb.png")) }
        write(s); load()
    }
    func rename(_ id: String, name: String, coll: String) {
        guard var s = all.first(where: { $0.id == id }) else { return }
        s.name = name; s.coll = coll; write(s); load()
    }
    func delete(_ id: String) { try? fm.removeItem(at: dir(id)); load() }
    func clip(_ s: Snippet) -> ClipData {
        ClipData(ss: s.ss, ims: s.ims, image: thumb(s), src: dir(s.id).appendingPathComponent("images", isDirectory: true))
    }
    private func write(_ s: Snippet) {
        try? fm.createDirectory(at: dir(s.id), withIntermediateDirectories: true)
        if let d = try? JSONEncoder.sn.encode(s) { try? d.write(to: dir(s.id).appendingPathComponent("snippet.json"), options: .atomic) }
    }
}
