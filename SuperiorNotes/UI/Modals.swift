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
        if case .settings = kind {
            content.presentationSizing(.page).presentationDragIndicator(.hidden)
        } else if isSettings {
            // create sheets: a normal form-sized sheet, no oversized blank page
            content.presentationSizing(.form).presentationDragIndicator(.hidden)
        } else {
            // sized to what's in it: no empty space under short dialogs
            content.environment(\.modalMaxH, 640).padding(24)
                .presentationSizing(.form.fitted(horizontal: false, vertical: true)).presentationDragIndicator(.hidden)
        }
    }
    var isSettings: Bool {
        switch kind { case .settings, .newNotebook, .folder, .toolbar, .trash, .versions, .link, .snippet, .move, .moveMany, .place, .export: return true; default: return false }
    }

    @ViewBuilder var content: some View {
        switch kind {
        case .newNotebook(let p): NewNotebookDialog(parent: p)
        case .folder(let t, let p, let e): FolderDialog(type: t, parent: p, edit: e)
        case .link(let p): LinkDialog(parent: p)
        case .rename(let id): RenameDialog(id: id)
        case .move(let id): MoveDialog(ids: [id])
        case .delete(let id): DeleteDialog(ids: [id])
        case .moveMany(let l): MoveDialog(ids: l)
        case .deleteMany(let l): DeleteDialog(ids: l)
        case .trash: TrashSheet()
        case .versions(let id): VersionsSheet(id: id)
        case .place(let id): MoveDialog(ids: [id], placing: true)
        case .settings: SettingsDialog()
        case .notebookSettings(let id): NotebookSettingsDialog(id: id)
        case .export(let id, let p): ExportDialog(id: id, page: p)
        case .snippet(let e): SnippetDialog(existing: e)
        case .toolbar: RingEditor()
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
            Text(label).font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary)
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
            .fieldBG()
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
            Button("Cancel") { ui.modal = nil }.appButton()
            Button(ok, role: danger ? .destructive : nil) { action() }.appButton(prominent: true).tint(danger ? .red : nil).disabled(disabled)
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
                if let d = try? await p.loadTransferable(type: Data.self), let img = UIImage.downsampled(d), let n = Backgrounds.add(img) { paper = n; tick += 1 }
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
    var booklet = false                 // two pages of this size side by side (h is the whole booklet page's height)
    static let all: [PaperSize] = [
        PaperSize(id: "letter", name: "Letter", detail: "8.5 × 11 in", h: 1035),
        PaperSize(id: "a4", name: "A4", detail: "210 × 297 mm", h: 1131),
        PaperSize(id: "legal", name: "Legal", detail: "8.5 × 14 in", h: 1318),
        PaperSize(id: "a5", name: "A5", detail: "148 × 210 mm", h: 1135),
        PaperSize(id: "square", name: "Square", detail: "1 : 1", h: 800),
        PaperSize(id: "wide", name: "Widescreen", detail: "16 : 9, landscape", h: 450),
        PaperSize(id: "land", name: "Letter landscape", detail: "11 × 8.5 in", h: 618),
        PaperSize(id: "bk-letter", name: "Letter booklet", detail: "2 pages side by side", h: 1035 / 2, booklet: true),
        PaperSize(id: "bk-a4", name: "A4 booklet", detail: "2 pages side by side", h: 1131 / 2, booklet: true),
        PaperSize(id: "bk-a5", name: "A5 booklet", detail: "2 pages side by side", h: 1135 / 2, booklet: true)]
}

/// One layout for making things (notebook, folder, group): preview and name on top, then the choices; Cancel / Create in the bar.
struct CreateSheet<Preview: View, Content: View>: View {
    let title: String
    let action: String
    @Binding var name: String
    let placeholder: String
    var disabled = false
    let cancel: () -> Void
    let done: () -> Void
    @ViewBuilder let preview: Preview
    @ViewBuilder let content: Content
    @FocusState private var typing: Bool
    var body: some View {
        NavigationStack {
            Form {
                Section {
                    HStack(spacing: 18) {
                        preview.frame(width: 92, height: 116)
                        VStack(alignment: .leading, spacing: 6) {
                            Text("Name").font(.subheadline).foregroundStyle(.secondary)
                            TextField(placeholder, text: $name).font(.title3.weight(.semibold)).submitLabel(.done)
                                .focused($typing)
                                .onSubmit { if !disabled { done() } }
                        }
                    }
                    .padding(.vertical, 6)
                }
                content
            }
            .formStyle(.grouped)
            .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
            // the name is ready to type as soon as the sheet opens (after its animation, or the keyboard misses it)
            .onAppear { DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { typing = true } }
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                ToolbarItem(placement: .confirmationAction) { Button(action, action: done).appButton(prominent: true).disabled(disabled) }
            }
        }
    }
}

struct NewNotebookDialog: View {
    let parent: String?
    @EnvironmentObject var lib: Library
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @State private var name = ""
    @State private var paper = "eng"
    @State private var size = "letter"

    var sz: PaperSize { PaperSize.all.first { $0.id == size } ?? PaperSize.all[0] }

    var body: some View {
        CreateSheet(title: "New Notebook", action: "Create", name: $name, placeholder: "Untitled notebook", cancel: { ui.modal = nil }, done: create) {
            let r = CGFloat(sz.h) / Ink.PW
            PaperSwatch(kind: paper)
                .frame(width: r > 1.26 ? 116 / r : 92, height: r > 1.26 ? 116 : 92 * r)
                .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                .shadow(color: .black.opacity(0.3), radius: 6, y: 3)
                .animation(.snappy(duration: 0.2), value: size)
        } content: {
            Section("Paper") { PaperPicker(paper: $paper).padding(.vertical, 4) }
            Section {
                Picker("Page size", selection: $size) {
                    ForEach(PaperSize.all) { s in Text("\(s.name) · \(s.detail)").tag(s.id) }
                }
                .pickerStyle(.menu)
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
    @State private var picked: Set<String> = []

    /// What's already in this folder that could go into a new group.
    var candidates: [Item] {
        lib.items.values.filter { $0.parent == parent && $0.type != .folder && $0.type != .group }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }

    var body: some View {
        CreateSheet(title: edit != nil ? "Customize" : type == .group ? "New Group" : "New Folder", action: edit != nil ? "Done" : "Create",
                    name: $name, placeholder: type == .group ? "Untitled group" : "Untitled folder",
                    disabled: name.trimmingCharacters(in: .whitespaces).isEmpty, cancel: { ui.modal = nil }, done: save) {
            preview
        } content: {
            Section("Colour") {
                HStack(spacing: 0) {
                    ForEach(Folder.colors, id: \.0) { c in
                        Button { color = c.0 } label: { Swatch(hex: c.1, on: color == c.0).frame(maxWidth: .infinity) }.buttonStyle(.plain)
                    }
                }
            }
            Section("Symbol") {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 4), count: 9), spacing: 6) {
                    ForEach(Folder.symbols, id: \.self) { s in
                        Button { sym = s } label: {
                            Group { if s == "none" { Image(systemName: "nosign") } else { Ic(name: s, size: 18) } }
                                .frame(maxWidth: .infinity).frame(height: 40)
                                .foregroundStyle(sym == s ? Color.white : Color.primary)
                                .background(sym == s ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.tertiary), in: RoundedRectangle(cornerRadius: 10, style: .continuous))
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(.vertical, 4)
            }
            if type == .group && edit == nil && !candidates.isEmpty {
                Section {
                    ForEach(candidates) { it in
                        Button {
                            if picked.contains(it.id) { picked.remove(it.id) } else { picked.insert(it.id) }
                        } label: {
                            HStack(spacing: 12) {
                                Image(systemName: Icon.sf(it.type.rawValue)).frame(width: 24).foregroundStyle(.secondary)
                                Text(it.name).foregroundStyle(Color.primary)
                                Spacer()
                                Image(systemName: picked.contains(it.id) ? "checkmark.circle.fill" : "circle")
                                    .font(.title3).foregroundStyle(picked.contains(it.id) ? Color.accentColor : Color.secondary)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } header: { Text("Put in this group") } footer: { Text(picked.isEmpty ? "Nothing picked: the group starts with a blank notebook." : "\(picked.count) picked") }
            }
            Section("Paper for new notebooks") {
                Picker("Paper", selection: $choose) {
                    Text(parent != nil && lib.folderPaper(parent) != nil ? "Same as parent" : "Last used").tag("0")
                    Text("Choose").tag("1")
                }
                .pickerStyle(.segmented)
                if choose == "1" { PaperPicker(paper: $paper).padding(.vertical, 4) }
            }
        }
        .onAppear {
            if let e = edit, let it = lib.items[e] {
                name = it.name; color = it.color ?? (type == .group ? "" : "blue"); sym = it.symbol ?? "none"
                if let p = it.paper { choose = "1"; paper = p }
                if color.isEmpty { color = it.parent.flatMap { lib.items[$0]?.color } ?? "blue" }
            } else {
                name = ""
                if type == .group { picked = ui.groupPick; ui.groupPick = [] }
                color = type == .group ? (parent.flatMap { lib.items[$0]?.color } ?? "blue") : "blue"
                paper = lib.folderPaper(parent) ?? set.t.lastPaper
            }
        }
    }

    @ViewBuilder var preview: some View {
        if type == .group {
            let fake = Item(id: edit ?? "_new", type: .group, name: name, parent: parent, url: lib.root, created: Date(), modified: Date(), color: color, symbol: sym == "none" ? nil : sym)
            GroupArt(group: fake).scaleEffect(0.8)
        } else { FolderArt(color: color, symbol: sym).scaleEffect(0.8) }
    }

    func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        let nm = n.isEmpty ? (type == .group ? "Untitled group" : "Untitled folder") : n
        let m = FolderMeta(type: type == .group ? "group" : "folder", color: color, symbol: sym == "none" ? nil : sym, paper: choose == "1" ? paper : nil)
        if let e = edit {
            var id = e
            if let it = lib.items[e], nm != it.name, let nid = lib.rename(e, to: nm) { id = nid }
            lib.setMeta(id, m)
            ui.modal = nil
        } else {
            let id = lib.newFolder(nm, in: parent, meta: m)
            ui.modal = nil
            if type == .group {
                if picked.isEmpty { lib.newNotebook("My work", in: id, paper: nil) }
                else { for p in candidates.map(\.id) where picked.contains(p) { lib.move(p, to: id) } }
                ui.picked = []; ui.picking = false
                lib.openGroup(id)
            }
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

/// A standard form sheet: title, Cancel and the action in the bar, the fields in a grouped form.
struct FormSheet<Content: View>: View {
    let title: String
    let action: String
    var disabled = false
    let cancel: () -> Void
    let done: () -> Void
    @ViewBuilder let content: Content
    var body: some View {
        NavigationStack {
            Form { content }
                .formStyle(.grouped)
                .navigationTitle(title).navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Cancel", action: cancel) }
                    ToolbarItem(placement: .confirmationAction) { Button(action, action: done).appButton(prominent: true).disabled(disabled) }
                }
        }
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
        FormSheet(title: "Add Link", action: "Add", disabled: url.trimmingCharacters(in: .whitespaces).isEmpty, cancel: { ui.modal = nil }, done: add) {
            Section { TextField("https://", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled() } header: { Text("Web address") }
            Section { TextField("Name (optional)", text: $name); TextField("Note (optional)", text: $note, axis: .vertical).lineLimit(1...4) }
        }
    }
    func add() {
        var u = url.trimmingCharacters(in: .whitespaces); if !u.contains("://") { u = "https://" + u }
        let id = lib.newLink(name.isEmpty ? (URL(string: u)?.host() ?? "Link") : name, url: u, note: note.isEmpty ? nil : note, in: parent)
        ui.modal = nil
        if let p = parent.flatMap({ lib.items[$0] }), p.type == .group { lib.addTab(id) }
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
    let ids: [String]
    var placing = false                   // just imported: pick its folder, then open it
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @State private var target: String? = nil
    @State private var chosen = false
    var body: some View {
        let first = lib.items[ids.first ?? ""]
        let inside: (String) -> Bool = { t in ids.contains { t == $0 || t.hasPrefix($0 + "/") } }
        let targets: [Item?] = [nil] + lib.items.values.filter { ($0.type == .folder || $0.type == .group) && !inside($0.id) }.sorted { $0.id.localizedStandardCompare($1.id) == .orderedAscending }
        let hint: Item? = {
            guard ids.count == 1, let a = AICache.shared.info[ids[0]] else { return nil }
            let words = Set(Words.split(([a.title] + a.tags).joined(separator: " ")).filter { $0.count >= 3 })
            return targets.compactMap { $0 }.first { f in !Set(Words.split(f.name)).isDisjoint(with: words) && f.id != first?.parent }
        }()
        NavigationStack {
            List {
                if let h = hint {
                    Section("Suggested") {
                        Button { target = h.id; chosen = true } label: {
                            HStack { Label(h.name, systemImage: "sparkles").foregroundStyle(Color.primary); Spacer()
                                if chosen && target == h.id { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor) } }
                        }
                    }
                }
                ForEach(targets.indices, id: \.self) { i in
                    let t = targets[i]
                    let depth = t.map { $0.id.split(separator: "/").count } ?? 0
                    Button { target = t?.id; chosen = true } label: {
                        HStack(spacing: 12) {
                            Ic(name: t?.type == .group ? "group" : t == nil ? "library" : "folder", size: 20)
                                .foregroundStyle(Color(hex: t?.type == .group ? lib.groupColor(t) : t == nil ? "#8e8e93" : Folder.hex(t?.color)))
                            Text(t?.name ?? "Library").foregroundStyle(Color.primary)
                            Spacer()
                            if chosen && target == t?.id { Image(systemName: "checkmark").fontWeight(.semibold).foregroundStyle(Color.accentColor) }
                        }
                        .padding(.leading, CGFloat(depth) * 20)
                    }
                }
            }
            .navigationTitle(placing ? "Choose a Folder" : ids.count == 1 ? "Move “\(first?.name ?? "")”" : "Move \(ids.count) Items")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) {
                    Button(placing ? "Keep Here" : "Cancel") { ui.modal = nil; if placing, let i = ids.first { lib.openDoc(i) } }
                }
                ToolbarItem(placement: .confirmationAction) {
                    Button(placing ? "Move and Open" : "Move") { go() }.appButton(prominent: true).disabled(!chosen)
                }
            }
        }
        .onAppear { if ids.count == 1 { target = first?.parent } }
    }
    func go() {
        let name = lib.items[ids.first ?? ""]?.name
        for id in ids { lib.move(id, to: target) }
        ui.picked = []; ui.picking = false; ui.modal = nil
        if placing, let n = (lib.items.values.first { $0.parent == target && $0.name == name }) { lib.openDoc(n.id) }
    }
}

struct DeleteDialog: View {
    let ids: [String]
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    var body: some View {
        let it = lib.items[ids.first ?? ""]
        let n = lib.items.keys.filter { k in ids.contains { k.hasPrefix($0 + "/") } }.count
        VStack(alignment: .leading, spacing: 6) {
            DialogTitle(s: ids.count == 1 ? "Delete “\(it?.name ?? "")”?" : "Delete \(ids.count) items?")
            if n > 0 { Text("Includes \(plural(n, "item")) inside.").foregroundStyle(Color.secondary) }
            Text("You can bring it back from Recently Deleted for 30 days.").foregroundStyle(Color.secondary)
            DialogActions(ok: "Delete", danger: true) {
                for id in ids { lib.trash(id) }
                ui.picked = []; ui.picking = false; ui.modal = nil
            }
        }
    }
}

/// Recently Deleted: bring things back, or delete them for good.
struct TrashSheet: View {
    @EnvironmentObject var lib: Library
    @EnvironmentObject var ui: UIState
    @State private var tick = 0
    @State private var confirmAll = false
    var body: some View {
        let l = lib.trashed()
        NavigationStack {
            List {
                if l.isEmpty {
                    ContentUnavailableView("Nothing here", systemImage: "trash", description: Text("Deleted items stay here for 30 days."))
                }
                ForEach(l) { t in
                    HStack(spacing: 12) {
                        Ic(name: t.kind, size: 20).frame(width: 30).foregroundStyle(.secondary)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(t.name).font(.body.weight(.semibold))
                            Text("\(t.parent.flatMap { lib.items[$0]?.name } ?? "Library") · deleted \(t.deleted.formatted(.relative(presentation: .named)))")
                                .font(.subheadline).foregroundStyle(.secondary)
                        }
                        Spacer()
                        Button("Restore") { lib.restore(t); tick += 1 }.appButton()
                    }
                    .swipeActions(edge: .trailing) {
                        Button("Delete", role: .destructive) { lib.purge(t); tick += 1 }
                    }
                    .swipeActions(edge: .leading) {
                        Button("Restore") { lib.restore(t); tick += 1 }.tint(.accentColor)
                    }
                }
            }
            .id(tick)
            .navigationTitle("Recently Deleted").navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Delete All", role: .destructive) { confirmAll = true }.disabled(l.isEmpty) }
                ToolbarItem(placement: .confirmationAction) { Button("Done") { ui.modal = nil }.appButton(prominent: true) }
            }
            .confirmationDialog("Delete everything here for good?", isPresented: $confirmAll, titleVisibility: .visible) {
                Button("Delete All", role: .destructive) { lib.emptyTrash(); tick += 1 }
            }
        }
    }
}

/// Name a snippet and pick (or type) its collection.
struct SnippetDialog: View {
    let existing: String?
    @EnvironmentObject var ui: UIState
    @ObservedObject var store = SnippetStore.shared
    @State private var name = "Snippet"
    @State private var coll = "General"
    @State private var newColl = ""
    var body: some View {
        FormSheet(title: existing == nil ? "Save Snippet" : "Edit Snippet", action: "Save", disabled: name.trimmingCharacters(in: .whitespaces).isEmpty,
                  cancel: { ui.pendingClip = nil; ui.modal = nil }, done: save) {
            Section("Name") { TextField("Snippet", text: $name) }
            Section("Collection") {
                ForEach(store.collections.isEmpty ? ["General"] : store.collections, id: \.self) { c in
                    Button { coll = c; newColl = "" } label: {
                        HStack { Text(c).foregroundStyle(Color.primary); Spacer(); if coll == c && newColl.isEmpty { Image(systemName: "checkmark").foregroundStyle(Color.accentColor) } }
                    }
                }
                TextField("New collection", text: $newColl)
            }
        }
        .onAppear {
            if let e = existing, let s = store.all.first(where: { $0.id == e }) { name = s.name; coll = s.coll }
            else { coll = store.collections.first ?? "General" }
        }
    }
    func save() {
        let n = name.trimmingCharacters(in: .whitespaces)
        let nc = newColl.trimmingCharacters(in: .whitespaces)
        let g = !nc.isEmpty ? nc : (coll.trimmingCharacters(in: .whitespaces).isEmpty ? "General" : coll)
        if let e = existing { store.rename(e, name: n, coll: g) } else if let c = ui.pendingClip { store.save(c, name: n, coll: g) }
        ui.pendingClip = nil; ui.modal = nil; ui.say("Saved to \(g)")
    }
}

/// One toolbar's buttons, opened from its badge while arranging: drag to reorder, − to remove, move a button to
/// another toolbar, add what isn't on any toolbar yet, or delete the whole toolbar.
struct ToolbarEditor: View {
    let barID: String
    var done: () -> Void = {}
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    var bars: [Toolbar] { self.set.t.barList }
    var index: Int? { bars.firstIndex { $0.id == barID } }
    var items: [String] { index.map { bars[$0].items } ?? [] }
    func name(_ i: Int) -> String { "Toolbar \(i + 1)" }
    func write(_ f: (inout [Toolbar]) -> Void) { var l = bars; f(&l); set.t.toolbars = l }
    var body: some View {
        NavigationStack {
            List {
                Section {
                    ForEach(items, id: \.self) { k in row(k) }
                        .onMove { f, t in write { l in if let i = l.firstIndex(where: { $0.id == barID }) { l[i].items.move(fromOffsets: f, toOffset: t) } } }
                        .onDelete { idx in
                            write { l in if let i = l.firstIndex(where: { $0.id == barID }) {
                                let gone = idx.map { l[i].items[$0] }
                                l[i].items.remove(atOffsets: idx)
                                // More holds the menus nothing else reaches: it moves to another toolbar instead of going away
                                if gone.contains("more"), let j = l.indices.first(where: { $0 != i }) { l[j].items.append("more") }
                                else if gone.contains("more") { l[i].items.append("more") }
                            } }
                        }
                    if items.isEmpty { Text("Empty — add buttons below").foregroundStyle(.secondary) }
                } header: { Text(index.map(name) ?? "Toolbar") }
                let free = RailItem.all.filter { it in !bars.contains { $0.items.contains(it.0) } }
                if !free.isEmpty {
                    Section("Add") {
                        ForEach(free, id: \.0) { k, l, _ in
                            Button { write { l in if let i = l.firstIndex(where: { $0.id == barID }) { l[i].items.append(k) } } } label: {
                                HStack(spacing: 12) {
                                    Image(systemName: "plus.circle.fill").foregroundStyle(.green).font(.title3)
                                    icon(k); Text(l).foregroundStyle(Color.primary)
                                }
                            }
                        }
                    }
                }
                if bars.count > 1 {
                    Section {
                        Button("Delete this toolbar", role: .destructive) {
                            write { l in
                                guard let i = l.firstIndex(where: { $0.id == barID }) else { return }
                                let keep = l[i].items.filter { $0 == "more" }      // More can't go away
                                l.remove(at: i)
                                if !keep.isEmpty, !l.isEmpty { l[l.count - 1].items += keep }
                            }
                            set.t.bars[barID] = nil; set.t.bars["split:" + barID] = nil
                            done()
                        }
                    } footer: { Text("Its buttons go back to Add.") }
                }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Toolbar").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done", action: done) } }
        }
        .frame(width: 340, height: 520)
    }
    func row(_ k: String) -> some View {
        HStack(spacing: 12) {
            icon(k); Text(RailItem.label(k))
            Spacer()
            if bars.count > 1 {
                Menu {
                    ForEach(Array(bars.enumerated()), id: \.element.id) { j, b in
                        if b.id != barID {
                            Button(name(j)) {
                                write { l in
                                    guard let i = l.firstIndex(where: { $0.id == barID }), let t = l.firstIndex(where: { $0.id == b.id }) else { return }
                                    l[i].items.removeAll { $0 == k }; l[t].items.append(k)
                                }
                            }
                        }
                    }
                } label: { Image(systemName: "arrow.right.square").foregroundStyle(Color.accentColor) }
                .accessibilityLabel("Move to another toolbar")
            }
        }
        .deleteDisabled(false)
    }
    @ViewBuilder func icon(_ k: String) -> some View {
        if ["timer", "addpage", "peek", "export", "addons", "ai", "presets"].contains(k) { Image(systemName: RailItem.icon(k)).frame(width: 26) }
        else { Ic(name: RailItem.icon(k), size: 19).frame(width: 26) }
    }
}

/// The Pencil ring: what's in it and in what order (squeeze, or double-tap if you set it in Gestures).
struct ToolbarCustomizer: View {
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    var body: some View {
        NavigationStack {
            List {
                Section {
                    let q = set.t.quickList
                    ForEach(Array(q.enumerated()), id: \.offset) { _, k in Text(QuickItem.label(k)) }
                        .onMove { f, t in var x = q; x.move(fromOffsets: f, toOffset: t); set.t.quickItems = x }
                        .onDelete { idx in var x = q; for i in idx.sorted(by: >) { x.remove(at: i) }; set.t.quickItems = x }
                    Menu {
                        let have = Set(q)
                        Section("Tools and actions") { ForEach(QuickItem.basics.filter { !have.contains($0.0) }, id: \.0) { k, l in Button(l) { set.t.quickItems = q + [k] } } }
                        Section("Pen presets") { ForEach(Array(set.t.presets.pen.indices), id: \.self) { i in if !have.contains("pp\(i)") { Button(QuickItem.label("pp\(i)")) { set.t.quickItems = q + ["pp\(i)"] } } } }
                        Section("Highlighter presets") { ForEach(Array(set.t.presets.hl.indices), id: \.self) { i in if !have.contains("hp\(i)") { Button(QuickItem.label("hp\(i)")) { set.t.quickItems = q + ["hp\(i)"] } } } }
                        ForEach(Addons.shared.list.filter { $0.on && !($0.buttons ?? []).isEmpty }) { a in
                            Section(a.name) { ForEach(a.buttons ?? [], id: \.function) { b in if !have.contains("addon:\(a.id):\(b.function)") { Button(b.name) { set.t.quickItems = q + ["addon:\(a.id):\(b.function)"] } } } }
                        }
                    } label: { Label("Add to the ring", systemImage: "plus.circle.fill") }
                    Button("Reset the ring") { set.t.quickItems = nil }
                } footer: { Text("Squeeze (or double-tap, if you set it in Gestures) to open it around the pencil tip.") }
                Section { Button("Reset toolbars to default", role: .destructive) { set.t.toolbars = nil; set.t.railItems = nil; set.t.bars = [:] } }
            }
            .environment(\.editMode, .constant(.active))
            .navigationTitle("Pencil ring").navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("Done") { ui.modal = nil }.appButton(prominent: true) } }
        }
    }
}
