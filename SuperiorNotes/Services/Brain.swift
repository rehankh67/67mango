import UIKit
import FoundationModels

/// Apple's on-device language model (Apple Intelligence): titles, summaries, tags, and — on iPadOS 27 — a look at
/// drawings. Private, offline, free. Runs after a notebook's handwriting has been read, one job at a time.
@Generable struct NoteInfo {
    @Guide(description: "A descriptive title naming the topic, 2 to 5 words, in Title Case — not the first words of the notes. No quotes or trailing period.")
    var title: String
    @Guide(description: "One or two plain sentences on what the notes cover.")
    var summary: String
    @Guide(description: "Up to four short lowercase topic tags.")
    var tags: [String]
    @Guide(description: "Two other good titles, different in wording from the first.")
    var others: [String]
    @Guide(description: "True only if your title would describe these notes clearly better than their current name.")
    var better: Bool
}
@Generable struct PageInfo {
    @Guide(description: "A descriptive 2 to 5 word title naming what this page is about, in Title Case — not its first words. No quotes or trailing period.")
    var title: String
    @Guide(description: "One short sentence describing what is on this page.")
    var summary: String
    @Guide(description: "This page's headings for a table of contents: section titles (level 1) and their parts like 'Ingredients' or 'Steps' (level 2), rarely level 3. Never list items, single words or fragments. Usually 1 to 5. Empty if the page has none.")
    var headings: [Heading]
}
@Generable struct Heading {
    @Guide(description: "1 for a main topic, 2 for a subtopic under it, 3 for a detail under that.")
    var level: Int
    @Guide(description: "The heading, 1 to 6 words, in Title Case, spelled correctly in your own words (fix recognition mistakes like 'In redients' → 'Ingredients').")
    var title: String
    @Guide(description: "Where it starts: the line reference exactly as given, like L4.")
    var line: String
}
@Generable struct Contents {
    @Guide(description: "A table of contents: only real headings — each section's title (level 1) and its parts like 'Ingredients' or 'Steps' (level 2), rarely level 3. Never list items, ingredients, single words or fragments. Usually 2 to 6 per page.")
    var headings: [Heading]
}
@Generable struct DrawingInfo {
    @Guide(description: "A 2 to 6 word title for what is drawn, e.g. 'Free body diagram of beam'.")
    var title: String
    @Guide(description: "One sentence describing the drawing and any labels on it.")
    var description: String
}

struct AIPage: Codable { var sig: String; var title: String; var drawing: String? = nil; var summary: String? = nil; var heads: [AIHeading]? = nil }
struct AIHeading: Codable, Hashable { var level: Int; var title: String; var page: Int; var y: Double; var box: [Double]? = nil }
struct AINote: Codable { var sig: String = ""; var title: String = ""; var summary: String = ""; var tags: [String] = []; var pages: [String: AIPage] = [:]; var v: Int? = nil; var others: [String]? = nil
    var outline: [AIHeading]? = nil; var better: Bool? = nil; var offered: String? = nil }

enum Brain {
    static func load(_ u: URL) -> AINote? {
        (try? Data(contentsOf: u.appendingPathComponent("ai.json"))).flatMap { try? JSONDecoder().decode(AINote.self, from: $0) }
    }
    static func save(_ a: AINote, _ u: URL) {
        if Vault.isSealed(u) { return }      // nothing about a locked notebook is written in plain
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
        if Vault.isSealed(u) { return }      // a locked notebook isn't summarised (nothing about it is sent or kept)
        let t = await Settings.shared.t
        let cloud = await MainActor.run { t.cloudNotes && AI.ready }
        guard !t.aiOff, (t.ai && status.ok) || cloud, t.aiTitles || t.aiPageTitles || t.aiSummary || t.aiTags || t.aiDrawings || t.aiOutline else { return }
        let nb = NotebookFile.load(u), ocr = OCR.load(u)
        var a = load(u) ?? AINote()
        if a.v != OCR.version { a = AINote(); a.v = OCR.version }   // made from an older reading: start over
        var changed = false
        // pages
        for p in nb.pages {
            let text = (ocr[p.id]?.lines.map(\.text) ?? []).joined(separator: "\n")
            let sig = OCR.sig(p)
            if a.pages[p.id]?.sig == sig { continue }
            var pg = AIPage(sig: sig, title: "")
            if text.count >= 12, t.aiPageTitles || t.aiOutline {
                let lines = ocr[p.id]?.lines ?? []
                let listing = lines.enumerated().map { "L\($0.offset + 1) \($0.element.text)" }.joined(separator: "\n")
                let r = await pageInfo("One page of handwritten notes, line by line with references (may contain recognition mistakes):\n\(listing.prefix(1800))", cloud: cloud)
                pg.title = r?.title ?? ""; pg.summary = r?.summary
                var seen = Set<String>()
                pg.heads = (r?.headings ?? []).compactMap { h -> AIHeading? in
                    let ref = h.line.trimmingCharacters(in: .whitespaces).uppercased().replacingOccurrences(of: "P\\d+\\.", with: "", options: .regularExpression)
                    guard let n = Int(ref.dropFirst()), ref.hasPrefix("L"), n >= 1, n <= lines.count else { return nil }
                    let tt = Brain.clean(h.title)
                    guard tt.filter(\.isLetter).count >= 3, seen.insert(tt.lowercased()).inserted else { return nil }
                    return AIHeading(level: max(1, min(3, h.level)), title: tt, page: 0, y: lines[n - 1].box[1], box: lines[n - 1].box)
                }.prefix(8).sorted { $0.y < $1.y }
            } else if t.aiDrawings, p.strokes.count >= 8, canSee || cloud, let img = PageRenderer.image(page: p, nb: nb, pkg: u, width: 900, background: false).cgImage {
                if cloud, let d = try? await AI.json("You describe drawings from a student's notes. Reply as JSON {\"title\": \"2-6 words\", \"description\": \"one sentence\"}.",
                                                       [["type": "text", "text": "Describe this drawing."], AI.image(UIImage(cgImage: img)) ?? [:]], purpose: "Titles & contents") {
                    pg.title = Brain.clean(d["title"] as? String ?? ""); pg.drawing = d["description"] as? String
                } else if !cloud, let d = await look(img) { pg.title = d.title; pg.drawing = d.description }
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
            let current = await MainActor.run { Library.shared.items.values.first { $0.url.standardizedFileURL == u.standardizedFileURL }?.name ?? "" }
            if let info = await noteInfo("Current name: \(current)\nHandwritten notes (may contain recognition mistakes):\n\(all.prefix(3000))", cloud: cloud) {
                a.better = info.better
                a.title = info.title; a.summary = info.summary
                a.tags = Array(info.tags.map { $0.lowercased().trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }.prefix(4))
                a.others = info.others.map(Brain.clean).filter { !$0.isEmpty }
                a.sig = sig; changed = true
            }
        }
        // contents: every page's headings, in page order (each page is done on its own, so long notebooks work too)
        if t.aiOutline {
            let o = nb.pages.enumerated().flatMap { (pi, p) in (a.pages[p.id]?.heads ?? []).map { var h = $0; h.page = pi; return h } }
            if o != (a.outline ?? []) { a.outline = o; changed = true }
        }
        guard changed else { return }
        save(a, u)
        await MainActor.run { NotificationCenter.default.post(name: .snIndexed, object: u) }
        // name an untitled notebook — only when it isn't open (renaming an open notebook would close it)
        await MainActor.run { AICache.shared.reload(u) }
        if t.aiSuggest, a.better == true, !a.title.isEmpty, a.offered != a.title {
            let title = Brain.clean(a.title)
            var b = a; b.offered = a.title; save(b, u)
            await MainActor.run {
                let lib = Library.shared
                guard let it = lib.items.values.first(where: { $0.url.standardizedFileURL == u.standardizedFileURL }),
                      !Brain.isDefault(it.name), it.name.lowercased() != title.lowercased() else { return }
                UIState.shared.say("Better name for “\(it.name)”: \(title)", action: ("Rename", { _ = lib.rename(it.id, to: title) }))
            }
        }
        if t.aiTitles, !a.title.isEmpty {
            await MainActor.run {
                let lib = Library.shared
                guard let it = lib.items.values.first(where: { $0.url.standardizedFileURL == u.standardizedFileURL }),
                      !nb.named || Brain.isDefault(it.name),
                      !UIState.shared.editors.allObjects.contains(where: { $0.itemID == it.id }) else { return }
                let c = Brain.clean(a.title)
                if !c.isEmpty { _ = lib.rename(it.id, to: c) }
            }
        }
    }

    /// Names the app (or you) gave without thinking: "Untitled", "Notes Dec 1", "Quick Note 3", "New Notebook"…
    static func isDefault(_ name: String) -> Bool {
        name.trimmingCharacters(in: .whitespaces).range(of: #"^(untitled|new notebook|quick ?notes?|notes|notebook|my work)( notebook| pdf)?( [a-z]{3,9}\.? \d{1,2})?( \d+)?$"#,
                                                         options: [.regularExpression, .caseInsensitive]) != nil
    }
    /// Every name the model suggested for this notebook (best first), minus the one it already has.
    @MainActor static func names(_ it: Item) -> [String] {
        guard let a = AICache.shared.info[it.id] else { return [] }
        var seen = Set([it.name.lowercased()]), out: [String] = []
        for n in [a.title] + (a.others ?? []) { let c = clean(n); if !c.isEmpty, seen.insert(c.lowercased()).inserted { out.append(c) } }
        return out
    }
    /// A fresh name on request (Rename → Generate): a suggestion already made, or one made now from the
    /// handwriting, or from a picture of the first page when there's no text (a PDF, a drawing).
    @MainActor static func generate(_ it: Item, fresh: Bool = false) async -> String? {
        if Power.aiOff { return nil }
        if !fresh, let n = names(it).first { return n }
        let u = it.url, t = Settings.shared.t
        let cloud = AI.ready && (t.cloudNotes || !status.ok)
        let text = await Task.detached(priority: .userInitiated) { () -> String in
            let nb = NotebookFile.load(u), ocr = OCR.load(u)
            return nb.pages.compactMap { ocr[$0.id]?.lines.map(\.text).joined(separator: " ") }.joined(separator: "\n")
        }.value
        if text.count >= 12, cloud || status.ok,
           let i = await noteInfo("Current name: \(it.name)\nNotes (may contain recognition mistakes):\n\(text.prefix(3000))", cloud: cloud) {
            let c = clean(i.title); if !c.isEmpty { return c }
        }
        guard AI.ready else { UIState.shared.say(status.ok ? "Nothing written to name it by yet" : "Set up the AI service in Settings to name this"); return nil }
        let img = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            let nb = NotebookFile.load(u); guard let p = nb.pages.first else { return nil }
            return PageRenderer.image(page: p, nb: nb, pkg: u, width: 900)
        }.value
        guard let img, let n = try? await Claude.title(for: img) else { return nil }
        let c = clean(n); return c.isEmpty ? nil : c
    }

    /// The suggested name for a notebook, if it has a default name and the model came up with something.
    @MainActor static func suggestion(_ it: Item) -> String? {
        guard it.type == .notebook || it.type == .pdf, isDefault(it.name) || Exporter.unnamed(it.name) else { return nil }
        guard let t = AICache.shared.info[it.id]?.title, !t.isEmpty, t.lowercased() != it.name.lowercased() else { return nil }
        return clean(t)
    }
    static func clean(_ t: String) -> String {
        String(t.replacingOccurrences(of: "\"", with: "").replacingOccurrences(of: "/", with: "-")
            .trimmingCharacters(in: .whitespacesAndNewlines.union(.punctuationCharacters)).prefix(60))
    }

    // MARK: one interface, two engines (Apple Intelligence on the iPad, or the AI service from Settings)
    struct PI { var title: String; var summary: String; var headings: [(level: Int, title: String, line: String)] }
    struct NI { var title: String; var summary: String; var tags: [String]; var others: [String]; var better: Bool }
    static let titleRules = "A title names the topic the way a heading would; it never just repeats the first words (\"Bake a cake, 2 cups flour\" → \"Cake Recipe\"; \"torque = r x F\" → \"Torque\")."
    static func pageInfo(_ prompt: String, cloud: Bool) async -> PI? {
        if cloud {
            guard let o = try? await AI.json("You title handwritten note pages. \(titleRules) Reply as JSON: {\"title\": \"2-5 words, Title Case\", \"summary\": \"one short sentence\", \"headings\": [{\"level\": 1, \"title\": \"...\", \"line\": \"L3\"}]} — headings are only real section titles (level 1) and their parts (level 2), spelled correctly; never list items or fragments.",
                                             [["type": "text", "text": prompt]], purpose: "Titles & contents") else { return nil }
            let hs = ((o["headings"] as? [[String: Any]]) ?? []).map { (level: ($0["level"] as? NSNumber)?.intValue ?? 1, title: $0["title"] as? String ?? "", line: $0["line"] as? String ?? "") }
            return PI(title: o["title"] as? String ?? "", summary: o["summary"] as? String ?? "", headings: hs)
        }
        guard let r = await ask(PageInfo.self, prompt) else { return nil }
        return PI(title: r.title, summary: r.summary, headings: r.headings.map { (level: $0.level, title: $0.title, line: $0.line) })
    }
    static func noteInfo(_ prompt: String, cloud: Bool) async -> NI? {
        if cloud {
            guard let o = try? await AI.json("You title and summarize a student's handwritten notes. \(titleRules) Reply as JSON: {\"title\": \"2-5 words\", \"summary\": \"1-2 sentences\", \"tags\": [\"up to 4 lowercase topics\"], \"others\": [\"two other titles\"], \"better\": true if your title is clearly better than the current name}.",
                                             [["type": "text", "text": prompt]], purpose: "Titles & contents") else { return nil }
            return NI(title: o["title"] as? String ?? "", summary: o["summary"] as? String ?? "", tags: o["tags"] as? [String] ?? [],
                      others: o["others"] as? [String] ?? [], better: o["better"] as? Bool ?? false)
        }
        guard let r = await ask(NoteInfo.self, prompt) else { return nil }
        return NI(title: r.title, summary: r.summary, tags: r.tags, others: r.others, better: r.better)
    }

    static func ask<T: Generable>(_ type: T.Type, _ prompt: String) async -> T? {
        let et = Energy.begin(); defer { Energy.end("Apple Intelligence", et) }
        let s = LanguageModelSession(instructions: """
            You title and summarize handwritten notes. A title names the topic the way a heading would; it never just repeats \
            the first words. Examples: "Bake a cake, 2 cups flour, 1 egg" → "Cake Recipe"; "torque = r x F, moment of inertia" → \
            "Torque and Moment of Inertia"; "buy milk, call mom, finish lab" → "To-Do List"; "Exam 2 Friday, ch 4-6" → \
            "Exam 2 Plan". Be short, concrete and factual. Quietly fix obvious recognition mistakes in words.
            """)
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

/// What the model said about each notebook, for the library, tabs and menus (main thread).
@MainActor final class AICache: ObservableObject {
    static let shared = AICache()
    @Published private(set) var info: [String: AINote] = [:]     // by item id
    func reload(_ u: URL) {
        guard let it = Library.shared.items.values.first(where: { $0.url.standardizedFileURL == u.standardizedFileURL }) else { return }
        info[it.id] = Brain.load(u)
    }
    /// Small files (ai.json); called after each library scan so renames and moves keep their info.
    func reloadAll(_ items: [String: Item]? = nil) {
        var d: [String: AINote] = [:]
        for it in (items ?? Library.shared.items).values where it.type == .notebook || it.type == .pdf {
            if let a = Brain.load(it.url) { d[it.id] = a }
        }
        info = d
    }
    var allTags: [String] { Array(Set(info.values.flatMap(\.tags))).sorted() }
}

@Generable struct FixedLines {
    @Guide(description: "The corrected lines: exactly as many as given, in the same order, one per input line.")
    var lines: [String]
}

/// Fixes misreadings like "put in foo 40 minutes" → "put in for 40 minutes".
/// 1. Every device: of all the guesses for a line, prefer the one whose words are real words.
/// 2. With Apple Intelligence: the model reads the page's lines together and corrects words from context —
///    but a change is only kept if the new word is one of the other guesses, or one letter away from what was read,
///    so it can't invent things. The original reading stays searchable.
enum Fixer {
    static func fix(_ lines: [OCRLine]) async -> [OCRLine] {
        guard !lines.isEmpty else { return lines }
        var out = lines
        // 1. real words win
        for k in out.indices {
            let cands = [out[k].text] + (out[k].alts ?? []).filter { $0.contains(" ") == out[k].text.contains(" ") }
            var best = out[k].text, bestScore = await score(best)
            for c in cands.dropFirst().prefix(8) where c.count >= out[k].text.count / 2 {
                let sc = await score(c)
                if sc > bestScore + 0.15 { best = c; bestScore = sc }
            }
            if best != out[k].text { out[k].alts = (out[k].alts ?? []) + [out[k].text]; out[k].text = best }
        }
        // 2. the sentence makes sense
        let t = await Settings.shared.t
        let cloud = await MainActor.run { t.cloudNotes && AI.ready }
        if cloud, t.aiFix {
            let numbered = out.enumerated().map { "\($0.offset + 1). \($0.element.text)" }.joined(separator: "\n")
            if let o = try? await AI.json("These lines were read from handwriting and may contain misreadings (\"foo\" for \"for\", \"Z\" for \"2\"). Correct only clear misreadings; keep wording, numbers, symbols and the line count. Reply as JSON {\"lines\": [\"line 1\", …]}.",
                                          [["type": "text", "text": numbered]], purpose: "Fixing mistakes"), let ls = o["lines"] as? [String], ls.count == out.count {
                for k in out.indices where ls[k] != out[k].text && allowed(from: out[k], to: ls[k]) {
                    out[k].alts = (out[k].alts ?? []) + [out[k].text]; out[k].text = ls[k]; out[k].src = (out[k].src ?? "") + "+fixed"
                }
            }
            return out
        }
        guard !t.aiOff, t.ai, t.aiFix, Brain.status.ok else { return out }
        let et = Energy.begin(); defer { Energy.end("Apple Intelligence", et) }
        let numbered = out.enumerated().map { "\($0.offset + 1). \($0.element.text)" }.joined(separator: "\n")
        let s = LanguageModelSession(instructions: """
            These lines were read from a student's handwriting by a recognizer that sometimes misreads letters \
            ("foo" for "for", "Z" for "2", "boown" for "brown", "rn" for "m"). Correct only clear misreadings so each \
            line says what was most likely written. Keep the wording, numbers, symbols and line count. Don't add or \
            remove words, don't rephrase, don't complete sentences.
            """)
        guard let r = try? await s.respond(to: numbered, generating: FixedLines.self).content, r.lines.count == out.count else { return out }
        for k in out.indices {
            let fixed = r.lines[k].replacingOccurrences(of: #"^\s*\d+[.)]\s*"#, with: "", options: .regularExpression)
            if fixed != out[k].text, allowed(from: out[k], to: fixed) {
                out[k].alts = (out[k].alts ?? []) + [out[k].text]
                out[k].text = fixed
                out[k].src = (out[k].src ?? "") + "+fixed"
            }
        }
        return out
    }
    /// Same number of words, and each changed word is another guess or one letter away.
    static func allowed(from l: OCRLine, to new: String) -> Bool {
        let a = l.text.split(separator: " ").map(String.init), b = new.split(separator: " ").map(String.init)
        guard !b.isEmpty else { return false }
        // words joined or split ("In redients" → "Ingredients"), or a few letters fixed: same letters, nearly
        let la = Words.split(l.text).joined(), lb = Words.split(new).joined()
        if abs(a.count - b.count) <= 2, lev(la, lb) <= max(2, la.count / 8) { return true }
        guard a.count == b.count else { return false }
        let pool = l.words
        for (x, y) in zip(a, b) where x != y {
            let wx = Words.split(x).joined(), wy = Words.split(y).joined()
            if wx == wy { continue }                                   // only case or punctuation changed
            if pool.contains(wy) { continue }                           // another engine read it that way
            if lev(wx, wy) > 1 || wy.count < 2 { return false }
        }
        return true
    }
    static func lev(_ a: String, _ b: String) -> Int {
        let x = Array(a), y = Array(b)
        if x.isEmpty { return y.count }; if y.isEmpty { return x.count }
        var prev = Array(0...y.count)
        for i in 1...x.count {
            var cur = [i] + Array(repeating: 0, count: y.count)
            for j in 1...y.count { cur[j] = min(prev[j] + 1, cur[j - 1] + 1, prev[j - 1] + (x[i - 1] == y[j - 1] ? 0 : 1)) }
            prev = cur
        }
        return prev[y.count]
    }
    /// Share of a line's words that are real words (numbers count as fine).
    @MainActor static func score(_ s: String) -> Double {
        let ws = Words.split(s).filter { !$0.allSatisfy(\.isNumber) }
        guard !ws.isEmpty else { return 1 }
        let tc = UITextChecker(), lang = HW.lang.replacingOccurrences(of: "-", with: "_")
        let ok = ws.filter { w in
            tc.rangeOfMisspelledWord(in: w, range: NSRange(location: 0, length: (w as NSString).length), startingAt: 0, wrap: false, language: lang).location == NSNotFound
        }
        return Double(ok.count) / Double(ws.count)
    }
}
