import SwiftUI

/// The bar over a tapped or freshly snapped shape (prototype `.shpbar`).
struct ShapeBar: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal

    /// A short glass row of icons; shape changes live in a system menu.
    var body: some View {
        let s = ed.shpStroke, kind = s?.kind, g = s?.geo
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 0) {
                    if kind == nil || ["ellipse", "rect", "line", "sine", "poly"].contains(kind!) || s?.raw != nil {
                        Menu {
                            if kind == nil || ["ellipse", "rect", "line", "sine", "poly"].contains(kind!) {
                                ForEach([("ellipse", "Ellipse", "circle"), ("rect", "Rectangle", "rectangle"), ("line", "Line", "line.diagonal")].filter { $0.0 != kind }, id: \.0) { v, l, ic in
                                    Button(l, systemImage: ic) { ed.shapeAction(v) }
                                }
                                if set.t.xshapes && kind != "poly" { Button("Triangle", systemImage: "triangle") { ed.shapeAction("tri") } }
                            }
                            if let o = s?.orig, o != kind, !["ellipse", "rect", "line"].contains(o) {
                                Button(["axes": "Axes", "sine": "Sine wave", "poly": "Polygon"][o] ?? "Original", systemImage: "arrow.uturn.backward") { ed.shapeAction("orig") }
                            }
                            if s?.raw != nil { Divider(); Button("Back to freehand", systemImage: "scribble") { ed.shapeAction("free") } }
                        } label: { icon("square.on.circle") }
                        .accessibilityLabel("Change shape")
                    }
                    if kind == "axes" || kind == "plot" {
                        Button { ed.eqOpen.toggle() } label: { icon("function", on: ed.eqOpen) }.buttonStyle(.plain).accessibilityLabel("Graph settings")
                    }
                    if kind != nil && kind != "plot" {
                        Button { ed.shapeAction("lockg") } label: { icon(g?.free == true ? "grid.circle" : "grid.circle.fill", on: g?.free != true) }
                            .buttonStyle(.plain).accessibilityLabel(g?.free == true ? "Snap to grid: off" : "Snap to grid: on")
                        if kind == "ellipse" || kind == "rect" {
                            Button { ed.shapeAction("lockr") } label: { icon("aspectratio", on: g?.ratio == true) }.buttonStyle(.plain).accessibilityLabel("Keep proportions")
                        }
                    }
                    Button { ed.shapeAction("x") } label: { icon("checkmark") }.buttonStyle(.plain).accessibilityLabel("Done")
                }
                .padding(.horizontal, 4)
                .glassEffect(.regular, in: Capsule())

                Button(role: .destructive) { ed.shapeAction("del") } label: {
                    Image(systemName: "trash").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44)
                }
                .buttonStyle(.glass).buttonBorderShape(.circle).tint(.red).accessibilityLabel("Delete shape")
            }
        }
    }
    func icon(_ sf: String, on: Bool = false) -> some View {
        Image(systemName: sf).font(.system(size: 16, weight: .semibold))
            .foregroundStyle(on ? Color.accentColor : pal.ink)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

/// Rows shared by the graph panels: label, control, value.
struct MathRow<C: View>: View {
    let label: String
    var value: String = ""
    @ViewBuilder let control: C
    var body: some View {
        HStack(spacing: 10) {
            Text(label).font(.subheadline).frame(width: 82, alignment: .leading)
            control
            if !value.isEmpty { Text(value).font(.subheadline.monospacedDigit()).foregroundStyle(.secondary).frame(width: 50, alignment: .trailing) }
        }
        .frame(minHeight: 36)
    }
}

/// Panel frame for the graph panels: title, close, content.
struct MathPanel<C: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder let content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.headline)
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30) }
                    .buttonStyle(.glass).buttonBorderShape(.circle).accessibilityLabel("Close")
            }
            content
        }
        .padding(16)
        .frame(width: 340)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }
}

struct AxisPanel: View {
    @ObservedObject var ed: EditorController
    @Environment(\.pal) var pal
    static let steps: [Double] = [0.1, 0.2, 0.25, 0.5, 1, 2, 2.5, 5, 10, 20, 25, 50, 100]
    static let angleSteps: [Double] = [10, 15, 30, 45, 60, 90]
    @State private var base: ShapeGeo?      // geometry when the current drag started (keeps per-unit size)

    var geo: ShapeGeo? { guard var g = ed.shpStroke?.geo else { return nil }; Shapes.normAxes(&g); return g }

    var body: some View {
        let g = geo ?? ShapeGeo()
        let polar = g.polar == true
        let q = polar ? "polar" : (g.xmin ?? 0) < 0 && (g.ymin ?? 0) < 0 ? "4" : (g.xmin ?? 0) < 0 ? "top" : (g.ymin ?? 0) < 0 ? "right" : "1"
        MathPanel(title: polar ? "Polar graph" : "Graph", close: { ed.eqOpen = false }) {
            Picker("Layout", selection: Binding(get: { q }, set: { quad($0) })) {
                Image(systemName: "square.split.bottomrightquarter").tag("1")
                Image(systemName: "rectangle.split.2x1").tag("top")
                Image(systemName: "rectangle.split.1x2").tag("right")
                Image(systemName: "square.grid.2x2").tag("4")
                Image(systemName: "circle.circle").tag("polar")
            }
            .pickerStyle(.segmented)
            .accessibilityLabel("Quadrants")
            if polar {
                MathRow(label: "Radius", value: fmt(abs(g.xmax ?? 5))) {
                    SafeSlider(value: abs(g.xmax ?? 5), lo: 1, hi: max(50, abs(g.xmax ?? 5)), step: 1, live: { v in if base == nil { base = geo }; edit(false) { $0.polarR(v) } }, done: { v in edit(true) { $0.polarR(v) }; base = nil })
                }
                stepRow("Rings", g.xstep ?? 1, Self.steps) { v in edit(true) { $0.xstep = v; $0.ystep = v } }
                stepRow("Angles", g.tstep ?? 30, Self.angleSteps, unit: "°") { v in edit(true) { $0.tstep = v } }
                Toggle("Numbers", isOn: Binding(get: { g.labels == true }, set: { v in edit(true) { $0.labels = v } }))
                Toggle("Angle labels", isOn: Binding(get: { g.angles != false }, set: { v in edit(true) { $0.angles = v } }))
                Toggle("Angles in π", isOn: Binding(get: { g.pia == true }, set: { v in edit(true) { $0.pia = v } }))
            } else {
                MathRow(label: "x max", value: fmt(g.xmax ?? 10)) {
                    SafeSlider(value: g.xmax ?? 10, lo: 1, hi: max(50, g.xmax ?? 10), step: 1, live: { v in if base == nil { base = geo }; edit(false) { $0.setX(v) } }, done: { v in edit(true) { $0.setX(v) }; base = nil })
                }
                MathRow(label: "y max", value: fmt(g.ymax ?? 10)) {
                    SafeSlider(value: g.ymax ?? 10, lo: 1, hi: max(50, g.ymax ?? 10), step: 1, live: { v in if base == nil { base = geo }; edit(false) { $0.setY(v) } }, done: { v in edit(true) { $0.setY(v) }; base = nil })
                }
                stepRow("x ticks", g.xstep ?? 1, Self.steps) { v in edit(true) { $0.xstep = v } }
                stepRow("y ticks", g.ystep ?? 1, Self.steps) { v in edit(true) { $0.ystep = v } }
                Toggle("Arrows", isOn: Binding(get: { g.arrows == true }, set: { v in edit(true) { $0.arrows = v } }))
                Toggle("Numbers", isOn: Binding(get: { g.labels == true }, set: { v in edit(true) { $0.labels = v } }))
            }
        }
    }

    /// A stepper through sensible values (0.1, 0.25, 0.5, 1, 2, 5 …).
    func stepRow(_ l: String, _ v: Double, _ list: [Double], unit: String = "", _ set: @escaping (Double) -> Void) -> some View {
        let i = list.enumerated().min { abs($0.1 - v) < abs($1.1 - v) }?.0 ?? 0
        return MathRow(label: l) {
            Spacer()
            Stepper {
                Text(fmt(list[i]) + unit).font(.subheadline.monospacedDigit())
            } onIncrement: { if i + 1 < list.count { set(list[i + 1]) } } onDecrement: { if i > 0 { set(list[i - 1]) } }
            .fixedSize()
        }
    }


    func fmt(_ v: Double) -> String { guard v.isFinite else { return "–" }; return v == v.rounded() && abs(v) < 1e9 ? String(Int(v)) : String(format: "%g", v) }
    func rng(_ a: Double, _ b: Double) -> ClosedRange<Double> { let c = SafeSlider.clean(a, b, a); return c.0...c.1 }

    /// Applies a change; ranges grow or shrink the graph while keeping the same size per unit.
    func edit(_ commit: Bool, _ f: (inout ShapeGeo) -> Void) {
        guard let s = ed.shpStroke, let cur = geo else { return }
        let o = base ?? cur
        var g = cur
        f(&g)
        guard (g.xmax ?? 1) > (g.xmin ?? 0), (g.ymax ?? 1) > (g.ymin ?? 0) else { return }
        for k in [\ShapeGeo.xstep, \ShapeGeo.ystep] {
            let span = k == \ShapeGeo.xstep ? g.xmax! - g.xmin! : g.ymax! - g.ymin!
            if let st = g[keyPath: k], st > 0, span / st > 200 { g[keyPath: k] = span / 200 }
        }
        if g.polar == true { let b = Shapes.polarBox(o, abs(g.xmax!)); g.ox = b.ox; g.xe = b.xe; g.oy = b.oy; g.ye = b.ye }
        else { let m = Shapes.AxMap(g: o); g.ox = m.X(g.xmin!); g.xe = m.X(g.xmax!); g.oy = m.Y(g.ymin!); g.ye = m.Y(g.ymax!) }
        guard [g.ox!, g.xe!, g.oy!, g.ye!].allSatisfy({ $0.isFinite && abs($0) < 20000 }) else { return }
        ed.applyShape(Shapes.withGeo(s, g), commit: commit, label: "Axes edited")
    }

    func quad(_ q: String) {
        guard let s = ed.shpStroke, s.geo != nil else { return }
        if q == "polar" {
            guard s.geo?.polar != true, let sh = ed.shp else { return }
            ed.applyShape(ed.makePolar(s, page: sh.page), commit: true, label: "Axes: polar"); return
        }
        edit(true) { g in
            if g.polar == true { g.polar = false; g.arrows = true }
            let xm = max(abs(g.xmax ?? 1), 1), ym = max(abs(g.ymax ?? 1), 1)
            g.xmax = xm; g.ymax = ym
            g.xmin = (q == "top" || q == "4") ? -xm : 0
            g.ymin = (q == "right" || q == "4") ? -ym : 0
        }
    }
}

extension ShapeGeo {
    /// Changes the positive end of x, mirroring the negative side when it shows.
    mutating func setX(_ v: Double) { if (xmin ?? 0) < 0 { xmin = -v }; xmax = v }
    mutating func setY(_ v: Double) { if (ymin ?? 0) < 0 { ymin = -v }; ymax = v }
    mutating func polarR(_ r: Double) { xmin = -r; xmax = r; ymin = -r; ymax = r }
}

/// A plotted curve's equation: templates, y = …, sliders and x range (prototype curve panel).
struct CurvePanel: View {
    @ObservedObject var ed: EditorController
    @Environment(\.pal) var pal
    @State private var expr = ""
    @State private var bad = false

    var axes: ShapeGeo? {
        guard let s = ed.shpStroke, let sh = ed.shp, var A = ed.axesByID(sh.page, s.geo?.gid)?.geo else { return nil }
        Shapes.normAxes(&A); return A
    }

    var body: some View {
        if ed.shpStroke?.geo?.polar == true { polarBody } else { cartesian }
    }

    var polarBody: some View {
        let g = ed.shpStroke?.geo ?? ShapeGeo()
        let RR = abs(axes?.xmax ?? 5)
        let P: [String: [(String, String, Double, Double)]] = ["pcirc": [("a", "Radius", 0, RR)], "rose": [("a", "Size", 0, RR), ("b", "Petals", 1, 12)],
                                                              "card": [("a", "Size", 0, RR / 2)], "spiral": [("a", "Growth", 0, RR / .pi)]]
        return MathPanel(title: "Polar curve", close: { ed.eqOpen = false }) {
            Picker("Curve", selection: Binding(get: { g.tpl ?? "pcirc" }, set: { polarTemplate($0, RR) })) {
                Text("Circle").tag("pcirc"); Text("Rose").tag("rose"); Text("Cardioid").tag("card"); Text("Spiral").tag("spiral"); Text("Custom").tag("custom")
            }
            .pickerStyle(.segmented)
            equation("r =", g)
            ForEach(P[g.tpl ?? ""] ?? [], id: \.0) { k, l, mn, mx in
                let v = value(g, k)
                MathRow(label: l, value: String(format: k == "b" ? "%.0f" : "%.2f", v)) {
                    SafeSlider(value: v, lo: min(mn, v), hi: max(mx, v, mn + 0.01), step: k == "b" ? 1 : nil,
                               live: { set(k, k == "b" ? $0.rounded() : $0, commit: false) }, done: { set(k, k == "b" ? $0.rounded() : $0, commit: true) })
                }
            }
            Button("Full turn") { var n = g; n.t0 = 0; n.t1 = g.tpl == "spiral" ? 4 * .pi : 2 * .pi; push(n, commit: true) }.buttonStyle(.glass)
        }
        .onAppear { expr = Plots.text(g) }
        .onChange(of: ed.shp) { expr = Plots.text(ed.shpStroke?.geo ?? ShapeGeo()) }
    }

    /// The equation: shown big; editable only for Custom.
    @ViewBuilder func equation(_ lead: String, _ g: ShapeGeo) -> some View {
        HStack(spacing: 8) {
            Text(lead).font(.system(.title3, design: .serif).italic())
            if g.tpl == "custom" {
                TextField("x^2 + 1", text: $expr).font(.system(.title3, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .keyboardType(.asciiCapable).textFieldStyle(.roundedBorder)
                    .overlay(RoundedRectangle(cornerRadius: 6).stroke(bad ? Color.red : .clear))
                    .onSubmit(applyExpr)
            } else {
                Text(Plots.text(g)).font(.system(.title3, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.5)
            }
            Spacer(minLength: 0)
        }
        .padding(.vertical, 4)
    }

    func polarTemplate(_ t: String, _ RR: Double) {
        guard var g = ed.shpStroke?.geo else { return }
        func r2(_ v: Double) -> Double { (v * 100).rounded() / 100 }
        let old = Plots.text(g)
        g.tpl = t; g.t0 = 0; g.t1 = 2 * .pi
        switch t {
        case "pcirc": g.a = r2(RR / 2)
        case "rose": g.a = r2(RR * 0.8); g.b = 3
        case "card": g.a = r2(RR / 2.2)
        case "spiral": g.a = r2(RR / (4 * .pi)); g.t1 = 4 * .pi
        default: g.expr = old.isEmpty ? "x" : old.replacingOccurrences(of: "θ", with: "x").replacingOccurrences(of: "cos x", with: "cos(x)")
        }
        push(g, commit: true); expr = Plots.text(g)
    }

    var cartesian: some View {
        let g = ed.shpStroke?.geo ?? ShapeGeo()
        let A = axes ?? ShapeGeo(xmin: 0, xmax: 10, ymin: 0, ymax: 10)
        let R = (A.ymax ?? 10) - (A.ymin ?? 0), Wd = (A.xmax ?? 10) - (A.xmin ?? 0)
        let params: [String: [(String, String, Double, Double)]] = [
            "lin": [("a", "Slope", -10, 10), ("b", "Intercept", A.ymin! - R, A.ymax! + R)],
            "quad": [("a", "x²", -5, 5), ("b", "x", -10, 10), ("c", "Constant", A.ymin! - R, A.ymax! + R)],
            "sin": [("a", "Amplitude", -R, R), ("b", "Frequency", 0, 40 * .pi / Wd), ("c", "Phase", -.pi, .pi), ("d", "Shift", A.ymin! - R, A.ymax! + R)],
            "exp": [("a", "Scale", -R, R), ("b", "Rate", -5, 5), ("c", "Shift", A.ymin! - R, A.ymax! + R)]]
        let ps = params[g.tpl == "cos" ? "sin" : (g.tpl ?? "")] ?? []
        return MathPanel(title: "Curve", close: { ed.eqOpen = false }) {
            Picker("Curve", selection: Binding(get: { g.tpl ?? "lin" }, set: { template($0, A) })) {
                Text("Line").tag("lin"); Text("x²").tag("quad"); Text("sin").tag("sin"); Text("cos").tag("cos"); Text("eˣ").tag("exp"); Text("Custom").tag("custom")
            }
            .pickerStyle(.segmented)
            equation("y =", g)
            ForEach(ps, id: \.0) { k, l, mn, mx in
                let v = value(g, k)
                MathRow(label: l, value: String(format: "%.2f", v)) {
                    SafeSlider(value: v, lo: min(mn, v), hi: max(mx, v), live: { set(k, $0, commit: false) }, done: { set(k, $0, commit: true) })
                }
            }
            Button("Full width") { var n = g; n.x0 = A.xmin; n.x1 = A.xmax; push(n, commit: true) }.buttonStyle(.glass)
        }
        .onAppear { expr = Plots.text(g) }
        .onChange(of: ed.shp) { expr = Plots.text(ed.shpStroke?.geo ?? ShapeGeo()) }
    }

    func value(_ g: ShapeGeo, _ k: String) -> Double { let v = k == "a" ? g.a ?? 0 : k == "b" ? g.b ?? 0 : k == "c" ? g.c ?? 0 : g.d ?? 0; return v.isFinite ? v : 0 }
    func set(_ k: String, _ v: Double, commit: Bool) {
        guard v.isFinite, var g = ed.shpStroke?.geo else { return }
        switch k { case "a": g.a = v; case "b": g.b = v; case "c": g.c = v; default: g.d = v }
        push(g, commit: commit)
        expr = Plots.text(g)
    }
    func push(_ g: ShapeGeo, commit: Bool) {
        guard let s = ed.shpStroke, let sh = ed.shp else { return }
        ed.applyShape(ed.plotStroke(s, g, sh.page), commit: commit, label: "Curve edited")
    }
    func applyExpr() {
        guard Plots.parse(expr) != nil, var g = ed.shpStroke?.geo else { bad = true; return }
        bad = false; g.tpl = "custom"; g.expr = expr; push(g, commit: true)
    }
    func template(_ t: String, _ A: ShapeGeo) {
        guard var g = ed.shpStroke?.geo else { return }
        let R = A.ymax! - A.ymin!, Wd = A.xmax! - A.xmin!, mid = (A.ymax! + A.ymin!) / 2
        func r2(_ v: Double) -> Double { (v * 1000).rounded() / 1000 }
        g.tpl = t
        switch t {
        case "lin": g.a = r2(R / Wd); g.b = r2(A.ymin!)
        case "quad": g.a = r2(R / (Wd * Wd) * 2); g.b = 0; g.c = r2(A.ymin!)
        case "sin", "cos": g.a = r2(R / 4); g.b = r2(4 * .pi / Wd); g.c = 0; g.d = r2(mid)
        case "exp": g.a = 1; g.b = r2(log(max(R, 1.1)) / Wd); g.c = r2(A.ymin!)
        default: g.expr = Plots.text(ed.shpStroke?.geo ?? g).isEmpty ? "x" : Plots.text(ed.shpStroke!.geo!)
        }
        push(g, commit: true)
        expr = Plots.text(g)
    }
}
