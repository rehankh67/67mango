import SwiftUI
import MLKitCommon

/// An on/off setting: a native iOS switch.
struct Check: View {
    let label: String
    @Binding var on: Bool
    @Environment(\.pal) var pal
    var body: some View {
        Toggle(isOn: $on) { Text(label).font(.system(size: 15)).foregroundStyle(pal.ink) }
            .toggleStyle(.switch).tint(pal.acc)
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

struct RulesEditor: View {
    @Binding var rules: [SmartRule]
    @Binding var on: Bool
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal
    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Check(label: "Smart highlighter", on: $on)
            // rows are bound by position with a bounds check, so deleting one can't crash a field still on screen
            ForEach(Array(rules.enumerated()), id: \.offset) { i, r in
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(Ink.hlColors + set.t.chl, id: \.self) { c in
                                Button { if i < rules.count { rules[i].color = c } } label: { Swatch(hex: c, on: r.color.lowercased() == c.lowercased(), size: 22) }.buttonStyle(.plain)
                            }
                        }
                    }
                    HStack {
                        TextField("Category", text: Binding(get: { i < rules.count ? rules[i].label : "" }, set: { if i < rules.count { rules[i].label = $0 } }))
                            .font(.system(size: 15))
                            .padding(.horizontal, 12).padding(.vertical, 9).background(pal.field, in: RoundedRectangle(cornerRadius: 10))
                        Button { if i < rules.count { rules.remove(at: i) } } label: {
                            Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(pal.mut).frame(width: 40, height: 40).contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }
            Button { rules.append(SmartRule(color: Ink.hlColors[3], label: "")) } label: { Label("Add rule", systemImage: "plus") }.buttonStyle(.glass).controlSize(.small)
        }
    }
}

/// Settings: a native iPad settings sheet — section sidebar, grouped forms, standard controls.
extension SettingsDialog {
    func dots(_ k: String) -> Binding<Bool> { Binding(get: { set.t.dotsOn(k) }, set: { set.t.dots[k] = $0 }) }
}

struct SettingsDialog: View {
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var key = ""
    @State private var sec: String? = "general"
    @State private var gnPick = false
    @ObservedObject private var importing = ImportProgress.shared
    static let gact: [(String, String)] = [("none", "Nothing"), ("undo", "Undo"), ("redo", "Redo"), ("last", "Last tool"), ("eraser", "Eraser"), ("pen", "Pen"), ("hl", "Highlighter"), ("lasso", "Lasso"), ("zoom", "Reset zoom"), ("two", "1 or 2 pages"), ("claude", "AI panel"), ("clip", "Clipboard"), ("index", "Index")]
    static let pact: [(String, String)] = [("system", "iPad setting"), ("quick", "Quick menu at the pencil"), ("eraser", "Eraser"), ("last", "Last tool"), ("opts", "Tool options"), ("undo", "Undo"), ("none", "Nothing")]
    static let secs: [(String, String, String)] = [("general", "General", "gearshape"), ("writing", "Writing", "pencil.tip"), ("shapes", "Shapes & Graphs", "triangle"),
                                                    ("hl", "Highlighter", "highlighter"), ("gestures", "Gestures", "hand.tap"), ("files", "Library & Files", "folder"),
                                                    ("ai", "AI & Handwriting", "sparkle"), ("stats", "Stats", "chart.bar.xaxis")]

    var body: some View {
        NavigationSplitView {
            List(selection: $sec) {
                ForEach(Self.secs, id: \.0) { k, l, ic in Label(l, systemImage: ic).tag(k) }
            }
            .navigationTitle("Settings")
        } detail: {
            Form { section }
                .formStyle(.grouped)
                .navigationTitle(Self.secs.first { $0.0 == sec }?.1 ?? "")
                .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { set.apiKey = key; set.saveNow(); ui.modal = nil } } }
        }
        .onAppear { key = set.apiKey }
        .fileImporter(isPresented: $gnPick, allowedContentTypes: GoodNotesImport.types, allowsMultipleSelection: true) { r in
            if case .success(let urls) = r, !urls.isEmpty { GoodNotesImport.run(urls, into: nil) }
        }
    }

    @ViewBuilder var section: some View {
        switch sec ?? "general" {
        case "general":
            Section("Look") {
                Picker("Appearance", selection: $set.t.theme) { Text("Dark").tag("dark"); Text("Light").tag("light") }
                Picker("Tabs", selection: $set.t.tabsPos) { Text("Top").tag("top"); Text("Bottom").tag("bottom") }
                Picker("Writing toolbar", selection: ToolbarSpots.binding(set, 0)) { ForEach(ToolbarSpots.all, id: \.0) { Text($0.1).tag($0.0) } }
                Picker("Second toolbar", selection: ToolbarSpots.binding(set, 1)) { ForEach(ToolbarSpots.all, id: \.0) { Text($0.1).tag($0.0) } }
                Picker("Writing hand", selection: $set.t.hand) { Text("Right").tag("right"); Text("Left").tag("left") }
            }
            Section("Pages") {
                Picker("Layout", selection: Binding(get: { set.t.cols }, set: { set.t.cols = $0 })) { Text("1 page").tag(1); Text("2 pages").tag(2) }
                Toggle("Page numbers", isOn: $set.t.pageNums)
                Toggle("Comment markers", isOn: $set.t.showComments)
                Picker("Keep screen on", selection: $set.t.awakeMode) { Text("While using the Pencil").tag("pencil"); Text("Always in notebooks").tag("always"); Text("Never").tag("off") }
                Toggle("Haptics", isOn: $set.t.haptics)
            }
            Section {
                Toggle(isOn: $set.t.fullScreen) {
                    VStack(alignment: .leading, spacing: 2) { Text("Full screen"); Text("Hides the status bar; time and battery move to the corner").font(.caption).foregroundStyle(.secondary) }
                }
                Toggle("Battery monitor", isOn: $set.t.energy)
            } footer: { Text("Shows battery drain and the app's processor use in the corner. Tap it for details.") }
        case "writing":
            Section("Apple Pencil") {
                Toggle("Pressure", isOn: $set.t.pressure)
                Toggle("Hover preview", isOn: $set.t.hoverPreview)
                Toggle("Circle to select", isOn: $set.t.loopSel)
                Toggle("Scribble to erase", isOn: $set.t.scribble)
            }
            Section("New notebooks") {
                Picker("Paper", selection: $set.t.lastPaper) { ForEach(Ink.papers, id: \.0) { Text($0.1).tag($0.0) } }
            }
        case "shapes":
            Section("Shapes") {
                Toggle("Hold to snap", isOn: $set.t.holdShape)
                Picker("Hold time", selection: $set.t.holdTime) { Text("Short").tag("fast"); Text("Normal").tag("normal"); Text("Long").tag("slow") }
                Toggle("Snap to grid", isOn: $set.t.gridsnap)
                Toggle("More shapes", isOn: $set.t.xshapes)
                Toggle("Graphs from L shapes", isOn: $set.t.graphs)
            }
            Section {
                Toggle("Shapes", isOn: dots("shape"))
                Toggle("Graphs and curves", isOn: dots("graph"))
                Toggle("Selections and pictures", isOn: dots("select"))
            } header: { Text("Resize dots") } footer: { Text("With dots off, drag inside an item to move it.") }
            Section("Graphs") { Toggle("Open graph panel", isOn: $set.t.eqAuto) }
        case "hl":
            Section("Highlighter") { Toggle("Snap to PDF text", isOn: Binding(get: { set.t.hlText != false }, set: { set.t.hlText = $0 })) }
            Section("Index rules") { RulesEditor(rules: $set.t.smart, on: $set.t.smartOn) }
        case "gestures":
            Section("Finger") {
                PickRow(label: "One finger", options: [("scroll", "Scroll"), ("draw", "Draw")], value: $set.t.g.finger)
                PickRow(label: "Tap", options: [("edit", "Edit"), ("none", "Nothing")], value: $set.t.g.tap)
                PickRow(label: "Double tap", options: Self.gact, value: $set.t.g.dtap)
                PickRow(label: "Hold", options: [("lasso", "Select"), ("none", "Nothing")], value: $set.t.g.hold)
                PickRow(label: "Two-finger tap", options: Self.gact, value: $set.t.g.tap2)
                PickRow(label: "Three-finger tap", options: Self.gact, value: $set.t.g.tap3)
            }
            Section("Apple Pencil") {
                PickRow(label: "Double tap", options: Self.pact, value: Binding(get: { set.t.g.ptap ?? "system" }, set: { set.t.g.ptap = $0 }))
                PickRow(label: "Squeeze", options: Self.pact, value: Binding(get: { set.t.g.psq ?? "quick" }, set: { set.t.g.psq = $0 }))
            }
        case "files":
            Section("Library") {
                Picker("Sort", selection: $set.t.sort) { Text("Recent").tag("recent"); Text("Name").tag("name") }
                Toggle("PDF copy in Files", isOn: $set.t.keepPDF)
                Button { ui.modal = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { ui.modal = .trash } } label: {
                    HStack { Label("Recently Deleted", systemImage: "trash"); Spacer(); Text("\(Library.shared.trashed().count)").foregroundStyle(.secondary) }
                }
            }
            Section {
                Button { gnPick = true } label: { Label("Import from GoodNotes…", systemImage: "square.and.arrow.down.on.square") }
                    .disabled(importing.active)
                ImportBar()
            } header: { Text("Import") } footer: {
                Text("Choose a GoodNotes backup (.zip) or .goodnotes files. Notebooks keep their pages, PDFs, pictures and folders, and the handwriting stays editable ink. They go in a new GoodNotes folder in your library.")
            }
            Section("Export") { Button("Export everything") { ui.modal = nil; ZipExport.share(root: nil) } }
        case "stats":
            StatsView()
        default:
            HandwritingSettings()
            CloudSettings()
            Section {
                Toggle(isOn: $set.t.aiFloat) {
                    VStack(alignment: .leading, spacing: 2) { Text("Float until I keep it"); Text("AI writing hovers above the page with Keep and ✕").font(.caption).foregroundStyle(.secondary) }
                }
                Toggle(isOn: $set.t.aiNatural) {
                    VStack(alignment: .leading, spacing: 2) { Text("Natural handwriting"); Text("Uneven letters and hand-drawn shapes instead of a font and a ruler").font(.caption).foregroundStyle(.secondary) }
                }
            } header: { Text("When AI writes on your pages") }
            ConnectorSettings()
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
    @State private var only = false
    @State private var ov = false
    @State private var rules: [SmartRule] = []
    @State private var rulesOn = true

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
                    Button { ed?.addPage(after: i); ui.modal = nil } label: { Label("Add page after \(i + 1)", systemImage: Icon.sf("paper")) }.buttonStyle(.glass).controlSize(.small)
                    Button { ed?.deletePage(i); ui.modal = nil } label: { Label("Delete page \(i + 1)", systemImage: "trash").foregroundStyle(Color(hex: "#ff453a")) }.buttonStyle(.glass).controlSize(.small)
                }
                .padding(.top, 14)
                H3(s: "Index rules")
                Check(label: "Custom rules", on: $ov)
                if ov { RulesEditor(rules: $rules, on: $rulesOn).padding(.top, 10) }
                HStack(spacing: 10) {
                    Button { ui.modal = .settings } label: { Label("App settings", systemImage: "gearshape") }.buttonStyle(.glass).controlSize(.small)
                    Spacer()
                    Button("Cancel") { ui.modal = nil }.buttonStyle(.glass)
                    Button("Done") { save(ed, i) }.buttonStyle(.glassProminent)
                }
                .padding(.top, 20)
            }
        }
        .modifier(DialogScroll())
        .onAppear {
            name = lib.items[id]?.name ?? ""
            if let ed { paper = ed.nb.pages[i].paper ?? ed.nb.paper; ov = ed.nb.smart != nil; rules = ed.nb.smart ?? set.t.smart }
        }
    }

    func save(_ ed: EditorController?, _ i: Int) {
        guard let ed else { ui.modal = nil; return }
        ed.setPaper(paper, page: only ? i : nil)
        ed.nb.smart = ov ? rules.filter { !$0.label.trimmingCharacters(in: .whitespaces).isEmpty } : nil
        ed.changed()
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
    @State private var o = ExportOptions.load()
    @State private var nb: Notebook?
    @State private var thumbs: [Int: UIImage] = [:]

    var body: some View {
        let it = lib.items[id]
        let n = nb?.pages.count ?? it?.pages ?? 1
        NavigationStack {
            Form {
                Section("Name") { TextField("Name", text: $name) }
                Section("Pages") {
                    Picker("Pages", selection: $pg) {
                        Text("All \(n)").tag("all")
                        if page != nil { Text("Page \((page ?? 0) + 1)").tag("cur") }
                        Text("Choose").tag("sel")
                    }
                    .pickerStyle(.segmented)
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
                Section("Include") {
                    if nb?.isPDF == true { Toggle("Original PDF", isOn: $o.orig) }
                    if nb?.pages.contains(where: { $0.pdf == nil }) ?? true { Toggle("Paper background", isOn: $o.paper) }
                    Toggle("Pen and shapes", isOn: $o.ink)
                    Toggle("Highlighter", isOn: $o.hl)
                    Toggle("Pictures and text", isOn: $o.media)
                    Toggle("Bookmarks", isOn: $o.marks)
                }
                Section {
                    Picker("Quality", selection: $o.q) { Text("Standard").tag("std"); Text("High").tag("hi") }
                }
            }
            .formStyle(.grouped)
            .navigationTitle("Print or Export").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { ui.modal = nil } }
                ToolbarItemGroup(placement: .confirmationAction) {
                    Button { run(print: true) } label: { Image(systemName: "printer") }.accessibilityLabel("Print")
                    Button("Export") { run(print: false) }.buttonStyle(.glassProminent)
                }
            }
        }
        .onAppear {
            guard let it else { return }
            ui.editor?.flush()
            let loaded = NotebookFile.load(it.url); nb = loaded
            name = Exporter.exportName(it, lib)
            picked = [page ?? 0]
        }
        .onChange(of: pg) {
            guard pg == "sel", thumbs.isEmpty, let nb, let it else { return }
            let u = it.url
            Task.detached {
                for (j, p) in nb.pages.enumerated() { let im = PageRenderer.image(page: p, nb: nb, pkg: u, width: 192); await MainActor.run { thumbs[j] = im } }
            }
        }
    }

    func run(print: Bool) {
        guard let it = lib.items[id], let nb else { return }
        let pages: [Int] = pg == "cur" ? [page ?? 0] : pg == "sel" ? picked.sorted() : Array(nb.pages.indices)
        guard !pages.isEmpty else { ui.say("Select at least one page"); return }
        o.save()
        ui.modal = nil
        var target = it
        if Exporter.unnamed(it.name), !Exporter.unnamed(name), name != it.name, let nid = lib.rename(id, to: name), let ni = lib.items[nid] { target = ni }
        let data = Exporter.pdf(nb, pkg: target.url, pages: pages, o: o)
        if print { Exporter.print(data, name: name) }
        else {
            let u = FileManager.default.temporaryDirectory.appendingPathComponent(Exporter.fsafe(name)).appendingPathExtension("pdf")
            try? data.write(to: u, options: .atomic)
            // after the dialog has closed, so the share sheet (Save to Files, AirDrop…) actually appears
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { Share.present([u]) }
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
            Toggle("Read handwriting", isOn: $set.t.localOcr)
            if set.t.localOcr {
                Picker("Recognition", selection: $set.t.hwEngine) { Text("Google + Apple").tag("both"); Text("Apple only").tag("apple") }
                Picker("When", selection: $set.t.hwWhen) { Text("After you write").tag("idle"); Text("When you close a notebook").tag("close"); Text("Only while charging").tag("charging") }
                Picker("Language", selection: $set.t.hwLang) { ForEach(Self.langs, id: \.0) { Text($0.1).tag($0.0) } }
                Toggle(isOn: $set.t.cloudRead) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("Double-check with the AI service")
                        Text(AI.ready ? "Best accuracy · a little cost per page" : "Set up the AI service below first").font(.caption).foregroundStyle(.secondary)
                    }
                }
                .disabled(!AI.ready && !set.t.cloudRead)
            }
        } header: { Text("Handwriting") } footer: {
            Text(set.t.hwEngine == "both" ? "Google reads your strokes and Apple reads the page; every guess is kept so search finds your words even when one of them misreads. Everything stays on this iPad." : "Apple reads the page on this iPad. Smaller, a little less accurate.")
        }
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
        Section {
            Picker("Done by", selection: $set.t.cloudNotes) { Text("This iPad").tag(false); Text("AI service").tag(true) }
            if !set.t.cloudNotes {
                HStack { Text("Apple Intelligence"); Spacer(); Text(ai.text).foregroundStyle(.secondary).multilineTextAlignment(.trailing) }
                if ai.ok { Toggle("On", isOn: $set.t.ai) }
            }
            if set.t.cloudNotes ? true : (ai.ok && set.t.ai) {
                Toggle("Fix reading mistakes", isOn: $set.t.aiFix)
                Toggle("Name new notebooks as I write", isOn: $set.t.autoName)
                Toggle("Name untitled notebooks", isOn: $set.t.aiTitles)
                Toggle("Suggest better names", isOn: $set.t.aiSuggest)
                Toggle("Contents", isOn: $set.t.aiOutline)
                Toggle("Show descriptions", isOn: $set.t.aiDescribe)
                Toggle("Page titles", isOn: $set.t.aiPageTitles)
                Toggle("Summaries", isOn: $set.t.aiSummary)
                Toggle("Topic tags", isOn: $set.t.aiTags)
                if Brain.canSee || set.t.cloudNotes { Toggle("Describe drawings", isOn: $set.t.aiDrawings) }
            }
        } header: { Text("Smart features") } footer: {
            Text(set.t.cloudNotes ? "Titles, contents and summaries come from your AI service — works on any iPad, small cost per notebook." : "Runs on this iPad, offline, free. Uses what was read from your handwriting to title and summarize your notes.")
        }
        .onReceive(NotificationCenter.default.publisher(for: .mlkitModelDownloadDidSucceed)) { _ in google = HW.googleReady() }
        .onChange(of: set.t.hwEngine) { _, _ in HW.prepare() }
        .onChange(of: set.t.hwLang) { _, _ in google = HW.googleReady(); HW.prepare() }
        .onChange(of: set.t.localOcr) { _, _ in HW.prepare() }
    }
}

/// Claude connector: Claude on your phone (or anywhere) can read and write your notebooks through a small cloud relay.
struct ConnectorSettings: View {
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @ObservedObject var remote = Remote.shared
    var body: some View {
        Section {
            Toggle("Connect an AI app", isOn: $set.t.remoteOn)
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

/// Add-ons: little programs (yours or Claude's) that use the same tools; they show up in the More menu.
struct AddonSettings: View {
    @ObservedObject var adds = Addons.shared
    @State private var open: Addon?
    var body: some View {
        Section {
            if adds.list.isEmpty { Text("No add-ons yet").foregroundStyle(.secondary) }
            ForEach(adds.list) { a in
                HStack(spacing: 12) {
                    AddonIcon(symbol: a.symbol).frame(width: 24).foregroundStyle(Color.accentColor)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(a.name)
                        if !a.about.isEmpty { Text(a.about).font(.footnote).foregroundStyle(.secondary).lineLimit(2) }
                    }
                    Spacer()
                    Toggle("", isOn: Binding(get: { a.on }, set: { _ in adds.toggle(a.id) })).labelsHidden()
                }
                .contentShape(Rectangle())
                .onTapGesture { open = a }
                .swipeActions { Button("Delete", role: .destructive) { adds.remove(a.id); Remote.shared.announce() } }
            }
        } header: { Text("Add-ons") } footer: {
            Text("Add-ons are small JavaScript programs that use the same tools the AI does. Ask your AI (with the connector on) to make one — for example “make an add-on button that boxes every heading on the page”. Buttons appear in the More menu in a notebook.")
        }
        .sheet(item: $open) { a in
            NavigationStack {
                ScrollView { Text(a.script).font(.system(size: 13, design: .monospaced)).textSelection(.enabled).frame(maxWidth: .infinity, alignment: .leading).padding() }
                    .navigationTitle(a.name).navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { open = nil } } }
            }
        }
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
            Picker("Service", selection: $set.t.cloudProvider) { ForEach(AI.providers) { Text($0.name).tag($0.id) } }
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
