import Foundation
import CoreGraphics

// MARK: - Ink data (same layout as the prototype's JSON)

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
    var geo: ShapeGeo? = nil
    var raw: [Double]? = nil            // the freehand stroke a shape came from
    var orig: String? = nil             // what it first snapped to
    var cm: String? = nil               // comment id for comment-highlights
    var ps: Double? = nil               // pen: pressure sensitivity (nil = 1)
    var op: Double? = nil               // pen: opacity (nil = 1)
    var ai: String? = nil               // written by Claude/the Assistant and not kept yet: floats above the page (batch id)
    var pat: String? = nil              // tape: pattern (solid | stripes | dots | grid)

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
        return CGRect(x: x0 - pad, y: y0 - pad, width: x1 - x0 + pad * 2, height: y1 - y0 + pad * 2)
    }

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UID.make()
        tool = (try? c.decode(String.self, forKey: .tool)) ?? "pen"
        color = (try? c.decode(String.self, forKey: .color)) ?? "#1d1d1f"
        w = (try? c.decode(Double.self, forKey: .w)) ?? 2.2
        dash = try? c.decode(String.self, forKey: .dash)
        cap = try? c.decode(String.self, forKey: .cap)
        grade = try? c.decode(String.self, forKey: .grade)
        tip = try? c.decode(String.self, forKey: .tip)
        seed = try? c.decode(Int.self, forKey: .seed)
        pts = (try? c.decode([Double].self, forKey: .pts)) ?? []
        tl = try? c.decode([Double].self, forKey: .tl)
        shape = try? c.decode(Bool.self, forKey: .shape)
        closed = try? c.decode(Bool.self, forKey: .closed)
        kind = try? c.decode(String.self, forKey: .kind)
        geo = try? c.decode(ShapeGeo.self, forKey: .geo)
        raw = try? c.decode([Double].self, forKey: .raw)
        orig = try? c.decode(String.self, forKey: .orig)
        cm = try? c.decode(String.self, forKey: .cm)
        ai = try? c.decode(String.self, forKey: .ai)
        op = try? c.decode(Double.self, forKey: .op)
        ps = try? c.decode(Double.self, forKey: .ps)
        pat = try? c.decode(String.self, forKey: .pat)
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
            p.strokes[i].pts = p.strokes[i].pts.map { ($0 * 100).rounded() / 100 }
            if let t = p.strokes[i].tl { p.strokes[i].tl = t.map { ($0 * 100).rounded() / 100 } }
            if let r = p.strokes[i].raw { p.strokes[i].raw = r.map { ($0 * 100).rounded() / 100 } }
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

    var height: Double { h ?? Double(Ink.PH) }
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        id = (try? c.decode(String.self, forKey: .id)) ?? UID.make()
        // one bad stroke or picture used to empty the whole page (and the next save made that permanent):
        // now only that one item is skipped, and the loss is noted so the original file is kept aside
        strokes = Lossy<Stroke>.list(c, .strokes)
        images = Lossy<PageObject>.list(c, .images)
        paper = try? c.decode(String.self, forKey: .paper)
        pdf = try? c.decode(Int.self, forKey: .pdf)
        h = try? c.decode(Double.self, forKey: .h)
        bs = try? c.decode(Double.self, forKey: .bs)
    }
}

/// A page of a whiteboard's PDF export: a frame placed on the board (page units) and the paper it prints on.
struct BoardFrame: Codable, Equatable, Identifiable {
    var id = UID.make()
    var x: Double, y: Double, w: Double
    var size = "letter"                 // letter | a4 | slide
    var land = false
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
    var board: Bool? = nil              // a whiteboard: one page that grows as you write near its edges
    var frames: [BoardFrame]? = nil     // a whiteboard's pages for PDF export

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        paper = (try? c.decode(String.self, forKey: .paper)) ?? "eng"
        pages = Lossy<Page>.list(c, .pages)
        if pages.isEmpty { pages = [Page()] }
        pageH = try? c.decodeIfPresent(Double.self, forKey: .pageH)
        index = (try? c.decode([IndexEntry].self, forKey: .index)) ?? []
        comments = (try? c.decode([Comment].self, forKey: .comments)) ?? []
        marks = (try? c.decode([TutorMark].self, forKey: .marks)) ?? []
        chat = (try? c.decode([TutorMsg].self, forKey: .chat)) ?? []
        draw = (try? c.decode([AIDraw].self, forKey: .draw)) ?? []
        isPDF = (try? c.decode(Bool.self, forKey: .isPDF)) ?? false
        smart = try? c.decode([SmartRule].self, forKey: .smart)
        named = (try? c.decode(Bool.self, forKey: .named)) ?? false
        board = try? c.decode(Bool.self, forKey: .board)
        frames = try? c.decode([BoardFrame].self, forKey: .frames)
    }
    var isBoard: Bool { board == true }
}

struct SmartRule: Codable, Equatable, Hashable {
    var color: String
    var label: String
    var sym: String? = nil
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

/// Lets shape geometry (numbers, bools, strings, nested arrays) round-trip through JSON.
struct AnyCodable: Codable, Equatable {
    let value: Any
    init(_ v: Any) { value = v }
    init(from d: Decoder) throws {
        let c = try d.singleValueContainer()
        if let b = try? c.decode(Bool.self) { value = b }
        else if let n = try? c.decode(Double.self) { value = n }
        else if let s = try? c.decode(String.self) { value = s }
        else if let a = try? c.decode([AnyCodable].self) { value = a.map { $0.value } }
        else if let o = try? c.decode([String: AnyCodable].self) { value = o.mapValues { $0.value } }
        else { value = NSNull() }
    }
    func encode(to e: Encoder) throws {
        var c = e.singleValueContainer()
        switch value {
        case let b as Bool: try c.encode(b)
        case let n as Double: try c.encode(n)
        case let n as Int: try c.encode(n)
        case let s as String: try c.encode(s)
        case let a as [Any]: try c.encode(a.map { AnyCodable($0) })
        case let o as [String: Any]: try c.encode(o.mapValues { AnyCodable($0) })
        default: try c.encodeNil()
        }
    }
    static func == (a: AnyCodable, b: AnyCodable) -> Bool { String(describing: a.value) == String(describing: b.value) }
}

extension JSONEncoder {
    static var sn: JSONEncoder { let e = JSONEncoder(); e.dateEncodingStrategy = .iso8601; return e }
}
extension JSONDecoder {
    static var sn: JSONDecoder { let d = JSONDecoder(); d.dateDecodingStrategy = .iso8601; return d }
}
