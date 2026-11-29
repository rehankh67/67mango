import SwiftUI
import PencilKit

struct EditorView: View {
    @StateObject private var model: EditorModel
    @EnvironmentObject var store: LibraryStore
    @EnvironmentObject var settings: AppSettings
    @Environment(\.dismiss) private var dismiss
    @State private var showTutor = false
    @State private var showPages = false
    @State private var shareItems: ShareItems?
    @State private var renaming = false
    @State private var newName = ""

    init(doc: NotebookDocument) { _model = StateObject(wrappedValue: EditorModel(doc: doc)) }

    var body: some View {
        NavigationStack {
            CanvasRepresentable(model: model)
                .ignoresSafeArea(edges: [.bottom, .horizontal])
                .overlay(alignment: .bottom) { pageIndicator }
                .navigationTitle(model.title)
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { toolbar }
                .inspector(isPresented: $showTutor) {
                    TutorPanel(model: model)
                        .inspectorColumnWidth(min: 320, ideal: 380, max: 520)
                }
                .sheet(isPresented: $showPages) { PagesSheet(model: model, share: { shareItems = $0 }) }
                .sheet(item: $model.openComment, onDismiss: nil) { c in
                    CommentSheet(comment: c, onSave: { model.saveComment($0) }, onDelete: { model.deleteComment(c.id) }, onClose: { model.dropEmptyComment(c.id) })
                        .presentationDetents([.medium, .large])
                }
                .sheet(item: $shareItems) { ActivityView(items: $0.items).ignoresSafeArea() }
                .alert("Rename", isPresented: $renaming) {
                    TextField("Name", text: $newName)
                    Button("Cancel", role: .cancel) {}
                    Button("Rename") { model.rename(newName, store: store) }
                }
                .alert("Claude", isPresented: Binding(get: { model.tutorError != nil && !showTutor }, set: { if !$0 { model.tutorError = nil } })) {
                    Button("OK", role: .cancel) {}
                } message: { Text(model.tutorError ?? "") }
        }
        .onDisappear { model.close() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in
            if let h = model.host { model.doc.drawing = h.canvas.drawing }
            model.dirty = true; model.saveNow()
        }
    }

    private var pageIndicator: some View {
        HStack(spacing: 14) {
            Button { model.go(to: max(0, model.pageIndex - 1)) } label: { Image(systemName: "chevron.up") }
            Button { showPages = true } label: {
                Text("\(model.pageIndex + 1) / \(model.pageCount)").monospacedDigit().font(.subheadline.weight(.semibold))
            }
            Button { model.go(to: min(model.pageCount - 1, model.pageIndex + 1)) } label: { Image(systemName: "chevron.down") }
            Divider().frame(height: 18)
            Button { model.addPage(after: model.pageIndex) } label: { Image(systemName: "plus") }
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 18).padding(.vertical, 10)
        .glassEffect(.regular.interactive(), in: .capsule)
        .padding(.bottom, 92)
        .id(model.revision)
    }

    @ToolbarContentBuilder
    private var toolbar: some ToolbarContent {
        ToolbarItem(placement: .topBarLeading) {
            Button { dismiss() } label: { Image(systemName: "chevron.backward") }
        }
        ToolbarItem(placement: .principal) {
            Menu {
                Button("Rename", systemImage: "pencil") { newName = model.title; renaming = true }
                Button("Name with Claude", systemImage: "sparkles") { Task { await model.nameWithClaude(store: store) } }
            } label: {
                HStack(spacing: 4) { Text(model.title).font(.headline).lineLimit(1); Image(systemName: "chevron.down").font(.caption2.weight(.bold)) }
            }
            .buttonStyle(.plain)
        }
        ToolbarItemGroup(placement: .topBarTrailing) {
            Button { showPages = true } label: { Image(systemName: "square.grid.2x2") }
            pageMenu
            exportMenu
            Button { showTutor.toggle() } label: { Image(systemName: "sparkles") }
                .tint(showTutor ? .accentColor : nil)
        }
    }

    private var pageMenu: some View {
        Menu {
            Button("Add page after this", systemImage: "plus.rectangle.portrait") { model.addPage(after: model.pageIndex) }
            Button("Duplicate page", systemImage: "plus.square.on.square") { model.duplicatePage(model.pageIndex) }
            Menu("Paper for this page", systemImage: "doc.richtext") {
                ForEach(PaperKind.allCases) { k in Button(k.title) { model.setPaper(k, page: model.pageIndex) } }
            }
            Menu("Paper for all pages", systemImage: "doc.on.doc") {
                ForEach(PaperKind.allCases) { k in Button(k.title) { model.setPaper(k, page: nil) } }
            }
            Divider()
            Toggle(isOn: $settings.fingerDraws) { Label("Draw with finger", systemImage: "hand.draw") }
            Toggle(isOn: $settings.showTutorMarks) { Label("Show Claude marks", systemImage: "circle.dashed") }
            Divider()
            Button("Delete page", systemImage: "trash", role: .destructive) { model.deletePage(model.pageIndex) }
                .disabled(model.pageCount < 2)
        } label: { Image(systemName: "doc.badge.ellipsis") }
    }

    private var exportMenu: some View {
        Menu {
            Button("Share PDF", systemImage: "square.and.arrow.up") {
                if let h = model.host { model.doc.drawing = h.canvas.drawing }
                shareItems = ShareItems(items: [Exporter.writeTemp(model.doc)])
            }
            Button("Share this page as image", systemImage: "photo") {
                if let h = model.host { model.doc.drawing = h.canvas.drawing }
                let f = model.doc.frames[model.pageIndex]
                shareItems = ShareItems(items: [model.doc.renderPage(f, width: 2400)])
            }
            Divider()
            Button("Print this page", systemImage: "printer") {
                if let h = model.host { model.doc.drawing = h.canvas.drawing }
                Exporter.print(model.doc, pages: [model.pageIndex])
            }
            Button("Print all", systemImage: "printer.fill") {
                if let h = model.host { model.doc.drawing = h.canvas.drawing }
                Exporter.print(model.doc)
            }
        } label: { Image(systemName: "square.and.arrow.up") }
    }
}

struct ShareItems: Identifiable { let id = UUID(); let items: [Any] }

struct ActivityView: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController { UIActivityViewController(activityItems: items, applicationActivities: nil) }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}

// MARK: pages grid
struct PagesSheet: View {
    @ObservedObject var model: EditorModel
    var share: (ShareItems) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var selecting = false
    @State private var picked: Set<Int> = []

    var body: some View {
        NavigationStack {
            ScrollView {
                LazyVGrid(columns: [GridItem(.adaptive(minimum: 150), spacing: 18)], spacing: 22) {
                    ForEach(Array(model.doc.frames.enumerated()), id: \.element.info.id) { i, f in
                        PageThumb(model: model, frame: f, index: i, picked: picked.contains(i), selecting: selecting)
                            .onTapGesture {
                                if selecting { if picked.contains(i) { picked.remove(i) } else { picked.insert(i) } }
                                else { model.go(to: i); dismiss() }
                            }
                            .contextMenu {
                                Button("Add page after", systemImage: "plus") { model.addPage(after: i) }
                                Button("Duplicate", systemImage: "plus.square.on.square") { model.duplicatePage(i) }
                                Menu("Paper", systemImage: "doc.richtext") { ForEach(PaperKind.allCases) { k in Button(k.title) { model.setPaper(k, page: i) } } }
                                Button("Print", systemImage: "printer") { Exporter.print(model.doc, pages: [i]) }
                                Button("Delete", systemImage: "trash", role: .destructive) { model.deletePage(i) }.disabled(model.pageCount < 2)
                            }
                    }
                }
                .padding(20)
                .id(model.revision)
            }
            .navigationTitle("Pages")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(selecting ? "Done" : "Select") { selecting.toggle(); picked = [] }
                }
                if selecting {
                    ToolbarItemGroup(placement: .topBarTrailing) {
                        Button("All") { picked = Set(model.doc.frames.indices) }
                        Button { Exporter.print(model.doc, pages: picked.sorted()) } label: { Image(systemName: "printer") }.disabled(picked.isEmpty)
                        Button { share(ShareItems(items: [Exporter.writeTemp(model.doc, pages: picked.sorted())])); dismiss() } label: { Image(systemName: "square.and.arrow.up") }.disabled(picked.isEmpty)
                    }
                } else {
                    ToolbarItem(placement: .topBarTrailing) { Button("Done") { dismiss() } }
                }
            }
        }
    }
}

struct PageThumb: View {
    let model: EditorModel
    let frame: PageFrame
    let index: Int
    let picked: Bool
    let selecting: Bool
    @State private var img: UIImage?

    var body: some View {
        VStack(spacing: 6) {
            ZStack(alignment: .topTrailing) {
                Group {
                    if let img { Image(uiImage: img).resizable().scaledToFit() } else { Color.white.aspectRatio(DocGeometry.width / frame.rect.height, contentMode: .fit) }
                }
                .clipShape(RoundedRectangle(cornerRadius: 6))
                .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
                .overlay(RoundedRectangle(cornerRadius: 6).stroke(index == model.pageIndex || picked ? Color.accentColor : .clear, lineWidth: 3))
                if selecting {
                    Image(systemName: picked ? "checkmark.circle.fill" : "circle").font(.title2).foregroundStyle(picked ? Color.accentColor : .secondary).padding(6)
                }
            }
            Text("\(index + 1)").font(.caption.weight(.semibold)).foregroundStyle(.secondary)
        }
        .task(id: model.revision) {
            if let h = model.host { model.doc.drawing = h.canvas.drawing }
            img = model.doc.renderPage(frame, width: 300)
        }
    }
}

// MARK: comments
struct CommentSheet: View {
    @State var comment: NoteComment
    var onSave: (NoteComment) -> Void
    var onDelete: () -> Void
    var onClose: () -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var mode = 0
    @State private var ink = PKDrawing()

    var body: some View {
        NavigationStack {
            VStack(spacing: 12) {
                Picker("", selection: $mode) { Text("Type").tag(0); Text("Write").tag(1) }
                    .pickerStyle(.segmented).frame(maxWidth: 260)
                if mode == 0 {
                    TextEditor(text: $comment.text)
                        .font(.body)
                        .scrollContentBackground(.hidden)
                        .padding(10)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color(uiColor: .secondarySystemBackground)))
                } else {
                    InkPad(drawing: $ink)
                        .background(RoundedRectangle(cornerRadius: 14).fill(Color.white))
                        .clipShape(RoundedRectangle(cornerRadius: 14))
                }
                HStack(spacing: 10) {
                    ForEach(CommentPalette.names, id: \.self) { n in
                        Circle().fill(Color(uiColor: CommentPalette.ui(n))).frame(width: 26, height: 26)
                            .overlay(Circle().stroke(Color.primary, lineWidth: comment.color == n ? 2.5 : 0).padding(-3))
                            .onTapGesture { comment.color = n }
                    }
                    Spacer()
                }
            }
            .padding(16)
            .navigationTitle("Comment")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarLeading) {
                    Button(role: .destructive) { onDelete(); dismiss() } label: { Image(systemName: "trash") }
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button("Done") { save(); dismiss() }.buttonStyle(.glassProminent)
                }
            }
        }
        .onAppear {
            if let d = comment.ink, let dr = try? PKDrawing(data: d) { ink = dr }
            if !ink.strokes.isEmpty && comment.text.isEmpty { mode = 1 }
        }
        .onDisappear { save(); onClose() }
    }

    private func save() {
        comment.ink = ink.strokes.isEmpty ? nil : ink.dataRepresentation()
        onSave(comment)
    }
}

struct InkPad: UIViewRepresentable {
    @Binding var drawing: PKDrawing
    func makeCoordinator() -> Coord { Coord(self) }
    func makeUIView(context: Context) -> PKCanvasView {
        let c = PKCanvasView()
        c.drawing = drawing
        c.backgroundColor = .clear
        c.overrideUserInterfaceStyle = .light
        c.drawingPolicy = .anyInput
        c.tool = PKInkingTool(.pen, color: .black, width: 3)
        c.delegate = context.coordinator
        return c
    }
    func updateUIView(_ v: PKCanvasView, context: Context) {}
    final class Coord: NSObject, PKCanvasViewDelegate {
        let parent: InkPad
        init(_ p: InkPad) { parent = p }
        func canvasViewDrawingDidChange(_ c: PKCanvasView) { parent.drawing = c.drawing }
    }
}
