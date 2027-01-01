import SwiftUI
import PDFKit

/// A selection made with the lasso (or circle-then-tap, or after paste).
struct Selection: Equatable {
    var page: Int
    var strokes: Set<String>
    var objects: Set<String>
    var box: [Double]
    var tx: [TextWord]? = nil       // PDF words inside the lasso
    var area = false                // a lassoed patch of the page with nothing of yours in it (for a picture of it)
}

struct UndoOp {
    var pages: [(Int, [Stroke], [PageObject])]
    var label: String
    var t: Date
    var structural: [Page]? = nil      // whole page list for add/delete/duplicate page
    var meta: ([IndexEntry], [Comment])? = nil   // bookmarks and comments, which follow page numbers
    var metaDone: ([IndexEntry], [Comment])? = nil   // and as they were right after the step (what came later stays on Undo)
    var frames: [BoardFrame]? = nil, hasFrames = false   // a whiteboard's export frames (they move when it grows)
    var ai: ([TutorMark], [AIDraw])? = nil      // the AI's marks, which follow page numbers too
    var paper: String? = nil            // the notebook's paper before this step changed it
    var aiDone: Set<String>? = nil      // and the ids of the ones there were once the step was done
    var delta: [UndoDelta]? = nil       // shared notebooks: exactly what this step changed (Undo takes back only that)
    var after: [String: PageProps]? = nil       // shared notebooks, page steps: the pages (by id) and frames once it was done
    var afterFrames: [BoardFrame]? = nil
    /// Roughly how much ink this step keeps alive (points of the strokes it holds), worked out once.
    var cost = 0
    /// One stroke added at the end (writing), kept on its own: undoing takes it away, redoing puts it back. Keeping the
    /// page's whole list of strokes for every stroke written was over 100 MB on a full page.
    var one: One? = nil
    var defs: [GraphDef]? = nil, hasDefs = false      // the notebook's variables, when the step changed them
    struct One { var page: Int; var stroke: Stroke; var at: Int; var put: Bool }
}

struct ShapeSel: Equatable { var page: Int; var id: String }
struct CmPin: Equatable, Identifiable { var id: String; var pt: CGPoint; var color: String; var ink: Bool }

struct ClipData { var ss: [Stroke]; var ims: [PageObject]; var image: UIImage?; var src: URL? = nil; var t = Date()   // src: folder holding the pictures' files
                  var u = 1.0 }     // the scale of the page it came from (a whiteboard's units are bigger on screen)

/// The notebook's contents changed: ink added or erased, a page added, undo. This fires on every
/// stroke, so it lives apart from the editor's other state: only views that show the notebook's
/// contents (page count, index, history, thumbnails, comments) watch it, and the toolbars, panels
/// and the editor shell no longer rebuild while you write.
@MainActor
final class DocPulse: ObservableObject {
    @Published var rev = 0
    @Published var undoN = 0
    @Published var redoN = 0
    @Published var page = 0                 // the page on screen (the page counter)
    @Published var zoom: CGFloat = 1        // zoom (the counter's percentage); every pinch frame changes it
}

/// Rebuilds its content when the notebook's contents change (see DocPulse).
/// Scrolling/zooming state, apart from the editor: flipping it at the start and end of every scroll rebuilt every
/// view that watches the editor (all the bars) on the first frame of the move. Only the few menus that step aside
/// or re-anchor watch this.
final class ViewPulse: ObservableObject {
    @Published var moving = false
    @Published var tick = 0
}
struct OnView<Content: View>: View {
    @ObservedObject var pulse: ViewPulse
    @ViewBuilder var content: (_ moving: Bool, _ tick: Int) -> Content
    var body: some View { content(pulse.moving, pulse.tick) }
}

struct OnDoc<Content: View>: View {
    @ObservedObject var pulse: DocPulse
    @ViewBuilder var content: () -> Content
    var body: some View { content() }
}

/// The notebook being edited: data, undo, tools and everything the rail and canvas share.
@MainActor
final class EditorController: ObservableObject {
    let pkg: URL
    let itemID: String
    /// Not @Published: ink changes many times a second and must not rebuild the SwiftUI chrome.
    /// UI that shows notebook data watches `pulse` (bumped by `changed()`), through OnDoc.
    var nb: Notebook
    var pdf: CGPDFDocument?                 // source.pdf (reopened when PDF pages are added)
    var curPage: Int { get { pulse.page } set { if pulse.page != newValue { pulse.page = newValue } } }
    var zoom: CGFloat { get { pulse.zoom } set { if pulse.zoom != newValue { pulse.zoom = newValue } } }
    @Published var sel: Selection?
    var presetsEdit = false            // the brush panel opens with its presets list in edit mode
    @Published var fly: String? { didSet { if fly == "ai" && Power.aiOff { fly = nil; UIState.shared.say("AI is turned off in Settings") }; if fly == "ai" || fly == "index", graphSide { graphSide = false } } }   // tool | index | clip | hist | ai
    let pulse = DocPulse()
    var rev: Int { get { pulse.rev } set { pulse.rev = newValue } }
    @Published var chatRev = 0              // the AI conversation updated (streaming text): the AI panel scrolls and redraws
    @Published var cellEdit: CellEdit?      // a table cell being edited (the bar at the top)
    @Published var askPicture = false       // open the Add picture menu (from the ring, a gesture or the picture tool)
    @Published var pdfAt: Int?              // insert a PDF after this page: the file picker is open
    var pdfLast: Int?                       // (kept while the picker closes, for its answer)
    @Published var pdfAsk: Int?             // insert a PDF after this page: choose it (your library's PDFs, or Files)
    @Published var aiUnread = 0               // AI replies waiting (a dot on the AI button instead of popping the panel open)
    // counts live on the pulse; the toolbar only needs to know when undo/redo become possible or not
    var undoN: Int { get { pulse.undoN } set { if pulse.undoN != newValue { pulse.undoN = newValue }; if canUndo != (newValue > 0) { canUndo = newValue > 0 } } }
    var redoN: Int { get { pulse.redoN } set { if pulse.redoN != newValue { pulse.redoN = newValue }; if canRedo != (newValue > 0) { canRedo = newValue > 0 } } }
    @Published var canUndo = false
    @Published var canRedo = false
    var pull: CGFloat = 0               // overscroll for pull-to-add-page (drawn by the canvas itself)
    @Published var textEditing: (page: Int, obj: PageObject)? { didSet { textOn = textEditing.flatMap { nb.pages[safe: $0.page]?.id } } }
    private var textOn: String?              // the page being typed on, by id: its number can change while you type
    @Published var textDraft: PageObject?    // style of the box being typed in (for the text bar)
    @Published var textRect: CGRect?         // where it is on screen
    @Published var selRect: CGRect?        // selection box in the editor's coordinates, for the floating bar
    @Published var aiScope: AIScope?
    @Published var cmOpens: [String] = [] { didSet { if cmOpens != oldValue { canvas?.refreshPins() } } }   // open comments (cards in the margin)
    /// Opening one adds it to the open cards; nil closes them all.
    var cmOpen: String? {
        get { cmOpens.last }
        set { if let n = newValue { if !cmOpens.contains(n) { cmOpens.append(n) } } else { cmOpens = [] } }
    }
    func cmToggle(_ id: String) { if cmOpens.contains(id) { cmClose(id) } else { cmOpens.append(id) } }
    @Published var cmPins: [CmPin] = []
    @Published var shp: ShapeSel?          // a shape being edited (bar + handles)
    @Published var shpRect: CGRect?
    /// The open graph's box on screen (its axes, also while one of its curves is open): menus sit around it.
    @Published var graphRect: CGRect?
    /// The graph panel is open at the side (one thing there at a time: the AI window, the index or this).
    @Published var graphSide = false { didSet { if graphSide, fly == "ai" || fly == "index" { fly = nil } } }
    var sideOpen: Bool { graphSide || fly == "ai" || fly == "index" }
    /// Where the graph panel starts on screen, when it's on the right: menus and cards stay clear of it.
    @Published var sideX: CGFloat?
    /// The graph the panel was last on (page, its id).
    var graphAt: (page: Int, gid: String)?
    /// The notebook's variables before a slider drag, with the pages it changed.
    var defDrag: (defs: [GraphDef]?, pages: [Int: (Int, [Stroke], [PageObject])])?
    /// The variables before the step being made now (it goes into that step).
    var defsWas: [GraphDef]??
    /// Presenting a whiteboard's frames: which one is on screen.
    @Published var presenting: Int?
    // MARK: sharing (CollabEditor.swift)
    @Published var collab: CollabClient?
    var remoteApplying = false
    var lastMeta: MetaOp?
    var metaWork: DispatchWorkItem?
    @Published var layerHidden: Set<String> = []
    @Published var layerFaded: Set<String> = []
    @Published var onlyMine = false
    @Published var privateMode = false
    @Published var following: String?
    var lookAround = false
    /// New ink from others, outlined in their colour until you've seen it: page id → (colour, box).
    @Published var newInk: [String: [(String, [Double])]] = [:]
    /// Points card: the graph should grow to hold imported points (asks first); what was just imported.
    @Published var fitResize = false
    @Published var fitImported: (String, Int)?
    @Published var eqOpen = false
    /// A curve was just added from the graph panel: its panel opens with the keypad up.
    var eqTyping = false
    @Published var agent: [AgentLine] = []          // the Assistant's conversation (this session)
    @Published var agentBusy = false
    @Published var quick: CGPoint?                      // Pencil quick menu, at this point on screen (window coordinates)
    var agentMsgs: [[String: Any]] = []
    @Published var aiBusy = false
    @Published var aiError: String?
    var undoS: [UndoOp] = []
    var redoS: [UndoOp] = []
    weak var canvas: CanvasView?
    var prevTool = "pen"
    var cameFrom: Int?                 // the page before the last jump
    // MARK: whiteboard
    /// A whiteboard page's scale (1 for notebook pages): pens, text and the eraser are sized for it.
    func unit(_ i: Int) -> Double { i < nb.pages.count ? max(1, nb.pages[i].bs ?? 1) : 1 }
    /// Writing near an edge of a whiteboard makes room: down and up by adding to the page, sideways by fitting
    /// everything into less of its width (so the screen still shows things the same size). One Undo step.
    func growBoard(_ s: Stroke, page i: Int) {
        guard nb.isBoard, collab == nil, i < nb.pages.count, s.ai == nil, s.pts.count >= 3, s.tool != "laser" else { return }
        guard let g = Self.grown(nb, page: i, box: Geo.ptsBox(s.pts)) else { return }
        let before = nb.pages, meta = (nb.index, nb.comments), fr = nb.frames
        nb = g.nb
        // the whole board changes (height, scale, comments, frames): undone as one step, saved in full
        pushStructural(before, "Board grew", meta: meta, frames: .some(fr))
        canvas?.boardGrew(page: i, f: g.f, dx: g.dx, up: g.up)
    }
    /// The board after making room for writing in box `b` (page units), or nil when it's not near an edge.
    /// Room is made well before the edge (about a screen and a half away) and in big steps, so you never reach it.
    /// Sideways, everything is fitted into less of the width (the board gets more screens wide). The shifts are
    /// whole dot spacings, so the dots stay under the ink exactly where they were.
    nonisolated static func grown(_ n: Notebook, page i: Int, box b: [Double]) -> (nb: Notebook, f: Double, dx: Double, up: Double)? {
        guard i < n.pages.count else { return nil }
        var nb = n
        let W = Double(Ink.PW), H = nb.pages[i].height, u = max(1, nb.pages[i].bs ?? 1)
        let m = min(W * 0.2, W * 1.5 / u)          // about a screen and a half, in page units
        let side = b[2] > W - m ? 1 : b[0] < m ? -1 : 0
        let wantUp = b[1] < m, wantDown = b[3] > H - m
        guard side != 0 || wantUp || wantDown else { return nil }
        var p = nb.pages[i]
        let f = side != 0 ? 0.75 : 1.0
        let G = 32 / (u / f)                        // the dot spacing after the change
        func whole(_ v: Double) -> Double { (v / G).rounded(.down) * G }
        let dx = side < 0 ? whole(W * (1 - f)) : 0
        let step = whole(W * 3 / u * f)             // three screens of new room up or down
        let up = wantUp ? step : 0, down = wantDown ? step : 0
        let mv: (Double, Double) -> (Double, Double) = { (x, y) in (x * f + dx, y * f + up) }
        let box: ([Double]?) -> [Double]? = { b in
            guard let b, b.count == 4 else { return b }
            let a = mv(b[0], b[1]), c = mv(b[2], b[3]); return [a.0, a.1, c.0, c.1]
        }
        p.strokes = p.strokes.map { Geo.xf($0, mv, sc: f, scaleWidth: true) }
        if f != 1 { p.strokes = Plots.sized(p.strokes, unit: u / f) }
        p.images = p.images.map { Geo.xf($0, mv, sc: f) }
        p.h = H * f + up + down
        if f != 1 { p.bs = u / f }
        nb.pages[i] = p
        nb.comments = nb.comments.map { var c = $0; if c.page == i { c.y = c.y * f + up; c.box = box(c.box) }; return c }
        nb.index = nb.index.map { var e = $0; if e.page == i { e.y = e.y * f + up; e.box = box(e.box) }; return e }
        nb.frames = nb.frames?.map { var fr = $0; guard (fr.page ?? 0) == i else { return fr }; let a = mv(fr.x, fr.y); fr.x = a.0; fr.y = a.1; fr.w *= f; return fr }
        return (nb, f, dx, up)
    }

    // MARK: whiteboard boards (a whiteboard's pages)
    /// The board names, in order.
    var boardNames: [String] { nb.boardNames }
    func showBoard(_ i: Int) {
        guard nb.isBoard, i >= 0, i < nb.pages.count, i != curPage else { return }
        canvas?.endTextEditing(); clearSel(); closeShape()
        curPage = i
        canvas?.showBoard()
    }
    /// A new board at the end, or after board `i`.
    func addBoard(after i: Int? = nil) {
        guard nb.isBoard else { return }
        canvas?.endTextEditing(); clearSel(); closeShape()
        let before = nb.pages, at = min(max(0, (i ?? before.count - 1) + 1), before.count), p = nb.newPage(at: at, like: curPage)
        nb.pages.insert(p, at: at)
        pushStructural(before, "New board")
        curPage = at
        canvas?.rebuild(); canvas?.showBoard()
    }
    func uniqueBoardName(_ base: String) -> String { nb.freeBoardName(base) }
    func renameBoard(_ i: Int, _ name: String) {
        let t = name.trimmingCharacters(in: .whitespacesAndNewlines)
        guard nb.isBoard, i < nb.pages.count, !t.isEmpty, t != nb.pages[i].nm else { return }
        let before = nb.pages
        nb.pages[i].nm = String(t.prefix(40))
        pushStructural(before, "Renamed board")
        objectWillChange.send()
    }
    func duplicateBoard(_ i: Int) {
        guard nb.isBoard, i < nb.pages.count else { return }
        canvas?.endTextEditing(); clearSel(); closeShape()
        let before = nb.pages, meta = (nb.index, nb.comments), fr = nb.frames
        var p = nb.pages[i]; p.id = UID.make()
        (p.strokes, p.images) = Copies.of(p.strokes, p.images)
        p.nm = uniqueBoardName((p.nm ?? "Board") + " copy")
        nb.pages.insert(p, at: i + 1)
        nb.frames = Self.shiftFrames(nb.frames, from: i + 1, by: 1)
        nb.comments = nb.comments.map { var c = $0; if c.page > i { c.page += 1 }; return c }
        nb.index = nb.index.map { var e = $0; if e.page > i { e.page += 1 }; return e }
        pushStructural(before, "Duplicated board", meta: meta, frames: .some(fr))
        canvas?.rebuild()
        curPage = i; showBoard(i + 1)
    }
    func deleteBoard(_ i: Int) {
        guard nb.isBoard, nb.pages.count > 1, i < nb.pages.count else { return }
        canvas?.endTextEditing(); clearSel(); closeShape()
        let before = nb.pages, meta = (nb.index, nb.comments), fr = nb.frames
        nb.pages.remove(at: i)
        nb.frames = Self.shiftFrames(nb.frames?.filter { ($0.page ?? 0) != i }, from: i + 1, by: -1)
        nb.comments = nb.comments.filter { $0.page != i }.map { var c = $0; if c.page > i { c.page -= 1 }; return c }
        nb.index = nb.index.filter { $0.page != i }.map { var e = $0; if e.page > i { e.page -= 1 }; return e }
        pushStructural(before, "Deleted board", meta: meta, frames: .some(fr))
        if curPage > i { curPage -= 1 }         // the board you were on, not the one after it
        curPage = min(curPage, nb.pages.count - 1)
        canvas?.rebuild(); canvas?.showBoard()
    }
    /// Moves board `i` one place left (-1) or right (+1).
    func moveBoard(_ i: Int, _ d: Int) {
        let j = i + d
        guard nb.isBoard, i < nb.pages.count, j >= 0, j < nb.pages.count else { return }
        canvas?.endTextEditing(); clearSel(); closeShape()
        let before = nb.pages, meta = (nb.index, nb.comments), fr = nb.frames
        nb.pages.swapAt(i, j)
        func sw(_ p: Int) -> Int { p == i ? j : p == j ? i : p }
        nb.frames = nb.frames?.map { var f = $0; f.page = sw(f.page ?? 0); return f }
        nb.comments = nb.comments.map { var c = $0; c.page = sw(c.page); return c }
        nb.index = nb.index.map { var e = $0; e.page = sw(e.page); return e }
        pushStructural(before, "Moved board", meta: meta, frames: .some(fr))
        curPage = sw(curPage)
        canvas?.rebuild(); canvas?.showBoard()
    }
    nonisolated static func shiftFrames(_ f: [BoardFrame]?, from i: Int, by d: Int) -> [BoardFrame]? {
        f?.map { var x = $0; if (x.page ?? 0) >= i { x.page = (x.page ?? 0) + d }; return x }
    }
    /// The paper's grid for snapping on page `i`: on a whiteboard it's sized like the dots you see.
    /// `x`: where on the page; a booklet's right page has its own margin, so its squares start from the fold (on engineering
    /// paper things there snapped half a square off).
    func pgrid(_ i: Int, x: Double? = nil) -> Shapes.Grid? {
        guard i < nb.pages.count, var g = Shapes.grid(nb.pages[i].pdf != nil ? "blank" : (nb.pages[i].paper ?? nb.paper)) else { return nil }
        let u = unit(i)
        if u > 1 { g.gx /= u; g.gy /= u; g.ox /= u; g.oy /= u }
        if nb.pages[i].booklet, let x, x >= Page.fold { g.ox += Page.fold }
        return g
    }

    // MARK: whiteboard export frames
    @Published var framing = false
    @Published var frameSel: String?
    /// A new frame in the middle of what's on screen, the size of the paper last used.
    func addFrame() {
        guard nb.isBoard else { return }
        let v: (x: Double, y: Double) = canvas?.visibleCenter(page: curPage) ?? (400, 300)
        var f = BoardFrame(x: 0, y: 0, w: Double(Ink.PW) / max(2, unit(curPage)))
        f.page = curPage > 0 ? curPage : nil
        if let last = nb.frames?.last { f.size = last.size; f.land = last.land; f.w = last.w }
        f.x = v.x - f.w / 2; f.y = v.y - f.h / 2
        nb.frames = (nb.frames ?? []) + [f]
        frameSel = f.id
        changed(); canvas?.showFrames()
    }
    func updateFrame(_ f: BoardFrame) {
        guard let k = nb.frames?.firstIndex(where: { $0.id == f.id }) else { return }
        nb.frames?[k] = f; changed(); canvas?.showFrames()
    }
    func deleteFrame(_ id: String) { nb.frames?.removeAll { $0.id == id }; if frameSel == id { frameSel = nil }; changed(); canvas?.showFrames() }
    func exportFrames() {
        guard let fr = nb.frames, !fr.isEmpty else { UIState.shared.say("Add a page frame first"); return }
        flush()
        let d = Exporter.boardPDF(nb, pkg: pkg)
        let name = Exporter.fsafe(Library.shared.items[itemID]?.name ?? "Whiteboard")
        let u = FileManager.default.temporaryDirectory.appendingPathComponent(name + ".pdf")
        guard (try? d.write(to: u, options: .atomic)) != nil else { UIState.shared.say("Couldn't make the PDF"); return }
        Share.present([u])
    }

    // MARK: magnifier
    /// The magnifier's box: the part of a page shown big in the writing panel (page units).
    struct Mag: Equatable { var page: Int; var x, y, w, h: Double }
    var mag: Mag?
    @Published var magOn = false
    @Published var rulerOn = false { didSet { if rulerOn != oldValue { canvas?.showRuler(rulerOn) } } }
    @Published var units: UnitCalc?          // the units calculator, open
    @Published var linking = false           // choosing where the selection links to
    @Published var audioOpen = false         // the recordings bar
    let player = ClipPlayer()
    /// Tucked away (a tab at the bottom brings it back); the box stays where it was.
    @Published var magHidden = false
    @Published var magAuto = true            // the box moves on by itself as you write
    func hideMag(_ h: Bool) {
        magHidden = h; magWork?.cancel()
        canvas?.showMagBox(h ? nil : mag)
        if !h, let m = mag { mirror?.showMag(m, animated: false) }
    }
    func toggleMag() {
        if magOn { magOn = false; magHidden = false; magWork?.cancel(); mag = nil; canvas?.showMagBox(nil); return }
        if mirror != nil { UIState.shared.say("Close the split view first"); return }
        let i = cp, w = 240.0 / unit(i), h = 110.0 / unit(i)
        let v: (x: Double, y: Double) = canvas?.visibleCenter(page: i) ?? (400, 300)
        var m = Mag(page: i, x: v.x - w / 2, y: v.y - h / 2 - 120 / unit(i), w: w, h: h)
        clampMag(&m)
        if let r = rows(i) { m.y = r.0 + ((m.y - r.0) / r.1).rounded() * r.1 }
        mag = m; magOn = true; magHidden = false
        canvas?.showMagBox(m)
    }
    func clampMag(_ m: inout Mag) {
        guard m.page < nb.pages.count else { return }
        m.x = min(max(0, m.x), max(0, Double(Ink.PW) - m.w)); m.y = min(max(0, m.y), max(0, nb.pages[m.page].height - m.h))
    }
    /// The paper's rows (first line, spacing), so the box lands on whole rows of lined and squared paper.
    func rows(_ i: Int) -> (Double, Double)? {
        guard i < nb.pages.count else { return nil }
        let u = unit(i)
        switch nb.pages[i].paper ?? nb.paper {
        case "lined": return (112 / u, 32 / u)
        case "college", "legal": return (112 / u, 24 / u)
        case "grid", "dots": return (0, 32 / u)
        case "eng": return (Paper.ENG.top / u, Paper.ENG.g / u)
        default: return nil
        }
    }
    /// The panel was scrolled or pinched: the box follows it.
    func magScrolled(_ m: Mag) {
        guard magOn, m != mag else { return }
        mag = m; canvas?.showMagBox(m)
    }
    /// The box was dragged on the page: the panel follows it.
    func magDragged(_ m: Mag, done: Bool) {
        guard magOn else { return }
        var n = m; clampMag(&n)
        if done, let r = rows(n.page) { n.y = r.0 + ((n.y - r.0) / r.1).rounded() * r.1; clampMag(&n) }
        mag = n; mirror?.showMag(n, animated: false); canvas?.showMagBox(n)
    }
    /// After each stroke: the box moves on once the writing gets near its edge (not for small strokes in the
    /// middle), so the panel always has room for the next word, and drops a row when you start a new line.
    /// The box moves a moment after you lift the pen, never while you're writing (moving mid-stroke stretched the
    /// stroke across the jump). A new stroke cancels a move that hasn't happened yet.
    var magWork: DispatchWorkItem?
    /// Moves the box along the line (−1 back, +1 on), most of a box at a time.
    func magStep(_ d: Int) {
        guard var m = mag else { return }
        magWork?.cancel()
        m.x += Double(d) * m.w * 0.8
        // past the end of the line: the next line's start (or back to the previous line's end)
        if m.x + m.w > Double(Ink.PW) + m.w * 0.5 { magNewLine(); return }
        clampMag(&m)
        mag = m; mirror?.showMag(m, animated: true); canvas?.showMagBox(m)
    }
    /// The start of the next line down.
    func magNewLine() {
        guard var m = mag else { return }
        magWork?.cancel()
        let step = rows(m.page)?.1 ?? 32 / unit(m.page)
        m.x = 20 / unit(m.page)
        m.y += max(step, (m.h * 0.5 / step).rounded() * step)
        if let r = rows(m.page) { m.y = r.0 + ((m.y - r.0) / r.1).rounded() * r.1 }
        clampMag(&m)
        mag = m; mirror?.showMag(m, animated: true); canvas?.showMagBox(m)
    }
    func magFollow(_ s: Stroke, page i: Int) {
        guard magOn, magAuto, !magHidden, let m0 = mag, i == m0.page, s.ai == nil, s.pts.count >= 3 else { return }
        let b = Geo.ptsBox(s.pts)
        magWork?.cancel()
        let w = DispatchWorkItem { [weak self] in self?.magMove(b, page: i) }
        magWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45, execute: w)
    }
    func magMove(_ b: [Double], page i: Int) {
        guard magOn, !magHidden, var m = mag, i == m.page, !(mirror?.inking ?? false), !(canvas?.inking ?? false) else { return }
        var nx = m.x, ny = m.y
        if b[2] > m.x + m.w * 0.8 { nx = b[2] - m.w * 0.45 }            // near the right edge: room opens to the right
        else if b[0] < m.x + m.w * 0.05 { nx = b[0] - m.w * 0.5 }      // writing off to the left
        let cy = (b[1] + b[3]) / 2
        if cy > m.y + m.h * 0.82 || cy < m.y + m.h * 0.18 {
            ny = cy - m.h / 2
            if let r = rows(i) { ny = r.0 + ((ny - r.0) / r.1).rounded() * r.1 }
        }
        guard abs(nx - m.x) > 1 || abs(ny - m.y) > 1 else { return }
        m.x = nx; m.y = ny; clampMag(&m)
        mag = m
        mirror?.showMag(m, animated: true); canvas?.showMagBox(m)
    }

    // MARK: step-by-step reveal
    /// The reveal card: on which page, and where its top edge is (page units). Only on screen.
    var reveal: (page: Int, y: Double)?
    /// Where the card stops on a page: the gaps between rows of writing (and the bottom of the page).
    func revealStops(_ i: Int) -> [Double] {
        guard i < nb.pages.count else { return [] }
        let p = nb.pages[i]
        var spans: [(Double, Double)] = p.strokes.filter { $0.tool != "hl" && $0.tool != "tape" && $0.ai == nil }.map { let b = Geo.ptsBox($0.pts); return (b[1], b[3]) }
        spans += p.images.map { ($0.y, $0.y + $0.h) }
        spans.sort { $0.0 < $1.0 }
        var rows: [(Double, Double)] = []
        for s in spans {
            if let l = rows.last, s.0 <= l.1 + 4 { rows[rows.count - 1].1 = max(l.1, s.1) } else { rows.append(s) }
        }
        var stops: [Double] = []
        for k in 0..<rows.count { stops.append(k + 1 < rows.count ? (rows[k].1 + rows[k + 1].0) / 2 : rows[k].1 + 6) }
        stops.append(p.height)
        return stops
    }
    /// Covers the page on screen below its first row of writing.
    func startReveal() {
        let i = cp
        reveal = (i, revealStops(i).first ?? 0)
        showReveal()
    }
    func nextStep() {
        guard let r = reveal else { return }
        if let n = revealStops(r.page).first(where: { $0 > r.y + 2 }), n < nb.pages[r.page].height - 1 { reveal = (r.page, n); showReveal(); return }
        // the page is all shown: on to the next page, or done
        if r.page + 1 < nb.pages.count { reveal = (r.page + 1, revealStops(r.page + 1).first ?? 0); canvas?.jump(page: r.page + 1, y: nil, animated: true); showReveal() }
        else { endReveal(); UIState.shared.say("All shown") }
    }
    func endReveal() { reveal = nil; showReveal() }
    func showReveal() {
        guard let cv = canvas else { return }
        for (j, pv) in cv.pages.enumerated() where j != reveal?.page { pv.hideCard() }
        guard let r = reveal, r.page < cv.pages.count else { return }
        cv.pages[r.page].showCard(at: r.y, next: { [weak self] in self?.nextStep() },
                                  moved: { [weak self] y in self?.reveal = (r.page, y) }, close: { [weak self] in self?.endReveal() })
    }

    // MARK: tape
    /// Tape tapped open in this session (opening the notebook again covers everything again).
    var tapeOpen: Set<String> = []
    /// The tape the Pencil is hovering over: shown see-through while it's there.
    var tapePeek: (id: String, page: Int, box: [Double])?
    var tapeShown: Set<String> { tapePeek.map { tapeOpen.union([$0.id]) } ?? tapeOpen }
    /// Studying: highlights in the Answer colour are covered with tape too.
    var tapeCover: Set<String> {
        guard t.tpHide else { return [] }
        return Set((nb.smart ?? t.smart).filter { $0.label.lowercased().contains("answer") }.map { $0.color.lowercased() })
    }
    /// The tape (or covered highlight) under a point, topmost first.
    func tapeAt(_ i: Int, _ x: Double, _ y: Double) -> Stroke? {
        guard i < nb.pages.count else { return nil }
        let cover = tapeCover
        return nb.pages[i].strokes.last { s in
            (s.tool == "tape" || (s.tool == "hl" && cover.contains(s.color.lowercased()))) && Geo.hits(s, x, y, s.w / 2 + 3 / unit(i))
        }
    }
    func toggleTape(_ s: Stroke, page i: Int) {
        if tapeOpen.contains(s.id) { tapeOpen.remove(s.id) } else { tapeOpen.insert(s.id) }
        if t.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        canvas?.refresh(i, rect: Geo.bb(s))
    }
    /// Show or cover every piece of tape in the notebook.
    func showAllTape(_ show: Bool) {
        let cover = tapeCover
        tapeOpen = show ? Set(nb.pages.flatMap { $0.strokes.filter { $0.tool == "tape" || ($0.tool == "hl" && cover.contains($0.color.lowercased())) }.map(\.id) }) : []
        refreshTape()
    }
    /// Pages with tape (or answer highlights) draw again.
    func refreshTape() {
        for (i, p) in nb.pages.enumerated() where p.strokes.contains(where: { $0.tool == "tape" || $0.tool == "hl" }) { canvas?.refresh(i) }
    }

    /// Double-tapped a tool: the tool to go back to once the stroke is done.
    var oneShot: String? { didSet { oneShotTool = oneShot == nil ? nil : t.tool } }
    private var oneShotTool: String?         // the tool that was double-tapped
    /// A stroke is done: a double-tapped tool goes back to the tool from before, and so does the eraser when its
    /// "Back to my tool after erasing" switch is on (however it was picked: toolbar, Pencil double-tap, gesture).
    func endOneShot() {
        if let back = oneShot {
            let was = oneShotTool
            oneShot = nil
            // (another tool was picked since, from the ring or a preset: that one stays)
            if was == t.tool { if t.tool != back { prevTool = t.tool; set.t.tool = back }; return }
        }
        if t.tool == "eraser", t.er.back == true {
            let back = prevTool != "eraser" && (ToolState.isInk(prevTool) || ["pencil", "lasso", "text", "tape"].contains(prevTool)) ? prevTool : "pen"
            prevTool = "eraser"; set.t.tool = back
        }
    }
    var lastAdd = Date.distantPast
    private var saveTask: Task<Void, Never>?
    static var clips: [ClipData] = []

    /// For the memory profile: editors made, and still alive.
    nonisolated(unsafe) static var made = 0, alive = 0
    deinit { Self.alive -= 1 }
    init(item: Item) {
        Self.made += 1; Self.alive += 1
        let et = Energy.begin(); defer { Energy.end("Opening editor (main)", et) }
        pkg = item.url
        itemID = item.id
        // one editor per notebook: another one still open on it (the side window, a tab being replaced) saves
        // now and stops writing, so the two can't save over each other's changes
        for e in UIState.shared.editors.allObjects where e.itemID == item.id && !e.gone {
            e.flush(); e.gone = true; e.viewOnly = true
        }
        // a save of this notebook may still be finishing in the background (you just left it), or Claude may be
        // writing to it: wait for those, so this never opens the older copy
        Self.saveQ.sync {}
        let r = NotebookFile.read(item.url)
        nb = r.nb
        if r.state == .ok { NotebookFile.keep(r.nb, item.url) }      // coming back to this tab is instant
        pdf = NotebookFile.pdf(item.url)
        DispatchQueue.global(qos: .utility).async { relieveMemory() }      // what reading the file used
        // start reading PDF words so highlights can snap right away
        // (only around the page you'll land on: the rest are read when you get to them — reading 300 pages up
        // front made opening a long PDF slow on an M1, and the cache only keeps 60 anyway)
        let start = min(max(0, LastPage.get(item.url)), max(0, nb.pages.count - 1))
        exportedPage = start
        // a PDF copy missing or older than the notebook (made before this version, or the app was closed early):
        // the first close or trip to the background makes it
        if let nd = item.url.appendingPathComponent(NotebookFile.mainName).changedAt, (item.url.pdfCopy.changedAt ?? .distantPast) < nd { exportedRev = -1 }
        for p in nb.pages[max(0, start - 3)..<min(nb.pages.count, start + 6)].compactMap(\.pdf) { _ = PDFText.words(pkg: pkg, pdfPage: p) }
        tidyIndex()
        // pages not read yet (or read by an older version): read them in the background now, not later
        if Settings.shared.t.localOcr && Settings.shared.t.hwWhen != "charging" && OCR.unread(item.url, nb) > 0 {
            let u = item.url
            Task.detached(priority: .utility) { try? await Task.sleep(for: .seconds(2)); await OCR.index(u) }
        }
        switch r.state {
        case .broken:
            // say so, and never save: the file stays exactly as it is
            DispatchQueue.main.async { UIState.shared.say("This notebook couldn't be opened, so nothing will be saved to it. The file wasn't changed.") }
        case .recovered:
            // writing from before a crash (or the last good copy) came back: save it properly now
            Task { @MainActor [weak self] in self?.savedRev = -1; self?.saveInBackground() }
        case .ok: break
        }
    }

    var set: Settings { Settings.shared }
    var t: ToolState { self.set.t }
    var isPDF: Bool { nb.isPDF }

    // MARK: saving
    // Saved a moment after you stop (2.5 s), and at least every 20 s while you keep going (before, writing
    // without a pause never saved until you stopped). In between, the pages you changed go to a small journal
    // every few seconds, so a crash costs at most a few seconds. Both run on one background queue, in order.
    private var firstChange: Date?          // first change not saved yet
    private var dirtyPages = Set<String>()  // pages changed since the last full save (every journal holds all of them)
    private var structural = false          // pages added, removed or moved: save soon (the journal holds pages only)
    private var journalTask: Task<Void, Never>?
    private var journalFirst: Date?
    func changed() {
        if collab != nil, !remoteApplying { shareMetaSoon() }
        rev += 1        // tells only the views that show the notebook (DocPulse), not the whole editor
        let now = Date()
        if firstChange == nil { firstChange = now }
        let waited = now.timeIntervalSince(firstChange ?? now)
        // The full file is rewritten after 30 s without changes (at most a minute after the first one), and right
        // away when you switch tabs, leave the app or close it. Until then each pause writes only the pages you
        // changed (the journal, below), which is all a crash needs. It used to rewrite the whole notebook at every
        // 2.5 s pause in your writing: on a long notebook, most of the app's work while writing.
        // Changes the journal can't hold (comments, the index, the chat, Claude's marks) still save within seconds.
        if !justTouched { metaPending = true }
        justTouched = false
        let delay = structural ? 0.8 : metaPending ? max(0.25, min(2.5, 20 - waited)) : max(0.25, min(30, 60 - waited))
        let idle = delay >= 30
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard !Task.isCancelled, let self else { return }
            NotificationCenter.default.post(name: .snDocSaved, object: self.itemID)
            self.saveInBackground()
            // read the new handwriting a few seconds after you stop writing
            if idle && self.t.localOcr && self.t.hwWhen == "idle" && !Power.quiet {   // Lighter mode: read when you close it instead
                self.readTask?.cancel()
                let u = self.pkg
                self.readTask = Task.detached(priority: .utility) {
                    try? await Task.sleep(for: .seconds(4))
                    if !Task.isCancelled { await OCR.index(u) }
                }
            }
        }
        scheduleJournal()
    }
    /// Notes which pages an edit touched (for the journal).
    func touched(_ pages: [Int]) { for i in pages where i < nb.pages.count { dirtyPages.insert(nb.pages[i].id) }; justTouched = true }
    private var justTouched = false     // the change being reported was to pages (the journal can hold it)
    var metaPending = false     // a change the journal can't hold is waiting for the full save
    private func scheduleJournal() {
        guard !dirtyPages.isEmpty, !gone else { return }
        let now = Date()
        if journalFirst == nil { journalFirst = now }
        let delay = max(0.2, min(1.0, 5 - now.timeIntervalSince(journalFirst ?? now)))
        journalTask?.cancel()
        journalTask = Task { [weak self] in
            try? await Task.sleep(for: .milliseconds(Int(delay * 1000)))
            guard !Task.isCancelled, let self else { return }
            self.writeJournal()
        }
    }
    /// Writes every page changed since the last full save (not just since the last journal: a journal replaces
    /// the one before, so writing only the newest changes could drop earlier ones if the app crashed).
    private func writeJournal() {
        journalFirst = nil
        let ids = dirtyPages
        guard !gone, !ids.isEmpty else { return }
        let pages = nb.pages.filter { ids.contains($0.id) }, u = pkg
        Self.saveQ.async { if FileManager.default.fileExists(atPath: u.path) { NotebookFile.writeJournal(pages, at: u) } }
        NotificationCenter.default.post(name: .snDocSaved, object: itemID)      // the side window follows along
    }
    private var readTask: Task<Void, Never>?
    /// Saves go through one background queue: autosaves don't block writing, and a final flush runs after them in order.
    nonisolated private static var saveQ: DispatchQueue { NotebookFile.queue }
    /// The `rev` the file on disk has: switching tabs or leaving the app with nothing changed writes nothing.
    private var savedRev = 0
    /// Changes since the PDF copy and thumbnail were last made in this session.
    private var exportedRev = 0, exportedPage = -1, thumbRev = 0
    private var lastExport = Date.distantPast
    private func saveInBackground() {
        guard !gone else { return }
        if rev == savedRev && !structural && !metaPending && dirtyPages.isEmpty { saveTask?.cancel(); return }
        savedRev = rev
        // everything so far is in this save: the journal and the timers start over
        firstChange = nil; structural = false; metaPending = false; dirtyPages = []; journalTask?.cancel(); journalFirst = nil
        let snapshot = nb, u = pkg, c = collab, seq = collab?.seq
        Self.saveQ.async { [weak self] in
            guard FileManager.default.fileExists(atPath: u.path) else { return }
            let ok = NotebookFile.saveOrHold(snapshot, at: u)
            DispatchQueue.main.async {
                if ok, let seq { c?.saved(seq) }       // (even when the notebook has been closed since)
                self?.landed(ok)
            }
        }
    }
    /// A save finished. When it couldn't be written, the notebook still counts as changed, so the next save writes it.
    private func landed(_ ok: Bool) { if !ok, !NotebookFile.isBroken(pkg) { savedRev = -1; metaPending = true } }
    /// Set when the notebook was renamed, moved or deleted from the library: this editor must never write again
    /// (saving would recreate the old folder — a ghost copy, or a deleted notebook coming back).
    var gone = false
    /// Saves now without making you wait: the write happens in the background (opening this notebook again
    /// waits for it). Used when you switch tabs or leave the app — on a big notebook the old blocking save
    /// was a visible freeze on older iPads.
    func saveNow() {
        saveTask?.cancel()
        saveInBackground()
    }
    func flush() {
        saveTask?.cancel()
        guard !gone else { return }
        keepTyping()
        saveTask?.cancel()
        firstChange = nil; structural = false; metaPending = false; dirtyPages = []; journalTask?.cancel(); journalFirst = nil
        let snapshot = nb, u = pkg, r = rev, seq = collab?.seq
        let ok = Self.saveQ.sync { FileManager.default.fileExists(atPath: u.path) ? NotebookFile.saveOrHold(snapshot, at: u) : true }
        savedRev = r
        if ok, let seq { collab?.saved(seq) }
        landed(ok)
    }
    /// The app is going to the background with this notebook open: save, and bring the PDF copy in Files
    /// up to date too (before, it only updated when you left the notebook — switch apps and it kept the old version).
    func backgrounded() {
        guard !gone, !NotebookFile.isBroken(pkg), FileManager.default.fileExists(atPath: pkg.path) else { return }
        // the page you're on, in case the app is closed from here (it only noted it when you left the notebook)
        if !inPeek || hasRail { LastPage.set(pkg, cp) }
        keepTyping()
        finishShape()
        // iOS gives the app time to finish: the save first, then the thumbnail and the PDF copy
        var bg = UIBackgroundTaskIdentifier.invalid
        bg = UIApplication.shared.beginBackgroundTask { UIApplication.shared.endBackgroundTask(bg) }
        saveNow()
        // the PDF copy (seconds of work on a long notebook) and the thumbnail only when something changed
        // The PDF copy is seconds of processor on a long notebook, and you may switch apps every few minutes while
        // writing: going to the background remakes it at most every 5 minutes (closing the notebook always does)
        let soon = Date().timeIntervalSince(lastExport) < 300
        // a locked notebook gets no PDF copy in Files and no preview
        let locked = Locks.isLocked(itemID)
        let nb = self.nb, u = pkg, keep = t.keepPDF && !locked && rev != exportedRev && !soon, thumb = !locked && (rev != thumbRev || cp != exportedPage)
        if keep { exportedRev = rev; lastExport = Date() }
        thumbRev = rev; exportedPage = cp
        guard keep || thumb else { UIApplication.shared.endBackgroundTask(bg); return }
        Self.saveQ.async {
            DispatchQueue.global(qos: .utility).async {
                if thumb { NotebookFile.writeThumb(nb, at: u) }
                if keep { Exporter.writeSibling(nb, pkg: u) }
                relieveMemory()
                DispatchQueue.main.async { UIApplication.shared.endBackgroundTask(bg) }
            }
        }
    }
    /// Leaving the notebook: save, thumbnail, PDF copy next to it, handwriting index.
    func close() {
        canvas?.endTextEditing()       // a text box still open is kept (it was written back after the last save, and lost)
        finishShape()
        if !inPeek || hasRail, FileManager.default.fileExists(atPath: pkg.path) { LastPage.set(pkg, cp) }      // (renamed or deleted: its old place remembers nothing)
        saveNow()
        guard !gone, FileManager.default.fileExists(atPath: pkg.path) else { return }
        // nothing changed since the PDF copy and thumbnail were made: nothing to redo (closing used to re-read the
        // whole notebook and rebuild its PDF copy every time — seconds of processor on a long notebook)
        let changed = rev != exportedRev
        let locked = Locks.isLocked(itemID)
        let nb = self.nb, u = pkg, keep = t.keepPDF && !locked && changed, read = t.hwWhen != "charging" && changed, thumb = !locked && (rev != thumbRev || cp != exportedPage)
        exportedRev = rev; thumbRev = rev; exportedPage = cp
        readTask?.cancel()
        guard keep || read || thumb else { return }
        Task.detached(priority: .utility) {
            Self.saveQ.sync {}       // after the save above has landed
            if thumb { NotebookFile.writeThumb(nb, at: u) }
            if read { await OCR.index(u, final: true) }
            // after reading, so the PDF copy carries the text (never from a notebook that couldn't be read)
            // from the notebook as it is in memory (it was just saved): reading the whole file back first cost as
            // much as opening it. The handwriting text comes from ocr.json, which the PDF copy reads itself.
            if keep, !NotebookFile.isBroken(u) { Exporter.writeSibling(nb, pkg: u) }
            relieveMemory()
        }
    }

    // MARK: undo
    func snap(_ i: Int) -> (Int, [Stroke], [PageObject]) { (i, nb.pages[i].strokes, nb.pages[i].images) }
    func push(_ befores: [(Int, [Stroke], [PageObject])], _ label: String, cost: Int? = nil) {
        // connectors follow what they join, whatever moved it
        for b in befores where fixConnectors(b.0) { canvas?.refresh(b.0) }
        for b in befores where b.0 < nb.pages.count && Plots.graphChanged(b.1, nb.pages[b.0].strokes) && retick(b.0) { canvas?.refresh(b.0) }
        followMarks(befores.map { $0.0 })
        touched(befores.map { $0.0 })
        var op = UndoOp(pages: befores, label: label, t: Date(), cost: cost ?? undoCost(befores))
        if let d = defsWas { op.defs = d; op.hasDefs = true; defsWas = nil; metaPending = true }
        if collab != nil, !remoteApplying { op.delta = shareStep(befores) }
        undoS.append(op)
        trimUndo()
        redoS = []
        undoN = undoS.count; redoN = 0
        changed()
    }
    /// One stroke was just added at the end of page `i`.
    private func pushAdded(_ i: Int, _ label: String) {
        if nb.pages[i].strokes.last?.tool == "hl" { followMarks([i]) }
        guard let s = nb.pages[i].strokes.last else { return }
        // a curve drawn on a graph may change its ticks: the step then holds the page
        if Plots.inGraph(s) { push([(i, Array(nb.pages[i].strokes.dropLast()), nb.pages[i].images)], label); return }
        let at = nb.pages[i].strokes.count - 1
        if fixConnectors(i) { canvas?.refresh(i) }      // (they follow what they join: put right again on their own)
        touched([i])
        undoS.append(UndoOp(pages: [], label: label, t: Date(), one: .init(page: i, stroke: s, at: at, put: false)))
        trimUndo()
        redoS = []
        undoN = undoS.count; redoN = 0
        changed()
    }
    func push(_ i: Int, _ before: (Int, [Stroke], [PageObject]), _ label: String) { push([before], label) }
    /// One Undo step for a change to the page list (`before`: the pages as they were). Everything that knows a page by its
    /// number is renumbered here when the step hasn't done it itself (by giving what there was as `meta`, `frames` or `ai`).
    func pushStructural(_ before: [Page], _ label: String, meta: ([IndexEntry], [Comment])? = nil, frames: [BoardFrame]?? = nil, ai: ([TutorMark], [AIDraw])? = nil, paper: String? = nil) {
        var meta = meta, frames = frames, ai = ai
        let was = before.map(\.id)
        if was != nb.pages.map(\.id) {
            if meta == nil {
                meta = (nb.index, nb.comments)
                nb.index = withPages(nb.index, \.page, was); nb.comments = withPages(nb.comments, \.page, was)
            }
            if ai == nil {
                ai = (nb.marks, nb.draw)
                nb.marks = withPages(nb.marks, \.page, was); nb.draw = withPages(nb.draw, \.page, was)
            }
            if frames == nil, let f = nb.frames { frames = .some(f); nb.frames = withPages(f, \.board, was) }
            pagesMoved(was)
        }
        structural = true
        followMarks()
        var op = UndoOp(pages: [], label: label, t: Date(), structural: before, meta: meta)
        op.ai = ai; op.paper = paper
        if ai != nil { op.aiDone = aiIDs }
        if meta != nil { op.metaDone = (nb.index, nb.comments) }
        if collab != nil, !remoteApplying {
            shareStructure(before)
            // what the step changed on pages that were there already (a picture placed, a version restored)
            let was = Dictionary(before.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            op.delta = shareStep(nb.pages.enumerated().compactMap { i, p in was[p.id].flatMap { $0.strokes == p.strokes && $0.images == p.images ? nil : (i, $0.strokes, $0.images) } })
            op.after = PageProps.of(nb.pages); op.afterFrames = nb.frames
        }
        if let f = frames { op.frames = f; op.hasFrames = true }
        undoS.append(op)
        trimUndo()
        redoS = []; undoN = undoS.count; redoN = 0
        changed()
    }
    private func restore(redo: Bool) {
        guard let op = redo ? redoS.popLast() : undoS.popLast() else { return }
        // shared: take back only what this step did, leaving everyone else's changes alone
        // (a page step made while it was shared stays one after sharing has ended)
        if op.structural != nil, collab != nil || op.after != nil {
            let inv = undoSharedPages(op)
            followMarks()
            if redo { undoS.append(inv); trimUndo() } else { redoS.append(inv) }
            dropSel(); undoN = undoS.count; redoN = redoS.count
            structural = true; changed()
            return
        }
        if let ds = op.delta {
            let back = ds.map(\.inverted)
            for d in back { applyUndoDelta(d) }
            followMarks(back.compactMap { d in nb.pages.firstIndex { $0.id == d.p } })
            collab?.send(CollabOp(by: Me.id, k: "d", d: back.map { shareable($0.wire) }.filter { !$0.isEmpty }))
            var inv = UndoOp(pages: [], label: op.label, t: op.t); inv.delta = back
            swapDefs(op, &inv)
            if redo { undoS.append(inv); trimUndo() } else { redoS.append(inv) }
            dropSel(); undoN = undoS.count; redoN = redoS.count
            refreshOpenShape()
            changed()
            return
        }
        var inv: UndoOp
        if let o = op.one {
            inv = UndoOp(pages: [], label: op.label, t: op.t, one: .init(page: o.page, stroke: o.stroke, at: o.at, put: !o.put))
            if o.page < nb.pages.count {
                if o.put { nb.pages[o.page].strokes.insert(o.stroke, at: min(o.at, nb.pages[o.page].strokes.count)) }
                else if let k = nb.pages[o.page].strokes.lastIndex(where: { $0.id == o.stroke.id }) { nb.pages[o.page].strokes.remove(at: k); inv.one?.at = k }
                if o.stroke.tool == "hl" { followMarks([o.page]) }
                touched([o.page])
                let b = Geo.bb(o.stroke)
                if o.stroke.kind == nil, b.allSatisfy(\.isFinite) { canvas?.refresh(o.page, rect: [b[0] - 20, b[1] - 20, b[2] + 20, b[3] + 20]) } else { canvas?.refresh(o.page) }
            }
        } else if let st = op.structural {
            inv = UndoOp(pages: [], label: op.label, t: op.t, structural: nb.pages, meta: op.meta == nil ? nil : (nb.index, nb.comments))
            if op.hasFrames { inv.frames = nb.frames; inv.hasFrames = true; nb.frames = op.frames }
            if let a = op.paper { inv.paper = nb.paper; nb.paper = a }
            let ids = nb.pages.map(\.id), shown = nb.pages[safe: curPage]
            let was = ids, now = (nb.index, nb.comments)
            nb.pages = st; structural = true
            if let m = op.meta {
                // a bookmark or a comment added since that step isn't part of it: it stays
                let d = op.metaDone ?? now
                nb.index = NotesBack.merged(now.0, old: m.0, done: d.0, place: NotesBack.place) { withPages($0, \.page, was) }
                nb.comments = NotesBack.merged(now.1, old: m.1, done: d.1, place: NotesBack.place) { withPages($0, \.page, was) }
            }
            if let a = op.ai {
                let back = st.map(\.id), done = op.aiDone ?? []
                inv.ai = (nb.marks, nb.draw)
                nb.marks = Self.marksBack(nb.marks, a.0, done: done, \.page, was: ids, now: back) { (n: inout TutorMark, o: TutorMark) in n.box = o.box }
                nb.draw = Self.marksBack(nb.draw, a.1, done: done, \.page, was: ids, now: back) { (n: inout AIDraw, o: AIDraw) in n.p = o.p; n.w = o.w }
                inv.aiDone = aiIDs
            }
            pagesMoved(ids)
            followMarks()
            if op.meta != nil { inv.metaDone = (nb.index, nb.comments) }
            shp = nil; cmOpen = nil; canvas?.refreshPins()
            if nb.isBoard { boardBack(shown) } else { canvas?.rebuild() }
        } else {
            var back: [(Int, [Stroke], [PageObject])] = []
            for (i, s, m) in op.pages where i < nb.pages.count {
                back.append(snap(i)); nb.pages[i].strokes = s; nb.pages[i].images = m
            }
            followMarks(op.pages.map { $0.0 })
            inv = UndoOp(pages: back, label: op.label, t: op.t, cost: undoCost(back))
            touched(op.pages.map { $0.0 })
            for (i, _, _) in op.pages where i < nb.pages.count { canvas?.refresh(i) }
        }
        swapDefs(op, &inv)
        if redo { undoS.append(inv); trimUndo() } else { redoS.append(inv) }
        dropSel()
        refreshOpenShape()
        undoN = undoS.count; redoN = redoS.count
        changed()
    }
    /// The variables go back with the curves that use them.
    private func swapDefs(_ op: UndoOp, _ inv: inout UndoOp) {
        guard op.hasDefs else { return }
        inv.defs = nb.defs; inv.hasDefs = true
        nb.defs = op.defs; metaPending = true
    }
    func undo() { Counters.add("undo"); settleEdits(); restore(redo: false) }
    private var aiIDs: Set<String> { Set(nb.marks.map(\.id)).union(nb.draw.map(\.id)) }
    /// The AI's marks after undoing a page step: the ones it moved go back where they were (`old`), the ones it took away come
    /// back, and the ones made since stay with their page. `done`: what there was right after the step; anything in it that's
    /// gone now was cleared since and stays gone. `was`, `now`: the page ids before and after undoing.
    nonisolated static func marksBack<T: Identifiable>(_ l: [T], _ old: [T], done: Set<String>, _ k: WritableKeyPath<T, Int>, was: [String], now: [String],
                                                       place: (inout T, T) -> Void) -> [T] where T.ID == String {
        let cur = Dictionary(l.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a }), had = Set(old.map(\.id))
        let at = Dictionary(now.enumerated().map { ($0.element, $0.offset) }, uniquingKeysWith: { a, _ in a })
        var out: [T] = []
        for o in old {
            guard var n = cur[o.id] else { if !done.contains(o.id) { out.append(o) }; continue }
            n[keyPath: k] = o[keyPath: k]; place(&n, o); out.append(n)
        }
        for n in l where !had.contains(n.id) && !done.contains(n.id) {
            guard let id = was[safe: n[keyPath: k]], let p = at[id] else { continue }
            var x = n; x[keyPath: k] = p; out.append(x)
        }
        return out
    }
    /// The page list changed: what's open on a page (the selection, the AI's question, the magnifier, the reveal card, where
    /// Back goes) stays with that page. `was`: the page ids its numbers mean.
    func pagesMoved(_ was: [String]) {
        let at = Dictionary(nb.pages.enumerated().map { ($0.element.id, $0.offset) }, uniquingKeysWith: { a, _ in a })
        func to(_ i: Int) -> Int? { was[safe: i].flatMap { at[$0] } }
        if let s = sel, to(s.page) != s.page { if let j = to(s.page) { sel?.page = j } else { sel = nil } }
        if let a = aiScope, to(a.page) != a.page { if let j = to(a.page) { aiScope?.page = j } else { aiScope = nil } }
        if let e = cellEdit, to(e.page) != e.page { if let j = to(e.page) { cellEdit?.page = j } else { cellEdit = nil } }
        if let b = cameFrom { cameFrom = to(b) }
        if let m = mag { if let j = to(m.page) { mag?.page = j } else { mag?.page = min(m.page, nb.pages.count - 1) } }
        if let r = reveal { if let j = to(r.page) { reveal = (j, r.y) } else { reveal = nil } }
    }
    /// A whiteboard after Undo, Redo or someone else changed its boards: still on the board you were on, looking at the
    /// same spot at the same size (growing changes the board's scale, so undoing it left you zoomed in somewhere else).
    func boardBack(_ shown: Page?) {
        if let s = shown, let i = nb.pages.firstIndex(where: { $0.id == s.id }) {
            curPage = i
            if let m = Self.regrown(s, nb.pages[i]) { canvas?.boardGrew(page: i, f: m.f, dx: m.dx, up: m.up) } else { canvas?.rebuild(); canvas?.showFrames() }
        } else {
            curPage = min(curPage, nb.pages.count - 1)
            canvas?.rebuild(); canvas?.showBoard()
        }
    }
    /// How everything on a board moved between two sizes of it (told by something that's on both), or nil when it's the same size.
    nonisolated static func regrown(_ a: Page, _ b: Page) -> (f: Double, dx: Double, up: Double)? {
        guard a.bs != b.bs || a.height != b.height else { return nil }
        let f = max(1, a.bs ?? 1) / max(1, b.bs ?? 1)
        for s in a.strokes where s.pts.count > 1 {
            if let t = b.strokes.first(where: { $0.id == s.id }), t.pts.count > 1 { return (f, t.pts[0] - s.pts[0] * f, t.pts[1] - s.pts[1] * f) }
        }
        for o in a.images { if let t = b.images.first(where: { $0.id == o.id }) { return (f, t.x - o.x * f, t.y - o.y * f) } }
        return (f, 0, 0)
    }
    /// Points of ink only this undo step keeps alive: strokes the page no longer has, or whose points
    /// changed. Unchanged strokes share their memory with the page, so they cost nothing extra.
    private func undoCost(_ ps: [(Int, [Stroke], [PageObject])]) -> Int {
        // Array == answers at once when both share the same memory, which is the question here
        var n = 0
        for (i, ss, _) in ps where i < nb.pages.count {
            let cur = nb.pages[i].strokes
            // usual case (a stroke added or a few changed): both lists line up, compare in step
            var k = 0
            while k < ss.count && k < cur.count && ss[k].id == cur[k].id {
                if ss[k].pts != cur[k].pts { n += ss[k].pts.count / 3 }
                k += 1
            }
            guard k < ss.count else { continue }
            // the rest out of step (strokes removed or reordered): look them up
            var now: [String: [Double]] = [:]
            now.reserveCapacity(cur.count - min(k, cur.count))
            for s in cur[min(k, cur.count)...] { now[s.id] = s.pts }
            for s in ss[k...] {
                if let p = now[s.id], p == s.pts { continue }
                n += s.pts.count / 3
            }
        }
        return n
    }
    /// Undo keeps at most the chosen number of steps, and drops the oldest when the ink they hold
    /// gets big (moving everything on a full page several times can hold millions of points).
    private func trimUndo() {
        while undoS.count > Power.undoLimit { undoS.removeFirst() }
        let budget = Power.lite ? 1_500_000 : 4_000_000
        var total = undoS.reduce(0) { $0 + $1.cost }
        while total > budget && undoS.count > 1 { total -= undoS.removeFirst().cost }
    }
    // MARK: Claude's floating marks
    /// Put Claude's marks down on the paper for good (they become ordinary ink you can select, erase, export).
    func keepFloat(page i: Int, _ batch: String? = nil) {
        guard i < nb.pages.count else { return }
        let before = snap(i)
        for k in nb.pages[i].strokes.indices where nb.pages[i].strokes[k].ai != nil && (batch == nil || nb.pages[i].strokes[k].ai == batch) { nb.pages[i].strokes[k].ai = nil }
        for k in nb.pages[i].images.indices where nb.pages[i].images[k].ai != nil && (batch == nil || nb.pages[i].images[k].ai == batch) { nb.pages[i].images[k].ai = nil }
        push(i, before, "Keep AI writing"); changed(); canvas?.refresh(i)
        if t.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }
    func removeFloat(page i: Int, _ batch: String? = nil) {
        guard i < nb.pages.count else { return }
        let before = snap(i)
        nb.pages[i].strokes.removeAll { $0.ai != nil && (batch == nil || $0.ai == batch) }
        nb.pages[i].images.removeAll { $0.ai != nil && (batch == nil || $0.ai == batch) }
        push(i, before, "Remove AI writing"); changed(); canvas?.refresh(i)
        UIState.shared.say("Removed", action: ("Undo", { [weak self] in self?.undo() }))
    }
    func redo() { settleEdits(); restore(redo: true) }
    /// Undo or Redo in the middle of something (typing in a text box, dragging a shape, an equation half typed): what it
    /// changed so far becomes a step of its own first. Its old copy of the page used to stay behind and become some later
    /// step's "before", so undoing that one took away everything written in between.
    private func settleEdits() {
        canvas?.endTextEditing()
        canvas?.cutOffDrag(); mirror?.cutOffDrag()
        finishShape()
        finishDefs()
        closeEdits { _ in true }
    }
    /// A drag, an erase or a live shape edit that was never finished gets its Undo step now. `same`: whether page `i` is
    /// still the page it was; if one isn't, the change stays (and is saved) without a step.
    func closeEdits(_ same: (Int) -> Bool) {
        guard moveBefore != nil || shapeBefore != nil || !eraseBefores.isEmpty else { return }
        var open: [(list: [(Int, [Stroke], [PageObject])], label: String)] = []
        if let b = moveBefore { open.append((list: [b], label: "Moved")) }
        if let b = shapeBefore { open.append((list: [b], label: shapeLabel)) }
        if !eraseBefores.isEmpty { open.append((list: Array(eraseBefores.values), label: "Erased")) }
        moveBefore = nil; shapeBefore = nil; eraseBefores = [:]
        for o in open {
            guard !remoteApplying, o.list.allSatisfy({ same($0.0) && $0.0 < nb.pages.count }) else { changed(); continue }
            for b in o.list { canvas?.endLiveShape(b.0) }
            if o.list.contains(where: { b in nb.pages[b.0].strokes != b.1 || nb.pages[b.0].images != b.2 }) { push(o.list, o.label) }
        }
    }
    /// The open shape's handles and menu follow it after Undo or Redo (they stayed where it had been), and go if it's gone.
    private func refreshOpenShape() {
        guard shp != nil else { return }
        if shpStroke == nil { closeShape() } else { canvas?.refreshShape() }
    }
    /// The selection goes, its box on the page with it, and Select hands back the tool you had (see `clearSel`).
    func dropSel() {
        if cropping != nil { cropping = nil }
        if sel != nil { sel = nil; canvas?.refreshSel(); mirror?.refreshSel() }
        if let r = selReturn { selReturn = nil; if t.tool == "lasso" { set.t.tool = r } }
    }

    // MARK: ink
    /// PDF words on a page (nil while they load; the page refreshes when ready).
    func pdfWords(_ i: Int) -> [TextWord]? {
        guard i < nb.pages.count, let p = nb.pages[i].pdf else { return nil }
        return PDFText.words(pkg: pkg, pdfPage: p)
    }
    func commit(_ s: Stroke, page i: Int) {
        guard i < nb.pages.count else { return }
        defer { if magOn { magFollow(s, page: i) }; if nb.isBoard { growBoard(s, page: i) } }
        let before = collab != nil ? snap(i) : nil
        var st = s
        // highlighting a PDF snaps to the words underneath
        if st.tool == "hl", st.shape != true, t.hlText != false, let w = pdfWords(i), let snapped = PDFText.snap(st, w) { st = snapped }
        // filed under its colour's category (the entry itself comes with the Undo step), unless it opens a comment or
        // this brush is set not to
        if st.tool == "hl" {
            let off = st.ix == "-"
            st.ix = nil
            if st.cm != nil { st.cm = UID.make() } else if !off { st.ix = smartRule(st.color)?.key }
        }
        if collab != nil { st.by = Me.id; if privateMode { st.pv = true } }
        if Recorder.shared.recording(itemID) { st.at = (Date().timeIntervalSince1970 * 10).rounded() / 10 }
        nb.pages[i].strokes.append(st)
        let label = st.tool == "hl" ? "Highlight" : st.tool == "pencil" ? "Pencil" : "Pen"
        if let before { push([before], label, cost: 0) } else { pushAdded(i, label) }
        canvas?.refresh(i, rect: Geo.bb(st), added: st)
        if st.tool == "hl", st.cm != nil { cmNew(i, Geo.bb(st), st.color, sid: st.id) }
    }

    /// A scribble inside a graph shades the area it's in (enclosed by the curves, the x axis and the graph's
    /// edges). False when it isn't inside a graph, so it can erase instead.
    func scribbleFill(_ s: Stroke, page i: Int) -> Bool {
        guard t.graph.scribbleFill != false, i < nb.pages.count, s.pts.count >= 9 else { return false }
        let b = Geo.ptsBox(s.pts), cx = (b[0] + b[2]) / 2, cy = (b[1] + b[3]) / 2
        guard let ax = axesAt(i, cx, cy), var A = ax.geo, A.polar != true, let ai = nb.pages[i].strokes.firstIndex(where: { $0.id == ax.id }) else { return false }
        Shapes.normAxes(&A)
        // mostly inside the graph
        let box = Shapes.box("axes", A)
        var n = 0, inside = 0, k = 0
        while k < s.pts.count { n += 1; if s.pts[k] >= box[0] && s.pts[k] <= box[2] && s.pts[k + 1] >= box[1] && s.pts[k + 1] <= box[3] { inside += 1 }; k += 3 }
        guard Double(inside) >= Double(n) * 0.8 else { return false }
        let m = Shapes.AxMap(g: A)
        guard m.sx != 0, m.sy != 0 else { return false }
        var g = ShapeGeo(); g.tpl = "fill"; g.gid = A.gid
        g.x0 = A.xmin! + (cx - A.ox!) / m.sx; g.y0 = A.ymin! + (cy - A.oy!) / m.sy
        var f = Stroke(); f.tool = "pen"; f.color = s.color; f.w = 1; f.kind = "fill"; f.shape = true; f.closed = true; f.geo = g
        f = Plots.placeFill(f, on: A, curves: nb.pages[i].strokes.filter { $0.kind == "plot" && $0.geo?.gid == A.gid })
        guard f.pts.count >= 12 else { return false }
        let before = snap(i)
        nb.pages[i].strokes.insert(f, at: ai + 1)      // just above the axes: under the curves
        push(i, before, "Shaded")
        canvas?.refresh(i)
        return true
    }

    /// `tool`: a marker scribble only erases marker, a highlighter scribble only highlights; pen and pencil erase any ink.
    /// Rules tuned in Tools/scribble-check (tune2.py) on the user's own notebooks: real scratch-outs must erase,
    /// letters written over a line or next to other letters (Σ, M, W, cursive "ng") must not.
    func scribbleErase(_ P: [Double], page i: Int, tool: String = "pen") -> Bool {
        guard let shape = Geo.scribbleShape(P, least: 10 / unit(i)) else { return false }
        let pool = nb.pages[i].strokes.filter { $0.lk != true && (tool == "marker" || tool == "hl" ? $0.tool == tool : true) }      // (locked ink stays)
        let cut = Geo.scribbleCut(pool, P)
        guard !cut.remove.isEmpty else { return false }
        // only when drawn on top of that ink: letters written on empty paper never erase anything
        let under = nb.pages[i].strokes.filter { cut.remove.contains($0.id) }
        let cov = Geo.coverage(P, over: under), cr = Geo.crossings(P, over: under)
        // going over a line again to darken it is writing
        if Geo.isRetrace(P, over: under) { return false }
        if shape.loopy {
            // few legs that loop over themselves: cursive does that too, so only a clear scratch-out counts
            guard cr >= 5 && cov >= 0.5 else { return false }
        } else if shape.legs <= 4 {
            // three or four legs is also an M, W or Σ: it has to cut across the ink, not just lie near it
            guard cr >= 3 || (cr >= 2 && cov >= 0.5) else { return false }
        } else {
            // on top of ink: much of it lies on the ink, or it crosses the ink again and again (big loose scribbles)
            guard cov >= 0.25 || cr >= 3 || (cr >= 2 && cov >= 0.125) else { return false }
        }
        // almost all of it on the ink and cutting across it again and again: a scratch-out whatever its size
        let sure = cov >= 0.85 && cr >= 5 && Geo.steepCrossings(P, over: under) >= 5
        if !sure {
            let whole = under.filter { Geo.scribbleWhole($0, P) }
            // only trimming a long line (nothing taken whole): a few clean legs across a line are a letter
            if whole.isEmpty && shape.legs <= 4 && shape.selfCross < 3 { return false }
            // bigger than the letters it would erase (a letter written next to another is the same size);
            // five or more legs is a scratch-out, so a short word under it (about as wide as tall) still goes
            if !whole.isEmpty {
                let hs = whole.map { Geo.bb($0)[3] - Geo.bb($0)[1] }.sorted()
                let b = Geo.ptsBox(P), need = shape.legs <= 4 ? 1.5 : 0.9
                if max(b[2] - b[0], b[3] - b[1]) < need * hs[hs.count / 2] { return false }
            }
        }
        let before = snap(i)
        // cutting part of a longer stroke needs a clearly on-ink scribble; whole strokes under it go either way
        let partial = Set(cut.add.isEmpty ? [] : nb.pages[i].strokes.filter { cut.remove.contains($0.id) && !Geo.scribbleWhole($0, P) }.map(\.id))
        let cutOK = cov >= 0.25 || cr >= 3
        guard cutOK || cut.remove.count > partial.count else { return false }
        nb.pages[i].strokes.removeAll { cut.remove.contains($0.id) && (cutOK || !partial.contains($0.id)) }
        if cutOK { nb.pages[i].strokes += cut.add }
        settleGraphs(i)
        push(i, before, "Scribble erase")
        canvas?.refresh(i)
        return true
    }

    var eraseBefores: [Int: (Int, [Stroke], [PageObject])] = [:]
    var eraseLast: (Int, Double, Double)?
    private var eraseBoxes: [String: [Double]] = [:]   // stroke bounds for this erase gesture (checked before the exact test)
    func eraseBegin() { eraseBefores = [:]; eraseLast = nil; eraseBoxes = [:] }
    /// Erases along the path from the last eraser position, so fast swipes don't skip strokes,
    /// and redraws everything that changed (a whole-stroke erase can remove ink far from the tip).
    func eraseAt(_ i: Int, _ x: Double, _ y: Double) {
        guard i < nb.pages.count, x.isFinite, y.isFinite else { return }
        let r = max(t.er.r / unit(i), 0.3), prec = t.er.mode == "precision"
        var samples: [(Double, Double)] = [(x, y)]
        if let (li, lx, ly) = eraseLast, li == i {
            let d = hypot(x - lx, y - ly), n = min(60, Int(d / max(r * 0.5, 1)))
            if n > 0 { samples = (1...n).map { k in let f = Double(k) / Double(n + 1); return (lx + (x - lx) * f, ly + (y - ly) * f) } + samples }
        }
        eraseLast = (i, x, y)
        var changed = false
        var dirty = [x - r, y - r, x + r, y + r]
        func grow(_ b: [Double]) { dirty = [min(dirty[0], b[0]), min(dirty[1], b[1]), max(dirty[2], b[2]), max(dirty[3], b[3])] }
        // only the strokes whose box the ring's path crosses (a full page has thousands: copying them all for every
        // step of a fast swipe took longer than a frame)
        var x0 = x, y0 = y, x1 = x, y1 = y
        for p in samples { x0 = min(x0, p.0); x1 = max(x1, p.0); y0 = min(y0, p.1); y1 = max(y1, p.1) }
        var cut: [Int: [Stroke]] = [:]           // what's left of each stroke that lost something
        for k in nb.pages[i].strokes.indices {
            let id = nb.pages[i].strokes[k].id, rr = r + nb.pages[i].strokes[k].w / 2
            let b: [Double]
            if let c = eraseBoxes[id] { b = c } else { b = Geo.bb(nb.pages[i].strokes[k]); eraseBoxes[id] = b }
            if x1 < b[0] - rr || x0 > b[2] + rr || y1 < b[1] - rr || y0 > b[3] + rr { continue }
            let whole = nb.pages[i].strokes[k]
            if whole.lk == true { continue }      // locked ink stays
            var left = [whole], hit = false
            for (sx, sy) in samples {
                var out: [Stroke] = []
                for st in left {
                    let q: [Double]
                    if let c = eraseBoxes[st.id] { q = c } else { q = Geo.bb(st); eraseBoxes[st.id] = q }
                    if sx < q[0] - rr || sx > q[2] + rr || sy < q[1] - rr || sy > q[3] + rr || !Geo.hits(st, sx, sy, rr) { out.append(st); continue }
                    if !prec { hit = true; grow(q); continue }
                    // precision: exactly the ink under the ring goes (the circle reaches the ink's edge, not its middle),
                    // the rest of the stroke keeps its points
                    let bits = Geo.cutCircle(st, sx, sy, rr)
                    if bits.count == 1 && bits[0].id == st.id { out.append(st); continue }
                    hit = true; grow(q)
                    // a curve that's partly erased is still that curve, over what's left of it
                    out += st.kind == "plot" ? Plots.keep(bits, of: st, on: axesByID(i, st.geo?.gid)?.geo) : bits
                }
                left = out
                if left.isEmpty { break }
            }
            if hit { cut[k] = left; changed = true }
        }
        if changed {
            if eraseBefores[i] == nil { eraseBefores[i] = snap(i) }
            var out: [Stroke] = []; out.reserveCapacity(nb.pages[i].strokes.count)
            for (k, st) in nb.pages[i].strokes.enumerated() { if let l = cut[k] { out += l } else { out.append(st) } }
            nb.pages[i].strokes = out
            canvas?.refresh(i, rect: [dirty[0] - 20, dirty[1] - 20, dirty[2] + 20, dirty[3] + 20])
        }
    }
    func eraseEnd() {
        for (i, b) in eraseBefores where i < nb.pages.count {
            // only when the eraser took something of a graph
            let was = b.1.filter(Plots.inGraph)
            guard !was.isEmpty, was != nb.pages[i].strokes.filter(Plots.inGraph) else { continue }
            syncPlots(i); settleGraphs(i); canvas?.refresh(i)
        }
        if !eraseBefores.isEmpty { push(Array(eraseBefores.values), "Erased") }
        eraseBefores = [:]
    }

    // MARK: selection
    /// Circle-to-select: only when the loop actually goes around something. Then the loop itself turns into
    /// the selection (it isn't kept as ink). A plain circle or shape with nothing inside is left alone.
    func circleSelect(page i: Int, loop id: String, poly: [Double]) -> Bool {
        guard i < nb.pages.count, poly.count >= 8 else { return false }
        let inside: (Double, Double) -> Bool = { Geo.pip(poly, $0, $1) }
        let pg = nb.pages[i]
        let any = pg.strokes.contains { s in
            guard s.id != id else { return false }
            var c = 0, j = 0
            while j < s.pts.count { if inside(s.pts[j], s.pts[j + 1]) { c += 1 }; j += 3 }
            return Double(c) / Double(max(1, s.count)) >= 0.5
        } || pg.images.contains { inside($0.x + $0.w / 2, $0.y + $0.h / 2) }
          || (pdfWords(i)?.contains { inside(($0.x0 + $0.x1) / 2, ($0.y0 + $0.y1) / 2) } ?? false)
        guard any else { return false }
        let before = snap(i)
        nb.pages[i].strokes.removeAll { $0.id == id }
        push(i, before, "Circle to select")
        canvas?.refresh(i)
        finishLasso(poly, page: i)
        return true
    }

    func finishLasso(_ poly: [Double], page i: Int) {
        guard poly.count >= 8 else { return }
        let inside: (Double, Double) -> Bool = { Geo.pip(poly, $0, $1) }
        var pg = nb.pages[i]
        var selIDs = Set<String>()
        if t.sel == "precision" {
            let before = snap(i)
            var out: [Stroke] = [], split = false
            for s in pg.strokes {
                var c = 0, j = 0
                while j < s.pts.count { if inside(s.pts[j], s.pts[j + 1]) { c += 1 }; j += 3 }
                let n = s.count
                if c == 0 || s.lk == true { out.append(s); continue }       // (locked ink isn't cut either)
                if c == n { out.append(s); selIDs.insert(s.id); continue }
                // graphs are taken whole or not at all: a piece of an axis isn't a graph any more
                if s.kind == "axes" || Plots.isPart(s) { out.append(s); if c * 2 >= n { selIDs.insert(s.id) }; continue }
                let r = Geo.splitBy(s, inside)
                out += r.outs + r.ins; r.ins.forEach { selIDs.insert($0.id) }; split = true
            }
            if split { pg.strokes = out; nb.pages[i] = pg; push(i, before, "Cut for selection"); canvas?.refresh(i) }
        } else {
            let lb = Geo.polyBox(poly)
            for s in pg.strokes {
                let b = Geo.ptsBox(s.pts)
                if b[2] < lb[0] || b[0] > lb[2] || b[3] < lb[1] || b[1] > lb[3] { continue }       // nowhere near the loop
                var c = 0, j = 0
                while j < s.pts.count { if inside(s.pts[j], s.pts[j + 1]) { c += 1 }; j += 3 }
                if Double(c) / Double(max(1, s.count)) >= 0.5 { selIDs.insert(s.id) }
            }
        }
        let objs = Set(nb.pages[i].images.filter { inside($0.x + $0.w / 2, $0.y + $0.h / 2) }.map(\.id))
        let tx = pdfWords(i)?.filter { inside(($0.x0 + $0.x1) / 2, ($0.y0 + $0.y1) / 2) } ?? []
        if !selIDs.isEmpty || !objs.isEmpty { select(i, selIDs, objs); if !tx.isEmpty { sel?.tx = tx } }
        else {
            // nothing of yours inside: select the patch itself as a picture (a screenshot of that part of the
            // page, PDF and all). The PDF's own words come along for Copy text / Highlight in its menu.
            var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
            var j = 0; while j + 1 < poly.count { x0 = min(x0, poly[j]); x1 = max(x1, poly[j]); y0 = min(y0, poly[j + 1]); y1 = max(y1, poly[j + 1]); j += 2 }
            let least = 12 / unit(i)
            guard x1 - x0 > least, y1 - y0 > least else { return }
            sel = Selection(page: i, strokes: [], objects: [], box: [x0, y0, x1, y1], tx: tx.isEmpty ? nil : tx, area: true); canvas?.refresh(i)
        }
    }

    /// A picture of everything inside the selection's box: the paper or PDF, pictures and all ink,
    /// selected or not (a screenshot of that part of the page).
    func areaImage() -> UIImage? {
        guard let s = sel, s.page < nb.pages.count else { return nil }
        // a lassoed patch is taken as drawn; around your own writing, leave a little room
        let m = s.area ? 0.0 : 10.0
        let b = [s.box[0] - m, s.box[1] - m, s.box[2] + m, s.box[3] + m]
        guard b.allSatisfy({ $0.isFinite }), b[2] > b[0], b[3] > b[1] else { return nil }
        let r = CGRect(x: b[0], y: b[1], width: b[2] - b[0], height: b[3] - b[1])
        let k: CGFloat = min(3, 2400 / max(r.width, r.height))
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = true
        let pg = nb.pages[s.page]
        return UIGraphicsImageRenderer(size: CGSize(width: r.width * k, height: r.height * k), format: fmt).image { rc in
            let ctx = rc.cgContext
            ctx.setFillColor(UIColor.white.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: r.width * k, height: r.height * k))
            ctx.scaleBy(x: k, y: k); ctx.translateBy(x: -r.minX, y: -r.minY)
            PageRenderer.drawBackground(page: pg, nb: nb, pdf: pdf, ctx: ctx, k: k)
            ObjectDraw.draw(pg.images, pkg: pkg, ctx: ctx)
            StrokeDraw.drawInk(pg.strokes, ctx: ctx, k: k)
        }
    }
    func copyArea() {
        guard let s = sel, let im = areaImage() else { return }
        let b = s.box
        showCopied(im, clear: s.area ? nil : selImage(ink: false, page: s.page), page: s.page, x: min(Double(Ink.PW) - 40, b[2] + (b[2] - b[0]) / 2 + 16), y: (b[1] + b[3]) / 2)
    }
    /// The selection as a picture, shown in the copied card.
    func copySelImage() {
        guard let s = sel, let im = selImage(ink: true, page: s.page) else { return }
        let b = s.box
        showCopied(im, clear: selImage(ink: false, page: s.page), page: s.page, x: min(Double(Ink.PW) - 40, b[2] + (b[2] - b[0]) / 2 + 16), y: (b[1] + b[3]) / 2)
    }
    /// Drops a picture of the area onto the page beside it, ready to move.
    func areaToPicture() {
        guard let s = sel, let im = areaImage() else { return }
        let b = s.box, p = s.page
        clearSel()
        addImage(im, page: p, at: CGPoint(x: min(Double(Ink.PW) - 40, b[2] + (b[2] - b[0]) / 2 + 16), y: (b[1] + b[3]) / 2))
    }

    func select(_ i: Int, _ ss0: Set<String>, _ objs0: Set<String>) {
        let pg = nb.pages[i]
        // groups come along whole; locked things never get picked up
        let (ss, objs) = Self.widen(pg, ss0, objs0)
        guard !(ss.isEmpty && objs.isEmpty) || (ss0.isEmpty && objs0.isEmpty) else { sel = nil; canvas?.refresh(i); return }
        let box = Geo.bounds(pg.strokes.filter { ss.contains($0.id) }, pg.images.filter { objs.contains($0.id) })
        sel = Selection(page: i, strokes: ss, objects: objs, box: box)
        canvas?.refresh(i)
    }
    /// The one picture selected (for Crop).
    var selPicture: PageObject? {
        guard let s = sel, s.strokes.isEmpty, s.objects.count == 1, s.page < nb.pages.count else { return nil }
        return nb.pages[s.page].images.first { s.objects.contains($0.id) && $0.blob != nil }
    }
    var hasRail = true
    var inPeek = false                  // the quick-view panel
    @Published var viewOnly = false { didSet { canvas?.applyTouchMode() } }   // Pencil scrolls instead of writing
    weak var mirror: CanvasView?           // a second view of this notebook (split view, same notebook on both sides)
    let vp = ViewPulse()
    var moving: Bool {                   // scrolling, zooming or dragging something: menus step aside
        get { vp.moving } set { if vp.moving != newValue { vp.moving = newValue } }
    }
    var viewTick: Int {                  // the page view settled after a scroll or zoom (menus re-anchor then)
        get { vp.tick } set { vp.tick = newValue }
    }
    let study = StudySession()
    @Published var cropping: String?          // picture being cropped in place
    func cropCommit(_ id: String, frame: [Double], crop: [Double]) {
        guard let s = sel, s.page < nb.pages.count, frame.allSatisfy({ $0.isFinite }), crop.allSatisfy({ $0.isFinite }) else { cropping = nil; return }
        let before = snap(s.page)
        nb.pages[s.page].images = nb.pages[s.page].images.map { o in
            guard o.id == id else { return o }
            var n = o; n.x = frame[0]; n.y = frame[1]; n.w = max(4, frame[2]); n.h = max(4, frame[3])
            n.crop = crop == [0, 0, 1, 1] ? nil : crop
            return n
        }
        cropping = nil
        push(s.page, before, "Cropped")
        select(s.page, [], [id]); canvas?.refresh(s.page)
    }
    /// Whether the selection has anything a colour or line width can change (ink or typed text).
    var canStyleSel: Bool {
        guard let s = sel, s.page < nb.pages.count else { return false }
        return !s.strokes.isEmpty || nb.pages[s.page].images.contains { $0.kind == "text" && s.objects.contains($0.id) }
    }
    /// Recolours and/or rescales the line width of the selected strokes (one undo step).
    func restyleSel(color: String?, scale: Double?) {
        guard let s = sel, s.page < nb.pages.count, canStyleSel else { return }
        let before = snap(s.page), u = unit(s.page), cat = color.flatMap { smartRule($0)?.key }
        nb.pages[s.page].strokes = nb.pages[s.page].strokes.map { st in
            guard s.strokes.contains(st.id) else { return st }
            var n = st
            if let color, st.tool != "pencil" {
                n.color = color
                // another colour is another category (or none)
                if st.tool == "hl", st.cm == nil, st.color.lowercased() != color.lowercased() { n.ix = cat }
            }
            if let scale, scale.isFinite { n.w = Geo.clamp(st.w * scale, 0.3 / u, 80) }
            return n
        }
        // typed text takes the colour too (picking one for a selected text box did nothing)
        if let color {
            nb.pages[s.page].images = nb.pages[s.page].images.map { o in
                guard o.kind == "text", s.objects.contains(o.id) else { return o }
                var n = o; n.color = color
                let runs = (o.runs ?? []).compactMap { r -> TextRun? in var x = r; x.c = nil; return x.b == nil && x.i == nil && x.u == nil ? nil : x }
                n.runs = runs.isEmpty ? nil : runs
                return n
            }
        }
        guard nb.pages[s.page].strokes != before.1 || nb.pages[s.page].images != before.2 else { return }
        push(s.page, before, color != nil ? "Recoloured" : "Line width")
        canvas?.refresh(s.page)
    }
    func copySelText() {
        guard let tx = sel?.tx, !tx.isEmpty else { return }
        UIPasteboard.general.string = PDFText.text(tx); UIState.shared.say("Text copied")
    }
    func highlightSelText() {
        guard let s = sel, let tx = s.tx, !tx.isEmpty else { return }
        var base = Stroke(); base.tool = "hl"; base.color = t.hl.color
        if t.hl.cm == true { base.cm = "1" } else if t.hl.ix == false { base.ix = "-" }
        let st = PDFText.hlStroke(PDFText.lines(tx).map { [$0.words.first!.x0, $0.words.last!.x1, $0.y0, $0.y1] }, base: base)
        clearSel(); commit(st, page: s.page); canvas?.refresh(s.page)
    }
    func clearSel() {
        // only what changes: a @Published set (even to nil again) rebuilds every view watching the editor, and this
        // runs on every pen-down — on an older iPad that rebuild held up the start of every stroke
        if cropping != nil { cropping = nil }
        if let s = sel { sel = nil; canvas?.refresh(s.page) }
        // a selection that switched you to Select hands you back the tool you had once it's done
        if let r = selReturn { selReturn = nil; if t.tool == "lasso" { set.t.tool = r } }
    }
    /// Select for this one selection only (pasting, adding a picture); clearSel puts the old tool back.
    var selReturn: String?
    func tempLasso() { if t.tool != "lasso" { selReturn = t.tool; set.t.tool = "lasso" } }
    var cp: Int { max(0, min(curPage, nb.pages.count - 1)) }

    var selStrokes: [Stroke] { guard let s = sel else { return [] }; return nb.pages[s.page].strokes.filter { s.strokes.contains($0.id) } }
    var selObjects: [PageObject] { guard let s = sel else { return [] }; return nb.pages[s.page].images.filter { s.objects.contains($0.id) } }

    /// Settings → Snapping → Selections: the nearer edge of a moved selection pulls onto a grid line when close.
    /// Pulled back off a line, it lets go for the rest of the drag (with "Pull away to place freely").
    private var selSnapState = (held: false, loose: false)
    func selSnapped(_ i: Int, _ box: [Double], _ dx: Double, _ dy: Double) -> (Double, Double) {
        guard t.selSnap, box.count == 4, let g = pgrid(i, x: (box[0] + box[2]) / 2 + dx), !selSnapState.loose else { return (dx, dy) }
        let k = Geo.clamp(t.selSnapStrength, 0.05, 0.45)
        func pull(_ a: Double, _ b: Double, _ d: Double, _ step: Double, _ o: Double) -> Double? {
            // the edge nearer to a line wins; returns the change to `d`
            func off(_ v: Double) -> Double { let s = o + ((v - o) / step).rounded() * step; return s - v }
            let ea = off(a + d), eb = off(b + d)
            let e = abs(ea) <= abs(eb) ? ea : eb
            return abs(e) < step * k ? e : nil
        }
        let px = pull(box[0], box[2], dx, g.gx, g.ox), py = pull(box[1], box[3], dy, g.gy, g.oy)
        let on = px != nil || py != nil, ex = px ?? 0, ey = py ?? 0
        if t.snapRelease {
            if on { selSnapState.held = true } else if selSnapState.held { selSnapState = (false, true); return (dx, dy) }
        }
        return (dx + ex, dy + ey)
    }
    /// Moves or resizes the selection. Called live while dragging; `done` records undo.
    var moveBefore: (Int, [Stroke], [PageObject])?
    func transformSel(dx: Double, dy: Double, scale: Double, from base: Selection, baseStrokes: [Stroke], baseObjs: [PageObject], done: Bool, resize: Bool = false, record: Bool = true) {
        let i = base.page
        if moveBefore == nil { moveBefore = snap(i); selSnapState = (false, false) }
        var dx = dx, dy = dy
        // (a resize at exactly its own size, like a Pencil pressed harder before it moves, is still a resize: as a move
        // it snapped to the grid and left the sliding picture behind, which then stayed under the resized ink)
        if scale == 1, !resize {
            (dx, dy) = selSnapped(i, base.box, dx, dy)
            if done, record { (dx, dy) = Self.keptOn(base.box, dx, dy, height: nb.pages[i].height, room: 24 / unit(i), strokes: baseStrokes, objs: baseObjs) }
        }
        // keep the result on a sensible scale (no runaway sizes from extreme drags)
        let bw = max(base.box[2] - base.box[0], 1), bh = max(base.box[3] - base.box[1], 1)
        let scale = Geo.clamp(scale, max(0.02, 4 / max(bw, bh)), min(20, 4000 / max(bw, bh)))
        dx = Geo.clamp(dx, -3000, 3000); dy = Geo.clamp(dy, -3000, 3000)
        let ox = base.box[0], oy = base.box[1]
        let f: (Double, Double) -> (Double, Double) = { (ox + ($0 - ox) * scale + dx, oy + ($1 - oy) * scale + dy) }
        let scaleW = t.wmode == "scale"
        // a plain move: slide a picture of the selection (Select All on a full page used to rebuild and
        // redraw thousands of strokes every frame); the strokes themselves move once, on release
        if !done && scale == 1 && !resize, let cv = canvas, cv.slideSnapshot(i, strokes: baseStrokes, objs: baseObjs, box: base.box, dx: dx, dy: dy) {
            let b = base.box
            sel?.box = [b[0] + dx, b[1] + dy, b[2] + dx, b[3] + dy]
            cv.refreshSel()
            return
        }
        var pg = nb.pages[i]
        let ms = Dictionary(baseStrokes.map { ($0.id, Geo.xf($0, f, sc: scale, scaleWidth: scaleW)) }, uniquingKeysWith: { a, _ in a })
        let mo = Dictionary(baseObjs.map { ($0.id, Geo.xf($0, f, sc: scale)) }, uniquingKeysWith: { a, _ in a })
        pg.strokes = pg.strokes.map { ms[$0.id] ?? $0 }
        pg.images = pg.images.map { mo[$0.id] ?? $0 }
        nb.pages[i] = pg
        let b = base.box
        sel?.box = [ox + dx, oy + dy, ox + (b[2] - ox) * scale + dx, oy + (b[3] - oy) * scale + dy]
        // while dragging, the selection draws on the live layer (smooth); the page redraws once on release
        if done {
            // the picture hands over to the real strokes (drawn live until the page tiles catch up)
            if canvas?.hasSnapshot(i) == true { canvas?.showLiveShape(i, Array(ms.values), objs: Array(mo.values)); canvas?.dropSnapshot(i) }
            canvas?.endLiveShape(i)
        } else { canvas?.showLiveShape(i, Array(ms.values), objs: Array(mo.values)); canvas?.refreshSel() }
        if done, let mb = moveBefore {
            syncPlots(i); canvas?.refresh(i)
            if record { push(i, mb, scale == 1 ? "Moved" : "Resized") }      // (not when it goes on to another page: that's one step together)
            moveBefore = nil
        }
    }
    /// A selection let go past the page's edge keeps a little of itself on the page: all the way off, it couldn't be seen
    /// or picked up again. Marker ink is allowed beside the page.
    nonisolated static func keptOn(_ b: [Double], _ dx: Double, _ dy: Double, height: Double, room: Double, strokes: [Stroke], objs: [PageObject]) -> (Double, Double) {
        guard b.count == 4, !objs.isEmpty || strokes.contains(where: { $0.tool != "marker" }) else { return (dx, dy) }
        let mx = min(room, b[2] - b[0]), my = min(room, b[3] - b[1])
        return (Geo.clamp(dx, mx - b[2], Double(Ink.PW) - mx - b[0]), Geo.clamp(dy, my - b[3], height - my - b[1]))
    }

    /// Reads the selected handwriting (both engines) and hands back the text.
    func readSel() async -> String? {
        guard let s = sel, s.page < nb.pages.count else { return nil }
        var p = nb.pages[s.page]
        p.strokes = p.strokes.filter { s.strokes.contains($0.id) }
        p.images = []
        guard !p.strokes.isEmpty else { return nil }
        let nb = self.nb, u = pkg
        let lines = await Task.detached(priority: .userInitiated) { await HW.read(p, nb: nb, pkg: u) }.value
        let t = lines.sorted { abs($0.box[1] - $1.box[1]) > 10 ? $0.box[1] < $1.box[1] : $0.box[0] < $1.box[0] }.map(\.text).joined(separator: "\n")
        return t.isEmpty ? nil : t
    }
    func copySelAsText() {
        Task { @MainActor in
            guard let t = await readSel() else { UIState.shared.say("Couldn’t read that"); return }
            UIPasteboard.general.string = t
            UIState.shared.say("Copied: \(t.prefix(40))\(t.count > 40 ? "…" : "")")
        }
    }
    /// Swaps the selected handwriting for typed text in the same place (undo brings the ink back).
    func convertSelToText() {
        Task { @MainActor in
            guard let s = sel, let pid = nb.pages[safe: s.page]?.id, let t = await readSel() else { UIState.shared.say("Couldn’t read that"); return }
            // (reading takes a moment: the page may have moved or gone, and the ink with it)
            guard let i = nb.pages.firstIndex(where: { $0.id == pid }) else { return }
            let before = snap(i), u = unit(i)
            let ink = nb.pages[i].strokes.filter { s.strokes.contains($0.id) }
            guard !ink.isEmpty else { return }
            let hgt = ink.map { Geo.ptsBox($0.pts) }.map { $0[3] - $0[1] }.sorted()
            let size = max(12 / u, min(40 / u, (hgt.isEmpty ? 18 / u : hgt[hgt.count / 2]) * 0.75))
            var o = PageObject(kind: "text", x: s.box[0], y: s.box[1], w: max(60 / u, s.box[2] - s.box[0]), h: max(size * 1.3, s.box[3] - s.box[1]),
                               text: t, size: size, color: ink.first?.color ?? self.t.text.color)
            o.autoW = false
            nb.pages[i].strokes.removeAll { s.strokes.contains($0.id) }
            nb.pages[i].images.append(o)
            push(i, before, "Convert to text")
            dropSel()
            canvas?.refresh(i)
        }
    }

    func delSel() {
        guard let s = sel else { return }
        guard !(s.strokes.isEmpty && s.objects.isEmpty) else { clearSel(); return }
        let before = snap(s.page)
        nb.pages[s.page].strokes.removeAll { s.strokes.contains($0.id) }
        nb.pages[s.page].images.removeAll { s.objects.contains($0.id) }
        settleGraphs(s.page)
        push(s.page, before, "Deleted")
        dropSel()
        canvas?.refresh(s.page)
    }

    @discardableResult func copy(quiet: Bool = false) -> ClipData? {
        guard let s = sel else { return nil }
        let c = ClipData(ss: selStrokes, ims: selObjects, image: selImage(ink: true, page: s.page), src: pkg.appendingPathComponent("images", isDirectory: true), u: unit(s.page))
        Self.clips.insert(c, at: 0)
        if Self.clips.count > 12 { Self.clips.removeLast() }
        UIPasteboard.general.image = c.image
        if !quiet { UIState.shared.say("Copied") }
        rev += 1
        return c
    }
    /// Paste a picture or text copied in another app, at a spot on the page.
    func pasteSystem(page i: Int, x: Double, y: Double) {
        guard i < nb.pages.count else { return }
        if UIPasteboard.general.hasImages, let img = UIPasteboard.general.image { addImage(img.normalizedUp(), page: i, at: CGPoint(x: x, y: y)); return }
        if let s = UIPasteboard.general.string, !s.isEmpty {
            let before = snap(i)
            let size = t.text.size / unit(i)
            let u = unit(i), w = nb.isBoard ? min(500 / u, max(120 / u, Double(Ink.PW) - x - 40 / u)) : max(120, Double(Ink.PW) - 40 - x)
            var o = PageObject(kind: "text", x: x, y: y, w: w, h: size * 1.35, text: s, size: size, color: t.text.color)
            o.h = ObjectDraw.textHeight(o)      // (long lines wrap: counted by line breaks, only the top of the box could be tapped)
            nb.pages[i].images.append(o)
            push(i, before, "Paste"); changed(); canvas?.refresh(i)
        }
    }
    /// Typed text onto the page, in the middle of what's on screen.
    func dropText(_ s: String) {
        let i = curPage
        guard nb.pages.indices.contains(i), !viewOnly else { return }
        let before = snap(i), u = unit(i), c = canvas?.visibleCenter(page: i)
        var o = PageObject(kind: "text", x: nb.isBoard ? (c?.x ?? 400) - 250 / u : 60, y: max(20 / u, (c?.y ?? 200) - 120 / u), w: (nb.isBoard ? 500 : Double(Ink.PW) - 120) / u, h: 100 / u, text: s, size: t.text.size / u, color: t.text.color)
        o.autoW = false; o.h = ObjectDraw.textHeight(o)
        nb.pages[i].images.append(o)
        push(i, before, "Added text"); canvas?.refresh(i)
    }
    func selectAllOnPage(_ i: Int) {
        guard i < nb.pages.count else { return }
        let p = nb.pages[i]
        guard !(p.strokes.isEmpty && p.images.isEmpty) else { return }
        select(i, Set(p.strokes.map(\.id)), Set(p.images.map(\.id)))
    }
    func cut() { copy(quiet: true); delSel(); UIState.shared.say("Cut") }
    func dup() { guard let s = sel else { return }; paste(ClipData(ss: selStrokes, ims: selObjects, image: nil, u: unit(s.page)), atView: false) }
    func paste(_ c: ClipData? = nil, atView: Bool = true, at spot: (Int, Double, Double)? = nil, page pg: Int? = nil) {
        guard let data = c ?? Self.clips.first, !(data.ss.isEmpty && data.ims.isEmpty) else { return }
        // the page you're looking at (pasting after scrolling used to land back on the copied selection's page);
        // Duplicate keeps the copy beside the original
        let i = min(spot?.0 ?? pg ?? (atView ? cp : (sel?.page ?? cp)), nb.pages.count - 1)
        guard i >= 0 else { return }
        let before = snap(i)
        let b = Geo.bounds(data.ss, data.ims)
        var dx = 24 / unit(i), dy = dx
        if let s = spot { dx = s.1 - (b[0] + b[2]) / 2; dy = s.2 - (b[1] + b[3]) / 2 }
        else if atView, let cv = canvas {
            let ctr = cv.visibleCenter(page: i)
            dx = Geo.clamp(ctr.x, 40, Double(Ink.PW) - 40) - (b[0] + b[2]) / 2
            dy = Geo.clamp(ctr.y, 40, nb.pages[i].height - 40) - (b[1] + b[3]) / 2
        }
        // from a whiteboard to a page or back: the same size on screen (pasted as it was, a word from a page was screens wide)
        let r = data.u / unit(i), sc = abs(r - 1) < 1e-6 ? 1 : r, mx = (b[0] + b[2]) / 2, my = (b[1] + b[3]) / 2
        let f: (Double, Double) -> (Double, Double) = { x, y in
            if sc == 1 { return (x + dx, y + dy) }
            return (mx + (x - mx) * sc + dx, my + (y - my) * sc + dy)
        }
        let new = Copies.of(data.ss, data.ims)
        // pasted axes get a new identity, and pasted curves follow their pasted axes
        var gids: [String: String] = [:]
        for s in data.ss where s.kind == "axes" { if let g = s.geo?.gid { gids[g] = UID.make() } }
        // (a curve copied without its graph joins the graph it's pasted onto; away from any graph it's plain ink)
        let here = Set(nb.pages[i].strokes.filter { $0.kind == "axes" }.compactMap { $0.geo?.gid })
        let onto = axesAt(i, (b[0] + b[2]) / 2 + dx, (b[1] + b[3]) / 2 + dy)?.geo
        let ss = new.0.map { s -> Stroke in
            var n = Geo.xf(s, f, sc: sc, scaleWidth: sc != 1)
            if let g = n.geo?.gid, let ng = gids[g] { n.geo?.gid = ng }
            else if n.kind == "plot", let g = n.geo?.gid, !here.contains(g) || spot != nil, let o = onto, let og = o.gid, (o.polar == true) == (n.geo?.polar == true) { n.geo?.gid = og }
            return n
        }
        // pictures from another notebook or a snippet: bring their files into this notebook
        let mine = pkg.appendingPathComponent("images", isDirectory: true)
        if let src = data.src, src.standardizedFileURL != mine.standardizedFileURL {
            try? FileManager.default.createDirectory(at: mine, withIntermediateDirectories: true)
            let srcPkg = src.deletingLastPathComponent()
            for o in data.ims { if let b = o.blob { Vault.copy(src.appendingPathComponent(b), in: srcPkg, to: mine.appendingPathComponent(b), in: pkg) } }
        }
        let ims = new.1.map { Geo.xf($0, f, sc: sc) }
        nb.pages[i].strokes += ss; nb.pages[i].images += ims
        syncPlots(i); settleGraphs(i)
        push(i, before, "Pasted")
        tempLasso()
        select(i, Set(ss.map(\.id)), Set(ims.map(\.id)))
    }

    func selImage(ink: Bool, page i: Int) -> UIImage? {
        guard let s = sel else { return nil }
        return picture(page: i, strokes: s.strokes, objects: s.objects, box: s.box, background: ink)
    }
    /// A picture of some of a page's ink and objects (with the paper behind them, or on a clear background).
    func picture(page i: Int, strokes ids: Set<String>, objects oids: Set<String>, box b: [Double], background: Bool) -> UIImage? {
        guard i < nb.pages.count else { return nil }
        let pad = 12.0
        guard b.count == 4, b.allSatisfy({ $0.isFinite }), b[2] > b[0], b[3] > b[1] else { return nil }
        let r = CGRect(x: b[0] - pad, y: b[1] - pad, width: b[2] - b[0] + pad * 2, height: b[3] - b[1] + pad * 2)
        let k: CGFloat = min(3 * max(1, CGFloat(unit(i))), 2400 / max(r.width, r.height))
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = background
        let pg = nb.pages[i]
        return UIGraphicsImageRenderer(size: CGSize(width: r.width * k, height: r.height * k), format: fmt).image { rc in
            let ctx = rc.cgContext
            ctx.scaleBy(x: k, y: k); ctx.translateBy(x: -r.minX, y: -r.minY)
            if background { PageRenderer.drawBackground(page: pg, nb: nb, pdf: pdf, ctx: ctx, k: k) }
            ObjectDraw.draw(pg.images.filter { oids.contains($0.id) }, pkg: pkg, ctx: ctx)
            StrokeDraw.drawInk(pg.strokes.filter { ids.contains($0.id) }, ctx: ctx, k: k)
        }
    }

    // MARK: copied picture (a card with the picture: share, save, add to the page)
    struct CopiedPic: Identifiable { let id = UUID(); var paper: UIImage; var clear: UIImage?; var page: Int; var x: Double; var y: Double; var transparent = false
        var image: UIImage { transparent ? (clear ?? paper) : paper } }
    @Published var copied: CopiedPic?
    /// Puts a picture on the clipboard and shows it in a card for a few seconds.
    func showCopied(_ paper: UIImage, clear: UIImage?, page: Int, x: Double, y: Double) {
        UIPasteboard.general.image = paper
        copied = CopiedPic(paper: paper, clear: clear, page: page, x: x, y: y)
    }
    func copiedTransparent(_ on: Bool) {
        guard var c = copied else { return }
        c.transparent = on; copied = c
        UIPasteboard.general.image = c.image
    }
    func copiedToPage() {
        guard let c = copied else { return }
        copied = nil
        addImage(c.image, page: c.page, at: CGPoint(x: c.x, y: c.y))
    }

    // MARK: shape bar actions
    /// The open shape, with its curves and shading when it's a graph.
    var shapeClip: ClipData? {
        guard let sh = shp, let s = shpStroke, sh.page < nb.pages.count else { return nil }
        var ss = [s]
        if s.kind == "axes", let gid = s.geo?.gid { ss += nb.pages[sh.page].strokes.filter { $0.id != s.id && $0.geo?.gid == gid } }
        return ClipData(ss: ss, ims: [], image: nil, src: pkg.appendingPathComponent("images", isDirectory: true), u: unit(sh.page))
    }
    func shapeCopy() {
        guard let c = shapeClip, let sh = shp else { return }
        Self.clips.insert(c, at: 0); if Self.clips.count > 12 { Self.clips.removeLast() }
        let ids = Set(c.ss.map(\.id)), b = Geo.bounds(c.ss, [])
        UIPasteboard.general.image = picture(page: sh.page, strokes: ids, objects: [], box: b, background: true)
        rev += 1
        UIState.shared.say("Copied")
    }
    func shapeCut() { shapeCopy(); shapeAction("del") }
    func shapeDuplicate() {
        guard let c = shapeClip, let sh = shp else { return }
        closeShape()
        paste(c, atView: false, at: nil, page: sh.page)
    }
    func shapePaste() {
        guard let sh = shp, let s = shpStroke else { paste(); return }
        let b = Geo.bb(s)
        closeShape()
        paste(nil, atView: false, at: (sh.page, (b[0] + b[2]) / 2 + 24, (b[1] + b[3]) / 2 + 24))
    }
    /// Front (true) or back (false): the shape, with its graph's curves, moves to the top or bottom of the page.
    func shapeArrange(front: Bool) {
        guard let sh = shp, let c = shapeClip, sh.page < nb.pages.count else { return }
        let before = snap(sh.page), ids = Set(c.ss.map(\.id))
        let moved = nb.pages[sh.page].strokes.filter { ids.contains($0.id) }, rest = nb.pages[sh.page].strokes.filter { !ids.contains($0.id) }
        nb.pages[sh.page].strokes = front ? rest + moved : moved + rest
        push(sh.page, before, front ? "Brought to front" : "Sent to back")
        canvas?.refresh(sh.page)
    }
    func shapeRestyle(color: String? = nil, width: Double? = nil, dash: String? = nil) {
        guard var n = shpStroke else { return }
        if let c = color { n.color = c }
        if let w = width, let sh = shp { n.w = max(0.3 / unit(sh.page), w) }
        if let d = dash { n.dash = d == "solid" ? nil : d }
        applyShape(n, commit: true, label: "Shape restyled")
    }
    func shapeFill(_ c: String?) {
        guard var n = shpStroke else { return }
        n.fl = c
        applyShape(n, commit: true, label: c == nil ? "Fill removed" : "Filled")
    }
    func shapeCopyImage() {
        guard let c = shapeClip, let sh = shp else { return }
        let ids = Set(c.ss.map(\.id)), b = Geo.bounds(c.ss, [])
        guard let im = picture(page: sh.page, strokes: ids, objects: [], box: b, background: true) else { return }
        showCopied(im, clear: picture(page: sh.page, strokes: ids, objects: [], box: b, background: false), page: sh.page, x: min(Double(Ink.PW) - 40, b[2] + (b[2] - b[0]) / 2 + 16), y: (b[1] + b[3]) / 2)
    }

    // MARK: comments
    @discardableResult
    func cmNew(_ i: Int, _ box: [Double], _ color: String, sid: String?) -> Comment {
        let c = Comment(page: i, y: box[1], box: box.map { $0.rounded() }, sid: sid, color: color)
        nb.comments.append(c)
        changed()
        canvas?.refreshPins()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05) { self.cmOpen = c.id }
        return c
    }
    func cmUpdate(_ c: Comment) {
        if let k = nb.comments.firstIndex(where: { $0.id == c.id }) { nb.comments[k] = c; changed(); canvas?.refreshPins() }
    }
    func cmDelete(_ id: String) {
        guard let c = nb.comments.first(where: { $0.id == id }) else { return }
        nb.comments.removeAll { $0.id == id }
        if let sid = c.sid, c.page < nb.pages.count, nb.pages[c.page].strokes.contains(where: { $0.id == sid }) {
            let before = snap(c.page)
            cmGone[sid] = c      // Undo brings the highlight back, and this with it
            nb.pages[c.page].strokes.removeAll { $0.id == sid }
            push(c.page, before, "Deleted comment")
            canvas?.refresh(c.page)
        } else { changed() }
        cmOpens.removeAll { $0 == id }
        canvas?.refreshPins()
    }
    func cmClose(_ id: String) {
        if let c = nb.comments.first(where: { $0.id == id }), c.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, c.ink.isEmpty, !(nb.pages[safe: c.page]?.strokes.contains { $0.id == c.sid } ?? false) { nb.comments.removeAll { $0.id == id }; canvas?.refreshPins() }
        cmOpens.removeAll { $0 == id }
        changed()
    }

    // MARK: shapes
    func shapeCtx(_ i: Int, _ P: [Double], free: Bool) -> Shapes.Ctx {
        let b = Geo.ptsBox(P)
        let ax = axesAt(i, (b[0] + b[2]) / 2, (b[1] + b[3]) / 2)
        let pg = pgrid(i, x: (b[0] + b[2]) / 2)
        let on = t.gridsnap && !free
        // drawn curves inside a graph become equations unless that's switched off
        return Shapes.Ctx(gr: on ? (ax.flatMap { $0.geo.map(Shapes.axisGrid) } ?? pg) : nil, paperGrid: on ? pg : nil, axes: t.graph.fit == false ? nil : ax, free: free, graphs: t.graphs, unit: unit(i))
    }
    func axesAt(_ i: Int, _ x: Double, _ y: Double) -> Stroke? {
        let m = 14 / unit(i)
        return nb.pages[i].strokes.last { s in
            guard s.kind == "axes", var g = s.geo else { return false }
            Shapes.normAxes(&g)
            let b = Shapes.box("axes", g)
            return x >= b[0] - m && x <= b[2] + m && y >= b[1] - m && y <= b[3] + m
        }
    }
    func gridFor(_ i: Int, _ s: Stroke) -> Shapes.Grid? {
        guard t.gridsnap, s.geo?.free != true, let k = s.kind, let g = s.geo else { return nil }
        if k == "pts" { return axesByID(i, g.gid)?.geo.map(Shapes.axisGrid) }
        let b = Shapes.box(k, g)
        if k != "axes", let ax = axesAt(i, (b[0] + b[2]) / 2, (b[1] + b[3]) / 2), let ag = ax.geo { return Shapes.axisGrid(ag) }
        return pgrid(i, x: (b[0] + b[2]) / 2)
    }
    func axesByID(_ i: Int, _ gid: String?) -> Stroke? { guard let gid else { return nil }; return nb.pages[i].strokes.first { $0.kind == "axes" && $0.geo?.gid == gid } }
    /// Builds a plotted-curve stroke on its axes.
    func plotStroke(_ base: Stroke, _ g: ShapeGeo, _ i: Int) -> Stroke {
        var s = base; s.kind = "plot"; s.geo = withDefs(g); s.shape = true; s.closed = false
        if let A = axesByID(i, g.gid)?.geo { s = Plots.place(s, on: A) }
        if s.raw == nil { s.raw = base.pts }
        if s.orig == nil { s.orig = "plot" }
        return s
    }
    /// Re-plots every curve on a page from its axes (after moves, pastes, axis edits).
    func syncPlots(_ i: Int) {
        guard i < nb.pages.count, Plots.hasGraph(nb.pages[i].strokes) else { return }
        let ss = Plots.sized(nb.pages[i].strokes, unit: unit(i))
        let axes = Dictionary(ss.filter { $0.kind == "axes" }.compactMap { s in s.geo?.gid.map { ($0, s.geo!) } }, uniquingKeysWith: { a, _ in a })
        let out = ss.map { s -> Stroke in
            guard s.kind == "plot", let A = axes[s.geo?.gid ?? ""] else { return s }
            return Plots.place(s, on: A)
        }
        nb.pages[i].strokes = Plots.refit(Plots.refillAll(out), gid: nil)
    }
    /// After something was erased, deleted or pasted: no curves, points or shading left without their graph.
    func settleGraphs(_ i: Int) {
        guard i < nb.pages.count, Plots.hasGraph(nb.pages[i].strokes) else { return }
        let out = Plots.settle(nb.pages[i].strokes)
        nb.pages[i].strokes = out
    }
    /// Turns cartesian axes into polar axes (same as the Polar chip).
    func makePolar(_ s: Stroke) -> Stroke {
        guard var g = s.geo, s.kind == "axes" else { return s }
        Shapes.normAxes(&g)
        let r = max(abs(g.xmin!), abs(g.xmax!), abs(g.ymin!), abs(g.ymax!), 1)
        let b = Shapes.polarBox(g, r)   // keeps the origin where it was
        g.polar = true; g.arrows = false; g.xmin = -r; g.xmax = r; g.ymin = -r; g.ymax = r
        g.xstep = g.xstep ?? 1; g.ystep = g.xstep; g.tstep = g.tstep ?? 30; g.ox = b.ox; g.xe = b.xe; g.oy = b.oy; g.ye = b.ye
        g.pix = nil; t.graph.apply(&g, polar: true)
        return Shapes.withGeo(s, g)
    }
    func shapeFrom(_ base: Stroke, _ k: String, _ g0: ShapeGeo, page i: Int) -> Stroke {
        // new shapes start with the grid / ratio choice last made for that kind of shape
        var g = g0
        if let f = t.lockFree[k] { g.free = f }
        // with the ratio locked, a new shape comes out as a circle or square right away (it used to only light the
        // lock and stay oval until you tapped it off and on again)
        if let r = t.lockRatio[k], k == "rect" || k == "ellipse" { g.ratio = r; if r { Shapes.square(k, &g) } }
        if k == "axes" {
            t.graph.apply(&g, polar: g.polar == true)      // graphs start the way you last set one up
            Shapes.suitSteps(&g)                           // (with steps that suit this one)
            if g.auto == true { g.u = unit(i) > 1 ? unit(i) : nil; g = Shapes.autoSteps(g) }
            g.u = unit(i) > 1 ? unit(i) : nil
        }
        if k == "plot" { t.graph.applyCurve(&g) }                         // curves: equation shown, points marked, as set
        return k == "plot" ? plotStroke(base, g, i) : Shapes.make(base, k, g)
    }
    var shpStroke: Stroke? { guard let s = shp, s.page < nb.pages.count else { return nil }; return nb.pages[s.page].strokes.first { $0.id == s.id } }

    func closeShape() { finishShape(); shp = nil; eqOpen = false; canvas?.refreshShape() }
    /// A change that's still open (an equation being typed) gets its Undo step, so it's saved and can be taken back,
    /// and the next change doesn't get mixed up with it. Points opened and closed again with none added leave nothing.
    func finishShape() {
        guard let b = shapeBefore else { return }
        shapeBefore = nil
        guard b.0 < nb.pages.count else { return }
        if let p = shpStroke, p.kind == "pts", p.geo?.data?.isEmpty != false, !b.1.contains(where: { $0.id == p.id }) {
            nb.pages[b.0].strokes.removeAll { $0.id == p.id }
        }
        canvas?.endLiveShape(b.0)
        if nb.pages[b.0].strokes != b.1 || nb.pages[b.0].images != b.2 {
            if let g = shpStroke?.geo, shpStroke?.kind == "plot" { adoptDefs(from: g) }
            push(b.0, b, shapeLabel)
        }
    }
    /// Opens another shape on the same page (a curve from its graph's panel, or the graph from a curve's).
    func openShape(_ id: String) {
        guard let sh = shp else { return }
        finishShape()
        shp = ShapeSel(page: sh.page, id: id); eqOpen = true
        canvas?.refreshShape()
    }
    /// A typed equation added to a graph (one Undo step), opened with the keypad up.
    func addCurve(_ s: Stroke, page i: Int) {
        guard i < nb.pages.count else { return }
        finishShape()
        let before = snap(i)
        nb.pages[i].strokes.append(s)
        push(i, before, "Equation added")
        canvas?.refresh(i)
        eqTyping = true
        shp = ShapeSel(page: i, id: s.id); eqOpen = true
        canvas?.refreshShape()
    }
    /// A finger tap on a graph: one of its curves (tapped on or near the line), else the graph itself.
    func graphTap(_ i: Int, _ x: Double, _ y: Double) -> Stroke? {
        guard i < nb.pages.count else { return nil }
        let tol = 12 / max(1, unit(i))
        // (a curve with nothing inside the graph is a single point in its corner: not something to tap)
        for k in ["pts", "plot"] { if let c = nb.pages[i].strokes.last(where: { $0.kind == k && $0.count > 1 && Geo.hits($0, x, y, tol + $0.w / 2) }) { return c } }
        return axesAt(i, x, y)
    }
    /// Opens a graph's or curve's menu.
    func openGraph(_ i: Int, _ s: Stroke) {
        finishShape()
        clearSel()
        shp = ShapeSel(page: i, id: s.id); eqOpen = true
        canvas?.refreshShape()
        showGraph()
    }
    /// Selects what's under a point (finger hold): a shape, graph, picture or text box — and, with `anyInk`,
    /// any stroke. Returns false when there's nothing it may select there.
    func selectAt(_ i: Int, _ x: Double, _ y: Double, anyInk: Bool = false) -> Bool {
        guard i < nb.pages.count else { return false }
        // (locked things are passed over: a locked shape used to open with its handles, ready to be moved)
        if let o = nb.pages[i].images.last(where: { $0.lk != true && x >= $0.x && x <= $0.x + $0.w && y >= $0.y && y <= $0.y + $0.h }) {
            closeShape(); select(i, [], [o.id]); return true
        }
        let tol = 16 / unit(i)
        let hit = nb.pages[i].strokes.last(where: { $0.lk != true && (anyInk || $0.kind != nil) && Geo.hits($0, x, y, tol + $0.w / 2) })
            ?? nb.pages[i].strokes.last(where: { $0.lk != true && Plots.shades($0, x, y) }) ?? axesAt(i, x, y)
        guard let st = hit, st.lk != true else { return false }
        // shapes, graphs and curves reopen their own menu
        if st.kind != nil {
            clearSel(); finishShape()
            shp = ShapeSel(page: i, id: st.id)
            eqOpen = st.kind == "axes" || st.kind == "plot" || st.kind == "pts"
            canvas?.refreshShape()
            if eqOpen { showGraph() }
            return true
        }
        closeShape()
        select(i, [st.id], [])
        return true
    }

    /// Handle positions for any shape, including curve ends (which need their axes).
    func handles(_ s: Stroke, page i: Int) -> [(String, Double, Double, Double, Double)] {
        guard let k = s.kind, let g = s.geo else { return [] }
        if k == "pts" {
            guard let A0 = axesByID(i, g.gid)?.geo else { return [] }
            var A = A0; Shapes.normAxes(&A)
            let m = Shapes.AxMap(g: A), d = g.data ?? []
            return stride(from: 0, to: d.count - 1, by: 2).compactMap { j -> (String, Double, Double, Double, Double)? in
                guard d[j] >= A.xmin!, d[j] <= A.xmax!, d[j + 1] >= A.ymin!, d[j + 1] <= A.ymax! else { return nil }
                return ("d\(j / 2)", m.X(d[j]), m.Y(d[j + 1]), 0, 0)
            }
        }
        if k == "plot" && g.polar == true {
            guard let A0 = axesByID(i, g.gid)?.geo else { return [] }
            var A = A0; Shapes.normAxes(&A)
            let m = Shapes.AxMap(g: A), f = Plots.fn(g), cx = m.X(0), cy = m.Y(0)
            func pt(_ t: Double) -> (Double, Double) { var r = f(t); if !r.isFinite { r = 0 }; return (m.X(r * cos(t)), m.Y(r * sin(t))) }
            func U(_ x: Double, _ y: Double) -> (Double, Double) { let L = max(hypot(x, y), 1e-9); return (x / L, y / L) }
            let a = pt(g.t0 ?? 0), b = pt(g.t1 ?? 2 * .pi), ua = U(a.0 - cx, a.1 - cy), ub = U(b.0 - cx, b.1 - cy)
            return [("p0", a.0, a.1, ua.0, ua.1), ("p1", b.0, b.1, ub.0, ub.1)]
        }
        if k == "plot" {
            guard let A0 = axesByID(i, g.gid)?.geo else { return [] }
            var A = A0; Shapes.normAxes(&A)
            guard g.fit == nil else { return [] }          // a fit's ends are its points'
            let m = Shapes.AxMap(g: A), f = Plots.fn(g)
            func cy(_ v: Double) -> Double { m.Y(Geo.clamp(v.isFinite ? v : A.ymin!, A.ymin!, A.ymax!)) }
            let d: Double = m.sx >= 0 ? 1 : -1
            // (on the graph, even when the curve goes on past its ranges)
            let x0 = Geo.clamp(g.x0 ?? A.xmin!, A.xmin!, A.xmax!), x1 = Geo.clamp(g.x1 ?? A.xmax!, A.xmin!, A.xmax!)
            return [("p0", m.X(x0), cy(f(x0)), -d, 0), ("p1", m.X(x1), cy(f(x1)), d, 0)]
        }
        return Shapes.handles(k, g)
    }
    /// Snapping while dragging a shape or a handle: it pulls onto a grid line when close, and once you pull it back
    /// off a line it lets go for the rest of the drag (place it anywhere), until you rest for a moment near a line.
    /// Settings → Snap strength, Pull away to place freely.
    private var snapLoose = false, snapHeld = false, snapStill: (x: Double, y: Double, t: Double) = (0, 0, 0)
    func snapDragBegin() { snapLoose = false; snapHeld = false; snapStill = (0, 0, 0) }
    func snapDrag(_ x: Double, _ y: Double, _ gr: Shapes.Grid) -> (Double, Double) {
        let now = CACurrentMediaTime()
        if hypot(x - snapStill.x, y - snapStill.y) > gr.gx * 0.12 { snapStill = (x, y, now) }
        else if now - snapStill.t > t.snapRest { snapLoose = false }       // rested: snapping comes back
        guard t.snapRelease else { return Shapes.snapG(x, y, gr) }
        if snapLoose { return (x, y) }
        let p = Shapes.snapG(x, y, gr)
        let on = p.0 != x || p.1 != y
        if on { snapHeld = true } else if snapHeld { snapLoose = true; snapHeld = false }
        return snapLoose ? (x, y) : p
    }
    func moved(_ s: Stroke, _ key: String, _ x: Double, _ y: Double, page i: Int) -> Stroke {
        Shapes.snapper = { [weak self] x, y, gr in self?.snapDrag(x, y, gr) ?? Shapes.snapG(x, y, gr) }
        defer { Shapes.snapper = nil }
        // the middle handle (or a finger on the shape) moves the whole shape; the handle follows the finger
        if key == "m", let c = handles(s, page: i).first(where: { $0.0 == "m" }) {
            var dx = x - c.1, dy = y - c.2
            if s.geo?.free != true, let gr = gridFor(i, s) { let p = snapDrag(x, y, gr); dx = p.0 - c.1; dy = p.1 - c.2 }
            var n = Geo.xf(s, { ($0 + dx, $1 + dy) }, sc: 1, scaleWidth: false)
            if n.kind == "plot", let g = n.geo { n = plotStroke(n, g, i) }
            return n
        }
        // dragging a point: it moves in graph units (snapping to half ticks when close), the fit follows
        if s.kind == "pts", key.hasPrefix("d"), let j = Int(key.dropFirst()), var g = s.geo, let A0 = axesByID(i, g.gid)?.geo, var d = g.data, j * 2 + 1 < d.count {
            var A = A0; Shapes.normAxes(&A)
            let m = Shapes.AxMap(g: A)
            guard m.sx != 0, m.sy != 0 else { return s }
            d[j * 2] = Geo.clamp(Plots.nearTick(A.xmin! + (x - A.ox!) / m.sx, Shapes.xStep(A)), A.xmin!, A.xmax!)
            d[j * 2 + 1] = Geo.clamp(Plots.nearTick(A.ymin! + (y - A.oy!) / m.sy, A.ystep ?? 1), A.ymin!, A.ymax!)
            g.data = d
            var n = s; n.geo = g
            return Plots.placePoints(n, on: A, fit: nil)
        }
        if s.kind == "plot", var g = s.geo, g.polar == true, let A0 = axesByID(i, g.gid)?.geo {
            var A = A0; Shapes.normAxes(&A)
            let m = Shapes.AxMap(g: A)
            guard m.sx != 0, m.sy != 0 else { return s }
            var t = atan2(A.ymin! + (y - A.oy!) / m.sy, A.xmin! + (x - A.ox!) / m.sx)
            let old = key == "p0" ? g.t0 ?? 0 : g.t1 ?? 2 * .pi
            guard old.isFinite else { return s }
            while t - old > .pi { t -= 2 * .pi }
            while t - old < -.pi { t += 2 * .pi }
            if key == "p0" { g.t0 = t } else { g.t1 = t }
            return plotStroke(s, g, i)
        }
        if s.kind == "plot", var g = s.geo, let A0 = axesByID(i, g.gid)?.geo {
            var A = A0; Shapes.normAxes(&A)
            let m = Shapes.AxMap(g: A), st = Shapes.xStep(A)
            guard m.sx != 0 else { return s }
            var X = A.xmin! + (x - A.ox!) / m.sx
            if g.free != true && t.gridsnap && st > 0 && abs(X - (X / st).rounded() * st) < st * 0.35 { X = (X / st).rounded() * st }
            X = Geo.clamp(X, A.xmin!, A.xmax!)
            // the ends don't pass each other or meet (a curve of no length can't be picked up again)
            let least = (A.xmax! - A.xmin!) * 0.01
            if key == "p0" { g.x0 = min(X, (g.x1 ?? A.xmax!) - least) } else { g.x1 = max(X, (g.x0 ?? A.xmin!) + least) }
            return plotStroke(s, g, i)
        }
        return Shapes.withGeo(s, Shapes.moveHandle(s, key, x, y, gr: gridFor(i, s)))
    }

    /// Replaces a shape (live while dragging a handle; `commit` records undo).
    var shapeBefore: (Int, [Stroke], [PageObject])?
    private var shapeLabel = "Shape edited"
    func applyShape(_ nw: Stroke, commit: Bool, label: String = "Shape edited") {
        guard let sh = shp, sh.page < nb.pages.count, nw.pts.count >= 3, nw.pts.allSatisfy({ $0.isFinite }) else { return }
        if commit || eqOpen { objectWillChange.send() }   // panels show live values; plain drags don't need SwiftUI at all
        let i = sh.page
        if let b = shapeBefore, b.0 != i { finishShape() }
        if shapeBefore == nil { shapeBefore = snap(i) }
        shapeLabel = label
        var touched: [Stroke] = []
        let wasFit = nb.pages[i].strokes.first { $0.id == nw.id }?.geo?.fit != nil       // (its points' residual lines go when it stops being one)
        nb.pages[i].strokes = nb.pages[i].strokes.map { s in
            if s.id == nw.id { touched.append(nw); return nw }
            // curves follow their axes when the axes change
            if nw.kind == "axes", s.kind == "plot", s.geo?.gid == nw.geo?.gid, s.geo != nil, let A = nw.geo { let p = Plots.place(s, on: A); touched.append(p); return p }
            return s
        }
        // points and fits follow their graph (and a fit follows its points)
        if let gid = nw.geo?.gid, nw.kind == "axes" || nw.kind == "pts" || nw.geo?.fit != nil || wasFit, nb.pages[i].strokes.contains(where: { $0.kind == "pts" && $0.geo?.gid == gid }) {
            nb.pages[i].strokes = Plots.refit(nb.pages[i].strokes, gid: gid, solve: nw.kind != "axes")
            touched = nb.pages[i].strokes.filter { $0.geo?.gid == gid && $0.kind != "axes" || $0.id == nw.id }
        }
        // shaded areas follow their graph and its curves
        if let gid = nw.geo?.gid, nw.kind == "axes" || nw.kind == "plot", nb.pages[i].strokes.contains(where: { $0.kind == "fill" && $0.geo?.gid == gid }) {
            nb.pages[i].strokes = Plots.refill(nb.pages[i].strokes, gid: gid)
            touched += nb.pages[i].strokes.filter { $0.kind == "fill" && $0.geo?.gid == gid }
        }
        if commit { canvas?.endLiveShape(i) } else { canvas?.showLiveShape(i, touched) }
        if commit, let b = shapeBefore {
            if nw.kind == "plot", let g = nw.geo { adoptDefs(from: g) }        // a new name in the equation: a slider for it
            push(i, b, label); shapeBefore = nil
        }
        canvas?.refreshShape()
    }
    func shapeAction(_ a: String) {
        guard let s = shpStroke, let sh = shp else { return }
        switch a {
        case "x": closeShape()
        case "del":
            finishShape()
            let before = snap(sh.page)
            // a graph goes with everything on it, points go with the fit drawn through them
            let gid = s.kind == "axes" ? s.geo?.gid : nil
            nb.pages[sh.page].strokes.removeAll { $0.id == s.id || (gid != nil && Plots.isPart($0) && $0.geo?.gid == gid) || (s.kind == "pts" && $0.geo?.fit != nil && $0.geo?.src == s.id) }
            settleGraphs(sh.page)
            push(sh.page, before, "Deleted shape"); closeShape(); canvas?.refresh(sh.page)
        case "lockg":
            var g = s.geo ?? ShapeGeo(); g.free = !(g.free == true)
            if let k = s.kind { Settings.shared.t.lockFree[k] = g.free }
            var n = s; n.geo = g
            applyShape(n, commit: true, label: g.free == true ? "Unlocked from grid" : "Locked to grid")
        case "lockr":
            guard var g = s.geo, let k = s.kind else { return }
            g.ratio = !(g.ratio == true)
            Settings.shared.t.lockRatio[k] = g.ratio
            if g.ratio == true { Shapes.square(k, &g) }
            applyShape(Shapes.withGeo(s, g), commit: true, label: g.ratio == true ? "Locked ratio" : "Unlocked ratio")
        case "orig":
            guard let o = s.orig, let raw = s.raw else { return }
            var base = s; base.pts = raw; base.kind = nil
            let ctx = shapeCtx(sh.page, raw, free: false)
            if let r = Shapes.recognize(raw, force: true, ctx: ctx, xshapes: true), r.0 == o { applyShape(shapeFrom(base, r.0, r.1, page: sh.page), commit: true, label: "Back to \(o)") }
        default:
            var out = Shapes.convert(s, to: a)
            // switching to an ellipse or rectangle follows the lock saved for that kind, like drawing a new one
            if (a == "ellipse" || a == "rect"), t.lockRatio[a] == true, var g = out.geo { g.ratio = true; Shapes.square(a, &g); out = Shapes.withGeo(out, g) }
            applyShape(out, commit: true, label: a == "free" ? "Back to freehand" : "Converted to \(a == "rect" ? "rectangle" : a)")
        }
    }

    // MARK: index (bookmarks + smart highlighter rules)
    func smartRule(_ color: String) -> SmartRule? {
        let rules = nb.smart ?? t.smart
        guard nb.smart != nil || t.smartOn else { return nil }
        return rules.first { $0.color.lowercased() == color.lowercased() }
    }
    /// The categories here: this notebook's own, or the ones from Settings.
    var rules: [SmartRule] { nb.smart ?? t.smart }
    /// Changes them where they're kept. Entries already made follow a new name or symbol.
    func setRules(_ f: (inout [SmartRule]) -> Void) {
        var l = rules
        SmartRule.settle(&l); f(&l)
        if nb.smart != nil { nb.smart = l; changed() } else { self.set.t.smart = l }
        categoriesChanged()
        objectWillChange.send()
    }
    /// A category was renamed or got another symbol (here or in Settings).
    func categoriesChanged() {
        let l = rules, mine = ownMarks
        if nb.renameCategories(l, only: mine) { changed() }
    }
    /// In a shared notebook, only your own highlights' entries take your names.
    private var ownMarks: Set<String>? {
        guard nb.share != nil else { return nil }
        return Set(nb.pages.flatMap { p in p.strokes.filter { $0.tool == "hl" && $0.by == Me.id }.map(\.id) })
    }
    /// Opening: entries from before they followed their highlights find them, and pages copied in get theirs. Nothing is
    /// saved for this alone.
    func tidyIndex() {
        let l = rules, known = l + t.smart, u = pkg, on = Set(nb.pages.indices)
        var none: [String: IndexEntry] = [:]
        nb.adoptHighlights(l)
        nb.followHighlights(on, rules: l, known: known, gone: &none) { p, s in PDFText.words(pkg: u, pdfPage: p).flatMap { IndexText.under(s, $0) } }
        let mine = ownMarks
        nb.renameCategories(l, only: mine)
    }
    /// Comments whose highlight was erased or undone, by the highlight's id: they come back with it.
    private var cmGone: [String: Comment] = [:]
    private var markGone: [String: IndexEntry] = [:]      // the same for index entries
    /// After a change to these pages (nil: to the page list): index entries and comments follow their highlights.
    func followMarks(_ pages: [Int]? = nil) {
        let on = Set(pages ?? Array(nb.pages.indices)), u = pkg
        let inUse = nb.smart ?? (t.smartOn ? t.smart : []), known = rules + t.smart
        var any = nb.followHighlights(on, rules: inUse, known: known, gone: &markGone) { p, s in PDFText.words(pkg: u, pdfPage: p).flatMap { IndexText.under(s, $0) } }
        if followComments(on) { any = true; canvas?.refreshPins() }
        if any { metaPending = true }      // the journal holds pages only
    }
    private func followComments(_ on: Set<Int>) -> Bool {
        let want = Set(nb.comments.compactMap(\.sid)).union(cmGone.keys)
        guard !want.isEmpty else { return false }
        var at: [String: (page: Int, box: [Double], color: String)] = [:]
        for i in on where nb.pages.indices.contains(i) {
            for s in nb.pages[i].strokes where s.tool == "hl" && want.contains(s.id) { at[s.id] = (i, Geo.bb(s).map { $0.rounded() }, s.color) }
        }
        var out: [Comment] = [], any = false, closing: [String] = []
        for c0 in nb.comments {
            guard let sid = c0.sid else { out.append(c0); continue }
            if let p = at[sid] {
                var c = c0
                c.page = p.page; c.color = p.color
                if c.box != p.box { c.box = p.box; c.y = p.box[1] }
                if c != c0 { any = true }
                out.append(c); continue
            }
            // the highlight is gone: an empty comment goes with it, one you wrote in stays where it was
            let empty = c0.ink.isEmpty && c0.text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
            guard on.contains(c0.page), empty else { out.append(c0); continue }
            if cmOpens.contains(c0.id) { closing.append(c0.id); out.append(c0); continue }
            cmGone[sid] = c0; any = true
        }
        for (sid, c0) in cmGone {
            guard let p = at[sid] else { continue }
            cmGone[sid] = nil
            guard !out.contains(where: { $0.sid == sid }) else { continue }
            var c = c0; c.page = p.page; c.box = p.box; c.y = p.box[1]; c.color = p.color
            out.append(c); any = true
        }
        if any { nb.comments = out }
        // its card is open: close it first (it saves what was typed), then look again
        if !closing.isEmpty {
            cmOpens.removeAll { closing.contains($0) }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { [weak self] in
                guard let self, !self.gone else { return }
                self.followMarks(); self.changed()
            }
        }
        return any
    }
    /// Takes an entry out of the index; its highlight stays on the page. Undo puts it back.
    func removeIndex(_ id: String) {
        guard let e = nb.index.first(where: { $0.id == id }) else { return }
        if let sid = e.sid, e.page < nb.pages.count, let k = nb.pages[e.page].strokes.firstIndex(where: { $0.id == sid }) {
            let before = snap(e.page)
            nb.pages[e.page].strokes[k].ix = nil
            push([before], "Removed from index", cost: 0)
        } else { nb.index.removeAll { $0.id == id }; changed() }
    }
    /// To something in the index: its highlight flashes, like a search result.
    func goTo(page i: Int, y: Double, box: [Double]? = nil) {
        guard nb.pages.indices.contains(i) else { return }
        if nb.isBoard {
            showBoard(i)
            let b = box ?? [], x = b.count == 4 ? (b[0] + b[2]) / 2 : Double(Ink.PW) / 2, cy = b.count == 4 ? (b[1] + b[3]) / 2 : y
            DispatchQueue.main.async { self.canvas?.centre(page: i, x: x, y: cy) }
            return
        }
        guard let b = box, b.count == 4 else { hop(to: i, y: y); return }
        if i != curPage { cameFrom = curPage }
        canvas?.show(page: i, box: b)
    }
    func addBookmark(page i: Int, y: Double, label: String? = nil) {
        nb.index.append(IndexEntry(page: i, y: y, label: label ?? IndexEntry.next("Bookmark", in: nb.index, kind: "bookmark"), kind: "bookmark"))
        changed()
        UIState.shared.say("Bookmarked")
    }
    func addSelToIndex() {
        guard let s = sel else { return }
        nb.index.append(IndexEntry(page: s.page, y: s.box[1], box: s.box, label: IndexEntry.next("Item", in: nb.index, kind: "manual"), kind: "manual"))
        changed(); UIState.shared.say("Added to index")
    }

    // MARK: pages
    /// A new page after page `i` (-1: at the start; nil: at the end), like the pages around it (`Notebook.newPage(at:)`),
    /// or like page `like`.
    func addPage(after i: Int? = nil, like: Int? = nil) {
        Counters.add("pagesAdded")
        if nb.isBoard { addBoard(after: i); return }
        canvas?.endTextEditing()        // onto its own page, before the numbers change
        let before = nb.pages, at = min(max(0, (i ?? before.count - 1) + 1), before.count), p = nb.newPage(at: at, like: like)
        nb.pages.insert(p, at: at)
        pushStructural(before, "Added page")
        canvas?.refreshPins()
        lastAdd = Date()
        canvas?.rebuild()
        // a new booklet opens on its left page, not on the side you were zoomed in on
        DispatchQueue.main.async { self.canvas?.jump(page: at, y: nil, left: p.booklet) }
        UIState.shared.say("Page \(at + 1) added")
    }
    /// A booklet page as two normal pages (left, right). Everything keeps its place and size on its half: positions
    /// and sizes double, ink crossing the fold is cut onto both sides. Pure, for tests and closed notebooks.
    nonisolated static func splitBooklet(_ p: Page) -> (Page, Page)? {
        guard p.booklet, p.pdf == nil, !p.isCover else { return nil }
        let half = Page.fold, H = p.height * 2, all = offFold(p)
        var L = Page(), R = Page()
        L.h = H; R.h = H; L.paper = p.paper; R.paper = p.paper
        let toL: (Double, Double) -> (Double, Double) = { ($0 * 2, $1 * 2) }
        let toR: (Double, Double) -> (Double, Double) = { (($0 - half) * 2, $1 * 2) }
        // a graph goes to its side whole, its curves and points with it (its numbers and equations may reach over the fold)
        var side: [String: Bool] = [:]
        for s in all.strokes where s.kind == "axes" { if let g = s.geo, let id = g.gid { var n = g; Shapes.normAxes(&n); let b = Shapes.box("axes", n); side[id] = (b[0] + b[2]) / 2 < half } }
        for s in all.strokes {
            let b = Geo.bb(s), whole = ["axes", "plot", "pts"].contains(s.kind ?? "") || s.geo?.gid.flatMap { side[$0] } != nil
            let left = whole ? s.geo?.gid.flatMap { side[$0] } ?? ((b[0] + b[2]) / 2 < half) : b[2] <= half
            if left { L.strokes.append(Geo.xf(s, toL, sc: 2, scaleWidth: true)) }
            else if whole || b[0] >= half { R.strokes.append(Geo.xf(s, toR, sc: 2, scaleWidth: true)) }
            else {
                let c = Geo.splitBy(s) { x, _ in x < half }
                L.strokes += c.ins.map { Geo.xf($0, toL, sc: 2, scaleWidth: true) }
                R.strokes += c.outs.map { Geo.xf($0, toR, sc: 2, scaleWidth: true) }
            }
        }
        for o in all.images {
            if o.x + o.w / 2 < half { L.images.append(Geo.xf(o, toL, sc: 2)) } else { R.images.append(Geo.xf(o, toR, sc: 2)) }
        }
        L.strokes = Plots.settle(Plots.sized(L.strokes, unit: 1)); R.strokes = Plots.settle(Plots.sized(R.strokes, unit: 1))
        return (L, R)
    }
    /// Graphs (with their curves and points), pictures and text boxes across the fold, slid onto the side they're mostly on:
    /// cutting a graph in two left loose lines, and half a picture was off the page.
    nonisolated static func offFold(_ p: Page) -> Page {
        let half = Page.fold
        var q = p
        /// How far to slide something from x0 to x1 (as far as it fits).
        func slide(_ x0: Double, _ x1: Double) -> Double {
            guard x0 < half, x1 > half else { return 0 }
            return (x0 + x1) / 2 < half ? -min(x1 - half, max(0, x0)) : min(half - x0, max(0, half * 2 - x1))
        }
        for k in q.images.indices { q.images[k].x += slide(q.images[k].x, q.images[k].x + q.images[k].w) }
        for a in p.strokes where a.kind == "axes" {
            let b = Geo.bb(a), dx = slide(b[0], b[2])
            guard dx != 0 else { continue }
            for k in q.strokes.indices where q.strokes[k].id == a.id || (a.geo?.gid != nil && q.strokes[k].geo?.gid == a.geo?.gid) {
                q.strokes[k] = Geo.xf(q.strokes[k], { ($0 + dx, $1) }, sc: 1, scaleWidth: false)
            }
        }
        return q
    }
    /// Two normal pages as one booklet page (the inverse of splitting).
    nonisolated static func joinBooklet(_ a: Page, _ b: Page) -> Page? {
        guard !a.booklet, !b.booklet, a.pdf == nil, b.pdf == nil, !a.isCover, !b.isCover else { return nil }
        let half = Page.fold
        var p = Page.booklet(max(a.height, b.height)); p.paper = a.paper
        let fromL: (Double, Double) -> (Double, Double) = { ($0 / 2, $1 / 2) }
        let fromR: (Double, Double) -> (Double, Double) = { ($0 / 2 + half, $1 / 2) }
        p.strokes = a.strokes.map { Geo.xf($0, fromL, sc: 0.5, scaleWidth: true) } + Plots.apart(b.strokes, from: a.strokes).map { Geo.xf($0, fromR, sc: 0.5, scaleWidth: true) }
        p.strokes = Plots.sized(p.strokes, unit: 2)
        p.images = a.images.map { Geo.xf($0, fromL, sc: 0.5) } + b.images.map { Geo.xf($0, fromR, sc: 0.5) }
        return p
    }
    /// Index entries and comments follow their ink when a page splits or two join.
    /// (So do the AI's marks; `sc`: how much bigger everything gets.)
    private func remapMarks(sc: Double, _ f: (Int, Double, [Double]?) -> (Int, Double, [Double]?)) {
        for k in nb.marks.indices { let r = f(nb.marks[k].page, 0, nb.marks[k].box); nb.marks[k].page = r.0; nb.marks[k].box = r.2 ?? nb.marks[k].box }
        for k in nb.draw.indices {
            let d = nb.draw[k], ring = d.t == "circle" && d.p.count >= 3        // x, y and how big it is
            let at: [Double] = ring ? Array(d.p.prefix(2)) : d.p
            let r = f(d.page, 0, at)
            nb.draw[k].page = r.0
            guard let p = r.2, p != at else { continue }        // (on a later page: only its number changes)
            nb.draw[k].p = ring ? p + [d.p[2] * sc] : p
            nb.draw[k].w = d.w.map { $0 * sc }
        }
        for k in nb.index.indices { let r = f(nb.index[k].page, nb.index[k].y, nb.index[k].box); nb.index[k].page = r.0; nb.index[k].y = r.1; nb.index[k].box = r.2 }
        for k in nb.comments.indices { let r = f(nb.comments[k].page, nb.comments[k].y, nb.comments[k].box); nb.comments[k].page = r.0; nb.comments[k].y = r.1; nb.comments[k].box = r.2 }
    }
    /// Links to these pages from notes in here follow them to the pages they became (old page id → new one).
    private func relink(_ became: [String: String]) {
        for k in nb.pages.indices {
            for j in nb.pages[k].images.indices {
                guard let l = nb.pages[k].images[j].link, let t = Self.readLink(l), let id = became[t.page] else { continue }
                nb.pages[k].images[j].link = Self.noteLink(t.id, page: id)
            }
        }
    }
    func splitBooklet(_ i: Int) {
        canvas?.endTextEditing()
        guard i < nb.pages.count, let (L, R) = Self.splitBooklet(nb.pages[i]) else { return }
        let before = nb.pages, meta = (nb.index, nb.comments), ai = (nb.marks, nb.draw)
        nb.pages[i] = L; nb.pages.insert(R, at: i + 1)
        relink([before[i].id: L.id])
        let half = Page.fold
        remapMarks(sc: 2) { pg, y, box in
            if pg > i { return (pg + 1, y, box) }
            guard pg == i else { return (pg, y, box) }
            let right = (box?.first ?? 0) >= half
            let b = box.map { bx in bx.enumerated().map { j, v in j % 2 == 0 ? (right ? (v - half) * 2 : v * 2) : v * 2 } }
            return (right ? i + 1 : i, y * 2, b)
        }
        pushStructural(before, "Split booklet", meta: meta, ai: ai)
        canvas?.refreshPins(); canvas?.rebuild()
        DispatchQueue.main.async { self.canvas?.jump(page: i, y: nil) }
        UIState.shared.say("Split into two pages")
    }
    func joinBooklet(_ i: Int) {
        canvas?.endTextEditing()
        guard i + 1 < nb.pages.count, let p = Self.joinBooklet(nb.pages[i], nb.pages[i + 1]) else { return }
        let before = nb.pages, meta = (nb.index, nb.comments), ai = (nb.marks, nb.draw)
        nb.pages[i] = p; nb.pages.remove(at: i + 1)
        relink([before[i].id: p.id, before[i + 1].id: p.id])
        let half = Page.fold
        remapMarks(sc: 0.5) { pg, y, box in
            if pg > i + 1 { return (pg - 1, y, box) }
            guard pg == i || pg == i + 1 else { return (pg, y, box) }
            let right = pg == i + 1
            let b = box.map { bx in bx.enumerated().map { j, v in j % 2 == 0 ? v / 2 + (right ? half : 0) : v / 2 } }
            return (i, y / 2, b)
        }
        pushStructural(before, "Made booklet", meta: meta, ai: ai)
        canvas?.refreshPins(); canvas?.rebuild()
        DispatchQueue.main.async { self.canvas?.jump(page: i, y: nil) }
        UIState.shared.say("Made into a booklet page")
    }
    func dupPage(_ i: Int) {
        guard i < nb.pages.count else { return }
        if nb.isBoard { duplicateBoard(i); return }
        canvas?.endTextEditing()
        let before = nb.pages
        var c = nb.pages[i]; c.id = UID.make()
        (c.strokes, c.images) = Copies.of(c.strokes, c.images)
        nb.pages.insert(c, at: i + 1)
        pushStructural(before, "Duplicated page")
        canvas?.refreshPins()
        canvas?.rebuild()
        DispatchQueue.main.async { self.canvas?.jump(page: i + 1, y: nil) }
        UIState.shared.say("Page duplicated")
    }
    func deletePage(_ i: Int) {
        guard i >= 0, i < nb.pages.count else { return }
        guard nb.pages.count > 1 else { UIState.shared.say("A notebook keeps at least one page"); return }
        if nb.isBoard { deleteBoard(i); return }
        canvas?.endTextEditing()
        let before = nb.pages
        nb.pages.remove(at: i)
        pushStructural(before, "Deleted page")
        sel = nil; shp = nil; cmOpen = nil
        canvas?.refreshPins()
        canvas?.rebuild()
        UIState.shared.say("Page \(i + 1) deleted")
    }
    func setPaper(_ p: String, page: Int?) {
        setPaper(p, at: page.map { [$0] })
    }
    /// Another paper for these pages, or for the whole notebook (nil): one Undo step, sent to the people it's shared with.
    func setPaper(_ p: String, at pages: [Int]?) {
        let before = nb.pages, was = nb.paper
        guard nb.setPaper(p, pages: pages) else { return }
        pushStructural(before, "Changed paper", paper: nb.paper == was ? nil : was)
        canvas?.rebuild()
    }
    func setCols() {
        let keep = curPage
        set.t.cols = t.cols == 2 ? 1 : 2
        canvas?.rebuild()
        DispatchQueue.main.async { self.canvas?.jump(page: keep, y: nil) }
    }

    // MARK: objects
    /// A picture on the page: centred where you are (or where you held your finger), then selected to move/resize/crop.
    func addImage(_ img: UIImage, page: Int? = nil, at spot: CGPoint? = nil, width: Double? = nil) {
        guard img.size.width > 0, img.size.height > 0, let name = NotebookFile.storeImage(pkg, img) else { UIState.shared.say("Couldn't add that picture"); return }
        let i = min(page ?? cp, nb.pages.count - 1), H = nb.pages[i].height, u = unit(i)
        // screenshots are big: a snippet starts at half the page width at most
        var w = width ?? min(Double(Ink.PW) * (spot == nil ? 0.6 : 0.5), Double(img.size.width)) / u, h = w * Double(img.size.height / img.size.width)
        let tall = nb.isBoard ? 500 / u : H * 0.6       // (a whiteboard is many screens tall)
        if h > tall { h = tall; w = h * Double(img.size.width / img.size.height) }
        let cy = spot.map { Double($0.y) } ?? Double(canvas?.visibleCenter(page: i).y ?? H / 2)
        let cx = spot.map { Double($0.x) } ?? (nb.isBoard ? canvas?.visibleCenter(page: i).x ?? 400 : Double(Ink.PW) / 2)
        let o = PageObject(kind: "image", x: Geo.clamp(cx - w / 2, 10 / u, Double(Ink.PW) - w - 10 / u), y: Geo.clamp(cy - h / 2, 10 / u, H - h - 10 / u), w: w, h: h, blob: name)
        let before = snap(i)
        nb.pages[i].images.append(onHalf(o, page: i, at: spot.map { Double($0.x) }))
        push(i, before, "Added image")
        tempLasso()
        select(i, [], [o.id])
    }
    /// A moment of a video on the page: a link that opens the video there, under its frame when one was grabbed.
    /// One Undo step; both are selected so they can be moved.
    func addVideoMoment(_ url: URL, label: String, frame img: UIImage?) {
        let i = min(cp, nb.pages.count - 1), H = nb.pages[i].height, u = unit(i), W = Double(Ink.PW)
        let v: (x: Double, y: Double) = canvas?.visibleCenter(page: i) ?? (W / 2, H / 2)
        let before = snap(i)
        var ids: Set<String> = []
        var x = Geo.clamp(v.x - W * 0.25 / u, 4, W - 60), y = v.y
        if let img, img.size.width > 0, img.size.height > 0, let name = NotebookFile.storeImage(pkg, img) {
            let w = W * 0.5 / u, h = w * Double(img.size.height / img.size.width)
            let o = PageObject(kind: "image", x: Geo.clamp(v.x - w / 2, 4, W - w - 4), y: Geo.clamp(v.y - h / 2, 4, max(4, H - h - 40 / u)), w: w, h: h, blob: name)
            nb.pages[i].images.append(o); ids.insert(o.id)
            x = o.x; y = o.y + h + 6 / u
        }
        let size = 15 / u
        let tw = (label as NSString).size(withAttributes: [.font: UIFont.systemFont(ofSize: CGFloat(size))]).width
        var t = PageObject(kind: "text", x: x, y: min(y, H - size * 1.4), w: min(Double(tw) + 10 / u, W - x - 4), h: size * 1.3, text: label, size: size, color: "#0a84ff")
        t.underline = true; t.link = url.absoluteString
        nb.pages[i].images.append(t); ids.insert(t.id)
        push(i, before, img == nil ? "Added video link" : "Added video frame")
        tempLasso()
        select(i, [], ids)
    }
    /// `locked`: a locked one too (to follow its link; it doesn't open for typing).
    func textAt(_ i: Int, _ x: Double, _ y: Double, locked: Bool = false) -> PageObject? {
        nb.pages[i].images.reversed().first { $0.kind == "text" && (locked || $0.lk != true) && x >= $0.x - 4 && x <= $0.x + $0.w + 4 && y >= $0.y - 4 && y <= $0.y + $0.h + 4 }
    }
    func beginText(_ i: Int, x: Double, y: Double) {
        // save whatever is being typed first, so it isn't written into the new box
        canvas?.endTextEditing()
        guard i < nb.pages.count else { return }
        if let o = textAt(i, x, y) { textEditing = (i, o); canvas?.editText(i, o); return }
        let size = t.text.size / unit(i)
        var px = x, py = y - size * 0.6
        if t.text.grid, let g = pgrid(i, x: x) {
            px = g.ox + ((px - g.ox) / g.gx).rounded() * g.gx; py = g.oy + ((py - g.oy) / g.gy).rounded() * g.gy
        }
        // all of it on the page: tapped at the right edge, the box hung off it and the text went with it
        let u = unit(i)
        px = Geo.clamp(px, 0, Double(Ink.PW) - 100 / u); py = Geo.clamp(py, 0, max(0, nb.pages[i].height - size * 1.3))
        var o = PageObject(kind: "text", x: px, y: py, w: 40 / u, h: size * 1.3, text: "", size: size, color: t.text.color)
        o.font = t.text.font == "system" ? nil : t.text.font
        o.autoW = true
        textEditing = (i, o)
        canvas?.editText(i, o)
    }
    func endText(_ edited: PageObject) {
        guard textEditing != nil else { return }
        let on = textOn
        textEditing = nil
        // (by id: with a page added or deleted above it, the text went onto whichever page had its number now)
        guard let i = nb.pages.firstIndex(where: { $0.id == on }) else { return }
        putText(edited, page: i)
        canvas?.refresh(i)
    }
    /// What's typed so far goes onto the page while the box stays open: before an export, a copy or a save that has to have
    /// everything (the app going to the background may be the last it hears).
    func keepTyping() {
        guard textEditing != nil, let d = canvas?.textNow(), let i = nb.pages.firstIndex(where: { $0.id == textOn }) else { return }
        guard !(d.text ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else { return }
        putText(d, page: i)
    }
    private func putText(_ edited: PageObject, page i: Int) {
        let before = snap(i)
        var n = edited
        let raw = n.text ?? ""
        let tr = raw.replacingOccurrences(of: #"\s+$"#, with: "", options: .regularExpression)
        let L = (tr as NSString).length
        n.text = tr
        n.runs = n.runs?.compactMap { r -> TextRun? in
            guard r.loc < L else { return nil }
            var x = r; x.len = min(r.len, L - r.loc); return x.len > 0 ? x : nil
        }
        if n.runs?.isEmpty == true { n.runs = nil }
        let old = nb.pages[i].images.first { $0.id == n.id }
        if tr.isEmpty && n.fill == nil {
            if old != nil { nb.pages[i].images.removeAll { $0.id == n.id }; push(i, before, "Deleted text") }
        } else {
            n.h = ObjectDraw.textHeight(n)
            if let old {
                if old != n { nb.pages[i].images = nb.pages[i].images.map { $0.id == n.id ? n : $0 }; push(i, before, "Edited text") }
            } else { nb.pages[i].images.append(n); push(i, before, "Added text") }
        }
    }

    // MARK: gestures (configurable in settings)
    /// Gesture actions that don't change the page (allowed while reading only).
    static let readSafe: Set<String> = ["read", "next", "prev", "firstpage", "lastpage", "zoomio", "zoom", "index", "peek", "two", "lite", "clip"]
    func runGest(_ a: String) {
        func tool(_ x: String) { if t.tool != x { prevTool = t.tool; set.t.tool = x } }
        switch a {
        case "undo": if !undoS.isEmpty { undo(); UIState.shared.say("Undo") }
        case "redo": if !redoS.isEmpty { redo(); UIState.shared.say("Redo") }
        case "last": let p = prevTool; prevTool = t.tool; set.t.tool = p
        case "eraser", "pen", "hl", "lasso", "marker", "tape", "laser": if t.tool == a && a != "pen" { tool(prevTool) } else { tool(a) }
        case "mag": toggleMag()
        case "ruler": rulerOn.toggle()
        case "units": openUnits()
        case "record": Task { await Recorder.shared.start(self) }
        case "bookmark": addBookmark(page: cp, y: canvas?.visibleCenter(page: cp).y ?? 0); UIState.shared.say("Bookmarked page \(cp + 1)")
        case "fullscreen": set.t.fullScreen.toggle()
        case "dark": set.t.theme = set.dark ? "light" : "dark"
        case "zoom": canvas?.resetZoom()
        case "two": setCols()
        case "claude": fly = "ai"
        case "clip", "index": fly = fly == a ? nil : a
        case "opts": fly = fly == "tool" ? nil : "tool"
        case "text": tool(a)
        case "pencil": tool("pen")      // the pencil tool was removed
        case "next": canvas?.jump(page: min(nb.pages.count - 1, cp + 1), y: nil)
        case "prev": canvas?.jump(page: max(0, cp - 1), y: nil)
        case "firstpage": hop(to: 0)
        case "lastpage": hop(to: nb.pages.count - 1)
        case "addpage": addPage(after: cp)
        case "selall": selectAllOnPage(cp)
        case "zoomio": canvas?.zoomToggle()
        case "finger":
            set.t.g.finger = t.g.finger == "draw" ? "scroll" : "draw"
            canvas?.applyTouchMode()
            UIState.shared.say(t.g.finger == "draw" ? "Finger draws" : "Finger scrolls")
        case "read":
            viewOnly.toggle()
            UIState.shared.say(viewOnly ? "Reading only — the Pencil scrolls" : "Writing on")
        case "peek": withAnimation(Motion.panel) { UIState.shared.peek.toggle() }
        case "dup": if sel != nil { dup(); UIState.shared.say("Duplicated") }
        case "copy": if sel != nil { copy(); UIState.shared.say("Copied") }
        case "cut": if sel != nil { cut() }
        case "paste": paste()
        case "delsel": if sel != nil { delSel(); UIState.shared.say("Deleted") }
        case "deselect": clearSel()
        case "lite":
            set.t.lite = Power.lite ? "off" : "on"
            UIState.shared.say(Power.lite ? "Lighter mode on" : "Lighter mode off")
        default: break
        }
    }
}

extension Notification.Name { static let snDocSaved = Notification.Name("sn.docSaved") }
