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
                    if kind == nil || ["ellipse", "rect", "line", "sine", "poly"].contains(kind!) {
                        ForEach([("ellipse", "circle", "Ellipse"), ("rect", "rectangle", "Rectangle"), ("line", "line.diagonal", "Line"),
                                 ("tri", "triangle", "Triangle"), ("sine", "alternatingcurrent", "Sine wave")], id: \.0) { v, ic, l in
                            let on = v == kind || (v == "tri" && kind == "poly" && s?.geo?.v?.count == 3)
                            Button { if !on { ed.shapeAction(v) } } label: { icon(ic, on: on) }.buttonStyle(.plain).accessibilityLabel(l)
                        }
                        Divider().frame(height: 22).padding(.horizontal, 2)
                    }
                    if let o = s?.orig, o != kind, !["ellipse", "rect", "line", "sine"].contains(o) {
                        Button { ed.shapeAction("orig") } label: { icon("arrow.uturn.backward") }.buttonStyle(.plain).accessibilityLabel(["axes": "Axes", "poly": "Polygon"][o] ?? "Original")
                    }
                    if s?.raw != nil { Button { ed.shapeAction("free") } label: { icon("scribble") }.buttonStyle(.plain).accessibilityLabel("Back to freehand") }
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
                    Image(systemName: "trash").font(.system(size: 16, weight: .semibold)).foregroundStyle(.red).frame(width: 44, height: 44).contentShape(Circle())
                }
                .buttonStyle(.plain).glassEffect(.regular.interactive(), in: Circle()).accessibilityLabel("Delete shape")
            }
        }
    }
    func icon(_ sf: String, on: Bool = false) -> some View {
        Image(systemName: sf).font(.system(size: 16, weight: .semibold))
            .foregroundStyle(on ? Color.accentColor : Color.primary)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

/// A group of rows on the glass, like an inset grouped list.
struct MathGroup<C: View>: View {
    @ViewBuilder let content: C
    var body: some View {
        VStack(spacing: 0) { content }
            .fieldBG()
    }
}
/// One row: label on the left, control on the right.
struct MathRow<C: View>: View {
    let label: String
    var divider = true
    @ViewBuilder let control: C
    var body: some View {
        VStack(spacing: 0) {
            HStack(spacing: 10) {
                Text(label).font(.body)
                Spacer(minLength: 8)
                control
            }
            .padding(.horizontal, 14).frame(minHeight: 46)
            if divider { Divider().padding(.leading, 14) }
        }
    }
}
/// A small keypad for typing a number (no system keyboard).
struct NumberPad: View {
    let start: String
    let done: (Double) -> Void
    @State private var t = ""
    @State private var fresh = true     // the first key replaces the old value
    var body: some View {
        VStack(spacing: 10) {
            Text(t.isEmpty ? "0" : t).font(.system(.title, design: .rounded).monospacedDigit().weight(.semibold))
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 14).frame(height: 54)
                .fieldBG()
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach([["7", "8", "9"], ["4", "5", "6"], ["1", "2", "3"], ["−", "0", "."]], id: \.self) { row in
                    GridRow { ForEach(row, id: \.self) { k in key(k) } }
                }
                GridRow {
                    Button { fresh = false; if !t.isEmpty { t.removeLast() } } label: { Image(systemName: "delete.left").frame(maxWidth: .infinity, minHeight: 50) }
                        .buttonStyle(.bordered)
                    Button { if let v = Double(t), v.isFinite { done(v) } } label: { Text("Done").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 50) }
                        .buttonStyle(.borderedProminent).gridCellColumns(2).disabled(Double(t) == nil)
                }
            }
        }
        .padding(14).frame(width: 260)
        .onAppear { t = start }
    }
    func key(_ k: String) -> some View {
        Button {
            if fresh { fresh = false; if k != "−" { t = "" } }
            switch k {
            case "−": t = t.hasPrefix("-") ? String(t.dropFirst()) : "-" + t
            case ".": if !t.contains(".") { t += t.isEmpty || t == "-" ? "0." : "." }
            default: t = (t == "0" ? "" : t == "-0" ? "-" : t) + k
            }
        } label: { Text(k).font(.title2.weight(.medium)).frame(maxWidth: .infinity, minHeight: 50) }
        .buttonStyle(.bordered)
    }
}

/// A − / + row (hold to repeat). Steps through round numbers; never leaves lo…hi.
struct MathStep: View {
    let label: String
    let value: Double
    var step: Double = 1
    var lo: Double = -1e6, hi: Double = 1e6
    var unit = ""
    var divider = true
    let set: (Double) -> Void
    var body: some View {
        let v = value.isFinite ? value : 0
        MathRow(label: label, divider: divider) {
            Button { typing = true } label: {
                Text(MathStep.fmt(v, step) + unit).font(.body.monospacedDigit().weight(.semibold)).foregroundStyle(Color.primary)
                    .padding(.horizontal, 10).frame(minWidth: 56, minHeight: 34).fieldBG(capsule: true)
            }
            .buttonStyle(.plain)
            .popover(isPresented: $typing, arrowEdge: .leading) {
                NumberPad(start: MathStep.fmt(v, step)) { n in set(min(max(n, lo), hi)); typing = false }
                    .presentationCompactAdaptation(.popover)
            }
            Stepper("", onIncrement: { go(v, +1) }, onDecrement: { go(v, -1) }).labelsHidden().fixedSize()
        }
    }
    @State private var typing = false
    func go(_ v: Double, _ dir: Double) {
        guard step > 0, step.isFinite else { return }
        // snap onto the step grid first, so 0.37 + 0.1 lands on 0.4
        let n = ((v / step).rounded(dir > 0 ? .down : .up) + dir) * step
        let r = (n / step).rounded() * step
        set(min(max(r, lo), hi))
    }
    /// A round step about 1/40 of a span: 0.01, 0.02, 0.05, 0.1 …
    static func nice(_ span: Double) -> Double {
        guard span.isFinite, span > 0 else { return 1 }
        let raw = span / 40, e = pow(10, floor(log10(raw))), m = raw / e
        return (m < 1.5 ? 1 : m < 3.5 ? 2 : m < 7.5 ? 5 : 10) * e
    }
    static func fmt(_ v: Double, _ step: Double) -> String {
        guard v.isFinite else { return "–" }
        let d = step >= 1 ? 0 : min(4, Int(ceil(-log10(step))))
        return String(format: "%.\(d)f", v)
    }
}

/// Panel frame for the graph panels: title, close, groups.
struct MathPanel<C: View>: View {
    let title: String
    let close: () -> Void
    @ViewBuilder let content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text(title).font(.title3.weight(.semibold))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30) }
                    .buttonStyle(.bordered).buttonBorderShape(.circle).accessibilityLabel("Close")
            }
            content
        }
        .padding(16)
        .frame(width: 330)
        .glassEffect(.regular, in: RoundedRectangle(cornerRadius: UIK.panel, style: .continuous))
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
        MathPanel(title: "Graph", close: { ed.eqOpen = false }) {
            MathGroup {
                MathRow(label: "Layout", divider: false) {
                    Picker("Layout", selection: Binding(get: { q }, set: { quad($0) })) {
                        Text("First quadrant").tag("1")
                        Text("Top half").tag("top")
                        Text("Right half").tag("right")
                        Text("All four").tag("4")
                        Text("Polar").tag("polar")
                    }
                    .pickerStyle(.menu).labelsHidden()
                }
            }
            MathGroup {
                if polar {
                    MathStep(label: "Radius", value: abs(g.xmax ?? 5), step: 1, lo: 1, hi: 500) { v in edit(true) { $0.polarR(v) } }
                    stepRow("Ring spacing", g.xstep ?? 1, Self.steps) { v in edit(true) { $0.xstep = v; $0.ystep = v } }
                    stepRow("Angle spacing", g.tstep ?? 30, Self.angleSteps, unit: "°", divider: false) { v in edit(true) { $0.tstep = v } }
                } else {
                    MathStep(label: "x up to", value: g.xmax ?? 10, step: 1, lo: 1, hi: 500) { v in edit(true) { $0.setX(v) } }
                    MathStep(label: "y up to", value: g.ymax ?? 10, step: 1, lo: 1, hi: 500) { v in edit(true) { $0.setY(v) } }
                    stepRow("x tick every", g.xstep ?? 1, Self.steps, unit: g.pix == true ? "π" : "") { v in edit(true) { $0.xstep = v } }
                    stepRow("y tick every", g.ystep ?? 1, Self.steps, divider: false) { v in edit(true) { $0.ystep = v } }
                }
            }
            MathGroup {
                if polar {
                    MathRow(label: "Numbers") { Toggle("", isOn: Binding(get: { g.labels == true }, set: { v in edit(true) { $0.labels = v } })).labelsHidden() }
                    MathRow(label: "Angles") { Toggle("", isOn: Binding(get: { g.angles != false }, set: { v in edit(true) { $0.angles = v } })).labelsHidden() }
                    MathRow(label: "Angles in π") { Toggle("", isOn: Binding(get: { g.pia == true }, set: { v in edit(true) { $0.pia = v } })).labelsHidden() }
                    MathRow(label: "Rings", divider: false) { Toggle("", isOn: Binding(get: { g.rings != false }, set: { v in edit(true) { $0.rings = v } })).labelsHidden() }
                } else {
                    MathRow(label: "Arrows") { Toggle("", isOn: Binding(get: { g.arrows == true }, set: { v in edit(true) { $0.arrows = v } })).labelsHidden() }
                    MathRow(label: "Numbers") { Toggle("", isOn: Binding(get: { g.labels == true }, set: { v in edit(true) { $0.labels = v } })).labelsHidden() }
                    MathRow(label: "x in π", divider: false) {
                        Toggle("", isOn: Binding(get: { g.pix == true }, set: { v in edit(true) { $0.pix = v; if v { $0.setX(2 * .pi); $0.xstep = 0.5 } else { $0.xstep = 1 } } })).labelsHidden()
                    }
                }
            }
        }
    }

    /// A stepper through sensible values (0.1, 0.25, 0.5, 1, 2, 5 …).
    func stepRow(_ l: String, _ v: Double, _ list: [Double], unit: String = "", divider: Bool = true, _ set: @escaping (Double) -> Void) -> some View {
        let i = list.enumerated().min { abs($0.1 - v) < abs($1.1 - v) }?.0 ?? 0
        return MathRow(label: l, divider: divider) {
            Text(fmt(list[i]) + unit).font(.body.monospacedDigit()).foregroundStyle(.secondary)
            Stepper("", onIncrement: { if i + 1 < list.count { set(list[i + 1]) } }, onDecrement: { if i > 0 { set(list[i - 1]) } })
                .labelsHidden().fixedSize()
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
        guard [g.xmin, g.xmax, g.ymin, g.ymax].allSatisfy({ ($0 ?? 0).isFinite && abs($0 ?? 0) < 1e6 }),
              (g.xmax ?? 1) > (g.xmin ?? 0), (g.ymax ?? 1) > (g.ymin ?? 0) else { return }
        for k in [\ShapeGeo.xstep, \ShapeGeo.ystep, \ShapeGeo.tstep] where !((g[keyPath: k] ?? 1).isFinite && (g[keyPath: k] ?? 1) > 0) { g[keyPath: k] = cur[keyPath: k] }
        for k in [\ShapeGeo.xstep, \ShapeGeo.ystep] {
            let span = k == \ShapeGeo.xstep ? g.xmax! - g.xmin! : g.ymax! - g.ymin!
            if let st = g[keyPath: k], st > 0, span / st > 200 { g[keyPath: k] = span / 200 }
        }
        if g.polar == true { let b = Shapes.polarBox(o, abs(g.xmax!)); g.ox = b.ox; g.xe = b.xe; g.oy = b.oy; g.ye = b.ye }
        else { let m = Shapes.AxMap(g: o); g.ox = m.X(g.xmin!); g.xe = m.X(g.xmax!); g.oy = m.Y(g.ymin!); g.ye = m.Y(g.ymax!) }
        guard [g.ox!, g.xe!, g.oy!, g.ye!].allSatisfy({ $0.isFinite && abs($0) < 20000 }) else { return }
        // keep the whole graph on the page: shrink it (same proportions) and slide it back in if it would spill off
        if g.polar != true, let sh = ed.shp, sh.page < ed.nb.pages.count {
            let PW = Double(Ink.PW), PH = ed.nb.pages[sh.page].height, pad = 24.0
            let x0 = min(g.ox!, g.xe!), x1 = max(g.ox!, g.xe!), y0 = min(g.oy!, g.ye!), y1 = max(g.oy!, g.ye!)
            let f = min(1, (PW - 2 * pad) / max(x1 - x0, 1), (PH - 2 * pad) / max(y1 - y0, 1))
            let nx0 = min(max(x0, pad), PW - pad - (x1 - x0) * f), ny0 = min(max(y0, pad), PH - pad - (y1 - y0) * f)
            func X(_ v: Double) -> Double { nx0 + (v - x0) * f }
            func Y(_ v: Double) -> Double { ny0 + (v - y0) * f }
            if f < 1 || x0 < pad || y0 < pad || x1 > PW - pad || y1 > PH - pad { g.ox = X(g.ox!); g.xe = X(g.xe!); g.oy = Y(g.oy!); g.ye = Y(g.ye!) }
        }
        ed.applyShape(Shapes.withGeo(s, g), commit: commit, label: "Axes edited")
        if commit { Settings.shared.t.graph.learn(g) }     // the next graph starts the same way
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
    @State private var typing = false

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
        let ps = P[g.tpl ?? ""] ?? []
        return MathPanel(title: "Curve", close: { ed.eqOpen = false }) {
            equation("r =", g)
            MathGroup {
                MathRow(label: "Shape", divider: false) {
                    Picker("Shape", selection: Binding(get: { g.tpl ?? "pcirc" }, set: { polarTemplate($0, RR) })) {
                        Text("Circle").tag("pcirc"); Text("Rose").tag("rose"); Text("Cardioid").tag("card"); Text("Spiral").tag("spiral"); Text("Custom").tag("custom")
                    }
                    .pickerStyle(.menu).labelsHidden()
                }
            }
            if !ps.isEmpty {
                MathGroup {
                    ForEach(Array(ps.enumerated()), id: \.offset) { n, p in
                        let (k, l, mn, mx) = p, v = value(g, k)
                        MathStep(label: l, value: v, step: k == "b" ? 1 : MathStep.nice(mx - mn), lo: k == "b" ? 1 : 0, hi: k == "b" ? 24 : max(mx * 4, 1),
                                 divider: n < ps.count - 1) { set(k, $0, commit: true) }
                    }
                }
            }
            Button { var n = g; n.t0 = 0; n.t1 = g.tpl == "spiral" ? 4 * .pi : 2 * .pi; push(n, commit: true) } label: {
                Text("Full turn").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).controlSize(.large)
        }
        .onAppear { expr = Plots.text(g) }
        .onChange(of: ed.shp) { expr = Plots.text(ed.shpStroke?.geo ?? ShapeGeo()) }
    }

    /// The equation, large; editable for Custom.
    @ViewBuilder func equation(_ lead: String, _ g: ShapeGeo) -> some View {
        HStack(spacing: 8) {
            Text(lead).font(.system(.title2, design: .serif).italic()).foregroundStyle(.secondary)
            if g.tpl == "custom" {
                // the app's own math keypad (no system keyboard covering the page)
                Button { typing = true } label: {
                    Text(expr.isEmpty ? "x^2 + 1" : expr).font(.system(.title3, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.5)
                        .foregroundStyle(expr.isEmpty ? Color.secondary : Color.primary)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.horizontal, 10).padding(.vertical, 6)
                        .fieldBG()
                        .overlay(RoundedRectangle(cornerRadius: 10, style: .continuous).stroke(bad ? Color.red : typing ? Color.accentColor : .clear, lineWidth: 1.5))
                }
                .buttonStyle(.plain)
                .popover(isPresented: $typing, arrowEdge: .leading) {
                    MathKeypad(expr: $expr, polar: g.polar == true) { applyExpr(); if !bad { typing = false } }
                        .presentationCompactAdaptation(.popover)
                }
            } else {
                Text(Plots.text(g)).font(.system(.title3, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.5)
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 14).frame(minHeight: 54)
        .fieldBG()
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
        var A = axes ?? ShapeGeo(xmin: 0, xmax: 10, ymin: 0, ymax: 10)
        let _ = Shapes.normAxes(&A)
        let y0 = A.ymin ?? 0, y1 = A.ymax ?? 10, x0 = A.xmin ?? 0, x1 = A.xmax ?? 10
        let R = max(y1 - y0, 0.01), Wd = max(x1 - x0, 0.01)
        let params: [String: [(String, String, Double, Double)]] = [
            "lin": [("a", "Slope", -10, 10), ("b", "Intercept", y0 - R, y1 + R)],
            "quad": [("a", "x² term", -5, 5), ("b", "x term", -10, 10), ("c", "Constant", y0 - R, y1 + R)],
            "sin": [("a", "Amplitude", -R, R), ("b", "Frequency", 0, 40 * .pi / Wd), ("c", "Phase", -.pi, .pi), ("d", "Shift up", y0 - R, y1 + R)],
            "exp": [("a", "Scale", -R, R), ("b", "Rate", -5, 5), ("c", "Shift up", y0 - R, y1 + R)]]
        let ps = params[g.tpl == "cos" ? "sin" : (g.tpl ?? "")] ?? []
        return MathPanel(title: "Curve", close: { ed.eqOpen = false }) {
            equation("y =", g)
            MathGroup {
                MathRow(label: "Type", divider: false) {
                    Picker("Type", selection: Binding(get: { g.tpl ?? "lin" }, set: { template($0, A) })) {
                        Text("Line").tag("lin"); Text("Quadratic").tag("quad"); Text("Sine").tag("sin"); Text("Cosine").tag("cos")
                        Text("Exponential").tag("exp"); Text("Custom").tag("custom")
                    }
                    .pickerStyle(.menu).labelsHidden()
                }
            }
            if !ps.isEmpty {
                MathGroup {
                    ForEach(Array(ps.enumerated()), id: \.offset) { n, p in
                        let (k, l, mn, mx) = p, v = value(g, k)
                        MathStep(label: l, value: v, step: MathStep.nice(mx - mn), lo: mn - (mx - mn) * 4, hi: mx + (mx - mn) * 4,
                                 divider: n < ps.count - 1) { set(k, $0, commit: true) }
                    }
                }
            }
            Button { var n = g; n.x0 = A.xmin; n.x1 = A.xmax; push(n, commit: true) } label: {
                Text("Stretch across graph").frame(maxWidth: .infinity)
            }
            .buttonStyle(.bordered).controlSize(.large)
        }
        .onAppear { expr = Plots.text(g) }
        .onChange(of: ed.shp) { expr = Plots.text(ed.shpStroke?.geo ?? ShapeGeo()) }
    }

    func value(_ g: ShapeGeo, _ k: String) -> Double { let v = k == "a" ? g.a ?? 0 : k == "b" ? g.b ?? 0 : k == "c" ? g.c ?? 0 : g.d ?? 0; return v.isFinite ? v : 0 }
    func set(_ k: String, _ v: Double, commit: Bool) {
        guard v.isFinite, abs(v) < 1e6, var g = ed.shpStroke?.geo else { return }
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
    func template(_ t: String, _ A0: ShapeGeo) {
        guard var g = ed.shpStroke?.geo else { return }
        var A = A0; Shapes.normAxes(&A)
        let ymin = A.ymin ?? 0, ymax = A.ymax ?? 10, xmin = A.xmin ?? 0, xmax = A.xmax ?? 10
        let R = max(ymax - ymin, 0.01), Wd = max(xmax - xmin, 0.01), mid = (ymax + ymin) / 2
        func r2(_ v: Double) -> Double { v.isFinite ? (v * 1000).rounded() / 1000 : 0 }
        let old = Plots.text(g)
        g.tpl = t
        switch t {
        case "lin": g.a = r2(R / Wd); g.b = r2(ymin)
        case "quad": g.a = r2(R / (Wd * Wd) * 2); g.b = 0; g.c = r2(ymin)
        case "sin", "cos": g.a = r2(R / 4); g.b = r2(4 * .pi / Wd); g.c = 0; g.d = r2(mid)
        case "exp": g.a = 1; g.b = r2(log(max(R, 1.1)) / Wd); g.c = r2(ymin)
        default: g.expr = old.isEmpty ? "x" : old
        }
        push(g, commit: true)
        expr = Plots.text(g)
    }
}

/// Typing an equation without the system keyboard: numbers, x, operators, powers, roots and the usual functions.
/// It adds to the end; ⌫ takes off the last thing (a whole "sin(" at once).
struct MathKeypad: View {
    @Binding var expr: String
    var polar = false
    let done: () -> Void
    let rows: [[(String, String)]] = [
        [("7", "7"), ("8", "8"), ("9", "9"), ("÷", "/"), ("(", "(")],
        [("4", "4"), ("5", "5"), ("6", "6"), ("×", "*"), (")", ")")],
        [("1", "1"), ("2", "2"), ("3", "3"), ("−", "-"), ("xʸ", "^")],
        [("0", "0"), (".", "."), ("x", "x"), ("+", "+"), ("x²", "^2")],
        [("sin", "sin("), ("cos", "cos("), ("tan", "tan("), ("√", "sqrt("), ("|x|", "abs(")],
        [("ln", "ln("), ("log", "log("), ("eˣ", "exp("), ("π", "pi"), ("e", "e")],
    ]
    var ok: Bool { Plots.parse(expr) != nil }
    var body: some View {
        VStack(spacing: 10) {
            Text(expr.isEmpty ? " " : expr).font(.system(.title2, design: .monospaced).weight(.medium)).lineLimit(1).minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 14).frame(height: 52)
                .fieldBG()
                .overlay(RoundedRectangle(cornerRadius: UIK.field, style: .continuous).stroke(expr.isEmpty || ok ? .clear : Color.red, lineWidth: 1.5))
            Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                ForEach(rows.indices, id: \.self) { r in
                    GridRow { ForEach(rows[r], id: \.0) { k in key(polar && k.0 == "x" ? "θ" : k.0, k.1) } }
                }
                GridRow {
                    Button { expr = "" } label: { Text("Clear").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.bordered)
                    Button { back() } label: { Image(systemName: "delete.left").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.bordered)
                    Button { done() } label: { Text("Done").fontWeight(.semibold).frame(maxWidth: .infinity, minHeight: 44) }
                        .buttonStyle(.borderedProminent).gridCellColumns(3).disabled(!ok)
                }
            }
        }
        .padding(14).frame(width: 330)
    }
    func key(_ label: String, _ ins: String) -> some View {
        Button { expr += ins } label: {
            Text(label).font(.system(size: label.count > 2 ? 15 : 19, weight: .medium)).frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.bordered)
    }
    func back() {
        for f in ["sqrt(", "sin(", "cos(", "tan(", "abs(", "exp(", "log(", "ln(", "pi"] where expr.hasSuffix(f) { expr.removeLast(f.count); return }
        if !expr.isEmpty { expr.removeLast() }
    }
}
