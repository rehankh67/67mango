import Foundation
import CoreGraphics

// MARK: - Ink data (same layout as the prototype's JSON)

/// A value that's rarely there, kept to one side: 8 bytes in the struct instead of its full size. (A graph's geometry
/// is 728 bytes, and every ordinary pen stroke carried that much room for it: three quarters of a stroke's size.)
@propertyWrapper
struct Boxed<T: Equatable>: Equatable {
    private final class Box { let v: T; init(_ v: T) { self.v = v } }
    private var b: Box?
    init(wrappedValue: T?) { b = wrappedValue.map { Box($0) } }
    var wrappedValue: T? {
        get { b?.v }
        set { b = newValue.map { Box($0) } }
    }
    static func == (x: Boxed, y: Boxed) -> Bool { x.b === y.b || x.wrappedValue == y.wrappedValue }
}
extension Boxed: Encodable where T: Encodable {
    func encode(to e: Encoder) throws { var c = e.singleValueContainer(); if let v = wrappedValue { try c.encode(v) } else { try c.encodeNil() } }
}
extension KeyedEncodingContainer {
    /// Left out when it's empty, like any other optional (so files look exactly as they did).
    mutating func encode<T>(_ v: Boxed<T>, forKey k: Key) throws where T: Encodable { if let x = v.wrappedValue { try encode(x, forKey: k) } }
}

/// Points packed small: whole steps (1/`scale` of a page unit), each as the difference from the point before, in as few
/// bytes as it needs. 2.5 times smaller than written out as text and about ten times faster to read, with the same values.
/// This version reads them; it doesn't write them yet (`write`), so going back to an older build can't open empty pages.
enum PackedPoints {
    nonisolated(unsafe) static var write = false
    static let flag = CodingUserInfoKey(rawValue: "sn.packed")!
    static func pack(_ P: [Double], scale q: Double) -> String {
        var o = Data(capacity: P.count * 2), last = [0, 0, 0]
        for (i, v) in P.enumerated() {
            let n = Int((v * q).rounded()), e = n - last[i % 3]
            last[i % 3] = n
            var z = UInt(bitPattern: (e << 1) ^ (e >> (Int.bitWidth - 1)))
            while z > 127 { o.append(UInt8(truncatingIfNeeded: z & 127) | 128); z >>= 7 }
            o.append(UInt8(z))
        }
        return "\(Int(q));" + o.base64EncodedString()
    }
    /// Nil for anything damaged (never a guess).
    static func open(_ s: String) -> [Double]? {
        guard let c = s.firstIndex(of: ";"), let q = Double(s[..<c]), q >= 1, let d = Data(base64Encoded: String(s[s.index(after: c)...])) else { return nil }
        let b = [UInt8](d)
        var out: [Double] = []; out.reserveCapacity(b.count)
        var last = (0, 0, 0), i = 0, k = 0
        while i < b.count {
            var z: UInt = 0, sh: UInt = 0
            while i < b.count, b[i] > 127 { guard sh < 63 else { return nil }; z |= UInt(b[i] & 127) << sh; sh += 7; i += 1 }
            guard i < b.count, sh < 64 else { return nil }
            z |= UInt(b[i]) << sh; i += 1
            let e = Int(bitPattern: z >> 1) ^ -Int(bitPattern: z & 1)
            switch k {
            case 0: last.0 = last.0 &+ e; out.append(Double(last.0) / q); k = 1
            case 1: last.1 = last.1 &+ e; out.append(Double(last.1) / q); k = 2
            default: last.2 = last.2 &+ e; out.append(Double(last.2) / q); k = 0
            }
        }
        return k == 0 ? out : nil
    }
    enum Key: String, CodingKey { case q }
    /// A stroke with its points packed.
    struct Out: Encodable {
        let s: Stroke, scale: Double
        func encode(to e: Encoder) throws {
            var x = s; x.pts = []
            try x.encode(to: e)
            var c = e.container(keyedBy: Key.self)
            try c.encode(PackedPoints.pack(s.pts, scale: scale), forKey: .q)
        }
    }
}

/// One stroke. `pts` is a flat list of x, y, pressure triples in page units (800 wide).
/// A pressure < 0 means "move to" (pen lifted) for shapes.
struct Stroke: Codable, Equatable {
    var id: String = UID.make()
    var tool: String = "pen"            // pen | pencil | hl
    var color: String = "#1d1d1f"
    var w: Double = 2.2
    var dash: String? = nil             // solid | dash | dot
    var cap: String? = nil              // round | flat (highlighter)
    var grade: String? = nil            // pencil: 2H HB 2B 4B 6B 8B
    var tip: String? = nil              // pencil: sharp | blunt
    var seed: Int? = nil
    var pts: [Double] = []
    var tl: [Double]? = nil             // pencil altitude per point
    var shape: Bool? = nil
    var closed: Bool? = nil
    var kind: String? = nil             // line ellipse rect sine axes plot poly ...
    @Boxed var geo: ShapeGeo? = nil
    var raw: [Double]? = nil            // the freehand stroke a shape came from
    var orig: String? = nil             // what it first snapped to
    var cm: String? = nil               // comment id for comment-highlights
    var ps: Double? = nil               // pen: pressure sensitivity (nil = 1)
    var op: Double? = nil               // pen: opacity (nil = 1)
    var ai: String? = nil               // written by Claude/the Assistant and not kept yet: floats above the page (batch id)
    var pat: String? = nil              // tape: pattern (solid | stripes | dots | grid)
    var fl: String? = nil               // closed shape: fill colour (hex, may carry alpha)
    var grp: String? = nil              // grouped: selecting one selects the group
    var lk: Bool? = nil                 // locked: can't be selected, moved or erased until unlocked
    var by: String? = nil               // shared notebooks: who wrote it (their device id)
    var pv: Bool? = nil                 // shared notebooks: on your private layer (never sent to anyone)
    var at: Double? = nil               // written while recording sound: when (seconds since 1970)
    var rl: Double? = nil               // chisel marker: the tip's angle (Pencil Pro barrel roll; nil = its usual one)
    var ix: String? = nil               // highlight: the category it's filed under in the index (SmartRule.key)

    var count: Int { pts.count / 3 }
    func x(_ i: Int) -> Double { pts[i * 3] }
    func y(_ i: Int) -> Double { pts[i * 3 + 1] }
    func p(_ i: Int) -> Double { pts[i * 3 + 2] }

    var bounds: CGRect {
        guard !pts.isEmpty else { return .null }
        var x0 = Double.infinity, y0 = Double.infinity, x1 = -Double.infinity, y1 = -Double.infinity
        var i = 0
        while i < pts.count { let x = pts[i], y = pts[i + 1]; if x < x0 { x0 = x }; if x > x1 { x1 = x }; if y < y0 { y0 = y }; if y > y1 { y1 = y }; i += 3 }
        let pad = w / 2 + 2
        let r = CGRect(x: x0 - pad, y: y0 - pad, width: x1 - x0 + pad * 2, height: y1 - y0 + pad * 2)
        // a graph's numbers and a curve's equation reach past the lines
        if kind == "axes" || kind == "plot", let b = Shapes.labelBox(self) { return r.union(CGRect(x: b[0], y: b[1], width: b[2] - b[0], height: b[3] - b[1])) }
        return r
    }

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (c.opt(String.self, .id)) ?? UID.make()
        tool = (c.opt(String.self, .tool)) ?? "pen"
        color = (c.opt(String.self, .color)) ?? "#1d1d1f"
        w = (c.opt(Double.self, .w)) ?? 2.2
        dash = c.opt(String.self, .dash)
        cap = c.opt(String.self, .cap)
        grade = c.opt(String.self, .grade)
        tip = c.opt(String.self, .tip)
        seed = c.opt(Int.self, .seed)
        pts = (c.opt([Double].self, .pts)) ?? []
        if pts.isEmpty, let k = try? d.container(keyedBy: PackedPoints.Key.self), let q = k.opt(String.self, .q) {
            guard let p = PackedPoints.open(q) else { throw DecodingError.dataCorruptedError(forKey: .q, in: k, debugDescription: "points") }
            pts = p
        }
        tl = c.opt([Double].self, .tl)
        shape = c.opt(Bool.self, .shape)
        closed = c.opt(Bool.self, .closed)
        kind = c.opt(String.self, .kind)
        geo = c.opt(ShapeGeo.self, .geo)
        raw = c.opt([Double].self, .raw)
        orig = c.opt(String.self, .orig)
        cm = c.opt(String.self, .cm)
        ai = c.opt(String.self, .ai)
        op = c.opt(Double.self, .op)
        ps = c.opt(Double.self, .ps)
        pat = c.opt(String.self, .pat)
        fl = c.opt(String.self, .fl)
        grp = c.opt(String.self, .grp)
        lk = c.opt(Bool.self, .lk)
        by = c.opt(String.self, .by)
        pv = c.opt(Bool.self, .pv)
        at = c.opt(Double.self, .at)
        rl = c.opt(Double.self, .rl)
        ix = c.opt(String.self, .ix)
    }
}

/// Geometry of a snapped shape (same field names as the prototype's JSON).
struct ShapeGeo: Codable, Equatable {
    var x0: Double?, y0: Double?, x1: Double?, y1: Double?        // line, rect, sine span
    var cx: Double?, cy: Double?, rx: Double?, ry: Double?        // ellipse
    var c: Double?, A: Double?, lam: Double?, xz: Double?, dir: Double?   // sine
    var ox: Double?, oy: Double?, xe: Double?, ye: Double?        // axes: origin and ends (page units)
    var xmin: Double?, xmax: Double?, ymin: Double?, ymax: Double?, xstep: Double?, ystep: Double?
    var arrows: Bool?, labels: Bool?, gid: String?
    var pix: Bool?, rings: Bool?                                  // x axis counted in π; polar rings shown
    var v: [[Double]]?, closed: Bool?                             // polygon
    var ratio: Bool?, free: Bool?
    var tpl: String?, a: Double?, b: Double?, d: Double?, expr: String?   // plotted curve y = f(x)
    var polar: Bool?, t0: Double?, t1: Double?, tstep: Double?, angles: Bool?, pia: Bool?   // polar axes / r(θ) curves
    var ticks: Bool?, grid: Bool?, xname: String?, yname: String?, fs: Double?   // axes: tick marks (nil = on), grid lines, axis names, number size
    var deg: Bool?, eqLabel: Bool?, keyPts: Bool?                 // curve: trig in degrees, equation shown on it, key points marked
    var kp: [Double]?, la: [Double]?                              // curve, worked out when plotted: key points (page x, y, then x, y values) and where its equation goes
    var data: [Double]?, res: Bool?                               // points on a graph (kind "pts"): x, y pairs in graph units; residuals shown
    var fit: String?, src: String?, r2: Double?, ext: Bool?       // a fitted curve: the fit (lin quad cubic exp pow log sin best), its points' id, R², drawn past the points
    var fitK: String?                                             // what "best" picked
    var from: String?, to: String?, head: Bool?                   // connector: the items it joins (ids), arrowhead at the end
    var defs: [String: String]?                                   // curve: what the names in its equation stand for ("a" → "2", "f()" → "sin(x)")
    var off: Bool?                                                // curve: hidden for now
    var auto: Bool?                                               // axes: the tick steps set themselves
    var u: Double?                                                // graph on a booklet page or whiteboard: the page's scale (numbers, ticks and arrows are that much smaller)
}

/// Typed text, pictures and pasted images placed on a page.
struct PageObject: Codable, Equatable {
    var id: String = UID.make()
    var kind: String = "image"          // image | text
    var x: Double = 0, y: Double = 0, w: Double = 200, h: Double = 150
    var blob: String? = nil             // file name inside the notebook package
    var text: String? = nil
    var size: Double? = nil
    var color: String? = nil
    // typed text styling (whole box; runs override parts)
    var font: String? = nil
    var bold: Bool? = nil, italic: Bool? = nil, underline: Bool? = nil
    var align: String? = nil            // left | center | right
    var runs: [TextRun]? = nil
    var autoW: Bool? = nil              // box widens as you type until the margin
    var crop: [Double]? = nil           // picture: shown part of the image, as fractions [x0, y0, x1, y1]
    var ai: String? = nil               // added by Claude and not kept yet (floats above the page)
    var link: String? = nil             // text: a moment of a video; tapping it opens the video there in the side window.
                                        // kind "link": an invisible tappable area from a PDF (a web address, or "page:N")
    var sheet: SheetData? = nil         // kind "sheet": a live table
    var src: String? = nil              // live picture / table: bookmark to the file it comes from (base64)
    var srcPage: Int? = nil             // …and which page of it
    var srcAt: Double? = nil            // …and when that file had last changed when this was made
    var srcName: String? = nil
    var fill: String? = nil             // text: a coloured card behind it (a sticky note)
    var pad: Double? = nil              // text: room between the card's edge and the text
    var grp: String? = nil              // grouped with other items
    var lk: Bool? = nil                 // locked
    var by: String? = nil               // shared notebooks: who added it
    var pv: Bool? = nil                 // shared notebooks: private
    var votes: [String: String]? = nil  // sticky note: dot votes (device id: their colour)
}

/// A shared notebook's piece of work: a problem or a page, who has it, and how it's going.
struct TaskItem: Codable, Equatable, Identifiable {
    var id = UID.make()
    var title: String
    var page: Int? = nil
    var who: String? = nil              // device id
    var status = "todo"                 // todo | doing | stuck | done
}

/// Bold / italic / underline / colour on part of a text box (UTF-16 offsets).
struct TextRun: Codable, Equatable {
    var loc: Int
    var len: Int
    var b: Bool? = nil, i: Bool? = nil, u: Bool? = nil
    var c: String? = nil
}

/// Points are kept to 0.01 of a page unit (pressure and tilt to 0.01): a page is 800 units wide, so even at 10×
/// zoom on a 13" iPad that's a quarter of a pixel — invisible — and the file is 2.5× smaller and reads ~2.7×
/// faster than with every number written out to 15 digits (what Pencil input gives).
extension Page {
    func compact() -> Page {
        var p = self
        for i in p.strokes.indices {
            // a whiteboard page is many screens wide: its units are that much bigger on screen, so keep finer steps
            let q = 100 * max(1, (p.bs ?? 1).rounded(.up))
            p.strokes[i].pts = p.strokes[i].pts.map { ($0 * q).rounded() / q }
            if let t = p.strokes[i].tl { p.strokes[i].tl = t.map { ($0 * 100).rounded() / 100 } }
            if let r = p.strokes[i].raw { p.strokes[i].raw = r.map { ($0 * q).rounded() / q } }
        }
        return p
    }
}

struct Page: Codable, Equatable {
    var id: String = UID.make()
    var strokes: [Stroke] = []
    var images: [PageObject] = []
    var paper: String? = nil
    var pdf: Int? = nil                 // page index in source.pdf, for PDFs
    var h: Double? = nil                // page height in page units (PDF pages vary)
    var bs: Double? = nil               // whiteboard: how many screens wide the page is (pens and paper are sized for it)
    var bk: Bool? = nil                 // booklet: two pages side by side (left x 0–400, right 400–800, fold at 400; bs = 2)
    var nm: String? = nil               // whiteboard: the board's name (a whiteboard's pages are its boards)

    var height: Double { h ?? Double(Ink.PH) }
    var booklet: Bool { bk == true }
    var isCover: Bool { paper?.hasPrefix("cover:") == true }
    /// A booklet page: two pages of height `base` side by side with no gap. The page is the usual 800 wide, so each
    /// half is 400 and everything on it is drawn at half size (`bs` 2: pens, text and paper look as on a normal page).
    static func booklet(_ base: Double) -> Page { var p = Page(); p.h = base / 2; p.bs = 2; p.bk = true; return p }
    static let fold = Double(Ink.PW) / 2
    /// A new whiteboard board: 8 screens wide, 6 tall (it grows as you write near an edge).
    static func board(_ name: String) -> Page { var p = Page(); p.bs = 8; p.h = Double(Ink.PW) * 6 / 8; p.nm = name; return p }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (c.opt(String.self, .id)) ?? UID.make()
        // one bad stroke or picture used to empty the whole page (and the next save made that permanent):
        // now only that one item is skipped, and the loss is noted so the original file is kept aside
        strokes = Lossy<Stroke>.list(c, .strokes)
        images = Lossy<PageObject>.list(c, .images)
        paper = c.opt(String.self, .paper)
        pdf = c.opt(Int.self, .pdf)
        h = c.opt(Double.self, .h)
        bs = c.opt(Double.self, .bs)
        bk = c.opt(Bool.self, .bk)
        nm = c.opt(String.self, .nm)
    }
    enum CodingKeys: String, CodingKey { case id, strokes, images, paper, pdf, h, bs, bk, nm }
    func encode(to e: Encoder) throws {
        var c = e.container(keyedBy: CodingKeys.self)
        try c.encode(id, forKey: .id)
        // packed only in the app's own files, never in what's sent to other people (their app may be older)
        if e.userInfo[PackedPoints.flag] as? Bool == true {
            let q = 100 * max(1, (bs ?? 1).rounded(.up))
            try c.encode(strokes.map { PackedPoints.Out(s: $0, scale: q) }, forKey: .strokes)
        } else { try c.encode(strokes, forKey: .strokes) }
        try c.encode(images, forKey: .images)
        try c.encodeIfPresent(paper, forKey: .paper); try c.encodeIfPresent(pdf, forKey: .pdf)
        try c.encodeIfPresent(h, forKey: .h); try c.encodeIfPresent(bs, forKey: .bs)
        try c.encodeIfPresent(bk, forKey: .bk); try c.encodeIfPresent(nm, forKey: .nm)
    }
}

/// A page of a whiteboard's PDF export: a frame placed on the board (page units) and the paper it prints on.
struct BoardFrame: Codable, Equatable, Identifiable {
    var id = UID.make()
    var x: Double, y: Double, w: Double
    var size = "letter"                 // letter | a4 | slide
    var land = false
    var page: Int? = nil                // which board it sits on (nil: the first)
    static let sizes: [String: (Double, Double)] = ["letter": (612, 792), "a4": (595, 842), "slide": (720, 405)]
    /// The paper in points, turned for landscape (a slide is picked landscape).
    var paper: (w: Double, h: Double) {
        let s = Self.sizes[size] ?? (612, 792)
        let a = min(s.0, s.1), b = max(s.0, s.1)
        return land ? (b, a) : (a, b)
    }
    var h: Double { w * paper.h / paper.w }
}

struct IndexEntry: Codable, Equatable, Identifiable {
    var id: String = UID.make()
    var page: Int
    var y: Double
    var box: [Double]? = nil
    var label: String
    var kind: String = "bookmark"       // bookmark | smart | manual
    var color: String? = nil
    var sym: String? = nil
    var pid: String? = nil              // only while being sent: the page's id
    var sid: String? = nil              // the highlight it was made by: it follows it
    var cat: String? = nil              // its category (SmartRule.key)
    var text: String? = nil             // the PDF's words under the highlight
}

struct Comment: Codable, Equatable, Identifiable {
    var id: String = UID.make()
    var page: Int
    var y: Double
    var box: [Double]? = nil
    var sid: String? = nil              // the comment highlighter stroke it belongs to
    var color: String = "#c9a3ff"
    var text: String = ""
    var ink: [Stroke] = []
    var created: Date = Date()
    var pid: String? = nil              // only while being sent: the page's id
}

struct TutorMark: Codable, Equatable, Identifiable {
    var id: String = UID.make()
    var n: Int
    var page: Int
    var box: [Double]                   // x0 y0 x1 y1 in page units
    var kind: String                    // error | warn | good | note
    var shape: String                   // circle | box
    var title: String
    var explain: String
    var hint: String
    var fix: String
    var kept: Bool = false
    var hidden: Bool = false
    var msg: String? = nil
}

/// Claude's margin notes and sketches ("draw" items), in page units.
struct AIDraw: Codable, Equatable, Identifiable {
    var id: String = UID.make()
    var page: Int
    var t: String                       // text | arrow | line | rect | circle | poly
    var p: [Double]
    var w: Double? = nil
    var s: String? = nil
    var c: String? = nil
    var dash: Bool? = nil
    var closed: Bool? = nil
    var size: String? = nil
    var kept: Bool = false
    var msg: String? = nil              // which reply made it
}

struct SheetBlock: Codable, Equatable {
    var type: String
    var text: String? = nil
    var eq: String? = nil
    var why: String? = nil
    var tex: String? = nil
}

struct TutorMsg: Codable, Equatable, Identifiable {
    var id: String = UID.make()
    var role: String
    var text: String
    var marks: [String] = []
    var sheet: [SheetBlock]? = nil
    var sheetTitle: String? = nil
    var scope: String? = nil
}

struct Notebook: Codable {
    var paper: String = "eng"
    var pages: [Page] = [Page()]
    var index: [IndexEntry] = []
    var comments: [Comment] = []
    var marks: [TutorMark] = []
    var chat: [TutorMsg] = []
    var draw: [AIDraw] = []
    var isPDF: Bool = false
    var smart: [SmartRule]? = nil       // notebook override of highlighter index rules
    var named: Bool = false             // user or Claude gave it a real name
    var pageH: Double? = nil            // height of new pages (paper size); width is always Ink.PW
    var pageBk: Bool? = nil             // new pages are booklet pages (two side by side; pageH is then the booklet page's height)
    var board: Bool? = nil              // a whiteboard: one page that grows as you write near its edges
    var frames: [BoardFrame]? = nil     // a whiteboard's pages for PDF export
    var uid: String? = nil              // a lasting id (given when shared)
    var share: String? = nil            // shared: its room
    var tasks: [TaskItem]? = nil        // shared: who's doing what
    var timer: Double? = nil            // shared whiteboard: when the group's timer ends (seconds since 1970)
    var title: String? = nil            // shared: its name, for the people who join
    var defs: [GraphDef]? = nil         // variables and functions every graph here can use
    var audio: [AudioClip]? = nil       // sound recorded while writing (files in the package's audio folder)

    /// A new page the way this notebook makes them (its size, booklet or not): the first page of a new notebook.
    func newPage() -> Page {
        var p = Page(); p.h = pageH
        if pageBk == true { p.bs = 2; p.bk = true }
        return p
    }
    /// A new page to go in at `at`. Every new page is made here, whatever asked for it, so it always matches what's around
    /// it: the size, booklet or not, and paper of page `like` (or of the page before, or the one after when it goes first).
    /// Covers aren't copied, a PDF page only gives its size, and the notebook's own kind is used when there's nothing to
    /// go by. In a whiteboard it's a new board.
    func newPage(at: Int, like: Int? = nil) -> Page {
        let n = min(max(0, at), pages.count)
        if isBoard {
            var p = Page.board(freeBoardName("Board \(pages.count + 1)"))
            p.paper = pages[safe: like ?? n - 1]?.paper
            if share != nil { p.bs = 24 }        // shared boards don't grow: as much room as the others were given
            return p
        }
        var p = newPage()
        // (a board copied in, or a web page saved as one very long page, is no size for a new page)
        func usable(_ i: Int) -> Bool {
            guard let q = pages[safe: i], !q.isCover, q.booklet || (q.bs ?? 1) == 1 else { return false }
            let r = q.height / Double(Ink.PW)
            return r >= 0.2 && r <= 3
        }
        var near: [Int] = []
        if let like { near.append(like) }
        near.append(contentsOf: (0..<n).reversed())
        near.append(contentsOf: n..<pages.count)
        guard let i = near.first(where: usable) else { return p }
        let q = pages[i]
        p.h = q.h; p.bs = q.booklet ? 2 : nil; p.bk = q.booklet ? true : nil
        if q.pdf == nil { p.paper = q.paper }
        return p
    }
    /// A page as it looks here, to go into another notebook: one on this notebook's paper has to say which that is.
    func toGo(_ p: Page) -> Page {
        guard p.paper == nil, p.pdf == nil else { return p }
        var q = p; q.paper = paper; return q
    }
    /// Another paper for these pages, or (nil) for the whole notebook. PDF pages have their own; a cover stays a cover
    /// unless it's asked for by itself. False when nothing changed.
    mutating func setPaper(_ p: String, pages which: [Int]?) -> Bool {
        guard which != nil || !p.hasPrefix("cover:") else { return false }
        let old = pages.map(\.paper), was = paper
        // (the notebook's own paper isn't sent to the people it's shared with: there, each page says its own)
        if which == nil, share == nil { paper = p }
        for k in which ?? Array(pages.indices) {
            guard pages.indices.contains(k), pages[k].pdf == nil, which != nil || !pages[k].isCover else { continue }
            pages[k].paper = share == nil && p == paper ? nil : p
        }
        return was != paper || old != pages.map(\.paper)
    }
    /// The board names, in order.
    var boardNames: [String] { pages.enumerated().map { i, p in p.nm ?? "Board \(i + 1)" } }
    func freeBoardName(_ base: String) -> String {
        let used = boardNames
        var n = base, k = 2
        while used.contains(n) { n = base + " \(k)"; k += 1 }
        return n
    }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        paper = (c.opt(String.self, .paper)) ?? "eng"
        pages = Lossy<Page>.list(c, .pages)
        if pages.isEmpty { pages = [Page()] }
        pageH = try? c.decodeIfPresent(Double.self, forKey: .pageH)
        pageBk = c.opt(Bool.self, .pageBk)
        index = (c.opt([IndexEntry].self, .index)) ?? []
        comments = (c.opt([Comment].self, .comments)) ?? []
        marks = (c.opt([TutorMark].self, .marks)) ?? []
        chat = (c.opt([TutorMsg].self, .chat)) ?? []
        draw = (c.opt([AIDraw].self, .draw)) ?? []
        isPDF = (c.opt(Bool.self, .isPDF)) ?? false
        smart = c.opt([SmartRule].self, .smart)
        named = (c.opt(Bool.self, .named)) ?? false
        board = c.opt(Bool.self, .board)
        frames = c.opt([BoardFrame].self, .frames)
        uid = c.opt(String.self, .uid)
        share = c.opt(String.self, .share)
        tasks = c.opt([TaskItem].self, .tasks)
        timer = c.opt(Double.self, .timer)
        title = c.opt(String.self, .title)
        audio = c.opt([AudioClip].self, .audio)
        defs = c.opt([GraphDef].self, .defs)
    }
    var isBoard: Bool { board == true }
}

/// One recording made in a notebook.
struct AudioClip: Codable, Equatable, Identifiable {
    var id = UID.make()
    var file: String                    // in the package's audio folder
    var start: Double                   // when it began (seconds since 1970): ink's `at` minus this is where it was written
    var dur: Double = 0
    var name: String
    var text: String? = nil             // what was said (read on the iPad, when asked)
    var gaps: [Double]? = nil           // when something else took the microphone: began, lasted, began, lasted… (not in the sound)
    /// Where in the sound a moment is. Nil when it's outside the recording.
    func at(_ t: Double) -> Double? {
        let g = gaps ?? []
        var skip = 0.0
        for k in stride(from: 0, to: g.count - 1, by: 2) where t > g[k] { skip += min(g[k + 1], t - g[k]) }
        let x = t - start - skip
        return x >= -1 && x <= dur + 2 ? max(0, x) : nil
    }
    var marks: [Double]? = nil          // places you marked, in the sound
    var peaks: [Int]? = nil             // how loud it is along the way (0...100), for the picture of it
    /// What was said, line by line with when.
    var lines: [(s: Double, t: String)] {
        (text ?? "").split(separator: "\n").compactMap { l in
            guard let cut = l.range(of: "  ") else { return nil }
            let bits = l[..<cut.lowerBound].split(separator: ":").compactMap { Double($0) }
            guard !bits.isEmpty else { return nil }
            return (bits.reduce(0) { $0 * 60 + $1 }, String(l[cut.upperBound...]))
        }
    }
    /// Loudness squeezed into at most `n` bars (the loudest in each).
    static func squeeze(_ p: [Int], to n: Int) -> [Int] {
        guard p.count > n, n > 0 else { return p }
        return (0..<n).map { k in p[(k * p.count / n)..<max(k * p.count / n + 1, (k + 1) * p.count / n)].max() ?? 0 }
    }
}

struct SmartRule: Codable, Equatable, Hashable {
    var color: String
    var label: String
    var sym: String? = nil
    var id: String? = nil               // what highlights remember it by (see SmartRule.key); nil = made before it had one
}

/// Decodes a list item by item: an item that can't be read is skipped, not the whole list, and the loss is
/// counted for the thread doing the reading (NotebookFile checks it to keep the original file safe).
struct Lossy<T: Decodable>: Decodable {
    let value: T?
    init(from d: Decoder) throws { value = try? T(from: d) }
    static func list<K: CodingKey>(_ c: KeyedDecodingContainer<K>, _ k: K) -> [T] {
        guard c.contains(k) else { return [] }
        guard let l = try? c.decode([Lossy<T>].self, forKey: k) else { noteLoss(); return [] }
        let out = l.compactMap(\.value)
        if out.count < l.count { noteLoss() }
        return out
    }
    static func noteLoss() {
        let t = Thread.current.threadDictionary
        if let n = t["sn.loss"] as? Int { t["sn.loss"] = n + 1 }
    }
}

enum UID {
    static func make() -> String {
        let a = "abcdefghijklmnopqrstuvwxyz0123456789"
        return String((0..<12).map { _ in a.randomElement()! })
    }
}

extension JSONEncoder {
    static var sn: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; if PackedPoints.write { e.userInfo[PackedPoints.flag] = true }; return e }
}
extension JSONDecoder {
    static var sn: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}

extension KeyedDecodingContainer {
    /// A value that may be missing or of the wrong kind. `try? decode` threw (and built an error with its coding
    /// path) for every key a stroke doesn't have — about 15 per stroke when a notebook opens. This doesn't throw for
    /// a missing key at all.
    @inline(__always) func opt<T: Decodable>(_ t: T.Type, _ k: Key) -> T? { (try? decodeIfPresent(t, forKey: k)) ?? nil }
}
