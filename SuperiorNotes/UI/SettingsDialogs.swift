import SwiftUI

struct Check: View {
    let label: String
    @Binding var on: Bool
    @Environment(\.pal) var pal
    var body: some View {
        Button { on.toggle() } label: {
            HStack(alignment: .top, spacing: 10) {
                Image(systemName: on ? "checkmark.square.fill" : "square").font(.system(size: 20)).foregroundStyle(on ? pal.acc : pal.mut)
                Text(label).font(.system(size: 15)).multilineTextAlignment(.leading).foregroundStyle(pal.ink)
                Spacer(minLength: 0)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.top, 10)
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
            Check(label: "Highlighting with these colours adds an index entry", on: $on)
            ForEach(rules.indices, id: \.self) { i in
                VStack(alignment: .leading, spacing: 6) {
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 0) {
                            ForEach(Ink.hlColors + set.t.chl, id: \.self) { c in
                                Button { rules[i].color = c } label: { Swatch(hex: c, on: rules[i].color.lowercased() == c.lowercased(), size: 22) }.buttonStyle(.plain)
                            }
                        }
                    }
                    HStack {
                        TextField("Category name, e.g. Problem", text: $rules[i].label).font(.system(size: 15))
                            .padding(.horizontal, 12).padding(.vertical, 9).background(pal.field, in: RoundedRectangle(cornerRadius: 10))
                        Button { rules.remove(at: i) } label: { Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(pal.mut).frame(width: 28, height: 28) }.buttonStyle(.plain)
                    }
                }
            }
            Button { rules.append(SmartRule(color: Ink.hlColors[3], label: "")) } label: { Label("Add rule", systemImage: "plus") }.buttonStyle(PillButton(small: true))
        }
    }
}

struct SettingsDialog: View {
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var key = ""
    static let gact: [(String, String)] = [("none", "Nothing"), ("undo", "Undo"), ("redo", "Redo"), ("last", "Previous tool"), ("eraser", "Eraser"), ("pen", "Pen"), ("hl", "Highlighter"), ("lasso", "Lasso"), ("zoom", "Reset zoom"), ("two", "One or two pages"), ("claude", "Ask Claude"), ("clip", "Clipboard"), ("index", "Index")]

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DialogTitle(s: "Global settings")
                Field(label: "Appearance") { Seg(options: [("dark", "Dark"), ("light", "Light")], value: $set.t.theme) }
                Field(label: "Tabs bar") { Seg(options: [("top", "Top"), ("bottom", "Bottom")], value: $set.t.tabsPos) }
                Field(label: "Tool bar") { Seg(options: [("left", "Left"), ("right", "Right"), ("top", "Top"), ("bottom", "Bottom")], value: $set.t.railPos) }
                H3(s: "Shapes")
                Check(label: "Snap shapes to the paper grid, or to a graph’s ticks", on: $set.t.gridsnap)
                Check(label: "Show the edit handles as soon as a shape snaps", on: $set.t.autoHandles)
                Check(label: "Open the equation panel automatically for graphs and curves", on: $set.t.eqAuto)
                Check(label: "Also snap to other shapes (triangles, polygons, zig-zags)", on: $set.t.xshapes)
                H3(s: "Highlighter index rules")
                RulesEditor(rules: $set.t.smart, on: $set.t.smartOn)
                H3(s: "Comments")
                Check(label: "Show comment markers in the page margin", on: $set.t.showComments)
                H3(s: "Apple Pencil")
                Check(label: "Circle something, then tap inside to select it", on: $set.t.loopSel)
                Check(label: "Scribble over writing to erase it", on: $set.t.scribble)
                Check(label: "Hold at the end of a stroke to snap it to a shape", on: $set.t.holdShape)
                H3(s: "Finger gestures")
                VStack(spacing: 8) {
                    PickRow(label: "One finger on the page", options: [("scroll", "Scrolls"), ("draw", "Draws (scroll with two)")], value: $set.t.g.finger)
                    PickRow(label: "Tap with a finger", options: [("edit", "Edit shapes, links and text"), ("none", "Nothing")], value: $set.t.g.tap)
                    PickRow(label: "Double-tap with a finger", options: Self.gact, value: $set.t.g.dtap)
                    PickRow(label: "Hold a finger, then draw", options: [("lasso", "Select what you circle"), ("none", "Nothing")], value: $set.t.g.hold)
                    PickRow(label: "Two-finger tap", options: Self.gact, value: $set.t.g.tap2)
                    PickRow(label: "Three-finger tap", options: Self.gact, value: $set.t.g.tap3)
                }
                .padding(.top, 6)
                H3(s: "Handwriting")
                Check(label: "Index handwriting on this device for search (free)", on: $set.t.localOcr)
                Check(label: "Let Claude name untitled notebooks automatically", on: $set.t.autoName)
                H3(s: "Files")
                Check(label: "Keep a PDF copy next to each notebook in Files", on: $set.t.keepPDF)
                H3(s: "Claude")
                Field(label: "API key") {
                    SecureField("sk-ant-…", text: $key).font(.system(size: 16)).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .padding(.horizontal, 14).padding(.vertical, 12).background(pal.field, in: RoundedRectangle(cornerRadius: 12)).overlay(RoundedRectangle(cornerRadius: 12).stroke(pal.line))
                }
                Field(label: "Model") { Seg(options: [("claude-haiku-5-5", "Haiku"), ("claude-sonnet-5-5", "Sonnet"), ("claude-opus-5-5", "Opus")], value: $set.t.claudeModel) }
                HStack { Spacer(); Button("Done") { set.apiKey = key; ui.modal = nil }.buttonStyle(PillButton(primary: true)) }.padding(.top, 20)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 760)
        .onAppear { key = set.apiKey }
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
                H3(s: "Highlighter index rules for this notebook")
                Check(label: "Use different rules from the global settings", on: $ov)
                if ov { RulesEditor(rules: $rules, on: $rulesOn).padding(.top, 10) }
                HStack(spacing: 10) {
                    Button { ui.modal = .settings } label: { Label("Global settings", systemImage: "gearshape") }.buttonStyle(PillButton(small: true))
                    Spacer()
                    Button("Cancel") { ui.modal = nil }.buttonStyle(PillButton())
                    Button("Done") { save(ed, i) }.buttonStyle(PillButton(primary: true))
                }
                .padding(.top, 20)
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 720)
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
                        Check(label: "Images and text", on: $o.media)
                        Check(label: "Index as bookmarks", on: $o.marks)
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
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 760)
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
