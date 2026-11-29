import SwiftUI

struct PaperSwatch: View {
    let kind: PaperKind
    let selected: Bool
    var body: some View {
        VStack(spacing: 6) {
            Image(uiImage: PaperSwatch.image(kind)).resizable().scaledToFit()
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(selected ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: selected ? 3 : 1))
                .frame(height: 110)
            Text(kind.title).font(.caption.weight(selected ? .semibold : .regular))
        }
    }
    static var cache: [PaperKind: UIImage] = [:]
    static func image(_ k: PaperKind) -> UIImage {
        if let i = cache[k] { return i }
        let s: CGFloat = 0.22
        let size = CGSize(width: DocGeometry.width * s, height: DocGeometry.letterHeight * s)
        let img = UIGraphicsImageRenderer(size: size).image { rc in
            rc.cgContext.scaleBy(x: s, y: s)
            PaperRenderer.draw(k, in: CGRect(x: 0, y: 0, width: DocGeometry.width, height: DocGeometry.letterHeight), ctx: rc.cgContext)
        }
        cache[k] = img
        return img
    }
}

struct PaperPicker: View {
    @Binding var paper: PaperKind
    var body: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 14) {
                ForEach(PaperKind.allCases) { k in
                    PaperSwatch(kind: k, selected: paper == k).onTapGesture { paper = k }
                }
            }
            .padding(.vertical, 6)
        }
    }
}

struct NewNotebookSheet: View {
    let dir: URL
    let open: (URL) -> Void
    @EnvironmentObject var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var paper: PaperKind = .engineering

    var body: some View {
        NavigationStack {
            Form {
                TextField("Untitled", text: $name)
                Section("Paper") { PaperPicker(paper: $paper) }
            }
            .navigationTitle("New notebook")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Create") {
                        let n = name.trimmingCharacters(in: .whitespaces).isEmpty ? "Untitled" : name
                        if let u = store.createNotebook(n, in: dir, paper: paper) { dismiss(); DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { open(u) } }
                    }
                    .buttonStyle(.glassProminent)
                }
            }
        }
        .onAppear { paper = store.defaultPaper(in: dir) }
        .presentationDetents([.medium])
    }
}

struct FolderSheet: View {
    let dir: URL
    let existing: LibraryItem?
    let startAsGroup: Bool
    @EnvironmentObject var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var meta = FolderMeta()
    @State private var usePaper = false
    @State private var paper: PaperKind = .engineering

    var body: some View {
        NavigationStack {
            Form {
                TextField(startAsGroup ? "Group name" : "Folder name", text: $name)
                Section("Color") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 10), spacing: 10) {
                        ForEach(FolderPalette.names, id: \.self) { c in
                            Circle().fill(FolderPalette.color(c)).frame(width: 30, height: 30)
                                .overlay(Circle().stroke(Color.primary, lineWidth: meta.color == c ? 2.5 : 0).padding(-4))
                                .onTapGesture { meta.color = c }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section("Symbol") {
                    LazyVGrid(columns: Array(repeating: GridItem(.flexible()), count: 8), spacing: 12) {
                        ForEach(FolderPalette.symbols, id: \.self) { s in
                            Image(systemName: s.isEmpty ? (meta.isGroup ? "square.stack.3d.up.fill" : "folder.fill") : s)
                                .font(.title3)
                                .foregroundStyle((meta.symbol ?? "") == s ? Color.white : FolderPalette.color(meta.color))
                                .frame(width: 38, height: 38)
                                .background(Circle().fill((meta.symbol ?? "") == s ? FolderPalette.color(meta.color) : Color.clear))
                                .onTapGesture { meta.symbol = s.isEmpty ? nil : s }
                        }
                    }
                    .padding(.vertical, 4)
                }
                Section {
                    Toggle("Group", isOn: $meta.isGroup)
                    Toggle("Default paper", isOn: $usePaper)
                    if usePaper { PaperPicker(paper: $paper) }
                }
            }
            .navigationTitle(existing == nil ? (startAsGroup ? "New group" : "New folder") : "Customize")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button(existing == nil ? "Create" : "Save") { save() }.buttonStyle(.glassProminent)
                }
            }
        }
        .onAppear {
            if let e = existing {
                name = e.name
                meta = store.folderMeta(e.url)
                if let p = meta.paper { usePaper = true; paper = p }
            } else {
                meta.isGroup = startAsGroup
                paper = store.defaultPaper(in: dir)
            }
        }
    }

    private func save() {
        var m = meta
        m.paper = usePaper ? paper : nil
        let n = name.trimmingCharacters(in: .whitespaces)
        if let e = existing {
            var url = e.url
            if !n.isEmpty, n != e.name, let u = store.rename(e, to: n) { url = u }
            store.setFolderMeta(m, for: url)
        } else {
            store.createFolder(n.isEmpty ? (m.isGroup ? "New group" : "New folder") : n, in: dir, meta: m)
        }
        dismiss()
    }
}

struct NewLinkSheet: View {
    let dir: URL
    @EnvironmentObject var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var name = ""
    @State private var url = ""
    @State private var note = ""
    var body: some View {
        NavigationStack {
            Form {
                TextField("Name", text: $name)
                TextField("https://", text: $url).keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                TextField("Note", text: $note, axis: .vertical)
            }
            .navigationTitle("New link")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("Add") {
                        var u = url.trimmingCharacters(in: .whitespaces)
                        if !u.contains("://") { u = "https://" + u }
                        store.createLink(name.isEmpty ? (URL(string: u)?.host ?? "Link") : name, url: u, note: note.isEmpty ? nil : note, in: dir)
                        dismiss()
                    }
                    .disabled(url.isEmpty)
                    .buttonStyle(.glassProminent)
                }
            }
        }
        .presentationDetents([.medium])
    }
}

struct MoveSheet: View {
    let item: LibraryItem
    @EnvironmentObject var store: LibraryStore
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List(store.allFolders().filter { !$0.path.hasPrefix(item.url.path) }, id: \.self) { f in
                Button {
                    store.move(item.url, to: f)
                    if item.kind == .notebook {
                        let pdf = item.url.deletingPathExtension().appendingPathExtension("pdf")
                        if FileManager.default.fileExists(atPath: pdf.path) { store.move(pdf, to: f) }
                    }
                    dismiss()
                } label: {
                    let depth = f.pathComponents.count - store.root.pathComponents.count
                    Label(f.standardizedFileURL == store.root.standardizedFileURL ? "All notes" : f.lastPathComponent, systemImage: "folder")
                        .padding(.leading, CGFloat(max(0, depth)) * 16)
                }
                .disabled(f.standardizedFileURL == item.url.deletingLastPathComponent().standardizedFileURL)
            }
            .navigationTitle("Move \(item.name)")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Cancel") { dismiss() } } }
        }
    }
}
