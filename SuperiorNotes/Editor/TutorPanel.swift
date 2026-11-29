import SwiftUI

struct TutorPanel: View {
    @ObservedObject var model: EditorModel
    @State private var text = ""
    @FocusState private var focused: Bool

    var body: some View {
        VStack(spacing: 0) {
            GlassEffectContainer(spacing: 8) {
                LazyVGrid(columns: [GridItem(.flexible()), GridItem(.flexible())], spacing: 8) {
                    ForEach(Claude.modes, id: \.0) { m in
                        Button { Task { await model.askClaude("", mode: m.0) } } label: {
                            Label(m.1, systemImage: icon(m.0)).font(.subheadline.weight(.medium)).frame(maxWidth: .infinity)
                        }
                        .buttonStyle(.glass)
                        .disabled(model.busy)
                    }
                }
            }
            .padding(14)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(model.doc.meta.tutorChat) { msg in
                            MessageView(model: model, msg: msg)
                        }
                        if model.busy {
                            HStack(spacing: 8) { ProgressView(); Text("Reading page \(model.pageIndex + 1)…").foregroundStyle(.secondary) }
                                .id("busy")
                        }
                        if let e = model.tutorError {
                            Text(e).font(.callout).foregroundStyle(.red)
                        }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(.horizontal, 14)
                    .id(model.revision)
                }
                .onChange(of: model.revision) { withAnimation { proxy.scrollTo("end") } }
            }

            HStack(spacing: 8) {
                TextField("Ask about this page", text: $text, axis: .vertical)
                    .lineLimit(1...5)
                    .focused($focused)
                    .padding(.horizontal, 14).padding(.vertical, 10)
                    .glassEffect(.regular, in: .rect(cornerRadius: 20))
                    .onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up").font(.headline) }
                    .buttonStyle(.glassProminent)
                    .disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || model.busy)
            }
            .padding(14)
        }
        .toolbar {
            ToolbarItem {
                Menu {
                    Button("Clear marks", systemImage: "circle.slash") { model.clearMarks() }
                    Button("Clear chat", systemImage: "trash", role: .destructive) { model.clearChat() }
                } label: { Image(systemName: "ellipsis") }
            }
        }
    }

    private func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        text = ""
        Task { await model.askClaude(t, mode: nil) }
    }

    private func icon(_ m: String) -> String {
        switch m { case "check": return "checkmark.circle"; case "hint": return "lightbulb"; case "explain": return "text.book.closed"; default: return "list.number" }
    }
}

private struct MessageView: View {
    @ObservedObject var model: EditorModel
    let msg: TutorMessage

    var body: some View {
        if msg.role == "user" {
            HStack { Spacer(minLength: 40)
                Text(msg.text).padding(.horizontal, 12).padding(.vertical, 8)
                    .background(Color.accentColor.opacity(0.18), in: .rect(cornerRadius: 14))
            }
        } else {
            VStack(alignment: .leading, spacing: 10) {
                Text(LocalizedStringKey(msg.text)).textSelection(.enabled)
                ForEach(msg.markIDs, id: \.self) { id in
                    if let m = model.doc.meta.tutorMarks.first(where: { $0.id == id }) { MarkRow(model: model, mark: m) }
                }
            }
        }
    }
}

private struct MarkRow: View {
    @ObservedObject var model: EditorModel
    let mark: TutorMark
    @State private var open = false
    @State private var showFix = false

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button {
                open.toggle()
                model.selectMark(mark.id, scroll: true)
            } label: {
                HStack(spacing: 8) {
                    Text("\(mark.number)").font(.caption.weight(.bold)).foregroundStyle(.white)
                        .frame(width: 22, height: 22).background(Circle().fill(Color(uiColor: OverlayView.color(mark.kind))))
                    Text(mark.title).font(.subheadline.weight(.semibold)).strikethrough(mark.done).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").font(.caption).foregroundStyle(.secondary)
                }
            }
            .buttonStyle(.plain)
            if open {
                if !mark.explain.isEmpty { Text(mark.explain).font(.callout) }
                if !mark.hint.isEmpty { Label(mark.hint, systemImage: "lightbulb").font(.callout).foregroundStyle(.secondary) }
                if !mark.fix.isEmpty {
                    if showFix { Text(mark.fix).font(.callout.monospaced()).padding(8).background(.green.opacity(0.12), in: .rect(cornerRadius: 8)) }
                    else { Button("Show fix") { showFix = true }.font(.callout) }
                }
                Button(mark.done ? "Not fixed" : "Fixed it") { model.toggleDone(mark.id) }.font(.callout).buttonStyle(.glass)
            }
        }
        .padding(10)
        .background(mark.id == model.selectedMark ? Color.accentColor.opacity(0.10) : Color.secondary.opacity(0.08), in: .rect(cornerRadius: 12))
    }
}
