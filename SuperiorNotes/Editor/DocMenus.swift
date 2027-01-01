import SwiftUI

// The notebook's two menus: ••• (the notebook: tools that aren't on a toolbar, sharing, settings) and the page's (hold the
// page number). One level each, nothing inside a menu inside a menu.

/// An icon with a word under it, in a menu's grid.
struct MenuTile: View {
    let label: String, icon: String
    var on = false
    var red = false
    let act: () -> Void
    @Environment(\.isEnabled) private var enabled
    var body: some View {
        Button(action: act) {
            VStack(spacing: 5) {
                Image(systemName: icon).font(.system(size: 18, weight: .medium)).frame(height: 24)
                Text(label).font(.system(size: 12, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8).padding(.horizontal, 3)
            }
            .foregroundStyle(on ? Color.white : red ? Color.red : Color.primary)
            .frame(maxWidth: .infinity).frame(height: 62)
            .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.tertiary), in: RoundedRectangle(cornerRadius: UIK.field))
            .opacity(enabled ? 1 : 0.4)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// One line in a menu panel.
struct MenuRow: View {
    let label: String, icon: String
    var value: String?
    let act: () -> Void
    var body: some View {
        Button(action: act) {
            HStack(spacing: 12) {
                Image(systemName: icon).font(.system(size: 16)).frame(width: 24)
                Text(label).font(.system(size: 16))
                Spacer(minLength: 8)
                if let value { Text(value).font(.system(size: 14)).foregroundStyle(.secondary).monospacedDigit() }
            }
            .foregroundStyle(Color.primary).frame(height: 42).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
private struct MenuGrid<C: View>: View {
    @ViewBuilder var content: C
    var body: some View { LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 8), count: 4), spacing: 8) { content } }
}

/// Runs something once the menu that asked for it has closed (iOS drops a sheet or popover opened while one is closing).
@MainActor func afterMenu(_ f: @escaping @MainActor () -> Void) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { f() } }

/// ••• on a toolbar.
struct MoreButton: View {
    @ObservedObject var ed: EditorController
    let arrow: Edge
    @State private var open = false
    var body: some View {
        RailButton(on: open) { Ic(name: "more", size: 21) } action: { ed.fly = nil; open = true }
            .popover(isPresented: $open, arrowEdge: arrow) {
                MorePanel(ed: ed) { open = false }
                    .environmentObject(Settings.shared).environmentObject(UIState.shared)
                    .presentationCompactAdaptation(.popover).popSurface()
            }
            .accessibilityLabel("More")
            .onReceive(UIState.shared.$demo) { d in if d == "more" || d == "morepage" { open = true } }
    }
}

struct MorePanel: View {
    @ObservedObject var ed: EditorController
    let close: () -> Void
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @ObservedObject private var rec = Recorder.shared
    @State private var page = UIState.shared.demo == "morepage"
    func go(_ f: @escaping @MainActor () -> Void) { close(); afterMenu(f) }
    var body: some View {
        VStack(spacing: 14) {
            if !ed.nb.isBoard {
                Picker("Menu", selection: $page) { Text("Notebook").tag(false); Text("Page \(ed.curPage + 1)").tag(true) }.pickerStyle(.segmented).labelsHidden()
            }
            if page, !ed.nb.isBoard { PageActions(ed: ed, close: close) } else { notebook }
        }
        .padding(16).frame(width: 372)
    }

    /// Only what you don't already have on a toolbar.
    @ViewBuilder var notebook: some View {
        let on = Set(set.t.railList)
        MenuGrid {
            if !on.contains("index") { MenuTile(label: "Index", icon: Icon.sf("index")) { go { withAnimation(Motion.panel) { ed.fly = "index" } } } }
            if !on.contains("history") { MenuTile(label: "History", icon: Icon.sf("history")) { go { ed.fly = "hist" } } }
            if !on.contains("clip") { MenuTile(label: "Clipboard", icon: Icon.sf("clip")) { go { ed.fly = "clip" } } }
            if !on.contains("addons") { MenuTile(label: "Add-ons", icon: "puzzlepiece.extension") { go { ed.fly = "addons" } } }
            if !on.contains("magnifier") { MenuTile(label: "Magnifier", icon: "plus.magnifyingglass", on: ed.magOn) { close(); withAnimation(.snappy) { ed.toggleMag() } } }
            if !on.contains("ruler") { MenuTile(label: "Ruler", icon: "ruler", on: ed.rulerOn) { close(); ed.rulerOn.toggle() } }
            if !on.contains("record") {
                if rec.item != nil { MenuTile(label: "Stop", icon: "stop.circle.fill", red: true) { close(); rec.stop() } }
                else if !(ed.nb.audio ?? []).isEmpty { MenuTile(label: "Recordings", icon: "waveform", on: ed.audioOpen) { close(); withAnimation(.snappy) { ed.audioOpen.toggle() }; if !ed.audioOpen { ed.player.stop() } } }
                else { MenuTile(label: "Record", icon: "mic") { close(); Task { await rec.start(ed) } } }
            }
            if !on.contains("units") { MenuTile(label: "Units", icon: "function", on: ed.units != nil) { close(); ed.openUnits() } }
            if !on.contains("timer") { MenuTile(label: "Timer", icon: "timer", on: ed.study.shown) { close(); if ed.study.shown { ed.study.shown = false } else { ed.study.shown = true; if !ed.study.running { ed.study.toggle() } } } }
            if !on.contains("peek") { MenuTile(label: "Side window", icon: "sidebar.right", on: ui.peek) { close(); withAnimation(Motion.panel) { ui.peek.toggle() } } }
            if ed.nb.isBoard { MenuTile(label: "Frames", icon: "rectangle.portrait.on.rectangle.portrait") { close(); ed.framing = true; if (ed.nb.frames ?? []).isEmpty { ed.addFrame() } else { ed.canvas?.showFrames() } } }
            else { MenuTile(label: "Reveal", icon: "rectangle.bottomhalf.filled") { close(); ed.startReveal() } }
        }
        VStack(spacing: 0) {
            MenuRow(label: ed.isShared ? "Sharing" : "Share", icon: "person.2") { go { ui.shareItem = ed.itemID } }
            MenuRow(label: "Print or export", icon: Icon.sf("share")) { let i = ed.curPage; go { ed.flush(); ui.modal = .export(ed.itemID, page: i) } }
            MenuRow(label: "Versions", icon: "clock.badge.checkmark") { go { ed.saveNow(); ui.modal = .versions(ed.itemID) } }
            if !Locks.isLocked(ed.itemID) { MenuRow(label: "Lock with Face ID", icon: "lock") { go { Task { await Locks.shared.lock(ed.itemID) } } } }
            if !ed.nb.isBoard { MenuRow(label: "Two pages side by side", icon: "rectangle.split.2x1", value: set.t.cols == 2 ? "On" : "Off") { ed.setCols() } }
            Divider().padding(.vertical, 6)
            MenuRow(label: "Arrange toolbars", icon: "slider.horizontal.3") { go { withAnimation(.snappy) { ui.arranging = true } } }
            MenuRow(label: "Notebook settings", icon: "gearshape") { go { ui.modal = .notebookSettings(ed.itemID) } }
        }
    }
}

/// Everything about the page on screen: getting around, what's on it, its paper.
struct PageActions: View {
    @ObservedObject var ed: EditorController
    let close: () -> Void
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @State private var deleting = false
    func go(_ f: @escaping @MainActor () -> Void) { close(); afterMenu(f) }
    func jump(_ i: Int, _ y: Double? = nil) { ed.hop(to: i, y: y) }
    var body: some View {
        let i = min(ed.curPage, max(0, ed.nb.pages.count - 1)), n = ed.nb.pages.count
        let pg = ed.nb.pages[safe: i] ?? Page()
        VStack(spacing: 14) {
            if n > 1 {
                HStack(spacing: 10) {
                    arrow("arrow.up.to.line", "First page", i > 0) { jump(0) }
                    PageSlider(count: n, page: i) { jump($0) }
                    arrow("arrow.down.to.line", "Last page", i < n - 1) { jump(n - 1) }
                }
            }
            MenuGrid {
                MenuTile(label: "Add after", icon: "doc.badge.plus") { close(); ed.addPage(after: i) }
                MenuTile(label: "Insert PDF", icon: "doc.richtext") { go { ed.pdfAsk = i } }
                MenuTile(label: "Duplicate", icon: Icon.sf("dup")) { close(); ed.dupPage(i) }
                MenuTile(label: "Bookmark", icon: Icon.sf("bookmark")) {
                    let c = ed.canvas?.visibleCenter(page: i)
                    close(); ed.addBookmark(page: i, y: max(0, (c?.y ?? 0) - 200)); ui.say("Bookmarked")
                }
                MenuTile(label: "Move up", icon: "arrow.up") { ed.movePages([pg.id], before: i - 1) }.disabled(i == 0)
                MenuTile(label: "Move down", icon: "arrow.down") { ed.movePages([pg.id], before: i + 2) }.disabled(i >= n - 1)
                MenuTile(label: "Copy image", icon: "photo.on.rectangle") { close(); ed.copyPage(i) }
                MenuTile(label: "Print", icon: "printer") {
                    go { ed.flush(); Exporter.print(Exporter.pdf(ed.nb, pkg: ed.pkg, pages: [i], o: ExportOptions.load()), name: ed.itemID) }
                }
                MenuTile(label: "Select all", icon: "lasso") { close(); ed.selectAllOnPage(i) }
                MenuTile(label: "All pages", icon: "square.grid.2x2") { go { withAnimation(Motion.panel) { ed.fly = "index" } } }
                MenuTile(label: "Clear", icon: "eraser.line.dashed", red: true) { close(); ed.clearPage(i) }.disabled(pg.strokes.isEmpty && pg.images.isEmpty)
                MenuTile(label: "Delete", icon: "trash", red: true) { close(); ed.deletePage(i) }.disabled(n < 2)
            }
            VStack(spacing: 0) {
                if let b = ed.cameFrom, b != i, b < n { MenuRow(label: "Back to page \(b + 1)", icon: "arrow.uturn.backward") { close(); jump(b) } }
                // the bookmarks around here
                ForEach(near(i)) { e in MenuRow(label: e.label.trimmingCharacters(in: .whitespaces).isEmpty ? "Bookmark" : e.label.trimmingCharacters(in: .whitespaces), icon: Icon.sf("bookmark"), value: "\(e.page + 1)") { close(); jump(e.page, e.y) } }
                if pg.pdf == nil {
                    HStack(spacing: 12) {
                        Image(systemName: Icon.sf("paper")).font(.system(size: 16)).frame(width: 24)
                        Text("Paper").font(.system(size: 16))
                        Spacer(minLength: 0)
                        Picker("Paper", selection: Binding(get: { pg.paper ?? ed.nb.paper }, set: { ed.setPaper($0, page: i) })) {
                            if let c = pg.paper, c.hasPrefix("cover:") { Text("Cover").tag(c) }
                            ForEach(Ink.papers, id: \.0) { Text($0.1).tag($0.0) }
                        }.labelsHidden().fixedSize()
                    }
                    .frame(height: 42)
                }
                HStack(spacing: 12) {
                    Image(systemName: "plus.magnifyingglass").font(.system(size: 16)).frame(width: 24)
                    Text("Zoom").font(.system(size: 16))
                    Spacer()
                    Button("100%") { ed.canvas?.resetZoom() }.buttonStyle(.panel).disabled(Swift.abs(ed.zoom - 1) < 0.01)
                    Stepper("Zoom", onIncrement: { zoom(1.25) }, onDecrement: { zoom(0.8) }).labelsHidden()
                }
                .frame(height: 42)
            }
        }
    }
    func zoom(_ k: CGFloat) {
        guard let c = ed.canvas else { return }
        c.setZoomScale(min(c.maximumZoomScale, max(c.minimumZoomScale, c.zoomScale * k)), animated: true)
    }
    func near(_ i: Int) -> [IndexEntry] {
        let l = ed.nb.index.filter { $0.kind != "smart" && $0.page < ed.nb.pages.count }.sorted { Swift.abs($0.page - i) < Swift.abs($1.page - i) }.prefix(3)
        return l.sorted { ($0.page, $0.y) < ($1.page, $1.y) }
    }
    func arrow(_ icon: String, _ label: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) { Image(systemName: icon).font(.system(size: 15, weight: .semibold)).frame(width: 34, height: 34).contentShape(Rectangle()) }
            .buttonStyle(.plain).foregroundStyle(on ? Color.accentColor : Color.secondary.opacity(0.5)).disabled(!on).accessibilityLabel(label)
    }
}

/// Slide to a page: it goes there when you let go.
struct PageSlider: View {
    let count: Int, page: Int
    let go: (Int) -> Void
    @State private var at: Double?
    var body: some View {
        VStack(spacing: 2) {
            Text("Page \(Int(at ?? Double(page)) + 1) of \(count)").font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(at == nil ? Color.secondary : Color.accentColor)
            Slider(value: Binding(get: { at ?? Double(page) }, set: { at = $0.rounded() }), in: 0...Double(max(1, count - 1))) { on in
                if !on, let a = at { at = nil; go(Int(a)) }
            }
            .accessibilityLabel("Page")
        }
    }
}

/// The page number, top right: tap for the index, hold for the page's menu.
struct PagePill: View {
    @ObservedObject var ed: EditorController
    @State private var open = false
    var body: some View {
        OnDoc(pulse: ed.pulse) { Text("\(ed.curPage + 1) / \(ed.nb.pages.count)\(Settings.shared.t.pillZoom && Swift.abs(ed.zoom - 1) > 0.01 ? " · \(Int((ed.zoom * 100).rounded()))%" : "")") }
            .font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(ed.fly == "index" ? Color.accentColor : Color.secondary)
            .padding(.horizontal, 12).padding(.vertical, 6).glass(Capsule())
            .contentShape(Capsule())
            .onTapGesture { withAnimation(Motion.panel) { ed.fly = ed.fly == "index" ? nil : "index" } }
            .onLongPressGesture(minimumDuration: 0.35) {
                if Settings.shared.t.haptics { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
                open = true
            }
            .popover(isPresented: $open, arrowEdge: .top) {
                PageActions(ed: ed) { open = false }.padding(16).frame(width: 372)
                    .environmentObject(Settings.shared).environmentObject(UIState.shared)
                    .presentationCompactAdaptation(.popover).popSurface()
            }
            .onReceive(UIState.shared.$demo) { d in if d == "pagemenu" { open = true } }
            .accessibilityElement(children: .ignore).accessibilityAddTraits(.isButton)
            .accessibilityLabel("Page \(ed.curPage + 1) of \(ed.nb.pages.count). Open the index")
            .accessibilityAction { withAnimation(Motion.panel) { ed.fly = ed.fly == "index" ? nil : "index" } }
            .accessibilityAction(named: "Page menu") { open = true }
    }
}

extension EditorController {
    /// To another page, remembering where you were (the page menu's Back).
    func hop(to i: Int, y: Double? = nil) {
        guard nb.pages.indices.contains(i) else { return }
        if i != curPage { cameFrom = curPage }
        canvas?.jump(page: i, y: y)
    }
    func copyPage(_ i: Int) {
        guard let p = nb.pages[safe: i] else { return }
        let nb = nb, pkg = pkg
        Task.detached(priority: .userInitiated) {
            let im = PageRenderer.image(page: p, nb: nb, pkg: pkg, width: 1600)
            await MainActor.run { UIPasteboard.general.image = im; UIState.shared.say("Page copied") }
        }
    }
    /// Takes everything off a page (Undo brings it back). Its paper or PDF stays.
    func clearPage(_ i: Int) {
        guard nb.pages.indices.contains(i) else { return }
        clearSel()
        let before = snap(i)
        nb.pages[i].strokes = []; nb.pages[i].images = []
        push(i, before, "Cleared page \(i + 1)")
        canvas?.refresh(i)
        UIState.shared.say("Page cleared", action: ("Undo", { [weak self] in self?.undo() }))
    }
}
