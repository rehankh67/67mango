import SwiftUI

/// The add-ons panel in a notebook: pick an add-on along the top, then a button. One that needs numbers opens its form
/// right here, with a picture of what it will draw.
struct AddonPanel: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var adds = Addons.shared
    /// The add-on last open here ("" = the ones used lately).
    static var pick: String? {
        get { UserDefaults.standard.string(forKey: "sn.addons.pick") }
        set { UserDefaults.standard.set(newValue, forKey: "sn.addons.pick") }
    }
    @State private var pick = AddonPanel.pick ?? ""
    @State private var showStore = false
    @State private var tuning = false
    private var on: [Addon] { adds.list.filter { $0.on && (!($0.buttons ?? []).isEmpty || $0.button) } }
    private var lately: [(Addon, Addon.Button)] {
        adds.recentButtons.compactMap { k in
            let q = k.split(separator: ":").map(String.init)
            guard q.count == 2, let a = on.first(where: { $0.id == q[0] }), let b = (a.buttons ?? []).first(where: { $0.function == q[1] }) else { return nil }
            return (a, b)
        }
    }

    var body: some View {
        if let f = adds.form, let a = adds.list.first(where: { $0.id == f.addon }), let b = (a.buttons ?? []).first(where: { $0.function == f.function }) {
            AddonForm(ed: ed, a: a, b: b).id(a.id + b.function)
        } else {
            main
        }
    }
    private var main: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("Add-ons").font(.headline)
                Spacer()
                if !adds.waiting.isEmpty { Button("Review \(adds.waiting.count)") { adds.review = adds.waiting.first; if adds.review != nil { ed.fly = nil } }.buttonStyle(.panel) }
                Button { showStore = true } label: { Text("Manage") }.buttonStyle(.panel)
                    .sheet(isPresented: $showStore) { AddonStore().presentationSizing(.page) }
            }
            .font(.system(size: 14, weight: .medium))
            if on.isEmpty {
                Text("No add-ons are on. Manage shows what there is.").font(.system(size: 13)).foregroundStyle(.secondary)
            } else {
                chips
                if let a = on.first(where: { $0.id == pick }) { buttons(a) }
                else if lately.isEmpty { Text("Pick one above. What you use shows up here.").font(.system(size: 13)).foregroundStyle(.secondary) }
                else { grid(lately.map { ($0.0, $0.1) }) }
            }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .onAppear { if pick.isEmpty, lately.isEmpty, let f = on.first { pick = f.id } }
    }

    private var chips: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 6) {
                if !lately.isEmpty { chip("", "clock.arrow.circlepath", "Lately") }
                ForEach(on) { a in chip(a.id, a.icon, a.name) }
            }
        }
        .scrollIndicators(.hidden).scrollClipDisabled()
    }
    private func chip(_ id: String, _ icon: String, _ name: String) -> some View {
        let sel = pick == id
        return Button { pick = id; AddonPanel.pick = id; tuning = false } label: {
            HStack(spacing: 6) { AddonIcon(symbol: icon).font(.system(size: 14, weight: .medium)); Text(name).font(.system(size: 13, weight: .medium)).lineLimit(1) }
                .foregroundStyle(sel ? Color.white : Color.primary).padding(.horizontal, 12).frame(height: 36)
                .background(sel ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.tertiary), in: Capsule()).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityAddTraits(sel ? .isSelected : [])
    }

    @ViewBuilder private func buttons(_ a: Addon) -> some View {
        let bs = a.buttons ?? []
        if bs.isEmpty {
            Button("Run \(a.name)") { adds.press(a) }.buttonStyle(.panel)
        }
        // in the order the groups first appear
        let groups = bs.reduce(into: [String]()) { if !$0.contains($1.group ?? "") { $0.append($1.group ?? "") } }
        ForEach(groups, id: \.self) { g in
            VStack(alignment: .leading, spacing: 6) {
                if !g.isEmpty { Text(g).font(.system(size: 12, weight: .semibold)).foregroundStyle(.secondary) }
                grid(bs.filter { ($0.group ?? "") == g }.map { (a, $0) })
            }
        }
        if a.watchesHold {
            Text("Or draw it and hold the pen still at the end.").font(.system(size: 12)).foregroundStyle(.secondary)
        }
        HStack(spacing: 8) {
            if !bs.isEmpty {
                Button(a.toolbar == true ? "Hide its toolbar" : "Show as a toolbar") { adds.change(a.id) { $0.toolbar = !(a.toolbar == true) } }.buttonStyle(.panel)
            }
            if !(a.options ?? []).isEmpty { Button(tuning ? "Close settings" : "Settings") { withAnimation(.snappy(duration: 0.2)) { tuning.toggle() } }.buttonStyle(.panel) }
        }
        .font(.system(size: 13, weight: .medium))
        if tuning { AddonOptions(a: a) }
    }
    private func grid(_ bs: [(Addon, Addon.Button)]) -> some View {
        LazyVGrid(columns: [GridItem(.adaptive(minimum: 88), spacing: 6)], spacing: 6) {
            ForEach(Array(bs.enumerated()), id: \.offset) { _, q in
                let sel = adds.pending?.addon == q.0.id && adds.pending?.function == q.1.function
                Button { adds.press(q.0, q.1.function) } label: {
                    VStack(spacing: 5) {
                        AddonIcon(symbol: q.0.icon(q.1)).font(.system(size: 18)).frame(height: 24)
                        Text(q.1.name).font(.system(size: 11, weight: .medium)).multilineTextAlignment(.center).lineLimit(2).minimumScaleFactor(0.85)
                    }
                    .foregroundStyle(sel ? Color.white : Color.primary).padding(.horizontal, 4).frame(maxWidth: .infinity).frame(height: 64)
                    .background(sel ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.tertiary), in: RoundedRectangle(cornerRadius: UIK.field, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { AddonButtonMenu(a: q.0, b: q.1) }
            }
        }
    }
}

/// Hold an add-on's button: keep placing, its toolbar, the Pencil ring.
struct AddonButtonMenu: View {
    let a: Addon, b: Addon.Button
    var body: some View {
        let key = "addon:\(a.id):\(b.function)", ring = Settings.shared.t.quickList, shown = a.barButtons.map(\.function)
        if b.place == true { Button("Place several", systemImage: "square.on.square") { Addons.shared.press(a, b.function, stays: true) } }
        if shown.contains(b.function) { Button("Take off its toolbar", systemImage: "minus.rectangle") { Addons.shared.change(a.id) { $0.bar = shown.filter { $0 != b.function } } } }
        else { Button("Add to its toolbar", systemImage: "plus.rectangle") { Addons.shared.change(a.id) { $0.bar = shown + [b.function] } } }
        if ring.contains(key) { Button("Remove from the Pencil ring", systemImage: "minus.circle") { Settings.shared.t.quickItems = ring.filter { $0 != key } } }
        else { Button("Add to the Pencil ring", systemImage: "plus.circle") { Settings.shared.t.quickItems = ring + [key] } }
    }
}

/// An add-on's sliders and switches.
struct AddonOptions: View {
    let a: Addon
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            ForEach(a.options ?? [], id: \.self) { o in
                let v = Binding(get: { a.option(o.key) ?? o.value }, set: { Addons.shared.setValue(a.id, o.key, $0) })
                if o.kind == "switch" {
                    Toggle(o.name, isOn: Binding(get: { v.wrappedValue != 0 }, set: { v.wrappedValue = $0 ? 1 : 0 }))
                } else {
                    VStack(alignment: .leading, spacing: 2) {
                        HStack { Text(o.name); Spacer(); Text(String(format: "%.2f", v.wrappedValue)).monospacedDigit().foregroundStyle(.secondary) }
                        AddonSlider(value: v, range: o.min...o.max)
                    }
                }
            }
        }
        .font(.system(size: 14))
    }
}
/// Saves when you let go, not on every step of the drag.
private struct AddonSlider: View {
    @Binding var value: Double
    let range: ClosedRange<Double>
    @State private var now: Double?
    var body: some View {
        Slider(value: Binding(get: { now ?? value }, set: { now = $0 }), in: range) { going in if !going, let n = now { value = n; now = nil } }
    }
}

/// A button's form: what to fill in, and a picture of what it will draw that follows along.
struct AddonForm: View {
    @ObservedObject var ed: EditorController
    let a: Addon, b: Addon.Button
    @State private var vals: [String: String] = [:]
    @State private var made: AddonDrawing?
    @State private var wait: Task<Void, Never>?
    @State private var turn = 0
    @FocusState private var focus: String?

    private func start(_ f: Addon.Field) -> String { a.forms?[b.function]?[f.key] ?? f.value ?? "" }
    private func bind(_ k: String) -> Binding<String> { Binding(get: { vals[k] ?? "" }, set: { vals[k] = $0; soon() }) }

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Button { Addons.shared.form = nil } label: { Image(systemName: "chevron.left").font(.system(size: 15, weight: .semibold)).frame(width: 36, height: 36).contentShape(Rectangle()) }
                    .buttonStyle(.plain).accessibilityLabel("Back")
                Text(b.name).font(.headline).lineLimit(1)
                Spacer()
                if (b.fields ?? []).contains(where: { (vals[$0.key] ?? "") != ($0.value ?? "") }) {
                    Button("Reset") { for f in b.fields ?? [] where f.keep != true { vals[f.key] = f.value ?? "" }; draw() }.buttonStyle(.panel).font(.system(size: 13, weight: .medium))
                }
            }
            ZStack {
                RoundedRectangle(cornerRadius: UIK.field, style: .continuous).fill(Color.white)
                if let d = made, d.error == nil, !d.strokes.isEmpty { AddonPreview(strokes: d.strokes).padding(10) }
                else if let e = made?.error { Text(e).font(.system(size: 13)).foregroundStyle(Color.black.opacity(0.65)).multilineTextAlignment(.center).padding(16) }
                else if let s = made?.say { Text(s).font(.system(size: 13)).foregroundStyle(Color.black.opacity(0.65)).multilineTextAlignment(.center).padding(16) }
            }
            .frame(height: 170)
            .accessibilityLabel(made?.error ?? "What it will draw")
            ForEach(b.fields ?? [], id: \.key) { f in field(f) }
            Button { add() } label: { Text("Add to page").font(.system(size: 15, weight: .semibold)).frame(maxWidth: .infinity).frame(height: 30) }
                .buttonStyle(.borderedProminent).disabled(made == nil || made?.error != nil || made?.strokes.isEmpty == true)
            if made?.trimmed == true { Text("It's too much for one drawing, so some is left out.").font(.system(size: 12)).foregroundStyle(.secondary) }
        }
        .onAppear { for f in b.fields ?? [] { vals[f.key] = start(f) }; draw() }
        .onDisappear { wait?.cancel() }
    }

    @ViewBuilder private func field(_ f: Addon.Field) -> some View {
        switch f.kind ?? "text" {
        case "switch":
            Toggle(f.name, isOn: Binding(get: { (vals[f.key] ?? "0") == "1" }, set: { vals[f.key] = $0 ? "1" : "0"; draw() })).font(.system(size: 14))
        case "choice":
            HStack {
                Text(f.name).font(.system(size: 14))
                Spacer()
                Menu {
                    ForEach(f.choices ?? [], id: \.self) { c in Button { vals[f.key] = c; draw() } label: { if vals[f.key] == c { Label(c, systemImage: "checkmark") } else { Text(c) } } }
                } label: {
                    HStack(spacing: 6) { Text(vals[f.key] ?? "").lineLimit(1); Image(systemName: "chevron.up.chevron.down").font(.system(size: 11, weight: .semibold)).foregroundStyle(.secondary) }
                        .font(.system(size: 14, weight: .medium)).foregroundStyle(Color.primary).padding(.horizontal, 12).frame(height: 36).fieldBG(capsule: true)
                }
            }
        case "lines":
            VStack(alignment: .leading, spacing: 4) {
                Text(f.name).font(.system(size: 13)).foregroundStyle(.secondary)
                TextField(f.hint ?? "", text: bind(f.key), axis: .vertical).lineLimit(3...7).font(.system(size: 14).monospacedDigit()).focused($focus, equals: f.key)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).padding(10).fieldBG()
                if let h = f.hint { Text(h).font(.system(size: 11)).foregroundStyle(.secondary) }
            }
        case "number":
            HStack(spacing: 10) {
                Text(f.name).font(.system(size: 14)).lineLimit(2)
                Spacer(minLength: 4)
                AddonNumber(name: f.name, text: Binding(get: { vals[f.key] ?? "" }, set: { vals[f.key] = $0; draw() }))
            }
        default:
            HStack(spacing: 10) {
                Text(f.name).font(.system(size: 14)).lineLimit(2)
                Spacer(minLength: 4)
                TextField(f.hint ?? "", text: bind(f.key)).font(.system(size: 14, weight: .medium)).multilineTextAlignment(.trailing).focused($focus, equals: f.key)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).submitLabel(.done)
                    .padding(.horizontal, 12).frame(width: 150, height: 36).fieldBG(capsule: true)
            }
        }
    }

    /// Typing: wait for a pause.
    private func soon() { wait?.cancel(); wait = Task { try? await Task.sleep(for: .milliseconds(220)); if !Task.isCancelled { draw() } } }
    private func input(_ preview: Bool) -> AddonInput {
        var i = AddonInput(ed, page: ed.cp); i.preview = preview; i.local = b.at != "page"; i.arg = vals; return i
    }
    private func draw() {
        wait?.cancel(); turn += 1
        let t = turn
        Addons.shared.draw(a, b.function, input(true)) { d in if t == turn { made = d } }
    }
    private func add() {
        wait?.cancel(); focus = nil
        Addons.shared.draw(a, b.function, input(false)) { d in
            guard d.error == nil else { made = d; return }
            Addons.shared.change(a.id) { var f = $0.forms ?? [:]; f[b.function] = vals; $0.forms = f }
            Addons.shared.add(d, of: a, b, editor: ed)
        }
    }
}

/// A number in a form: tap it for the app's number pad (no keyboard over the page).
private struct AddonNumber: View {
    let name: String
    @Binding var text: String
    @State private var open = false
    var body: some View {
        Button { open = true } label: {
            Text(text.isEmpty ? "0" : text).font(.system(size: 14, weight: .medium)).monospacedDigit().foregroundStyle(Color.primary).lineLimit(1)
                .padding(.horizontal, 14).frame(minWidth: 72, minHeight: 36).fieldBG(capsule: true).contentShape(Capsule())
        }
        .buttonStyle(.plain).accessibilityLabel(name).accessibilityValue(text)
        .popover(isPresented: $open) {
            NumberPad(start: text) { v in text = v == v.rounded() && abs(v) < 1e9 ? String(Int(v)) : String(v); open = false }
                .presentationCompactAdaptation(.popover).popSurface()
        }
    }
}

/// Strokes drawn to fit.
struct AddonPreview: View {
    let strokes: [Stroke]
    var body: some View {
        Canvas { ctx, size in
            let b = Geo.bounds(strokes, []), w = max(1, b[2] - b[0]), h = max(1, b[3] - b[1]), k = min(size.width / w, size.height / h, 1.6)
            ctx.translateBy(x: (size.width - w * k) / 2 - b[0] * k, y: (size.height - h * k) / 2 - b[1] * k)
            ctx.scaleBy(x: k, y: k)
            for s in strokes where s.pts.count >= 6 {
                var p = Path(); p.move(to: CGPoint(x: s.pts[0], y: s.pts[1]))
                for q in stride(from: 3, to: s.pts.count, by: 3) { p.addLine(to: CGPoint(x: s.pts[q], y: s.pts[q + 1])) }
                if let f = s.fl { let base = Color(hex: String(f.prefix(7))); ctx.fill(p, with: .color(f.count == 9 ? base.opacity(Double(Int(f.suffix(2), radix: 16) ?? 255) / 255) : base)) }
                let dash: [CGFloat] = s.dash == "dash" ? [s.w * 4, s.w * 3] : s.dash == "dot" ? [0.1, s.w * 2.2] : []
                // ink that's white on dark paper still has to show on this white card
                let c = Hex.lum(s.color) > 0.85 ? Color.black : Color(hex: s.color)
                ctx.stroke(p, with: .color(c.opacity(s.tool == "hl" ? 0.4 : 1)), style: StrokeStyle(lineWidth: max(s.w, 1 / k), lineCap: .round, lineJoin: .round, dash: dash))
            }
        }
    }
}
