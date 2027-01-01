import UIKit
import SwiftUI
import Combine

/// Committed page content (paper, PDF, objects, ink), drawn in tiles at exactly the zoom on screen.
///
/// Why not CATiledLayer (what this used to be): it draws at power-of-two zoom levels (a 1.5× page is drawn at
/// 2×: 1.8× the pixels, then scaled down), keeps tiles of pages long gone off screen and of other zoom levels,
/// and blanks a tile the moment it needs redrawing — so after every zoom and every stroke, what showed through
/// for a moment was the small picture of the page underneath: the blur.
///
/// Here: a tile is a plain layer holding one bitmap drawn off the main thread at the exact screen resolution.
/// A tile being redrawn keeps showing its old bitmap until the new one is ready (never blank), and after a zoom
/// the old tiles stay (scaled) until the sharp ones replace them. Only tiles on screen, plus a small margin for
/// scrolling, exist at all; everything else is let go at once. Memory is about one screenful of pixels.
final class PageTiles: UIView {
    struct Snap { var page: Page; var nb: Notebook; var hideObj: String?; var hideStrokes: Set<String> = []; var hideObjs: Set<String> = []
                  var open: Set<String> = []; var cover: Set<String> = []       // tape shown see-through; highlight colours covered by tape
                  /// Draws exactly the same.
                  func looks(like o: Snap) -> Bool {
                      hideObj == o.hideObj && hideStrokes == o.hideStrokes && hideObjs == o.hideObjs && open == o.open && cover == o.cover && nb.paper == o.nb.paper && page == o.page
                  } }
    private let lock = NSLock()
    private var _snap: Snap
    private var _version = 0
    var snap: Snap { get { lock.lock(); defer { lock.unlock() }; return _snap } set { lock.lock(); _snap = newValue; _version &+= 1; lock.unlock() } }
    var version: Int { lock.lock(); defer { lock.unlock() }; return _version }
    /// Page width in points (kept for the problem report; tiles use the size they're given on the main thread).
    var drawWidth: CGFloat = 0
    /// All tiles are drawn up to this version (called on the main thread; the live layer hands its copies off).
    var onDrawn: ((Int) -> Void)?
    let pkg: URL
    let pdf: CGPDFDocument?
    /// Set for the writing room around a page (off-page marker ink): where this view's origin sits in the
    /// page's own coordinates. Those tiles are see-through and hold only marker ink.
    var shift: CGPoint?
    var dark = false                // dark screen: dark marker ink beside the page is shown light, so it can be seen
    /// Tiles entirely inside this (the page itself, in this view's coordinates) aren't made: the page covers them.
    var skip: CGRect = .null

    /// Tile edge in pixels. Small enough that edge tiles waste little, big enough to keep the layer count low.
    static let T: CGFloat = 256
    struct Key: Hashable { let c: Int, r: Int }
    private final class Tile { let layer = CALayer(); var drawnV = -1; var dirty = true; var busy = false; var ink: [Stroke] = []; var fails = 0
        var paper: (key: String, img: CGImage)?     // a PDF page's picture under this tile: redrawing the tile (a selection, an erase) reuses it
        weak var op: Operation?                    // its drawing, cancelled if the tile goes before it starts
        func drop() { op?.cancel(); layer.removeFromSuperlayer() } }
    private var tiles: [Key: Tile] = [:]          // at `scale`
    private var stale: [CALayer] = []             // from before a zoom: shown until the new ones are ready
    private(set) var scale: CGFloat = 0           // pixels per page-view point the tiles are drawn at
    private var want: CGRect = .null              // page-view points that should have tiles
    private var genAt: CFTimeInterval = 0         // when the zoom the tiles are drawn at last changed
    private var pending: (CGRect, CGFloat)?
    override func layoutSubviews() {
        super.layoutSubviews()
        if let p = pending, bounds.width > 0 { pending = nil; show(p.0.intersection(bounds), scale: p.1) }
    }
    private var gen = 0 { didSet { lock.lock(); _gen = gen; lock.unlock() } }   // bumps when the zoom or size changes: older jobs are dropped
    nonisolated(unsafe) private var _gen = 0      // the same, readable off the main thread (under the lock)
    nonisolated private func current(_ g: Int) -> Bool { lock.lock(); defer { lock.unlock() }; return _gen == g }

    init(snap: Snap, pkg: URL, pdf: CGPDFDocument?) {
        _snap = snap; self.pkg = pkg; self.pdf = pdf
        super.init(frame: .zero)
        backgroundColor = .clear
        isOpaque = false
        isUserInteractionEnabled = false
        layer.masksToBounds = false
    }
    required init?(coder: NSCoder) { fatalError() }

    // drawn-tile counts, for the memory profile
    private static let statLock = NSLock()
    nonisolated(unsafe) private static var drawnCount = 0, drawnBytes = 0, lastDrawn = 0.0, drawSecs = 0.0
    static func stats() -> (count: Int, bytes: Int, last: Double, secs: Double) { statLock.lock(); defer { statLock.unlock() }; return (drawnCount, drawnBytes, lastDrawn, drawSecs) }
    /// Bytes of bitmaps this page holds right now.
    var heldBytes: Int {
        let b = { (l: CALayer) -> Int in guard let c = l.contents else { return 0 }; let i = c as! CGImage; return i.bytesPerRow * i.height }
        // (a PDF page's tiles also keep the PDF's own picture)
        return tiles.values.reduce(0) { $0 + b($1.layer) + ($1.paper.map { $0.img.bytesPerRow * $0.img.height } ?? 0) } + stale.reduce(0) { $0 + b($1) }
    }

    /// Drawing happens here: a few at a time, nearest the middle of the screen first.
    private static let autoWorkers = max(2, min(4, ProcessInfo.processInfo.activeProcessorCount - 2))
    private static var workers = autoWorkers
    /// Settings → Drawing threads (0: automatic).
    static func setWorkers(_ n: Int) {
        let w = n > 0 ? max(1, min(6, n)) : autoWorkers
        guard w != workers else { return }
        workers = w; q.maxConcurrentOperationCount = w
    }
    private static let q: OperationQueue = {
        let q = OperationQueue(); q.name = "page-tiles"; q.qualityOfService = .userInitiated
        q.maxConcurrentOperationCount = workers
        return q
    }()
    /// While a finger moves the page, two workers draw (on a 4-fast-core iPad the full set took every fast core
    /// from the main thread and the screen right when they're busiest); all of them once it settles.
    static func moving(_ on: Bool) {
        let n = on ? min(2, workers) : workers
        if q.maxConcurrentOperationCount != n { q.maxConcurrentOperationCount = n }
    }

    /// Finished tiles are put on screen together, once per main-thread turn: one Core Animation commit for a whole
    /// batch instead of one per 256-pixel tile (after a zoom that was over a hundred commits in a row).
    private static var finished: [() -> Void] = []
    private static func finish(_ f: @escaping () -> Void) {
        DispatchQueue.main.async {
            finished.append(f)
            guard finished.count == 1 else { return }
            DispatchQueue.main.async {
                let fs = finished; finished = []
                CATransaction.begin(); CATransaction.setDisableActions(true)
                fs.forEach { $0() }
                CATransaction.commit()
            }
        }
    }

    /// Where each stroke is, worked out once per change of the page (not by every tile scanning every point of
    /// every stroke): tiles look up only the strokes in their own cells, in drawing order.
    final class InkIndex: @unchecked Sendable {
        let v: Int, strokes: [Stroke]
        private let cell: Double = 64
        private var grid: [Int: [Int]] = [:]
        private var wide: [Int] = []                 // strokes too big for the grid: checked by every tile
        init(_ s: Snap, v: Int) {
            self.v = v
            strokes = s.page.strokes.filter { $0.ai == nil && (s.hideStrokes.isEmpty || !s.hideStrokes.contains($0.id)) }
            for (i, st) in strokes.enumerated() {
                let b = st.bounds
                guard !b.isNull, !b.isInfinite else { wide.append(i); continue }
                let c0 = Int(floor(Double(b.minX) / cell)), c1 = Int(floor(Double(b.maxX) / cell))
                let r0 = Int(floor(Double(b.minY) / cell)), r1 = Int(floor(Double(b.maxY) / cell))
                if (c1 - c0 + 1) * (r1 - r0 + 1) > 400 { wide.append(i); continue }
                for r in r0...r1 { for c in c0...c1 { grid[r &* 4096 &+ c, default: []].append(i) } }
            }
        }
        /// The strokes that may touch `r` (page units), in the page's order.
        func strokes(in r: CGRect) -> [Stroke] {
            guard !r.isNull, !r.isEmpty else { return [] }
            let c0 = Int(floor(Double(r.minX) / cell)), c1 = Int(floor(Double(r.maxX) / cell))
            let r0 = Int(floor(Double(r.minY) / cell)), r1 = Int(floor(Double(r.maxY) / cell))
            var hit = Set(wide)
            if r1 >= r0, c1 >= c0 { for y in r0...r1 { for x in c0...c1 { if let l = grid[y &* 4096 &+ x] { hit.formUnion(l) } } } }
            return hit.sorted().map { strokes[$0] }
        }
    }
    private let indexLock = NSLock()
    private var _index: InkIndex?
    /// The index for this version of the page (made by the first tile that needs it; the others wait for it).
    nonisolated func index(_ s: Snap, v: Int) -> InkIndex {
        indexLock.lock(); defer { indexLock.unlock() }
        if let i = _index, i.v == v { return i }
        let i = InkIndex(s, v: v); _index = i
        return i
    }

    /// What should be on screen: `rect` (page-view points, already clipped to the page) at `scale` pixels per point.
    /// A null rect lets go of every tile. While zooming, pass `keepScale` so nothing is redrawn mid-pinch.
    func show(_ rect: CGRect, scale newScale: CGFloat, keepScale: Bool = false, mayRedraw: Bool = true) {
        if rect.isNull || rect.isEmpty { pending = nil; purge(); return }
        // not laid out yet (a page just made): done as soon as it has its size
        guard bounds.width > 0 else { pending = (rect, newScale); return }
        if keepScale && scale > 0 {
            // mid-pinch: the tiles scale with the page; once the zoom is 15% off what they were drawn at (and
            // the last redraw has finished) they redraw at this zoom, so the page is still sharp when you let go
            let busy = tiles.values.contains { $0.busy || $0.layer.contents == nil }
            if !mayRedraw || abs(newScale / scale - 1) < 0.15 || busy || CACurrentMediaTime() - genAt < 0.1 { return }
        }
        if scale == 0 || abs(newScale - scale) / scale > 0.01 {
            // a new zoom: what's drawn stays underneath, scaled, until the sharp tiles cover it
            gen &+= 1; genAt = CACurrentMediaTime()
            CATransaction.begin(); CATransaction.setDisableActions(true)
            let drawn = tiles.values.filter { $0.layer.contents != nil }
            // the drawn tiles are the better stand-in: older stand-ins go (at most two zooms' worth at once)
            if !drawn.isEmpty && drawn.count == tiles.count { stale.forEach { $0.removeFromSuperlayer() }; stale.removeAll() }
            for t in tiles.values {
                t.op?.cancel()
                if t.layer.contents != nil { t.layer.zPosition = -1; stale.append(t.layer) } else { t.layer.removeFromSuperlayer() }
            }
            CATransaction.commit()
            tiles.removeAll()
            scale = newScale
            settleSoon()
        }
        want = rect
        // old-zoom tiles that aren't on screen any more go now (they were the patches of grid left after a fast zoom)
        if !stale.isEmpty {
            CATransaction.begin(); CATransaction.setDisableActions(true)
            stale.removeAll { l in let off = !l.frame.intersects(rect); if off { l.removeFromSuperlayer() }; return off }
            CATransaction.commit()
        }
        let s = scale, T = Self.T / s
        let c0 = max(0, Int(floor(rect.minX / T))), c1 = Int(ceil(rect.maxX / T)) - 1
        let r0 = max(0, Int(floor(rect.minY / T))), r1 = Int(ceil(rect.maxY / T)) - 1
        var keep = Set<Key>()
        if c1 >= c0 && r1 >= r0 { for r in r0...r1 { for c in c0...c1 { keep.insert(Key(c: c, r: r)) } } }
        // tiles that scrolled out of range go right away
        for (k, t) in tiles where !keep.contains(k) { t.drop(); tiles[k] = nil }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for k in keep where tiles[k] == nil {
            if !skip.isNull, skip.contains(frameOf(k)) { continue }
            let t = Tile()
            t.layer.frame = frameOf(k).intersection(bounds)
            t.layer.contentsGravity = .resize
            // not opaque: a tile still being drawn shows what's under it (opaque, it could flash black)
            t.layer.isOpaque = false
            if shift != nil { t.layer.contentsScale = 1 }
            t.layer.actions = ["contents": NSNull(), "position": NSNull(), "bounds": NSNull()]
            layer.addSublayer(t.layer)
            tiles[k] = t
        }
        CATransaction.commit()
        pump()
        dropCoveredStale()
    }
    /// A tile reaches 1 px into the next one: the page sits at a fraction of a pixel on screen at most zooms, and
    /// two tiles meeting exactly there each half-cover the pixels along the seam, so what's behind showed through
    /// as thin lines (the "grid lines" while zooming). Overlapping, the seam pixels are fully covered, same ink.
    /// (1 px wasn't enough: each tile's own outermost pixel is blended at those positions too, so two half-covered
    /// pixels could still meet. At 3 px every tile edge lies over solid page from its neighbour.)
    private func frameOf(_ k: Key) -> CGRect { let T = Self.T / scale, o = 3 / scale; return CGRect(x: CGFloat(k.c) * T, y: CGFloat(k.r) * T, width: T + o, height: T + o) }

    /// Lets go of every bitmap (the page is off screen, or iOS is short of memory).
    func purge() {
        guard !tiles.isEmpty || !stale.isEmpty else { want = .null; scale = 0; return }
        gen &+= 1
        CATransaction.begin(); CATransaction.setDisableActions(true)
        tiles.values.forEach { $0.drop() }; tiles.removeAll()
        stale.forEach { $0.removeFromSuperlayer() }; stale.removeAll()
        CATransaction.commit()
        want = .null; scale = 0
    }

    /// iOS is short of memory: the PDF pictures kept for quick redraws go (the tiles themselves stay).
    func dropPaper() { for t in tiles.values { t.paper = nil } }

    /// The content changed in `r` (page-view points): those tiles redraw, keeping their old picture until then.
    override func setNeedsDisplay(_ r: CGRect) {
        guard scale > 0 else { return }
        for (k, t) in tiles where frameOf(k).intersects(r) { t.dirty = true }
        // anything changed under an old-zoom tile can't be shown stale
        if !stale.isEmpty { CATransaction.begin(); CATransaction.setDisableActions(true); stale.removeAll { l in let hit = l.frame.intersects(r); if hit { l.removeFromSuperlayer() }; return hit }; CATransaction.commit() }
        pump()
    }
    override func setNeedsDisplay() {
        for t in tiles.values { t.dirty = true }
        if !stale.isEmpty { CATransaction.begin(); CATransaction.setDisableActions(true); stale.forEach { $0.removeFromSuperlayer() }; stale.removeAll(); CATransaction.commit() }
        pump()
    }
    /// A pen stroke was added on top of the page: the tiles it touches draw just that stroke over the picture they
    /// already have (the same pixels as drawing the whole tile again: new ink always goes on top), instead of the
    /// paper and every other stroke again. Anything else (a highlighter blends with the ones under it) redraws whole.
    func addInk(_ st: Stroke, rect r: CGRect) {
        guard scale > 0 else { return }
        let plain = st.tool == "pen" && (st.op ?? 1) >= 0.99 && st.ai == nil
        for (k, t) in tiles where frameOf(k).intersects(r) {
            if !plain || t.layer.contents == nil || t.dirty || t.busy { t.dirty = true; t.ink = [] } else { t.ink.append(st) }
        }
        if !stale.isEmpty { CATransaction.begin(); CATransaction.setDisableActions(true); stale.removeAll { l in let hit = l.frame.intersects(r); if hit { l.removeFromSuperlayer() }; return hit }; CATransaction.commit() }
        pump()
    }

    /// A new page size: every tile is the wrong shape, start over at the same zoom.
    func resized() {
        let s = scale, w = want
        purge()
        if s > 0, !w.isNull { show(w.intersection(bounds), scale: s) }
    }

    /// Starts drawing every dirty tile that isn't already being drawn, nearest the middle of the wanted area first.
    private func pump() {
        guard scale > 0, bounds.width > 0 else { return }
        lock.lock(); let snap = _snap, v = _version; lock.unlock()
        let mid = CGPoint(x: want.midX, y: want.midY)
        let jobs = tiles.filter { ($0.value.dirty || !$0.value.ink.isEmpty) && !$0.value.busy }
            .sorted { a, b in let fa = frameOf(a.key), fb = frameOf(b.key); return hypot(fa.midX - mid.x, fa.midY - mid.y) < hypot(fb.midX - mid.x, fb.midY - mid.y) }
        guard !jobs.isEmpty else { return }
        let w = shift == nil ? bounds.width : (superview?.bounds.width ?? bounds.width), s = scale, g = gen, pkg = pkg, pdf = pdf, page = bounds, sh = shift, dk = dark
        // what's actually on screen goes first, ahead of every page's margin tiles already waiting
        let core = want.insetBy(dx: want.width * 0.06, dy: want.height * 0.12)
        for (k, t) in jobs {
            // only new strokes on top of a picture it already has: draw just those over it
            let base: CGImage? = t.dirty ? nil : (t.layer.contents.map { $0 as! CGImage })
            let add = t.ink, paper = t.paper
            t.dirty = false; t.busy = true; t.ink = []
            let r = frameOf(k).intersection(page)
            let op = BlockOperation()
            op.queuePriority = r.intersects(core) ? .veryHigh : .low
            op.addExecutionBlock { [weak self, unowned op] in
                // gone, scrolled away, or the zoom changed while it waited: skip
                guard let self, !op.isCancelled, self.current(g) else { DispatchQueue.main.async { t.busy = false; if base != nil { t.dirty = true } }; return }
                var newPaper: (key: String, img: CGImage)?
                let img = sh != nil ? Self.renderOutside(snap, rect: r, pageW: w, scale: s, shift: sh!, dark: dk)
                    : base.map { Self.renderAdding(add, over: $0, rect: r, pageW: w) }
                    ?? Self.render(snap, rect: r, pageW: w, scale: s, pkg: pkg, pdf: pdf, index: self.index(snap, v: v), paper: paper, paperOut: { newPaper = $0 })
                Self.finish { [weak self] in
                    t.busy = false
                    if let np = newPaper { t.paper = np }
                    guard let self, self.gen == g, self.tiles[k] === t else { return }
                    if let img { t.layer.contents = img; t.fails = 0 }
                    else if t.fails < 3 { t.fails += 1; t.dirty = true }    // couldn't make the bitmap: try again
                    t.drawnV = max(t.drawnV, v)
                    if t.dirty || !t.ink.isEmpty { self.pump() }       // changed again while drawing
                    self.dropCoveredStale()
                    self.reportIfDone()
                }
            }
            // a tile cancelled before it started never runs its block: free it for the next pump
            op.completionBlock = { [unowned op] in if op.isCancelled { DispatchQueue.main.async { t.busy = false } } }
            t.op = op
            Self.q.addOperation(op)
        }
    }
    /// Nothing left to draw: every tile shows the page as it is now.
    private func reportIfDone() {
        guard !tiles.values.contains(where: { $0.dirty || $0.busy || !$0.ink.isEmpty }) else { return }
        onDrawn?(version)
        Self.relieveSoon()
    }
    /// After a burst of drawing (a zoom, a fast scroll) the freed bitmaps go back to iOS once things are quiet.
    private static var relief: DispatchWorkItem?
    private static func relieveSoon() {
        relief?.cancel()
        let w = DispatchWorkItem { DispatchQueue.global(qos: .utility).async { relieveMemory() } }
        relief = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.0, execute: w)
    }
    /// A moment after a zoom, old-zoom tiles go once nothing is still being drawn, even if a tile came out empty:
    /// left behind, they showed as patches of darker grid (a big bitmap shrunk without smoothing).
    private var settleWork: DispatchWorkItem?
    private func settleSoon() {
        settleWork?.cancel()
        let w = DispatchWorkItem { [weak self] in
            guard let self, !self.stale.isEmpty else { return }
            if self.tiles.values.contains(where: { $0.busy || $0.dirty }) { self.settleSoon(); return }
            CATransaction.begin(); CATransaction.setDisableActions(true)
            self.stale.forEach { $0.removeFromSuperlayer() }; self.stale.removeAll()
            CATransaction.commit()
        }
        settleWork = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8, execute: w)
    }
    /// Old-zoom tiles go once every new tile is drawn (all at once, so the page never shows a patchwork).
    private func dropCoveredStale() {
        guard !stale.isEmpty, !tiles.values.contains(where: { $0.layer.contents == nil }) else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        stale.forEach { $0.removeFromSuperlayer() }; stale.removeAll()
        CATransaction.commit()
    }

    /// A tile's bitmap with `rect` (page-view points) mapped onto every pixel of it, edge to edge. The pixel size is
    /// rounded up, so the scale is stretched by under a pixel to fill it: no pixel is ever half inside the tile.
    /// (A half-covered edge pixel was the "grid lines": the bitmap starts black, and that black half stayed in an
    /// opaque edge pixel that covered the neighbouring tile.) Opaque tiles are filled white first, all of it.
    nonisolated static func tileContext(_ rect: CGRect, scale: CGFloat, opaque: Bool) -> CGContext? {
        let pw = max(1, Int((rect.width * scale).rounded(.up))), ph = max(1, Int((rect.height * scale).rounded(.up)))
        let info = (opaque ? CGImageAlphaInfo.noneSkipFirst : .premultipliedFirst).rawValue | CGBitmapInfo.byteOrder32Little.rawValue
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: info) else { return nil }
        if opaque { ctx.setFillColor(UIColor.white.cgColor); ctx.fill(CGRect(x: 0, y: 0, width: pw, height: ph)) }
        // UIKit-style coordinates: origin top-left, `rect` exactly covering the bitmap
        ctx.translateBy(x: 0, y: CGFloat(ph)); ctx.scaleBy(x: 1, y: -1)
        ctx.scaleBy(x: CGFloat(pw) / max(rect.width, 0.0001), y: CGFloat(ph) / max(rect.height, 0.0001))
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        return ctx
    }

    /// A tile of the writing room around a page: see-through, only the marker ink.
    nonisolated static func renderOutside(_ s: Snap, rect: CGRect, pageW w: CGFloat, scale: CGFloat, shift o: CGPoint, dark: Bool) -> CGImage? {
        let et = Energy.begin(); defer { Energy.end("Drawing beside pages", et) }
        let ink = s.page.strokes.filter { $0.tool == "marker" && (s.hideStrokes.isEmpty || !s.hideStrokes.contains($0.id)) }
        guard let ctx = tileContext(rect, scale: scale, opaque: false) else { return nil }
        ctx.translateBy(x: -o.x, y: -o.y)             // the page's coordinates → this view's (its origin sits at `o` on the page)
        let k = w / Ink.PW
        ctx.scaleBy(x: k, y: k)
        let clip = CGRect(x: (rect.minX + o.x) / k, y: (rect.minY + o.y) / k, width: rect.width / k, height: rect.height / k)
        ctx.clip(to: clip)
        UIGraphicsPushContext(ctx); defer { UIGraphicsPopContext() }
        let page = CGRect(x: 0, y: 0, width: Ink.PW, height: CGFloat(s.page.height))
        for st in ink where st.bounds.intersects(clip.insetBy(dx: -40, dy: -40)) { MarkerDraw.drawBeside(st, ctx: ctx, page: page, dark: dark) }
        return ctx.makeImage()
    }

    /// A tile's current picture with new strokes drawn over it.
    nonisolated static func renderAdding(_ strokes: [Stroke], over base: CGImage, rect: CGRect, pageW w: CGFloat) -> CGImage? {
        let et = Energy.begin(); defer { Energy.end("Drawing pages (new ink only)", et) }
        let t0 = CFAbsoluteTimeGetCurrent()
        let pw = base.width, ph = base.height
        guard let ctx = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
        else { return nil }
        ctx.draw(base, in: CGRect(x: 0, y: 0, width: pw, height: ph))
        // the same mapping the base picture was drawn with (rect edge to edge)
        ctx.translateBy(x: 0, y: CGFloat(ph)); ctx.scaleBy(x: 1, y: -1)
        ctx.scaleBy(x: CGFloat(pw) / max(rect.width, 0.0001), y: CGFloat(ph) / max(rect.height, 0.0001))
        ctx.translateBy(x: -rect.minX, y: -rect.minY)
        let k = w / Ink.PW
        ctx.scaleBy(x: k, y: k)
        let dev = abs(ctx.ctm.a)
        let clip = CGRect(x: rect.minX / k, y: rect.minY / k, width: rect.width / k, height: rect.height / k)
        ctx.clip(to: clip)
        UIGraphicsPushContext(ctx); defer { UIGraphicsPopContext() }
        StrokeDraw.drawInk(strokes, ctx: ctx, k: dev, clip: clip.insetBy(dx: -40, dy: -40))
        let now = CFAbsoluteTimeGetCurrent()
        statLock.lock(); drawnCount += 1; drawnBytes += pw * ph * 4; lastDrawn = now; drawSecs += now - t0; statLock.unlock()
        return ctx.makeImage()
    }

    /// One tile's bitmap: paper or PDF, pictures, then ink, at `scale` pixels per point.
    /// `paper`: this tile's PDF picture from before (same page, same zoom), drawn instead of the PDF again — the PDF
    /// was 80% of every tile redraw on the 2018 iPad Pro. `paperOut` gets a new one when the PDF had to be drawn.
    nonisolated static func render(_ s: Snap, rect: CGRect, pageW w: CGFloat, scale: CGFloat, pkg: URL, pdf: CGPDFDocument?, index: InkIndex? = nil,
                                   paper: (key: String, img: CGImage)? = nil, paperOut: (((key: String, img: CGImage)) -> Void)? = nil) -> CGImage? {
        let et = Energy.begin(); defer { Energy.end("Drawing pages", et) }
        let t0 = CFAbsoluteTimeGetCurrent()
        // 4 bytes a pixel, no alpha (tiles are opaque paper), standard range even on wide-colour screens (8 bytes)
        guard let ctx = tileContext(rect, scale: scale, opaque: true) else { return nil }
        let pw = ctx.width, ph = ctx.height
        let k = w / Ink.PW
        ctx.scaleBy(x: k, y: k)
        let dev = abs(ctx.ctm.a)
        let clip = CGRect(x: rect.minX / k, y: rect.minY / k, width: rect.width / k, height: rect.height / k)
        ctx.clip(to: clip)
        UIGraphicsPushContext(ctx); defer { UIGraphicsPopContext() }
        let e1 = Energy.begin()
        let pk = s.page.pdf.map { "\($0)|\(s.page.height)|\(pw)x\(ph)" }
        if let pk, let pp = paper, pp.key == pk {
            ctx.saveGState(); ctx.resetClip(); ctx.concatenate(ctx.ctm.inverted())
            ctx.draw(pp.img, in: CGRect(x: 0, y: 0, width: pw, height: ph))
            ctx.restoreGState()
            Energy.end("  of which paper/PDF (reused)", e1)
        } else {
            PageRenderer.drawBackground(page: s.page, nb: s.nb, pdf: pdf, ctx: ctx, k: dev)
            if let pk, let out = paperOut, let img = ctx.makeImage() { out((pk, img)) }
            Energy.end("  of which paper/PDF", e1)
        }
        // Claude's marks that you haven't kept float on the live layer, not on the paper
        // only what reaches this tile (a text box grows downward, so it's kept unless it starts below or beside it)
        let near = clip.insetBy(dx: -4, dy: -4)
        ObjectDraw.draw(s.page.images.filter { m in
            guard m.ai == nil, m.id != s.hideObj, !s.hideObjs.contains(m.id) else { return false }
            if m.kind == "text" { return m.y <= near.maxY && m.x <= near.maxX && m.x + max(1, m.w) >= near.minX }
            return CGRect(x: m.x, y: m.y, width: m.w, height: m.h).intersects(near)
        }, pkg: pkg, ctx: ctx)
        let e2 = Energy.begin()
        let reach = clip.insetBy(dx: -40, dy: -40)
        let ink = index?.strokes(in: reach) ?? s.page.strokes.filter { $0.ai == nil && (s.hideStrokes.isEmpty || !s.hideStrokes.contains($0.id)) }
        StrokeDraw.drawInk(ink, ctx: ctx, k: dev, clip: reach, open: s.open, cover: s.cover)
        Energy.end("  of which ink", e2)
        let now = CFAbsoluteTimeGetCurrent()
        statLock.lock(); drawnCount += 1; drawnBytes += pw * ph * 4; lastDrawn = now; drawSecs += now - t0; statLock.unlock()
        return ctx.makeImage()
    }
}

/// In-progress ink, the lasso, the eraser ring and the selection box, drawn above a page.
final class LiveLayer: UIView {
    var stroke: Stroke? {
        didSet {
            if stroke?.id != oldValue?.id { predicted = [] }
            syncPen()
        }
    }
    var predicted: [Double] = []
    /// The pen stroke being written, as a vector shape the graphics chip draws itself. Re-sending this layer's
    /// bitmap every frame (a full copy and upload of it each time) is what made writing lag on an A12X iPad (its
    /// touches reached the app 14 ms late on average, up to 86) while the drawing code itself took 0.1 ms. Same path,
    /// same width, same pixels, at full resolution for any zoom. Highlighter, marker, pencil and shapes still draw
    /// into the bitmap.
    /// The pen (and highlighter) being written never goes through the bitmap: it's vector shapes the render server
    /// draws, at full resolution for any zoom. A long stroke is split: the part that can't change any more is frozen
    /// into finished shapes, and only the newest stretch is rebuilt each frame, so the work per frame stays the
    /// same however long you write. All parts sit in one group with the stroke's opacity, so a see-through pen or
    /// a highlighter is see-through as a whole (no darker seams where parts overlap).
    private static func makeShape() -> CAShapeLayer {
        let l = CAShapeLayer()
        l.actions = ["path": NSNull(), "fillColor": NSNull(), "strokeColor": NSNull(), "opacity": NSNull(), "frame": NSNull(), "bounds": NSNull(),
                     "position": NSNull(), "hidden": NSNull(), "contentsScale": NSNull(), "lineWidth": NSNull()]
        l.fillRule = .nonZero
        return l
    }
    private static func makeGroup() -> CALayer {
        let g = CALayer()
        g.actions = ["sublayers": NSNull(), "opacity": NSNull(), "frame": NSNull(), "bounds": NSNull(), "position": NSNull(), "hidden": NSNull()]
        g.allowsGroupOpacity = true
        return g
    }
    private var penGroup = LiveLayer.makeGroup()       // the stroke being written: frozen parts + the live tail
    private var penShape = LiveLayer.makeShape()       // the live tail
    private var frozen: [CAShapeLayer] = []
    private var frozenTo = 0                           // points (in the finished stroke) already in frozen parts
    private var frozenID = ""
    /// Finished strokes, held as shapes until the page's tiles have drawn them (then dropped). Before, a finished
    /// stroke went into the bitmap: a full repaint and upload at every pen-up, and again when the tiles took over.
    private var held: [String: CALayer] = [:]
    private var heldStrokes: [String: Stroke] = [:]
    /// A zoom changes how many pixels a point is: shapes made for the old zoom would be scaled (soft), so remake them.
    override var contentScaleFactor: CGFloat {
        didSet {
            guard abs(contentScaleFactor - oldValue) > 0.001 else { return }
            if !frozen.isEmpty || penShape.path != nil { clearPen(); syncPen() }
            let hs = heldStrokes; for (_, st) in hs { hold(st) }
        }
    }

    static func vector(_ s: Stroke) -> Bool {
        s.kind == nil && s.shape != true && (s.tool == "hl" || (s.tool == "pen" && (s.dash ?? "solid") == "solid"))
    }
    /// Frozen parts reach back this many points over the live tail (smoothing and late Pencil pressure readings
    /// only reshape the last few points), and a new part freezes once the tail is this long.
    static let freezeLag = 48, freezeChunk = 64, freezeOverlap = 4

    /// On whole pixels, covering just the path: the layer's picture lines up with the screen's pixels (see pixelSnap)
    /// and a frame only as big as the stroke keeps what the iPad redraws each frame small.
    private func place(_ l: CAShapeLayer, _ path: CGPath, pad: CGFloat) {
        let b0 = path.boundingBoxOfPath.insetBy(dx: -pad, dy: -pad)
        guard !b0.isNull, !b0.isInfinite, !b0.isEmpty else { l.path = nil; return }
        let sc = max(contentScaleFactor, 1)
        let bb = CGRect(x: floor(b0.minX * sc) / sc, y: floor(b0.minY * sc) / sc,
                        width: (ceil(b0.maxX * sc) - floor(b0.minX * sc)) / sc, height: (ceil(b0.maxY * sc) - floor(b0.minY * sc)) / sc)
        l.contentsScale = contentScaleFactor
        l.frame = bb
        var m = CGAffineTransform(translationX: -bb.minX, y: -bb.minY)
        l.path = path.copy(using: &m)
    }
    /// The stroke's points as they're drawn (smoothing and thin ends for the pen, cleaned joints for the highlighter).
    private func shaped(_ s0: Stroke, finish: Bool) -> Stroke {
        var s = s0
        if s.tool == "hl" { s.pts = Geo.cleanHL(s.pts, w: s.w) }
        else if finish { let p = Settings.shared.t.pen; s.pts = Geo.finishPen(s.pts, smooth: p.smooth ?? 0, taper: p.taper == true) }
        return s
    }
    /// The shape of points [a, b) of an already-shaped stroke, in this page view's points: exactly that stretch of the
    /// outline (or centre line) the tiles draw for the whole stroke, worked out with the whole stroke around it.
    private func path(_ s: Stroke, from a: Int, to b: Int) -> CGPath? {
        let k = pageW / Ink.PW, t = CGAffineTransform(scaleX: k, y: k)
        let n = s.pts.count / 3, a = max(0, a), b = min(n, b)
        guard b > a else { return nil }
        let whole = a == 0 && b == n
        if s.tool == "hl" {
            let line = CGMutablePath()
            if whole { StrokeDraw.trace(s, line) } else { StrokeDraw.trace(s, line, range: a..<b) }
            return line.copy(using: [t])
        }
        let out = CGMutablePath()
        if n >= 3 {
            let o = whole ? StrokeDraw.outline(s) : StrokeDraw.outline(s, range: a..<b)
            out.addPath(o.body, transform: t); out.addPath(o.ends, transform: t)
        } else {
            let r = StrokeDraw.pw(s, s.pts[2]) / 2
            out.addEllipse(in: CGRect(x: s.pts[0] - r, y: s.pts[1] - r, width: r * 2, height: r * 2), transform: t)
            if n == 2 {
                let line = CGMutablePath()
                line.move(to: CGPoint(x: s.pts[0], y: s.pts[1])); line.addLine(to: CGPoint(x: s.pts[3], y: s.pts[4]))
                out.addPath(line.copy(strokingWithWidth: StrokeDraw.pw(s, s.pts[5]), lineCap: .round, lineJoin: .round, miterLimit: 10), transform: t)
            }
        }
        return out
    }
    /// Colour, width and opacity of a stroke's shapes.
    private func style(_ l: CAShapeLayer, _ s: Stroke) {
        let k = pageW / Ink.PW
        if s.tool == "hl" {
            let flat = s.cap == "flat"
            l.fillColor = nil
            l.strokeColor = UIColor(hex: s.color).cgColor
            l.lineWidth = CGFloat(s.w) * k
            l.lineCap = flat ? .butt : .round
            l.lineJoin = flat ? .miter : .round
            l.miterLimit = flat ? 2 : 10
        } else {
            l.fillColor = UIColor(hex: s.color).cgColor
            l.strokeColor = nil
        }
    }
    private func pad(_ s: Stroke) -> CGFloat { s.tool == "hl" ? CGFloat(s.w) * pageW / Ink.PW / 2 + 2 : 2 }
    private func opacity(_ s: Stroke) -> Float { s.tool == "hl" ? Float(StrokeDraw.HLA) : Float(max(0.05, min(1, s.op ?? 1))) }
    /// A group only as big as its shapes (a see-through stroke is drawn off to the side once per frame at the
    /// group's size: the page's size would be a lot of work). Its bounds start where it sits, so the shapes inside
    /// keep using the page view's coordinates.
    private func fit(_ g: CALayer) {
        var u = CGRect.null
        for l in g.sublayers ?? [] where (l as? CAShapeLayer)?.path != nil { u = u.union(l.frame) }
        if u.isNull { u = .zero }
        g.bounds = u
        g.position = CGPoint(x: u.midX, y: u.midY)
    }
    private func attach(_ l: CALayer) {
        guard let pv = superview else { return }
        if l.superlayer !== pv.layer { pv.layer.insertSublayer(l, above: layer) }
    }
    private func clearPen() {
        guard penShape.path != nil || !frozen.isEmpty else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        penShape.path = nil
        frozen.forEach { $0.removeFromSuperlayer() }; frozen = []
        CATransaction.commit()
        frozenTo = 0; frozenID = ""
    }

    /// Puts the current pen stroke (with its predicted tip) into the vector shapes, or clears them.
    func syncPen() {
        guard superview != nil else { return }
        attach(penGroup)
        if penShape.superlayer !== penGroup { penGroup.addSublayer(penShape) }
        guard let s0 = stroke, Self.vector(s0), pageW > 0, !s0.pts.isEmpty else { clearPen(); return }
        if s0.id != frozenID { clearPen(); frozenTo = 0; frozenID = s0.id }
        var s1 = s0
        // the predicted tip only when it continues from where the pen is (never a leftover from the last stroke)
        let n0 = s0.pts.count
        if predicted.count >= 3, hypot(predicted[0] - s0.pts[n0 - 3], predicted[1] - s0.pts[n0 - 2]) < 40 { s1.pts += predicted }
        let s = shaped(s1, finish: true)
        let n = s.pts.count / 3, real = n0 / 3
        CATransaction.begin(); CATransaction.setDisableActions(true)
        penGroup.opacity = opacity(s)
        // freeze the settled stretch: points well behind the pen (and never the predicted ones) can't change any more
        // (pen only: the highlighter's cleaned points don't line up one-to-one with what the Pencil sent)
        while s.tool == "pen", real - Self.freezeLag - frozenTo >= Self.freezeChunk {
            let a = frozenTo, b = frozenTo + Self.freezeChunk
            if let p = path(s, from: max(0, a - Self.freezeOverlap), to: b + Self.freezeOverlap) {
                let l = Self.makeShape(); style(l, s); place(l, p, pad: pad(s))
                penGroup.insertSublayer(l, below: penShape); frozen.append(l)
            }
            frozenTo = b
        }
        style(penShape, s)
        if let p = path(s, from: max(0, frozenTo - Self.freezeOverlap), to: n) { place(penShape, p, pad: pad(s)) } else { penShape.path = nil }
        fit(penGroup)
        CATransaction.commit()
    }

    /// A finished pen or highlighter stroke (points already final) stays on screen as shapes until `letGo`.
    func hold(_ s0: Stroke) {
        guard superview != nil, Self.vector(s0), pageW > 0, !s0.pts.isEmpty else { return }
        let s = shaped(s0, finish: false)
        CATransaction.begin(); CATransaction.setDisableActions(true)
        let g = Self.makeGroup()
        g.opacity = opacity(s)
        let n = s.pts.count / 3
        var a = 0
        // in the same stretches as while writing, so holding it costs the render server no more than writing did
        repeat {
            let b = min(n, a + 256)
            if let p = path(s, from: max(0, a - Self.freezeOverlap), to: min(n, b + Self.freezeOverlap)) {
                let l = Self.makeShape(); style(l, s); place(l, p, pad: pad(s)); g.addSublayer(l)
            }
            a = b
        } while a < n
        fit(g)
        attach(g)
        held[s.id]?.removeFromSuperlayer()
        held[s.id] = g; heldStrokes[s.id] = s0
        CATransaction.commit()
    }
    /// The tiles have these strokes now: stop holding them.
    func letGo(_ ids: Set<String>) {
        guard !held.isEmpty else { return }
        CATransaction.begin(); CATransaction.setDisableActions(true)
        for id in ids { held.removeValue(forKey: id)?.removeFromSuperlayer(); heldStrokes[id] = nil }
        CATransaction.commit()
    }
    var heldCount: Int { held.count }
    var frozenCount: Int { frozen.count }
    var lastPred: CGRect = .null          // where the previous predicted bit was drawn (page units)
    var committed: [Stroke] = []
    var objs: [PageObject] = []           // pictures / text being moved (drawn here until the tiles catch up)
    var pkg: URL?
    var lasso: [Double] = []
    var eraser: CGPoint?
    var eraserR: CGFloat = 14
    var selBox: [Double]?
    var hover: (CGPoint, CGFloat, String)?
    var marks: [TutorMark] = []
    var notes: [AIDraw] = []
    var handles: [CGPoint] = []          // shape handles on the shape, in page units
    var moveHandle: CGPoint?             // the move handle in the middle
    var handleColor = UIColor.white
    var flash: CGRect?                   // a found word, briefly highlighted
    var floating: [Stroke] = []          // Claude's ink not kept yet: drawn lifted off the paper
    var floatObjs: [PageObject] = []
    var extra: [Stroke] = []             // an add-on's clean part, shown while the pen is still down
    var lasers: [(s: Stroke, t: CFTimeInterval)] = []    // laser lines fading out (when each was finished)
    private var laserLink: CADisplayLink?
    static let laserHold = 0.7, laserFade = 0.9
    /// A finished laser line: it stays a moment, then fades away (never kept).
    func addLaser(_ s: Stroke) {
        lasers.append((s, CACurrentMediaTime()))
        if laserLink == nil {
            let l = CADisplayLink(target: self, selector: #selector(laserTick))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 15, maximum: 30, preferred: 30)
            l.add(to: .main, forMode: .common); laserLink = l
        }
        setNeedsDisplay()
    }
    @objc private func laserTick() {
        let now = CACurrentMediaTime()
        lasers.removeAll { now - $0.t > Self.laserHold + Self.laserFade }
        if lasers.isEmpty { laserLink?.invalidate(); laserLink = nil }
        setNeedsDisplay()
    }
    /// The page's width: the layer itself only covers the part of the page on screen (its frame, in page-view
    /// points), so it can always draw at full screen resolution for the zoom without holding a whole-page bitmap.
    var pageW: CGFloat = 0

    override init(frame: CGRect) {
        super.init(frame: frame); isOpaque = false; backgroundColor = .clear; isUserInteractionEnabled = false; contentMode = .topLeft
        isHidden = true      // starts parked: nothing to draw yet
    }

    // MARK: size — only as big as what it's drawing
    /// Where it may draw: the part of the page on screen plus a margin (page-view points), set by the canvas.
    /// The layer itself covers only what it's drawing right now (a word being written, a lasso, a selection box),
    /// snapped out to a grid so it grows in a few steps rather than every frame. Before, it was the whole screen
    /// at full resolution whenever anything was on it — a second screenful of memory all the time you wrote.
    var limit: CGRect = .zero
    private static let step: CGFloat = 96
    /// What it's drawing, in page-view points (nil: something without a simple box — use all of `limit`).
    private func need() -> CGRect? {
        guard pageW > 0 else { return nil }
        if !marks.isEmpty || !notes.isEmpty { return nil }
        var r = CGRect.null
        func add(_ s: Stroke) -> Bool { if s.shape == true || s.kind != nil { return false }; r = r.union(s.bounds); return true }
        if var st = stroke { if !predicted.isEmpty { st.pts += predicted }; if !add(st) { return nil } }
        for st in committed where !add(st) { return nil }
        for st in floating where !add(st) { return nil }
        for st in extra where !add(st) { return nil }
        for l in lasers { r = r.union(l.s.bounds.insetBy(dx: -6, dy: -6)) }
        for o in objs + floatObjs { r = r.union(CGRect(x: o.x, y: o.y, width: o.w, height: o.h)) }
        r = r.union(lassoRect).union(eraserRect).union(hoverRect)
        if let f = flash { r = r.union(f.insetBy(dx: -10, dy: -10)) }
        if let b = selBox, b.count == 4 { r = r.union(CGRect(x: b[0], y: b[1], width: b[2] - b[0], height: b[3] - b[1]).insetBy(dx: -40, dy: -40)) }
        for h in handles { r = r.union(CGRect(x: h.x - 20, y: h.y - 20, width: 40, height: 40)) }
        if let m = moveHandle { r = r.union(CGRect(x: m.x - 26, y: m.y - 26, width: 52, height: 52)) }
        guard !r.isNull else { return .zero }
        let k = pageW / Ink.PW
        return CGRect(x: r.minX * k, y: r.minY * k, width: r.width * k, height: r.height * k).insetBy(dx: -24, dy: -24)
    }
    private func snapped(_ r: CGRect) -> CGRect { Self.pixelSnap(r, step: Self.step, scale: contentScaleFactor, limit: limit) }
    /// Snaps to a grid of whole *pixels* at the layer's resolution, like the tiles. Snapping to whole points left the
    /// layer's picture between screen pixels whenever the zoom wasn't a round number (2.77 pixels a point), so iOS
    /// blended it across two pixels: the stroke looked soft until the tiles, which sit exactly on pixels, took over.
    static func pixelSnap(_ r: CGRect, step: CGFloat, scale sc: CGFloat, limit: CGRect) -> CGRect {
        guard sc > 0, !r.isNull, !r.isEmpty else { return .zero }
        let g = max(1, (step * sc).rounded())                       // the grid, in pixels
        func lo(_ v: CGFloat, _ q: CGFloat) -> CGFloat { floor(v * sc / q) * q / sc }
        func hi(_ v: CGFloat, _ q: CGFloat) -> CGFloat { ceil(v * sc / q) * q / sc }
        var o = CGRect(x: lo(r.minX, g), y: lo(r.minY, g), width: 0, height: 0)
        o.size = CGSize(width: hi(r.maxX, g) - o.minX, height: hi(r.maxY, g) - o.minY)
        o = o.intersection(limit)
        guard !o.isNull, !o.isEmpty else { return .zero }
        // the page's edge may fall between pixels: pull back onto whole pixels inside it
        let x0 = hi(o.minX, 1), y0 = hi(o.minY, 1), x1 = lo(o.maxX, 1), y1 = lo(o.maxY, 1)
        return x1 > x0 && y1 > y0 ? CGRect(x: x0, y: y0, width: x1 - x0, height: y1 - y0) : .zero
    }
    required init?(coder: NSCoder) { fatalError() }

    // MARK: memory — each page has one of these, sized to the whole page at the zoomed resolution
    // (hundreds of MB at high zoom). An empty one is hidden with its image freed, so only the page
    // you're actually writing on holds one; before, every page kept a full bitmap and redrew it on
    // every zoom, and iOS dropping those images showed as black flashes.
    var isEmpty: Bool {
        (stroke == nil || Self.vector(stroke!)) && committed.isEmpty && objs.isEmpty && lasso.isEmpty && eraser == nil && selBox == nil && hover == nil
            && marks.isEmpty && notes.isEmpty && handles.isEmpty && moveHandle == nil && flash == nil
            && floating.isEmpty && floatObjs.isEmpty && extra.isEmpty && lasers.isEmpty
    }
    private var parked = true
    override func setNeedsDisplay() {
        if isEmpty {
            if !parked { parked = true; isHidden = true; layer.contents = nil; frame = .zero; bitmap = nil }
            return
        }
        if parked { parked = false; isHidden = false }
        // fit what's drawn now (it can shrink here: a whole redraw is happening anyway)
        let f = need().map(snapped) ?? limit
        if frame != f { frame = f }
        invalidate(nil)
    }
    /// `r` in the layer's own coordinates. Ink that reaches past the layer grows it (and redraws it whole).
    override func setNeedsDisplay(_ r: CGRect) {
        if isEmpty || parked { setNeedsDisplay(); return }   // coming back from parked: draw it all
        let rv = r.offsetBy(dx: frame.minX, dy: frame.minY).intersection(limit)
        if rv.isNull || frame.contains(rv) { invalidate(r); return }
        frame = snapped(frame.union(rv))
        invalidate(nil)
    }

    // MARK: drawing into its own bitmap
    // Not UIKit's draw(_:): on a real iPad the in-progress ink drawn that way came out soft, while the page tiles —
    // drawn into a bitmap at exactly the screen's pixels and handed to the layer — were sharp. This draws the same
    // way as the tiles: a bitmap of exactly frame × scale pixels, repainted only where it changed.
    private var bitmap: CGContext?
    private var bitmapKey = (w: 0, h: 0, s: CGFloat(0), x: CGFloat(0), y: CGFloat(0))
    private var pending = CGRect.null          // layer points still to repaint (.infinite = all)
    private func invalidate(_ r: CGRect?) {
        pending = r.map { pending.union($0) } ?? .infinite
        setNeedsLayout()
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        render()
    }
    private func render() {
        guard !pending.isNull else { return }
        defer { pending = .null }
        guard !parked, bounds.width >= 1, bounds.height >= 1, pageW > 0 else { return }
        let sc = contentScaleFactor
        let pw = Int((bounds.width * sc).rounded(.up)), ph = Int((bounds.height * sc).rounded(.up))
        guard pw > 0, ph > 0, pw <= 8192, ph <= 8192 else { return }
        var full = pending.isInfinite
        if bitmap == nil || bitmapKey.w != pw || bitmapKey.h != ph || bitmapKey.s != sc || bitmapKey.x != frame.minX || bitmapKey.y != frame.minY {
            bitmap = CGContext(data: nil, width: pw, height: ph, bitsPerComponent: 8, bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue)
            bitmapKey = (pw, ph, sc, frame.minX, frame.minY)
            full = true
        }
        guard let ctx = bitmap else { return }
        let r = full ? bounds : pending.intersection(bounds)
        guard !r.isNull, !r.isEmpty else { return }
        ctx.saveGState()
        // UIKit-style coordinates in points, origin top-left, like draw(_:) had
        ctx.translateBy(x: 0, y: CGFloat(ph)); ctx.scaleBy(x: 1, y: -1)
        ctx.scaleBy(x: sc, y: sc)
        let px = 1 / sc
        let clip = CGRect(x: floor(r.minX / px) * px, y: floor(r.minY / px) * px, width: ceil(r.width / px + 2) * px, height: ceil(r.height / px + 2) * px)
        ctx.clip(to: clip)
        ctx.clear(clip)
        UIGraphicsPushContext(ctx)
        paint(clip)
        UIGraphicsPopContext()
        ctx.restoreGState()
        CATransaction.begin(); CATransaction.setDisableActions(true)
        layer.contentsGravity = .resize
        layer.contents = ctx.makeImage()
        CATransaction.commit()
    }
    /// The stroke in progress grew: repaint every part of it that can still change. That's not just the newest
    /// segment: smoothing and the thin end (when on) reshape the last points as you keep going, the thin start
    /// changes until the stroke is long enough, and the Pencil corrects its pressure readings a moment late.
    /// Repainting only around the newest points left older copies of those parts next to the new ones — doubled,
    /// soft edges until the pen lifted and the stroke was drawn fresh (the "blurry while drawing").
    func strokeGrew() {
        // the pen is a vector shape: nothing to repaint in the bitmap
        if let s = stroke, Self.vector(s) { return }      // setting `stroke` already updated its shapes
        guard let s = stroke, pageW > 0, bounds.width > 0 else { setNeedsDisplay(); return }
        let n = s.pts.count / 3
        guard n > 0 else { return }
        var r = CGRect.null
        var j = n <= 48 ? 0 : n - 24
        while j < n { r = r.union(CGRect(x: s.pts[j * 3], y: s.pts[j * 3 + 1], width: 0, height: 0)); j += 1 }
        var now = CGRect.null
        if predicted.count >= 2 {
            now = CGRect(x: s.pts[(n - 1) * 3], y: s.pts[(n - 1) * 3 + 1], width: 0, height: 0)
            var q = 0; while q + 1 < predicted.count { now = now.union(CGRect(x: predicted[q], y: predicted[q + 1], width: 0, height: 0)); q += 3 }
        }
        r = r.union(now).union(lastPred); lastPred = now
        let k = pageW / Ink.PW
        let w = max(CGFloat(s.tool == "hl" ? s.w + 10 : s.w * 2.4) * k + 8, 16)
        setNeedsDisplay(CGRect(x: r.minX * k - w, y: r.minY * k - w, width: r.width * k + w * 2, height: r.height * k + w * 2).offsetBy(dx: -frame.minX, dy: -frame.minY))
    }

    /// Repaint just this part (in page units): the hover dot, eraser ring and lasso only touch a small area.
    func dirty(_ r: CGRect) {
        guard !r.isNull, !r.isInfinite, pageW > 0, bounds.width > 0 else { setNeedsDisplay(); return }
        let k = pageW / Ink.PW
        setNeedsDisplay(CGRect(x: r.minX * k - frame.minX, y: r.minY * k - frame.minY, width: r.width * k, height: r.height * k).insetBy(dx: -4, dy: -4))
    }
    var hoverRect: CGRect { hover.map { CGRect(x: $0.0.x - $0.1 - 3, y: $0.0.y - $0.1 - 3, width: $0.1 * 2 + 6, height: $0.1 * 2 + 6) } ?? .null }
    var eraserRect: CGRect { eraser.map { CGRect(x: $0.x - eraserR - 4, y: $0.y - eraserR - 4, width: eraserR * 2 + 8, height: eraserR * 2 + 8) } ?? .null }
    var lassoRect: CGRect {
        guard lasso.count >= 2 else { return .null }
        var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
        var j = 0; while j + 1 < lasso.count { x0 = min(x0, lasso[j]); x1 = max(x1, lasso[j]); y0 = min(y0, lasso[j + 1]); y1 = max(y1, lasso[j + 1]); j += 2 }
        return CGRect(x: x0 - 6, y: y0 - 6, width: x1 - x0 + 12, height: y1 - y0 + 12)
    }

    private func paint(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext(), bounds.width > 0, pageW > 0 else { return }
        let et = Energy.begin(); defer { Energy.end("Live ink", et) }
        let pt0 = CACurrentMediaTime(); defer { InkStats.shared.add(.paint, CACurrentMediaTime() - pt0, px: rect.width * rect.height * contentScaleFactor * contentScaleFactor) }
        let k = pageW / Ink.PW
        ctx.translateBy(x: -frame.minX, y: -frame.minY)     // the layer starts where the visible part of the page starts
        ctx.scaleBy(x: k, y: k)
        let dev = k * contentScaleFactor
        if !floating.isEmpty || !floatObjs.isEmpty {
            // a soft shadow lifts it off the page, like a sheet of tracing paper on top
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2.5), blur: 5, color: UIColor(red: 0.35, green: 0.1, blue: 0.75, alpha: 0.35).cgColor)
            ctx.beginTransparencyLayer(auxiliaryInfo: nil)
            if let pkg, !floatObjs.isEmpty { ObjectDraw.draw(floatObjs, pkg: pkg, ctx: ctx) }
            for s in floating { drawOne(s, ctx, dev) }
            ctx.endTransparencyLayer()
            ctx.restoreGState()
        }
        // what's being repainted (page units): strokes nowhere near it aren't drawn at all
        let clip = ctx.boundingBoxOfClipPath
        func near(_ s: Stroke) -> Bool { s.tool == "marker" || s.bounds.insetBy(dx: -CGFloat(s.w) - 6, dy: -CGFloat(s.w) - 6).intersects(clip) }
        for s in extra where near(s) { drawOne(s, ctx, dev) }
        if !marks.isEmpty || !notes.isEmpty { MarkDraw.draw(marks: marks, notes: notes, ctx: ctx, k: dev) }
        if let f = flash {
            ctx.setFillColor(UIColor.systemYellow.withAlphaComponent(0.32).cgColor)
            ctx.addPath(UIBezierPath(roundedRect: f.insetBy(dx: -6, dy: -5), cornerRadius: 6).cgPath); ctx.fillPath()
        }
        if let pkg, !objs.isEmpty { ObjectDraw.draw(objs, pkg: pkg, ctx: ctx) }
        for s in committed where near(s) { drawOne(s, ctx, dev) }
        if !lasers.isEmpty {
            let now = CACurrentMediaTime()
            for l in lasers { let age = now - l.t; TapeDraw.laser(l.s, ctx: ctx, alpha: CGFloat(age < Self.laserHold ? 1 : max(0, 1 - (age - Self.laserHold) / Self.laserFade))) }
        }
        if var s = stroke {
            if !predicted.isEmpty { s.pts += predicted }
            if s.tool == "tape" { s.pts = TapeDraw.straight(s.pts) }
            if Self.vector(s) {
                // the vector shape shows it (kept in step here too, e.g. after a zoom)
                syncPen()
            } else {
                if s.tool == "pen", s.kind == nil { let p = Settings.shared.t.pen; s.pts = Geo.finishPen(s.pts, smooth: p.smooth ?? 0, taper: p.taper == true) }
                for part in LiveSlice.parts(s, in: clip) { drawOne(part, ctx, dev) }
            }
        }
        if lasso.count >= 4 {
            let p = CGMutablePath(); p.move(to: CGPoint(x: lasso[0], y: lasso[1]))
            var j = 2; while j < lasso.count { p.addLine(to: CGPoint(x: lasso[j], y: lasso[j + 1])); j += 2 }
            p.closeSubpath()
            ctx.addPath(p); ctx.setFillColor(UIColor(red: 10/255, green: 132/255, blue: 1, alpha: 0.08).cgColor); ctx.fillPath()
            ctx.addPath(p); ctx.setStrokeColor(UIColor(hex: "#0a84ff").cgColor); ctx.setLineWidth(1.5 / k); ctx.setLineDash(phase: 0, lengths: [6 / k, 5 / k]); ctx.strokePath()
            ctx.setLineDash(phase: 0, lengths: [])
        }
        if let e = eraser {
            let r = CGRect(x: e.x - eraserR, y: e.y - eraserR, width: eraserR * 2, height: eraserR * 2)
            ctx.setFillColor(UIColor(red: 120/255, green: 120/255, blue: 128/255, alpha: 0.18).cgColor); ctx.fillEllipse(in: r)
            ctx.setStrokeColor(UIColor(red: 60/255, green: 60/255, blue: 67/255, alpha: 0.6).cgColor); ctx.setLineWidth(2.4 / k); ctx.strokeEllipse(in: r)
        }
        if let b = selBox {
            let pad = 8 / k
            let r = CGRect(x: b[0] - pad, y: b[1] - pad, width: b[2] - b[0] + pad * 2, height: b[3] - b[1] + pad * 2)
            let path = UIBezierPath(roundedRect: r, cornerRadius: 6 / k)
            ctx.setFillColor(UIColor(red: 10/255, green: 132/255, blue: 1, alpha: 0.06).cgColor); ctx.addPath(path.cgPath); ctx.fillPath()
            ctx.setStrokeColor(UIColor(hex: "#0a84ff").cgColor); ctx.setLineWidth(1.5 / k); ctx.setLineDash(phase: 0, lengths: [5 / k, 4 / k])
            ctx.addPath(path.cgPath); ctx.strokePath(); ctx.setLineDash(phase: 0, lengths: [])
            // resize handle, offset out past the corner (prototype .hd); can be turned off in Settings
            if Settings.shared.t.dotsOn("select") {
            let hc = CGPoint(x: r.maxX + 10 / k, y: r.maxY + 10 / k), hr = 7.5 / k
            ctx.setFillColor(UIColor(hex: "#1c1c1f").cgColor); ctx.fillEllipse(in: CGRect(x: hc.x - hr, y: hc.y - hr, width: hr * 2, height: hr * 2))
            ctx.setStrokeColor(UIColor(hex: "#0a84ff").cgColor); ctx.setLineWidth(2 / k); ctx.strokeEllipse(in: CGRect(x: hc.x - hr, y: hc.y - hr, width: hr * 2, height: hr * 2))
            }
        }
        // handles: white dots with a blue centre, sitting right on the shape
        for h in handles {
            let r = 7 / k
            let c = CGRect(x: h.x - r, y: h.y - r, width: r * 2, height: r * 2)
            ctx.setShadow(offset: CGSize(width: 0, height: 1 / k), blur: 3 / k, color: UIColor(white: 0, alpha: 0.35).cgColor)
            ctx.setFillColor(UIColor.white.cgColor); ctx.fillEllipse(in: c)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            ctx.setFillColor(UIColor.systemBlue.cgColor); ctx.fillEllipse(in: c.insetBy(dx: r * 0.42, dy: r * 0.42))
        }
        if let m = moveHandle {
            let r = 13 / k
            let c = CGRect(x: m.x - r, y: m.y - r, width: r * 2, height: r * 2)
            ctx.setShadow(offset: CGSize(width: 0, height: 1 / k), blur: 4 / k, color: UIColor(white: 0, alpha: 0.35).cgColor)
            ctx.setFillColor(UIColor.white.withAlphaComponent(0.92).cgColor); ctx.fillEllipse(in: c)
            ctx.setShadow(offset: .zero, blur: 0, color: nil)
            // four-way arrows
            ctx.setStrokeColor(UIColor.systemBlue.cgColor); ctx.setLineWidth(1.8 / k); ctx.setLineCap(.round); ctx.setLineJoin(.round)
            let a = 7.5 / k, hd = 2.6 / k
            for (dx, dy) in [(1.0, 0.0), (-1.0, 0.0), (0.0, 1.0), (0.0, -1.0)] {
                let tip = CGPoint(x: m.x + dx * a, y: m.y + dy * a)
                ctx.move(to: m); ctx.addLine(to: tip)
                ctx.move(to: CGPoint(x: tip.x - dx * hd - dy * hd, y: tip.y - dy * hd - dx * hd)); ctx.addLine(to: tip)
                ctx.addLine(to: CGPoint(x: tip.x - dx * hd + dy * hd, y: tip.y - dy * hd + dx * hd))
            }
            ctx.strokePath()
        }
        if let hv = hover {
            let (p, r, c) = hv
            ctx.setStrokeColor(UIColor(hex: c).withAlphaComponent(0.8).cgColor); ctx.setLineWidth(1 / k)
            ctx.strokeEllipse(in: CGRect(x: p.x - r, y: p.y - r, width: r * 2, height: r * 2))
        }
    }

    private func drawOne(_ s: Stroke, _ ctx: CGContext, _ dev: CGFloat) {
        if s.tool == "marker", let pv = superview, pageW > 0 {
            // beside the page on a dark screen, dark marker ink shows light (the same as once it's kept)
            MarkerDraw.drawBeside(s, ctx: ctx, page: CGRect(x: 0, y: 0, width: Ink.PW, height: pv.bounds.height * Ink.PW / pageW), dark: Settings.shared.dark)
            return
        }
        if s.tool == "hl" { ctx.saveGState(); ctx.setAlpha(StrokeDraw.HLA); StrokeDraw.draw(s, ctx: ctx, k: dev); ctx.restoreGState() }
        else { StrokeDraw.draw(s, ctx: ctx, k: dev) }
    }
}

/// Keep or remove a group of Claude's floating marks.
final class FloatChip: UIView {
    var batch = ""
    var onKeep: (() -> Void)?, onRemove: (() -> Void)?
    private let label = UILabel(), keep = UIButton(type: .system), remove = UIButton(type: .system)
    private let bg = UIVisualEffectView(effect: UIGlass.make())
    override init(frame: CGRect) {
        super.init(frame: frame)
        bg.isUserInteractionEnabled = false
        addSubview(bg)
        label.font = .systemFont(ofSize: 12, weight: .semibold); label.textColor = UIColor(hex: "#7b3fe4")
        var kc = UIButton.Configuration.plain(); kc.title = "Keep"; kc.image = UIImage(systemName: "checkmark"); kc.imagePadding = 3
        kc.contentInsets = .init(top: 4, leading: 8, bottom: 4, trailing: 8); kc.baseForegroundColor = .systemBlue
        kc.titleTextAttributesTransformer = .init { var a = $0; a.font = .systemFont(ofSize: 13, weight: .bold); return a }
        kc.preferredSymbolConfigurationForImage = .init(pointSize: 11, weight: .bold)
        keep.configuration = kc
        var rc = UIButton.Configuration.plain(); rc.image = UIImage(systemName: "xmark"); rc.contentInsets = .init(top: 4, leading: 8, bottom: 4, trailing: 8)
        rc.baseForegroundColor = .secondaryLabel; rc.preferredSymbolConfigurationForImage = .init(pointSize: 11, weight: .bold)
        remove.configuration = rc
        keep.addAction(UIAction { [weak self] _ in self?.onKeep?() }, for: .touchUpInside)
        remove.addAction(UIAction { [weak self] _ in self?.onRemove?() }, for: .touchUpInside)
        keep.accessibilityLabel = "Keep on the page"; remove.accessibilityLabel = "Remove"
        addSubview(label); addSubview(keep); addSubview(remove)
    }
    required init?(coder: NSCoder) { fatalError() }
    func set(_ id: String) {
        batch = id
        label.text = "✦ " + (id.split(separator: ":").first.map(String.init) ?? "AI")
        setNeedsLayout()
    }
    override var intrinsicContentSize: CGSize {
        let l = label.intrinsicContentSize.width, k = keep.intrinsicContentSize.width, r = remove.intrinsicContentSize.width
        return CGSize(width: 12 + l + 4 + k + r + 2, height: 32)
    }
    override func layoutSubviews() {
        super.layoutSubviews()
        bg.frame = bounds; bg.layer.cornerRadius = bounds.height / 2; bg.clipsToBounds = true; UIGlass.style(bg)
        let l = label.intrinsicContentSize.width, k = keep.intrinsicContentSize.width, r = remove.intrinsicContentSize.width
        label.frame = CGRect(x: 12, y: 0, width: l, height: bounds.height)
        keep.frame = CGRect(x: 12 + l + 4, y: 0, width: k, height: bounds.height)
        remove.frame = CGRect(x: 12 + l + 4 + k, y: 0, width: r, height: bounds.height)
    }
}

/// A comment marker in the page margin. Lives inside the page so it scrolls and zooms with the ink, with a 44pt tap area.
final class PinButton: UIControl {
    var cid = ""
    private let bubble = UIView(), icon = UIImageView(), dot = UIView()
    init() {
        super.init(frame: CGRect(x: 0, y: 0, width: 44, height: 44))
        bubble.frame = CGRect(x: 7, y: 8, width: 30, height: 28); bubble.isUserInteractionEnabled = false
        bubble.layer.cornerRadius = 9; bubble.layer.maskedCorners = [.layerMinXMinYCorner, .layerMaxXMinYCorner, .layerMaxXMaxYCorner]
        bubble.layer.borderColor = UIColor.white.withAlphaComponent(0.75).cgColor; bubble.layer.borderWidth = 1.5
        bubble.layer.shadowColor = UIColor.black.cgColor; bubble.layer.shadowOpacity = 0.28; bubble.layer.shadowRadius = 4; bubble.layer.shadowOffset = CGSize(width: 0, height: 2)
        icon.image = UIImage(systemName: "text.bubble", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
        icon.tintColor = UIColor(hex: "#1d1d1f"); icon.contentMode = .center; icon.frame = bubble.bounds
        bubble.addSubview(icon)
        dot.frame = CGRect(x: 31, y: 5, width: 9, height: 9); dot.layer.cornerRadius = 4.5; dot.backgroundColor = UIColor(hex: "#1d1d1f")
        dot.layer.borderColor = UIColor.white.cgColor; dot.layer.borderWidth = 1.5; dot.isUserInteractionEnabled = false
        addSubview(bubble); addSubview(dot)
    }
    required init?(coder: NSCoder) { fatalError() }
    func set(_ color: String, ink: Bool) { bubble.backgroundColor = UIColor(hex: color); dot.isHidden = !ink }
    override var isHighlighted: Bool { didSet { bubble.alpha = isHighlighted ? 0.6 : 1 } }
}

final class PageView: UIView {
    let index: Int
    let tiles: PageTiles
    let live = LiveLayer(frame: .zero)
    var dragSnap: UIImageView?              // a selection being slid, as one picture
    var dragSnapAt: CGPoint = .zero
    // what's being dragged right now (drawn on the live layer, hidden from the tiles)
    var dragIDs = Set<String>(), dragObjIDs = Set<String>(), dragGen = 0
    // live copies waiting for the tiles to show the real thing
    private var waiting: [(v: Int, ids: Set<String>, objs: Set<String>)] = []
    private var drawn = 0
    private var flush: DispatchWorkItem?
    /// Removes live copies once the tiles have drawn them (no blink on slow pages), with a safety timeout.
    func handOff(_ ids: Set<String>, objs: Set<String> = []) {
        guard !ids.isEmpty || !objs.isEmpty else { return }
        waiting.append((tiles.version, ids, objs))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.9) { [weak self] in self?.release(upTo: Int.max) }
    }
    private func tilesDrew(_ v: Int) {
        drawn = max(drawn, v)
        // wait until the tiles go quiet (a stroke can span several tiles)
        flush?.cancel()
        let w = DispatchWorkItem { [weak self] in guard let self else { return }; self.release(upTo: self.drawn) }
        flush = w
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.05, execute: w)
    }
    private func release(upTo v: Int) {
        let done = waiting.filter { $0.v <= v }
        guard !done.isEmpty else { return }
        waiting.removeAll { $0.v <= v }
        let ids = done.reduce(into: Set<String>()) { $0.formUnion($1.ids) }.subtracting(dragIDs)
        let os = done.reduce(into: Set<String>()) { $0.formUnion($1.objs) }.subtracting(dragObjIDs)
        live.committed.removeAll { ids.contains($0.id) }; live.objs.removeAll { os.contains($0.id) }; live.letGo(ids)
        live.setNeedsDisplay()
    }
    /// The part of this page the live layer covers (page-view points): what's on screen plus a margin.
    var liveArea: CGRect = .zero
    /// A small picture of the page under the tiles (only while the page is on screen).
    let under = UIImageView()
    var underKey = ""
    /// The page's writing room, in the canvas's coordinates: where off-page marker ink beside it goes.
    var reach: CGRect = .zero
    var reachLocal: CGRect { reach == .zero ? bounds : CGRect(x: reach.minX - frame.minX, y: reach.minY - frame.minY, width: reach.width, height: reach.height) }
    /// Tiles for the writing room: only made while the page has marker ink off its edges.
    private(set) var outside: PageTiles?
    /// Makes, updates or drops the writing-room tiles after the page changed.
    /// Returns true when the tiles were just made (they then need `updateTiles` to be shown at all).
    @discardableResult func syncOutside(rect: [Double]? = nil) -> Bool {
        let page = CGRect(x: 0, y: 0, width: Ink.PW, height: CGFloat(tiles.snap.page.height))
        let need = tiles.snap.page.strokes.contains { $0.tool == "marker" && !page.contains($0.bounds) }
        if !need { if let o = outside { o.purge(); o.removeFromSuperview(); outside = nil }; return false }
        let o: PageTiles, made = outside == nil
        if let have = outside { o = have } else {
            o = PageTiles(snap: tiles.snap, pkg: tiles.pkg, pdf: nil)
            insertSubview(o, at: 0)
            outside = o
            layoutOutside()
        }
        o.snap = tiles.snap
        if o.dark != Settings.shared.dark { o.dark = Settings.shared.dark; o.setNeedsDisplay(); return made }
        if let r = rect, bounds.width > 0 {
            let k = bounds.width / Ink.PW
            o.setNeedsDisplay(CGRect(x: r[0] * k - o.frame.minX, y: r[1] * k - o.frame.minY, width: (r[2] - r[0]) * k, height: (r[3] - r[1]) * k).insetBy(dx: -12, dy: -12))
        } else { o.setNeedsDisplay() }
        return made
    }
    private func layoutOutside() {
        guard let o = outside else { return }
        let f = reachLocal
        if o.frame != f { o.frame = f; o.resized() }
        o.shift = f.origin
        o.skip = bounds.offsetBy(dx: -f.minX, dy: -f.minY)
    }
    let num = UILabel()
    let pins = UIView()
    var onPin: ((String) -> Void)?
    /// Places comment pins in page coordinates (the page scales them with zoom; they keep a fixed on-screen size).
    func setPins(_ list: [(String, CGFloat, String, Bool)], zoom: CGFloat) {
        let have = pins.subviews.compactMap { $0 as? PinButton }
        for (j, item) in list.enumerated() {
            let b: PinButton
            if j < have.count { b = have[j] } else {
                b = PinButton(); pins.addSubview(b)
                b.addAction(UIAction { [weak self, weak b] _ in if let id = b?.cid { self?.onPin?(id) } }, for: .touchUpInside)
            }
            b.cid = item.0; b.set(item.2, ink: item.3)
            let s = 1 / max(zoom, 0.01)
            b.transform = CGAffineTransform(scaleX: s, y: s)
            b.center = CGPoint(x: bounds.width - 21 * s, y: item.1 + 14 * s)
        }
        for b in have.dropFirst(list.count) { b.removeFromSuperview() }
    }
    let chips = UIView()
    var onFloat: ((String, Bool) -> Void)?        // batch id, keep (true) or remove (false)
    /// A small "✦ Claude  Keep  ✕" capsule at the top right of each group of Claude's floating marks.
    func setFloatChips(_ groups: [(String, [Double])], zoom: CGFloat) {
        let have = chips.subviews.compactMap { $0 as? FloatChip }
        let s = 1 / max(zoom, 0.01)
        let k = bounds.width / Ink.PW
        for (j, g) in groups.enumerated() {
            let c: FloatChip
            if j < have.count { c = have[j] } else {
                c = FloatChip(); chips.addSubview(c)
                c.onKeep = { [weak self, weak c] in if let id = c?.batch { self?.onFloat?(id, true) } }
                c.onRemove = { [weak self, weak c] in if let id = c?.batch { self?.onFloat?(id, false) } }
            }
            c.set(g.0)
            c.transform = .identity
            c.bounds = CGRect(origin: .zero, size: c.intrinsicContentSize)
            c.transform = CGAffineTransform(scaleX: s, y: s)
            let w = c.bounds.width * s, h = c.bounds.height * s
            let x = min(max(CGFloat(g.1[2]) * k - w / 2, w / 2 + 4), bounds.width - w / 2 - 4)
            let y = max(CGFloat(g.1[1]) * k - h / 2 - 6 * s, h / 2 + 2)
            c.center = CGPoint(x: x, y: y)
        }
        for c in have.dropFirst(groups.count) { c.removeFromSuperview() }
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        for c in chips.subviews.reversed() where c.frame.contains(point) { return c.hitTest(convert(point, to: c), with: event) ?? c }
        for b in pins.subviews.reversed() where b.frame.contains(point) { return b }
        return super.hitTest(point, with: event)
    }
    init(index: Int, tiles: PageTiles) {
        self.index = index; self.tiles = tiles
        super.init(frame: .zero)
        tiles.onDrawn = { [weak self] v in self?.tilesDrew(v) }
        addSubview(under); addSubview(tiles); addSubview(live); addSubview(num); addSubview(pins); addSubview(chips)
        // paper under everything: a tile iOS hasn't drawn yet (opening the app, fast scrolling, low memory)
        // shows as paper, and the small picture of the page fills it in until the sharp tiles arrive
        backgroundColor = .white
        under.contentMode = .scaleToFill; under.isUserInteractionEnabled = false
        layer.cornerRadius = 3
        layer.shadowColor = UIColor.black.cgColor; layer.shadowOpacity = Settings.shared.t.pageShadow ? 0.35 : 0; layer.shadowRadius = 20; layer.shadowOffset = CGSize(width: 0, height: 14)
        // (no rounded clip on the tiles: a 3 pt corner is invisible, but clipping forced an extra
        // off-screen drawing pass for every page on every scroll frame)
        num.font = .systemFont(ofSize: 11); num.textColor = UIColor(hex: "#8e9196"); num.text = "\(index + 1)"
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        // a new page size (split view, rail, comment margin) needs fresh tiles, not the old ones stretched
        let resized = tiles.bounds.size != bounds.size
        tiles.frame = bounds; under.frame = bounds; pins.frame = bounds; chips.frame = bounds
        tiles.drawWidth = bounds.width
        live.pageW = bounds.width
        let a = liveArea.intersection(reachLocal)
        if live.limit != (a.isNull ? .zero : a) { live.limit = a.isNull ? .zero : a; live.setNeedsDisplay() }
        layoutOutside()
        if resized { tiles.resized(); live.setNeedsDisplay() }
        num.sizeToFit(); num.frame.origin = CGPoint(x: 8, y: bounds.height - 8 - num.bounds.height)
        layer.shadowPath = UIBezierPath(roundedRect: bounds, cornerRadius: 3).cgPath
        layoutCard(); layoutMagBox(); layoutFrames()
    }

    // MARK: whiteboard frames
    var frameViews: [String: FrameView] = [:]
    func showFrames(_ fs: [BoardFrame], selected: String?, select: @escaping (String) -> Void, change: @escaping (BoardFrame, Bool) -> Void) {
        let ids = Set(fs.map(\.id))
        for (id, v) in frameViews where !ids.contains(id) { v.removeFromSuperview(); frameViews[id] = nil }
        for (n, f) in fs.enumerated() {
            let v = frameViews[f.id] ?? { let v = FrameView(); addSubview(v); frameViews[f.id] = v; return v }()
            v.frameData = f; v.number = n + 1; v.selected = f.id == selected
            v.onSelect = select; v.onChange = change
            bringSubviewToFront(v)
        }
        layoutFrames()
    }
    func moveFrame(_ f: BoardFrame) { frameViews[f.id]?.frameData = f; layoutFrames() }
    private func layoutFrames() {
        guard bounds.width > 0 else { return }
        let k = bounds.width / Ink.PW
        for v in frameViews.values { let f = v.frameData; v.frame = CGRect(x: f.x * k, y: f.y * k, width: f.w * k, height: f.h * k) }
    }

    // MARK: magnifier box
    var magBox: MagBox?
    var magRect: [Double] = []
    func showMagBox(_ r: [Double], drag: @escaping (Double, Double, Bool) -> Void) {
        if magBox == nil { let b = MagBox(); addSubview(b); magBox = b }
        magRect = r; magBox?.onDrag = drag
        bringSubviewToFront(magBox!)
        layoutMagBox()
    }
    func hideMagBox() { magBox?.removeFromSuperview(); magBox = nil }
    private func layoutMagBox() {
        guard let b = magBox, magRect.count == 4, bounds.width > 0 else { return }
        let k = bounds.width / Ink.PW
        b.frame = CGRect(x: CGFloat(magRect[0]) * k, y: CGFloat(magRect[1]) * k, width: CGFloat(magRect[2] - magRect[0]) * k, height: CGFloat(magRect[3] - magRect[1]) * k)
    }

    // MARK: step-by-step reveal card
    var card: RevealCard?
    func showCard(at y: Double, next: @escaping () -> Void, moved: @escaping (Double) -> Void, close: @escaping () -> Void) {
        if card == nil {
            let c = RevealCard()
            addSubview(c); card = c
        }
        card?.y = y; card?.onNext = next; card?.onMove = moved; card?.onClose = close
        bringSubviewToFront(card!)
        UIView.animate(withDuration: 0.22, delay: 0, options: [.curveEaseOut, .allowUserInteraction]) { self.layoutCard() }
    }
    func hideCard() { card?.removeFromSuperview(); card = nil }
    private func layoutCard() {
        guard let c = card, bounds.width > 0 else { return }
        let top = min(bounds.height, CGFloat(c.y) * bounds.width / Ink.PW)
        c.frame = CGRect(x: 0, y: top, width: bounds.width, height: max(0, bounds.height - top))
    }
}

/// One page of a whiteboard's export, placed on the board: drag it to move it, drag its corner to size it (it
/// keeps its paper's shape), tap it to pick it.
final class FrameView: UIView {
    var frameData = BoardFrame(x: 0, y: 0, w: 100)
    var number = 1 { didSet { label.text = "Page \(number)" } }
    var selected = false { didSet { line.strokeColor = (selected ? UIColor.systemBlue : UIColor.systemGray).cgColor; line.lineWidth = selected ? 2 : 1.2; grip.isHidden = !selected } }
    var onSelect: ((String) -> Void)?, onChange: ((BoardFrame, Bool) -> Void)?
    private let line = CAShapeLayer(), label = UILabel(), grip = UIView()
    private var start: (CGPoint, BoardFrame, Bool)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.systemBlue.withAlphaComponent(0.04)
        line.fillColor = nil; line.lineDashPattern = [6, 4]; layer.addSublayer(line)
        label.font = .systemFont(ofSize: 12, weight: .semibold); label.textColor = .systemBlue
        grip.backgroundColor = .systemBlue; grip.layer.cornerRadius = 7; grip.isHidden = true
        addSubview(label); addSubview(grip)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped)); tap.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged)); pan.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
        addGestureRecognizer(tap); addGestureRecognizer(pan)
        selected = false
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        line.frame = bounds; line.path = UIBezierPath(rect: bounds).cgPath
        label.sizeToFit(); label.frame.origin = CGPoint(x: 6, y: -label.bounds.height - 3)
        grip.frame = CGRect(x: bounds.width - 7, y: bounds.height - 7, width: 14, height: 14)
    }
    override func point(inside p: CGPoint, with e: UIEvent?) -> Bool { bounds.insetBy(dx: -14, dy: -14).contains(p) }
    @objc private func tapped() { onSelect?(frameData.id) }
    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        guard let pv = superview, pv.bounds.width > 0 else { return }
        let k = Double(Ink.PW / pv.bounds.width), p = g.location(in: pv)
        switch g.state {
        case .began:
            let local = g.location(in: self)
            start = (p, frameData, selected && local.x > bounds.width - 30 && local.y > bounds.height - 30)
            if !selected { onSelect?(frameData.id) }
        case .changed, .ended:
            guard let (p0, f0, corner) = start else { return }
            var f = f0
            let dx = Double(p.x - p0.x) * k, dy = Double(p.y - p0.y) * k
            if corner { f.w = max(40, f0.w + max(dx, dy * f0.paper.w / f0.paper.h)) } else { f.x = f0.x + dx; f.y = f0.y + dy }
            onChange?(f, g.state == .ended)
            if g.state == .ended { start = nil }
        default: start = nil
        }
    }
}

/// The magnifier's box on the page: where the panel's writing lands. Drag it (with a finger) to move it.
final class MagBox: UIView {
    var onDrag: ((Double, Double, Bool) -> Void)?
    private let line = CAShapeLayer()
    private var last: CGPoint?
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor.systemBlue.withAlphaComponent(0.05)
        line.strokeColor = UIColor.systemBlue.cgColor; line.fillColor = nil; line.lineWidth = 1.5; line.lineDashPattern = [5, 4]
        layer.addSublayer(line)
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged)); pan.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
        addGestureRecognizer(pan)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() { super.layoutSubviews(); line.frame = bounds; line.path = UIBezierPath(roundedRect: bounds, cornerRadius: 3).cgPath }
    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        guard let pv = superview, pv.bounds.width > 0 else { return }
        let k = Double(Ink.PW / pv.bounds.width), p = g.location(in: pv)
        switch g.state {
        case .began: last = p
        case .changed: if let l = last { onDrag?(Double(p.x - l.x) * k, Double(p.y - l.y) * k, false); last = p }
        case .ended, .cancelled: onDrag?(0, 0, true); last = nil
        default: break
        }
    }
}

/// A sheet over the rest of the page: tap it for the next step (it slides down to the next gap between lines of
/// writing), drag its top edge to move it, × to take it away. Only on screen: never saved or exported.
final class RevealCard: UIView {
    var y: Double = 0
    var onNext: (() -> Void)?, onMove: ((Double) -> Void)?, onClose: (() -> Void)?
    private let label = UILabel(), grip = UIView(), close = UIButton(type: .system)
    private var dragFrom: (CGFloat, Double)?
    override init(frame: CGRect) {
        super.init(frame: frame)
        backgroundColor = UIColor(red: 0.95, green: 0.94, blue: 0.9, alpha: 1)
        layer.shadowColor = UIColor.black.cgColor; layer.shadowOpacity = 0.22; layer.shadowRadius = 6; layer.shadowOffset = CGSize(width: 0, height: -2)
        grip.backgroundColor = UIColor(white: 0.55, alpha: 0.6); grip.layer.cornerRadius = 2.5
        label.text = "Tap for the next step"; label.font = .systemFont(ofSize: 13, weight: .medium); label.textColor = UIColor(white: 0.4, alpha: 1)
        close.setImage(UIImage(systemName: "xmark.circle.fill"), for: .normal); close.tintColor = UIColor(white: 0.5, alpha: 1)
        close.addAction(UIAction { [weak self] _ in self?.onClose?() }, for: .touchUpInside)
        [grip, label, close].forEach(addSubview)
        let tap = UITapGestureRecognizer(target: self, action: #selector(tapped)); tap.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
        let pan = UIPanGestureRecognizer(target: self, action: #selector(dragged)); pan.allowedTouchTypes = [UITouch.TouchType.direct.rawValue as NSNumber]
        addGestureRecognizer(tap); addGestureRecognizer(pan)
    }
    required init?(coder: NSCoder) { fatalError() }
    override func layoutSubviews() {
        super.layoutSubviews()
        grip.frame = CGRect(x: bounds.midX - 22, y: 7, width: 44, height: 5)
        label.sizeToFit(); label.center = CGPoint(x: bounds.midX, y: 26)
        close.frame = CGRect(x: bounds.width - 40, y: 4, width: 36, height: 36)
        layer.shadowPath = UIBezierPath(rect: CGRect(x: 0, y: 0, width: bounds.width, height: 8)).cgPath
    }
    @objc private func tapped() { onNext?() }
    @objc private func dragged(_ g: UIPanGestureRecognizer) {
        guard let pv = superview, pv.bounds.width > 0 else { return }
        let k = Double(Ink.PW / pv.bounds.width)
        switch g.state {
        case .began: dragFrom = (g.location(in: pv).y, y)
        case .changed: if let d = dragFrom { y = max(0, d.1 + Double(g.location(in: pv).y - d.0) * k); (pv as? PageView)?.setNeedsLayout() }
        case .ended, .cancelled: dragFrom = nil; onMove?(y)
        default: break
        }
    }
}

/// Recognises Apple Pencil (and finger, when finger drawing is on) for ink, lasso and eraser.
final class InkGesture: UIGestureRecognizer {
    weak var canvas: CanvasView?
    var touch: UITouch?
    override func touchesBegan(_ touches: Set<UITouch>, with event: UIEvent) {
        // a second finger while a finger drags (a selection, or drawing with a finger): it's a two-finger gesture —
        // the drag ends where it is, so a two-finger hold on a selection can duplicate it, a two-finger tap undo, etc.
        // (a line a finger had only just started isn't ink: it left a dot at every pinch, and a two-finger Undo undid that dot)
        if let held = touch, held.type == .direct, touches.contains(where: { $0.type == .direct && $0 != held }) {
            canvas?.inkEnded(held, event, cancelled: canvas?.justStarted == true)
            canvas?.writing(false)
            touch = nil
            state = .ended
            return
        }
        // the Pencil lands while a finger (or the palm) is drawing: the Pencil writes, what the hand drew goes
        if let held = touch, held.type == .direct, let c = canvas, let p = touches.first(where: { $0.type == .pencil }), c.accepts(p) {
            c.inkEnded(held, event, cancelled: true)
            touch = p
            Awake.shared.pencil(); if Settings.shared.t.hz120 { c.writing(true) }
            state = .changed
            c.inkBegan(p, event)
            return
        }
        guard touch == nil, let t = touches.first, touches.count == 1, let c = canvas, c.accepts(t) else {
            for t in touches where t != touch { ignore(t, for: event) }
            return
        }
        touch = t
        if t.type == .pencil { Awake.shared.pencil(); if Settings.shared.t.hz120 { c.writing(true) } }
        canvas?.clearHover()
        state = .began
        c.inkBegan(t, event)
    }
    override func touchesMoved(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = touch, touches.contains(t) else { return }
        state = .changed
        canvas?.inkMoved(t, event)
    }
    override func touchesEnded(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = touch, touches.contains(t) else { return }
        canvas?.inkEnded(t, event, cancelled: false)
        canvas?.writing(false)
        touch = nil
        state = .ended
    }
    override func touchesCancelled(_ touches: Set<UITouch>, with event: UIEvent) {
        guard let t = touch, touches.contains(t) else { return }
        canvas?.inkEnded(t, event, cancelled: true)
        canvas?.writing(false)
        touch = nil
        state = .cancelled
    }
    override func touchesEstimatedPropertiesUpdated(_ touches: Set<UITouch>) { canvas?.estimatedUpdate(touches) }
    override func reset() {
        // switched off in the middle of a stroke (reading only): no end came for it
        if touch != nil { touch = nil; canvas?.cutOff() }
        canvas?.writing(false)
    }
}

/// The 120 Hz request's target (does nothing: asking is the point).
final class RateTick: NSObject {
    static let shared = RateTick()
    @objc func tick() {}
}

/// The scrolling, zooming page stack with all ink input.
final class CanvasView: UIScrollView, UIScrollViewDelegate, UIGestureRecognizerDelegate, UIPencilInteractionDelegate, UITextViewDelegate, UIEditMenuInteractionDelegate {
    weak var ctrl: EditorController?
    let content = UIView()
    /// While the Pencil is down the app asks for 120 Hz frames: iPadOS delivers Pencil touches at the rate the app
    /// is drawing, and with nothing animating it may otherwise settle lower.
    private var rateLink: CADisplayLink?
    func writing(_ on: Bool) {
        if on {
            guard rateLink == nil else { return }
            let l = CADisplayLink(target: RateTick.shared, selector: #selector(RateTick.tick))
            l.preferredFrameRateRange = CAFrameRateRange(minimum: 80, maximum: 120, preferred: 120)
            l.add(to: .main, forMode: .common)
            rateLink = l
        } else { rateLink?.invalidate(); rateLink = nil }
    }
    var pages: [PageView] = []
    let pullButton = UIButton(type: .system)
    private let pullBG = UIVisualEffectView(effect: UIGlass.make())     // the app's glass behind "New page"
    private var pullReady: Bool?
    let ink = InkGesture()
    private var baseW: CGFloat = 0
    private var lastSize: CGSize = .zero
    private var textView: UITextView?

    enum Cur {
        case ink(page: Int, stroke: Stroke)
        case erase(page: Int)
        case lasso(page: Int, poly: [Double])
        case move(base: Selection, strokes: [Stroke], objs: [PageObject], start: CGPoint, resize: Bool)
        case handle(page: Int, base: Stroke, key: String, ux: Double, uy: Double)
    }
    var anchor = CGPoint.zero
    var holdPath = 0.0      // how far the pen has travelled since the hold timer was last armed
    var snapped: String?
    var holdT: DispatchWorkItem?
    var forceT: DispatchWorkItem?
    var cur: Cur? {
        didSet {
            var d = false
            if case .move? = cur { d = true }; if case .handle? = cur { d = true }
            if d != dragOn { dragOn = d; if d { setMoving(true) } else { settle() } }
        }
    }
    private var dragOn = false
    /// Menus hide while the page or an item is moving, and come back where things ended up.
    func setMoving(_ m: Bool) { if ctrl?.moving != m { ctrl?.moving = m }; PageTiles.moving(m) }
    var quiet: Bool { ctrl?.moving == true }
    func settle() {
        guard !dragOn, !isDragging, !isDecelerating, !isZooming else { return }
        setMoving(false)
        refreshSel(); refreshShape(); if textView != nil { refreshTextRect() }
        if ctrl?.cmOpens.isEmpty == false { refreshPins() }
        ctrl?.viewTick &+= 1
        ctrl?.sendPresence()
    }
    var loopCand: (page: Int, id: String, poly: [Double], t: Date)?

    init(ctrl: EditorController) {
        self.ctrl = ctrl
        super.init(frame: .zero)
        delegate = self
        backgroundColor = .clear
        minimumZoomScale = 0.5; maximumZoomScale = CGFloat(max(2, min(10, Settings.shared.t.maxZoom)))
        showsHorizontalScrollIndicator = false
        alwaysBounceVertical = true
        delaysContentTouches = false
        contentInsetAdjustmentBehavior = .never
        addSubview(content)

        pullButton.configuration = {
            var c = UIButton.Configuration.plain()
            c.image = UIImage(systemName: "plus", withConfiguration: UIImage.SymbolConfiguration(pointSize: 13, weight: .semibold))
            c.imagePadding = 8; c.title = "New page"
            c.contentInsets = NSDirectionalEdgeInsets(top: 0, leading: 16, bottom: 0, trailing: 16)
            return c
        }()
        pullButton.addAction(UIAction { [weak self] _ in self?.ctrl?.addPage() }, for: .touchUpInside)
        pullBG.isUserInteractionEnabled = false; pullBG.clipsToBounds = true; pullBG.layer.cornerRadius = 20
        content.addSubview(pullBG)
        content.addSubview(pullButton)

        ink.canvas = self
        ink.delegate = self
        ink.cancelsTouchesInView = true
        ink.delaysTouchesBegan = false
        content.addGestureRecognizer(ink)

        let two = UITapGestureRecognizer(target: self, action: #selector(twoTap)); two.numberOfTouchesRequired = 2; two.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        let three = UITapGestureRecognizer(target: self, action: #selector(threeTap)); three.numberOfTouchesRequired = 3; three.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        let dtap = UITapGestureRecognizer(target: self, action: #selector(dTap)); dtap.numberOfTapsRequired = 2; dtap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        let tap = UITapGestureRecognizer(target: self, action: #selector(oneTap(_:))); tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        tap.require(toFail: dtap)
        dtapG = dtap
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(hold(_:))); hold.minimumPressDuration = 0.4; hold.allowableMovement = 10; hold.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        // lifting the finger after a hold isn't also a tap (the tap closed the shape the hold had just selected);
        // a quick tap still counts the moment the finger lifts, because the hold fails right then
        tap.require(toFail: hold)
        for g in [two, three, dtap, tap, hold] as [UIGestureRecognizer] { g.delegate = self; content.addGestureRecognizer(g) }
        editGs = [ink, two, three, dtap, tap, hold]
        // more finger gestures (each does nothing until you pick an action in Settings → Gestures)
        let fingers = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        let dtap2 = UITapGestureRecognizer(target: self, action: #selector(dTap2)); dtap2.numberOfTouchesRequired = 2; dtap2.numberOfTapsRequired = 2; dtap2.allowedTouchTypes = fingers
        let dtap3 = UITapGestureRecognizer(target: self, action: #selector(dTap3)); dtap3.numberOfTouchesRequired = 3; dtap3.numberOfTapsRequired = 2; dtap3.allowedTouchTypes = fingers
        let hold2 = UILongPressGestureRecognizer(target: self, action: #selector(hold2(_:))); hold2.numberOfTouchesRequired = 2; hold2.minimumPressDuration = 0.5; hold2.allowableMovement = 12; hold2.allowedTouchTypes = fingers
        let hold3 = UILongPressGestureRecognizer(target: self, action: #selector(hold3(_:))); hold3.numberOfTouchesRequired = 3; hold3.minimumPressDuration = 0.5; hold3.allowableMovement = 14; hold3.allowedTouchTypes = fingers
        for g in [dtap2, dtap3, hold2, hold3] as [UIGestureRecognizer] { g.delegate = self; content.addGestureRecognizer(g) }
        twoG = two; threeG = three; dtap2G = dtap2; dtap3G = dtap3; hold2G = hold2; hold3G = hold3
        let hover = UIHoverGestureRecognizer(target: self, action: #selector(hovered(_:)))
        content.addGestureRecognizer(hover)

        let pi = UIPencilInteraction(delegate: self)
        addInteraction(pi)
        pencilI = pi
        applyTouchMode()
        NotificationCenter.default.addObserver(self, selector: #selector(keyboard(_:)), name: UIResponder.keyboardWillChangeFrameNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(keyboard(_:)), name: UIResponder.keyboardWillHideNotification, object: nil)
        NotificationCenter.default.addObserver(self, selector: #selector(lowMemory), name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
    }
    required init?(coder: NSCoder) { fatalError() }

    /// iOS is short of memory: let go of the drawn tiles of pages that aren't on screen (they redraw
    /// when you scroll back) and of live layers with nothing on them.
    @objc func lowMemory() { dropOffscreenTiles() }
    func dropOffscreenTiles() {
        let vis = CGRect(origin: contentOffset, size: bounds.size).insetBy(dx: 0, dy: -bounds.height)
        for p in pages {
            let f = content.convert(p.frame, to: self)
            if !f.intersects(vis) { p.tiles.purge() } else { p.tiles.dropPaper() }
            if p.live.isEmpty { p.live.setNeedsDisplay() }
        }
    }

    /// Keeps the text box you're typing in above the keyboard.
    @objc func keyboard(_ n: Notification) {
        guard let win = window else { return }
        var overlap: CGFloat = 0
        if n.name != UIResponder.keyboardWillHideNotification, let f = (n.userInfo?[UIResponder.keyboardFrameEndUserInfoKey] as? NSValue)?.cgRectValue {
            let mine = convert(bounds, to: win)
            overlap = max(0, mine.maxY - f.minY)
        }
        if kbOverlap != overlap {
            kbOverlap = overlap; verticalScrollIndicatorInsets.bottom = overlap
            centerContent()
        }
        if overlap > 0 { keepTextVisible() }
    }
    func keepTextVisible() {
        let overlap = kbOverlap
        if overlap > 0, let tv = textView, textPage < pages.count {
            let r = pages[textPage].convert(tv.frame.insetBy(dx: 0, dy: -60), to: self)
            let visTop = contentOffset.y, visBot = contentOffset.y + bounds.height - overlap
            if r.maxY > visBot || r.minY < visTop {
                let y = min(max(0, r.maxY - (bounds.height - overlap)), max(0, contentSize.height + overlap - bounds.height))
                setContentOffset(CGPoint(x: contentOffset.x, y: r.height > bounds.height - overlap ? r.minY : y), animated: true)
            }
        }
    }

    private weak var dtapG: UIGestureRecognizer?
    private weak var twoG: UIGestureRecognizer?, threeG: UIGestureRecognizer?, dtap2G: UIGestureRecognizer?, dtap3G: UIGestureRecognizer?, hold2G: UIGestureRecognizer?, hold3G: UIGestureRecognizer?
    private var editGs: [UIGestureRecognizer] = []      // everything except scrolling and zooming
    private weak var pencilI: UIPencilInteraction?
    func applyTouchMode() {
        let view = ctrl?.viewOnly == true
        // reading only: no ink, undo/redo taps, holds, selection or Pencil double-tap/squeeze — just scroll and zoom
        // only what changed (this runs whenever the editor view updates; changing a gesture mid-scroll isn't free)
        for g in editGs where g.isEnabled == view { g.isEnabled = !view }
        if let p = pencilI, p.isEnabled == view { p.isEnabled = !view }
        if view, let c = ctrl { c.quick = nil; if c.sel != nil { c.clearSel() } }
        // a disabled double-tap doesn't make single taps wait
        let dt = !view && Settings.shared.t.g.dtap != "none"
        if let d = dtapG, d.isEnabled != dt { d.isEnabled = dt }
        let fingerDraws = Settings.shared.t.g.finger == "draw" && !view
        let minT = fingerDraws ? 2 : 1
        if panGestureRecognizer.minimumNumberOfTouches != minT { panGestureRecognizer.minimumNumberOfTouches = minT }
        var types = [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        if view { types.append(NSNumber(value: UITouch.TouchType.pencil.rawValue)) }   // reading: the Pencil scrolls
        if panGestureRecognizer.allowedTouchTypes != types { panGestureRecognizer.allowedTouchTypes = types }
    }

    // MARK: building and layout
    /// Finishes typing (saves the text) before anything else changes.
    func endTextEditing() { textView?.resignFirstResponder() }
    func rebuild() {
        guard let c = ctrl else { return }
        // booklet pages hold two pages in one width: zoom in twice as far, so a half gets as close as a normal page
        if !c.nb.isBoard {
            let mz = CGFloat(max(2, min(10, Settings.shared.t.maxZoom))) * (c.nb.pages.contains { $0.booklet } ? 2 : 1)
            if maximumZoomScale != mz { maximumZoomScale = mz }
            let lo = CGFloat(max(0.2, min(1, Settings.shared.t.minZoom)))
            if minimumZoomScale != lo { minimumZoomScale = lo }
        }
        decelerationRate = Settings.shared.t.decel == "fast" ? .fast : .normal
        let et = Energy.begin(); defer { Energy.end("Building page views (main)", et) }
        defer { if !Self.syncing, let t = twin { Self.syncing = true; t.rebuild(); Self.syncing = false } }
        // anything in progress refers to page numbers that are about to change
        endTextEditing()
        c.closeEdits { i in i < pages.count && i < c.nb.pages.count && pages[i].tiles.snap.page.id == c.nb.pages[i].id }
        holdT?.cancel(); forceT?.cancel()
        cur = nil; fingerLasso = nil; loopCand = nil; snapped = nil
        // keep looking at the same place: a page added, moved or deleted further up slid another page under your eyes
        let y0 = contentOffset.y
        var keep: (id: String, top: CGFloat, w: CGFloat)?
        if !c.nb.isBoard, !pages.isEmpty, bounds.width > 0, bounds.size == lastSize, !isDragging {
            // the page on screen, or if it's gone the next one that's still there (it takes its place)
            let i = currentPage(), f = content.convert(pages[i].frame, to: self), here = Set(c.nb.pages.map(\.id))
            if let p = pages[i...].first(where: { here.contains($0.tiles.snap.page.id) }) { keep = (p.tiles.snap.page.id, f.minY, max(f.width, 1)) }
        }
        if c.curPage >= c.nb.pages.count { c.curPage = max(0, c.nb.pages.count - 1) }
        c.shp = nil; c.shapeBefore = nil
        // pages that look the same keep their drawn tiles (adding one page used to throw away and redraw every page)
        var was = Dictionary(pages.map { ($0.tiles.snap.page.id, $0) }, uniquingKeysWith: { a, _ in a })
        pages.forEach { $0.removeFromSuperview() }
        pages = c.nb.pages.enumerated().map { i, p in
            let snap = PageTiles.Snap(page: c.viewPage(i), nb: c.nb, hideObj: nil, open: c.tapeShown, cover: c.tapeCover)
            guard let o = was.removeValue(forKey: p.id), o.tiles.pdf === c.pdf, o.tiles.snap.looks(like: snap) else { return PageView(index: i, tiles: PageTiles(snap: snap, pkg: c.pkg, pdf: c.pdf)) }
            o.tiles.snap = snap
            let v = PageView(index: i, tiles: o.tiles)
            v.under.image = o.under.image; v.underKey = o.underKey
            return v
        }
        pages.forEach { content.insertSubview($0, belowSubview: pullBG) }
        baseW = 0
        layoutPages()
        if let k = keep, let j = c.nb.pages.firstIndex(where: { $0.id == k.id }), j < pages.count {
            let f = content.convert(pages[j].frame, to: self), y = f.minY + (y0 - k.top) / k.w * f.width
            if abs(y - y0) > 0.5 {
                let most = max(-contentInset.top, contentSize.height + contentInset.bottom - bounds.height)
                contentOffset.y = min(most, max(-contentInset.top, y))
            }
        }
        // the last booklet went: the zoom it allowed goes too
        if !c.nb.isBoard, !isMirror, zoomScale > maximumZoomScale + 0.001 { setZoomScale(maximumZoomScale, animated: false) }
        if pages.map({ $0.syncOutside() }).contains(true) { updateTiles() }      // marker ink beside pages
        if c.reveal != nil { c.showReveal() }      // the reveal card stays where it was
        refreshSel()
        refreshMarks()
    }

    func refreshMarks() {
        guard let c = ctrl else { return }
        let all = c.fly == "ai"
        for (i, p) in pages.enumerated() {
            p.live.marks = c.nb.marks.filter { $0.page == i && !$0.hidden && (all || $0.kept) }
            p.live.notes = c.nb.draw.filter { $0.page == i && (all || $0.kept) }
            p.live.setNeedsDisplay()
            refreshFloat(i)
        }
    }

    /// While a shape is being dragged it draws on the live layer (instant, one piece); the tiles hide it until release.
    /// Redrawing the tiled page on every move is what showed as bands.
    func showLiveShape(_ i: Int, _ ss: [Stroke], objs: [PageObject] = []) {
        guard let c = ctrl, i < pages.count, i < c.nb.pages.count else { return }
        let pv = pages[i], ids = Set(ss.map(\.id)), oids = Set(objs.map(\.id))
        if pv.tiles.snap.hideStrokes != ids || pv.tiles.snap.hideObjs != oids {
            let old = pv.tiles.snap.hideStrokes, oldO = pv.tiles.snap.hideObjs
            pv.tiles.snap = .init(page: c.viewPage(i), nb: c.nb, hideObj: pv.tiles.snap.hideObj, hideStrokes: ids, hideObjs: oids, open: c.tapeShown, cover: c.tapeCover)
            // the tiles only need redrawing where the hidden things were
            let bs = c.nb.pages[i].strokes.filter { ids.contains($0.id) || old.contains($0.id) }
            let bo = c.nb.pages[i].images.filter { oids.contains($0.id) || oldO.contains($0.id) }
            if !bs.isEmpty || !bo.isEmpty { let b = Geo.bounds(bs, bo); refresh(i, rect: [b[0] - 30, b[1] - 30, b[2] + 30, b[3] + 30], keepHidden: true) }
        }
        // replace only the dragged copies; ink still waiting for its tiles stays
        let prev = pv.dragIDs, prevO = pv.dragObjIDs
        pv.live.committed = pv.live.committed.filter { !ids.contains($0.id) && !prev.contains($0.id) } + ss
        pv.live.objs = pv.live.objs.filter { !oids.contains($0.id) && !prevO.contains($0.id) } + objs
        pv.live.pkg = c.pkg
        pv.dragIDs = ids; pv.dragObjIDs = oids; pv.dragGen &+= 1
        pv.live.setNeedsDisplay()
    }
    // MARK: sliding a selection as one picture
    func hasSnapshot(_ i: Int) -> Bool { i < pages.count && pages[i].dragSnap != nil }
    func dropSnapshot(_ i: Int) { guard i < pages.count else { return }; pages[i].dragSnap?.removeFromSuperview(); pages[i].dragSnap = nil }
    /// Draws the selection once into a picture (capped at 4096 px a side) and moves that while you drag.
    func slideSnapshot(_ i: Int, strokes: [Stroke], objs: [PageObject], box: [Double], dx: Double, dy: Double) -> Bool {
        guard let c = ctrl, i < pages.count, i < c.nb.pages.count, box.count == 4 else { return false }
        let pv = pages[i], k = pv.bounds.width / Ink.PW
        guard k > 0 else { return false }
        if pv.dragSnap == nil {
            let pad = 40.0
            let r = CGRect(x: box[0] - pad, y: box[1] - pad, width: box[2] - box[0] + pad * 2, height: box[3] - box[1] + pad * 2)
            guard r.width.isFinite, r.height.isFinite, r.width > 0, r.height > 0 else { return false }
            let want = (window?.screen.scale ?? 2) * min(zoomScale, Power.lite ? 1 : 2) * k
            let s = min(want, 4096 / max(r.width, r.height))
            let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1; fmt.opaque = false
            let pkg = c.pkg
            let img = UIGraphicsImageRenderer(size: CGSize(width: ceil(r.width * s), height: ceil(r.height * s)), format: fmt).image { rc in
                let ctx = rc.cgContext
                ctx.scaleBy(x: s, y: s); ctx.translateBy(x: -r.minX, y: -r.minY)
                ObjectDraw.draw(objs, pkg: pkg, ctx: ctx)
                StrokeDraw.drawInk(strokes, ctx: ctx, k: s)
            }
            let v = UIImageView(image: img)
            v.isUserInteractionEnabled = false
            v.frame = CGRect(x: r.minX * k, y: r.minY * k, width: r.width * k, height: r.height * k)
            pv.insertSubview(v, aboveSubview: pv.tiles)
            pv.dragSnap = v; pv.dragSnapAt = v.frame.origin
            // above the other pages, so it can be dragged onto the next one
            content.bringSubviewToFront(pv)
            // hide the originals from the page while the picture stands in for them
            hideFromTiles(i, Set(strokes.map(\.id)), Set(objs.map(\.id)))
        }
        pv.dragSnap?.frame.origin = CGPoint(x: pv.dragSnapAt.x + CGFloat(dx) * k, y: pv.dragSnapAt.y + CGFloat(dy) * k)
        return true
    }
    private func hideFromTiles(_ i: Int, _ ids: Set<String>, _ oids: Set<String>) {
        guard let c = ctrl else { return }
        let pv = pages[i]
        guard pv.tiles.snap.hideStrokes != ids || pv.tiles.snap.hideObjs != oids else { return }
        let old = pv.tiles.snap.hideStrokes, oldO = pv.tiles.snap.hideObjs
        pv.tiles.snap = .init(page: c.viewPage(i), nb: c.nb, hideObj: pv.tiles.snap.hideObj, hideStrokes: ids, hideObjs: oids, open: c.tapeShown, cover: c.tapeCover)
        let bs = c.nb.pages[i].strokes.filter { ids.contains($0.id) || old.contains($0.id) }
        let bo = c.nb.pages[i].images.filter { oids.contains($0.id) || oldO.contains($0.id) }
        if !bs.isEmpty || !bo.isEmpty { let b = Geo.bounds(bs, bo); refresh(i, rect: [b[0] - 30, b[1] - 30, b[2] + 30, b[3] + 30], keepHidden: true) }
        pv.dragIDs = ids; pv.dragObjIDs = oids
    }
    func endLiveShape(_ i: Int) {
        guard i < pages.count else { return }
        let pv = pages[i]
        dropSnapshot(i)
        // everything that was being dragged, whether or not something else refreshed the tiles meanwhile
        let had = pv.dragIDs.union(pv.tiles.snap.hideStrokes), hadO = pv.dragObjIDs.union(pv.tiles.snap.hideObjs)
        pv.dragIDs = []; pv.dragObjIDs = []; pv.dragGen &+= 1
        refresh(i)
        // keep the live copy until the tiles have drawn the real thing
        pv.handOff(had, objs: hadO)
    }
    /// Claude's marks you haven't kept: drawn floating on the live layer, with Keep / Remove beside each group.
    func refreshFloat(_ i: Int) {
        guard let c = ctrl, i < pages.count, i < c.nb.pages.count else { return }
        let pv = pages[i], pg = c.nb.pages[i]
        // (not the ones being dragged: they showed where they had been as well)
        let shown = pv.tiles.snap
        let fs = pg.strokes.filter { $0.ai != nil && !shown.hideStrokes.contains($0.id) }, fo = pg.images.filter { $0.ai != nil && !shown.hideObjs.contains($0.id) }
        if fs != pv.live.floating || fo != pv.live.floatObjs {
            pv.live.floating = fs; pv.live.floatObjs = fo; pv.live.pkg = c.pkg; pv.live.setNeedsDisplay()
        }
        var groups: [String: [Double]] = [:], order: [String] = []
        for s in fs { let b = Geo.ptsBox(s.pts); if let g = groups[s.ai!] { groups[s.ai!] = [min(g[0], b[0]), min(g[1], b[1]), max(g[2], b[2]), max(g[3], b[3])] } else { groups[s.ai!] = b; order.append(s.ai!) } }
        for o in fo { let b = [o.x, o.y, o.x + o.w, o.y + o.h]; if let g = groups[o.ai!] { groups[o.ai!] = [min(g[0], b[0]), min(g[1], b[1]), max(g[2], b[2]), max(g[3], b[3])] } else { groups[o.ai!] = b; order.append(o.ai!) } }
        pv.setFloatChips(order.compactMap { id in groups[id].map { (id, $0) } }, zoom: zoomScale)
    }
    var isMirror = false
    static var syncing = false
    /// the other view of the same notebook, if there is one
    var twin: CanvasView? { guard let c = ctrl else { return nil }; return isMirror ? c.canvas : c.mirror }
    func refresh(_ i: Int, rect: [Double]? = nil, keepHidden: Bool = false, added: Stroke? = nil) {
        guard let c = ctrl, i < pages.count, i < c.nb.pages.count else { return }
        let pv = pages[i]
        defer {
            refreshFloat(i)
            if !Self.syncing, let t = twin { Self.syncing = true; t.refresh(i, rect: rect, added: added); Self.syncing = false }
        }
        // things mid-drag stay hidden from the tiles (they're on the live layer) whatever else refreshes
        pv.tiles.snap = .init(page: c.viewPage(i), nb: c.nb, hideObj: c.textEditing?.page == i ? c.textEditing?.obj.id : nil,
                              hideStrokes: keepHidden ? pv.tiles.snap.hideStrokes : pv.dragIDs, hideObjs: keepHidden ? pv.tiles.snap.hideObjs : pv.dragObjIDs,
                              open: c.tapeShown, cover: c.tapeCover)
        if let r = rect {
            let k = pv.bounds.width / Ink.PW
            let rv = CGRect(x: r[0] * k, y: r[1] * k, width: (r[2] - r[0]) * k, height: (r[3] - r[1]) * k).insetBy(dx: -6, dy: -6)
            // new ink drawn over the tiles' picture, unless tape is on the page (tape always goes on top)
            let taped = !c.tapeCover.isEmpty || c.nb.pages[i].strokes.contains { $0.tool == "tape" && $0.id != added?.id }
            if let a = added, !taped, !pv.tiles.snap.hideStrokes.contains(a.id) { pv.tiles.addInk(a, rect: rv) } else { pv.tiles.setNeedsDisplay(rv) }
        } else { pv.tiles.setNeedsDisplay() }
        if pv.syncOutside(rect: rect) { updateTiles() }
        refreshSel()
    }

    var railPad: (l: CGFloat, r: CGFloat, t: CGFloat, b: CGFloat) {
        // the page keeps clear of the bars on the screen grid that sit along its edges (and the AI panel when open)
        let me = convert(bounds, to: nil)
        // the floating tab bar: pages start below it and scroll under it
        var l: CGFloat = 20, r: CGFloat = 20, t: CGFloat = 10 + UIState.shared.tabTop, b: CGFloat = 20 + UIState.shared.tabBottom
        let near = 3 * BarGrid.cell
        for f in UIState.shared.barFrames where f.intersects(me) {
            if f.height >= f.width || f.height > me.height * 0.4 {
                if f.minX - me.minX < near { l = max(l, f.maxX - me.minX + 8) }
                else if me.maxX - f.maxX < near { r = max(r, me.maxX - f.minX + 8) }
            } else {
                if f.minY - me.minY < near { t = max(t, f.maxY - me.minY + 6) }
                else if me.maxY - f.maxY < near { b = max(b, me.maxY - f.minY + 6) }
            }
        }
        // (opening a comment used to widen this margin, which resized every page and re-rendered every
        // tile, PDFs included — long enough to look frozen. Comment cards now float beside their marker.)
        return (min(l, me.width * 0.4), min(r, me.width * 0.5), min(t, me.height * 0.3), min(b, me.height * 0.3))
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.size != lastSize {
            // the iPad turned, or the side window opened: stay at the same place in the notebook
            let i = min(ctrl?.curPage ?? 0, max(0, pages.count - 1)), turned = lastSize.width > 0 && abs(lastSize.width - bounds.width) > 1 && !pages.isEmpty && ctrl?.nb.isBoard == false
            func at() -> (top: CGFloat, k: CGFloat) { let f = content.convert(pages[i].frame, to: self); return (f.minY, max(f.width, 1)) }
            let was = turned ? at() : (0, 1), y = contentOffset.y
            lastSize = bounds.size; baseW = 0; layoutPages(); magPlaced = false
            // (turned to landscape, a ruler near the bottom was left off the screen)
            rulerAt = CGPoint(x: min(max(rulerAt.x, 20), max(20, bounds.width - 20)), y: min(max(rulerAt.y, 20), max(20, bounds.height - 20)))
            if turned { let now = at(); contentOffset.y = min(max(0, contentSize.height - bounds.height), max(0, now.top + (y - was.0) / was.1 * now.k)) }
        }
        centerContent()
        placeRuler()
        // a whiteboard opens zoomed in to its scale, and zooms out far enough to see all of it
        if let c = ctrl, c.nb.isBoard, bounds.width > 0, !pages.isEmpty {
            minimumZoomScale = 0.3; maximumZoomScale = boardMaxZoom()
            if !isMirror && !boardSet {
                boardSet = true
                let b = min(max(0, c.curPage), pages.count - 1)
                setZoomScale(min(maximumZoomScale, CGFloat(c.unit(b))), animated: false)
                centre(page: b, x: 400, y: c.nb.pages[b].height / 2)
            }
        }
        // the magnifier's panel opens on its box
        if isMirror, !magPlaced, bounds.width > 0, let m = ctrl?.mag, ctrl?.magOn == true { magPlaced = true; showMag(m, animated: false) }
    }

    // MARK: whiteboard
    private var boardSet = false
    func boardMaxZoom() -> CGFloat { CGFloat(max(2, min(10, Settings.shared.t.maxZoom))) * CGFloat(ctrl.map { $0.unit($0.curPage) } ?? 1) }
    /// Another board was picked: lay it out alone and open it in the middle, at its scale.
    func showBoard() {
        boardSet = false
        layoutPages()
        setNeedsLayout(); layoutIfNeeded()
        showFrames()
    }
    /// Puts a point of a page (page units) in the middle of the screen.
    func centre(page i: Int, x: Double, y: Double) {
        guard i < pages.count else { return }
        let pv = pages[i], k = pv.bounds.width / Ink.PW
        let at = content.convert(CGPoint(x: pv.frame.minX + CGFloat(x) * k, y: pv.frame.minY + CGFloat(y) * k), to: self)
        setContentOffset(CGPoint(x: at.x - bounds.width / 2, y: at.y - bounds.height / 2), animated: false)
    }
    /// The board made room: lay it out again and keep what you were looking at where it was, the same size.
    func boardGrew(page i: Int, f: Double, dx: Double, up: Double) {
        let c0 = visibleCenter(page: i), z = zoomScale
        // the pages are remade (their tiles start empty): a picture of the screen covers that until they're drawn
        if let cover = snapshotView(afterScreenUpdates: false), let sv = superview {
            cover.frame = frame; cover.isUserInteractionEnabled = false
            sv.insertSubview(cover, aboveSubview: self)
            UIView.animate(withDuration: 0.25, delay: 0.35, options: [.allowUserInteraction]) { cover.alpha = 0 } completion: { _ in cover.removeFromSuperview() }
        }
        rebuild()
        layoutIfNeeded()
        maximumZoomScale = boardMaxZoom()
        if f != 1 { setZoomScale(min(maximumZoomScale, z / CGFloat(f)), animated: false) }
        centre(page: i, x: c0.x * f + dx, y: c0.y * f + up)
        showFrames()
    }
    // MARK: other people (shared notebooks)
    private var ghosts: [String: (CAShapeLayer, UILabel)] = [:]
    /// Someone else's stroke as they write it, with their name at the pen.
    func ghost(by who: String, page: Int?, stroke: Stroke?, color: String, name: String) {
        var g = ghosts
        guard let i = page, let s = stroke, i < pages.count, s.pts.count >= 3 else {
            if let (l, t) = g[who] { l.removeFromSuperlayer(); t.removeFromSuperview(); g[who] = nil; ghosts = g }
            return
        }
        let pv = pages[i], k = pv.bounds.width / Ink.PW
        let (l, t): (CAShapeLayer, UILabel) = g[who] ?? {
            let l = CAShapeLayer(); l.fillColor = nil; l.lineCap = .round; l.lineJoin = .round
            let t = UILabel(); t.font = .systemFont(ofSize: 11, weight: .semibold); t.textColor = .white; t.textAlignment = .center
            t.layer.cornerRadius = 9; t.clipsToBounds = true
            return (l, t)
        }()
        if l.superlayer !== pv.layer { l.removeFromSuperlayer(); pv.layer.addSublayer(l) }
        if t.superview !== pv { t.removeFromSuperview(); pv.addSubview(t) }
        let path = CGMutablePath(), P = s.pts
        path.move(to: CGPoint(x: P[0] * k, y: P[1] * k))
        var j = 3; while j + 2 < P.count { path.addLine(to: CGPoint(x: P[j] * k, y: P[j + 1] * k)); j += 3 }
        l.path = path; l.strokeColor = UIColor(hex: s.color).withAlphaComponent(s.tool == "hl" ? 0.38 : 0.85).cgColor; l.lineWidth = CGFloat(s.w) * k
        t.text = "  \(name)  "; t.backgroundColor = UIColor(hex: color.isEmpty ? "#007aff" : color); t.sizeToFit()
        let s2 = 1 / max(zoomScale, 0.3)
        t.transform = CGAffineTransform(scaleX: s2, y: s2)
        t.center = CGPoint(x: P[P.count - 3] * k + t.bounds.width * s2 / 2 + 6 * s2, y: P[P.count - 2] * k - 12 * s2)
        g[who] = (l, t); ghosts = g
    }
    /// Following someone: their page, where they're looking, their zoom.
    func follow(page i: Int, x: Double?, y: Double?, zoom: Double?) {
        guard i < pages.count, !isDragging, !isZooming, cur == nil else { return }
        if let z = zoom { let zz = min(maximumZoomScale, max(minimumZoomScale, CGFloat(z))); if abs(zz - zoomScale) > 0.01 { setZoomScale(zz, animated: false) } }
        if let x, let y { UIView.animate(withDuration: 0.2) { self.centre(page: i, x: x, y: y) } } else { jump(page: i, y: nil) }
    }
    private var outlines: [CAShapeLayer] = []
    /// New ink from others: a dashed box in their colour until you've seen it.
    func refreshNewInk() {
        outlines.forEach { $0.removeFromSuperlayer() }
        var out: [CAShapeLayer] = []
        guard let c = ctrl, !isMirror else { outlines = []; return }
        for (pid, boxes) in c.newInk {
            guard let i = c.nb.pages.firstIndex(where: { $0.id == pid }), i < pages.count else { continue }
            let pv = pages[i], k = pv.bounds.width / Ink.PW
            for (col, b) in boxes {
                let l = CAShapeLayer(), r = CGRect(x: b[0] * k - 8, y: b[1] * k - 8, width: (b[2] - b[0]) * k + 16, height: (b[3] - b[1]) * k + 16)
                l.path = UIBezierPath(roundedRect: r, cornerRadius: 10).cgPath
                l.fillColor = UIColor(hex: col).withAlphaComponent(0.06).cgColor; l.strokeColor = UIColor(hex: col).cgColor
                l.lineWidth = 1.5; l.lineDashPattern = [5, 4]
                pv.layer.addSublayer(l); out.append(l)
            }
        }
        outlines = out
    }
    /// Presenting: the frame fills the screen.
    func show(frame f: BoardFrame) {
        guard let c = ctrl else { return }
        let b = min(max(0, c.curPage), pages.count - 1)
        guard b >= 0 else { return }
        let pv = pages[b], k = pv.bounds.width / Ink.PW
        let r = CGRect(x: pv.frame.minX + CGFloat(f.x) * k, y: pv.frame.minY + CGFloat(f.y) * k, width: CGFloat(f.w) * k, height: CGFloat(f.h) * k)
        zoom(to: r.insetBy(dx: -r.width * 0.03, dy: -r.height * 0.03), animated: true)
    }
    /// A whiteboard's export frames, while you're placing them.
    func showFrames() {
        guard !isMirror, let c = ctrl, !pages.isEmpty else { return }
        let b = min(max(0, c.curPage), pages.count - 1)
        for (j, p) in pages.enumerated() where j != b { p.showFrames([], selected: nil, select: { _ in }, change: { _, _ in }) }
        pages[b].showFrames(c.framing ? (c.nb.frames ?? []).filter { ($0.page ?? 0) == b } : [], selected: c.frameSel,
                            select: { [weak c] id in c?.frameSel = id; c?.canvas?.showFrames() },
                            change: { [weak c] f, done in
                                guard let c, let k = c.nb.frames?.firstIndex(where: { $0.id == f.id }) else { return }
                                if done { c.updateFrame(f) } else { c.nb.frames?[k] = f; c.canvas?.pages[safe: f.page ?? 0]?.moveFrame(f) }
                            })
    }

    // MARK: magnifier
    private var magPlaced = false
    /// The panel (a mirror view): zoomed and scrolled so the box fills it.
    func showMag(_ m: EditorController.Mag, animated: Bool) {
        guard m.page < pages.count, bounds.width > 0, m.w > 0 else { return }
        let pv = pages[m.page], k = pv.bounds.width / Ink.PW
        let z = min(maximumZoomScale, max(minimumZoomScale, bounds.width / (CGFloat(m.w) * k)))
        if abs(zoomScale - z) > 0.0005 { setZoomScale(z, animated: false) }
        let at = content.convert(CGPoint(x: pv.frame.minX + CGFloat(m.x) * k, y: pv.frame.minY + CGFloat(m.y) * k), to: self)
        setContentOffset(CGPoint(x: at.x, y: at.y), animated: animated)
    }
    /// What the panel shows, in the page's units.
    func magVisible() -> EditorController.Mag? {
        let i = currentPage()
        guard i < pages.count else { return nil }
        let pv = pages[i], r = convert(bounds, to: pv), k = pv.bounds.width / Ink.PW
        guard k > 0 else { return nil }
        return .init(page: i, x: Double(r.minX / k), y: Double(r.minY / k), w: Double(r.width / k), h: Double(r.height / k))
    }
    /// The box on the page (main view), and the page scrolled so it stays above the panel.
    func showMagBox(_ m: EditorController.Mag?) {
        guard !isMirror else { return }
        for (j, p) in pages.enumerated() where j != m?.page { p.hideMagBox() }
        guard let m, m.page < pages.count else { return }
        let pv = pages[m.page]
        pv.showMagBox([m.x, m.y, m.x + m.w, m.y + m.h]) { [weak self] dx, dy, done in
            guard let c = self?.ctrl, var n = c.mag else { return }
            n.x += dx; n.y += dy; c.magDragged(n, done: done)
        }
        // keep the box in the part of the screen above the panel
        let k = pv.bounds.width / Ink.PW
        let r = content.convert(CGRect(x: pv.frame.minX + CGFloat(m.x) * k, y: pv.frame.minY + CGFloat(m.y) * k, width: CGFloat(m.w) * k, height: CGFloat(m.h) * k), to: self)
        let top = contentOffset.y + 40, bottom = contentOffset.y + bounds.height * 0.58
        if !isDragging, r.minY < top || r.maxY > bottom {
            setContentOffset(CGPoint(x: contentOffset.x, y: max(-adjustedContentInset.top, r.minY - bounds.height * 0.22)), animated: true)
        }
    }

    func layoutPages() {
        guard let c = ctrl, bounds.width > 0 else { return }
        let pad = railPad, cols = Settings.shared.t.cols == 2 && !c.nb.isBoard && bounds.width > bounds.height ? 2 : 1, gap: CGFloat = ["tight": 10, "roomy": 44][Settings.shared.t.pageGap] ?? 22
        let avail = bounds.width - pad.l - pad.r
        let W = floor(min((avail - gap * CGFloat(cols - 1)) / CGFloat(cols), cols == 1 ? 1000 : 760))
        guard W > 80 else { return }
        baseW = W
        let rowW = CGFloat(cols) * W + CGFloat(cols - 1) * gap
        let x0 = pad.l + max(0, (avail - rowW) / 2)
        var y = pad.t, rowH: CGFloat = 0
        let board = c.nb.isBoard
        for (i, pv) in pages.enumerated() {
            // a whiteboard shows one board at a time; the others wait far off, out of reach of every touch
            if board && i != c.curPage {
                pv.frame = CGRect(x: -1_000_000, y: -1_000_000 - CGFloat(i) * 10, width: W, height: 10)
                pv.reach = pv.frame; pv.isHidden = true
                continue
            }
            pv.isHidden = false
            let H = (W * CGFloat(c.nb.pages[i].height) / Ink.PW).rounded()
            let col = board ? 0 : i % cols
            if col == 0 && rowH > 0 { y += rowH + gap; rowH = 0 }
            pv.frame = CGRect(x: x0 + CGFloat(col) * (W + gap), y: y, width: W, height: H)
            // its writing room: out to the screen's edges (between columns, half way), and half the gap above and below
            let l: CGFloat = cols == 1 || col == 0 ? -400 : pv.frame.minX - gap / 2
            let r: CGFloat = cols == 1 || col == cols - 1 ? bounds.width + 400 : pv.frame.maxX + gap / 2
            pv.reach = CGRect(x: l, y: y - gap / 2, width: r - l, height: H + gap)
            pv.num.isHidden = !Settings.shared.t.pageNums
            rowH = max(rowH, H)
        }
        y += rowH + 6
        pullButton.isHidden = board; pullBG.isHidden = board
        backgroundColor = board ? UIColor(white: Settings.shared.dark ? 0.11 : 1, alpha: 1) : .clear
        pullButton.sizeToFit()
        pullButton.frame = CGRect(x: (bounds.width - pullButton.bounds.width) / 2, y: y, width: pullButton.bounds.width, height: 40)
        pullBG.frame = pullButton.frame
        y += board ? pad.b : 40 + 24 + pad.b
        let z = zoomScale
        content.transform = .identity
        content.frame = CGRect(x: 0, y: 0, width: bounds.width, height: y)
        content.transform = CGAffineTransform(scaleX: z, y: z)
        content.frame.origin = .zero
        contentSize = CGSize(width: bounds.width * z, height: y * z)
        rescaleText()
        stylePull()
        refreshSel()
        refreshPins()
        updateLiveScale(force: true)
        updateTiles()
    }

    func stylePull() {
        let ready = (ctrl?.pull ?? 0) > 80
        let acc = UIColor(hex: Settings.shared.dark ? "#0a84ff" : "#007aff")
        pullButton.configuration?.title = ready ? "Release" : "New page"
        pullButton.configuration?.baseForegroundColor = ready ? acc : UIColor(Settings.shared.pal.mut)
        if pullReady != ready {      // only when it flips (this runs on every frame of the pull)
            pullReady = ready
            UIGlass.style(pullBG, tint: ready ? acc.withAlphaComponent(0.3) : nil)
        }
    }

    /// Room around the pages: centred when zoomed out, plus (with "Move pages freely") half a screen on
    /// every side, so any part of a page can be brought to the middle of the screen at any zoom.
    func centerContent() {
        let w = content.frame.width
        let free = Settings.shared.t.freePan
        let ex = free ? bounds.width * 0.5 : 0, ey = free ? bounds.height * 0.5 : 0
        let ox = max(0, (bounds.width - w) / 2) + ex
        let rx = max(ox, sideRoom)        // (beside the graph panel the page can be moved clear of it)
        if abs(contentInset.left - ox) > 0.5 || abs(contentInset.right - rx) > 0.5 { contentInset.left = ox; contentInset.right = rx }
        // no free room above the first page: it sat half a screen below the tab bar (free room stays at the
        // sides and below the last page, where it's for writing near an edge)
        // ...but zoomed out the page's own top margin shrinks with it and the page slid under the tab bar:
        // make up the difference on screen
        let topWant = 10 + UIState.shared.tabTop, topHave = railPad.t * zoomScale
        let top = max(0, topWant - topHave)
        if abs(contentInset.top - top) > 0.5 { contentInset.top = top }
        let bot = max(ey, kbOverlap, dockRoom)
        if abs(contentInset.bottom - bot) > 0.5 { contentInset.bottom = bot }
        isDirectionalLockEnabled = free      // a plain scroll doesn't drift sideways
    }
    private var kbOverlap: CGFloat = 0

    func viewForZooming(in scrollView: UIScrollView) -> UIView? { content }
    func scrollViewDidZoom(_ scrollView: UIScrollView) {
        let et = Energy.begin(); defer { Energy.end("Zoom bookkeeping (main)", et) }
        centerContent(); if let c = ctrl, abs(c.zoom - zoomScale) > 0.02 { c.zoom = zoomScale }; refreshSel(); refreshShape(); refreshPins(); if textView != nil { placeGrips() } }
    func scrollViewDidEndZooming(_ scrollView: UIScrollView, with view: UIView?, atScale scale: CGFloat) {
        if isMirror, let c = ctrl, c.magOn { if let m = magVisible() { c.magScrolled(m) } }     // pinching the panel sizes the box
        else { ctrl?.zoom = scale }
        updateLiveScale(); updateTiles()
        DispatchQueue.main.async { [weak self] in self?.settle() }
    }
    func scrollViewWillBeginDragging(_ s: UIScrollView) { setMoving(true) }
    func scrollViewWillBeginZooming(_ s: UIScrollView, with view: UIView?) { setMoving(true) }
    func scrollViewDidEndDragging(_ s: UIScrollView, willDecelerate d: Bool) { if !d { DispatchQueue.main.async { [weak self] in self?.settle() } } }
    func scrollViewDidEndDecelerating(_ s: UIScrollView) { settle() }
    // programmatic scrolls (keyboard, jumping to a page) re-anchor menus too
    func scrollViewDidEndScrollingAnimation(_ s: UIScrollView) { settle() }
    /// The live ink layer always draws at full screen resolution for the current zoom, so ink is sharp while
    /// you write at any zoom (it used to stop at 2×, 1× in Lighter mode, and looked soft until the tiles redrew).
    /// It only covers the part of each page on screen plus a margin, so its memory stays about one screenful
    /// whatever the zoom. It moves only when the screen leaves that area, not on every scroll frame.
    func updateLiveScale(force: Bool = false, writing: Bool = false) {
        // live ink always at full detail for the zoom (never softer than the finished ink)
        let s = (window?.screen.scale ?? UIScreen.main.scale) * zoomScale
        // a small margin: the live layer is a full-resolution bitmap, so every bit of margin is memory
        let margin: CGFloat = Power.lite ? 0.04 : 0.1
        // runs every scroll frame: one conversion up front, then pages far off screen with nothing to let go
        // of are skipped with a rectangle check (it converted a rectangle for every page, every frame)
        let inContent = convert(bounds, to: content)
        for p in pages {
            let on = p.reach.intersects(inContent)
            if !on && p.liveArea == .zero && p.under.image == nil { continue }
            p.live.pageW = p.bounds.width
            let vis = on ? convert(bounds, to: p).intersection(p.reachLocal) : .null
            // not at pen-down: it redrew the whole page (PDF and all) in the background for every stroke written.
            // The next scroll or zoom brings it up to date; until then the tiles cover it anyway.
            if !writing || p.under.image == nil { underlay(p, visible: p.frame.intersects(inContent)) }
            var area = p.liveArea
            if vis.isNull || vis.isEmpty { if !p.live.isEmpty || area == .zero { continue }; area = .zero }
            else if force || area == .zero || !area.contains(vis) || abs(p.live.contentScaleFactor - s) > 0.01 {
                area = vis.insetBy(dx: -vis.width * margin, dy: -vis.height * margin).intersection(p.reachLocal).integral
            }
            let scaleChanged = abs(p.live.contentScaleFactor - s) > 0.01
            guard area != p.liveArea || scaleChanged else { continue }
            p.liveArea = area
            p.live.limit = area
            if scaleChanged { p.live.contentScaleFactor = s }
            p.live.setNeedsDisplay()
        }
    }
    override func didMoveToWindow() {
        super.didMoveToWindow(); updateLiveScale(); updateTiles()
    }

    /// Gives each page the part of it that's on screen (plus a margin for scrolling) to keep drawn, at the
    /// screen's exact resolution for this zoom; pages off screen let go of everything. Mid-pinch nothing is
    /// redrawn: the tiles just scale with the page until the pinch ends.
    var simulatingPinch = false     // the memory profile's pinch (a real one sets isZooming)
    private var pinchAt: CFTimeInterval = 0, pinchZ: CGFloat = 1, pinchRate: Double = 0
    func updateTiles(pinching: Bool = false) {
        guard window != nil, bounds.width > 0 else { return }
        let et = Energy.begin(); defer { Energy.end("Tile bookkeeping (main)", et) }
        let s = (window?.screen.scale ?? UIScreen.main.scale) * zoomScale
        // Mid-pinch, a redraw only when the fingers have slowed down (moving fast, a little softness can't be
        // seen; redrawing every 15% step cost ~1 s of processor per second of pinching), and only what's on screen
        var slow = true
        if pinching {
            let now = CACurrentMediaTime(), dt = now - pinchAt
            if dt > 0.004 {      // several calls in one frame count once
                let rate = abs(log(zoomScale / max(0.01, pinchZ))) / dt       // relative zoom change per second
                pinchRate = pinchRate * 0.6 + rate * 0.4
                pinchAt = now; pinchZ = zoomScale
            }
            slow = pinchRate < 0.9
        } else { pinchRate = 0; pinchZ = zoomScale; pinchAt = CACurrentMediaTime() }
        let ahead: CGFloat = Settings.shared.t.preload == "small" ? 0.1 : Settings.shared.t.preload == "large" ? 0.5 : 0.25
        let m: CGFloat = pinching ? 0 : Power.lite ? min(0.1, ahead) : ahead
        let area = bounds.insetBy(dx: pinching ? 0 : -bounds.width * 0.04, dy: -bounds.height * m)
        let inContent = convert(area, to: content)       // one conversion, then cheap rectangle checks per page
        for p in pages {
            if let o = p.outside {
                if p.reach.intersects(inContent) {
                    let r = convert(area, to: o).intersection(o.bounds)
                    o.show(r.isNull || r.isEmpty ? .null : r, scale: s, keepScale: pinching, mayRedraw: slow)
                } else if o.scale > 0 { o.purge() }
            }
            guard p.frame.intersects(inContent) else { if p.tiles.scale > 0 { p.tiles.purge() }; continue }
            let r = convert(area, to: p).intersection(p.bounds)
            p.tiles.show(r.isNull || r.isEmpty ? .null : r, scale: s, keepScale: pinching, mayRedraw: slow && Settings.shared.t.pinchSharpen)
        }
    }

    /// The small picture under a page's tiles: made (off the main thread, one at a time) while the page is on
    /// screen, let go when it isn't, so it costs a couple of MB per visible page and nothing for the rest.
    private static let underQ = DispatchQueue(label: "page-underlay", qos: .utility)
    private var underBusy = Set<String>()
    /// Of their own, so they don't push the index's thumbnails out.
    static let underCache: NSCache<NSString, UIImage> = { let c = NSCache<NSString, UIImage>(); c.countLimit = 16; c.totalCostLimit = 12 << 20; return c }()
    func underlay(_ pv: PageView, visible: Bool) {
        guard let c = ctrl, pv.index < c.nb.pages.count else { return }
        guard visible else { if pv.under.image != nil { pv.under.image = nil; pv.underKey = "" }; return }
        let pg = c.nb.pages[pv.index]
        let key = "u|\(c.pkg.path)|\(pg.id)|\(pg.strokes.count)|\(pg.strokes.last?.id ?? "")|\(pg.images.count)|\(pg.paper ?? c.nb.paper)"
        guard key != pv.underKey, !underBusy.contains(key) else { return }
        if let img = Self.underCache.object(forKey: key as NSString) { pv.under.image = img; pv.underKey = key; return }
        underBusy.insert(key)
        let nb = c.nb, u = c.pkg, w: CGFloat = Power.lite ? 240 : 360
        Self.underQ.async { [weak self, weak pv] in
            let img = PageRenderer.image(page: pg, nb: nb, pkg: u, width: w)
            DispatchQueue.main.async {
                self?.underBusy.remove(key)
                Self.underCache.setObject(img, forKey: key as NSString, cost: Int(img.size.width * img.size.height * img.scale * img.scale * 4))
                guard let pv, pv.window != nil else { return }
                pv.under.image = img; pv.underKey = key
            }
        }
    }
    func resetZoom() { setZoomScale(1, animated: true) }

    /// Puts scrolling back in working order if something left it stuck (a zoom or scroll animation cut off,
    /// the keyboard's room left behind after it went away, a page left hidden mid-drag). Cheap; runs at every
    /// touch, so a stuck view comes back the moment you touch it instead of needing a relaunch.
    func heal() {
        if !zoomScale.isFinite || zoomScale <= 0 { setZoomScale(1, animated: false) }
        if !contentOffset.x.isFinite || !contentOffset.y.isFinite { contentOffset = CGPoint(x: -contentInset.left, y: 0) }
        if textView == nil, kbOverlap > 0 { kbOverlap = 0; verticalScrollIndicatorInsets.bottom = 0; centerContent() }
        if !isScrollEnabled { isScrollEnabled = true }
        if !panGestureRecognizer.isEnabled { panGestureRecognizer.isEnabled = true }
        if content.isHidden || content.alpha < 0.05 { content.isHidden = false; content.alpha = 1 }
        // way past the pages (an offset left behind by a cut-off animation): back to the nearest page
        let maxY = max(0, contentSize.height - bounds.height) + bounds.height
        if contentOffset.y > maxY + 40 || contentOffset.y < -bounds.height { setContentOffset(CGPoint(x: contentOffset.x, y: min(max(0, contentOffset.y), max(0, contentSize.height - bounds.height))), animated: true) }
    }
    override func hitTest(_ point: CGPoint, with event: UIEvent?) -> UIView? {
        if event?.type == .touches { heal() }
        return super.hitTest(point, with: event)
    }
    /// For a problem report: the state that decides whether you can scroll and see the page.
    var diagnostics: String {
        let visible = pages.filter { content.convert($0.frame, to: self).intersects(bounds) }.map(\.index)
        return "zoom \(zoomScale) [\(minimumZoomScale)–\(maximumZoomScale)] · offset \(contentOffset) · size \(contentSize) · bounds \(bounds.size) · inset \(contentInset) · kb \(kbOverlap)"
            + " · scroll \(isScrollEnabled) pan \(panGestureRecognizer.isEnabled) \(panGestureRecognizer.state.rawValue) pinch \(pinchGestureRecognizer?.state.rawValue ?? -1)"
            + " · dragging \(isDragging) decel \(isDecelerating) zooming \(isZooming) · content hidden \(content.isHidden) alpha \(content.alpha)"
            + " · pages \(pages.count) visible \(visible) · tiles w \(pages.first.map { $0.tiles.drawWidth } ?? -1) · text \(textView != nil) · stroke \(cur != nil)"
            + " · resolution wanted \((window?.screen.scale ?? 0) * zoomScale) · tiles drawn at \(visible.first.map { pages[$0].tiles.scale } ?? -1) · live ink at \(visible.first.map { pages[$0].live.contentScaleFactor } ?? -1)"
    }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard let c = ctrl else { return }
        let et = Energy.begin(); defer { Energy.end("Scroll bookkeeping (main)", et) }
        if isMirror, c.magOn {
            // the magnifier's panel: its view is the box (the page you're on is the main view's business)
            if !isZooming, let m = magVisible() { c.magScrolled(m) }
            if !isZooming { updateLiveScale() }
            updateTiles(pinching: isZooming || simulatingPinch)
            return
        }
        let cp = currentPage()
        if cp != c.curPage {
            c.curPage = cp
            // PDF words for highlighting, read as you reach a page (not all up front)
            for j in [cp, cp + 1] where j < c.nb.pages.count { _ = c.pdfWords(j) }
        }
        // past the end of the pages and the free room under them (Move pages freely)
        let maxY = max(0, contentSize.height - bounds.height) + (Settings.shared.t.freePan ? bounds.height * 0.5 : 0)
        let over = contentOffset.y - maxY
        let p = isDragging && over > 0 ? over : 0
        if abs(p - c.pull) > 2 || (p == 0 && c.pull != 0) { c.pull = p; stylePull() }
        refreshSel()
        if c.shp != nil { refreshShape() }
        if !c.cmOpens.isEmpty { refreshPins() }
        if textView != nil { refreshTextRect() }
        if !isZooming { updateLiveScale() }
        updateTiles(pinching: isZooming || simulatingPinch)
    }
    func scrollViewWillEndDragging(_ scrollView: UIScrollView, withVelocity velocity: CGPoint, targetContentOffset: UnsafeMutablePointer<CGPoint>) {
        guard let c = ctrl else { return }
        if c.pull > 80 && !c.nb.isBoard && Date().timeIntervalSince(c.lastAdd) > 1.5 { c.pull = 0; stylePull(); c.addPage() }
        c.pull = 0; stylePull()
    }

    func currentPage() -> Int {
        if let c = ctrl, c.nb.isBoard { return min(max(0, c.curPage), max(0, pages.count - 1)) }
        // in the pages' own coordinates: one conversion, not one per page per scroll frame
        let mid = convert(CGPoint(x: contentOffset.x + bounds.width / 2, y: contentOffset.y + bounds.height / 2), to: content)
        var best = 0, bd = CGFloat.greatestFiniteMagnitude
        for (i, p) in pages.enumerated() {
            let f = p.frame
            let dy = mid.y < f.minY ? f.minY - mid.y : mid.y > f.maxY ? mid.y - f.maxY : 0
            let dx = mid.x < f.minX ? f.minX - mid.x : mid.x > f.maxX ? mid.x - f.maxX : 0
            if dy * 3 + dx < bd { bd = dy * 3 + dx; best = i }
        }
        return best
    }

    /// Shows a search hit: scroll there and highlight it for a moment.
    func show(page i: Int, box: [Double]) {
        guard i < pages.count, box.count == 4 else { return }
        if ctrl?.nb.isBoard == true { jump(page: i, y: nil); centre(page: i, x: (box[0] + box[2]) / 2, y: (box[1] + box[3]) / 2) }
        else { jump(page: i, y: max(0, box[1] - 120)) }
        let lv = pages[i].live, r = CGRect(x: box[0], y: box[1], width: box[2] - box[0], height: box[3] - box[1])
        lv.flash = r; lv.setNeedsDisplay()
        DispatchQueue.main.asyncAfter(deadline: .now() + 1.8) { [weak lv] in
            guard let lv, lv.flash == r else { return }
            lv.flash = nil; lv.setNeedsDisplay()
        }
    }
    /// `left`: to the page's left edge too, when you're zoomed in.
    func jump(page i: Int, y: Double?, animated: Bool = true, left: Bool = false) {
        guard i >= 0, i < pages.count else { return }
        // a whiteboard shows one board at a time, the others wait far off screen: bring this one in first
        if let c = ctrl, c.nb.isBoard {
            if i != c.curPage { c.showBoard(i) }
            if y == nil { return }
        }
        let f = content.convert(pages[i].frame, to: self)
        let k = f.width / Ink.PW
        let target = f.minY + CGFloat(y ?? 0) * k - (y == nil ? 18 : 60)
        let maxY = max(0, contentSize.height - bounds.height)
        let x = left && f.width > bounds.width ? max(-contentInset.left, f.minX - 18) : contentOffset.x
        setContentOffset(CGPoint(x: x, y: min(maxY, max(0, target))), animated: animated)
    }

    /// Centre of the visible area in a page's units.
    /// The part of a page that's on screen, in page units.
    func visibleRect(page i: Int) -> CGRect {
        guard i < pages.count, pages[i].bounds.width > 0 else { return CGRect(x: 0, y: 0, width: Ink.PW, height: 1000) }
        let k = pages[i].bounds.width / Ink.PW, r = convert(CGRect(origin: contentOffset, size: bounds.size), to: pages[i]).intersection(pages[i].bounds)
        return r.isNull ? CGRect(x: 0, y: 0, width: Ink.PW, height: pages[i].bounds.height / k) : CGRect(x: r.minX / k, y: r.minY / k, width: r.width / k, height: r.height / k)
    }
    func visibleCenter(page i: Int) -> (x: Double, y: Double) {
        guard i < pages.count else { return (400, 500) }
        let p = convert(CGPoint(x: contentOffset.x + bounds.width / 2, y: contentOffset.y + bounds.height / 2), to: pages[i])
        let k = pages[i].bounds.width / Ink.PW
        return (Double(p.x / k), Double(p.y / k))
    }

    // MARK: selection overlay
    func refreshSel() {
        guard let c = ctrl else { return }
        for (i, p) in pages.enumerated() {
            let want = c.sel?.page == i ? c.sel?.box : nil
            if p.live.selBox != want { p.live.selBox = want; p.live.setNeedsDisplay() }
        }
        if let s = c.sel, s.page < pages.count {
            let pv = pages[s.page], k = pv.bounds.width / Ink.PW, pad: CGFloat = 8
            let r = CGRect(x: CGFloat(s.box[0]) * k - pad, y: CGFloat(s.box[1]) * k - pad, width: CGFloat(s.box[2] - s.box[0]) * k + pad * 2, height: CGFloat(s.box[3] - s.box[1]) * k + pad * 2)
            let inSelf = pv.convert(r, to: self)
            let vis = inSelf.offsetBy(dx: -contentOffset.x, dy: -contentOffset.y)
            if c.selRect != vis && !quiet { c.selRect = vis }
        } else if c.selRect != nil { c.selRect = nil }
    }

    // MARK: input
    func pageAt(_ pt: CGPoint) -> (Int, CGPoint)? {
        for (i, p) in pages.enumerated() where p.frame.insetBy(dx: -11, dy: -11).contains(pt) {
            let k = p.bounds.width / Ink.PW
            return (i, CGPoint(x: (pt.x - p.frame.minX) / k, y: (pt.y - p.frame.minY) / k))
        }
        return nil
    }
    /// The page whose writing room (the space beside it, `reach`) holds this point: off-page marker ink belongs
    /// to that page and moves with it.
    func pageNear(_ pt: CGPoint) -> (Int, CGPoint)? {
        for (i, p) in pages.enumerated() where p.reach.contains(pt) {
            let k = p.bounds.width / Ink.PW
            return (i, CGPoint(x: (pt.x - p.frame.minX) / k, y: (pt.y - p.frame.minY) / k))
        }
        return nil
    }
    func pagePoint(_ i: Int, _ pt: CGPoint) -> CGPoint {
        let p = pages[i], k = p.bounds.width / Ink.PW
        return CGPoint(x: (pt.x - p.frame.minX) / k, y: (pt.y - p.frame.minY) / k)
    }

    func selHit(_ t: UITouch) -> (Bool, Bool)? {
        guard let c = ctrl, let s = c.sel, s.page < pages.count, !(s.strokes.isEmpty && s.objects.isEmpty) else { return nil }
        let pv = pages[s.page], k = pv.bounds.width / Ink.PW
        let p = t.location(in: pv)
        let x = p.x / k, y = p.y / k, pad = 14 / k
        let b = s.box
        let hx = CGFloat(b[2]) + (8 + 10) / k, hy = CGFloat(b[3]) + (8 + 10) / k
        if Settings.shared.t.dotsOn("select"), hypot(x - hx, y - hy) < max(24, 32 / zoomScale) / k { return (true, true) }
        if x >= CGFloat(b[0]) - pad && x <= CGFloat(b[2]) + pad && y >= CGFloat(b[1]) - pad && y <= CGFloat(b[3]) + pad { return (true, false) }
        return nil
    }

    func handleHit(_ t: UITouch) -> (Int, String, Double, Double)? {
        guard let c = ctrl, let sh = c.shp, sh.page < pages.count, let s = c.shpStroke else { return nil }
        let pv = pages[sh.page], kk = pv.bounds.width / Ink.PW, p = t.location(in: pv)
        // nearest handle within ~30pt on screen, whatever the zoom
        var best: (Int, String, Double, Double)?, bd = max(26, 32 / zoomScale)
        var mid: (Double, Double)?
        let graph = Plots.inGraph(s), dots = Settings.shared.t.dotsOn(graph ? "graph" : "shape")
        if s.kind == "pts" { bd = max(14, 18 / zoomScale) }        // a tap further off than this is a new point
        for h in (dots || s.kind == "pts" ? c.handles(s, page: sh.page) : []) {
            if h.0 == "m" { mid = (h.1, h.2) }
            let hx = CGFloat(h.1) * kk, hy = CGFloat(h.2) * kk
            let d = hypot(p.x - hx, p.y - hy) * (h.0 == "m" ? 1.15 : 1)   // corners and edges win ties with the move handle
            // (a graph's dots keep their distance from the finger: they used to jump under it)
            let ox = Double((hx - p.x) / kk), oy = Double((hy - p.y) / kk)
            if d < bd { bd = d; best = (sh.page, h.0, graph ? ox : 0, graph ? oy : 0) }
        }
        if let b = best, b.1 == "m", let m = mid { return (b.0, "m", m.0 - Double(p.x / kk), m.1 - Double(p.y / kk)) }
        if best != nil { return best }
        // anywhere on the shape: move it, keeping the shape where it was under the finger
        let bb = Geo.bb(s), x = Double(p.x / kk), y = Double(p.y / kk), pad = Double(14 / zoomScale / kk)
        if let m = mid, x > bb[0] - pad, x < bb[2] + pad, y > bb[1] - pad, y < bb[3] + pad, !graph {
            return (sh.page, "m", m.0 - x, m.1 - y)
        }
        return nil
    }

    func accepts(_ t: UITouch) -> Bool {
        if selHit(t) != nil || handleHit(t) != nil { return true }
        if ctrl?.viewOnly == true { return false }
        if t.type == .pencil { return true }
        if t.type == .direct { return Settings.shared.t.g.finger == "draw" }
        return false
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldReceive touch: UITouch) -> Bool {
        if touch.view is PinButton { return false }
        // touches inside the text being typed belong to the text view
        var v = touch.view; while let x = v { if x is UITextView || x is TextGrip { return false }; if x === content { break }; v = x.superview }
        // fingers on the ruler move the ruler and nothing else
        if touch.type == .direct, let r = ruler, r.superview === self {
            let on = onRuler(touch.location(in: self))
            if rulerGs.contains(where: { $0 === g }) { return on }
            if on { return false }
        }
        if g === ink { return accepts(touch) }
        // (no contact-size test here: a fingertip can report as big as a palm, and refusing big touches stopped
        // scrolling altogether in build 242. A palm's scroll is stopped when the Pencil touches, in inkBegan.)
        return touch.type != .pencil
    }
    /// A two-finger tap waits to see whether it's a two-finger double tap, but only when that has an
    /// action (otherwise Undo would lag for nothing). Same for three fingers.
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRequireFailureOf o: UIGestureRecognizer) -> Bool {
        let gs = Settings.shared.t.g
        if g === twoG && o === dtap2G { return (gs.dtap2 ?? "none") != "none" }
        if g === threeG && o === dtap3G { return (gs.dtap3 ?? "none") != "none" }
        return false
    }
    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith o: UIGestureRecognizer) -> Bool {
        if g === ink || o === ink {
            // a finger on the page (dragging a selection) mustn't block the multi-finger taps and holds
            // or, drawing with a finger, scrolling and zooming with two (a pan never starts while the finger draws: gestureRecognizerShouldBegin)
            let other = g === ink ? o : g
            let multi: [UIGestureRecognizer?] = [twoG, threeG, dtap2G, dtap3G, hold2G, hold3G, panGestureRecognizer, pinchGestureRecognizer]
            return ink.touch?.type != .pencil && multi.contains { $0 === other }
        }
        return true
    }
    override func gestureRecognizerShouldBegin(_ g: UIGestureRecognizer) -> Bool {
        if g === panGestureRecognizer, ink.touch != nil { return false }
        return super.gestureRecognizerShouldBegin(g)
    }

    private func pressure(_ t: UITouch) -> Double {
        guard t.type == .pencil, t.maximumPossibleForce > 0 else { return 0.5 }
        guard Settings.shared.t.pressure else { return 0.5 }
        return Geo.clamp(Double(t.force / t.maximumPossibleForce) * 1.35, 0.05, 1)
    }

    // MARK: ruler
    private var ruler: RulerView?
    private var rulerAt = CGPoint.zero            // its middle, on the screen (it doesn't scroll with the page)
    private var edge: RulerEdge?                  // the stroke being written follows this edge
    private lazy var rulerGs: [UIGestureRecognizer] = {
        let fingers = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        let a = UIPanGestureRecognizer(target: self, action: #selector(rulerPan(_:))), b = UIRotationGestureRecognizer(target: self, action: #selector(rulerTurn(_:))), c = UITapGestureRecognizer(target: self, action: #selector(rulerTap))
        for g in [a, b, c] as [UIGestureRecognizer] { g.delegate = self; g.allowedTouchTypes = fingers; addGestureRecognizer(g) }
        return [a, b, c]
    }()
    private var rulerFrom = (CGPoint.zero, 0.0)
    func showRuler(_ on: Bool) {
        guard on != (ruler != nil) else { return }
        for g in rulerGs { g.isEnabled = on }
        guard on else { ruler?.removeFromSuperview(); ruler = nil; edge = nil; return }
        let r = RulerView()
        rulerAt = CGPoint(x: bounds.width / 2, y: bounds.height * 0.45)
        addSubview(r); ruler = r
        placeRuler()
    }
    /// Keeps it where it is on the screen while the page moves under it.
    func placeRuler() {
        guard let r = ruler else { return }
        let at = CGPoint(x: rulerAt.x + contentOffset.x, y: rulerAt.y + contentOffset.y)
        if r.center != at { r.center = at }
        if let p = pages[safe: ctrl?.curPage ?? 0], p.bounds.width > 0 {
            // a normal page is a Letter sheet wide; a whiteboard's screenful counts as one
            r.cm = p.bounds.width * zoomScale / 21.59 / CGFloat(ctrl?.unit(ctrl?.curPage ?? 0) ?? 1)
        }
    }
    private func onRuler(_ p: CGPoint) -> Bool {
        guard let r = ruler else { return false }
        return RulerEdge(center: r.center, deg: r.deg, half: RulerView.thick / 2, start: p, reach: 0) != nil
    }
    @objc private func rulerPan(_ g: UIPanGestureRecognizer) {
        let t = g.translation(in: superview)
        if g.state == .began { rulerFrom.0 = rulerAt }
        rulerAt = CGPoint(x: min(max(rulerFrom.0.x + t.x, 20), bounds.width - 20), y: min(max(rulerFrom.0.y + t.y, 20), bounds.height - 20))
        placeRuler()
    }
    @objc private func rulerTurn(_ g: UIRotationGestureRecognizer) {
        guard let r = ruler else { return }
        if g.state == .began { rulerFrom.1 = r.deg }
        if r.turn(to: rulerFrom.1 - Double(g.rotation) * 180 / .pi), Settings.shared.t.haptics { UISelectionFeedbackGenerator().selectionChanged() }
    }
    @objc private func rulerTap() { guard let r = ruler else { return }; UIView.animate(withDuration: 0.2) { r.turn(to: (floor(r.deg / 45 + 0.01) + 1) * 45) } }
    /// Where a touch counts, in `pv`: on the ruler's edge when the stroke follows it.
    private func spot(_ t: UITouch, _ pv: UIView, _ s: Stroke) -> CGPoint {
        guard let e = edge else { return t.location(in: pv) }
        let half = CGFloat(s.w) * pv.bounds.width / Ink.PW * zoomScale / 2
        return convert(e.on(t.location(in: self), gap: half), to: pv)
    }

    /// A stroke is being drawn in this view.
    var inking: Bool { cur != nil }
    func inkBegan(_ t: UITouch, _ e: UIEvent) {
        guard let c = ctrl else { return }
        // the magnifier never moves under the pen: a move still waiting is dropped, one under way stops where it is
        if c.magOn { c.magWork?.cancel(); setContentOffset(contentOffset, animated: false) }
        // the page holds still under the pen: a scroll a palm or finger started just before (or its glide) stops here
        if panGestureRecognizer.state == .began || panGestureRecognizer.state == .changed {
            panGestureRecognizer.isEnabled = false; panGestureRecognizer.isEnabled = true
        }
        if isDecelerating || panGestureRecognizer.state == .possible && isDragging { setContentOffset(contentOffset, animated: false) }
        // the hover preview (the eraser's ring) goes when the Pencil touches: no hover comes after a quick lift to
        // say it left, so it used to stay behind as a dot
        clearHover()
        let pt = t.location(in: content)
        // a part button is waiting: this tap of the pencil says where it goes
        if Addons.shared.pending != nil, let h = pageAt(pt) { placeStart = h; cur = nil; return }
        snapped = nil
        if let h = handleHit(t), let base = c.shpStroke {
            cur = .handle(page: h.0, base: base, key: h.1, ux: h.2, uy: h.3); c.snapDragBegin()
            return
        }
        // with the points card open, the Pencil on its graph adds points (the card used to close at the first touch)
        fitting = pageAt(pt).map { c.fitting($0.0, Double($0.1.x), Double($0.1.y)) } ?? false
        if c.shp != nil, !fitting { c.closeShape() }
        if let sh = selHit(t), sh.0, let s = c.sel {
            let resize = sh.1
            cur = .move(base: s, strokes: c.selStrokes, objs: c.selObjects, start: t.location(in: pages[s.page]), resize: resize)
            return
        }
        // the marker (and the eraser and select, to tidy what it wrote) also work in the space beside a page
        let besidePage = ["marker", "eraser", "lasso"].contains(c.t.tool)
        guard let hit = pageAt(pt) ?? (besidePage ? pageNear(pt) : nil) else { return }
        let (i, p) = hit
        // this pane is now the one in use. Only set what changed: setting a @Published value, even to the same thing,
        // rebuilds every view that watches the editor (all the bars) — this ran on every pen-down
        UIState.shared.editor = c; if c.fly != nil { c.fly = nil }
        InkStats.shared.watch(c); InkStats.shared.watch(c.pulse); InkStats.shared.watch(UIState.shared); InkStats.shared.watch(Settings.shared)
        // circle, then a finger tap inside → select what was circled
        // (the Pencil's tap is told apart from writing when it lifts, in inkEnded: here, a word started inside the circle was
        // taken for a tap, and both it and the circle went)
        if t.type == .direct, let lc = loopCand, c.t.loopSel, Date().timeIntervalSince(lc.t) < 3, let h = pageAt(pt), h.0 == lc.page,
           Geo.pip(lc.poly, Double(h.1.x), Double(h.1.y)) {
            loopCand = nil
            if c.circleSelect(page: lc.page, loop: lc.id, poly: lc.poly) {
                if c.t.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                return
            }
        }
        c.clearSel()
        updateLiveScale(writing: true)     // the live layer covers what's on screen now (cheap when it already does)
        let tool = c.t.tool == "pencil" ? "pen" : fitting && !["pen", "hl", "marker"].contains(c.t.tool) ? "fit" : c.t.tool      // the pencil tool was removed
        switch tool {
        case "text": c.beginText(i, x: Double(p.x), y: Double(p.y)); cur = nil
        case "lasso": cur = .lasso(page: i, poly: [Double(p.x), Double(p.y)])
        case "eraser":
            c.eraseBegin(); cur = .erase(page: i)
            pages[i].live.eraserR = CGFloat(c.t.er.r / c.unit(i))
            c.eraseAt(i, Double(p.x), Double(p.y)); pages[i].live.eraser = p; pages[i].live.dirty(pages[i].live.eraserRect)
        case "image": cur = nil; c.askPicture = true     // the picture tool asks what to add instead of doing nothing
        default:
            var s = Stroke()
            s.tool = tool
            let pr = pressure(t)
            s.pts = [Double(p.x), Double(p.y), pr]
            pending.removeAll()
            if t.estimatedPropertiesExpectingUpdates.contains(.force), let u = t.estimationUpdateIndex { pending[u.intValue] = 0 }
            switch tool {
            case "hl":
                s.color = c.t.hl.color; s.w = c.t.hl.w; s.cap = c.t.hl.cap; if c.t.hl.cm == true { s.cm = "1" } else if c.t.hl.ix == false { s.ix = "-" }
            case "marker":
                s.tool = "marker"; s.color = c.t.mk.color; s.w = c.t.mk.w; if c.t.mk.cap == "flat" { s.cap = "flat"; if t.type == .pencil, abs(t.rollAngle) > 0.02 { s.rl = (Double(MarkerDraw.nib - t.rollAngle) * 100).rounded() / 100 } }
            case "tape":
                s.tool = "tape"; s.color = c.t.tp.color; s.w = c.t.tp.w; s.cap = c.t.tp.cap; s.pat = c.t.tpPat
            case "laser":
                s.tool = "laser"; s.color = "#ff3b30"; s.w = 3; clearHover()
            default:
                s.tool = "pen"; s.color = c.t.pen.color; s.w = c.t.pen.w; if c.t.pen.dash != "solid" { s.dash = c.t.pen.dash }
                s.ps = c.t.pen.sens; if let o = c.t.pen.op, o < 0.99 { s.op = o }
            }
            // on a whiteboard everything is sized for its scale (it's always zoomed in that far)
            let u = c.unit(i); if u > 1 { s.w /= u }
            // started on the ruler or just beside it: the line follows its edge
            edge = nil
            if let r = ruler, ["pen", "hl", "marker"].contains(s.tool) {
                edge = RulerEdge(center: r.center, deg: r.deg, half: RulerView.thick / 2, start: t.location(in: self), reach: 16)
                if edge != nil { let q = spot(t, pages[i], s), k = pages[i].bounds.width / Ink.PW; s.pts[0] = Double(q.x / k); s.pts[1] = Double(q.y / k) }
            }
            cur = .ink(page: i, stroke: s)
            anchor = p; holdPath = 0
            pages[i].live.stroke = s; pages[i].live.lastPred = .null; pages[i].live.setNeedsDisplay()
            armHold()
        }
    }

    // MARK: hold to snap a shape
    var addonHold: Addons.HoldResult?
    private var fitting = false            // this touch began on the graph whose points card is open
    var placeStart: (Int, CGPoint)?
    private var ghostKey: [CGFloat] = []
    func armHold() {
        if Addons.shared.drawMode != nil || edge != nil { holdT?.cancel(); return }      // an add-on is reading your strokes, or the ruler keeps them straight
        holdT?.cancel(); forceT?.cancel()
        guard let c = ctrl, c.t.holdShape, snapped == nil else { return }
        if case .ink(_, let s)? = cur, ["marker", "tape", "laser"].contains(s.tool) { return }      // these stay as drawn
        let k = c.t.holdTime == "fast" ? 0.7 : c.t.holdTime == "slow" ? 1.45 : 1
        let h = DispatchWorkItem { [weak self] in
            guard let self else { return }
            if !self.snapShape(force: false) {
                let f = DispatchWorkItem { [weak self] in _ = self?.snapShape(force: true) }
                self.forceT = f
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.65 * k, execute: f)
            }
        }
        holdT = h
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.48 * k, execute: h)
    }

    @discardableResult
    func snapShape(force: Bool, asked: Bool = false) -> Bool {
        guard let c = ctrl, case .ink(let i, let s)? = cur, snapped == nil else { return true }
        // add-ons first (circuit parts…): held at the end of a stroke, it turns into their clean symbol
        if !force, Addons.shared.holdHooks, s.tool == "pen", let h = Addons.shared.onHold(s.pts, base: s, page: i, editor: c) {
            addonHold = h; snapped = "addon"
            pages[i].live.stroke = nil; pages[i].live.predicted = []; pages[i].live.extra = h.strokes; pages[i].live.setNeedsDisplay()
            if c.t.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            return true
        }
        // an add-on that isn't the app's own answers from outside: wait for it a moment, then carry on without it
        if !force, !asked, Addons.shared.slowHold, s.tool == "pen" {
            let id = s.id, n = s.pts.count
            Task { @MainActor [weak self] in
                let h = await Addons.shared.askHold(s.pts, base: s, page: i, editor: c)
                // still the same stroke, still held there
                guard let self, self.snapped == nil, case .ink(let j, let now)? = self.cur, j == i, now.id == id, now.pts.count <= n + 9, i < self.pages.count else { return }
                guard let h else { self.snapShape(force: false, asked: true); return }
                self.addonHold = h; self.snapped = "addon"
                self.pages[i].live.stroke = nil; self.pages[i].live.predicted = []; self.pages[i].live.extra = h.strokes; self.pages[i].live.setNeedsDisplay()
                if c.t.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
            }
            return false
        }
        // five or more back-and-forth legs is a scratch-out, not a shape: leave it for scribble-to-erase
        if c.t.scribble, !c.t.xshapes, let sh = Geo.scribbleShape(s.pts, least: 10 / c.unit(i)), !sh.loopy, sh.legs >= 5 { return true }
        let ctx = c.shapeCtx(i, s.pts, free: false)
        guard let r = Shapes.recognize(s.pts, force: force, ctx: ctx, xshapes: c.t.xshapes) else { return false }
        let ns = c.shapeFrom(s, r.0, r.1, page: i)
        snapped = r.0
        cur = .ink(page: i, stroke: ns)
        pages[i].live.stroke = ns; pages[i].live.predicted = []; pages[i].live.setNeedsDisplay()
        if c.t.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        return true
    }

    func pageOK(_ cu: Cur) -> Bool {
        switch cu {
        case .ink(let i, _), .erase(let i), .lasso(let i, _), .handle(let i, _, _, _, _): return i < pages.count
        case .move(let b, _, _, _, _): return b.page < pages.count
        }
    }
    func inkMoved(_ t: UITouch, _ e: UIEvent) {
        let t0 = CACurrentMediaTime()
        InkStats.shared.touch(late: t0 - t.timestamp)
        defer { InkStats.shared.add(.moved, CACurrentMediaTime() - t0) }
        // a part being placed shows under the pen, turned the way you drag
        if let s = placeStart, let c = ctrl, s.0 < pages.count {
            let pv = pages[s.0], k = pv.bounds.width / Ink.PW, q = t.location(in: pv), e2 = CGPoint(x: q.x / k, y: q.y / k), d = hypot(e2.x - s.1.x, e2.y - s.1.y)
            let deg = d > 24 ? (Double(atan2(e2.y - s.1.y, e2.x - s.1.x)) * 180 / .pi / 45).rounded() * 45 : 0
            let at = d > 24 ? CGPoint(x: (s.1.x + e2.x) / 2, y: (s.1.y + e2.y) / 2) : s.1
            if ghostKey != [at.x, at.y, deg] { ghostKey = [at.x, at.y, deg]; pv.live.extra = Addons.shared.ghost(at: at, page: s.0, editor: c, angle: deg); pv.live.setNeedsDisplay() }
            return
        }
        guard let c = ctrl, let cu = cur, pageOK(cu) else { return }
        let all = e.coalescedTouches(for: t) ?? [t]
        InkStats.shared.samples(all.count)
        switch cu {
        case .ink(let i, var s) where snapped != nil:
            if snapped == "line", let g = s.geo {
                let pv = pages[i], k = pv.bounds.width / Ink.PW, lp = t.location(in: pv)
                let gr = c.shapeCtx(i, s.raw ?? s.pts, free: false).gr
                s = Shapes.withGeo(s, Shapes.fitLine((g.x0!, g.y0!), (Double(lp.x / k), Double(lp.y / k)), gr, free: false))
                cur = .ink(page: i, stroke: s)
                pv.live.stroke = s; pv.live.setNeedsDisplay()
            }
        case .ink(let i, var s):
            let pv = pages[i]
            let k = pv.bounds.width / Ink.PW
            // distances measured on screen, not in page units: the same feel zoomed in, and on a whiteboard (whose
            // units are many times bigger on screen) every movement of the pen is still kept
            let su = max(0.01, Double(k * zoomScale))
            let minStep2 = (0.9 / su) * (0.9 / su), holdU = 1.25 / su
            var dirty = CGRect.null
            for ct in all {
                let lp = spot(ct, pv, s)
                let x = Double(lp.x / k), y = Double(lp.y / k)
                let n = s.pts.count
                if (x - s.pts[n - 3]) * (x - s.pts[n - 3]) + (y - s.pts[n - 2]) * (y - s.pts[n - 2]) < minStep2 { continue }
                dirty = dirty.union(CGRect(x: s.pts[n - 3], y: s.pts[n - 2], width: 0, height: 0)).union(CGRect(x: x, y: y, width: 0, height: 0))
                holdPath += ((x - s.pts[n - 3]) * (x - s.pts[n - 3]) + (y - s.pts[n - 2]) * (y - s.pts[n - 2])).squareRoot()
                s.pts += [x, y, pressure(ct)]
                if ct.estimatedPropertiesExpectingUpdates.contains(.force), let u = ct.estimationUpdateIndex { pending[u.intValue] = s.pts.count / 3 - 1 }
                if s.tl != nil { s.tl!.append(ct.type == .pencil ? Double(ct.altitudeAngle) : s.tl!.last ?? 1.2) }
            }
            // every predicted point, not just the first: the last is where the pen is about to be (redrawn for real next frame)
            var pred: [Double] = []
            for pt in (Settings.shared.t.predictInk ? e.predictedTouches(for: t) : nil) ?? [] {
                let lp = spot(pt, pv, s)
                pred += [Double(lp.x / k), Double(lp.y / k), s.pts[s.pts.count - 1]]
            }
            cur = .ink(page: i, stroke: s)
            // "holding still" means the pen stayed put: a tight scribble over a small word never gets 7 units from where
            // it started but travels a long way, and must not be snapped into a shape halfway through
            if let last = s.pts.count >= 3 ? CGPoint(x: s.pts[s.pts.count - 3], y: s.pts[s.pts.count - 2]) : nil, hypot(last.x - anchor.x, last.y - anchor.y) > 7 * holdU || holdPath > 20 * holdU {
                anchor = last; holdPath = 0; armHold()
            }
            if pred.count >= 3 { InkStats.shared.predicted(hypot(pred[pred.count - 3] - s.pts[s.pts.count - 3], pred[pred.count - 2] - s.pts[s.pts.count - 2])) }
            pv.live.predicted = pred; pv.live.stroke = s
            if c.collab != nil, s.tool != "laser" { c.sendLive(s, page: i); c.sendPresence(at: (s.pts[s.pts.count - 3], s.pts[s.pts.count - 2])) }
            _ = dirty
            // tape is a straight strip that swings with the pen: the old strip has to go too
            if s.tool == "tape" { pv.live.setNeedsDisplay() } else { pv.live.strokeGrew() }
        case .erase(let i):
            for ct in all {
                let pt = ct.location(in: content)
                // beside the page too: marker ink out there erases like any other
                guard let hit = pageAt(pt) ?? pageNear(pt) else { continue }
                let (pi, p) = hit
                if pi != i { let old = pages[i].live.eraserRect; pages[i].live.eraser = nil; pages[i].live.dirty(old); cur = .erase(page: pi) }
                c.eraseAt(pi, Double(p.x), Double(p.y))
                pages[pi].live.eraserR = CGFloat(c.t.er.r / c.unit(pi))
                let was = pages[pi].live.eraserRect
                pages[pi].live.eraser = p
                pages[pi].live.dirty(was.union(pages[pi].live.eraserRect))
            }
        case .lasso(let i, var poly):
            for ct in all { let p = pagePoint(i, ct.location(in: content)); poly += [Double(p.x), Double(p.y)] }
            cur = .lasso(page: i, poly: poly)
            pages[i].live.lasso = poly; pages[i].live.dirty(pages[i].live.lassoRect)   // the outline only grows: its box covers old and new
        case .move(let base, let ss, let os, let start, let resize):
            let pv = pages[base.page], k = pv.bounds.width / Ink.PW
            let p = t.location(in: pv)
            let dx = Double((p.x - start.x) / k), dy = Double((p.y - start.y) / k)
            if resize {
                let w0 = base.box[2] - base.box[0], h0 = base.box[3] - base.box[1]
                let sc = max(0.1, max((w0 + dx) / max(w0, 1), (h0 + dy) / max(h0, 1)))
                c.transformSel(dx: 0, dy: 0, scale: sc, from: base, baseStrokes: ss, baseObjs: os, done: false, resize: true)
            } else {
                c.transformSel(dx: dx, dy: dy, scale: 1, from: base, baseStrokes: ss, baseObjs: os, done: false)
            }
        case .handle(let i, let base, let key, let ux, let uy):
            let pv = pages[i], k = pv.bounds.width / Ink.PW, p = t.location(in: pv)
            // (ux, uy) is the finger's offset from the shape's middle (the move handle) or from a graph's dot
            let x = Double(p.x / k) + ux, y = Double(p.y / k) + uy
            let cur = c.shpStroke ?? base
            c.applyShape(c.moved(cur, key, x, y, page: i), commit: false)
        }
    }

    /// The Pencil sends a first guess at pressure, then the real value a moment later: put the real one in.
    var pending: [Int: Int] = [:]
    func estimatedUpdate(_ touches: Set<UITouch>) {
        guard case .ink(let i, var s)? = cur, snapped == nil, i < pages.count else { pending.removeAll(); return }
        var lo = Int.max
        for t in touches {
            guard let u = t.estimationUpdateIndex?.intValue, let j = pending.removeValue(forKey: u), j * 3 + 2 < s.pts.count else { continue }
            s.pts[j * 3 + 2] = pressure(t); lo = min(lo, j)
        }
        guard lo != .max else { return }
        cur = .ink(page: i, stroke: s)
        let pv = pages[i], k = pv.bounds.width / Ink.PW
        pv.live.stroke = s
        // pen and highlighter are vector shapes: setting the stroke already reshaped them. Repainting the bitmap here
        // (as before) redrew and re-sent the whole live picture on almost every Pencil update — most of the main
        // thread's time while writing on an older iPad.
        if LiveLayer.vector(s) { return }
        // a corrected pressure changes the width from that point on, and smoothing reaches a few points back
        var r = CGRect.null, j = max(0, lo - 6)
        while j * 3 + 1 < s.pts.count { r = r.union(CGRect(x: s.pts[j * 3], y: s.pts[j * 3 + 1], width: 0, height: 0)); j += 1 }
        let w = CGFloat(max(s.w * 2.4 * k + 8, 24))
        pv.live.setNeedsDisplay(CGRect(x: r.minX * k - w, y: r.minY * k - w, width: r.width * k + w * 2, height: r.height * k + w * 2).offsetBy(dx: -pv.live.frame.minX, dy: -pv.live.frame.minY))
    }

    func inkEnded(_ t: UITouch, _ e: UIEvent, cancelled: Bool) {
        let t0 = CACurrentMediaTime()
        defer { InkStats.shared.add(.ended, CACurrentMediaTime() - t0); InkStats.shared.strokeEnded() }
        holdT?.cancel(); forceT?.cancel()
        // placing a part: a tap puts it level; a drag lays it along the drag (snapped to 0°, 45°, 90°…), centred between
        if let s = placeStart, let c = ctrl {
            placeStart = nil
            if s.0 < pages.count { pages[s.0].live.extra = []; pages[s.0].live.setNeedsDisplay() }
            guard !cancelled, s.0 < pages.count else { return }
            let pv = pages[s.0], k = pv.bounds.width / Ink.PW, q = t.location(in: pv)
            let e2 = CGPoint(x: q.x / k, y: q.y / k), d = hypot(e2.x - s.1.x, e2.y - s.1.y)
            if d > 24 {
                let deg = (Double(atan2(e2.y - s.1.y, e2.x - s.1.x)) * 180 / .pi / 45).rounded() * 45
                Addons.shared.place(at: CGPoint(x: (s.1.x + e2.x) / 2, y: (s.1.y + e2.y) / 2), page: s.0, editor: c, angle: deg)
            } else { Addons.shared.place(at: s.1, page: s.0, editor: c) }
            return
        }
        guard let c = ctrl, let cu = cur else { return }
        cur = nil
        defer { if !cancelled { c.endOneShot() } }       // a double-tapped tool lasts one stroke
        guard pageOK(cu) else { snapped = nil; return }
        let wasSnapped = snapped
        snapped = nil
        switch cu {
        case .handle:
            // (a tap on a dot changes nothing, so it's not an Undo step)
            if let s = c.shpStroke, c.shapeBefore != nil { c.applyShape(s, commit: true) }
        case .ink(let i, _) where wasSnapped == "addon":
            let h = addonHold; addonHold = nil
            pages[i].live.extra = []; pages[i].live.stroke = nil; pages[i].live.predicted = []
            if !cancelled, let h { Addons.shared.apply(h, page: i, editor: c) }
            pages[i].live.setNeedsDisplay()
        case .ink(let i, let s) where wasSnapped != nil:
            pages[i].live.stroke = nil; pages[i].live.predicted = []
            if cancelled { pages[i].live.setNeedsDisplay(); return }
            if Addons.shared.holdHooks { Addons.shared.noteStroke(s.id, page: i, doc: c.itemID) }
            pages[i].live.committed.append(s)
            c.commit(s, page: i)
            // a circle that snapped into an ellipse still works for circle-to-select
            loopCand = c.t.loopSel && s.kind == "ellipse" ? (i, s.id, stride(from: 0, to: s.pts.count, by: 3).flatMap { [s.pts[$0], s.pts[$0 + 1]] }, Date()) : nil
            // handles and menus open on a finger tap, not right after drawing
            pages[i].handOff([s.id])
        case .ink(let i, let s):
            let pv = pages[i], ruled = edge != nil
            edge = nil
            pv.live.predicted = []
            pv.live.stroke = nil
            if c.collab != nil { c.sendLive(nil, page: i) }      // (a cancelled one too: it stayed on everyone else's screen)
            if cancelled { pv.live.setNeedsDisplay(); return }
            // points for a fit: with the points card open, a Pencil tap on its graph drops a point there
            if c.fitDot(i, s) { pv.live.setNeedsDisplay(); return }
            if fitting, !["pen", "pencil", "hl", "marker"].contains(c.t.tool) { pv.live.setNeedsDisplay(); return }      // (the eraser or Select isn't a pen because of it)
            // the laser is never kept: it fades away a moment after the Pencil lifts
            if s.tool == "laser" { pv.live.addLaser(s); return }
            // a tap with the tape tool isn't a strip (it left an invisible sliver): on tape it lifts it, like a finger's
            if s.tool == "tape" {
                let b = Geo.ptsBox(s.pts)
                if max(b[2] - b[0], b[3] - b[1]) < 4 / c.unit(i) {
                    pv.live.setNeedsDisplay()
                    if let tp = c.tapeAt(i, s.pts[0], s.pts[1]) { c.toggleTape(tp, page: i) }
                    return
                }
            }
            // circle, then tap inside → select what was circled
            if let lc = loopCand, c.t.loopSel, s.tool == "pen" || s.tool == "pencil", lc.page == i, Date().timeIntervalSince(lc.t) < 3, s.count < 12 {
                let b = Geo.ptsBox(s.pts)
                if b[2] - b[0] < 16 && b[3] - b[1] < 16 && Geo.pip(lc.poly, s.pts[0], s.pts[1]) {
                    loopCand = nil
                    // only if the loop goes around something — otherwise your shape stays and the tap is just a dot
                    if c.circleSelect(page: i, loop: lc.id, poly: lc.poly) {
                        if c.t.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                        pv.live.setNeedsDisplay()
                        return
                    }
                }
            }
            if !ruled, Addons.shared.drawMode == nil, s.tool == "pen" || s.tool == "pencil", Geo.isScribble(s.pts, least: 10 / c.unit(i)), c.scribbleFill(s, page: i) {
                if c.t.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                loopCand = nil; pv.live.setNeedsDisplay(); return
            }
            if !ruled, c.t.scribble, Addons.shared.drawMode == nil, c.t.scribbleTools.contains(s.tool == "pencil" ? "pen" : s.tool), ["pen", "pencil", "hl", "marker"].contains(s.tool),
               c.scribbleErase(s.pts, page: i, tool: s.tool) {
                Counters.add("scribble")
                if c.t.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
                loopCand = nil; pv.live.setNeedsDisplay(); return
            }
            var s = s
            if s.tool == "pen", s.kind == nil { s.pts = Geo.finishPen(s.pts, smooth: c.t.pen.smooth ?? 0, taper: c.t.pen.taper == true) }
            if s.tool == "tape" { s.pts = TapeDraw.straight(s.pts) }
            if LiveLayer.vector(s) { pv.live.hold(s) } else { pv.live.committed.append(s) }
            c.commit(s, page: i)
            if Addons.shared.holdHooks { Addons.shared.noteStroke(s.id, page: i, doc: c.itemID) }
            loopCand = c.t.loopSel && (s.tool == "pen" || s.tool == "pencil") && Geo.isLoop(s.pts) ? (i, s.id, stride(from: 0, to: s.pts.count, by: 3).flatMap { [s.pts[$0], s.pts[$0 + 1]] }, Date()) : nil
            if s.tool == "pen" || s.tool == "pencil", Addons.shared.hooks { Addons.shared.onStroke(s, page: i, editor: c) }
            pv.handOff([s.id])
            pv.live.setNeedsDisplay()
        case .erase:
            for p in pages where p.live.eraser != nil { p.live.eraser = nil; p.live.setNeedsDisplay() }
            clearHover()
            c.eraseEnd()
        case .lasso(let i, let poly):
            pages[i].live.lasso = []; pages[i].live.setNeedsDisplay()
            if !cancelled { c.finishLasso(poly, page: i) }
        case .move(let base, let ss, let os, let start, let resize):
            let pv = pages[base.page], k = pv.bounds.width / Ink.PW
            let p = t.location(in: pv)
            let dx = Double((p.x - start.x) / k), dy = Double((p.y - start.y) / k)
            // (the resize dot only tapped: nothing changed, so no step either)
            if abs(dx) < 0.5 && abs(dy) < 0.5 && (!resize || c.moveBefore == nil) {
                // barely moved: put everything back where it was (the sliding picture is on the main view, also from the magnifier)
                c.moveBefore = nil
                if let cv = c.canvas, cv.hasSnapshot(base.page) { c.sel?.box = base.box; cv.endLiveShape(base.page); cv.refreshSel(); refreshSel() }
                return
            }
            if resize {
                let w0 = base.box[2] - base.box[0], h0 = base.box[3] - base.box[1]
                let sc = max(0.1, max((w0 + dx) / max(w0, 1), (h0 + dy) / max(h0, 1)))
                c.transformSel(dx: 0, dy: 0, scale: sc, from: base, baseStrokes: ss, baseObjs: os, done: true, resize: true)
            } else {
                // let go over another page: the selection moves onto that page, where you dropped it
                let fi = pages[base.page].frame, kk = fi.width / Ink.PW
                if !cancelled, kk > 0, c.sel != nil, let hit = pageAt(t.location(in: content)), hit.0 != base.page, hit.0 < pages.count {
                    let fj = pages[hit.0].frame, from = c.moveBefore ?? c.snap(base.page)
                    c.transformSel(dx: dx, dy: dy, scale: 1, from: base, baseStrokes: ss, baseObjs: os, done: true, record: false)
                    c.moveSelection(to: hit.0, dx: Double((fi.minX - fj.minX) / kk), dy: Double((fi.minY - fj.minY) / kk), from: from)
                } else {
                    c.transformSel(dx: dx, dy: dy, scale: 1, from: base, baseStrokes: ss, baseObjs: os, done: true)
                }
            }
        }
    }

    /// A finger's line that has hardly moved yet (a second finger landing turns it into a gesture).
    var justStarted: Bool {
        guard case .ink(let i, let s)? = cur, i < pages.count, snapped == nil else { return false }
        let b = Geo.ptsBox(s.pts), k = Double(pages[i].bounds.width / Ink.PW * zoomScale)
        return max(b[2] - b[0], b[3] - b[1]) * k < 24
    }
    /// What's in progress stops without an end: its gesture was switched off. What it changed is kept as a step.
    func cutOff() {
        holdT?.cancel(); forceT?.cancel(); snapped = nil; edge = nil; placeStart = nil
        for p in pages {
            p.live.stroke = nil; p.live.predicted = []; p.live.extra = []; p.live.lasso = []; p.live.eraser = nil
            p.live.setNeedsDisplay()
        }
        cutOffDrag()
        if cur != nil { cur = nil; ctrl?.closeEdits { _ in true } }
    }
    /// A selection or shape being dragged stays where the page has it, and the drag is over.
    func cutOffDrag() {
        guard let c = ctrl, let cu = cur, pageOK(cu) else { return }
        switch cu {
        case .move(let base, _, _, _, let resize):
            cur = nil
            if !resize { c.sel?.box = base.box }        // (a plain move only slides a picture until it's let go)
            c.canvas?.endLiveShape(base.page)
            c.closeEdits { _ in true }
        case .handle(let i, _, _, _, _):
            cur = nil
            c.canvas?.endLiveShape(i)
            c.closeEdits { _ in true }
        default: break
        }
    }

    // MARK: finger gestures
    @objc func twoTap() { ctrl?.runGest(Settings.shared.t.g.tap2) }
    @objc func threeTap() { ctrl?.runGest(Settings.shared.t.g.tap3) }
    // on a selection, two-finger hold duplicates it and three-finger hold copies it (Settings → Gestures → Selection)
    private var selShort: Bool { ctrl?.sel != nil && Settings.shared.t.g.selShort != false }
    @objc func dTap2() { multi(Settings.shared.t.g.dtap2) }
    @objc func dTap3() { multi(Settings.shared.t.g.dtap3) }
    @objc func hold2(_ r: UILongPressGestureRecognizer) { if r.state == .began { multi(selShort ? "dup" : Settings.shared.t.g.hold2) } }
    @objc func hold3(_ r: UILongPressGestureRecognizer) { if r.state == .began { multi(selShort ? "copy" : Settings.shared.t.g.hold3) } }
    /// The newer gestures stay on while reading only, but then just do things that don't change the page.
    private func multi(_ a: String?) {
        guard let a, a != "none", let c = ctrl else { return }
        if c.viewOnly && !EditorController.readSafe.contains(a) { return }
        if t2haptic { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
        c.runGest(a)
    }
    private var t2haptic: Bool { Settings.shared.t.haptics }
    /// Zoom in to 2× around the middle of the screen, or back out to fit.
    func zoomToggle() {
        if zoomScale > 1.05 { setZoomScale(1, animated: true); return }
        let mid = CGPoint(x: (contentOffset.x + bounds.width / 2) / zoomScale, y: (contentOffset.y + bounds.height / 2) / zoomScale)
        let s = min(CGFloat(Settings.shared.t.zoomTo), maximumZoomScale), w = bounds.width / s, h = bounds.height / s
        zoom(to: CGRect(x: mid.x - w / 2, y: mid.y - h / 2, width: w, height: h), animated: true)
    }
    @objc func dTap() { let a = Settings.shared.t.g.dtap; if a != "none" { ctrl?.runGest(a) } }
    @objc func oneTap(_ g: UITapGestureRecognizer) {
        guard let c = ctrl else { return }
        let pt = g.location(in: content)
        if Addons.shared.pending != nil, let h = pageAt(pt) { Addons.shared.place(at: h.1, page: h.0, editor: c); return }
        // this pane is now the one in use. Only set what changed: setting a @Published value, even to the same thing,
        // rebuilds every view that watches the editor (all the bars) — this ran on every pen-down
        UIState.shared.editor = c; if c.fly != nil { c.fly = nil }
        InkStats.shared.watch(c); InkStats.shared.watch(c.pulse); InkStats.shared.watch(UIState.shared); InkStats.shared.watch(Settings.shared)
        // a tap on tape shows what's under it (and a second tap covers it again)
        if c.sel == nil, let h = pageAt(pt), let tp = c.tapeAt(h.0, Double(h.1.x), Double(h.1.y)) { c.toggleTape(tp, page: h.0); return }
        if let s = c.sel {
            // a tap inside the selection keeps it; anywhere else drops it and acts on what was tapped
            if let h = pageAt(pt), h.0 == s.page {
                let x = Double(h.1.x), y = Double(h.1.y)
                if x >= s.box[0] - 6 && x <= s.box[2] + 6 && y >= s.box[1] - 6 && y <= s.box[3] + 6 { return }
            }
            c.clearSel()
        }
        guard Settings.shared.t.g.tap != "none", let hit = pageAt(pt) else { return }
        let (i, p) = hit
        // with the recordings open, a tap on writing plays what was being said then
        if c.audioOpen, Recorder.shared.item == nil, let at = c.heardAt(i, Double(p.x), Double(p.y)), c.player.hear(at, c) { return }
        // a link from a PDF: the web page in the side window, or the page it points to
        if let o = c.linkAt(i, Double(p.x), Double(p.y)), let l = o.link {
            if l.hasPrefix("note:") { c.follow(l) }
            else if l.hasPrefix("page:"), let n = Int(l.dropFirst(5)) { jump(page: c.nb.pages.firstIndex { $0.pdf == n - 1 } ?? max(0, min(c.nb.pages.count - 1, n - 1)), y: nil) }     // (the PDF's page, wherever it is now)
            else if let u = URL(string: l) { UIState.shared.openWeb(u) }
            return
        }
        // a table: the cell opens for editing (the lasso still picks the table up to move it)
        if c.t.tool != "lasso", let o = c.sheetAt(i, Double(p.x), Double(p.y)) { c.tapSheet(i, o, Double(p.x), Double(p.y)); return }
        // a video link opens the video at its moment (with the text tool, it edits like any text)
        if c.t.tool != "text", let o = c.textAt(i, Double(p.x), Double(p.y), locked: true), let l = o.link, let u = URL(string: l) { UIState.shared.openVideo(u); return }
        if c.t.tool == "text" || c.textAt(i, Double(p.x), Double(p.y)) != nil { c.beginText(i, x: Double(p.x), y: Double(p.y)); return }
        // with the points card open, a tap on its graph adds a point there
        if c.fitting(i, Double(p.x), Double(p.y)) { var s = Stroke(); s.pts = [Double(p.x), Double(p.y), 0.5]; _ = c.fitDot(i, s); return }
        // a graph or one of its lines: its menu (a tap anywhere else closes an open shape)
        if let g = c.graphTap(i, Double(p.x), Double(p.y)) { c.openGraph(i, g); return }
        // a finger tap never selects ink (that's a hold on a shape now); it only closes an open shape
        if c.shp != nil { c.closeShape() }
    }

    /// Comment markers in each page's right margin, in the editor's coordinates.
    func refreshPins() {
        guard let c = ctrl else { return }
        let show = Settings.shared.t.showComments
        var out: [CmPin] = []
        let byPage = show ? Dictionary(grouping: c.nb.comments, by: \.page) : [:]      // once, not a full scan per page per frame
        for (i, pv) in pages.enumerated() {
            let k = pv.bounds.width / Ink.PW
            var lastY: CGFloat = -99, list: [(String, CGFloat, String, Bool)] = []
            if pv.onPin == nil { pv.onPin = { [weak self] id in guard let c = self?.ctrl else { return }; c.cmToggle(id); self?.refreshPins() } }   // tapping a marker again closes it
            if pv.onFloat == nil { pv.onFloat = { [weak self] id, keep in guard let c = self?.ctrl else { return }; if keep { c.keepFloat(page: i, id) } else { c.removeFloat(page: i, id) } } }
            if !pv.chips.subviews.isEmpty { refreshFloat(i) }
            if show {
                for cm in (byPage[i] ?? []).sorted(by: { $0.y < $1.y }) {
                    let y = max(CGFloat(cm.box?[1] ?? cm.y) * k - 4, lastY + 30 / max(zoomScale, 0.01)); lastY = y
                    list.append((cm.id, y, cm.color, !cm.ink.isEmpty))
                    // only the open comment's anchor is needed by the popover
                    if c.cmOpens.contains(cm.id) {
                        let p = pv.convert(CGPoint(x: pv.bounds.width - 21, y: y + 14), to: self)
                        out.append(CmPin(id: cm.id, pt: CGPoint(x: p.x - contentOffset.x, y: p.y - contentOffset.y), color: cm.color, ink: !cm.ink.isEmpty))
                    }
                }
            }
            pv.setPins(list, zoom: zoomScale)
        }
        // an open comment's card follows its pin: published every scroll frame, that rebuilt the whole editor view each
        // frame. While the page moves the card steps aside; it's placed again when the page settles.
        if out != c.cmPins, !quiet { c.cmPins = out }
    }

    /// Shape handles and the shape bar position.
    func refreshShape() {
        guard let c = ctrl else { return }
        for p in pages where !p.live.handles.isEmpty || p.live.moveHandle != nil { p.live.handles = []; p.live.moveHandle = nil; p.live.setNeedsDisplay() }
        guard let sh = c.shp, sh.page < pages.count, let s = c.shpStroke else {
            if c.shpRect != nil { c.shpRect = nil }; if c.graphRect != nil { c.graphRect = nil }; roomBelowGraph(0); return
        }
        let pv = pages[sh.page], k = pv.bounds.width / Ink.PW
        if s.kind != nil, Settings.shared.t.dotsOn(Plots.inGraph(s) ? "graph" : "shape") {
            let hs = c.handles(s, page: sh.page)
            pv.live.handles = hs.filter { $0.0 != "m" }.map { CGPoint(x: $0.1, y: $0.2) }
            pv.live.moveHandle = hs.first { $0.0 == "m" }.map { CGPoint(x: $0.1, y: $0.2) }
            pv.live.handleColor = Hex.lum(s.color) < 0.5 ? .white : UIColor(hex: "#1c1c1f")
        }
        pv.live.setNeedsDisplay()
        let b = Geo.bb(s)
        let r = CGRect(x: CGFloat(b[0]) * k, y: CGFloat(b[1]) * k, width: CGFloat(b[2] - b[0]) * k, height: CGFloat(b[3] - b[1]) * k)
        let vis = pv.convert(r, to: self).offsetBy(dx: -contentOffset.x, dy: -contentOffset.y)
        if c.shpRect != vis && !quiet { c.shpRect = vis }
        // the graph's whole box (its axes), for the menus that sit above and below it
        let ax: Stroke? = s.kind == "axes" ? s : Plots.isPart(s) ? c.axesByID(sh.page, s.geo?.gid) : nil
        if let a = ax, let g0 = a.geo {
            var g = g0; Shapes.normAxes(&g)
            let gb = Shapes.box("axes", g)
            let gr = CGRect(x: CGFloat(gb[0]) * k, y: CGFloat(gb[1]) * k, width: CGFloat(gb[2] - gb[0]) * k, height: CGFloat(gb[3] - gb[1]) * k)
            let gv = pv.convert(gr, to: self).offsetBy(dx: -contentOffset.x, dy: -contentOffset.y)
            if c.graphRect != gv && !quiet { c.graphRect = gv }
        } else if c.graphRect != nil { c.graphRect = nil }
    }
    /// Room under the open graph for its curve card: the page scrolls up (into the space below the last page if it
    /// has to) so the card sits under the graph without covering it. 0 gives the room back.
    private var dockRoom: CGFloat = 0
    func roomBelowGraph(_ h: CGFloat) {
        guard !isMirror else { return }
        guard h > 0, let r = ctrl?.graphRect else {
            if dockRoom > 0 { dockRoom = 0; centerContent() }
            return
        }
        let need = r.maxY + 10 + h + 12 - bounds.height
        guard need > 1 else { return }
        dockRoom = max(dockRoom, need + 20)
        centerContent()
        let maxY = contentSize.height - bounds.height + contentInset.bottom
        setContentOffset(CGPoint(x: contentOffset.x, y: min(maxY, contentOffset.y + need)), animated: true)
    }
    /// How much of the right side the graph panel covers.
    private var sideRoom: CGFloat = 0
    /// The graph panel opened, closed or changed its width: the open graph moves out from under it.
    func clearOfPanel() {
        guard !isMirror, let c = ctrl else { return }
        let edge = c.sideX.map { convert(CGPoint(x: $0, y: 0), from: nil).x - contentOffset.x } ?? bounds.width
        sideRoom = max(0, bounds.width - edge)
        centerContent()
        DispatchQueue.main.async { [weak self] in
            guard let self, let c = self.ctrl, c.sideX != nil, let r = c.graphRect else { return }
            let need = min(r.maxX + 96 - edge, max(0, r.minX - 110))        // (with room for the equations written beside it)
            guard need > 1 else { return }
            let most = self.contentSize.width - self.bounds.width + self.contentInset.right
            self.setContentOffset(CGPoint(x: min(most, self.contentOffset.x + need), y: self.contentOffset.y), animated: true)
        }
    }
    /// Room over the open graph for its settings card: the page scrolls down when there's none above it (or up, when the
    /// graph is at the very top, so the card goes under it).
    func roomAboveGraph(_ h: CGFloat) {
        guard !isMirror, h > 0, let r = ctrl?.graphRect else { return }
        let need = 20 + h - r.minY
        guard need > 1, r.maxY + 10 + h + 8 > bounds.height else { return }
        if contentOffset.y - need >= -contentInset.top { setContentOffset(CGPoint(x: contentOffset.x, y: contentOffset.y - need), animated: true) } else { roomBelowGraph(h) }
    }
    var fingerLasso: (Int, [Double])?
    /// A finger hold: on a shape (or a picture or text box) it selects it — any ink too, with "Selects anything"
    /// in Settings → Gestures. On empty paper it opens the page menu (paste…). Nothing else: no finger lasso.
    @objc func hold(_ g: UILongPressGestureRecognizer) {
        let mode = Settings.shared.t.g.hold
        guard let c = ctrl, mode != "none", g.state == .began, !isDragging, !isDecelerating, let hit = pageAt(g.location(in: content)) else { return }
        let (i, p) = hit
        if c.selectAt(i, Double(p.x), Double(p.y), anyInk: mode == "all") {
            if c.t.haptics { UIImpactFeedbackGenerator(style: .medium).impactOccurred() }
            return
        }
        c.clearSel()
        pageMenu(page: i, at: p, view: g.location(in: self))
    }
    // MARK: hold on empty paper → a menu
    private var menuSpot: (Int, CGPoint)?
    private lazy var editMenu: UIEditMenuInteraction = { let m = UIEditMenuInteraction(delegate: self); addInteraction(m); return m }()
    func pageMenu(page i: Int, at p: CGPoint, view: CGPoint) {
        menuSpot = (i, p)
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        editMenu.presentEditMenu(with: UIEditMenuConfiguration(identifier: nil, sourcePoint: view))
    }
    func editMenuInteraction(_ interaction: UIEditMenuInteraction, menuFor configuration: UIEditMenuConfiguration, suggestedActions: [UIMenuElement]) -> UIMenu? {
        guard let c = ctrl, let (i, p) = menuSpot else { return nil }
        var items: [UIMenuElement] = []
        if EditorController.clips.first != nil {
            items.append(UIAction(title: "Paste", image: UIImage(systemName: "doc.on.clipboard")) { _ in c.paste(at: (i, Double(p.x), Double(p.y))) })
        }
        if UIPasteboard.general.hasImages {
            items.append(UIAction(title: "Paste picture", image: UIImage(systemName: "photo.badge.plus")) { _ in c.pasteSystem(page: i, x: Double(p.x), y: Double(p.y)) })
        } else if UIPasteboard.general.hasStrings {
            items.append(UIAction(title: EditorController.clips.first == nil ? "Paste text" : "Paste text from other apps", image: UIImage(systemName: "doc.on.clipboard")) { _ in c.pasteSystem(page: i, x: Double(p.x), y: Double(p.y)) })
        }
        if i < c.nb.pages.count, c.nb.pages[i].strokes.contains(where: { $0.ai != nil }) || c.nb.pages[i].images.contains(where: { $0.ai != nil }) {
            items.append(UIMenu(title: "AI marks", image: UIImage(systemName: "sparkle"), children: [
                UIAction(title: "Keep on this page", image: UIImage(systemName: "checkmark")) { _ in c.keepFloat(page: i) },
                UIAction(title: "Remove from this page", image: UIImage(systemName: "xmark"), attributes: .destructive) { _ in c.removeFloat(page: i) },
            ]))
        }
        items.append(UIAction(title: "Select all", image: UIImage(systemName: "checkmark.circle")) { _ in c.selectAllOnPage(i) })
        items.append(UIAction(title: "Text", image: UIImage(systemName: "textformat")) { _ in c.beginText(i, x: Double(p.x), y: Double(p.y)) })
        // the page itself: everything you'd do to it, without opening the index
        if i < c.nb.pages.count {
            let pid = c.nb.pages[i].id, n = c.nb.pages.count
            var pageItems: [UIMenuElement] = [
                UIAction(title: "New page after", image: UIImage(systemName: "doc.badge.plus")) { _ in c.addPage(after: i) },
                UIAction(title: "Insert PDF after…", image: UIImage(systemName: "doc.richtext")) { _ in c.pdfAsk = i },
                UIAction(title: "Duplicate page", image: UIImage(systemName: "plus.square.on.square")) { _ in c.dupPage(i) },
            ]
            var moves: [UIMenuElement] = []
            if i > 0 { moves.append(UIAction(title: "Up one", image: UIImage(systemName: "arrow.up")) { _ in c.movePages([pid], before: i - 1) }) }
            if i < n - 1 { moves.append(UIAction(title: "Down one", image: UIImage(systemName: "arrow.down")) { _ in c.movePages([pid], before: i + 2) }) }
            if i > 0 { moves.append(UIAction(title: "To start", image: UIImage(systemName: "arrow.up.to.line")) { _ in c.movePages([pid], before: 0) }) }
            if i < n - 1 { moves.append(UIAction(title: "To end", image: UIImage(systemName: "arrow.down.to.line")) { _ in c.movePages([pid], before: n) }) }
            if !moves.isEmpty { pageItems.append(UIMenu(title: "Move page", image: UIImage(systemName: "arrow.up.arrow.down"), children: moves)) }
            pageItems.append(UIAction(title: "All pages…", image: UIImage(systemName: "square.grid.2x2")) { _ in withAnimation(Motion.panel) { c.fly = "index" } })
            if n > 1 { pageItems.append(UIAction(title: "Delete page", image: UIImage(systemName: "trash"), attributes: .destructive) { _ in c.deletePages([pid]) }) }
            items.append(UIMenu(title: "Page \(i + 1)", image: UIImage(systemName: "doc"), children: pageItems))
        }
        let adds = Addons.shared.list.filter { $0.on && !($0.buttons ?? []).isEmpty }
        if !adds.isEmpty {
            // one menu per add-on; a part goes where you held
            items.append(UIMenu(title: "Add-ons", image: UIImage(systemName: "puzzlepiece.extension"), children: adds.map { a in
                UIMenu(title: a.name, image: AddonIcon.uiImage(a.icon), children: (a.buttons ?? []).map { b in
                    UIAction(title: b.name + ((b.fields ?? []).isEmpty ? "" : "…"), image: AddonIcon.uiImage(a.icon(b))) { _ in
                        if b.place == true { Addons.shared.pending = .init(addon: a.id, function: b.function, name: b.name); Addons.shared.place(at: CGPoint(x: p.x, y: p.y), page: i, editor: c) }
                        else { Addons.shared.press(a, b.function) }
                    }
                })
            }))
        }
        return UIMenu(children: items)
    }
    func clearHover() { for p in pages where p.live.hover != nil { let r = p.live.hoverRect; p.live.hover = nil; p.live.dirty(r) } }
    @objc func hovered(_ g: UIHoverGestureRecognizer) {
        guard let c = ctrl else { return }
        Awake.shared.pencil()
        peekTape(g)
        // the laser's dot follows the Pencil whatever the hover-preview setting
        let laser = c.t.tool == "laser"
        guard (Settings.shared.t.hoverPreview && !Power.lite) || laser, ink.touch == nil, g.state == .began || g.state == .changed, let hit = pageAt(g.location(in: content)) else { clearHover(); return }
        for (j, pv) in pages.enumerated() where j != hit.0 && pv.live.hover != nil { let r = pv.live.hoverRect; pv.live.hover = nil; pv.live.dirty(r) }
        let (i, p) = hit
        let tool = c.t.tool
        let r: CGFloat, col: String
        switch tool {
        case "eraser": r = CGFloat(c.t.er.r / c.unit(i)); col = "#3c3c43"
        case "hl": r = CGFloat(c.t.hl.w / 2 / c.unit(i)); col = c.t.hl.color
        case "pen": r = CGFloat(max(1.5, c.t.pen.w * 0.6) / c.unit(i)); col = c.t.pen.color
        case "laser": r = CGFloat(4 / c.unit(i)); col = "#ff3b30"
        default: clearHover(); return
        }
        let was = pages[i].live.hoverRect
        pages[i].live.hover = (p, r, col)
        pages[i].live.dirty(was.union(pages[i].live.hoverRect))
    }

    /// The Pencil hovering over tape peeks under it (without uncovering it).
    private func peekTape(_ g: UIHoverGestureRecognizer) {
        guard let c = ctrl else { return }
        var now: (String, Int, [Double])?
        if g.state == .began || g.state == .changed, let h = pageAt(g.location(in: content)), let s = c.tapeAt(h.0, Double(h.1.x), Double(h.1.y)) { now = (s.id, h.0, Geo.bb(s)) }
        guard now?.0 != c.tapePeek?.id else { return }
        let old = c.tapePeek
        c.tapePeek = now.map { (id: $0.0, page: $0.1, box: $0.2) }
        if let o = old, o.page < pages.count { refresh(o.page, rect: o.box) }
        if let n = c.tapePeek { refresh(n.page, rect: n.box) }
    }
    /// Opens the quick menu (tools and presets) where the pencil is hovering, or mid-screen if it isn't.
    /// Only one canvas answers the Pencil's tap or squeeze: the one it's hovering over, or with no hover
    /// the one last written on (so the quick view and split view don't each open their own menu).
    func ownsPencil(_ at: CGPoint?) -> Bool {
        guard let c = ctrl, let w = window else { return false }
        // the quick view sits on top of the main page, so "inside my bounds" is true for both:
        // ask the window which view is actually under the Pencil
        if let at {
            guard bounds.contains(at), !c.viewOnly else { return false }
            return w.hitTest(convert(at, to: w), with: nil)?.isDescendant(of: self) == true
        }
        if c.inPeek || c.viewOnly { return false }
        if let e = UIState.shared.editor, !e.gone, e !== c, e.canvas?.window != nil, !e.inPeek { return false }
        return true
    }

    /// When a ring last opened, on any canvas: the main page and the side window each get the Pencil's squeeze,
    /// so the second one to hear it within a moment stays shut instead of opening a second ring.
    static var quickOpened = Date.distantPast
    func quickMenu(_ at: CGPoint?) {
        guard let c = ctrl else { return }
        if c.quick == nil {
            guard Date().timeIntervalSince(Self.quickOpened) > 0.35 else { return }
            Self.quickOpened = Date()
            for e in UIState.shared.editors.allObjects where e !== c && e.quick != nil { e.quick = nil }
        }
        let p = at.map { convert($0, to: nil) } ?? CGPoint(x: window?.bounds.midX ?? 400, y: window?.bounds.midY ?? 400)
        c.quick = c.quick == nil ? p : nil
        if c.t.haptics { UIImpactFeedbackGenerator(style: .light).impactOccurred() }
    }
    // MARK: Apple Pencil double-tap / squeeze
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveTap tap: UIPencilInteraction.Tap) {
        guard let c = ctrl, ownsPencil(tap.hoverPose?.location) else { return }
        if Settings.shared.t.g.ptap == "quick" { quickMenu(tap.hoverPose?.location); return }
        if let a = Settings.shared.t.g.ptap, a != "system" { c.runGest(a); return }
        switch UIPencilInteraction.preferredTapAction {
        case .switchPrevious: c.runGest("last")
        case .showColorPalette, .showInkAttributes: c.fly = c.fly == "tool" ? nil : "tool"
        case .ignore: break
        default: c.runGest("eraser")
        }
    }
    func pencilInteraction(_ interaction: UIPencilInteraction, didReceiveSqueeze squeeze: UIPencilInteraction.Squeeze) {
        guard squeeze.phase == .ended, let c = ctrl, ownsPencil(squeeze.hoverPose?.location) else { return }
        if (Settings.shared.t.g.psq ?? "quick") == "quick" { quickMenu(squeeze.hoverPose?.location); return }
        if let a = Settings.shared.t.g.psq, a != "system" { c.runGest(a); return }
        switch UIPencilInteraction.preferredSqueezeAction {
        case .switchPrevious: c.runGest("last")
        case .ignore: break
        default: c.fly = c.fly == "tool" ? nil : "tool"
        }
    }

    // MARK: typed text
    func editText(_ i: Int, _ o: PageObject) {
        guard i < pages.count else { return }
        let pv = pages[i], k = pv.bounds.width / Ink.PW
        let least = 40 / textUnit(i)
        let tv = UITextView(frame: CGRect(x: o.x * k, y: o.y * k, width: max(least, o.w) * k, height: max(o.h, (o.size ?? 18) * 1.4) * k))
        tv.backgroundColor = UIColor(hex: "#0a84ff", alpha: 0.05)
        tv.layer.borderColor = UIColor(hex: "#0a84ff").cgColor; tv.layer.borderWidth = 1; tv.layer.cornerRadius = 4
        tv.textContainerInset = .zero; tv.textContainer.lineFragmentPadding = 0
        // a sticky note types on its own colour, inside its margin
        if let f = o.fill { tv.backgroundColor = UIColor(hex: f); let p = CGFloat(o.pad ?? 0) * k; tv.textContainerInset = UIEdgeInsets(top: p, left: p, bottom: p, right: p); tv.layer.cornerRadius = min(8, CGFloat(o.w) * 0.04) * k }
        tv.isScrollEnabled = false
        tv.autocorrectionType = .default
        tv.attributedText = TextStyle.attributed(o, scale: k)
        tv.typingAttributes = TextStyle.typing(tv.attributedText.length > 0 ? tv.attributedText.attributes(at: tv.attributedText.length - 1, effectiveRange: nil) : [:], o, k)
        tv.delegate = self
        pv.addSubview(tv)
        textView = tv; textDraft = o; textPage = i; textAtK = k
        let mv = TextGrip(kind: .move), wd = TextGrip(kind: .width)
        mv.onDrag = { [weak self] d, end in self?.moveText(d, end) }
        wd.onDrag = { [weak self] d, end in self?.widenText(d, end) }
        pv.addSubview(mv); pv.addSubview(wd)
        grips = [mv, wd]
        fitText()
        refresh(i)
        tv.becomeFirstResponder()
    }
    private var textDraft: PageObject? { didSet { if ctrl?.textDraft != textDraft { ctrl?.textDraft = textDraft } } }
    private var textPage = 0
    private var grips: [TextGrip] = []
    private var gripStart: CGRect = .zero

    /// A whiteboard's or booklet's scale: sizes below are for a normal page.
    private func textUnit(_ i: Int) -> Double { ctrl?.unit(i) ?? 1 }
    private var textAtK: CGFloat = 1          // the page's width (as `textK`) the open box is laid out for
    /// The pages changed size while you type (the iPad turned, the side window opened): the box goes with its page. It
    /// stayed where it was on screen, so it came out moved, and wider or narrower, when you finished.
    private func rescaleText() {
        guard let tv = textView, let d = textDraft, textAtK > 0, textPage < pages.count else { return }
        let k = textK, f = k / textAtK
        guard k > 0, abs(f - 1) > 0.0001 else { return }
        textAtK = k
        tv.frame = CGRect(x: tv.frame.minX * f, y: tv.frame.minY * f, width: tv.frame.width * f, height: tv.frame.height * f)
        if d.fill != nil { let p = CGFloat(d.pad ?? 0) * k; tv.textContainerInset = UIEdgeInsets(top: p, left: p, bottom: p, right: p) }
        restyleText()
    }
    private var textK: CGFloat { textPage < pages.count ? pages[textPage].bounds.width / Ink.PW : 1 }

    /// Grows the box to fit: wider until the margin (for boxes that haven't been sized by hand), then taller.
    func fitText() {
        guard let tv = textView, let d = textDraft else { return }
        let k = textK
        if d.autoW == true {
            var m = d; m.text = tv.text
            m.runs = TextStyle.runs(tv.attributedText, base: d)
            // an empty box still has room to see and tap; it grows with the text up to the margin
            let u = textUnit(textPage)
            let floor = ((tv.text ?? "").isEmpty ? 140.0 : 40.0) / u
            // (on a booklet's left page, the margin is at the fold)
            let x = Double(tv.frame.minX / k), left = ctrl?.nb.pages[safe: textPage]?.booklet == true && x < Page.fold - 40 / u
            let w = min(max(floor, TextStyle.naturalWidth(m)), max(40 / u, (left ? Page.fold : Double(Ink.PW)) - x - 20 / u))
            tv.frame.size.width = CGFloat(w) * k
        }
        let fit = tv.sizeThatFits(CGSize(width: tv.bounds.width, height: .greatestFiniteMagnitude))
        // (a sticky note stays the card it is: it shrank to a strip around one line while you typed)
        let card: CGFloat = d.fill != nil ? tv.bounds.width * 0.62 : 0
        tv.frame.size.height = max(fit.height, CGFloat(d.size ?? 18) * 1.3 * k, card)
        placeGrips()
        if kbOverlap > 0 { keepTextVisible() }
    }
    func placeGrips() {
        guard let tv = textView, grips.count == 2 else { return }
        let s = 30 / max(zoomScale, 0.3)
        grips[0].frame = CGRect(x: tv.frame.midX - s / 2, y: tv.frame.minY - s - 4 / max(zoomScale, 0.3), width: s, height: s)
        grips[1].frame = CGRect(x: tv.frame.maxX - s * 0.3, y: tv.frame.midY - s * 0.6, width: s * 0.6, height: s * 1.2)
        refreshTextRect()
    }
    func refreshTextRect() {
        guard let c = ctrl else { return }
        if let tv = textView, textPage < pages.count {
            let r = pages[textPage].convert(tv.frame.insetBy(dx: -6, dy: -40 / max(zoomScale, 0.3)), to: self).offsetBy(dx: -contentOffset.x, dy: -contentOffset.y)
            if c.textRect != r && !quiet { c.textRect = r }
        } else if c.textRect != nil { c.textRect = nil }
    }
    private func snapText(_ p: CGPoint) -> CGPoint {
        guard Settings.shared.t.text.grid, let c = ctrl, textPage < c.nb.pages.count else { return p }
        let k = textK
        guard let g = c.pgrid(textPage, x: Double(p.x / k)) else { return p }
        let gr = Shapes.Grid(gx: g.gx, gy: g.gy, ox: g.ox, oy: g.oy)
        let sx = gr.ox + ((Double(p.x / k) - gr.ox) / gr.gx).rounded() * gr.gx, sy = gr.oy + ((Double(p.y / k) - gr.oy) / gr.gy).rounded() * gr.gy
        return CGPoint(x: CGFloat(sx) * k, y: CGFloat(sy) * k)
    }
    func moveText(_ d: CGPoint?, _ end: Bool) {
        guard let tv = textView else { return }
        guard let d else { gripStart = tv.frame; return }
        let k = textK, pw = Ink.PW * k, ph = (textPage < pages.count ? pages[textPage].bounds.height : 2000)
        var o = CGPoint(x: gripStart.minX + d.x, y: gripStart.minY + d.y)
        o.x = min(max(o.x, 0), max(0, pw - tv.frame.width)); o.y = min(max(o.y, 0), max(0, ph - tv.frame.height))
        if end { o = snapText(o) }
        tv.frame.origin = o
        if end { fitText() } else { placeGrips() }
    }
    func widenText(_ d: CGPoint?, _ end: Bool) {
        guard let tv = textView else { return }
        guard let d else { gripStart = tv.frame; textDraft?.autoW = false; return }
        let k = textK
        tv.frame.size.width = min(max(40 * k / CGFloat(textUnit(textPage)), gripStart.width + d.x), Ink.PW * k - tv.frame.minX)
        fitText()
    }

    // formatting, from the text bar
    private func restyleText(keep sel: NSRange? = nil) {
        guard let tv = textView, let d = textDraft else { return }
        let r = sel ?? tv.selectedRange
        TextStyle.restyle(tv.textStorage, d, textK)
        let at: [NSAttributedString.Key: Any] = tv.textStorage.length == 0 ? [:] :
            tv.textStorage.attributes(at: max(0, min(r.location, tv.textStorage.length) - (r.location > 0 ? 1 : 0)), effectiveRange: nil)
        var keys = tv.typingAttributes; for (kk, v) in at where kk == .paragraphStyle { keys[kk] = v }
        tv.typingAttributes = TextStyle.typing(keys, d, textK)
        tv.selectedRange = r
        fitText()
    }
    func textSet(_ f: (inout PageObject) -> Void) {
        guard var d = textDraft else { return }
        f(&d); textDraft = d; restyleText()
    }
    func textToggle(_ key: String) {
        guard let tv = textView, var d = textDraft else { return }
        let K = key == "b" ? TextStyle.kB : key == "i" ? TextStyle.kI : TextStyle.kU
        let r = tv.selectedRange
        if r.length > 0 {
            let cur = tv.textStorage.attribute(K, at: r.location, effectiveRange: nil) as? Bool ?? false
            tv.textStorage.addAttribute(K, value: !cur, range: r)
        } else {
            let cur = (key == "b" ? d.bold : key == "i" ? d.italic : d.underline) == true
            if key == "b" { d.bold = !cur } else if key == "i" { d.italic = !cur } else { d.underline = !cur }
            if tv.textStorage.length > 0 { tv.textStorage.addAttribute(K, value: !cur, range: NSRange(location: 0, length: tv.textStorage.length)) }
            tv.typingAttributes[K] = !cur
            textDraft = d
        }
        restyleText(keep: r)
    }
    func textColor(_ hex: String) {
        guard let tv = textView, var d = textDraft else { return }
        let r = tv.selectedRange
        if r.length > 0 { tv.textStorage.addAttribute(TextStyle.kC, value: hex, range: r) }
        else {
            d.color = hex; textDraft = d
            if tv.textStorage.length > 0 { tv.textStorage.addAttribute(TextStyle.kC, value: hex, range: NSRange(location: 0, length: tv.textStorage.length)) }
            tv.typingAttributes[TextStyle.kC] = hex
        }
        restyleText(keep: r)
    }
    /// Changes the leading tabs (indent) or bullet of every paragraph the cursor or selection touches.
    func textParagraphs(indent: Int = 0, bullets: Bool = false) {
        guard let tv = textView else { return }
        let ns = tv.textStorage.string as NSString
        var sel = tv.selectedRange
        let pr = ns.paragraphRange(for: sel)
        var starts: [Int] = []
        ns.enumerateSubstrings(in: pr, options: [.byParagraphs, .substringNotRequired]) { _, _, enc, _ in starts.append(enc.location) }
        if starts.isEmpty { starts = [pr.location] }
        let allBul = starts.allSatisfy { TextStyle.prefix(ns, at: $0).1 }
        let attrs = tv.typingAttributes
        tv.textStorage.beginEditing()
        for st in starts.reversed() {
            let (tabs, bul) = TextStyle.prefix(tv.textStorage.string as NSString, at: st)
            var shift = 0
            if indent > 0 { tv.textStorage.insert(NSAttributedString(string: "\t", attributes: attrs), at: st); shift = 1 }
            if indent < 0, tabs > 0 { tv.textStorage.deleteCharacters(in: NSRange(location: st, length: 1)); shift = -1 }
            if bullets {
                let at = st + tabs + (shift > 0 ? 1 : shift < 0 ? -1 : 0)
                if allBul, bul { tv.textStorage.deleteCharacters(in: NSRange(location: at, length: 2)); shift -= 2 }
                else if !bul { tv.textStorage.insert(NSAttributedString(string: TextStyle.bullet, attributes: attrs), at: at); shift += 2 }
            }
            if st <= sel.location { sel.location = max(st, sel.location + shift) } else { sel.length = max(0, sel.length + shift) }
        }
        tv.textStorage.endEditing()
        restyleText(keep: NSRange(location: min(sel.location, tv.textStorage.length), length: min(sel.length, tv.textStorage.length - min(sel.location, tv.textStorage.length))))
    }
    func textDone() { endTextEditing() }

    func textView(_ tv: UITextView, shouldChangeTextIn range: NSRange, replacementText t: String) -> Bool {
        guard t == "\n", range.length == 0 else { return true }
        // Return in a list or an indented line starts the next one the same way; Return on an empty one ends the list
        let ns = tv.textStorage.string as NSString
        let pr = ns.paragraphRange(for: NSRange(location: range.location, length: 0))
        let line = ns.substring(with: pr).trimmingCharacters(in: .newlines)
        guard let l = TextStyle.list(line) else { return true }
        let marker = (l.marker as NSString).length, next = (l.next as NSString).length
        guard range.location >= pr.location + marker else { return true }       // the cursor is before the marker
        if line == l.marker {
            tv.textStorage.deleteCharacters(in: NSRange(location: pr.location, length: marker))
            tv.selectedRange = NSRange(location: pr.location, length: 0)
        } else {
            tv.textStorage.insert(NSAttributedString(string: "\n" + l.next, attributes: tv.typingAttributes), at: range.location)
            tv.selectedRange = NSRange(location: range.location + 1 + next, length: 0)
        }
        restyleText()
        return false
    }
    func textViewDidChange(_ tv: UITextView) {
        if tv.markedTextRange == nil, tv.textStorage.length > 0 { restyleText() } else { fitText() }
    }
    /// The open box as it is now: its text, place and width.
    private func typed(_ tv: UITextView) -> PageObject {
        let k = textAtK
        var o = textDraft ?? PageObject(kind: "text")
        o.x = Double(tv.frame.minX / k); o.y = Double(tv.frame.minY / k); o.w = Double(tv.frame.width / k)
        o.text = tv.textStorage.string
        o.runs = TextStyle.runs(tv.textStorage, base: o)
        return o
    }
    func textNow() -> PageObject? { textView.map(typed) }
    func textViewDidEndEditing(_ tv: UITextView) {
        let o = typed(tv)
        tv.removeFromSuperview(); grips.forEach { $0.removeFromSuperview() }; grips = []
        if textView === tv { textView = nil; textDraft = nil }
        refreshTextRect()
        ctrl?.endText(o)
    }
}

/// Handles on a text box being typed in: move (above) and width (right edge).
final class TextGrip: UIView {
    enum Kind { case move, width }
    let kind: Kind
    var onDrag: ((CGPoint?, Bool) -> Void)?
    private var start: CGPoint?
    init(kind: Kind) {
        self.kind = kind
        super.init(frame: .zero)
        backgroundColor = .clear; isOpaque = false; contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError() }
    override func draw(_ rect: CGRect) {
        let b = bounds.insetBy(dx: 1, dy: 1)
        UIColor.white.setFill(); UIColor.systemBlue.setStroke()
        let p = kind == .move ? UIBezierPath(ovalIn: b) : UIBezierPath(roundedRect: b, cornerRadius: b.width / 2)
        p.lineWidth = max(1, b.width * 0.06); p.fill(); p.stroke()
        if kind == .move, let img = UIImage(systemName: "arrow.up.and.down.and.arrow.left.and.right")?.withTintColor(.systemBlue, renderingMode: .alwaysOriginal) {
            img.draw(in: b.insetBy(dx: b.width * 0.24, dy: b.height * 0.24))
        }
    }
    // the grip owns its touches (no drawing, no scrolling underneath)
    override func touchesBegan(_ t: Set<UITouch>, with e: UIEvent?) { start = t.first?.location(in: superview); onDrag?(nil, false) }
    override func touchesMoved(_ t: Set<UITouch>, with e: UIEvent?) {
        guard let s = start, let p = t.first?.location(in: superview) else { return }
        onDrag?(CGPoint(x: p.x - s.x, y: p.y - s.y), false)
    }
    override func touchesEnded(_ t: Set<UITouch>, with e: UIEvent?) {
        guard let s = start, let p = t.first?.location(in: superview) else { return }
        onDrag?(CGPoint(x: p.x - s.x, y: p.y - s.y), true); start = nil
    }
    override func touchesCancelled(_ t: Set<UITouch>, with e: UIEvent?) { touchesEnded(t, with: e) }
    override func point(inside p: CGPoint, with e: UIEvent?) -> Bool { bounds.insetBy(dx: -10, dy: -10).contains(p) }
}

/// A second, writable view of a notebook that's already open (split view with the same notebook on both sides).
struct MirrorHost: UIViewRepresentable {
    let ctrl: EditorController
    func makeUIView(context: Context) -> CanvasView {
        let v = CanvasView(ctrl: ctrl)
        v.isMirror = true
        ctrl.mirror = v
        CanvasView.syncing = true; v.rebuild(); CanvasView.syncing = false
        return v
    }
    func updateUIView(_ v: CanvasView, context: Context) { v.applyTouchMode() }
    static func dismantleUIView(_ v: CanvasView, coordinator: ()) { if v.ctrl?.mirror === v { v.ctrl?.mirror = nil } }
}

struct CanvasHost: UIViewRepresentable {
    let ctrl: EditorController
    func makeUIView(context: Context) -> CanvasView {
        let v = CanvasView(ctrl: ctrl)
        ctrl.canvas = v
        v.rebuild()
        return v
    }
    func updateUIView(_ v: CanvasView, context: Context) { v.applyTouchMode() }
}


/// The pieces of a live stroke that touch the box being repainted, each started far enough before the box (and
/// ended far enough after) that what lands inside it is exactly what the whole stroke would draw: the pressure
/// average settles, the curve and the round ends stay outside. Strokes that need to be drawn whole (highlighter,
/// marker, tape, see-through ink, shapes, dashes) come back unchanged.
enum LiveSlice {
    static func parts(_ s: Stroke, in clip: CGRect) -> [Stroke] {
        let n = s.pts.count / 3
        guard n > 48, s.tool == "pen", s.kind == nil, s.shape != true, (s.dash ?? "solid") == "solid", (s.op ?? 1) >= 0.99,
              clip.width.isFinite, clip.height.isFinite, !clip.isEmpty else { return [s] }
        let pad = CGFloat(s.w) * 2 + 4
        let box = clip.insetBy(dx: -pad, dy: -pad)
        // points near the box, then each run widened: 14 points and at least 3 widths beyond it on both sides
        var inside = [Bool](repeating: false, count: n)
        var any = false
        for i in 0..<n where box.contains(CGPoint(x: s.pts[i * 3], y: s.pts[i * 3 + 1])) { inside[i] = true; any = true }
        // a fast stroke can cross the box between two points: count segments that cross it too
        for i in 1..<n where !inside[i] && !inside[i - 1] {
            let a = CGPoint(x: s.pts[(i - 1) * 3], y: s.pts[(i - 1) * 3 + 1]), b = CGPoint(x: s.pts[i * 3], y: s.pts[i * 3 + 1])
            if CGRect(x: min(a.x, b.x), y: min(a.y, b.y), width: abs(a.x - b.x), height: abs(a.y - b.y)).intersects(box) { inside[i] = true; inside[i - 1] = true; any = true }
        }
        guard any else { return [] }
        var runs: [(Int, Int)] = []
        var i = 0
        while i < n {
            guard inside[i] else { i += 1; continue }
            var j = i
            while j + 1 < n && inside[j + 1] { j += 1 }
            runs.append((widen(s, i, back: true, box: box), widen(s, j, back: false, box: box)))
            i = j + 1
        }
        // overlapping runs become one (nothing drawn twice)
        var merged: [(Int, Int)] = []
        for r in runs.sorted(by: { $0.0 < $1.0 }) {
            if let l = merged.last, r.0 <= l.1 { merged[merged.count - 1].1 = max(l.1, r.1) } else { merged.append(r) }
        }
        if merged.count == 1 && merged[0].0 == 0 && merged[0].1 == n - 1 { return [s] }
        return merged.map { r in var x = s; x.pts = Array(s.pts[(r.0 * 3)..<((r.1 + 1) * 3)]); return x }
    }
    private static func widen(_ s: Stroke, _ k: Int, back: Bool, box: CGRect) -> Int {
        let n = s.pts.count / 3
        let far = CGFloat(s.w) * 3 + 6
        let out = box.insetBy(dx: -far, dy: -far)
        var j = k, steps = 0
        while true {
            let nj = back ? j - 1 : j + 1
            guard nj >= 0 && nj < n else { return j }
            j = nj; steps += 1
            if steps >= 14 && !out.contains(CGPoint(x: s.pts[j * 3], y: s.pts[j * 3 + 1])) { return j }
        }
    }
}


/// How writing feels, measured on the iPad itself (sent with problem reports): how late touches reach the app
/// (the main thread was busy), how long handling each move and each stroke's end takes, how long drawing the live
/// ink takes, and frames that took too long while writing. Costs a few additions per event.
final class InkStats {
    static let shared = InkStats()
    enum K: Int { case moved, ended, paint }
    private var sum = [Double](repeating: 0, count: 3), worst = [Double](repeating: 0, count: 3), n = [Int](repeating: 0, count: 3)
    private var lateSum = 0.0, lateWorst = 0.0, lateN = 0, pxSum = 0.0
    private var strokes = 0, slowFrames = 0, worstFrame = 0.0
    private var link: CADisplayLink?, lastFrame = 0.0
    private var frames = 0, frameTime = 0.0, predN = 0, predSum = 0.0, samples = 0, events = 0
    private var obs: CFRunLoopObserver?, pre: CFRunLoopObserver?, woke = 0.0, busySum = 0.0, busyN = 0, busyWorst = 0.0
    private var preAt = 0.0, commitSum = 0.0, commitWorst = 0.0, hangs = 0, uiN = 0
    private var subs: [ObjectIdentifier: AnyCancellable] = [:]
    /// Counts SwiftUI updates (anything watching this object rebuilds) while the pen is writing.
    func watch<O: ObservableObject>(_ o: O) {
        guard !Diag.off else { return }
        let id = ObjectIdentifier(o); guard subs[id] == nil else { return }
        subs[id] = o.objectWillChange.sink { [weak self] _ in if let self, self.link != nil { self.uiN += 1 } }
    }
    func add(_ k: K, _ d: Double, px: CGFloat = 0) {
        if LiveProfile.on { LiveProfile.shared.ink(k, d) }
        guard !Diag.off else { return }
        sum[k.rawValue] += d; n[k.rawValue] += 1; worst[k.rawValue] = max(worst[k.rawValue], d)
        if k == .paint { pxSum += Double(px) }
        if link == nil && k == .moved { startFrames() }
    }
    func touch(late: Double) { if LiveProfile.on, late >= 0, late < 2 { LiveProfile.shared.inkLate(late) }; guard !Diag.off, late >= 0, late < 2 else { return }; lateSum += late; lateN += 1; lateWorst = max(lateWorst, late) }
    func predicted(_ ahead: Double) { guard !Diag.off else { return }; predN += 1; predSum += ahead }
    func samples(_ c: Int) { guard !Diag.off else { return }; samples += c; events += 1 }
    var writing: Bool { link != nil }
    func strokeEnded() {
        strokes += 1; link?.invalidate(); link = nil
        if let o = obs { CFRunLoopRemoveObserver(CFRunLoopGetMain(), o, .commonModes); obs = nil }
        if let o = pre { CFRunLoopRemoveObserver(CFRunLoopGetMain(), o, .commonModes); pre = nil }
    }
    /// Frames longer than 25 ms while a stroke is being drawn (the display runs at 60–120 Hz).
    private func startFrames() {
        let l = CADisplayLink(target: self, selector: #selector(frame(_:)))
        l.preferredFrameRateRange = CAFrameRateRange(minimum: 60, maximum: 120, preferred: 120)
        l.add(to: .main, forMode: .common); link = l; lastFrame = 0
        // everything the main thread does per turn while writing (touches, layout, drawing, sending layers to the screen)
        let o = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.afterWaiting.rawValue | CFRunLoopActivity.beforeWaiting.rawValue, true, CFIndex.max) { [weak self] _, a in
            guard let self else { return }
            let now = CACurrentMediaTime()
            if a == .afterWaiting { self.woke = now }
            else if self.woke > 0 {
                let d = now - self.woke; self.woke = 0
                if d > 1 { self.hangs += 1; return }      // not writing time (a stroke left open); counted apart
                self.busySum += d; self.busyN += 1; self.busyWorst = max(self.busyWorst, d)
                if self.preAt > 0 { let c = now - self.preAt; self.commitSum += c; self.commitWorst = max(self.commitWorst, c) }
                self.preAt = 0
            }
        }
        CFRunLoopAddObserver(CFRunLoopGetMain(), o, .commonModes); obs = o
        // just before Core Animation sends the frame (its observer runs at order 2000000): the rest is layout + send
        let q = CFRunLoopObserverCreateWithHandler(nil, CFRunLoopActivity.beforeWaiting.rawValue, true, 1_999_000) { [weak self] _, _ in self?.preAt = CACurrentMediaTime() }
        CFRunLoopAddObserver(CFRunLoopGetMain(), q, .commonModes); pre = q
    }
    @objc private func frame(_ l: CADisplayLink) {
        if lastFrame > 0 { let d = l.timestamp - lastFrame; if d > 0.025 { slowFrames += 1; worstFrame = max(worstFrame, d) } }
        if lastFrame > 0 { frames += 1; frameTime += l.timestamp - lastFrame }
        lastFrame = l.timestamp
    }
    var summary: String {
        if Diag.off { return "off (Settings → Diagnostics)" }
        func ms(_ v: Double) -> String { String(format: "%.1f", v * 1000) }
        func avg(_ k: K) -> String { n[k.rawValue] == 0 ? "–" : ms(sum[k.rawValue] / Double(n[k.rawValue])) + " (worst " + ms(worst[k.rawValue]) + ")" }
        let px = n[2] == 0 ? 0 : pxSum / Double(n[2])
        return "\(strokes) strokes · touch arrives late \(lateN == 0 ? "–" : ms(lateSum / Double(lateN)) + " ms (worst " + ms(lateWorst) + ")") · move \(avg(.moved)) ms · live ink draw \(avg(.paint)) ms, \(Int(px / 1000))k px · stroke end \(avg(.ended)) ms · slow frames \(slowFrames) (worst \(ms(worstFrame)) ms) · screen \(frameTime > 0 ? Int((Double(frames) / frameTime).rounded()) : 0) of \(UIScreen.main.maximumFramesPerSecond) fps · \(events == 0 ? "–" : String(format: "%.1f", Double(samples) / Double(events))) pencil samples per touch event · predicted \(predN == 0 ? "–" : String(format: "%.1f", predSum / Double(predN))) pt ahead · main thread busy \(busyN == 0 ? "–" : ms(busySum / Double(busyN)) + " (worst " + ms(busyWorst) + ")") ms per turn, of which layout + sending to screen \(busyN == 0 ? "–" : ms(commitSum / Double(busyN)) + " (worst " + ms(commitWorst) + ")") ms · UI rebuilds while writing \(uiN) · hangs over 1 s \(hangs)"
    }
}
