import SwiftUI

extension EditorController {
    /// Puts an earlier version back as one Undo step. The notebook as it was is kept as a version first.
    @discardableResult func restoreVersion(_ v: NotebookFile.Version) -> Bool {
        guard let old = NotebookFile.loadVersion(v), !old.pages.isEmpty else { return false }
        if NotebookFile.isBroken(pkg) {
            // the notebook itself couldn't be read: the version becomes the notebook (nothing was ever saved over the broken one)
            let u = pkg
            guard NotebookFile.queue.sync(execute: { NotebookFile.mend(u) }) else { return false }
            shp = nil; clearSel()
            nb = old; undoS = []; redoS = []; undoN = 0; redoN = 0
            pdf = NotebookFile.pdf(pkg)
            curPage = min(curPage, nb.pages.count - 1)
            changed(); flush()
            canvas?.rebuild()
            return true
        }
        flush()
        let u = pkg, n = nb.pages.count
        NotebookFile.queue.sync { NotebookFile.snapshot(u, pages: n, force: true) }
        canvas?.endTextEditing()
        let before = nb.pages, meta = (nb.index, nb.comments), was = nb.paper, shown = nb.pages[safe: curPage]
        let fr: [BoardFrame]?? = nb.share == nil ? .some(nb.frames) : nil
        nb.pages = old.pages; nb.index = old.index; nb.comments = old.comments
        // what goes with its pages: the paper they're on and a whiteboard's frames (left alone while it's shared)
        if nb.share == nil { nb.paper = old.paper; nb.frames = old.frames }
        tidyIndex()
        shp = nil; clearSel()
        pushStructural(before, "Restored a version", meta: meta, frames: fr, paper: nb.paper == was ? nil : was)
        if nb.isBoard { boardBack(shown) } else { canvas?.rebuild() }
        return true
    }
}

extension Library {
    /// A version as a new notebook next to the original (which isn't touched).
    @discardableResult func versionCopy(_ id: String, _ v: NotebookFile.Version) -> String? {
        guard let it = items[id], let old = NotebookFile.loadVersion(v) else { return nil }
        let f = DateFormatter(); f.dateFormat = "MMM d, h.mm a"
        let dest = unique("\(it.name) (\(f.string(from: v.date)))", ext: "snote", in: it.url.deletingLastPathComponent())
        let fm = FileManager.default
        NotebookFile.queue.sync {}
        guard (try? fm.copyItem(at: it.url, to: dest)) != nil else { try? fm.removeItem(at: dest); return nil }
        for n in [NotebookFile.versionsName, NotebookFile.journalName] { try? fm.removeItem(at: dest.appendingPathComponent(n)) }
        var nb = old; nb.named = true
        let ok = NotebookFile.queue.sync { NotebookFile.save(nb, at: dest) }
        scan()
        return ok ? items.values.first { $0.url.standardizedFileURL == dest.standardizedFileURL }?.id : nil
    }
    /// A version put back into a notebook that isn't open (the current one is kept as a version first).
    func restoreClosed(_ id: String, _ v: NotebookFile.Version) -> Bool {
        guard let it = items[id], let old = NotebookFile.loadVersion(v) else { return false }
        let u = it.url
        return NotebookFile.queue.sync { () -> Bool in
            let now = NotebookFile.read(u)
            // it can't be read: what's there is kept aside and the version takes its place
            if now.state == .broken { return NotebookFile.mend(u) && NotebookFile.save(old, at: u) }
            NotebookFile.snapshot(u, pages: now.nb.pages.count, force: true)
            var nb = now.nb
            nb.pages = old.pages; nb.index = old.index; nb.comments = old.comments
            if nb.share == nil { nb.paper = old.paper; nb.frames = old.frames }
            return NotebookFile.save(nb, at: u)
        }
    }
}

/// Earlier copies of a notebook, by day: put one back, or open it as a copy.
struct VersionsSheet: View {
    let id: String
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @State private var list: [NotebookFile.Version] = []
    @State private var pick: NotebookFile.Version?

    var body: some View {
        let days = Dictionary(grouping: list) { Calendar.current.startOfDay(for: $0.date) }.sorted { $0.key > $1.key }
        NavigationStack {
            List {
                if list.isEmpty {
                    ContentUnavailableView("No versions yet", systemImage: "clock.arrow.circlepath", description: Text("A copy is kept every 15 minutes while you write."))
                }
                ForEach(days, id: \.key) { day, vs in
                    Section(day.formatted(.dateTime.weekday(.wide).month().day())) {
                        ForEach(vs) { v in
                            Button { pick = v } label: {
                                HStack {
                                    VStack(alignment: .leading, spacing: 2) {
                                        Text(v.date.formatted(date: .omitted, time: .shortened)).foregroundStyle(Color.primary)
                                        Text("\(v.pages) page\(v.pages == 1 ? "" : "s") · \(v.date.formatted(.relative(presentation: .named)))").font(.caption).foregroundStyle(.secondary)
                                    }
                                    Spacer()
                                    Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                                }
                            }
                        }
                    }
                }
            }
            .navigationTitle("Versions").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { ui.modal = nil }.appButton(prominent: true) } }
            .confirmationDialog(pick.map { "Version from \($0.date.formatted(date: .abbreviated, time: .shortened))" } ?? "",
                                isPresented: Binding(get: { pick != nil }, set: { if !$0 { pick = nil } }), titleVisibility: .visible, presenting: pick) { v in
                Button("Restore this version") { restore(v) }
                Button("Open as a copy") { copy(v) }
            } message: { _ in Text("Restoring keeps the notebook as it is now as a version too, and Undo takes it back.") }
        }
        .onAppear { if let it = lib.items[id] { list = NotebookFile.versions(it.url) } }
    }

    func restore(_ v: NotebookFile.Version) {
        let ok = Tools.editor(id).map { $0.restoreVersion(v) } ?? lib.restoreClosed(id, v)
        ui.modal = nil
        ui.say(ok ? "Version restored" : "That version couldn't be read")
    }
    func copy(_ v: NotebookFile.Version) {
        let nid = lib.versionCopy(id, v)
        ui.modal = nil
        if let nid { lib.openDoc(nid); ui.say("Opened as a copy") } else { ui.say("That version couldn't be read") }
    }
}
