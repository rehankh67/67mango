import PhotosUI
import SwiftUI

private struct ModalMaxHKey: EnvironmentKey { static let defaultValue: CGFloat = 700 }
extension EnvironmentValues { var modalMaxH: CGFloat { get { self[ModalMaxHKey.self] } set { self[ModalMaxHKey.self] = newValue } } }

/// A dialog's scrolling body: runs to the glass edge (no hard cut inside the card), scroll bar kept off the rounded corners.
struct DialogScroll: ViewModifier {
    @Environment(\.modalMaxH) var maxH
    func body(content: Content) -> some View {
        content
            .contentMargins(22, for: .scrollContent)
            .contentMargins(.vertical, 20, for: .scrollIndicators)
            .scrollBounceBehavior(.basedOnSize)
            .padding(-22)
            .frame(maxHeight: maxH)
    }
}

/// Prototype-style dialogs: a frosted card over a dim scrim.
struct ModalHost: View {
    let kind: ModalKind
    @EnvironmentObject var ui: UIState
    /// A system sheet: Liquid Glass, corners and behaviour come from iPadOS.
    @ViewBuilder var body: some View {
        if case .newNotebook = kind {
            content.presentationSizing(.page).presentationDragIndicator(.hidden)
        } else if isSettings {
            content.presentationSizing(.page).presentationDragIndicator(.hidden)
        } else {
            // sized to what's in it: no empty space under short dialogs
            content.environment(\.modalMaxH, 640).padding(24)
                .presentationSizing(.form.fitted(horizontal: false, vertical: true)).presentationDragIndicator(.hidden)
        }
    }
    var isSettings: Bool {
        switch kind { case .settings, .newNotebook: return true; default: return false }
    }

    @ViewBuilder var content: some View {
        switch kind {
        case .newNotebook(let p): NewNotebookDialog(parent: p)
        case .folder(let t, let p, let e): FolderDialog(type: t, parent: p, edit: e)
        case .link(let p): LinkDialog(parent: p)
        case .rename(let id): RenameDialog(id: id)
        case .move(let id): MoveDialog(id: id)
        case .delete(let id): DeleteDialog(id: id)
        case .settings: SettingsDialog()
        case .notebookSettings(let id): NotebookSettingsDialog(id: id)
        case .export(let id, let p): ExportDialog(id: id, page: p)
        case .snippet(let e): SnippetDialog(existing: e)
        }
    }
}

struct DialogTitle: View {
    let s: String
    var body: some View { Text(s).font(.system(size: 20, weight: .bold)).frame(maxWidth: .infinity, alignment: .leading).padding(.bottom, 16) }
}

struct Field<C: View>: View {
    let label: String
    @ViewBuilder var content: C
    @Environment(\.pal) var pal
    var body: some View {
        VStack(alignment: .leading, spacing: 7) {
            Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut)
            content
        }
        .padding(.bottom, 16)
    }
}

struct TextBox: View {
    @Binding var text: String
    var placeholder = ""
    @Environment(\.pal) var pal
    @FocusState private var f: Bool
    var body: some View {
        TextField(placeholder, text: $text).font(.system(size: 16)).focused($f)
            .padding(.horizontal, 14).padding(.vertical, 12)
            .background(pal.field, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(pal.line))
    }
}

struct DialogActions: View {
    let ok: String
    var danger = false
    var disabled = false
    let action: () -> Void
    @EnvironmentObject var ui: UIState
    var body: some View {
        HStack(spacing: 10) {
            Spacer()
            Button("Cancel") { ui.modal = nil }.buttonStyle(.glass)
            Button(ok, role: danger ? .destructive : nil) { action() }.buttonStyle(.glassProminent).tint(danger ? .red : nil).disabled(disabled)
        }
        .padding(.top, 20)
    }
}

struct Seg: View {
    let options: [(String, String)]
    @Binding var value: String
    @Environment(\.pal) var pal
    /// The system segmented control (Liquid Glass comes with it).
    var body: some View {
        Picker("", selection: $value) { ForEach(options, id: \.0) { Text($0.1).tag($0.0) } }
            .pickerStyle(.segmented).labelsHidden()
    }
}

struct PaperPicker: View {
    @Binding var paper: String
    var big = true
    @Environment(\.pal) var pal
    @State private var adding = false
    @State private var picking = false
    @State private var importing = false
    @State private var photo: PhotosPickerItem?
    @State private var tick = 0
    var body: some View {
        let w: CGFloat = big ? 76 : 58
        LazyVGrid(columns: [GridItem(.adaptive(minimum: w + 22), spacing: 10)], spacing: 12) {
            ForEach(Ink.papers, id: \.0) { p in
                Button { paper = p.0 } label: {
                    VStack(spacing: 6) {
                        PaperSwatch(kind: p.0).frame(width: w, height: w * 1.29).clipShape(RoundedRectangle(cornerRadius: 5))
                            .overlay(RoundedRectangle(cornerRadius: 6).stroke(paper == p.0 ? Color.accentColor : .clear, lineWidth: 3).padding(-3))
                            .shadow(color: .black.opacity(0.25), radius: 3, y: 2)
                        Text(p.1).font(.caption.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
                            .foregroundStyle(paper == p.0 ? Color.accentColor : .primary)
                    }
                    .frame(maxWidth: .infinity).padding(.vertical, 4).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu {
                    if p.0.hasPrefix("bg:") {
                        Button("Remove background", systemImage: "trash", role: .destructive) {
                            Backgrounds.remove(String(p.0.dropFirst(3))); if paper == p.0 { paper = "blank" }; tick += 1
                        }
                    }
                }
            }
            Button { adding = true } label: {
                VStack(spacing: 6) {
                    RoundedRectangle(cornerRadius: 5).strokeBorder(style: StrokeStyle(lineWidth: 1.5, dash: [5, 4])).foregroundStyle(.secondary)
                        .frame(width: w, height: w * 1.29).overlay(Image(systemName: "plus").font(.title2).foregroundStyle(.secondary))
                    Text("Your own").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 4).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .id(tick)
        .confirmationDialog("Background", isPresented: $adding) {
            Button("Photo library") { picking = true }
            Button("PDF or picture from Files") { importing = true }
        }
        .photosPicker(isPresented: $picking, selection: $photo, matching: .images)
        .onChange(of: photo) {
            guard let p = photo else { return }
            Task {
                if let d = try? await p.loadTransferable(type: Data.self), let img = UIImage(data: d), let n = Backgrounds.add(img.normalizedUp()) { paper = n; tick += 1 }
                photo = nil
            }
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.pdf, .image]) { r in
            guard case .success(let u) = r else { return }
            let n: String?
            if u.pathExtension.lowercased() == "pdf" { n = Backgrounds.add(pdf: u) }
            else {
                let acc = u.startAccessingSecurityScopedResource(); defer { if acc { u.stopAccessingSecurityScopedResource() } }
                n = UIImage(contentsOfFile: u.path).flatMap { Backgrounds.add($0.normalizedUp()) }
            }
            if let n { paper = n; tick += 1 }
        }
    }
}

struct PaperSwatch: View {
    let kind: String
    var body: some View {
        Canvas { ctx, size in
            ctx.withCGContext { cg in
                let k = size.width / Ink.PW
                cg.scaleBy(x: k, y: k)
                Paper.draw(kind, ctx: cg, H: size.height / k, k: k)
            }
        }
    }
}

/// Page sizes. Width is always the same in page units, so only the height changes.
struct PaperSize: Identifiable {
    let id: String, name: String, detail: String, h: Double
    static let all: [PaperSize] = [
        PaperSize(id: "letter", name: "Letter", detail: "8.5 × 11 in", h: 1035),
        PaperSize(id: "a4", name: "A4", detail: "210 × 297 mm", h: 1131),
        PaperSize(id: "legal", name: "Legal", detail: "8.5 × 14 in", h: 1318),
        PaperSize(id: "a5", name: "A5", detail: "148 × 210 mm", h: 1135),
        PaperSize(id: "square", name: "Square", detail: "1 : 1", h: 800),
        PaperSize(id: "wide", name: "Widescreen", detail: "16 : 9, landscape", h: 450),
        PaperSize(id: "land", name: "Letter landscape", detail: "11 × 8.5 in", h: 618)]
}

struct NewNotebookDialog: View {
    let parent: String?
    @EnvironmentObject var lib: Library
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var name = ""
    @State private var paper = "eng"
    @State private var size = "letter"

    var sz: PaperSize { PaperSize.all.first { $0.id == size } ?? PaperSize.all[0] }

    var body: some View {
        NavigationStack {
            HStack(spacing: 0) {
                // big live preview
                VStack(spacing: 14) {
                    Spacer(minLength: 0)
                    let w: CGFloat = sz.h < 800 ? 300 : 230
                    PaperSwatch(kind: paper)
                        .frame(width: w, height: w * CGFloat(sz.h) / Ink.PW)
                        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                        .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
                        .animation(.snappy(duration: 0.2), value: size)
                    VStack(spacing: 2) {
                        Text(name.isEmpty ? "Untitled notebook" : name).font(.headline).lineLimit(1)
                        Text("\(Ink.papers.first { $0.0 == paper }?.1 ?? "") · \(sz.name)").font(.subheadline).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 0)
                }
                .padding(24)
                .frame(width: 340)
                .frame(maxHeight: .infinity)
                .background(Color(uiColor: .tertiarySystemBackground))

                Form {
                    Section("Name") {
                        TextField("Untitled notebook", text: $name)
                    }
                    Section("Paper") {
                        PaperPicker(paper: $paper).padding(.vertical, 4)
                    }
                    Section("Page size") {
                        Picker("Size", selection: $size) {
                            ForEach(PaperSize.all) { s in
                                Text("\(s.name)  ·  \(s.detail)").tag(s.id)
                            }
                        }
                        .pickerStyle(.inline).labelsHidden()
                    }
                }
                .formStyle(.grouped)
            }
            .navigationTitle("New Notebook").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { ui.modal = nil } }
                ToolbarItem(placement: .confirmationAction) { Button("Create") { create() }.buttonStyle(.glassProminent) }
            }
        }
        .onAppear { paper = lib.folderPaper(parent) ?? set.t.lastPaper; size = set.t.lastSize }
    }

    func create() {
        if lib.folderPaper(parent) == nil { set.t.lastPaper = paper }
        set.t.lastSize = size
        let n = name.trimmingCharacters(in: .whitespaces)
        let id = lib.newNotebook(n.isEmpty ? "Untitled notebook" : n, in: parent, paper: paper, size: size)
        ui.modal = nil
        if let id { lib.openDoc(id) }
    }
}

struct FolderDialog: View {
    let type: ItemType
    let parent: String?
    let edit: String?
    @EnvironmentObject var lib: Library
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var name = ""
    @State private var color = "blue"
    @State private var sym = "none"
    @State private var choose = "0"
    @State private var paper = "eng"

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                DialogTitle(s: edit != nil ? "Customize" : type == .group ? "New group" : "New folder")
                preview.frame(maxWidth: .infinity).frame(height: 150).padding(.bottom, 8)
                Field(label: "Name") { TextBox(text: $name) }
                Field(label: "Colour") {
                    HStack(spacing: 2) {
                        ForEach(Folder.colors, id: \.0) { c in
                            Button { color = c.0 } label: { Swatch(hex: c.1, on: color == c.0) }.buttonStyle(.plain)
                        }
                    }
                }
                Field(label: "Symbol") {
                    LazyVGrid(columns: [GridItem(.adaptive(minimum: 44), spacing: 4)], spacing: 4) {
                        ForEach(Folder.symbols, id: \.self) { s in
                            Button { sym = s } label: {
                                Group { if s == "none" { Text("None").font(.system(size: 12, weight: .semibold)) } else { Ic(name: s, size: 19) } }
                                    .frame(maxWidth: .infinity).frame(height: 44)
                                    .foregroundStyle(sym == s ? .white : pal.ink)
                                    .background(sym == s ? pal.acc : pal.field, in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                Field(label: "Paper for new notebooks") {
                    Seg(options: [("0", parent != nil && lib.folderPaper(parent) != nil ? "Same as parent" : "Last used"), ("1", "Choose")], value: $choose)
                    if choose == "1" { PaperPicker(paper: $paper) }
                }
                DialogActions(ok: edit != nil ? "Done" : "Create", disabled: name.trimmingCharacters(in: .whitespaces).isEmpty) { save() }
            }
        }
        .scrollBounceBehavior(.basedOnSize)
        .frame(maxHeight: 720)
        .onAppear {
            if let e = edit, let it = lib.items[e] {
                name = it.name; color = it.color ?? (type == .group ? "" : "blue"); sym = it.symbol ?? "none"
                if let p = it.paper { choose = "1"; paper = p }
                if color.isEmpty { color = it.parent.flatMap { lib.items[$0]?.color } ?? "blue" }
            } else {
                name = type == .group ? "Untitled group" : "Untitled folder"
                color = type == .group ? (parent.flatMap { lib.items[$0]?.color } ?? "blue") : "blue"
                paper = lib.folderPaper(parent) ?? set.t.lastPaper
            }
        }
    }

    @ViewBuilder var preview: some View {
        if type == .group {
            let fake = Item(id: edit ?? "_new", type: .group, name: name, parent: parent, url: lib.root, created: Date(), modified: Date(), color: color, symbol: sym == "none" ? nil : sym)
            GroupArt(group: fake)
        } else { FolderArt(color: color, symbol: sym) }
    }

    func save() {
        let m = FolderMeta(type: type == .group ? "group" : "folder", color: color, symbol: sym == "none" ? nil : sym, paper: choose == "1" ? paper : nil)
        if let e = edit {
            var id = e
            if let it = lib.items[e], name != it.name, let nid = lib.rename(e, to: name) { id = nid }
            lib.setMeta(id, m)
            ui.modal = nil
        } else {
            let id = lib.newFolder(name, in: parent, meta: m)
            ui.modal = nil
            if type == .group { lib.newNotebook("My work", in: id, paper: nil); lib.openGroup(id) }
        }
    }
}

struct Swatch: View {
    let hex: String
    let on: Bool
    var size: CGFloat = 24
    @Environment(\.pal) var pal
    var body: some View {
        Circle().fill(Color(hex: hex)).frame(width: size, height: size)
            .overlay(Circle().stroke(Color.white.opacity(0.25), lineWidth: 1).padding(0.5))
            .overlay(Circle().stroke(on ? Color(hex: hex) : .clear, lineWidth: 2).padding(-4))
            .overlay(Circle().stroke(on ? pal.desk : .clear, lineWidth: 2).padding(-2))
            .frame(width: size + 16, height: size + 12)
            .contentShape(Rectangle())
    }
}

struct LinkDialog: View {
    let parent: String?
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @State private var url = ""
    @State private var name = ""
    @State private var note = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogTitle(s: "Add a link")
            Field(label: "Web address") { TextBox(text: $url, placeholder: "https://").keyboardType(.URL).textInputAutocapitalization(.never) }
            Field(label: "Name") { TextBox(text: $name) }
            Field(label: "Note") { TextBox(text: $note) }
            DialogActions(ok: "Add", disabled: url.trimmingCharacters(in: .whitespaces).isEmpty) {
                var u = url.trimmingCharacters(in: .whitespaces); if !u.contains("://") { u = "https://" + u }
                let id = lib.newLink(name.isEmpty ? (URL(string: u)?.host() ?? "Link") : name, url: u, note: note.isEmpty ? nil : note, in: parent)
                ui.modal = nil
                if let p = parent.flatMap({ lib.items[$0] }), p.type == .group { lib.addTab(id) }
            }
        }
    }
}

struct RenameDialog: View {
    let id: String
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @State private var name = ""
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogTitle(s: "Rename")
            Field(label: "Name") { TextBox(text: $name) }
            DialogActions(ok: "Rename", disabled: name.trimmingCharacters(in: .whitespaces).isEmpty) { _ = lib.rename(id, to: name); ui.modal = nil }
        }
        .onAppear { name = lib.items[id]?.name ?? "" }
    }
}

struct MoveDialog: View {
    let id: String
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    var body: some View {
        let it = lib.items[id]
        let targets: [Item?] = [nil] + lib.items.values.filter { ($0.type == .folder || $0.type == .group) && $0.id != id && !$0.id.hasPrefix(id + "/") }.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        VStack(alignment: .leading, spacing: 0) {
            DialogTitle(s: "Move \(it?.name ?? "")")
            ScrollView {
                VStack(spacing: 2) {
                    ForEach(targets.indices, id: \.self) { i in
                        let t = targets[i]
                        let depth = t.map { $0.id.split(separator: "/").count } ?? 0
                        Button { lib.move(id, to: t?.id); ui.modal = nil } label: {
                            HStack(spacing: 12) {
                                Ic(name: t?.type == .group ? "group" : t == nil ? "library" : "folder", size: 18).foregroundStyle(Color(hex: t?.type == .group ? lib.groupColor(t) : Folder.hex(t?.color)))
                                Text(t?.name ?? "Library").font(.system(size: 15))
                                Spacer()
                            }
                            .padding(.leading, CGFloat(depth) * 18 + 12).frame(minHeight: 44)
                            .background(pal.field.opacity(it?.parent == t?.id ? 1 : 0), in: RoundedRectangle(cornerRadius: 12))
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .disabled(it?.parent == t?.id)
                    }
                }
            }
            .frame(maxHeight: 420)
            HStack { Spacer(); Button("Cancel") { ui.modal = nil }.buttonStyle(.glass) }.padding(.top, 20)
        }
    }
}

struct DeleteDialog: View {
    let id: String
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    var body: some View {
        let it = lib.items[id]
        let n = lib.items.keys.filter { $0.hasPrefix(id + "/") }.count
        VStack(alignment: .leading, spacing: 0) {
            DialogTitle(s: "Delete “\(it?.name ?? "")”?")
            if n > 0 { Text("Includes \(plural(n, "item")).").foregroundStyle(pal.mut) }
            DialogActions(ok: "Delete", danger: true) { lib.delete(id); ui.modal = nil }
        }
    }
}

/// Name a snippet and pick (or type) its collection.
struct SnippetDialog: View {
    let existing: String?
    @EnvironmentObject var ui: UIState
    @ObservedObject var store = SnippetStore.shared
    @Environment(\.pal) var pal
    @State private var name = "Snippet"
    @State private var coll = "General"
    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            DialogTitle(s: existing == nil ? "Save snippet" : "Edit snippet")
            Field(label: "Name") { TextBox(text: $name) }
            Field(label: "Collection") {
                VStack(alignment: .leading, spacing: 8) {
                    if !store.collections.isEmpty {
                        FlowRow {
                            ForEach(store.collections, id: \.self) { c in
                                Button { coll = c } label: {
                                    Text(c).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 34)
                                        .foregroundStyle(coll == c ? .white : pal.ink).background(coll == c ? pal.acc : pal.field, in: Capsule()).contentShape(Capsule())
                                }.buttonStyle(.plain)
                            }
                        }
                    }
                    TextBox(text: $coll)
                }
            }
            DialogActions(ok: "Save", disabled: name.trimmingCharacters(in: .whitespaces).isEmpty) {
                let n = name.trimmingCharacters(in: .whitespaces), g = coll.trimmingCharacters(in: .whitespaces).isEmpty ? "General" : coll.trimmingCharacters(in: .whitespaces)
                if let e = existing { store.rename(e, name: n, coll: g) } else if let c = ui.pendingClip { store.save(c, name: n, coll: g) }
                ui.pendingClip = nil; ui.modal = nil; ui.say("Saved to \(g)")
            }
        }
        .onAppear {
            if let e = existing, let s = store.all.first(where: { $0.id == e }) { name = s.name; coll = s.coll }
            else { coll = store.collections.first ?? "General" }
        }
    }
}
