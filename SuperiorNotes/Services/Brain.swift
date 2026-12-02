import UIKit
import FoundationModels

/// Apple's on-device language model (Apple Intelligence): titles, summaries, tags, and — on iPadOS 27 — a look at
/// drawings. Private, offline, free. Runs after a notebook's handwriting has been read, one job at a time.
@Generable struct NoteInfo {
    @Guide(description: "A short title for these notes, 2 to 6 words, like a course and topic. No quotes, no trailing period.")
    var title: String
    @Guide(description: "One or two plain sentences on what the notes cover.")
    var summary: String
    @Guide(description: "Up to four short lowercase topic tags.")
    var tags: [String]
}
@Generable struct PageInfo {
    @Guide(description: "A 2 to 6 word title for this page. No quotes, no trailing period.")
    var title: String
}
@Generable struct DrawingInfo {
    @Guide(description: "A 2 to 6 word title for what is drawn, e.g. 'Free body diagram of beam'.")
    var title: String
    @Guide(description: "One sentence describing the drawing and any labels on it.")
    var description: String
}

struct AIPage: Codable { var sig: String; var title: String; var drawing: String? = nil }
struct AINote: Codable { var sig: String = ""; var title: String = ""; var summary: String = ""; var tags: [String] = []; var pages: [String: AIPage] = [:] }

enum Brain {
    static func load(_ u: URL) -> AINote? {
        (try? Data(contentsOf: u.appendingPathComponent("ai.json"))).flatMap { try? JSONDecoder().decode(AINote.self, from: $0) }
    }
    static func save(_ a: AINote, _ u: URL) {
        if let d = try? JSONEncoder().encode(a) { try? d.write(to: u.appendingPathComponent("ai.json"), options: .atomic) }
    }

    /// Plain words for Settings: is the model usable here?
    static var status: (ok: Bool, text: String) {
        switch SystemLanguageModel.default.availability {
        case .available: return (true, "Ready, on this iPad")
        case .unavailable(.deviceNotEligible): return (false, "This iPad doesn’t support Apple Intelligence")
        case .unavailable(.appleIntelligenceNotEnabled): return (false, "Turn on Apple Intelligence in the Settings app")
        case .unavailable(.modelNotReady): return (false, "Apple Intelligence is still downloading")
        default: return (false, "Not available")
        }
    }
    static var canSee: Bool { if #available(iOS 27.0, *) { return true } else { return false } }

    /// Titles, summary and tags for one notebook, from its recognized handwriting (and drawings on iPadOS 27).
    static func run(_ u: URL) async {
        let t = await Settings.shared.t
        guard t.ai, status.ok, t.aiTitles || t.aiPageTitles || t.aiSummary || t.aiTags || t.aiDrawings else { return }
        let nb = NotebookFile.load(u), ocr = OCR.load(u)
        var a = load(u) ?? AINote()
        var changed = false
        // pages
        for p in nb.pages {
            let text = (ocr[p.id]?.lines.map(\.text) ?? []).joined(separator: "\n")
            let sig = OCR.sig(p)
            if a.pages[p.id]?.sig == sig { continue }
            var pg = AIPage(sig: sig, title: "")
            if text.count >= 12, t.aiPageTitles {
                pg.title = await ask(PageInfo.self, "Notes on one page, read from handwriting (may contain recognition mistakes):\n\(text.prefix(1500))")?.title ?? ""
            } else if t.aiDrawings, p.strokes.count >= 8, canSee, let img = PageRenderer.image(page: p, nb: nb, pkg: u, width: 900, background: false).cgImage {
                if let d = await look(img) { pg.title = d.title; pg.drawing = d.description }
            }
            a.pages[p.id] = pg; changed = true
        }
        a.pages = a.pages.filter { k, _ in nb.pages.contains { $0.id == k } }
        // the whole notebook
        let all = nb.pages.compactMap { p -> String? in
            let s = (ocr[p.id]?.lines.map(\.text) ?? []).joined(separator: " ")
            let d = a.pages[p.id]?.drawing ?? ""
            let x = (s + " " + d).trimmingCharacters(in: .whitespaces)
            return x.isEmpty ? nil : x
        }.joined(separator: "\n")
        var h: UInt64 = 5381
        for b in all.utf8 { h = (h &* 33) &+ UInt64(b) }
        let sig = "\(all.count):\(h)"
        if all.count >= 20, a.sig != sig, t.aiTitles || t.aiSummary || t.aiTags {
            if let info = await ask(NoteInfo.self, "Handwritten notes (may contain recognition mistakes):\n\(all.prefix(3000))") {
                a.title = info.title; a.summary = info.summary
                a.tags = Array(info.tags.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(4))
                a.sig = sig; changed = true
            }
        }
        guard changed else { return }
        save(a, u)
        await MainActor.run { NotificationCenter.default.post(name: .snIndexed, object: u) }
        // name an untitled notebook — only when it isn't open (renaming an open notebook would close it)
        if t.aiTitles, !nb.named, !a.title.isEmpty {
            await MainActor.run {
                let lib = Library.shared
                guard let it = lib.items.values.first(where: { $0.url.standardizedFileURL == u.standardizedFileURL }),
                      !UIState.shared.editors.allObjects.contains(where: { $0.itemID == it.id }) else { return }
                let clean = a.title.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "/", with: "-").trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters))
                if !clean.isEmpty { _ = lib.rename(it.id, to: String(clean.prefix(60))) }
            }
        }
    }

    static func ask<T: Generable>(_ type: T.Type, _ prompt: String) async -> T? {
        let et = Energy.begin(); defer { Energy.end("Apple Intelligence", et) }
        let s = LanguageModelSession(instructions: "You name and summarize a student's handwritten notes. Be short, concrete and factual. Fix obvious recognition mistakes in words.")
        return try? await s.respond(to: prompt, generating: type).content
    }
    /// iPadOS 27: show the model the page itself.
    static func look(_ img: CGImage) async -> DrawingInfo? {
        guard #available(iOS 27.0, *) else { return nil }
        let et = Energy.begin(); defer { Energy.end("Apple Intelligence", et) }
        let s = LanguageModelSession(instructions: "You describe drawings and diagrams from a student's notes. Be short and concrete.")
        return try? await s.respond(generating: DrawingInfo.self, options: GenerationOptions()) {
            "Describe this drawing from a notes page."
            Attachment(img)
        }.content
    }
}
