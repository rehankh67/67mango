import SwiftUI
import PencilKit

@MainActor
final class EditorModel: ObservableObject {
    let doc: NotebookDocument
    weak var host: CanvasHostView?
    @Published var pageIndex = 0
    @Published var revision = 0
    @Published var title: String
    @Published var selectedMark: UUID?
    @Published var openComment: NoteComment?
    @Published var busy = false
    @Published var tutorError: String?
    var dirty = false

    init(doc: NotebookDocument) {
        self.doc = doc
        title = doc.title
    }

    var pageCount: Int { doc.meta.pages.count }

    func saveNow() {
        guard dirty else { return }
        dirty = false
        doc.save()
    }

    /// Called when leaving the notebook: save, thumbnail, PDF copy, handwriting index.
    func close() {
        if let h = host { doc.drawing = h.canvas.drawing }
        dirty = true
        saveNow()
        doc.writeThumbnail()
        Exporter.writeSiblingCopy(doc)
        let d = doc
        Task { await HandwritingIndex.update(d) }
    }

    private func pagesChanged() {
        host?.setDrawing(doc.drawing)
        host?.reloadPages()
        dirty = true
        saveNow()
        revision += 1
    }

    // MARK: pages
    func addPage(after i: Int, paper: PaperKind? = nil) {
        if let h = host { doc.drawing = h.canvas.drawing }
        let p = paper ?? (i < doc.meta.pages.count ? doc.paper(for: doc.meta.pages[i]) : doc.meta.paper)
        doc.insertPage(at: i + 1, paper: p)
        pagesChanged()
        DispatchQueue.main.async { self.host?.scroll(toPage: i + 1) }
    }
    func duplicatePage(_ i: Int) { if let h = host { doc.drawing = h.canvas.drawing }; doc.duplicatePage(i); pagesChanged() }
    func deletePage(_ i: Int) { if let h = host { doc.drawing = h.canvas.drawing }; doc.deletePage(i); pagesChanged() }
    func setPaper(_ k: PaperKind, page i: Int?) {
        if let i { doc.meta.pages[i].paper = k == doc.meta.paper ? nil : k }
        else { doc.meta.paper = k; for j in doc.meta.pages.indices { doc.meta.pages[j].paper = nil } }
        pagesChanged()
    }
    func go(to i: Int) { host?.scroll(toPage: i) }

    // MARK: comments
    func addComment(at p: CGPoint) {
        let c = NoteComment(point: p)
        doc.meta.comments.append(c)
        host?.refreshOverlay()
        openComment = c
    }
    func saveComment(_ c: NoteComment) {
        if let i = doc.meta.comments.firstIndex(where: { $0.id == c.id }) { doc.meta.comments[i] = c }
        dirty = true; saveNow(); host?.refreshOverlay(); revision += 1
    }
    func deleteComment(_ id: UUID) {
        doc.meta.comments.removeAll { $0.id == id }
        dirty = true; saveNow(); host?.refreshOverlay(); revision += 1
    }
    func dropEmptyComment(_ id: UUID) {
        if let c = doc.meta.comments.first(where: { $0.id == id }), c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, (c.ink.flatMap { try? PKDrawing(data: $0) }?.strokes.isEmpty ?? true) {
            deleteComment(id)
        }
    }

    // MARK: tutor
    func selectMark(_ id: UUID?, scroll: Bool) {
        selectedMark = id
        host?.refreshOverlay()
        if scroll, let id, let m = doc.meta.tutorMarks.first(where: { $0.id == id }) {
            host?.scroll(toPage: doc.pageIndex(at: m.rect.midY), y: m.rect.minY)
        }
    }
    func toggleDone(_ id: UUID) {
        if let i = doc.meta.tutorMarks.firstIndex(where: { $0.id == id }) { doc.meta.tutorMarks[i].done.toggle() }
        dirty = true; saveNow(); host?.refreshOverlay(); revision += 1
    }
    func clearMarks() {
        doc.meta.tutorMarks.removeAll(); selectedMark = nil
        dirty = true; saveNow(); host?.refreshOverlay(); revision += 1
    }
    func clearChat() {
        doc.meta.tutorChat.removeAll(); clearMarks()
    }

    func askClaude(_ text: String, mode: String?) async {
        guard !busy else { return }
        if let h = host { doc.drawing = h.canvas.drawing }
        let frames = doc.frames
        guard pageIndex < frames.count else { return }
        let f = frames[pageIndex]
        let shown = text.isEmpty ? (Claude.modes.first { $0.id == mode }?.title ?? "Check my work") : text
        let prompt = (mode.flatMap { Claude.modePrompts[$0] } ?? "") + (text.isEmpty ? "" : "\n\nStudent: \(text)")
        let history = doc.meta.tutorChat
        doc.meta.tutorChat.append(TutorMessage(role: "user", text: shown))
        revision += 1
        busy = true; tutorError = nil
        defer { busy = false; revision += 1 }
        let image = doc.renderPage(f, width: 1000)
        let units = Int((f.rect.height * 1000 / DocGeometry.width).rounded())
        do {
            let r = try await Claude.ask(image: image, imageHeightUnits: units, history: history, prompt: prompt)
            let k = DocGeometry.width / 1000
            var ids: [UUID] = []
            var n = (doc.meta.tutorMarks.map { $0.number }.max() ?? 0)
            for m in r.marks {
                guard let b = m["box"] as? [Double], b.count == 4 else { continue }
                n += 1
                let rect = CGRect(x: CGFloat(min(b[0], b[2])) * k, y: f.rect.minY + CGFloat(min(b[1], b[3])) * k,
                                  width: CGFloat(abs(b[2] - b[0])) * k, height: CGFloat(abs(b[3] - b[1])) * k)
                let mark = TutorMark(number: n, page: pageIndex, rect: rect,
                                     kind: m["kind"] as? String ?? "note", shape: m["shape"] as? String ?? "box",
                                     title: m["title"] as? String ?? "", explain: m["explain"] as? String ?? "",
                                     hint: m["hint"] as? String ?? "", fix: m["fix"] as? String ?? "")
                doc.meta.tutorMarks.append(mark); ids.append(mark.id)
            }
            doc.meta.tutorChat.append(TutorMessage(role: "assistant", text: r.text, markIDs: ids))
            dirty = true; saveNow(); host?.refreshOverlay()
        } catch {
            tutorError = error.localizedDescription
            doc.meta.tutorChat.removeLast()
        }
    }

    func nameWithClaude(store: LibraryStore) async {
        if let h = host { doc.drawing = h.canvas.drawing }
        guard let f = doc.frames.first else { return }
        busy = true; defer { busy = false }
        let img = doc.renderPage(f, width: 900)
        do {
            let r = try await Claude.ask(image: img, imageHeightUnits: Int(f.rect.height * 900 / DocGeometry.width), history: [],
                                         prompt: "Ignore tutoring. Give this notebook a short, specific file title (2-6 words, no date, no quotes) from what is written. Put only the title in \"reply\" and no marks.")
            let t = r.text.trimmingCharacters(in: .whitespacesAndNewlines.union(CharacterSet(charactersIn: "\"."))).prefix(60)
            if !t.isEmpty { rename(String(t), store: store) }
        } catch { tutorError = error.localizedDescription }
    }

    func rename(_ name: String, store: LibraryStore) {
        let n = name.trimmingCharacters(in: .whitespaces)
        guard !n.isEmpty, n != doc.title else { return }
        saveNow()
        let oldPDF = doc.url.deletingPathExtension().appendingPathExtension("pdf")
        let dest = store.uniqueURL(n, ext: NotebookDocument.ext, in: doc.url.deletingLastPathComponent())
        do {
            try FileManager.default.moveItem(at: doc.url, to: dest)
            if FileManager.default.fileExists(atPath: oldPDF.path) { try? FileManager.default.moveItem(at: oldPDF, to: dest.deletingPathExtension().appendingPathExtension("pdf")) }
            doc.url = dest
            title = doc.title
            store.touch()
        } catch {}
    }
}
