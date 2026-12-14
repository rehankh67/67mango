import Foundation
import UIKit
import UniformTypeIdentifiers
import ImageIO

/// Brings PDFs and pictures in from a link or from bytes the AI connector sends.
@MainActor
enum Importer {
    /// Common share links → the direct file.
    static func direct(_ s: String) -> URL? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if !t.contains("://") { t = "https://" + t }
        guard var c = URLComponents(string: t), let host = c.host?.lowercased() else { return nil }
        if host.contains("drive.google.com") {
            // /file/d/<id>/view  or  open?id=<id>
            let parts = c.path.split(separator: "/")
            let id = parts.firstIndex(of: "d").flatMap { parts.indices.contains($0 + 1) ? String(parts[$0 + 1]) : nil }
                ?? c.queryItems?.first(where: { $0.name == "id" })?.value
            if let id { return URL(string: "https://drive.google.com/uc?export=download&id=\(id)") }
        }
        if host.contains("dropbox.com") {
            var q = (c.queryItems ?? []).filter { $0.name != "dl" }
            q.append(URLQueryItem(name: "dl", value: "1")); c.queryItems = q
        }
        if host.contains("1drv.ms") || host.contains("sharepoint.com") || host.contains("onedrive.live.com") {
            var q = (c.queryItems ?? []).filter { $0.name != "download" }
            q.append(URLQueryItem(name: "download", value: "1")); c.queryItems = q
        }
        return c.url
    }

    /// Downloads a link and files it. `done` gets the new item id or an error.
    static func link(_ s: String, name: String? = nil, folder: String?, open: Bool = false, done: ((String?, String?) -> Void)? = nil) {
        guard let url = direct(s) else { done?(nil, "That isn't a link."); UIState.shared.say("That isn't a link"); return }
        UIState.shared.say("Downloading…")
        Task {
            do {
                var req = URLRequest(url: url); req.timeoutInterval = 60
                let (tmp, resp) = try await URLSession.shared.download(for: req)
                let mime = (resp as? HTTPURLResponse)?.mimeType?.lowercased() ?? ""
                if let h = resp as? HTTPURLResponse, h.statusCode >= 400 { throw Fail.msg("The link answered \(h.statusCode).") }
                let base = name ?? resp.suggestedFilename.map { ($0 as NSString).deletingPathExtension } ?? url.deletingPathExtension().lastPathComponent
                let data = try Data(contentsOf: tmp)
                let nm = base.isEmpty ? "Imported" : base
                let ext = (resp.suggestedFilename as NSString?)?.pathExtension ?? url.pathExtension
                let isPDF = data.starts(with: Array("%PDF".utf8)) || mime.contains("pdf")
                var id: String
                if mime.contains("html") && !isPDF {
                    // a web page: saved as it looks (signed in if the side window is)
                    UIState.shared.say("Saving the page…")
                    let pdf = try await Web.pdf(url: url)
                    let f = FileManager.default.temporaryDirectory.appendingPathComponent("web-\(UUID().uuidString).pdf")
                    try pdf.write(to: f); defer { try? FileManager.default.removeItem(at: f) }
                    guard let x = Library.shared.importPDF(f, in: folder, name: name ?? (url.host() ?? "Web page")) else { throw Fail.msg("Couldn't save that page.") }
                    id = x
                } else if !isPDF, UIImage(data: data) == nil, Convert.kind(URL(fileURLWithPath: "x." + ext)) != .unknown {
                    // Word, PowerPoint, Excel, text…: converted like a file from Files
                    let d = FileManager.default.temporaryDirectory.appendingPathComponent("dl-\(UUID().uuidString)", isDirectory: true)
                    try FileManager.default.createDirectory(at: d, withIntermediateDirectories: true); defer { try? FileManager.default.removeItem(at: d) }
                    let f = d.appendingPathComponent(nm).appendingPathExtension(ext)
                    try data.write(to: f)
                    guard let x = await ImportAny.one(f, into: folder) else { throw Fail.msg("That file couldn't be read.") }
                    id = x
                } else {
                    id = try file(data, name: nm, mime: mime, ext: url.pathExtension, folder: folder)
                }
                UIState.shared.say("Imported \(Library.shared.items[id]?.name ?? base)")
                if open { Library.shared.openDoc(id) }
                done?(id, nil)
            } catch {
                let m = (error as? Fail)?.text ?? "Couldn't download that."
                UIState.shared.say(m); done?(nil, m)
            }
        }
    }

    enum Fail: Error { case msg(String); var text: String { if case .msg(let s) = self { return s }; return "" } }

    /// Bytes → a notebook in `folder`. PDFs come in as-is; pictures become one page each.
    static func file(_ data: Data, name: String, mime: String = "", ext: String = "", folder: String?) throws -> String {
        let lib = Library.shared
        let isPDF = data.starts(with: Array("%PDF".utf8)) || mime.contains("pdf") || ext.lowercased() == "pdf"
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("import-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: dir) }
        let clean = name.replacingOccurrences(of: "/", with: "-")
        if isPDF {
            let u = dir.appendingPathComponent(clean).appendingPathExtension("pdf")
            try data.write(to: u)
            guard let id = lib.importPDF(u, in: folder) else { throw Fail.msg("That PDF wouldn't open.") }
            return id
        }
        if let img = UIImage(data: data), let u = Capture.pdf([img], name: clean), let id = lib.importPDF(u, in: folder) { return id }
        if mime.contains("html") { throw Fail.msg("That link is a web page, not a file. Use the file's download link.") }
        throw Fail.msg("Only PDFs and pictures can be imported.")
    }

    // MARK: pieces sent over the connector (its messages are capped near 1 MB)
    private static var parts: [String: [Int: Data]] = [:]

    /// Stores piece `part` of `total`; once all are here, imports and returns the id.
    static func piece(_ key: String, part: Int, of total: Int, _ data: Data, name: String, folder: String?) throws -> String? {
        parts[key, default: [:]][part] = data
        guard let got = parts[key], got.count >= total else { return nil }
        let whole = (1...total).reduce(into: Data()) { d, i in d.append(got[i] ?? Data()) }
        parts[key] = nil
        return try file(whole, name: name, folder: folder)
    }
}

extension UIImage {
    /// Decodes a photo straight to a sensible size, upright. Going through a full-size image first
    /// (a 48 MP photo is ~190 MB decoded) could fail or run out of memory, which looked like
    /// "the picture just didn't import".
    static func downsampled(_ data: Data, maxPixel: CGFloat = 3000) -> UIImage? {
        guard let src = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary) else { return UIImage(data: data) }
        let opts: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,      // applies the photo's rotation
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxPixel,
        ]
        if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) { return UIImage(cgImage: cg) }
        return UIImage(data: data)?.normalizedUp()
    }
}
