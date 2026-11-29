import UIKit
import PDFKit

/// Your own page backgrounds (a picture, or the first page of a PDF), usable in every notebook.
enum Backgrounds {
    static var root: URL { FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent(".Backgrounds", isDirectory: true) }
    static var dir: URL { root.appendingPathComponent("images", isDirectory: true) }

    static func list() -> [String] {
        ((try? FileManager.default.contentsOfDirectory(atPath: dir.path)) ?? []).filter { $0.hasSuffix(".jpg") }.sorted()
    }
    static func image(_ name: String) -> UIImage? { ImageCache.get(root, name) }

    /// Saves a picture (or a PDF's first page) as a background; returns its paper name ("bg:…").
    @discardableResult
    static func add(_ img: UIImage) -> String? {
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let name = "bg-\(UID.make()).jpg"
        // page-sized is plenty
        let W: CGFloat = 1600, s = min(1, W / max(img.size.width, 1))
        let size = CGSize(width: img.size.width * s, height: img.size.height * s)
        let f = UIGraphicsImageRendererFormat(); f.scale = 1
        let out = UIGraphicsImageRenderer(size: size, format: f).image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
        guard let d = out.jpegData(compressionQuality: 0.85), (try? d.write(to: dir.appendingPathComponent(name))) != nil else { return nil }
        return "bg:" + name
    }
    static func add(pdf u: URL) -> String? {
        let acc = u.startAccessingSecurityScopedResource(); defer { if acc { u.stopAccessingSecurityScopedResource() } }
        guard let p = PDFDocument(url: u)?.page(at: 0) else { return nil }
        return add(p.thumbnail(of: CGSize(width: 1600, height: 2070), for: .mediaBox))
    }
    static func remove(_ name: String) { try? FileManager.default.removeItem(at: dir.appendingPathComponent(name)) }
}
