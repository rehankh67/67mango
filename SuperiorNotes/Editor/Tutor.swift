import SwiftUI

/// Claude tutoring on the open notebook: asks about a page or a selection, then puts numbered marks
/// and purple margin notes on the page; the panel holds the chat, the marks list and any worked sheet.
extension EditorController {
    var scopeLabel: String { if let s = aiScope { return s.box != nil ? "Selection on page \(s.page + 1)" : "Page \(s.page + 1)" }; return "Page \(curPage + 1)" }

    /// Ask AI about the open shape or graph (and what's right around it).
    func askAboutShape() {
        guard let sh = shp, let c = shapeClip else { return }
        let b = Geo.bounds(c.ss, []), pad = 24.0, H = nb.pages[sh.page].height
        aiScope = AIScope(page: sh.page, box: [max(0, b[0] - pad), max(0, b[1] - pad), min(Double(Ink.PW), b[2] + pad), min(H, b[3] + pad)])
        closeShape()
        fly = "ai"
    }

    func askAboutSelection() {
        guard let s = sel else { return }
        let pad = 24.0, H = nb.pages[s.page].height
        aiScope = AIScope(page: s.page, box: [max(0, s.box[0] - pad), max(0, s.box[1] - pad), min(Double(Ink.PW), s.box[2] + pad), min(H, s.box[3] + pad)])
        clearSel()
        fly = "ai"
    }

    func ask(_ text: String, mode: String?) async {
        guard !aiBusy else { return }
        flush()
        let scope = aiScope ?? AIScope(page: curPage, box: nil)
        let i = scope.page
        guard i < nb.pages.count else { return }
        let page = nb.pages[i]
        var img = PageRenderer.image(page: page, nb: nb, pkg: pkg, width: 1000)
        var ox = 0.0, oy = 0.0, scale = Double(Ink.PW) / 1000
        var units = Int((page.height * 1000 / Double(Ink.PW)).rounded())
        if let b = scope.box {
            let k = 1000 / Double(Ink.PW)
            let r = CGRect(x: b[0] * k, y: b[1] * k, width: (b[2] - b[0]) * k, height: (b[3] - b[1]) * k)
            if let cg = img.cgImage?.cropping(to: r) {
                let crop = UIImage(cgImage: cg)
                let up = 1000 / crop.size.width
                img = UIGraphicsImageRenderer(size: CGSize(width: 1000, height: crop.size.height * up)).image { _ in crop.draw(in: CGRect(x: 0, y: 0, width: 1000, height: crop.size.height * up)) }
                ox = b[0]; oy = b[1]; scale = (b[2] - b[0]) / 1000
                units = Int((Double(crop.size.height) * up).rounded())
            }
        }
        let shown = text.isEmpty ? (Claude.modes.first { $0.0 == mode }?.1 ?? "Check my work") : text
        let prompt = (mode.flatMap { Claude.modePrompts[$0] } ?? "") + (text.isEmpty ? "" : "\n\nStudent: \(text)")
        let history = nb.chat
        objectWillChange.send()
        nb.chat.append(TutorMsg(role: "user", text: shown, scope: scopeLabel))
        aiBusy = true; aiError = nil; chatRev += 1
        defer { aiBusy = false; chatRev += 1 }
        do {
            let r = try await Claude.tutor(images: [("YOUR WORK, \(scopeLabel)", img, units)], history: history, prompt: prompt)
            let msgID = UID.make()
            let tr: ([Double]) -> [Double] = { v in v.enumerated().map { $0.offset % 2 == 0 ? ox + $0.element * scale : oy + $0.element * scale } }
            var n = (nb.marks.map(\.n).max() ?? 0)
            var ids: [String] = []
            for m in r.marks {
                guard let b = (m["box"] as? [Any])?.compactMap({ ($0 as? NSNumber)?.doubleValue }), b.count == 4 else { continue }
                n += 1
                let bb = tr([min(b[0], b[2]), min(b[1], b[3]), max(b[0], b[2]), max(b[1], b[3])])
                let mk = TutorMark(n: n, page: i, box: bb, kind: m["kind"] as? String ?? "note", shape: m["shape"] as? String ?? "box",
                                   title: m["title"] as? String ?? "", explain: m["explain"] as? String ?? "", hint: m["hint"] as? String ?? "", fix: m["fix"] as? String ?? "", msg: msgID)
                nb.marks.append(mk); ids.append(mk.id)
            }
            for d in r.draw {
                guard let t = d["t"] as? String, let p = (d["p"] as? [Any])?.compactMap({ ($0 as? NSNumber)?.doubleValue }) else { continue }
                var pp = p
                if t == "circle", p.count >= 3 { pp = tr([p[0], p[1]]) + [p[2] * scale] } else { pp = tr(p) }
                nb.draw.append(AIDraw(page: i, t: t, p: pp, w: (d["w"] as? NSNumber).map { $0.doubleValue * scale }, s: d["s"] as? String, c: d["c"] as? String,
                                      dash: d["dash"] as? Bool, closed: d["closed"] as? Bool, size: d["size"] as? String, msg: msgID))
            }
            let blocks: [SheetBlock] = r.sheet.compactMap { b in
                guard let ty = b["type"] as? String else { return nil }
                return SheetBlock(type: ty, text: b["text"] as? String, eq: b["eq"] as? String, why: b["why"] as? String, tex: b["tex"] as? String)
            }
            var msg = TutorMsg(id: msgID, role: "assistant", text: r.text, marks: ids)
            if !blocks.isEmpty { msg.sheet = blocks; msg.sheetTitle = r.sheetTitle }
            objectWillChange.send()
            nb.chat.append(msg)
            aiScope = nil
            changed()
            canvas?.refreshMarks()
        } catch {
            aiError = error.localizedDescription
            objectWillChange.send()
            nb.chat.removeLast()
        }
    }

    func keep(_ msgID: String?, _ on: Bool) {
        for k in nb.marks.indices where msgID == nil || nb.marks[k].msg == msgID { nb.marks[k].kept = on; nb.marks[k].hidden = false }
        for k in nb.draw.indices where msgID == nil || nb.draw[k].msg == msgID { nb.draw[k].kept = on }
        changed(); canvas?.refreshMarks()
    }
    func hideMarks(_ msgID: String?) {
        for k in nb.marks.indices where msgID == nil || nb.marks[k].msg == msgID { nb.marks[k].hidden = true; nb.marks[k].kept = false }
        nb.draw.removeAll { msgID == nil || $0.msg == msgID }
        changed(); canvas?.refreshMarks()
    }
    func clearChat() { nb.chat = []; nb.marks.removeAll { !$0.kept }; nb.draw.removeAll { !$0.kept }; changed(); canvas?.refreshMarks() }

    /// Adds a worked sheet as a new typed page after the current one.
    func addSheetPage(_ m: TutorMsg) {
        guard let blocks = m.sheet else { return }
        canvas?.endTextEditing()
        let before = nb.pages, at = min(curPage + 1, before.count), made = nb.newPage(at: at)
        // laid out on one whole page; in a booklet that's its left page, on a whiteboard it goes in the middle
        let u = max(1, made.bs ?? 1)
        var p = Page(); p.paper = "blank"; p.h = made.height * u
        var y = 60.0
        func add(_ s: String, size: Double, color: String = "#1d1d1f", indent: Double = 0) {
            var o = PageObject(kind: "text", x: 60 + indent, y: y, w: Double(Ink.PW) - 120 - indent, h: 0, text: s, size: size, color: color)
            o.h = ObjectDraw.textHeight(o); p.images.append(o); y += o.h + 10
        }
        if let t = m.sheetTitle { add(t, size: 26, color: "#7b3fe4") }
        var step = 0
        for b in blocks {
            switch b.type {
            case "problem": add(TeX.plain(b.text ?? ""), size: 16, color: "#3a3a3c")
            case "h": add(TeX.plain(b.text ?? ""), size: 20, color: "#7b3fe4")
            case "step":
                step += 1
                add("\(step). " + TeX.plain(b.text ?? ""), size: 17)
                if let e = b.eq { add(TeX.plain(e), size: 18, color: "#1a6fe0", indent: 24) }
                if let w = b.why { add(TeX.plain(w), size: 14, color: "#6b6b70", indent: 24) }
            case "eq": add(TeX.plain(b.tex ?? ""), size: 18, color: "#1a6fe0", indent: 24)
            case "answer": add("Answer: " + TeX.plain(b.tex ?? ""), size: 19, color: "#1e9e4a")
            case "check": add("Check: " + TeX.plain(b.text ?? ""), size: 15, color: "#6b6b70")
            default: add(TeX.plain(b.text ?? b.tex ?? ""), size: 16)
            }
            if y > p.height - 80 { break }
        }
        if nb.isBoard {
            let x0 = Double(Ink.PW) * (1 - 1 / u) / 2, y0 = made.height * 0.3
            let all = p.images
            p = made; p.images = all.map { Geo.xf($0, { (x0 + $0 / u, y0 + $1 / u) }, sc: 1 / u) }
        } else if made.booklet { var r = Page(); r.h = p.h; p = EditorController.joinBooklet(p, r) ?? p }
        nb.pages.insert(p, at: at)
        pushStructural(before, "AI sheet")
        canvas?.rebuild()
        DispatchQueue.main.async { self.canvas?.jump(page: at, y: nil) }
    }
}

struct AIScope: Equatable { var page: Int; var box: [Double]? }

/// The Claude panel, docked on the right like the prototype.
struct TutorPanel: View {
    @ObservedObject var ed: EditorController
    @Environment(\.pal) var pal
    @State private var text = ""
    @State private var open: String?
    @AppStorage("sn.aiTab") private var tab = "tutor"

    var body: some View {
        // one AI: pick the model, whether it may use the app's tools, or hand the message to your connected AI (MCP)
        AssistantView(ed: ed).glassRect(UIK.panel)
    }

    var tutor: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "sparkles").foregroundStyle(Color(hex: "#c49bff"))
                Text("Tutor").font(.system(size: 16, weight: .bold))
                Text(ed.scopeLabel).font(.system(size: 12, weight: .semibold)).foregroundStyle(Color.secondary)
                Spacer()
                Menu {
                    Button("Keep all on page", systemImage: "pin") { ed.keep(nil, true) }
                    Button("Hide all marks", systemImage: "eye.slash") { ed.hideMarks(nil) }
                    Button("Clear chat", systemImage: "trash", role: .destructive) { ed.clearChat() }
                } label: { Image(systemName: "ellipsis").frame(width: 30, height: 30) }.buttonStyle(.plain)
                Button { ed.fly = nil } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary).frame(width: 30, height: 30) }.buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.top, 12).padding(.bottom, 8)
            LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6) {
                ForEach(Claude.modes, id: \.0) { m in
                    Button { Task { await ed.ask("", mode: m.0) } } label: {
                        Text(m.1).font(.system(size: 13, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 34)
                            .fieldBG()
                    }
                    .buttonStyle(.plain).disabled(ed.aiBusy)
                }
            }
            .padding(.horizontal, 14).padding(.bottom, 10)
            Divider().overlay(pal.line)
            ScrollViewReader { sp in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 14) {
                        ForEach(ed.nb.chat) { m in message(m) }
                        if ed.aiBusy { HStack(spacing: 8) { ProgressView(); Text("Reading \(ed.scopeLabel.lowercased())…").foregroundStyle(Color.secondary).font(.system(size: 14)) } }
                        if let e = ed.aiError { Text(e).font(.system(size: 14)).foregroundStyle(pal.danger) }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(14)
                }
                .onChange(of: ed.chatRev) { withAnimation { sp.scrollTo("end") } }
            }
            HStack(spacing: 8) {
                TextField("Ask about \(ed.scopeLabel.lowercased())", text: $text, axis: .vertical).lineLimit(1...5).font(.system(size: 15))
                    .padding(.horizontal, 12).padding(.vertical, 9).fieldBG()
                    .onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(width: 34, height: 34).background(Color.accentColor, in: Circle()) }
                    .buttonStyle(.plain).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || ed.aiBusy)
            }
            .padding(12)
        }
    }

    func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        text = ""
        Task { await ed.ask(t, mode: nil) }
    }

    @ViewBuilder func message(_ m: TutorMsg) -> some View {
        if m.role == "user" {
            HStack { Spacer(minLength: 30); Text(m.text).font(.system(size: 14)).padding(.horizontal, 12).padding(.vertical, 8).background(pal.accS, in: RoundedRectangle(cornerRadius: UIK.field, style: .continuous)) }
        } else {
            VStack(alignment: .leading, spacing: 8) {
                Text(TeX.plain(m.text)).font(.system(size: 14)).lineSpacing(3).textSelection(.enabled)
                let marks = ed.nb.marks.filter { m.marks.contains($0.id) }
                ForEach(marks) { mk in markRow(mk) }
                if let sheet = m.sheet { sheetView(m, sheet) }
                if !marks.isEmpty {
                    HStack(spacing: 8) {
                        let kept = marks.allSatisfy(\.kept)
                        Button(kept ? "Unpin from page" : "Keep on page") { ed.keep(m.id, !kept) }.buttonStyle(.bordered).controlSize(.small)
                        Button("Hide on page") { ed.hideMarks(m.id) }.buttonStyle(.bordered).controlSize(.small)
                    }
                }
            }
        }
    }

    func markRow(_ mk: TutorMark) -> some View {
        let c = Color(hex: Claude.kindColor[mk.kind] ?? "#0a7cff")
        return VStack(alignment: .leading, spacing: 6) {
            Button {
                open = open == mk.id ? nil : mk.id
                ed.canvas?.jump(page: mk.page, y: mk.box[1])
            } label: {
                HStack(spacing: 8) {
                    Text("\(mk.n)").font(.system(size: 11, weight: .bold)).foregroundStyle(.white).frame(width: 20, height: 20).background(c, in: Circle())
                    Text(TeX.plain(mk.title)).font(.system(size: 14, weight: .semibold)).multilineTextAlignment(.leading)
                    Spacer()
                    Image(systemName: open == mk.id ? "chevron.up" : "chevron.down").font(.system(size: 11)).foregroundStyle(Color.secondary)
                }
            }
            .buttonStyle(.plain)
            if open == mk.id {
                if !mk.explain.isEmpty { Text(TeX.plain(mk.explain)).font(.system(size: 13)) }
                if !mk.hint.isEmpty { Label(TeX.plain(mk.hint), systemImage: "lightbulb").font(.system(size: 13)).foregroundStyle(Color.secondary) }
                if !mk.fix.isEmpty { Text(TeX.plain(mk.fix)).font(.system(size: 13, design: .monospaced)).padding(8).frame(maxWidth: .infinity, alignment: .leading).background(Color.green.opacity(0.12), in: RoundedRectangle(cornerRadius: 8)) }
            }
        }
        .padding(10)
        .fieldBG()
    }

    func sheetView(_ m: TutorMsg, _ blocks: [SheetBlock]) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if let t = m.sheetTitle { Text(TeX.plain(t)).font(.system(size: 15, weight: .bold)).foregroundStyle(Color(hex: "#c49bff")) }
            ForEach(Array(blocks.enumerated()), id: \.offset) { _, b in
                switch b.type {
                case "step":
                    VStack(alignment: .leading, spacing: 4) {
                        Text(TeX.plain(b.text ?? "")).font(.system(size: 14, weight: .semibold))
                        if let e = b.eq { Text(TeX.plain(e)).font(.system(size: 15, design: .serif)) }
                        if let w = b.why { Text(TeX.plain(w)).font(.system(size: 13)).foregroundStyle(Color.secondary) }
                    }
                case "eq": Text(TeX.plain(b.tex ?? "")).font(.system(size: 15, design: .serif))
                case "answer": Text(TeX.plain(b.tex ?? "")).font(.system(size: 15, weight: .bold, design: .serif)).padding(8).overlay(RoundedRectangle(cornerRadius: 6).stroke(Color.green, lineWidth: 1.5))
                case "h": Text(TeX.plain(b.text ?? "")).font(.system(size: 14, weight: .bold))
                default: Text(TeX.plain(b.text ?? b.tex ?? "")).font(.system(size: 14)).foregroundStyle(b.type == "check" || b.type == "problem" ? Color.secondary : Color.primary)
                }
            }
            Button("Add as a page") { ed.addSheetPage(m) }.buttonStyle(.bordered).controlSize(.small)
        }
        .padding(10)
        .fieldBG()
    }
}

/// Draws Claude's marks and margin notes on a page (shown while the panel is open, or when kept).
enum MarkDraw {
    static func draw(marks: [TutorMark], notes: [AIDraw], ctx: CGContext, k: CGFloat) {
        UIGraphicsPushContext(ctx)
        for d in notes {
            let col = UIColor(hex: Claude.penColor[d.c ?? "purple"] ?? "#7b3fe4")
            ctx.setStrokeColor(col.cgColor); ctx.setFillColor(col.cgColor); ctx.setLineWidth(2); ctx.setLineCap(.round); ctx.setLineJoin(.round)
            if d.dash == true { ctx.setLineDash(phase: 0, lengths: [6, 5]) } else { ctx.setLineDash(phase: 0, lengths: []) }
            let p = d.p
            switch d.t {
            case "text":
                guard p.count >= 2 else { continue }
                let size: CGFloat = d.size == "l" ? 20 : d.size == "m" ? 17 : 15
                let a: [NSAttributedString.Key: Any] = [.font: UIFont(name: "Noteworthy-Bold", size: size) ?? .systemFont(ofSize: size, weight: .medium), .foregroundColor: col]
                TeX.plain(d.s ?? "").draw(with: CGRect(x: p[0], y: p[1], width: d.w ?? 260, height: 400), options: [.usesLineFragmentOrigin], attributes: a, context: nil)
            // drawn by hand: wobbly, overshooting, loops that don't quite close — a tutor's pen, not a ruler
            case "arrow", "line":
                guard p.count >= 4 else { continue }
                if d.dash == true {
                    ctx.move(to: CGPoint(x: p[0], y: p[1])); ctx.addLine(to: CGPoint(x: p[2], y: p[3])); ctx.strokePath()
                } else { Hand.stroke(Hand.shape(d.t, p[0], p[1], p[2], p[3], seed: Hand.seed(d.id)), ctx: ctx, width: 2) }
            case "rect": if p.count >= 4 { Hand.stroke(Hand.shape("rect", p[0], p[1], p[2], p[3], seed: Hand.seed(d.id)), ctx: ctx, width: 2) }
            case "circle": if p.count >= 3 { Hand.stroke(Hand.shape("ellipse", p[0] - p[2], p[1] - p[2], p[0] + p[2], p[1] + p[2], seed: Hand.seed(d.id)), ctx: ctx, width: 2) }
            case "poly":
                guard p.count >= 4 else { continue }
                ctx.move(to: CGPoint(x: p[0], y: p[1]))
                var j = 2; while j + 1 < p.count { ctx.addLine(to: CGPoint(x: p[j], y: p[j + 1])); j += 2 }
                if d.closed == true { ctx.closePath() }
                ctx.strokePath()
            default: break
            }
        }
        ctx.setLineDash(phase: 0, lengths: [])
        for m in marks where !m.hidden {
            let col = UIColor(hex: Claude.kindColor[m.kind] ?? "#0a7cff")
            let b = m.box, r = CGRect(x: b[0] - 5, y: b[1] - 5, width: b[2] - b[0] + 10, height: b[3] - b[1] + 10)
            ctx.setStrokeColor(col.cgColor); ctx.setLineWidth(2.4)
            Hand.stroke(Hand.shape(m.shape == "circle" ? "ellipse" : "rect", r.minX, r.minY, r.maxX, r.maxY, seed: Hand.seed(m.id)), ctx: ctx, width: 2.2)
            let bc = CGRect(x: r.maxX - 4, y: r.minY - 18, width: 22, height: 22)
            ctx.setFillColor(col.cgColor); ctx.fillEllipse(in: bc)
            let s = NSAttributedString(string: "\(m.n)", attributes: [.font: UIFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: UIColor.white])
            let z = s.size(); s.draw(at: CGPoint(x: bc.midX - z.width / 2, y: bc.midY - z.height / 2))
        }
        UIGraphicsPopContext()
    }
}

/// The Assistant tab: ask for anything the app can do ("make a quiz page from this lecture", "draw this circuit",
/// "organize my ES 201 notes"), and watch the steps it takes.
struct AssistantView: View {
    @ObservedObject var ed: EditorController
    @Environment(\.pal) var pal
    @EnvironmentObject var set: Settings
    @State private var text = ""
    @AppStorage("sn.ai.tools") private var tools = true          // may write and draw on pages
    @AppStorage("sn.ai.dest") private var dest = "app"            // app · mcp
    @State private var showModels = false
    static let chips: [(String, String)] = [("Check my work", "Check my work on this page. Mark mistakes right next to them (circle or underline, a short note in the margin) and say what's right."),
                                           ("Hint", "Give me one small hint for the problem I'm working on — don't solve it."),
                                           ("Explain", "Explain what's on this page simply, step by step."),
                                           ("Practice", "Make 3 practice problems like the ones on this page, harder each time, in the free space.")]
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 8) {
                Image(systemName: "bubble.left.and.text.bubble.right").foregroundStyle(Color.accentColor)
                Menu {
                    Section("Send to") {
                        Picker("Send to", selection: $dest) {
                            Label("AI in the app", systemImage: "bubble.left.and.text.bubble.right").tag("app")
                            Label("Connected AI (MCP)", systemImage: "point.3.connected.trianglepath.dotted").tag("mcp")
                        }
                    }
                    if dest == "app" {
                        Section("Model") {
                            ForEach(([set.t.cloudModel] + AI.recent.filter { $0 != set.t.cloudModel }).filter { !$0.isEmpty }, id: \.self) { m in
                                Button { set.t.cloudModel = m; AI.remember(m) } label: { if m == set.t.cloudModel { Label(m, systemImage: "checkmark") } else { Text(m) } }
                            }
                            Button("All models…", systemImage: "list.bullet") { showModels = true }
                        }
                        Toggle(isOn: $tools) { Label("Can write and draw on pages", systemImage: "pencil.and.scribble") }
                    }
                } label: {
                    VStack(alignment: .leading, spacing: 0) {
                        HStack(spacing: 3) { Text("AI").font(.system(size: 16, weight: .bold)); Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)) }
                        Text(dest == "mcp" ? "to your connected AI" : (set.t.cloudModel.isEmpty ? "choose a model" : set.t.cloudModel) + (tools ? " · tools" : ""))
                            .font(.system(size: 11, weight: .medium)).foregroundStyle(Color.secondary).lineLimit(1)
                    }
                    .foregroundStyle(Color.primary)
                }
                Spacer()
                Button { ed.clearAgent() } label: { Image(systemName: "square.and.pencil").frame(width: 30, height: 30) }.buttonStyle(.plain).disabled(ed.agentBusy).accessibilityLabel("New chat")
                Button { ed.fly = nil } label: { Image(systemName: "xmark").font(.system(size: 13, weight: .semibold)).foregroundStyle(Color.secondary).frame(width: 30, height: 30) }.buttonStyle(.plain)
            }
            .padding(.horizontal, 14).padding(.top, 10).padding(.bottom, 8)
            Divider().overlay(pal.line)
            ScrollViewReader { sp in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 10) {
                        if ed.agent.isEmpty {
                            Text(dest == "mcp" ? "Messages go to the AI app you connected (Claude, ChatGPT…). It picks them up when it checks your notes — ask it to “check my Superior Notes messages”."
                                 : AI.ready ? "Ask anything about your notes. It sees the page you're on" + (tools ? " and can write, draw and organize." : ".") : "Set up an AI service in Settings → AI & Handwriting first.")
                                .font(.system(size: 14)).foregroundStyle(Color.secondary)
                        }
                        ForEach(ed.agent) { l in line(l) }
                        if ed.agentBusy { HStack(spacing: 8) { ProgressView(); Text("Working…").foregroundStyle(Color.secondary).font(.system(size: 14)) } }
                        Color.clear.frame(height: 1).id("end")
                    }
                    .padding(14)
                }
                .onChange(of: ed.chatRev) { withAnimation { sp.scrollTo("end") } }
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    ForEach(Self.chips, id: \.0) { c in
                        Button { go(c.1, show: c.0) } label: { Text(c.0).font(.system(size: 13, weight: .medium)).padding(.horizontal, 10).padding(.vertical, 6).fieldBG(capsule: true) }
                            .buttonStyle(.plain).disabled(ed.agentBusy)
                    }
                }
                .padding(.horizontal, 12)
            }
            HStack(spacing: 8) {
                TextField(dest == "mcp" ? "Message your connected AI" : "Ask the AI", text: $text, axis: .vertical).lineLimit(1...5).font(.system(size: 15))
                    .padding(.horizontal, 12).padding(.vertical, 9).fieldBG()
                    .onSubmit(send)
                Button(action: send) { Image(systemName: "arrow.up").font(.system(size: 15, weight: .bold)).foregroundStyle(.white).frame(width: 34, height: 34).background(Color.accentColor, in: Circle()) }
                    .buttonStyle(.plain).disabled(text.trimmingCharacters(in: .whitespaces).isEmpty || ed.agentBusy)
            }
            .padding(12)
        }
        .sheet(isPresented: $showModels) {
            NavigationStack {
                Form { Section { ModelList(close: { showModels = false }) } }
                    .navigationTitle("Model").navigationBarTitleDisplayMode(.inline)
                    .toolbar { ToolbarItem(placement: .cancellationAction) { Button("Close") { showModels = false } } }
            }
            .environmentObject(set)
        }
    }
    func go(_ t: String, show: String? = nil) {
        if dest == "mcp" {
            Inbox.add(t, notebook: ed.itemID, page: ed.curPage + 1)
            ed.agent.append(AgentLine(role: "user", text: show ?? t))
            ed.agent.append(AgentLine(role: "tool", text: "Sent — your connected AI sees it next time it checks your notes"))
            ed.chatRev += 1
            return
        }
        Task { await ed.runAgent(t, tools: tools) }
    }
    func send() {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        text = ""
        go(t)
    }
    @ViewBuilder func line(_ l: AgentLine) -> some View {
        switch l.role {
        case "user":
            HStack { Spacer(minLength: 30); Text(l.text).font(.system(size: 14)).padding(.horizontal, 12).padding(.vertical, 8).background(pal.accS, in: RoundedRectangle(cornerRadius: UIK.field, style: .continuous)) }
        case "tool":
            Label(l.text, systemImage: "checkmark.circle").font(.system(size: 12)).foregroundStyle(Color.secondary)
        case "error":
            Label(l.text, systemImage: "exclamationmark.triangle").font(.system(size: 12)).foregroundStyle(pal.danger)
        case "seen":
            // what the AI looked at
            HStack(spacing: 8) {
                if let im = l.img { Image(uiImage: im).resizable().scaledToFit().frame(width: 44, height: 56).clipShape(RoundedRectangle(cornerRadius: 4)).overlay(RoundedRectangle(cornerRadius: 4).stroke(pal.line)) }
                Label(l.text, systemImage: "eye").font(.system(size: 12)).foregroundStyle(Color.secondary)
            }
        default:
            RichText(text: l.text)
        }
    }
}
