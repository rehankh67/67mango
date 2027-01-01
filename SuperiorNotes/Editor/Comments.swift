import SwiftUI

/// The comment popover: type or handwrite (prototype `.cmpop`).
struct CommentPop: View {
    @ObservedObject var ed: EditorController
    let id: String
    @Environment(\.pal) var pal
    @State private var c: Comment?
    @State private var mode = "type"
    @State private var live: Stroke?

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let cm = c {
                HStack(spacing: 8) {
                    // delete sits on the far left, well away from close
                    Button(role: .destructive) { c = nil; ed.cmDelete(id) } label: { Image(systemName: "trash").font(.system(size: 15)).frame(width: 40, height: 40).contentShape(Rectangle()) }
                        .buttonStyle(.plain).foregroundStyle(.red.opacity(0.85)).accessibilityLabel("Delete comment")
                    Text("Page \(cm.page + 1) · \(cm.created.formatted(.dateTime.month(.abbreviated).day()))").font(.system(size: 13, weight: .medium)).foregroundStyle(.secondary)
                    Spacer()
                    Button { save(); ed.cmClose(id) } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).frame(width: 40, height: 40).contentShape(Rectangle()) }
                        .buttonStyle(.bordered).buttonBorderShape(.circle).accessibilityLabel("Close comment")
                }
                Picker("Mode", selection: $mode) {
                    Label("Type", systemImage: "keyboard").tag("type")
                    Label("Write", systemImage: "pencil.tip").tag("write")
                }
                .pickerStyle(.segmented).labelStyle(.titleAndIcon)
                if mode == "type" {
                    TextEditor(text: Binding(get: { c?.text ?? "" }, set: { c?.text = $0 }))   // saved when the card closes
                        .font(.system(size: 15)).scrollContentBackground(.hidden).frame(height: 96)
                        .padding(6).fieldBG()
                        .overlay(alignment: .topLeading) {
                            if (c?.text ?? "").isEmpty { Text("Add a comment").font(.system(size: 15)).foregroundStyle(.tertiary).padding(.horizontal, 11).padding(.vertical, 14).allowsHitTesting(false) }
                        }
                } else {
                    ZStack(alignment: .bottomTrailing) {
                        Canvas { ctx, size in
                            ctx.withCGContext { cg in
                                for s in (c?.ink ?? []) + (live.map { [$0] } ?? []) { StrokeDraw.draw(s, ctx: cg, k: 2) }
                            }
                        }
                        .frame(width: 268, height: 150)
                        .background(Color.white, in: RoundedRectangle(cornerRadius: UIK.field, style: .continuous))   // paper: the sketch ink is dark
                        .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                            if live == nil { var s = Stroke(); s.color = "#1d1d1f"; s.w = 2; live = s }
                            live?.pts += [Double(v.location.x), Double(v.location.y), 0.5]
                        }.onEnded { _ in
                            if let s = live { c?.ink.append(s); live = nil; save() }
                        })
                        Button("Clear") { c?.ink = []; save() }.font(.system(size: 12, weight: .semibold)).foregroundStyle(Color(hex: "#3a3a3c"))
                            .padding(.horizontal, 9).padding(.vertical, 4).background(Color.black.opacity(0.08), in: RoundedRectangle(cornerRadius: 7)).padding(6)
                    }
                }
            }
        }
        .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 14)
        .frame(width: 300)
        .glassRect(UIK.panel)
        .onAppear {
            c = ed.nb.comments.first { $0.id == id }
            if let cm = c, !cm.ink.isEmpty, cm.text.isEmpty { mode = "write" }
        }
        .onDisappear { save() }
        .onChange(of: mode) { save() }
    }
    func save() {
        guard let cm = c, let old = ed.nb.comments.first(where: { $0.id == cm.id }), old != cm else { return }
        ed.cmUpdate(cm)
    }
}
