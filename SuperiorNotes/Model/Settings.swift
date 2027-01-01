import SwiftUI
import Security

struct PenCfg: Codable, Equatable, Hashable {
    var color = "#1d1d1f"; var w = 2.2; var dash = "solid"
    var sens: Double? = nil      // how much pressure changes width (nil = 1)
    var smooth: Double? = nil    // smoothing of shaky lines (nil = 0)
    var op: Double? = nil        // opacity (nil = 1)
    var taper: Bool? = nil       // thin start and end
    var name: String? = nil      // a preset's name (shown when you hold it and in the Pencil ring)
}
struct HLCfg: Codable, Equatable, Hashable { var color = "#ffd60a"; var w = 22.0; var cap = "round"; var cm: Bool? = nil; var sym: String? = nil; var name: String? = nil
    var ix: Bool? = nil          // highlighter: false = not filed in the index, even in a category's colour
}
struct EraserCfg: Codable, Equatable {
    var mode = "stroke"; var r = 14.0
    var back: Bool? = nil        // after each erase, back to the tool you had (nil = off)
}
struct TextCfg: Codable, Equatable {
    var size = 18.0; var color = "#1d1d1f"; var font = "system"; var grid = false
    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), z = TextCfg()
        size = (try? c.decode(Double.self, forKey: .size)) ?? z.size; color = (try? c.decode(String.self, forKey: .color)) ?? z.color
        font = (try? c.decode(String.self, forKey: .font)) ?? z.font; grid = (try? c.decode(Bool.self, forKey: .grid)) ?? z.grid
    }
}
struct Presets: Codable, Equatable {
    var pen: [PenCfg] = [PenCfg(color: "#1d1d1f", w: 2.2), PenCfg(color: "#1d1d1f", w: 4.2), PenCfg(color: "#0a60ff", w: 3), PenCfg(color: "#e0352b", w: 3), PenCfg(color: "#1d1d1f", w: 2.6, dash: "dash")]
    var hl: [HLCfg] = [HLCfg(color: "#ffd60a", w: 22), HLCfg(color: "#5ee07a", w: 22), HLCfg(color: "#ff7fc4", w: 22), HLCfg(color: "#ffd60a", w: 30, cap: "flat"), HLCfg(color: "#c9a3ff", w: 22, cap: "round", cm: true)]
    /// Marker presets (the marker's settings have the highlighter's shape: colour, width, tip — "flat" = chisel)
    var mk: [HLCfg] = [HLCfg(color: "#1d1d1f", w: 8), HLCfg(color: "#e5322d", w: 10, cap: "flat"), HLCfg(color: "#2f7ff0", w: 8)]
    init() {}
    // each list on its own, so settings saved before one existed keep the others (instead of all resetting)
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self), z = Presets()
        pen = (try? c.decode([PenCfg].self, forKey: .pen)) ?? z.pen
        hl = (try? c.decode([HLCfg].self, forKey: .hl)) ?? z.hl
        mk = (try? c.decode([HLCfg].self, forKey: .mk)) ?? z.mk
    }
}
struct Gestures: Codable, Equatable {
    var tap = "edit", dtap = "none", tap2 = "undo", tap3 = "redo", finger = "scroll"
    var hold = "lasso"            // finger hold: lasso = selects shapes, pictures and text · all = also any ink · none
    var ptap: String? = nil, psq: String? = nil   // Pencil double-tap / squeeze (nil = follow iPad setting)
    // added later, so optional (older saved settings don't have them); nil = nothing
    var dtap2: String? = nil      // two-finger double tap
    var dtap3: String? = nil      // three-finger double tap
    var hold2: String? = nil      // two-finger touch and hold
    var hold3: String? = nil      // three-finger touch and hold
    var selShort: Bool? = nil     // on a selection, two-finger hold duplicates it and three-finger hold copies it (nil = on)
}

/// Everything adjustable, mirroring the prototype's `T` object. Saved as one JSON blob.
struct ToolState: Codable, Equatable {
    /// iPads older than the A14/M1: glass over the page while you write is a lot of extra work for them, so they start
    /// with Simple look on (it changes only the bars and panels, never the ink). Anyone can switch it either way.
    static let olderIPad: Bool = {
        var u = utsname(); uname(&u)
        let m = withUnsafeBytes(of: &u.machine) { String(decoding: $0.prefix { $0 != 0 }, as: UTF8.self) }
        return Power.isSlow(m)
    }()
    func onSide(_ s: String) -> Bool { railPos == s || railPos2 == s }
    var tool = "pen" { didSet { if ToolState.isInk(tool) { lastInk = tool } } }
    var pen = PenCfg()
    var hl = HLCfg()
    var mk = HLCfg(color: "#1d1d1f", w: 8)     // the marker
    var tp = HLCfg(color: "#f2c12e", w: 18, cap: "flat")    // tape: covers what's under it until tapped
    var tpPat = "stripes"                       // tape pattern: solid | stripes | dots | grid
    var tpHide = false                          // tape mode: highlights in the Answer colour are covered too
    var locked: [String] = []                   // notebooks and folders that open with Face ID (ids)
    var exportMarker = false                    // marker ink in exports (only the part on the page)
    var markerAdded = false                     // the marker button was put in your toolbar once
    var scribbleMarkerAdded = false             // the marker was added to scribble-to-erase once (settings saved before it was a default)
    var er = EraserCfg()
    var sel = "stroke"                 // lasso: stroke | precise
    var wmode = "keep"                 // resize: keep line width | scale
    var cpen: [String] = []            // custom pen colours
    var chl: [String] = []             // custom highlighter colours
    var presets = Presets()
    var theme = "dark"
    var xshapes = false
    var gridsnap = true
    var cols = 1
    var tabsPos = "top"
    var railPos = "left"                  // writing toolbar: side
    var railPos2 = "left"                 // second toolbar (undo, AI, add-ons, more)
 var quickItems: [String]? = nil       // Pencil quick ring, in order (nil = defaults)
    var smartOn = true
    var smart: [SmartRule] = [SmartRule(color: "#ff7fc4", label: "Problem"), SmartRule(color: "#ffd60a", label: "Answer")]
    var text = TextCfg()
    var showComments = true
    var loopSel = true
    var scribble = true
    var scribbleTools = ["pen", "pencil", "marker"]   // brushes whose scribble erases (the marker and highlighter erase only their own kind)
    var holdShape = true
    var g = Gestures()
    var localOcr = true
    var videoTranscribe = false         // videos with no captions are transcribed on the iPad
    var sort = "recent"
    var lastPaper = "eng"
    var keepPDF = true
    var claudeModel = "claude-sonnet-5-5"
    var cloudProvider = "openrouter"      // AI service (see AI.providers)
    var cloudModel = ""
    var cloudBase = ""                    // custom service address
    var cloudRead = false                 // the AI service double-checks handwriting it can see
    var cloudNotes = false                // titles, summaries, contents and fixes from the AI service
    var remoteOn = false                  // Claude connector (MCP through the cloud relay)
    var remoteURL = "https://superior-notes-mcp.rehan0kh.workers.dev"
    var remoteKey = ""

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let z = ToolState()
        func v<T: Decodable>(_ k: CodingKeys, _ def: T) -> T { (try? c.decode(T.self, forKey: k)) ?? def }
        tool = v(.tool, z.tool); if tool == "review" || tool == "pencil" { tool = "pen" }   // Review and the pencil tool were removed
        pen = v(.pen, z.pen); hl = v(.hl, z.hl); er = v(.er, z.er)
        mk = v(.mk, z.mk); exportMarker = v(.exportMarker, z.exportMarker); markerAdded = v(.markerAdded, z.markerAdded)
        sel = v(.sel, z.sel); wmode = v(.wmode, z.wmode); cpen = v(.cpen, z.cpen); chl = v(.chl, z.chl); presets = v(.presets, z.presets)
        theme = v(.theme, z.theme); xshapes = v(.xshapes, z.xshapes); gridsnap = v(.gridsnap, z.gridsnap)
        cols = v(.cols, z.cols); tabsPos = v(.tabsPos, z.tabsPos); railPos = v(.railPos, z.railPos); railPos2 = v(.railPos2, z.railPos2); quickItems = v(.quickItems, z.quickItems); bars = v(.bars, z.bars); presetRoom = v(.presetRoom, z.presetRoom); hud = v(.hud, z.hud); barSize = v(.barSize, z.barSize); barHold = v(.barHold, z.barHold); pillZoom = v(.pillZoom, z.pillZoom); tabName = v(.tabName, z.tabName); libSize = v(.libSize, z.libSize); recRate = v(.recRate, z.recRate); recWords = v(.recWords, z.recWords); recSkip = v(.recSkip, z.recSkip); recLead = v(.recLead, z.recLead); recFollow = v(.recFollow, z.recFollow); liteBelow = v(.liteBelow, z.liteBelow); lastInk = v(.lastInk, ToolState.isInk(tool) ? tool : z.lastInk)
        toolbars = v(.toolbars, z.toolbars); tallBars = v(.tallBars, z.tallBars); turn = v(.turn, z.turn)
        // the marker arrived after your toolbars were set up: put it next to the highlighter, once
        if !markerAdded, var bars = toolbars, !bars.contains(where: { $0.items.contains("marker") }) {
            if let b = bars.firstIndex(where: { $0.items.contains("hl") }), let i = bars[b].items.firstIndex(of: "hl") { bars[b].items.insert("marker", at: i + 1) }
            else if !bars.isEmpty { bars[0].items.insert("marker", at: 0) }
            toolbars = bars
        }
        markerAdded = true
        if !c.contains(.railPos2) { railPos2 = railPos }      // older settings: both pieces on the edge you had
        smartOn = v(.smartOn, z.smartOn); smart = v(.smart, z.smart); text = v(.text, z.text)
        showComments = v(.showComments, z.showComments); loopSel = v(.loopSel, z.loopSel); scribble = v(.scribble, z.scribble); holdShape = v(.holdShape, z.holdShape)
        g = v(.g, z.g); localOcr = v(.localOcr, z.localOcr); scribbleTools = v(.scribbleTools, z.scribbleTools); scribbleMarkerAdded = v(.scribbleMarkerAdded, z.scribbleMarkerAdded)
        if !scribbleMarkerAdded, !scribbleTools.contains("marker") { scribbleTools.append("marker") }
        scribbleMarkerAdded = true
        videoTranscribe = v(.videoTranscribe, z.videoTranscribe); sort = v(.sort, z.sort); lastPaper = v(.lastPaper, z.lastPaper)
        keepPDF = v(.keepPDF, z.keepPDF); claudeModel = v(.claudeModel, z.claudeModel)
        cloudProvider = v(.cloudProvider, z.cloudProvider); cloudModel = v(.cloudModel, z.cloudModel); cloudBase = v(.cloudBase, z.cloudBase)
        cloudRead = v(.cloudRead, z.cloudRead); cloudNotes = v(.cloudNotes, z.cloudNotes)
        remoteOn = v(.remoteOn, z.remoteOn); remoteURL = v(.remoteURL, z.remoteURL); if remoteURL.isEmpty { remoteURL = "https://superior-notes-mcp.rehan0kh.workers.dev" }; remoteKey = v(.remoteKey, z.remoteKey)
        hlText = try? c.decodeIfPresent(Bool.self, forKey: .hlText)
        pressure = v(.pressure, z.pressure); hoverPreview = v(.hoverPreview, z.hoverPreview); pageNums = v(.pageNums, z.pageNums)
        awake = v(.awake, z.awake); haptics = v(.haptics, z.haptics); holdTime = v(.holdTime, z.holdTime); hand = v(.hand, z.hand)
        lockFree = v(.lockFree, z.lockFree); lockRatio = v(.lockRatio, z.lockRatio); lastSize = v(.lastSize, z.lastSize)
        graph = v(.graph, z.graph); dots = v(.dots, z.dots); railItems = v(.railItems, z.railItems); starred = v(.starred, z.starred); templates = v(.templates, z.templates); resume = v(.resume, z.resume); graphs = v(.graphs, z.graphs); starOnly = v(.starOnly, z.starOnly); energy = v(.energy, z.energy); fullScreen = v(.fullScreen, z.fullScreen); aiFloat = v(.aiFloat, z.aiFloat); aiNatural = v(.aiNatural, z.aiNatural); awakeMode = c.contains(.awakeMode) ? v(.awakeMode, z.awakeMode) : (awake ? "always" : z.awakeMode)
        hwEngine = v(.hwEngine, z.hwEngine); hwWhen = v(.hwWhen, z.hwWhen); hwLang = v(.hwLang, z.hwLang)
        ai = v(.ai, z.ai); aiTitles = v(.aiTitles, z.aiTitles); aiPageTitles = v(.aiPageTitles, z.aiPageTitles)
        aiSummary = v(.aiSummary, z.aiSummary); aiTags = v(.aiTags, z.aiTags); aiDrawings = v(.aiDrawings, z.aiDrawings); aiFix = v(.aiFix, z.aiFix); aiSuggest = v(.aiSuggest, z.aiSuggest); aiOutline = v(.aiOutline, z.aiOutline); aiDescribe = v(.aiDescribe, z.aiDescribe)
        if claudeModel == "apple" { claudeModel = "claude-sonnet-5-5" }
        eraserAgain = v(.eraserAgain, z.eraserAgain); tapTwice = v(.tapTwice, z.tapTwice); keepDays = v(.keepDays, z.keepDays); tp = v(.tp, z.tp); tpPat = v(.tpPat, z.tpPat); tpHide = v(.tpHide, z.tpHide); locked = v(.locked, z.locked); pageGap = v(.pageGap, z.pageGap); pageShadow = v(.pageShadow, z.pageShadow); zoomTo = v(.zoomTo, z.zoomTo); freePan = v(.freePan, z.freePan); aiOff = v(.aiOff, z.aiOff); lite = v(.lite, z.lite); simpleUI = v(.simpleUI, z.simpleUI); advanced = v(.advanced, z.advanced); snapStrength = v(.snapStrength, z.snapStrength); snapRelease = v(.snapRelease, z.snapRelease); snapRest = v(.snapRest, z.snapRest); selSnap = v(.selSnap, z.selSnap); selSnapStrength = v(.selSnapStrength, z.selSnapStrength); predictInk = v(.predictInk, z.predictInk); hz120 = v(.hz120, z.hz120); tileWorkers = v(.tileWorkers, z.tileWorkers); preload = v(.preload, z.preload); pinchSharpen = v(.pinchSharpen, z.pinchSharpen); decel = v(.decel, z.decel); minZoom = v(.minZoom, z.minZoom); versionMins = v(.versionMins, z.versionMins); simpleUIChecked = v(.simpleUIChecked, false); if !simpleUIChecked { if ToolState.olderIPad { simpleUI = true }; simpleUIChecked = true }; diagnostics = v(.diagnostics, z.diagnostics); maxZoom = v(.maxZoom, z.maxZoom); undoSteps = v(.undoSteps, z.undoSteps)
    }
    var hlText: Bool? = nil   // highlighter snaps to PDF text (nil = on)
    var freePan = true        // pages can be dragged past their edges, half a screen each way
    var eraserAgain = "options" // tapping the eraser while it's in use: options | back (to the last pen)
    var tapTwice = false      // double-tap a tool: it's on for one stroke, then back to the tool you had
    var keepDays = 30         // how long earlier versions of notebooks are kept
    var pageGap = "normal"    // space between pages: tight | normal | roomy
    var pageShadow = true     // pages cast a shadow
    var zoomTo = 2.0          // how far the zoom-in gesture zooms
    var aiOff = false         // one switch for every AI feature (panel, smart features, AI service, connector)
    var lite = "auto"         // Lighter mode: off | auto (Low Power Mode or a hot iPad) | on
    var simpleUI = ToolState.olderIPad   // Simple look: solid bars and panels instead of glass (on by default on pre-A14 iPads)
    var simpleUIChecked = true           // older iPads were switched to Simple look once (build 277 saved it off)
    var diagnostics = true    // timing numbers for problem reports, usage counts; off = none of it is recorded
    var advanced = false      // Settings shows the advanced options too
    var snapStrength = 0.22   // how close to a grid line snaps (share of a square)
    var snapRelease = true    // pulled off a grid line while dragging, it stays free for the rest of that drag
    var snapRest = 0.35       // seconds resting near a line before snapping comes back
    var selSnap = false       // a moved selection (ink, pictures, text) lines its edges up with the grid
    var selSnapStrength = 0.22 // how close counts as on a line for selections (share of a square)
    var predictInk = true     // ink reaches a little ahead of the Pencil (redrawn exactly a frame later)
    var hz120 = true          // ask for 120 Hz while the Pencil is down
    var tileWorkers = 0       // threads drawing pages (0 = automatic)
    var preload = "normal"    // how far above and below the screen pages are drawn ahead: small | normal | large
    var pinchSharpen = true   // redraw sharp mid-pinch once the fingers slow down
    var decel = "normal"      // scrolling glide: normal | fast (stops sooner)
    var minZoom = 0.5         // furthest zoom out
    var versionMins = 15      // minutes between kept copies of a notebook
    var maxZoom = 4.0         // how far pages zoom in
    var undoSteps = 150       // how many steps Undo remembers (each one keeps a copy of the pages it changed)
    var pressure = true       // Pencil pressure changes line width
    var hoverPreview = true   // dot where the Pencil will land
    var pageNums = true
    var awake = false         // keep the screen on while writing (old switch; see awakeMode)
    var awakeMode = "pencil"  // pencil: on while the Pencil is in use · always: in notebooks · off: the iPad decides
    var haptics = true
    var holdTime = "normal"   // hold-to-snap: fast / normal / slow
    var hand = "right"        // writing hand: panels open on the other side
    var lockFree: [String: Bool] = [:]    // per shape type: off the grid
    var lockRatio: [String: Bool] = [:]   // per shape type: keep proportions
    var lastSize = "letter"               // page size for new notebooks
    var graph = GraphPrefs()
    var railItems: [String]? = nil        // toolbar contents and order (nil = default)
    var starred: [String] = []
    var templates: [String] = []          // notebooks new ones can start from
    var resume = true                     // start in the notebook that was open when the app closed
    var graphs = true
    var starOnly = false
    var energy = false                    // battery monitor readout
    var recRate = 64                      // recordings: kilobits a second (32 | 64 | 128)
    var recWords = "charging"             // what was said gets written down: ask | charging | stop
    var recSkip = 10                      // the player's skip buttons, in seconds
    var recLead = 4.0                     // tapping writing plays from this many seconds before it
    var recFollow = true                  // while playing, the page follows what you were writing
    var barSize = "normal"                // toolbar buttons: small | normal | large
    var barHold = 0.45                    // seconds holding a toolbar before arranging starts
    var pillZoom = true                   // the zoom beside the page number
    var tabName = "normal"                // how much of a name a tab shows: short | normal | long
    var libSize = "normal"                // covers in the library: small | normal | large
    /// A toolbar cell's side for the chosen button size (read by the grid and the buttons).
    nonisolated(unsafe) private(set) static var cell: CGFloat = 54
    static func sized(_ s: String) { cell = ["small": 46, "large": 62][s] ?? 54 }
    var turn = "all"                      // which ways the screen may turn: all | landscape | portrait
    var hud = HUDParts()                  // what the corner readout shows
    var liteBelow = 20                    // Automatic lighter mode also turns on at this much battery (0 = never)
    var presetRoom = 0                    // cells the presets take on a toolbar (0 = enough for the tool with the most)
    var lastInk = "pen"                   // the last of pen, highlighter, marker: whose presets show while you erase or select
    var bars: [String: GridRect] = [:]   // where each bar sits on the screen grid (cells)
    var aiFloat = true                    // Claude's writing floats above the page until you keep it
    var aiNatural = true                  // Claude writes and draws like a hand, not a font
    var fullScreen = true                 // hide the status bar; the corner readout shows the time and battery instead
    var hwEngine = "both"                 // both (Google + Apple) | apple
    var hwWhen = "idle"                   // idle (after writing) | close | charging
    var hwLang = "en-US"
    var ai = true                         // Apple Intelligence features (on-device)
    var aiTitles = true                   // name untitled notebooks
    var aiPageTitles = true
    var aiSummary = true
    var aiTags = true
    var aiDrawings = true                 // iPadOS 27: describe drawings
    var aiFix = true
    var aiSuggest = true                  // offer a better name when the model thinks it's clearly better
    var aiOutline = true                  // contents with levels, kept up to date
    var aiDescribe = true                 // descriptions under notebooks and pages                      // fix misreadings ("foo" → "for") using the other guesses and the sentence                  // library shows only starred things                     // an L drawn and held becomes a graph (off: just two lines)            // starred library items (ids are paths; kept in step on rename/move)
    var toolbars: [Toolbar]? = nil        // the toolbars and what's in each (nil = from the old single list, or the defaults)
    var tallBars: [Toolbar]? = nil        // in portrait, when it has buttons of its own (nil = the same as in landscape)
    /// The screen is in portrait (the toolbar grid keeps this right as the iPad turns).
    nonisolated(unsafe) private(set) static var tall = false
    static func turned(_ t: Bool) { if tall != t { tall = t } }
    mutating func setBars(_ l: [Toolbar]) { if Self.tall, tallBars != nil { tallBars = l } else { toolbars = l; railItems = nil } }
    mutating func forgetPlace(_ id: String) { for k in Self.tall && tallBars != nil ? ["tall:" + id] : [id, "split:" + id, "tall:" + id] { bars[k] = nil } }
    /// Every toolbar, cleaned up: no pencil, each button in one toolbar only, presets in one toolbar only, More always somewhere.
    var barList: [Toolbar] {
        var list = (Self.tall ? tallBars : nil) ?? toolbars ?? Toolbar.migrate(railItems)
        var seen = Set<String>()
        for j in list.indices { list[j].items = list[j].items.filter { $0 != "|" && $0 != "pencil" && RailItem.known($0) && seen.insert($0).inserted } }
        if !seen.contains("more"), !list.isEmpty { list[list.count - 1].items.append("more") }
        if list.isEmpty { list = Toolbar.defaults }
        return list
    }
    /// Cells the presets take on a toolbar with `others` more buttons (the same for every tool, see BarPlan.slots).
    func presetSlots(others: Int, cells: Int) -> Int {
        let l = railList, counts = [("pen", presets.pen.count), ("hl", presets.hl.count), ("marker", presets.mk.count)].filter { l.contains($0.0) }.map(\.1)
        return BarPlan.slots(counts: counts, others: others, cells: cells, chosen: presetRoom)
    }
    /// Everything on any toolbar (for "is X on a toolbar?" checks).
    var railList: [String] { barList.flatMap(\.items).filter { !aiOff || $0 != "ai" } }
    var quickList: [String] { (quickItems ?? QuickItem.defaults).filter { (!aiOff || $0 != "ai") && $0 != "pencil" } }              // how new graphs start: whatever was last chosen
    var dots: [String: Bool] = [:]        // resize dots: "shape", "graph", "select" (missing = shown)
    func dotsOn(_ k: String) -> Bool { dots[k] ?? true }
}

/// Graph choices carried over to the next graph.
struct GraphPrefs: Codable, Equatable {
    var labels: Bool? = nil, arrows: Bool? = nil, angles: Bool? = nil, pia: Bool? = nil, pix: Bool? = nil, rings: Bool? = nil
    var xstep: Double? = nil, ystep: Double? = nil, tstep: Double? = nil
    var ticks: Bool? = nil, grid: Bool? = nil, names: Bool? = nil, fs: Double? = nil      // new graphs: tick marks, grid lines, axis names, number size
    var deg: Bool? = nil, eqLabel: Bool? = nil, keyPts: Bool? = nil                      // new curves: degrees, equation shown, key points marked
    var live: Bool? = nil, fit: Bool? = nil                                              // curves change while typing; drawn curves become equations
    var auto: Bool? = nil                                                                // new graphs: ticks set themselves (nil = on)
    var scribbleFill: Bool? = nil                                                        // a scribble inside a graph shades the area it's in (nil = on)
    /// New curves start with these.
    func applyCurve(_ g: inout ShapeGeo) {
        if g.tpl == "custom" || g.tpl == nil { g.deg = deg == true ? true : nil }
        g.eqLabel = eqLabel != false ? true : nil      // labels on by default: you can see which line is which
        g.keyPts = keyPts == true ? true : nil
    }
    func apply(_ g: inout ShapeGeo, polar: Bool) {
        if let v = ticks { g.ticks = v }
        if let v = grid, !polar { g.grid = v }
        if let v = fs { g.fs = v }
        if names == true, !polar { g.xname = g.xname ?? "x"; g.yname = g.yname ?? "y" }
        if let v = labels { g.labels = v }
        if !polar, let v = arrows { g.arrows = v }
        if let v = angles { g.angles = v }
        if let v = pia { g.pia = v }
        if !polar, let v = pix { g.pix = v }
        if let v = rings { g.rings = v }
        g.auto = auto != false ? true : nil
        if g.auto != true, !polar { if let v = xstep { g.xstep = v }; if let v = ystep { g.ystep = v } }
        if polar, let v = tstep { g.tstep = v }
    }
    mutating func learn(_ g: ShapeGeo) {
        labels = g.labels; angles = g.angles; pia = g.pia; rings = g.rings; ticks = g.ticks; fs = g.fs
        if g.polar != true { grid = g.grid; names = !(g.xname ?? "").isEmpty || !(g.yname ?? "").isEmpty }
        if g.polar == true { tstep = g.tstep } else { arrows = g.arrows; pix = g.pix; if g.auto != true { xstep = g.xstep; ystep = g.ystep } }
    }
}

@MainActor
final class Settings: ObservableObject {
    static let shared = Settings()
    @Published var t: ToolState { didSet { if t != oldValue { save(); Power.sync(t); MarkerExport.on = t.exportMarker; NotebookFile.keepDays = t.keepDays; if t.smart != oldValue.smart { renamed() } } } }
    /// A highlighter category changed: entries in open notebooks take its new name.
    private func renamed() { for e in UIState.shared.editors.allObjects where !e.gone && e.nb.smart == nil { e.categoriesChanged() } }
    private let key = "sn.tools.v1"

    init() {
        if let d = UserDefaults.standard.data(forKey: key), let s = try? JSONDecoder().decode(ToolState.self, from: d) { t = s } else { t = ToolState() }
        Power.sync(t)
        // write any pending change before the app is suspended
        NotificationCenter.default.addObserver(forName: UIApplication.willResignActiveNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.saveNow() }
        }
    }
    func saveNow() {
        saveWork?.cancel(); saveWork = nil
        if let d = try? JSONEncoder().encode(t) { UserDefaults.standard.set(d, forKey: key) }
    }
    private var saveWork: DispatchWorkItem?
    private func save() {
        saveWork?.cancel()
        let w = DispatchWorkItem { [weak self] in guard let self else { return }; if let d = try? JSONEncoder().encode(self.t) { UserDefaults.standard.set(d, forKey: self.key) } }
        saveWork = w; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4, execute: w)
    }

    var dark: Bool { t.theme != "light" }
    var pal: Palette { Palette(dark: dark) }

    var apiKey: String {
        get { Keychain.read("claude-api-key") ?? "" }
        set { objectWillChange.send(); if newValue.isEmpty { Keychain.delete("claude-api-key") } else { Keychain.write("claude-api-key", newValue) } }
    }
}

enum Keychain {
    private static func q(_ k: String) -> [String: Any] { [kSecClass as String: kSecClassGenericPassword, kSecAttrService as String: "SuperiorNotes", kSecAttrAccount as String: k] }
    static func read(_ k: String) -> String? {
        var query = q(k); query[kSecReturnData as String] = true; query[kSecMatchLimit as String] = kSecMatchLimitOne
        var out: AnyObject?
        guard SecItemCopyMatching(query as CFDictionary, &out) == errSecSuccess, let d = out as? Data else { return nil }
        return String(data: d, encoding: .utf8)
    }
    static func write(_ k: String, _ v: String) {
        delete(k)
        var query = q(k); query[kSecValueData as String] = Data(v.utf8); query[kSecAttrAccessible as String] = kSecAttrAccessibleAfterFirstUnlock
        SecItemAdd(query as CFDictionary, nil)
    }
    static func delete(_ k: String) { SecItemDelete(q(k) as CFDictionary) }
}

/// Everything the toolbar can hold.
enum RailItem {
    static let all: [(String, String, String)] = [
        ("pen", "Pen", "pen"), ("hl", "Highlighter", "hl"), ("marker", "Marker", "marker"), ("eraser", "Eraser", "eraser"),
        ("lasso", "Select", "lasso"), ("text", "Text", "text"), ("image", "Add image", "image"), ("presets", "Presets", "circle.grid.2x1.fill"),
        ("tape", "Tape", "tape"), ("laser", "Laser", "laser"), ("magnifier", "Magnifier", "plus.magnifyingglass"), ("ruler", "Ruler", "ruler"), ("record", "Record", "mic"), ("units", "Units", "function"),
        ("undo", "Undo", "undo"), ("redo", "Redo", "redo"), ("ai", "AI", "bubble.left.and.text.bubble.right"), ("index", "Index", "index"),
        ("history", "History", "history"), ("clip", "Clipboard", "clip"), ("timer", "Timer", "timer"), ("addpage", "Add page", "doc.badge.plus"),
        ("peek", "Quick view", "sidebar.right"), ("export", "Export", "square.and.arrow.up"), ("addons", "Add-ons", "puzzlepiece.extension"), ("more", "More", "more")]
    static func label(_ k: String) -> String { all.first { $0.0 == k }?.1 ?? k }
    static func known(_ k: String) -> Bool { all.contains { $0.0 == k } }
    static func icon(_ k: String) -> String { all.first { $0.0 == k }?.2 ?? k }
    static let tools: Set<String> = ["pen", "hl", "marker", "eraser", "lasso", "text", "image", "tape", "laser"]
}

/// One toolbar on the screen: its id (its place on the grid is stored under it) and its buttons in order.
/// "presets" is the brush presets of the pen or highlighter in use, as one item that lives in one toolbar.
struct Toolbar: Codable, Equatable, Identifiable {
    var id: String
    var items: [String]
    static let defaults = [Toolbar(id: "rail0", items: ["pen", "hl", "marker", "eraser", "lasso", "text", "image", "presets"]),
                           Toolbar(id: "rail1", items: ["undo", "redo", "ai", "addons", "more"])]
    /// From the old single list, where "|" split the writing tools from the rest: the presets go after the
    /// last writing tool of the first toolbar (they used to follow the last tool of each, so showed twice).
    static func migrate(_ old: [String]?) -> [Toolbar] {
        guard let old else { return defaults }
        let l = old.filter { $0 != "pencil" }
        let cut = l.firstIndex(of: "|")
        var a = cut.map { Array(l[..<$0]) } ?? l, b = cut.map { Array(l[($0 + 1)...]) } ?? []
        if let i = a.lastIndex(where: { RailItem.tools.contains($0) }) { a.insert("presets", at: i + 1) }
        else if let i = b.lastIndex(where: { RailItem.tools.contains($0) }) { b.insert("presets", at: i + 1) }
        else { a.append("presets") }
        return b.isEmpty ? [Toolbar(id: "rail0", items: a)] : [Toolbar(id: "rail0", items: a), Toolbar(id: "rail1", items: b)]
    }
}


/// What can go in the Pencil quick ring: tools, actions, your presets, and add-on buttons ("addon:<id>:<function>").
enum QuickItem {
    static let defaults = ["pen", "hl", "eraser", "lasso", "text", "undo", "pp0", "pp1", "pp2", "pp3"]
    static let basics: [(String, String)] = [("pen", "Pen"), ("hl", "Highlighter"), ("marker", "Marker"), ("eraser", "Eraser"), ("lasso", "Select"), ("text", "Text"),
                                             ("undo", "Undo"), ("redo", "Redo"), ("ai", "AI"), ("image", "Add image"), ("addpage", "Add page")]
    @MainActor static func label(_ k: String) -> String {
        let t = Settings.shared.t
        if k.hasPrefix("pp"), let n = Int(k.dropFirst(2)) { return (n < t.presets.pen.count ? t.presets.pen[n].name : nil) ?? "Pen preset \(n + 1)" }
        if k.hasPrefix("hp"), let n = Int(k.dropFirst(2)) { return (n < t.presets.hl.count ? t.presets.hl[n].name : nil) ?? "Highlighter preset \(n + 1)" }
        if k.hasPrefix("mp"), let n = Int(k.dropFirst(2)) { return (n < t.presets.mk.count ? t.presets.mk[n].name : nil) ?? "Marker preset \(n + 1)" }
        if k.hasPrefix("addon:") {
            let b = k.split(separator: ":").map(String.init)
            if b.count == 3, let a = Addons.shared.list.first(where: { $0.id == b[1] }) { return a.name + ": " + ((a.buttons ?? []).first { $0.function == b[2] }?.name ?? b[2]) }
            return "Add-on button"
        }
        return basics.first { $0.0 == k }?.1 ?? k
    }
}


/// Whether marker ink goes into exports, readable from the export code off the main thread.
enum MarkerExport { nonisolated(unsafe) static var on = false }

/// The highlighter and the marker keep their settings in the same shape (colour, width, tip): these say where
/// each one's are, so the brush panel, presets and toolbar handle both with the same code.
extension ToolState {
    static func hlList(_ tool: String) -> WritableKeyPath<ToolState, [HLCfg]> { tool == "marker" ? \.presets.mk : \.presets.hl }
    static func hlCur(_ tool: String) -> WritableKeyPath<ToolState, HLCfg> { tool == "marker" ? \.mk : \.hl }
    static func isInk(_ tool: String) -> Bool { tool == "pen" || tool == "hl" || tool == "marker" }
}
