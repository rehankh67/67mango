import SwiftUI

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
        HStack(spacing: 12) {
            Text(label).font(.system(size: 14))
            Spacer()
            Menu {
                Picker(label, selection: $value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
            } label: {
                HStack(spacing: 6) { Text(options.first { $0.0 == value }?.1 ?? value).font(.system(size: 14)).lineLimit(1); Image(systemName: "chevron.up.chevron.down").font(.system(size: 10, weight: .semibold)) }
                    .foregroundStyle(pal.ink).padding(.horizontal, 10).padding(.vertical, 6).glassRect(12)
            }
            .buttonStyle(.plain)
        }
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
            Button { rules.append(SmartRule(color: Ink.hlColors[3], label: "")) } label: { Label("Add rule", systemImage: "plus") }.buttonStyle(PillButton(small: true))
        }
    }
}

/// Settings: sections on the left, controls on the right.
struct SettingsDialog: View {
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @Environment(\.modalMaxH) var maxH
    @State private var key = ""
    @State private var sec = "general"
    static let gact: [(String, String)] = [("none", "Nothing"), ("undo", "Undo"), ("redo", "Redo"), ("last", "Last tool"), ("eraser", "Eraser"), ("pen", "Pen"), ("hl", "Highlighter"), ("lasso", "Lasso"), ("zoom", "Reset zoom"), ("two", "1 or 2 pages"), ("claude", "Claude"), ("clip", "Clipboard"), ("index", "Index")]
    static let pact: [(String, String)] = [("system", "iPad setting"), ("eraser", "Eraser"), ("last", "Last tool"), ("opts", "Tool options"), ("undo", "Undo"), ("none", "Nothing")]
    static let secs: [(String, String, String)] = [("general", "General", "gearshape"), ("writing", "Writing", "pencil.tip"), ("shapes", "Shapes & Graphs", "triangle"),
                                                    ("hl", "Highlighter", "highlighter"), ("gestures", "Gestures", "hand.tap"), ("files", "Library & Files", "folder"), ("claude", "Claude", "sparkle")]

    var body: some View {
        HStack(alignment: .top, spacing: 0) {
            VStack(alignment: .leading, spacing: 2) {
                Text("Settings").font(.system(size: 22, weight: .bold)).padding(.bottom, 12).padding(.leading, 6)
                ForEach(Self.secs, id: \.0) { k, l, ic in
                    Button { sec = k } label: {
                        HStack(spacing: 10) {
                            Image(systemName: ic).font(.system(size: 15, weight: .medium)).frame(width: 22)
                            Text(l).font(.system(size: 15, weight: sec == k ? .semibold : .regular)).lineLimit(1)
                            Spacer(minLength: 0)
                        }
                        .foregroundStyle(sec == k ? .white : pal.ink)
                        .padding(.horizontal, 10).frame(height: 40)
                        .background(sec == k ? pal.acc : .clear, in: RoundedRectangle(cornerRadius: 10))
                        .contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
                Spacer(minLength: 12)
                Button("Done") { set.apiKey = key; set.saveNow(); ui.modal = nil }.buttonStyle(PillButton(primary: true))
            }
            .frame(width: 200)
            .padding(.trailing, 18)

            Rectangle().fill(pal.line).frame(width: 1)

            ScrollView {
                VStack(alignment: .leading, spacing: 0) { section }
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            .contentMargins(.horizontal, 22, for: .scrollContent)
            .contentMargins(.vertical, 16, for: .scrollIndicators)
            .scrollBounceBehavior(.basedOnSize)
            .padding(.trailing, -22).padding(.vertical, -22)
            .id(sec)
        }
        .frame(height: min(maxH - 44, 600))
        .onAppear { key = set.apiKey }
    }

    @ViewBuilder var section: some View {
        switch sec {
        case "general":
            H3(s: "Look")
            Field(label: "Appearance") { Seg(options: [("dark", "Dark"), ("light", "Light")], value: $set.t.theme) }
            Field(label: "Tabs") { Seg(options: [("top", "Top"), ("bottom", "Bottom")], value: $set.t.tabsPos) }
            Field(label: "Toolbar") { Seg(options: [("left", "Left"), ("right", "Right"), ("top", "Top"), ("bottom", "Bottom")], value: $set.t.railPos) }
            H3(s: "Pages")
            Field(label: "Layout") { Seg(options: [("1", "1 page"), ("2", "2 pages")], value: Binding(get: { String(set.t.cols) }, set: { set.t.cols = $0 == "2" ? 2 : 1 })) }
            Check(label: "Page numbers", on: $set.t.pageNums)
            Check(label: "Comment markers", on: $set.t.showComments)
            Check(label: "Keep screen on", on: $set.t.awake)
            Check(label: "Haptics", on: $set.t.haptics)
        case "writing":
            H3(s: "Apple Pencil")
            Check(label: "Pressure", on: $set.t.pressure)
            Check(label: "Hover preview", on: $set.t.hoverPreview)
            Check(label: "Circle to select", on: $set.t.loopSel)
            Check(label: "Scribble to erase", on: $set.t.scribble)
            H3(s: "New notebooks")
            Field(label: "Paper") { Seg(options: Ink.papers, value: $set.t.lastPaper) }
        case "shapes":
            H3(s: "Shapes")
            Check(label: "Hold to snap", on: $set.t.holdShape)
            Field(label: "Hold time") { Seg(options: [("fast", "Short"), ("normal", "Normal"), ("slow", "Long")], value: $set.t.holdTime) }
            Check(label: "Snap to grid", on: $set.t.gridsnap)
            Check(label: "Show handles", on: $set.t.autoHandles)
            Check(label: "More shapes", on: $set.t.xshapes)
            H3(s: "Graphs")
            Check(label: "Open graph panel", on: $set.t.eqAuto)
        case "hl":
            H3(s: "Highlighter")
            Check(label: "Snap to PDF text", on: Binding(get: { set.t.hlText != false }, set: { set.t.hlText = $0 }))
            H3(s: "Index rules")
            RulesEditor(rules: $set.t.smart, on: $set.t.smartOn)
        case "gestures":
            H3(s: "Finger")
            VStack(spacing: 8) {
                PickRow(label: "One finger", options: [("scroll", "Scroll"), ("draw", "Draw")], value: $set.t.g.finger)
                PickRow(label: "Tap", options: [("edit", "Edit"), ("none", "Nothing")], value: $set.t.g.tap)
                PickRow(label: "Double tap", options: Self.gact, value: $set.t.g.dtap)
                PickRow(label: "Hold, then draw", options: [("lasso", "Select"), ("none", "Nothing")], value: $set.t.g.hold)
                PickRow(label: "Two-finger tap", options: Self.gact, value: $set.t.g.tap2)
                PickRow(label: "Three-finger tap", options: Self.gact, value: $set.t.g.tap3)
            }
            H3(s: "Apple Pencil")
            VStack(spacing: 8) {
                PickRow(label: "Double tap", options: Self.pact, value: Binding(get: { set.t.g.ptap ?? "system" }, set: { set.t.g.ptap = $0 }))
                PickRow(label: "Squeeze", options: Self.pact, value: Binding(get: { set.t.g.psq ?? "system" }, set: { set.t.g.psq = $0 }))
            }
        case "files":
            H3(s: "Library")
            Field(label: "Sort") { Seg(options: [("recent", "Recent"), ("name", "Name")], value: $set.t.sort) }
            Check(label: "PDF copy in Files", on: $set.t.keepPDF)
            H3(s: "Search")
            Check(label: "Handwriting search", on: $set.t.localOcr)
            Button { OCR.rebuildAll(); ui.say("Rebuilding search") } label: { Label("Rebuild search", systemImage: "arrow.clockwise") }.buttonStyle(PillButton(small: true)).padding(.top, 6)
            H3(s: "Export")
            Button { ui.modal = nil; ZipExport.share(root: nil) } label: { Label("Export everything", systemImage: "doc.zipper") }.buttonStyle(PillButton(small: true))
        default:
            H3(s: "Claude")
            Field(label: "API key") {
                SecureField("sk-ant-…", text: $key).font(.system(size: 16)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 14).padding(.vertical, 12).background(pal.field, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(pal.line))
            }
            Field(label: "Model") { Seg(options: [("claude-haiku-5-5", "Haiku"), ("claude-sonnet-5-5", "Sonnet"), ("claude-opus-5-5", "Opus")], value: $set.t.claudeModel) }
            Check(label: "Name new notebooks", on: $set.t.autoName)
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
                    Button { ed?.addPage(after: i); ui.modal = nil } label: { Label("Add page after \(i + 1)", systemImage: Icon.sf("paper")) }.buttonStyle(PillButton(small: true))
                    Button { ed?.deletePage(i); ui.modal = nil } label: { Label("Delete page \(i + 1)", systemImage: "trash").foregroundStyle(Color(hex: "#ff453a")) }.buttonStyle(PillButton(small: true))
                }
                .padding(.top, 14)
                H3(s: "Index rules")
                Check(label: "Custom rules", on: $ov)
                if ov { RulesEditor(rules: $rules, on: $rulesOn).padding(.top, 10) }
                HStack(spacing: 10) {
                    Button { ui.modal = .settings } label: { Label("App settings", systemImage: "gearshape") }.buttonStyle(PillButton(small: true))
                    Spacer()
                    Button("Cancel") { ui.modal = nil }.buttonStyle(PillButton())
                    Button("Done") { save(ed, i) }.buttonStyle(PillButton(primary: true))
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
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DialogTitle(s: "Print or export")
                Field(label: "Name") { TextBox(text: $name) }
                Field(label: "Pages") {
                    Seg(options: [("all", "All \(n)")] + (page != nil ? [("cur", "Page \((page ?? 0) + 1)")] : []) + [("sel", "Select")], value: $pg)
                    if pg == "sel" {
                        LazyVGrid(columns: [GridItem(.adaptive(minimum: 96), spacing: 10)], spacing: 10) {
                            ForEach(0..<n, id: \.self) { j in
                                Button { if picked.contains(j) { picked.remove(j) } else { picked.insert(j) } } label: {
                                    VStack(spacing: 4) {
                                        Group { if let t = thumbs[j] { Image(uiImage: t).resizable().scaledToFit() } else { Color.white.aspectRatio(800.0 / 1035, contentMode: .fit) } }
                                            .clipShape(RoundedRectangle(cornerRadius: 6))
                                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(picked.contains(j) ? pal.acc : pal.line, lineWidth: picked.contains(j) ? 3 : 1))
                                        Text("\(j + 1)").font(.system(size: 12, weight: .semibold)).foregroundStyle(picked.contains(j) ? pal.acc : pal.mut)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.top, 8)
                    }
                }
                Field(label: "Include") {
                    LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], alignment: .leading, spacing: 0) {
                        if nb?.isPDF == true { Check(label: "Original PDF", on: $o.orig) }
                        if nb?.pages.contains(where: { $0.pdf == nil }) ?? true { Check(label: "Paper background", on: $o.paper) }
                        Check(label: "Pen and shapes", on: $o.ink)
                        Check(label: "Highlighter", on: $o.hl)
                        Check(label: "Pictures and text", on: $o.media)
                        Check(label: "Bookmarks", on: $o.marks)
                    }
                }
                Field(label: "Quality") { Seg(options: [("std", "Standard"), ("hi", "High")], value: $o.q) }
                HStack(spacing: 10) {
                    Spacer()
                    Button("Cancel") { ui.modal = nil }.buttonStyle(PillButton())
                    Button { run(print: true) } label: { Label("Print", systemImage: "printer") }.buttonStyle(PillButton())
                    Button { run(print: false) } label: { Label("Export PDF", systemImage: "square.and.arrow.up") }.buttonStyle(PillButton(primary: true))
                }
                .padding(.top, 20)
            }
        }
        .modifier(DialogScroll())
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
            ui.share = ShareItems(items: [u])
        }
    }
}
