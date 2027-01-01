import AppIntents
import CoreSpotlight
import SwiftUI

// Shortcuts and Siri, the widget's links, iPad search, and the keyboard.

/// What a shortcut, the widget or a link asks the app to do.
@MainActor enum Quick {
    /// superiornotes://new · board · record · search · open?id=…  (the widget's buttons)
    static func handle(_ u: URL) -> Bool {
        guard u.scheme == "superiornotes", let h = u.host else { return false }
        switch h {
        case "new": newNote()
        case "board": if let id = Library.shared.newBoard("Untitled whiteboard", in: nil) { open(id) }
        case "record":
            // any web page or app can open a link, so the microphone waits for a tap here
            UIState.shared.recordAsk = true
        case "search": Library.shared.go(.library(nil))
        case "open": if let id = URLComponents(url: u, resolvingAgainstBaseURL: false)?.queryItems?.first(where: { $0.name == "id" })?.value { open(id) }
        default: return false
        }
        return true
    }
    static func open(_ id: String) {
        guard Library.shared.items[id] != nil else { UIState.shared.say("That notebook isn't in your library any more"); return }
        UIState.shared.modal = nil
        Library.shared.openDoc(id)
    }
    @discardableResult static func newNote(_ name: String? = nil, record: Bool = false, in folder: String? = nil) -> String? {
        let f = DateFormatter(); f.dateFormat = "MMM d"
        let n = name?.trimmingCharacters(in: .whitespacesAndNewlines) ?? ""
        guard let id = Library.shared.newNotebook(n.isEmpty ? "Notes \(f.string(from: Date()))" : n, in: folder, paper: nil, size: Settings.shared.t.lastSize) else { return nil }
        open(id)
        if record { Task { try? await Task.sleep(for: .milliseconds(700)); if let ed = UIState.shared.editors.allObjects.first(where: { $0.itemID == id && !$0.gone }), Recorder.shared.item == nil { await Recorder.shared.start(ed) } } }
        return id
    }
}

struct NotebookEntity: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Notebook"
    static let defaultQuery = NotebookQuery()
    let id: String
    let name: String
    let place: String
    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)", subtitle: "\(place)") }
}
struct NotebookQuery: EntityStringQuery {
    @MainActor private func all() -> [NotebookEntity] {
        let l = Library.shared
        return l.allDocs.filter { !Locks.isLocked($0.id) }.sorted { $0.modified > $1.modified }.map { NotebookEntity(id: $0.id, name: $0.name, place: l.path($0.parent).map(\.name).joined(separator: " › ")) }
    }
    @MainActor func entities(for ids: [String]) async throws -> [NotebookEntity] { let s = Set(ids); return all().filter { s.contains($0.id) } }
    @MainActor func entities(matching q: String) async throws -> [NotebookEntity] { all().filter { $0.name.localizedCaseInsensitiveContains(q) } }
    @MainActor func suggestedEntities() async throws -> [NotebookEntity] { Array(all().prefix(20)) }
}
struct NewNoteIntent: AppIntent {
    static let title: LocalizedStringResource = "New note"
    static let description = IntentDescription("Makes a notebook and opens it, ready to write.")
    static let openAppWhenRun = true
    @Parameter(title: "Name") var name: String?
    @Parameter(title: "Record sound", default: false) var record: Bool
    @MainActor func perform() async throws -> some IntentResult { Quick.newNote(name, record: record); return .result() }
}
struct OpenNotebookIntent: AppIntent {
    static let title: LocalizedStringResource = "Open notebook"
    static let openAppWhenRun = true
    @Parameter(title: "Notebook") var notebook: NotebookEntity
    @MainActor func perform() async throws -> some IntentResult { Quick.open(notebook.id); return .result() }
}
struct NoteShortcuts: AppShortcutsProvider {
    static var appShortcuts: [AppShortcut] {
        AppShortcut(intent: NewNoteIntent(), phrases: ["New note in \(.applicationName)", "Start a note in \(.applicationName)"], shortTitle: "New note", systemImageName: "square.and.pencil")
        AppShortcut(intent: OpenNotebookIntent(), phrases: ["Open a notebook in \(.applicationName)"], shortTitle: "Open notebook", systemImageName: "book")
    }
}

/// Notebooks in the iPad's own search: names, typed text and handwriting. Kept on the iPad; locked notebooks are never in it.
enum Spotlight {
    private static let key = "sn.spotlight"
    static let domain = "notebooks"
    nonisolated(unsafe) private static var work: Task<Void, Never>?
    @MainActor static func soon() {
        work?.cancel()
        let docs = Library.shared.allDocs.filter { !Locks.isLocked($0.id) && !Vault.isSealed($0.url) }
        work = Task.detached(priority: .background) {
            try? await Task.sleep(for: .seconds(20))
            if !Task.isCancelled { await refresh(docs) }
        }
    }
    /// Only what changed since last time.
    static func refresh(_ docs: [Item]) async {
        guard CSSearchableIndex.isIndexingAvailable() else { return }
        let ix = CSSearchableIndex(name: "notes")
        var was = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        func at(_ u: URL, _ n: String) -> Double { u.appendingPathComponent(n).changedAt?.timeIntervalSinceReferenceDate ?? 0 }
        let have = Set(docs.map(\.id)), gone = was.keys.filter { !have.contains($0) }
        if !gone.isEmpty { try? await ix.deleteSearchableItems(withIdentifiers: gone); for g in gone { was[g] = nil } }
        for it in docs {
            if Task.isCancelled { break }
            let now = max(at(it.url, NotebookFile.mainName), at(it.url, "ocr.json"))
            guard was[it.id] != now, !Vault.isSealed(it.url) else { continue }
            let a = CSSearchableItemAttributeSet(contentType: .content)
            a.title = it.name; a.contentModificationDate = it.modified
            let t = SearchText.get(it.url)
            a.textContent = String((t.bits.map(\.text) + SearchText.lines(it.url).map(\.text)).joined(separator: "\n").prefix(60_000))
            a.contentDescription = Brain.load(it.url)?.summary ?? it.id.split(separator: "/").dropLast().joined(separator: " › ")
            a.thumbnailURL = NotebookFile.thumbURL(it.url)
            guard (try? await ix.indexSearchableItems([CSSearchableItem(uniqueIdentifier: it.id, domainIdentifier: domain, attributeSet: a)])) != nil else { break }
            was[it.id] = now
        }
        UserDefaults.standard.set(was, forKey: key)
    }
    /// A notebook was locked: out of the search at once.
    static func forget(_ ids: [String]) {
        var was = UserDefaults.standard.dictionary(forKey: key) as? [String: Double] ?? [:]
        for i in ids { was[i] = nil }
        UserDefaults.standard.set(was, forKey: key)
        CSSearchableIndex(name: "notes").deleteSearchableItems(withIdentifiers: ids) { _ in }
    }
}

/// Keyboard shortcuts, also listed in the iPad's menu bar and when you hold ⌘.
struct KeyCommands: Commands {
    @MainActor private static var ed: EditorController? { if case .doc = Library.shared.view { return UIState.shared.editor }; return nil }
    /// A text field is being typed in: it keeps its own copy, paste and undo.
    @MainActor private static var field: UIResponder? {
        let w = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
        func find(_ v: UIView) -> UIView? { if v.isFirstResponder { return v }; for s in v.subviews { if let f = find(s) { return f } }; return nil }
        guard let f = w.flatMap(find), f is UITextInput else { return nil }
        return f
    }
    /// What ⌘⌫ does in any text field.
    @MainActor private static func deleteToLineStart(_ f: UIResponder) {
        guard let t = f as? UITextInput, let r = t.selectedTextRange else { return }
        if r.isEmpty, let a = t.tokenizer.position(from: r.start, toBoundary: .line, inDirection: .storage(.backward)), let x = t.textRange(from: a, to: r.start), !x.isEmpty { t.selectedTextRange = x }
        t.deleteBackward()
    }
    @MainActor private func edit(_ s: Selector, _ f: (EditorController) -> Void) {
        if let t = Self.field { if t.canPerformAction(s, withSender: nil) { t.perform(s, with: nil) } } else if let e = Self.ed { f(e) }
    }
    @MainActor private func tool(_ k: String) { guard Self.field == nil, let e = Self.ed else { return }; if e.t.tool != k { e.runGest(k) } }
    var body: some Commands {
        CommandGroup(replacing: .newItem) {
            // next to what you're looking at: the open folder, or the open notebook's
            let here: String? = { switch Library.shared.view { case .library(let f): return f; case .doc(let id): return Library.shared.items[id]?.parent } }()
            Button("New Note") { Quick.newNote(in: here) }.keyboardShortcut("n")
            Button("New Page") { if let e = Self.ed { e.addPage(after: e.curPage) } }.keyboardShortcut("n", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .undoRedo) {
            Button("Undo") { if let t = Self.field { t.undoManager?.undo() } else { Self.ed?.undo() } }.keyboardShortcut("z")
            Button("Redo") { if let t = Self.field { t.undoManager?.redo() } else { Self.ed?.redo() } }.keyboardShortcut("z", modifiers: [.command, .shift])
        }
        CommandGroup(replacing: .pasteboard) {
            Button("Cut") { edit(#selector(UIResponderStandardEditActions.cut(_:))) { if $0.sel != nil { $0.cut() } } }.keyboardShortcut("x")
            Button("Copy") { edit(#selector(UIResponderStandardEditActions.copy(_:))) { if $0.sel != nil { _ = $0.copy() } } }.keyboardShortcut("c")
            Button("Paste") { edit(#selector(UIResponderStandardEditActions.paste(_:))) { $0.runGest("paste") } }.keyboardShortcut("v")
            Button("Select All") { edit(#selector(UIResponderStandardEditActions.selectAll(_:))) { $0.selectAllOnPage($0.curPage) } }.keyboardShortcut("a")
            Button("Duplicate") { if Self.field == nil { Self.ed?.dup() } }.keyboardShortcut("d")
            Button("Delete Selection") { if let f = Self.field { Self.deleteToLineStart(f) } else if let e = Self.ed, e.sel != nil { e.delSel() } }.keyboardShortcut(.delete, modifiers: .command)
        }
        CommandGroup(after: .pasteboard) {
            Button("Find") { if let e = Self.ed { withAnimation(Motion.panel) { e.fly = "index" } } }.keyboardShortcut("f")
        }
        CommandMenu("Tools") {
            Button("Pen") { tool("pen") }.keyboardShortcut("1")
            Button("Highlighter") { tool("hl") }.keyboardShortcut("2")
            Button("Eraser") { tool("eraser") }.keyboardShortcut("3")
            Button("Select") { tool("lasso") }.keyboardShortcut("4")
            Button("Text") { tool("text") }.keyboardShortcut("5")
            Divider()
            Button("Ruler") { Self.ed?.runGest("ruler") }.keyboardShortcut("r")
            Button("Units Calculator") { Self.ed?.openUnits() }.keyboardShortcut("u", modifiers: [.command, .shift])
            Button("Record Sound") { if let e = Self.ed { Task { await Recorder.shared.start(e) } } }.keyboardShortcut("r", modifiers: [.command, .shift])
        }
        CommandMenu("Page") {
            Button("Next Page") { if Self.field == nil { Self.ed?.runGest("next") } }.keyboardShortcut(.downArrow, modifiers: [.command, .option])
            Button("Previous Page") { if Self.field == nil { Self.ed?.runGest("prev") } }.keyboardShortcut(.upArrow, modifiers: [.command, .option])
            Button("First Page") { if Self.field == nil { Self.ed?.runGest("firstpage") } }.keyboardShortcut(.upArrow, modifiers: [.command, .option, .shift])
            Button("Last Page") { if Self.field == nil { Self.ed?.runGest("lastpage") } }.keyboardShortcut(.downArrow, modifiers: [.command, .option, .shift])
            Button("Actual Size") { Self.ed?.canvas?.resetZoom() }.keyboardShortcut("0")
            Button("Close Tab") { if case .doc(let id) = Library.shared.view { Library.shared.closeTab(id) } }.keyboardShortcut("w")
        }
    }
}
