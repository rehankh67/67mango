import SwiftUI
import UniformTypeIdentifiers
#if canImport(MLKitCommon)
import MLKitCommon
#endif

/// An on/off setting: a native iOS switch.
struct Check: View {
    let label: String
    @Binding var on: Bool
    @Environment(\.pal) var pal
    var body: some View {
        Toggle(isOn: $on) { Text(label).font(.system(size: 15)).foregroundStyle(Color.primary) }
            .toggleStyle(.switch).tint(Color.accentColor)
            .frame(minHeight: 36)
    }
}

struct H3: View {
    let s: String
    var body: some View { Text(s).font(.system(size: 15, weight: .bold)).padding(.top, 20).padding(.bottom, 2).frame(maxWidth: .infinity, alignment: .leading) }
}

struct PickRow: View {
    let label: String
    let options: [(String, String)]
    @Binding var value: String
    @Environment(\.pal) var pal
    var body: some View {
        Picker(label, selection: $value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }.pickerStyle(.menu)
    }
}

/// The highlighter's categories: each has a colour of its own and a name.
struct RulesEditor: View {
    @Binding var rules: [SmartRule]
    var on: Binding<Bool>? = nil         // the app-wide switch (a notebook's own categories are always on)
    @EnvironmentObject var set: Settings
    var body: some View {
        let used = Set(rules.map { $0.color.lowercased() }), swatches = set.t.hlSwatches(rules)
        VStack(alignment: .leading, spacing: 8) {
            if let on { Check(label: "Smart highlighter", on: on) }
            // rows are bound by position with a bounds check, so deleting one can't crash a field still on screen
            ForEach(Array(rules.enumerated()), id: \.offset) { i, r in
                VStack(alignment: .leading, spacing: 2) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(swatches, id: \.self) { c in
                                let mine = r.color.lowercased() == c.lowercased()
                                let taken = !mine && used.contains(c.lowercased())      // one colour, one category
                                Button { recolor(i, c) } label: { Swatch(hex: c, on: mine, size: 22).frame(height: 44).opacity(taken ? 0.25 : 1) }
                                    .buttonStyle(.plain).disabled(taken)
                            }
                        }
                    }
                    HStack {
                        TextField("Name", text: Binding(get: { i < rules.count ? rules[i].label : "" }, set: { if i < rules.count { rules[i].label = $0 } }))
                            .font(.system(size: 15))
                            .padding(.horizontal, 12).frame(height: 40).fieldBG()
                        Button { if i < rules.count { rules.remove(at: i) } } label: {
                            Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(Color.secondary).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Delete \(r.name)")
                    }
                }
            }
            Button { add() } label: { Label("Add category", systemImage: "plus") }.buttonStyle(.bordered)
                .disabled(SmartRule.freeColor(rules, from: swatches) == nil)
        }
    }
    /// Highlights made in the old colour stay in this category.
    func recolor(_ i: Int, _ c: String) {
        guard i < rules.count else { return }
        var l = rules
        SmartRule.settle(&l); l[i].color = c
        rules = l
    }
    func add() {
        var l = rules
        SmartRule.settle(&l)
        guard let c = SmartRule.freeColor(l, from: set.t.hlSwatches(l)) else { return }
        l.append(SmartRule(color: c, label: "", id: UID.make()))
        rules = l
    }
}

/// Settings: a native iPad settings sheet — section sidebar, grouped forms, standard controls.
extension SettingsDialog {
    func dots(_ k: String) -> Binding<Bool> { Binding(get: { set.t.dotsOn(k) }, set: { set.t.dots[k] = $0 }) }
    /// A graph default (nil means `def`).
    func gp(_ k: WritableKeyPath<GraphPrefs, Bool?>, _ def: Bool) -> Binding<Bool> { Binding(get: { set.t.graph[keyPath: k] ?? def }, set: { set.t.graph[keyPath: k] = $0 }) }
    /// Open notebooks lay their pages out again (page spacing or shadow changed), staying on the same page.
    static func relayout() {
        for e in UIState.shared.editors.allObjects where !e.gone {
            let keep = e.curPage
            e.canvas?.rebuild()
            DispatchQueue.main.async { e.canvas?.jump(page: keep, y: nil, animated: false) }
        }
    }
}

struct SettingsDialog: View {
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var key = ""
    static var first = "look"                // the section it opens on
    @State private var sec: String? = Self.first
    @State private var query = ""
    @State private var ntPick = false
    @State private var folderPick = false
    @State private var restorePick = false
    @State private var autoName = AutoExport.name
    @ObservedObject private var importing = ImportProgress.shared
    /// What a finger gesture can do.
    static func gact(ai: Bool) -> [(String, String)] {
        var l: [(String, String)] = [("none", "Nothing"), ("undo", "Undo"), ("redo", "Redo"), ("last", "Switch to the last tool"),
                                     ("pen", "Pen"), ("hl", "Highlighter"), ("eraser", "Eraser"), ("lasso", "Select"), ("text", "Text"),
                                     ("selall", "Select everything on the page"), ("next", "Next page"), ("prev", "Previous page"), ("firstpage", "First page"), ("lastpage", "Last page"), ("addpage", "Add a page after this one"),
                                     ("zoomio", "Zoom in / zoom back out"), ("zoom", "Reset zoom"), ("two", "One or two pages side by side"),
                                     ("index", "Pages & index"), ("clip", "Clipboard"), ("peek", "Side window"),
                                     ("finger", "Switch finger: draw / scroll"), ("read", "Reading only on / off"), ("lite", "Lighter mode on / off"),
                                     ("marker", "Marker"), ("tape", "Tape"), ("laser", "Laser pointer"), ("mag", "Magnifier on / off"), ("ruler", "Ruler on / off"), ("record", "Record sound"), ("units", "Units calculator"),
                                     ("bookmark", "Bookmark this page"), ("fullscreen", "Full screen on / off"), ("dark", "Dark / light"),
                                     ("paste", "Paste"), ("dup", "Duplicate the selection"), ("copy", "Copy the selection"), ("cut", "Cut the selection"),
                                     ("delsel", "Delete the selection"), ("deselect", "Deselect")]
        if ai { l.insert(("claude", "AI panel"), at: l.firstIndex { $0.0 == "clip" } ?? l.count) }
        return l
    }
    static let pact: [(String, String)] = [
        ("system", "Same as the iPad setting"), ("quick", "Quick menu at the Pencil"), ("eraser", "Eraser"), ("last", "Switch to the last tool"),
         ("pen", "Pen"), ("hl", "Highlighter"), ("lasso", "Select"), ("opts", "Tool options"), ("undo", "Undo"), ("redo", "Redo"),
         ("zoomio", "Zoom in / zoom back out"), ("none", "Nothing")]
    static let secs: [(String, String, String)] = [("look", "Look", "paintbrush"), ("bars", "Toolbars & Corner", "rectangle.3.group"), ("pages", "Pages & Zoom", "doc.on.doc"), ("writing", "Pencil & Writing", "pencil.tip"),
                                                    ("select", "Select & Snap", "lasso"), ("shapes", "Shapes & Graphs", "triangle"),
                                                    ("hl", "Highlighter", "highlighter"), ("gestures", "Gestures", "hand.tap"), ("rec", "Recordings", "waveform"), ("files", "Library, Saving & Files", "folder"), ("storage", "Storage", "internaldrive"),
                                                    ("perf", "Performance & Battery", "gauge.with.dots.needle.33percent"),
                                                    ("ai", "AI & Handwriting", "sparkle"), ("stats", "Stats", "chart.bar.xaxis")]

    var body: some View {
        NavigationSplitView {
            List(selection: $sec) {
                if query.trimmingCharacters(in: .whitespaces).isEmpty {
                    ForEach(Self.secs, id: \.0) { k, l, ic in Label(l, systemImage: ic).tag(k) }
                    Section {
                        Toggle(isOn: $set.t.advanced) {
                            VStack(alignment: .leading, spacing: 2) { Text("Show every option"); Text("Fine-tuning for zoom, saving and speed").font(.caption).foregroundStyle(.secondary) }
                        }
                    }
                } else {
                    // search: every setting whose name or description matches, with where it is
                    let hits = SettingsIndex.search(query)
                    if hits.isEmpty { Text("No settings match").foregroundStyle(.secondary) }
                    ForEach(hits.indices, id: \.self) { n in
                        let h = hits[n]
                        Button { sec = h.sec; query = "" } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(h.title).foregroundStyle(Color.primary)
                                Text((Self.secs.first { $0.0 == h.sec }?.1 ?? "") + (h.sub.isEmpty ? "" : " · " + h.sub)).font(.caption).foregroundStyle(.secondary).lineLimit(2)
                            }
                        }
                    }
                }
            }
            .searchable(text: $query, placement: .sidebar, prompt: "Search settings")
            .navigationTitle("Settings")
        } detail: {
            Form { section }
                .formStyle(.grouped)
                .onChange(of: set.t.pageGap) { _, _ in Self.relayout() }
                .onChange(of: set.t.pageShadow) { _, _ in Self.relayout() }
                .navigationTitle(Self.secs.first { $0.0 == sec }?.1 ?? "")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { set.apiKey = key; set.saveNow(); ui.modal = nil } } }
        }
        .onAppear { key = set.apiKey }
        // two importers on one view fight: the Notability one lives on the section's own button below
    }

    @ViewBuilder var section: some View {
        switch sec ?? "look" {
        case "look":
            Section {
                Pk("Appearance", "Dark or light screens and panels", $set.t.theme) { Text("Dark").tag("dark"); Text("Light").tag("light") }
                Pk("Screen turns", "Whether the app follows the iPad into portrait and landscape", $set.t.turn) { Text("Both ways").tag("all"); Text("Landscape only").tag("landscape"); Text("Portrait only").tag("portrait") }
                Pk("Notebook tabs", "Where your open notebooks sit", $set.t.tabsPos) { Text("Along the top").tag("top"); Text("Along the bottom").tag("bottom") }
                Pk("Tab names", "How much of a notebook's name its tab shows", $set.t.tabName) { Text("Short").tag("short"); Text("Normal").tag("normal"); Text("Long").tag("long") }
                Pk("Library covers", "How big notebooks are in the library", $set.t.libSize) { Text("Small").tag("small"); Text("Normal").tag("normal"); Text("Large").tag("large") }
                Sw("Page shadow", "A soft shadow under each page", $set.t.pageShadow)
                Sw("Page numbers", "A small number under each page", $set.t.pageNums)
                Sw("Comment markers", "Show where comments are on the page", $set.t.showComments)
                Sw("Haptics", "Small taps you feel when a shape snaps or a gesture works", $set.t.haptics)
                Sw("Simple look", "Solid bars and panels instead of glass: less work for older iPads", $set.t.simpleUI)
            } header: { Text("Look") }
        case "bars":
            Section {
                Pk("Button size", "Smaller buttons leave more of the page free; larger ones are easier to hit", $set.t.barSize) { Text("Small").tag("small"); Text("Normal").tag("normal"); Text("Large").tag("large") }
                Pk("Room for presets", "How many places your presets take on a toolbar. It stays the same whichever pen you pick, so the buttons after them never move", $set.t.presetRoom) {
                    Text("As many as needed").tag(0); ForEach(Array(2...10), id: \.self) { Text("\($0)").tag($0) }
                }
                Sw("Different buttons in portrait", "Portrait gets its own toolbars; change them while holding the iPad that way", Binding(get: { set.t.tallBars != nil }, set: { set.t.tallBars = $0 ? set.t.barList : nil }))
                Pk("Hold to arrange", "How long to hold a toolbar before you can move it", $set.t.barHold) { Text("Short").tag(0.3); Text("Normal").tag(0.45); Text("Long").tag(0.8) }
                Sw("Zoom beside the page number", "Shows how far you're zoomed in, like 3 / 12 · 150%", $set.t.pillZoom)
            } header: { Text("Toolbars") } footer: { Text("Hold any toolbar in a notebook to move it, resize it or change its buttons.") }
            Section {
                Sw("Full screen", "Hide the status bar; the time and battery move to the corner", $set.t.fullScreen)
                if set.t.fullScreen {
                    Sw("Time", "The clock in the corner", $set.t.hud.time)
                    if set.t.hud.time { Sw("24-hour clock", "14:30 instead of 2:30", $set.t.hud.h24); Sw("Date", "The day beside the time", $set.t.hud.date) }
                }
                Sw("Battery symbol", "The battery's picture", $set.t.hud.icon)
                Sw("Battery percent", "How full the battery is", $set.t.hud.percent)
                Sw("Battery time left", "About how long it lasts at the rate you're using it", $set.t.hud.left)
            } header: { Text("Corner") } footer: { Text("Hold the corner for brightness and battery controls.") }
        case "rec":
            Section {
                Pk("Sound quality", "Smaller files, or clearer sound in a big room", $set.t.recRate) { Text("Small (14 MB an hour)").tag(32); Text("Normal (29 MB an hour)").tag(64); Text("High (58 MB an hour)").tag(128) }
            } header: { Text("Recording") }
            Section {
                Pk("Write down what's said", "Done on this iPad and kept as text, so it takes almost no space", $set.t.recWords) { Text("When I ask").tag("ask"); Text("While charging").tag("charging"); Text("When I stop recording").tag("stop") }
            } header: { Text("Words") } footer: { Text("Ask for the words of one recording first: the iPad gets its speech model then and asks for permission. While charging costs no battery.") }
            Section {
                Sw("Page follows along", "While it plays, the page moves to what you were writing", $set.t.recFollow)
                Pk("Skip buttons", "How far back and forward they jump", $set.t.recSkip) { Text("5 seconds").tag(5); Text("10 seconds").tag(10); Text("15 seconds").tag(15); Text("30 seconds").tag(30) }
                Pk("Tapping writing plays from", "A little before you wrote it, so you hear what led to it", $set.t.recLead) { Text("Right then").tag(0.0); Text("2 seconds before").tag(2.0); Text("4 seconds before").tag(4.0); Text("8 seconds before").tag(8.0) }
            } header: { Text("Playing") }
        case "pages":
            Section {
                Pk("Pages on screen", "One page at a time, or two side by side in landscape", Binding(get: { set.t.cols }, set: { set.t.cols = $0 })) { Text("One at a time").tag(1); Text("Two side by side").tag(2) }
                Pk("Space between pages", "How far apart pages sit as you scroll", $set.t.pageGap) { Text("Tight").tag("tight"); Text("Normal").tag("normal"); Text("Roomy").tag("roomy") }
                Sw("Move pages freely", "Drag a page past its edges at any zoom, to write near an edge in the middle of the screen", $set.t.freePan)
                Pk("Keep the screen on", "Stops the iPad dimming while you work", $set.t.awakeMode) { Text("While I'm using the Pencil").tag("pencil"); Text("Whenever a notebook is open").tag("always"); Text("No, use the iPad setting").tag("off") }
            } header: { Text("Pages") }
            Section {
                Pk("Zoom gesture goes to", "How far the zoom-in gesture zooms", $set.t.zoomTo) { Text("1.5×").tag(1.5); Text("2×").tag(2.0); Text("3×").tag(3.0) }
                Pk("Zoom in up to", "The most pages can zoom; applies to notebooks you open next", $set.t.maxZoom) { Text("3×").tag(3.0); Text("4×").tag(4.0); Text("6×").tag(6.0); Text("8×").tag(8.0) }
                if set.t.advanced {
                    Pk("Zoom out down to", "The furthest pages zoom out", $set.t.minZoom) { Text("20%").tag(0.2); Text("30%").tag(0.3); Text("50%").tag(0.5); Text("75%").tag(0.75) }
                    Pk("Scrolling glide", "How long a flick keeps going", $set.t.decel) { Text("Long").tag("normal"); Text("Short").tag("fast") }
                }
            } header: { Text("Zoom") }
            Section {
                Sw("Transcribe videos without captions", "Makes a transcript on this iPad for side-window videos that have none. Downloads the video once; long ones take a while", $set.t.videoTranscribe)
            } header: { Text("Side window") }
        case "writing":
            Section {
                Sw("Pressure", "Press harder for a thicker line", $set.t.pressure)
                Sw("Hover preview", "A dot shows where the Pencil will land before it touches", $set.t.hoverPreview)
                Sw("Circle to select", "Draw a loop around writing and hold to select it", $set.t.loopSel)
                Sw("Scribble to erase", "Scribble over writing to rub it out", $set.t.scribble)
                Sw("Double-tap for one stroke", "Double-tap a tool to use it once, then go back", $set.t.tapTwice)
                Pk("Tapping the eraser again", "Shows its size and mode, or goes back to the last pen", $set.t.eraserAgain) { Text("Shows eraser size and mode").tag("options"); Text("Goes back to the last pen").tag("back") }
            } header: { Text("Apple Pencil") } footer: { Text("With \"Goes back to the last pen\", touch and hold the eraser for its size and mode.") }
            Section {
                Pk("Page size", "The size new notebooks start with", $set.t.lastSize) { ForEach(PaperSize.all) { Text($0.name).tag($0.id) } }
                Pk("Paper", "The paper new notebooks start with; any page can change later", $set.t.lastPaper) { ForEach(Ink.papers, id: \.0) { Text($0.1).tag($0.0) } }
            } header: { Text("New notebooks") }
        case "select":
            Section {
                Pk("Line width when resizing", "Stays the same, or grows and shrinks with what you resize", $set.t.wmode) { Text("Stays the same").tag("keep"); Text("Scales too").tag("scale") }
                Pk("Select picks up", "Whole strokes the loop touches, or only what's inside it", $set.t.sel) { Text("Whole strokes").tag("stroke"); Text("Cut at the loop").tag("precision") }
                Sw("Selection shortcuts", "On something selected: hold two fingers to duplicate it, three to copy it", Binding(get: { set.t.g.selShort != false }, set: { set.t.g.selShort = $0 }))
            } header: { Text("Selecting") }
            Section {
                Sw("Shapes", "Shapes and their handles line up with grid and dot paper", $set.t.gridsnap)
                if set.t.gridsnap {
                    Pk("Shape snap strength", "How close counts as on a line", $set.t.snapStrength) { Text("Gentle").tag(0.12); Text("Normal").tag(0.22); Text("Strong").tag(0.35) }
                }
                Sw("Selections", "Moved ink, pictures and text line their edges up with the grid", $set.t.selSnap)
                if set.t.selSnap {
                    Pk("Selection snap strength", "How close counts as on a line", $set.t.selSnapStrength) { Text("Gentle").tag(0.12); Text("Normal").tag(0.22); Text("Strong").tag(0.35) }
                }
                if set.t.gridsnap || set.t.selSnap {
                    Sw("Pull away to place freely", "Drag off a line and it stops snapping", $set.t.snapRelease)
                    if set.t.snapRelease {
                        Pk("Snaps again after", "Resting near a line (shapes)", $set.t.snapRest) { Text("A moment").tag(0.2); Text("Half a second").tag(0.35); Text("A second").tag(0.7) }
                    }
                }
            } header: { Text("Snap to the grid") } footer: { Text("Works on grid and dot paper.") }
            Section {
                Sw("Shapes", "Dots to resize lines, boxes and circles", dots("shape"))
                Sw("Graphs and curves", "Dots on graph corners and curve ends", dots("graph"))
                Sw("Selections and pictures", "Dots around what you select", dots("select"))
            } header: { Text("Resize dots") } footer: { Text("With dots off, drag inside an item to move it.") }
        case "shapes":
            Section {
                Sw("Hold to snap", "Hold the Pencil still at the end of a line to turn it into a clean shape", $set.t.holdShape)
                Pk("How long to hold", "Before a line snaps to a shape", $set.t.holdTime) { Text("Short").tag("fast"); Text("Normal").tag("normal"); Text("Long").tag("slow") }
                Sw("More shapes", "Also recognise stars, arrows, hexagons and more", $set.t.xshapes)
            } header: { Text("Shapes") }
            Section {
                Sw("Graphs from an L", "An L drawn and held becomes a graph you can plot on", $set.t.graphs)
                Sw("Drawn curves become equations", "A curve drawn in a graph turns into y = …", gp(\.fit, true))
                Sw("Scribble to shade", "Scribble inside a graph to shade the area it's in", gp(\.scribbleFill, true))
                Sw("Update while typing", "Curves change as you type an equation", gp(\.live, true))
                Sw("Trig in degrees", "sin, cos and tan take degrees in new typed equations", gp(\.deg, false))
            } header: { Text("Graphs") }
            Section {
                Sw("Numbers", "Values along the axes", gp(\.labels, true))
                Sw("Arrows", "Arrowheads at the ends of the axes", gp(\.arrows, true))
                Sw("Ticks", "Small marks at each step", gp(\.ticks, true))
                Sw("Grid lines", "Faint lines across the graph at each step", gp(\.grid, false))
                Sw("x in π", "Steps along x go in multiples of π", gp(\.pix, false))
                Sw("Angles on polar graphs", "Degrees or radians written around the circle", gp(\.angles, true))
                Sw("Polar angles in π", "π/2 instead of 90°", gp(\.pia, false))
                Sw("Axis names", "x and y at the ends of the axes", gp(\.names, false))
                Pk("Number size", "How big the values along the axes are", Binding(get: { set.t.graph.fs ?? 11 }, set: { set.t.graph.fs = $0 })) { Text("Small").tag(9.0); Text("Medium").tag(11.0); Text("Large").tag(14.0) }
            } header: { Text("New graphs") } footer: { Text("Changing a graph also changes how the next one starts.") }
            Section {
                Sw("Show the equation", "y = … written beside new curves", gp(\.eqLabel, false))
                Sw("Mark points", "Intercepts, highs and lows marked with their values", gp(\.keyPts, false))
            } header: { Text("New curves") }
        case "hl":
            Section { Sw("Snap to PDF text", "Highlights on a PDF follow its lines of text", Binding(get: { set.t.hlText != false }, set: { set.t.hlText = $0 })) } header: { Text("Highlighter") }
            Section { RulesEditor(rules: $set.t.smart, on: $set.t.smartOn) } header: { Text("Categories") } footer: { Text("Highlight with one of these colours and the writing under it goes into the notebook's index under that name.") }
        case "gestures":
            let acts = Self.gact(ai: !set.t.aiOff)
            Section {
                PickRow(label: "One finger on the page", options: [("scroll", "Scrolls"), ("draw", "Draws (two fingers scroll)")], value: $set.t.g.finger)
                PickRow(label: "Tap", options: [("edit", "Edits text you tap"), ("none", "Nothing")], value: $set.t.g.tap)
                PickRow(label: "Double tap", options: acts, value: $set.t.g.dtap)
                PickRow(label: "Touch and hold", options: [("lasso", "Selects shapes"), ("all", "Selects anything"), ("none", "Nothing")], value: $set.t.g.hold)
            } header: { Text("One finger") }
            Section {
                PickRow(label: "Tap", options: acts, value: $set.t.g.tap2)
                PickRow(label: "Double tap", options: acts, value: opt(\.dtap2))
                PickRow(label: "Touch and hold", options: acts, value: opt(\.hold2))
            } header: { Text("Two fingers") } footer: { Text("Pinching and dragging with two fingers always zooms and scrolls.") }
            Section {
                PickRow(label: "Tap", options: acts, value: $set.t.g.tap3)
                PickRow(label: "Double tap", options: acts, value: opt(\.dtap3))
                PickRow(label: "Touch and hold", options: acts, value: opt(\.hold3))
            } header: { Text("Three fingers") } footer: { Text("The iPad also uses three-finger swipes for its own undo and redo. Taps and holds here work alongside them.") }
            Section {
                PickRow(label: "Double tap", options: Self.pact, value: Binding(get: { set.t.g.ptap ?? "system" }, set: { set.t.g.ptap = $0 }))
                PickRow(label: "Squeeze", options: Self.pact, value: Binding(get: { set.t.g.psq ?? "quick" }, set: { set.t.g.psq = $0 }))
            } header: { Text("Apple Pencil") } footer: { Text("Squeeze needs Apple Pencil Pro.") }
        case "files":
            Section {
                Pk("Sort", "How the library is ordered", $set.t.sort) { Text("Most recent first").tag("recent"); Text("By name").tag("name") }
                Sw("Open where you left off", "Start in the notebook you had open instead of the library", $set.t.resume)
                Sw("Keep a PDF copy in Files", "Each notebook also saves as a PDF you can open from the Files app", $set.t.keepPDF)
                Button { folderPick = true } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack { Label("Copy PDFs to a folder", systemImage: "folder.badge.gearshape"); Spacer(); Text(autoName ?? "Off").foregroundStyle(.secondary) }
                        Text("Every notebook kept as a PDF in a folder you pick (iCloud Drive, Google Drive…), in the same folders. Locked notebooks are left out")
                            .font(.caption).foregroundStyle(.secondary)
                    }
                }
                .fileImporter(isPresented: $folderPick, allowedContentTypes: [.folder]) { r in
                    if case .success(let u) = r { AutoExport.set(u); autoName = AutoExport.name; AutoExport.all() }
                }
                if autoName != nil { Button("Stop copying PDFs", role: .destructive) { AutoExport.set(nil); autoName = nil } }
                AutoBackupRow()
                Button { Backup.make() } label: {
                    VStack(alignment: .leading, spacing: 2) {
                        Label("Back up everything", systemImage: "externaldrive.badge.timemachine")
                        Text("One file with every notebook, its versions, pictures and folders. Open it on any iPad to restore").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Button { restorePick = true } label: { Label("Restore from a backup…", systemImage: "arrow.counterclockwise") }
                    .fileImporter(isPresented: $restorePick, allowedContentTypes: Convert.backupTypes) { r in
                        if case .success(let u) = r { ui.modal = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.5) { ui.restoreAsk = u } }
                    }
                Button { ui.modal = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { ui.modal = .trash } } label: {
                    HStack { Label("Recently Deleted", systemImage: "trash"); Spacer(); Text("\(Library.shared.trashed().count)").foregroundStyle(.secondary) }
                }
            } header: { Text("Library") }
            Section {
                Button { ntPick = true } label: { Label("Import from another app…", systemImage: "square.and.arrow.down.on.square") }
                    .fileImporter(isPresented: $ntPick, allowedContentTypes: Convert.types + [.data, .folder], allowsMultipleSelection: true) { r in
                        if case .success(let urls) = r, !urls.isEmpty { ImportAny.run(urls, into: nil, open: false) }
                    }
                    .disabled(importing.active)
                Button { ui.modal = .habits(scan: true) } label: { Label("Presets from my notes…", systemImage: "wand.and.stars") }
                ImportBar()
            } header: { Text("Import") } footer: {
                Text("GoodNotes, Notability, OneNote, Noteful, Samsung Notes, CollaNote, Flexcil, Nebo, reMarkable, Xournal++, Excalidraw, tldraw, Rnote and Saber. Pick notes, a backup .zip or a whole folder, or share a note here from its app. Handwriting stays editable ink, with its pages, PDFs and pictures.")
            }
            Section("Export") { Button("Export everything") { ui.modal = nil; ZipExport.share(root: nil) } }
            Section {
                Pk("Keep earlier versions for", "From a notebook's menu → Versions", $set.t.keepDays) { Text("A week").tag(7); Text("A month").tag(30); Text("Three months").tag(90) }
                if set.t.advanced {
                    Pk("Keep a copy every", "While a notebook changes", $set.t.versionMins) { Text("5 minutes").tag(5); Text("15 minutes").tag(15); Text("30 minutes").tag(30); Text("Hour").tag(60) }
                }
            } header: { Text("Saving") } footer: { Text("Every change saves on its own within seconds, and a crash costs at most a few seconds of writing. A copy of each notebook is also kept every 15 minutes while it changes, then one an hour for two days, then one a day.") }
        case "storage": StorageView()
        case "perf":
            Section {
                Pk("Lighter mode", "Easier on older iPads and the battery", $set.t.lite) { Text("Off").tag("off"); Text("Automatic").tag("auto"); Text("On").tag("on") }
                Pk("Turns on at low battery", "With Automatic, also under this much battery", $set.t.liteBelow) { Text("Never").tag(0); Text("10%").tag(10); Text("20%").tag(20); Text("30%").tag(30); Text("50%").tag(50) }
                HStack { Text("Right now"); Spacer(); Text(liteNow).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
            } header: { Text("Lighter mode") } footer: {
                Text("Ink stays full sharpness. Saves memory and background work. Automatic: in Low Power Mode or when the iPad is hot.")
            }
            Section {
                Sw("Diagnostics", "Timing numbers in problem reports and usage counts", $set.t.diagnostics)
            } header: { Text("Logging") } footer: {
                Text("Off: nothing is timed or counted in the background.")
            }
            Section {
                Pk("Undo remembers", "Fewer steps use less memory on big notebooks", $set.t.undoSteps) { Text("40 steps").tag(40); Text("80 steps").tag(80); Text("150 steps").tag(150); Text("300 steps").tag(300) }
                Button("Free up memory now", systemImage: "memorychip") {
                    NotificationCenter.default.post(name: UIApplication.didReceiveMemoryWarningNotification, object: nil)
                    ui.say("Memory freed")
                }
            } header: { Text("Memory") } footer: { Text("Writing takes almost none. Erasing and moving things keep a copy of the page they changed.") }
            Section {
                Sw("Battery monitor", "Battery drain in the corner of notebooks; tap it for details", $set.t.energy)
            } header: { Text("Battery") }
            if set.t.advanced {
                Section {
                    Sw("Draw ahead of the Pencil", "Ink reaches where the Pencil is going", $set.t.predictInk)
                    Sw("120 Hz while writing", "Smoothest ink on ProMotion iPads", $set.t.hz120)
                    Sw("Sharpen while pinching", "Redraws when your fingers slow down", $set.t.pinchSharpen)
                    Pk("Draw pages ahead", "Above and below the screen", $set.t.preload) { Text("A little").tag("small"); Text("Normal").tag("normal"); Text("A lot").tag("large") }
                    Pk("Drawing threads", "More is faster, uses more battery", $set.t.tileWorkers) { Text("Automatic").tag(0); Text("2").tag(2); Text("3").tag(3); Text("4").tag(4) }
                } header: { Text("Speed") }
            }
            BenchmarkSettings()
        case "stats":
            StatsView()
        default:
            Section {
                Toggle(isOn: Binding(get: { !set.t.aiOff }, set: { set.t.aiOff = !$0 })) {
                    VStack(alignment: .leading, spacing: 2) { Text("Use AI"); Text("The AI panel, smart names and summaries, the AI service and the AI connector").font(.caption).foregroundStyle(.secondary) }
                }
            } footer: { Text(set.t.aiOff ? "All AI is off: nothing is sent to an AI service, nothing runs Apple Intelligence, and the AI buttons are hidden. Handwriting reading for search is separate and stays on this iPad." : "Turn this off to switch every AI feature off at once.") }
            .onChange(of: set.t.aiOff) { _, _ in Remote.shared.restart() }
            HandwritingSettings()
            if !set.t.aiOff {
                CloudSettings()
                Section {
                    Sw("Float until I keep it", "AI writing hovers above the page with Keep and ✕", $set.t.aiFloat)
                    Sw("Natural handwriting", "Uneven letters and hand-drawn shapes instead of a font and a ruler", $set.t.aiNatural)
                } header: { Text("When AI writes on your pages") }
                ConnectorSettings()
            }
        }
    }

    var liteNow: String {
        if !Power.lite { return "Off" }
        if set.t.lite == "on" { return "On" }
        return Power.low ? "On (Low Power Mode)" : Power.hot ? "On (iPad is hot)" : "On (low battery)"
    }
    /// A gesture added later (stored as optional): nil reads as Nothing.
    func opt(_ k: WritableKeyPath<Gestures, String?>) -> Binding<String> {
        Binding(get: { set.t.g[keyPath: k] ?? "none" }, set: { set.t.g[keyPath: k] = $0 == "none" ? nil : $0 })
    }
}

/// A choice with a short gray line under its name saying what it's for.
struct Pk<V: Hashable, C: View>: View {
    let title: String, sub: String
    @Binding var value: V
    let options: C
    init(_ title: String, _ sub: String, _ value: Binding<V>, @ViewBuilder _ options: () -> C) {
        self.title = title; self.sub = sub; self._value = value; self.options = options()
    }
    var body: some View {
        Picker(selection: $value) { options } label: {
            VStack(alignment: .leading, spacing: 2) { Text(title); Text(sub).font(.caption).foregroundStyle(.secondary) }
        }
        .pickerStyle(.menu)
    }
}

/// A switch with a short line under it saying what it does.
struct Sw: View {
    let title: String, sub: String
    @Binding var on: Bool
    init(_ title: String, _ sub: String, _ on: Binding<Bool>) { self.title = title; self.sub = sub; self._on = on }
    var body: some View {
        Toggle(isOn: $on) {
            VStack(alignment: .leading, spacing: 2) { Text(title); Text(sub).font(.caption).foregroundStyle(.secondary) }
        }
    }
}

struct NotebookSettingsDialog: View {
    let id: String
    @EnvironmentObject var lib: Library
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @State private var name = ""
    @State private var paper = "eng"
    @State private var was = "eng"            // the paper it had when this opened
    @State private var only = false
    @State private var ov = false
    @State private var rules: [SmartRule] = []

    var body: some View {
        let ed = ui.editor
        let i = ed?.curPage ?? 0
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DialogTitle(s: "Notebook settings")
                Field(label: "Name") { TextBox(text: $name) }
                Field(label: "Paper") { PaperPicker(paper: $paper) }
                Check(label: "Only change page \(i + 1)", on: $only)
                HStack(spacing: 10) {
                    Button { ed?.addPage(after: i); ui.modal = nil } label: { Label("Add page after \(i + 1)", systemImage: Icon.sf("paper")) }.appButton().controlSize(.small)
                    Button { ed?.deletePage(i); ui.modal = nil } label: { Label("Delete page \(i + 1)", systemImage: "trash").foregroundStyle(Color(hex: "#ff453a")) }.appButton().controlSize(.small)
                }
                .padding(.top, 14)
                H3(s: "Highlighter categories")
                Check(label: "Only for this notebook", on: $ov)
                if ov { RulesEditor(rules: $rules).padding(.top, 10) }
                HStack(spacing: 10) {
                    Button { ui.modal = .settings } label: { Label("App settings", systemImage: "gearshape") }.appButton().controlSize(.small)
                    Spacer()
                    Button("Cancel") { ui.modal = nil }.appButton()
                    Button("Done") { save(ed, i) }.appButton(prominent: true)
                }
                .padding(.top, 20)
            }
        }
        .modifier(DialogScroll())
        .onAppear {
            name = lib.items[id]?.name ?? ""
            if let ed {
                // on the cover, the notebook's paper (not the cover's: that would go on every page)
                let own = ed.nb.pages[safe: i]?.paper
                paper = own?.hasPrefix("cover:") == true ? ed.nb.paper : own ?? ed.nb.paper; was = paper
                ov = ed.nb.smart != nil; rules = ed.nb.smart ?? set.t.smart
            }
        }
    }

    func save(_ ed: EditorController?, _ i: Int) {
        guard let ed else { ui.modal = nil; return }
        // only when it was changed: saving a new name put this page's paper on every page
        if paper != was { ed.setPaper(paper, page: only ? i : nil) }
        ed.nb.smart = ov ? rules : nil
        ed.categoriesChanged()
        ed.changed()
        ed.objectWillChange.send()
        if let it = lib.items[id], name != it.name { ed.flush(); _ = lib.rename(id, to: name) }
        ui.modal = nil
    }
}

struct ExportDialog: View {
    let id: String
    let page: Int?
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var name = ""
    @State private var pg = "all"
    @State private var picked: Set<Int> = []
    @State private var range = ""
    @State private var password = ""
    @State private var o = ExportOptions.load()
    @State private var nb: Notebook?
    @State private var thumbs: [Int: UIImage] = [:]

    static let formats: [(String, String, String)] = [("pdf", "PDF", "doc.richtext"), ("images", "Pictures", "photo.on.rectangle"), ("text", "Text", "text.alignleft"),
                                                      ("docx", "Word", "doc.text"), ("pptx", "PowerPoint", "rectangle.on.rectangle"), ("cards", "Flashcards", "rectangle.stack")]
    var body: some View {
        let it = lib.items[id]
        let n = nb?.pages.count ?? it?.pages ?? 1
        NavigationStack {
            Form {
                Section("Name") { TextField("Name", text: $name) }
                Section {
                    Picker("Format", selection: $o.fmt) { ForEach(Self.formats, id: \.0) { f in Label(f.1, systemImage: f.2).tag(f.0) } }
                        .pickerStyle(.menu)
                } footer: { Text(formatNote) }
                Section("Pages") {
                    Picker("Pages", selection: $pg) {
                        Text("All \(n)").tag("all")
                        if page != nil { Text("Page \((page ?? 0) + 1)").tag("cur") }
                        Text("Range").tag("range")
                        if !(nb?.index.isEmpty ?? true) { Text("Bookmarked").tag("marked") }
                        Text("Choose").tag("sel")
                    }
                    .pickerStyle(.segmented)
                    if pg == "range" {
                        TextField("e.g. 3-7, 10, 12-", text: $range).keyboardType(.numbersAndPunctuation)
                    }
                    if pg == "sel" {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 90), spacing: 10)], spacing: 10) {
                            ForEach(0..<n, id: \.self) { j in
                                Button { if picked.contains(j) { picked.remove(j) } else { picked.insert(j) } } label: {
                                    VStack(spacing: 4) {
                                        Group { if let t = thumbs[j] { Image(uiImage: t).resizable().scaledToFit() } else { Color.white.aspectRatio(800.0 / 1035, contentMode: .fit) } }
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(picked.contains(j) ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: picked.contains(j) ? 3 : 1))
                                        Text("\(j + 1)").font(.caption.weight(.semibold)).foregroundStyle(picked.contains(j) ? Color.accentColor : .secondary)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.vertical, 6)
                    }
                }
                if ["pdf", "images", "pptx", "docx"].contains(o.fmt) {
                    Section("Include") {
                        if nb?.pages.contains(where: { $0.pdf != nil }) == true { Toggle("Original PDF", isOn: $o.orig) }
                        if nb?.pages.contains(where: { $0.pdf == nil }) ?? true { Toggle("Paper background", isOn: $o.paper) }
                        Toggle("Pen and shapes", isOn: $o.ink)
                        Toggle("Highlighter", isOn: $o.hl)
                        Toggle("Pictures and text", isOn: $o.media)
                        if o.fmt == "pdf" { Toggle("Bookmarks", isOn: $o.marks) }
                    }
                }
                switch o.fmt {
                case "pdf":
                    Section {
                        Sw("Ink other apps can edit", "Your writing goes in as PDF ink, so other PDF apps can move, recolour or erase it", $o.annot)
                        Sw("List comments and bookmarks", "Adds pages at the end with each one and its page", $o.list)
                        if nb?.pages.contains(where: { $0.booklet }) == true {
                            Sw("Split booklet pages", "Each booklet page as two normal pages", Binding(get: { o.splitBk == true }, set: { o.splitBk = $0 }))
                        }
                        SecureField(Locks.isLocked(id) ? "Password (this notebook is locked)" : "Password (optional)", text: $password)
                        Picker("Quality", selection: $o.q) { Text("Standard").tag("std"); Text("High").tag("hi") }
                    }
                case "images":
                    Section {
                        Picker("Type", selection: $o.jpeg) { Text("PNG").tag(false); Text("JPEG (smaller)").tag(true) }.pickerStyle(.segmented)
                        Sw("One long picture", "All the pages one under another", $o.long)
                        if page != nil { Button("Copy this page", systemImage: "doc.on.doc") { copyPage() } }
                    }
                case "text":
                    Section {
                        Picker("Type", selection: $o.md) { Text("Markdown").tag(true); Text("Plain text").tag(false) }.pickerStyle(.segmented)
                        Button("Copy text", systemImage: "doc.on.doc") { copyText() }
                    }
                case "docx":
                    Section { Sw("Pictures of the pages", "Each page as it looks, under its words (handwriting reading isn't perfect)", $o.docPics) }
                default: EmptyView()
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Print or Export").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { ui.modal = nil } }
                ToolbarItemGroup(placement: .confirmationAction) {
                    if o.fmt == "pdf" { Button { run(print: true) } label: { Image(systemName: "printer") }.accessibilityLabel("Print") }
                    Button("Export") { run(print: false) }.appButton(prominent: true).disabled(nb == nil)
                }
            }
        }
        .onAppear {
            guard let it else { return }
            name = Exporter.exportName(it, lib)
            picked = [page ?? 0]
            // as it is on screen, or read in the background (a long one froze the app here)
            if let e = Tools.editor(id) { e.flush(); nb = e.nb; return }
            let u = it.url
            Task { nb = await Task.detached(priority: .userInitiated) { NotebookFile.loadSettled(u) }.value }
        }
        .onChange(of: pg) {
            guard pg == "sel", thumbs.isEmpty, let nb, let it else { return }
            let u = it.url
            Task.detached {
                for (j, p) in nb.pages.enumerated() { let im = PageRenderer.image(page: p, nb: nb, pkg: u, width: 192); await MainActor.run { thumbs[j] = im } }
            }
        }
    }
    var formatNote: String {
        switch o.fmt {
        case "images": return "A picture of each page (or one long one), for messages and slides"
        case "text": return "Your handwriting as read, typed text, bookmarks as headings and comments, in reading order"
        case "docx": return "A Word document with your words, headings from bookmarks, and tables"
        case "pptx": return "One slide per page, to present anywhere"
        case "cards": return "Bookmarks and highlights with the writing under them, for Anki or Quizlet (tab-separated)"
        default: return "Opens anywhere; your writing stays searchable"
        }
    }
    /// The pages chosen, in order. "3-7, 10, 12-" style ranges are 1-based and forgiving.
    static func parse(_ s: String, count n: Int) -> [Int] {
        var out: [Int] = []
        for part in s.replacingOccurrences(of: "–", with: "-").replacingOccurrences(of: "—", with: "-").split(whereSeparator: { $0 == "," || $0 == ";" || $0 == " " }) {
            let bits = part.split(separator: "-", omittingEmptySubsequences: false).map { $0.trimmingCharacters(in: .whitespaces) }
            if bits.count == 1, let a = Int(bits[0]) { out.append(a - 1) }
            else if bits.count == 2 {
                // (kept near the notebook's size: "1-9999999999" ran the app out of memory)
                let a = min(n + 1, max(0, Int(bits[0]) ?? 1)), b = min(n + 1, max(0, Int(bits[1]) ?? n))
                if bits[1].isEmpty, a > n { continue }
                if a <= b { out += Array((a - 1)...(b - 1)) } else { out += Array((b - 1)...(a - 1)).reversed() }
            }
        }
        var seen = Set<Int>()
        return out.filter { $0 >= 0 && $0 < n && seen.insert($0).inserted }
    }
    func chosen(_ nb: Notebook) -> [Int] {
        switch pg {
        case "cur": return [page ?? 0]
        case "sel": return picked.sorted()
        case "range": return Self.parse(range, count: nb.pages.count)
        case "marked": return Array(Set(nb.index.map(\.page))).filter { $0 < nb.pages.count }.sorted()
        default: return Array(nb.pages.indices)
        }
    }
    func copyPage() {
        guard let it = lib.items[id], let nb else { return }
        var whole = o; whole.splitBk = nil
        if let d = ExportKit.images(Exporter.pdf(nb, pkg: it.url, pages: [page ?? 0], o: whole), jpeg: false, long: false).first, let img = UIImage(data: d) {
            UIPasteboard.general.image = img; ui.say("Page copied")
        }
    }
    func copyText() {
        guard let it = lib.items[id], let nb else { return }
        UIPasteboard.general.string = ExportKit.text(nb, pkg: it.url, pages: chosen(nb), title: name, markdown: o.md)
        ui.say("Text copied")
    }

    func run(print: Bool) {
        guard let it = lib.items[id], let nb else { return }
        let pages = chosen(nb)
        guard !pages.isEmpty else { ui.say("Select at least one page"); return }
        o.save()
        ui.modal = nil
        var target = it
        if Exporter.unnamed(it.name), !Exporter.unnamed(name), name != it.name, let nid = lib.rename(id, to: name), let ni = lib.items[nid] { target = ni }
        let tmp = FileManager.default.temporaryDirectory.appendingPathComponent("export-\(UUID().uuidString)", isDirectory: true)
        try? FileManager.default.createDirectory(at: tmp, withIntermediateDirectories: true)
        let base = tmp.appendingPathComponent(Exporter.fsafe(name))
        // splitting booklet pages is only for PDFs (chosen there once, it also cut pictures and slides in half)
        var chosenOpts = o; if chosenOpts.fmt != "pdf" { chosenOpts.splitBk = nil }
        let opts = chosenOpts
        let pw = password, title = name, pkg = target.url
        if !print { ui.say("Exporting…") }
        Task.detached(priority: .userInitiated) {
            var files: [URL] = []
            switch opts.fmt {
            case "images":
                let data = ExportKit.images(Exporter.pdf(nb, pkg: pkg, pages: pages, o: opts), jpeg: opts.jpeg, long: opts.long)
                for (k, d) in data.enumerated() {
                    let u = data.count == 1 ? base.appendingPathExtension(opts.jpeg ? "jpg" : "png") : tmp.appendingPathComponent("\(Exporter.fsafe(title)) \(pages[safe: k].map { $0 + 1 } ?? k + 1).\(opts.jpeg ? "jpg" : "png")")
                    if (try? d.write(to: u)) != nil { files.append(u) }
                }
            case "text":
                let u = base.appendingPathExtension(opts.md ? "md" : "txt")
                if (try? ExportKit.text(nb, pkg: pkg, pages: pages, title: title, markdown: opts.md).write(to: u, atomically: true, encoding: .utf8)) != nil { files.append(u) }
            case "docx":
                let u = base.appendingPathExtension("docx")
                let pics = opts.docPics ? ExportKit.images(Exporter.pdf(nb, pkg: pkg, pages: pages, o: opts), jpeg: true, long: false, width: 1200) : nil
                if ExportKit.docx(nb, pkg: pkg, pages: pages, title: title, pictures: pics, to: u) { files.append(u) }
            case "pptx":
                let u = base.appendingPathExtension("pptx")
                let pics = ExportKit.images(Exporter.pdf(nb, pkg: pkg, pages: pages, o: opts), jpeg: true, long: false, width: 1600)
                let first = nb.pages[pages[0]]
                if ExportKit.pptx(pictures: pics, aspect: first.height / Double(Ink.PW), to: u) { files.append(u) }
            case "cards":
                let u = base.appendingPathExtension("txt")
                let t = ExportKit.flashcards(nb, pkg: pkg, pages: pages)
                if t.isEmpty { await MainActor.run { UIState.shared.say("No bookmarks or comment highlights with writing to make cards from") }; return }
                if (try? t.write(to: u, atomically: true, encoding: .utf8)) != nil { files.append(u) }
            default:
                var data = opts.annot ? ExportKit.editablePDF(nb, pkg: pkg, pages: pages, o: opts) : Exporter.pdf(nb, pkg: pkg, pages: pages, o: opts)
                if opts.list { data = ExportKit.appendList(data, nb: nb, pages: pages, o: opts) }
                if !pw.isEmpty { data = ExportKit.protect(data, password: pw) }
                if print { let d = data; await MainActor.run { Exporter.print(d, name: title) }; return }
                let u = base.appendingPathExtension("pdf")
                if (try? data.write(to: u, options: .atomic)) != nil { files.append(u) }
            }
            let out = files
            await MainActor.run {
                if out.isEmpty { UIState.shared.say("Couldn't export") }
                // after the dialog has closed, so the share sheet (Save to Files, AirDrop…) actually appears
                else { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { Share.present(out) } }
            }
        }
    }
}

/// Handwriting recognition and Apple Intelligence settings.
struct HandwritingSettings: View {
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @State private var google = HW.googleReady()
    @State private var tick = 0
    static let langs: [(String, String)] = [("en-US", "English (US)"), ("en-GB", "English (UK)"), ("es-ES", "Spanish"), ("fr-FR", "French"),
                                            ("de-DE", "German"), ("it-IT", "Italian"), ("pt-BR", "Portuguese"), ("zh-Hans", "Chinese"), ("ja-JP", "Japanese"), ("ko-KR", "Korean")]
    var body: some View {
        let ai = Brain.status
        Section {
            Sw("Read handwriting", "Makes your writing searchable; it never leaves this iPad unless you turn on the double-check", $set.t.localOcr)
            if set.t.localOcr {
                Pk("Recognition", "Two readers catch more words; one is smaller", $set.t.hwEngine) { Text("Google + Apple").tag("both"); Text("Apple only").tag("apple") }
                Pk("Read it", "When new writing is read for search", $set.t.hwWhen) { Text("After you write").tag("idle"); Text("When you close a notebook").tag("close"); Text("Only while charging").tag("charging") }
                Pk("Language", "The language you write in", $set.t.hwLang) { ForEach(Self.langs, id: \.0) { Text($0.1).tag($0.0) } }
                if !set.t.aiOff { Toggle(isOn: $set.t.cloudRead) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Double-check with the AI service")
                        Text(AI.ready ? "Best accuracy · a little cost per page" : "Set up the AI service below first").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!AI.ready && !set.t.cloudRead) }
            }
        } header: { Text("Handwriting") } footer: {
            Text(set.t.hwEngine == "both" ? "Google reads your strokes and Apple reads the page; every guess is kept so search finds your words even when one of them misreads. Everything stays on this iPad." : "Apple reads the page on this iPad. Smaller, a little less accurate.")
        }
        .onReceive(NotificationCenter.default.publisher(for: HW.modelDownloaded)) { _ in google = HW.googleReady() }
        .onChange(of: set.t.hwEngine) { _, _ in HW.prepare() }
        .onChange(of: set.t.hwLang) { _, _ in google = HW.googleReady(); HW.prepare() }
        .onChange(of: set.t.localOcr) { _, _ in HW.prepare() }
        if set.t.localOcr && set.t.hwEngine == "both" {
            Section {
                HStack {
                    Text("Google handwriting model")
                    Spacer()
                    Text(google ? "Downloaded" : "Not downloaded").foregroundStyle(.secondary)
                }
                if google { Button("Remove model", role: .destructive) { HW.removeModel(); DispatchQueue.main.asyncAfter(deadline: .now() + 1) { google = HW.googleReady() } } }
                else { Button("Download (about 20 MB)") { HW.prepare(); ui.say("Downloading the handwriting model") } }
            } footer: { Text("Until it’s downloaded, Apple reads your handwriting on its own.") }
        }
        if set.t.localOcr {
            Section { Button("Read all notebooks again") { OCR.rebuildAll(); ui.say("Reading your notebooks again") } }
        }
        if !set.t.aiOff {
        Section {
            Pk("Done by", "Where names, contents and summaries are made", $set.t.cloudNotes) { Text("This iPad").tag(false); Text("AI service").tag(true) }
            if !set.t.cloudNotes {
                HStack { Text("Apple Intelligence"); Spacer(); Text(ai.text).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
                if ai.ok { Sw("On", "Apple Intelligence makes the smart features below", $set.t.ai) }
            }
            if set.t.cloudNotes ? true : (ai.ok && set.t.ai) {
                Sw("Fix reading mistakes", "Corrects words the handwriting reader got wrong, using the sentence around them", $set.t.aiFix)
                Sw("Name untitled notebooks", "Gives untitled notebooks a name from what's in them", $set.t.aiTitles)
                Sw("Suggest better names", "Offers a new name when it's clearly better than the current one", $set.t.aiSuggest)
                Sw("Contents", "A table of contents with headings, kept up to date", $set.t.aiOutline)
                Sw("Show descriptions", "A one-line description under notebooks and pages", $set.t.aiDescribe)
                Sw("Page titles", "A short title for each page, shown in Pages & index", $set.t.aiPageTitles)
                Sw("Summaries", "A few sentences on what a notebook covers", $set.t.aiSummary)
                Sw("Topic tags", "Tags like \"thermo\" or \"lab\" for search", $set.t.aiTags)
                if Brain.canSee || set.t.cloudNotes { Sw("Describe drawings", "Diagrams and sketches become searchable too", $set.t.aiDrawings) }
            }
        } header: { Text("Smart features") } footer: {
            Text(set.t.cloudNotes ? "Titles, contents and summaries come from your AI service — works on any iPad, small cost per notebook." : "Runs on this iPad, offline, free. Uses what was read from your handwriting to title and summarize your notes.")
        }
        }
    }
}

/// Claude connector: Claude on your phone (or anywhere) can read and write your notebooks through a small cloud relay.
struct ConnectorSettings: View {
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @ObservedObject var remote = Remote.shared
    var body: some View {
        Section {
            Sw("Connect an AI app", "Lets Claude read and write your notebooks while the app is open", $set.t.remoteOn)
            TextField("Server (https://…workers.dev)", text: $set.t.remoteURL).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            HStack { Text("Status"); Spacer(); Text(remote.state).foregroundStyle(remote.state == "Connected" ? Color.green : .secondary) }
            if let c = remote.lastCall { HStack { Text("Last request"); Spacer(); Text(c).foregroundStyle(.secondary) } }
            if !remote.connectorURL.isEmpty {
                Button("Copy connector URL", systemImage: "doc.on.doc") { UIPasteboard.general.string = remote.connectorURL; ui.say("Copied — add it to your AI app as a custom connector") }
                Button("New secret key", systemImage: "key", role: .destructive) { set.t.remoteKey = ""; _ = remote.key; remote.restart(); ui.say("New key — update the connector in your AI app") }
            }
        } header: { Text("AI connector (MCP)") } footer: {
            Text("Lets any AI app that supports MCP connectors (Claude, ChatGPT, Cursor, …) read, search, organize and write on your notebooks with the same tools you use. Add a custom connector in that app and paste the URL. The app must be open on the iPad while the AI works. The URL contains a secret key; don't share it.")
        }
        .onChange(of: set.t.remoteOn) { _, _ in remote.restart() }
        .onChange(of: set.t.remoteURL) { _, _ in if set.t.remoteOn { remote.restart() } }
    }
}


/// Settings → AI service: one place for OpenRouter (or OpenAI, Gemini, Anthropic, Groq, …), the model, money left,
/// and what the app should use it for.
struct CloudSettings: View {
    @EnvironmentObject var set: Settings
    @State private var key = ""
    @State private var models: [AI.Model] = []
    @State private var q = ""
    @State private var loading = false
    @State private var bal: (left: Double, used: Double)?
    @State private var usage: AI.KeyUsage?
    @State private var picking = false
    @State private var ledger: [String: Ledger.Row] = [:]
    var body: some View {
        let p = AI.provider
        Section {
            Pk("Service", "Who runs the AI features that use a key", $set.t.cloudProvider) { ForEach(AI.providers) { Text($0.name).tag($0.id) } }
            if p.id == "custom" {
                TextField("Address, e.g. http://192.168.1.5:11434/v1", text: $set.t.cloudBase).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
            }
            SecureField(p.id == "custom" ? "Key (if it needs one)" : "\(p.name) key", text: $key).textInputAutocapitalization(.never).autocorrectionDisabled()
                .onChange(of: key) { _, v in AI.setKey(v.trimmingCharacters(in: .whitespacesAndNewlines)); refresh() }
            // the model list opens right here in the form (no sheets or navigation to go wrong)
            Button { withAnimation { picking.toggle() } } label: {
                HStack {
                    Text("Model").foregroundStyle(Color.primary); Spacer()
                    Text(set.t.cloudModel.isEmpty ? "Choose" : set.t.cloudModel).foregroundStyle(.secondary).lineLimit(1)
                    Image(systemName: picking ? "chevron.up" : "chevron.down").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
                }
            }
            if picking { ModelList(close: { withAnimation { picking = false } }) }
            if p.id == "openrouter", let b = bal {
                // money on the account: one bar, used vs left
                VStack(alignment: .leading, spacing: 6) {
                    HStack { Text("Credit"); Spacer(); Text(money(b.left) + " left of " + money(b.left + b.used)).foregroundStyle(.secondary).monospacedDigit() }
                    Meter(used: b.used, total: b.left + b.used)
                    HStack { Text("Used " + money(b.used)).font(.caption).foregroundStyle(.secondary); Spacer(); Text(b.left + b.used > 0 ? "\(Int((b.left / (b.left + b.used) * 100).rounded()))% left" : "").font(.caption).foregroundStyle(.secondary) }
                }
                .padding(.vertical, 2)
            }
            if AI.spent > 0 { HStack { Text("This session"); Spacer(); Text(String(format: "$%.4f", AI.spent)).foregroundStyle(.secondary) } }
        } header: { Text("AI service") } footer: {
            Text((p.keysURL.isEmpty ? "Any server that speaks the OpenAI chat format." : "Get a key at \(p.keysURL).") + " The tutor and the Assistant in the ✦ panel both use this. Pick a model that “sees pages” and has “tools”.")
        }
        Section {
            if let u = usage {
                if let d = u.day { row("Today", d) }
                if let w = u.week { row("This week", w) }
                if let m = u.month { row("This month", m) }
                // a key limit only matters when it's tighter than the money on the account
                if let l = u.limit, l > 0, let kl = u.left, kl < (bal?.left ?? .infinity) {
                    VStack(alignment: .leading, spacing: 6) {
                        HStack { Text("This key's limit"); Spacer(); Text(money(kl) + " left of " + money(l)).foregroundStyle(.secondary).monospacedDigit() }
                        Meter(used: l - kl, total: l)
                    }
                }
                if let left = bal?.left, let r = AI.burnPerDay(u), r > 0 {
                    LabeledContent("Runs out in", value: AI.runway(left / r))
                }
            }
            ForEach(ledger.sorted { $0.value.cost > $1.value.cost }, id: \.key) { k, r in
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(k)
                        Text("\(r.calls) request\(r.calls == 1 ? "" : "s") · \(r.tokens.formatted()) tokens\(r.calls > 0 && r.cost > 0 ? " · " + money(r.cost / Double(r.calls)) + " each" : "")").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Text(r.cost > 0 ? money(r.cost) : "—").monospacedDigit().foregroundStyle(.secondary)
                }
            }
            if !ledger.isEmpty { Button("Reset these counts", role: .destructive) { Ledger.reset(); ledger = [:] } }
        } header: { Text("Usage") } footer: {
            Text(ledger.isEmpty ? "Nothing used yet. Costs show up here per feature once the app uses the AI service." : "Spent by this app on this iPad, by feature. A typical page check costs well under a cent with a Flash-class model.")
        }
        .onAppear { key = AI.key(); ledger = Ledger.rows; refresh() }
        .onChange(of: set.t.cloudProvider) { _, _ in key = AI.key(); models = []; refresh() }
    }
    func refresh() { Task { bal = await AI.balance(); usage = await AI.keyUsage() } }
    func money(_ v: Double) -> String { v < 0.01 && v > 0 ? String(format: "$%.4f", v) : String(format: "$%.2f", v) }
    func row(_ t: String, _ v: Double) -> some View { HStack { Text(t); Spacer(); Text(money(v)).monospacedDigit().foregroundStyle(.secondary) } }
}

/// A slim used-vs-total bar (credit, key limits).
struct Meter: View {
    let used: Double, total: Double
    var body: some View {
        let f = total > 0 ? min(1, max(0, used / total)) : 0
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.secondary.opacity(0.18))
                Capsule().fill(f > 0.85 ? Color.red : f > 0.6 ? Color.orange : Color.accentColor).frame(width: max(6, g.size.width * f))
            }
        }
        .frame(height: 8)
        .accessibilityLabel("\(Int(f * 100)) percent used")
    }
}

/// The model list, shown inline under "Model": search by name or maker ("deepseek", "claude", "free"), sort by
/// price or newest, and see what each costs, how much it reads at once, and whether it sees pages and uses tools.
struct ModelList: View {
    @EnvironmentObject var set: Settings
    var close: () -> Void
    @State private var models: [AI.Model] = []
    @State private var q = ""
    @State private var loading = true
    @State private var sort = "good"
    @State private var onlyFit = false
    @State private var open: String?
    static let picks = ["google/gemini-2.5-flash", "anthropic/claude-sonnet-4.5", "openai/gpt-5-mini", "google/gemini-2.5-pro", "anthropic/claude-haiku-4.5", "openai/gpt-5", "deepseek/deepseek-chat-v3.1"]
    var body: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
            TextField("Search: deepseek, claude, gemini, free…", text: $q).textInputAutocapitalization(.never).autocorrectionDisabled()
                .onSubmit { if !q.isEmpty, !models.contains(where: { $0.id == q }), q.contains("/") { use(q) } }
            if !q.isEmpty { Button { q = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.buttonStyle(.borderless) }
        }
        .task { if models.isEmpty { models = await AI.models(); loading = false } }
        Picker("Sort", selection: $sort) { Text("Good picks").tag("good"); Text("Cheapest").tag("cheap"); Text("Newest").tag("new"); Text("A–Z").tag("name") }
            .pickerStyle(.segmented)
        Toggle("Only ones that see pages and use tools", isOn: $onlyFit)
        if loading { HStack { ProgressView(); Text("Loading models…").foregroundStyle(.secondary) } }
        else if models.isEmpty { Text(AI.key().isEmpty && AI.provider.id != "custom" ? "Add your key above first." : "Couldn't load the list. Type a full model id (like deepseek/deepseek-chat) and press return.").foregroundStyle(.secondary) }
        if q.contains("/") && !models.contains(where: { $0.id == q }) {
            Button { use(q) } label: { Label("Use “\(q)”", systemImage: "keyboard") }
        }
        let shown = list
        ForEach(shown.prefix(80)) { m in row(m) }
        if shown.count > 80 { Text("\(shown.count) match — keep typing to narrow it down").font(.caption).foregroundStyle(.secondary) }
        else if !loading && !q.isEmpty && shown.isEmpty { Text("Nothing called “\(q)”").foregroundStyle(.secondary) }
    }
    var list: [AI.Model] {
        let words = q.lowercased().split(separator: " ").map(String.init)
        var l = models.filter { m in
            let hay = (m.id + " " + m.name).lowercased() + (m.inPrice == 0 ? " free" : "")
            return words.allSatisfy { hay.contains($0) } && (!onlyFit || (m.vision && m.tools))
        }
        switch sort {
        case "cheap": l.sort { ($0.perPage ?? 9) < ($1.perPage ?? 9) }
        case "new": l.sort { $0.created > $1.created }
        case "name": break
        default:
            if q.isEmpty { l = Self.picks.compactMap { id in l.first { $0.id == id } } + l.filter { !Self.picks.contains($0.id) }.sorted { $0.created > $1.created } }
            else { l.sort { $0.created > $1.created } }
        }
        return l
    }
    func row(_ m: AI.Model) -> some View {
        VStack(alignment: .leading, spacing: 6) {
            HStack(alignment: .firstTextBaseline) {
                Button { use(m.id) } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        HStack(spacing: 6) {
                            Text(m.name).foregroundStyle(Color.primary).lineLimit(1)
                            if set.t.cloudModel == m.id { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) }
                        }
                        HStack(spacing: 6) {
                            if !m.price.isEmpty { Text(m.price + " per 1M") }
                            if let c = m.contextText { Text("· " + c) }
                        }
                        .font(.caption).foregroundStyle(.secondary)
                        HStack(spacing: 8) {
                            if let pp = m.perPage { Text(pp == 0 ? "free" : pp < 0.001 ? "< $0.001 / page" : String(format: "≈ $%.3f / page", pp)).foregroundStyle(pp < 0.005 ? .green : pp < 0.03 ? .orange : .red) }
                            Label(m.vision ? "sees pages" : "text only", systemImage: m.vision ? "eye" : "eye.slash").foregroundStyle(m.vision ? Color.secondary : Color.orange)
                            Label(m.tools ? "tools" : "no tools", systemImage: m.tools ? "hammer" : "hammer.circle").foregroundStyle(m.tools ? Color.secondary : Color.orange)
                        }
                        .font(.caption2)
                    }
                }
                .buttonStyle(.plain)
                Spacer()
                if !m.about.isEmpty {
                    Button { withAnimation { open = open == m.id ? nil : m.id } } label: { Image(systemName: open == m.id ? "info.circle.fill" : "info.circle") }.buttonStyle(.borderless)
                }
            }
            if open == m.id {
                Text(m.id).font(.caption.monospaced()).foregroundStyle(.secondary).textSelection(.enabled)
                Text(m.about).font(.caption).foregroundStyle(.secondary).lineLimit(8)
            }
        }
        .padding(.vertical, 2)
    }
    func use(_ id: String) { set.t.cloudModel = id.trimmingCharacters(in: .whitespaces); AI.remember(set.t.cloudModel); close() }
}
