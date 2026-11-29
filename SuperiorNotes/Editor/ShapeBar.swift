import SwiftUI

/// The bar over a tapped or freshly snapped shape (prototype `.shpbar`).
struct ShapeBar: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal

    var body: some View {
        let s = ed.shpStroke
        let kind = s?.kind
        let g = s?.geo
        HStack(spacing: 2) {
            if kind == nil || ["ellipse", "rect", "line", "sine", "poly"].contains(kind!) {
                ForEach([("ellipse", "Ellipse"), ("rect", "Rectangle"), ("line", "Line")].filter { $0.0 != kind }, id: \.0) { v, l in b(l) { ed.shapeAction(v) } }
                if set.t.xshapes && kind != "poly" { b("Triangle") { ed.shapeAction("tri") } }
            }
            if let o = s?.orig, o != kind, !["ellipse", "rect", "line"].contains(o) {
                b(["axes": "Axes", "sine": "Sine wave", "poly": "Polygon"][o] ?? "Original") { ed.shapeAction("orig") }
            }
            if kind == "axes" || kind == "plot" { b(kind == "axes" ? "Axis settings" : "Equation", on: ed.eqOpen) { ed.eqOpen.toggle() } }
            if kind != nil && kind != "plot" {
                sep
                b(g?.free == true ? "Grid" : "Grid", icon: g?.free == true ? "lock.open" : "lock") { ed.shapeAction("lockg") }
                if kind == "ellipse" || kind == "rect" { b("Ratio", icon: g?.ratio == true ? "lock" : "lock.open") { ed.shapeAction("lockr") } }
            }
            if s?.raw != nil { sep; b("Freehand") { ed.shapeAction("free") } }
            sep
            Button { ed.shapeAction("del") } label: { Image(systemName: "trash").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(hex: "#ff6961")).frame(width: 36, height: 36) }.buttonStyle(.plain)
            Button { ed.shapeAction("x") } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(pal.ink).frame(width: 36, height: 36) }.buttonStyle(.plain)
        }
        .padding(4)
        .glassRect(14)
    }
    var sep: some View { Rectangle().fill(pal.line).frame(width: 1, height: 22).padding(.horizontal, 2) }
    func b(_ s: String, icon: String? = nil, on: Bool = false, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            HStack(spacing: 5) {
                if let icon { Image(systemName: icon).font(.system(size: 13, weight: .semibold)) }
                Text(s).font(.system(size: 13, weight: .semibold))
            }
            .foregroundStyle(on ? .white : pal.ink)
            .padding(.horizontal, 10).frame(height: 36)
            .background(on ? pal.acc : .clear, in: RoundedRectangle(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Graph axis settings, all by drag: quadrants, ranges, tick spacing, arrows, numbers, polar.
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
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Graph axes").font(.system(size: 15, weight: .bold))
                Spacer()
                Button { ed.eqOpen = false } label: { Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(pal.mut).frame(width: 36, height: 36).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
            FlowRow {
                ForEach([("1", "1 quadrant"), ("top", "Top half"), ("right", "Right half"), ("4", "4 quadrants"), ("polar", "Polar")], id: \.0) { v, l in
                    let q = polar ? "polar" : (g.xmin ?? 0) < 0 && (g.ymin ?? 0) < 0 ? "4" : (g.xmin ?? 0) < 0 ? "top" : (g.ymin ?? 0) < 0 ? "right" : "1"
                    Button { quad(v) } label: {
                        Text(l).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 34)
                            .foregroundStyle(q == v ? .white : pal.ink).background(q == v ? pal.acc : pal.field, in: Capsule()).contentShape(Capsule())
                    }.buttonStyle(.plain)
                }
            }
            if polar {
                slider("Radius", abs(g.xmax ?? 5), rng(1, max(50, abs(g.xmax ?? 5)))) { v, c in edit(c) { $0.polarR(v.rounded()) } }
                stepSlider("Rings every", g.xstep ?? 1, Self.steps) { v, c in edit(c) { $0.xstep = v; $0.ystep = v } }
                stepSlider("Angle every", g.tstep ?? 30, Self.angleSteps, unit: "°") { v, c in edit(c) { $0.tstep = v } }
                HStack(spacing: 8) {
                    toggle("Numbers", g.labels == true) { edit(true) { $0.labels = !($0.labels == true) } }
                    toggle("Angles", g.angles != false) { edit(true) { $0.angles = !($0.angles != false) } }
                    toggle("π", g.pia == true) { edit(true) { $0.pia = !($0.pia == true) } }
                }
            } else {
                slider("x to", g.xmax ?? 10, rng(1, max(50, g.xmax ?? 10))) { v, c in edit(c) { $0.setX(v.rounded()) } }
                slider("y to", g.ymax ?? 10, rng(1, max(50, g.ymax ?? 10))) { v, c in edit(c) { $0.setY(v.rounded()) } }
                stepSlider("x ticks every", g.xstep ?? 1, Self.steps) { v, c in edit(c) { $0.xstep = v } }
                stepSlider("y ticks every", g.ystep ?? 1, Self.steps) { v, c in edit(c) { $0.ystep = v } }
                HStack(spacing: 8) {
                    toggle("Arrows", g.arrows == true) { edit(true) { $0.arrows = !($0.arrows == true) } }
                    toggle("Numbers", g.labels == true) { edit(true) { $0.labels = !($0.labels == true) } }
                }
            }
        }
        .padding(14)
        .frame(width: 320)
        .glassRect(20)
    }

    func toggle(_ l: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(l).font(.system(size: 14, weight: .semibold)).padding(.horizontal, 14).frame(height: 36)
                .foregroundStyle(on ? .white : pal.ink).background(on ? pal.acc : pal.field, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain)
    }

    func slider(_ l: String, _ v: Double, _ r: ClosedRange<Double>, _ set: @escaping (Double, Bool) -> Void) -> some View {
        VStack(spacing: 2) {
            HStack { Text(l).font(.system(size: 13, weight: .semibold)); Spacer(); Text(fmt(v)).font(.system(size: 13)).monospacedDigit().foregroundStyle(pal.mut) }
            SafeSlider(value: v, lo: r.lowerBound, hi: r.upperBound, live: { if base == nil { base = geo }; set($0, false) }, done: { set($0, true); base = nil })
        }
    }
    func stepSlider(_ l: String, _ v: Double, _ list: [Double], unit: String = "", _ set: @escaping (Double, Bool) -> Void) -> some View {
        let idx = Double(list.enumerated().min { abs($0.1 - v) < abs($1.1 - v) }?.0 ?? 0)
        return VStack(spacing: 2) {
            HStack { Text(l).font(.system(size: 13, weight: .semibold)); Spacer(); Text(fmt(v) + unit).font(.system(size: 13)).monospacedDigit().foregroundStyle(pal.mut) }
            SafeSlider(value: idx, lo: 0, hi: Double(list.count - 1), step: 1,
                       live: { if base == nil { base = geo }; set(list[max(0, min(list.count - 1, Int($0.rounded())))], false) },
                       done: { set(list[max(0, min(list.count - 1, Int($0.rounded())))], true); base = nil })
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
        let P: [String: [(String, String, Double, Double)]] = ["pcirc": [("a", "Radius", 0, RR)], "rose": [("a", "Size", 0, RR), ("b", "Petal number", 1, 12)],
                                                              "card": [("a", "Size", 0, RR / 2)], "spiral": [("a", "Growth", 0, RR / .pi)]]
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Polar curve").font(.system(size: 15, weight: .bold))
                Spacer()
                Button { ed.eqOpen = false } label: { Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(pal.mut).frame(width: 36, height: 36).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
            FlowRow {
                ForEach([("pcirc", "Circle"), ("rose", "Rose"), ("card", "Cardioid"), ("spiral", "Spiral"), ("custom", "Custom")], id: \.0) { v, l in
                    Button { polarTemplate(v, RR) } label: {
                        Text(l).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 34)
                            .foregroundStyle(g.tpl == v ? .white : pal.ink).background(g.tpl == v ? pal.acc : pal.field, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Text("r =").font(.system(size: 15, weight: .semibold, design: .serif))
                if g.tpl == "custom" {
                    TextField("", text: $expr).font(.system(size: 15, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .padding(.horizontal, 10).padding(.vertical, 7).background(pal.field, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(bad ? pal.danger : .clear))
                        .onSubmit(applyExpr)
                } else {
                    Text(Plots.text(g)).font(.system(size: 15, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            ForEach(P[g.tpl ?? ""] ?? [], id: \.0) { k, l, mn, mx in
                let v = value(g, k)
                VStack(spacing: 2) {
                    HStack { Text(l).font(.system(size: 13, weight: .semibold)); Spacer(); Text(String(format: k == "b" ? "%.0f" : "%.2f", v)).font(.system(size: 13)).monospacedDigit().foregroundStyle(pal.mut) }
                    SafeSlider(value: v, lo: min(mn, v), hi: max(mx, v, mn + 0.01), step: k == "b" ? 1 : nil,
                               live: { set(k, k == "b" ? $0.rounded() : $0, commit: false) }, done: { set(k, k == "b" ? $0.rounded() : $0, commit: true) })
                }
            }
            Button("Full turn") { var n = g; n.t0 = 0; n.t1 = g.tpl == "spiral" ? 4 * .pi : 2 * .pi; push(n, commit: true) }.buttonStyle(PillButton(small: true))
        }
        .padding(14)
        .frame(width: 340)
        .glassRect(20)
        .onAppear { expr = Plots.text(g) }
        .onChange(of: ed.shp) { expr = Plots.text(ed.shpStroke?.geo ?? ShapeGeo()) }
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
            "quad": [("a", "x² term", -5, 5), ("b", "x term", -10, 10), ("c", "Constant", A.ymin! - R, A.ymax! + R)],
            "sin": [("a", "Amplitude", -R, R), ("b", "Frequency", 0, 40 * .pi / Wd), ("c", "Phase", -.pi, .pi), ("d", "Shift up", A.ymin! - R, A.ymax! + R)],
            "exp": [("a", "Scale", -R, R), ("b", "Rate", -5, 5), ("c", "Shift up", A.ymin! - R, A.ymax! + R)]]
        let ps = params[g.tpl == "cos" ? "sin" : (g.tpl ?? "")] ?? []
        return VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Curve").font(.system(size: 15, weight: .bold))
                Spacer()
                Button { ed.eqOpen = false } label: { Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(pal.mut).frame(width: 36, height: 36).contentShape(Rectangle()) }.buttonStyle(.plain)
            }
            FlowRow {
                ForEach([("lin", "Line"), ("quad", "x²"), ("sin", "sin"), ("cos", "cos"), ("exp", "eˣ"), ("custom", "Custom")], id: \.0) { v, l in
                    Button { template(v, A) } label: {
                        Text(l).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 34)
                            .foregroundStyle(g.tpl == v ? .white : pal.ink).background(g.tpl == v ? pal.acc : pal.field, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Text("y =").font(.system(size: 15, weight: .semibold, design: .serif))
                if g.tpl == "custom" {
                    TextField("", text: $expr).font(.system(size: 15, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                        .keyboardType(.asciiCapable)
                        .padding(.horizontal, 10).padding(.vertical, 7).background(pal.field, in: RoundedRectangle(cornerRadius: 9))
                        .overlay(RoundedRectangle(cornerRadius: 9).stroke(bad ? pal.danger : .clear))
                        .onSubmit(applyExpr)
                } else {
                    Text(Plots.text(g)).font(.system(size: 15, design: .monospaced)).lineLimit(1).minimumScaleFactor(0.6)
                }
            }
            ForEach(ps, id: \.0) { k, l, mn, mx in
                let v = value(g, k)
                VStack(spacing: 2) {
                    HStack { Text(l).font(.system(size: 13, weight: .semibold)); Spacer(); Text(String(format: "%.2f", v)).font(.system(size: 13)).monospacedDigit().foregroundStyle(pal.mut) }
                    SafeSlider(value: v, lo: min(mn, v), hi: max(mx, v), live: { set(k, $0, commit: false) }, done: { set(k, $0, commit: true) })
                }
            }
            HStack(spacing: 8) {
                Button("Full width") { var n = g; n.x0 = A.xmin; n.x1 = A.xmax; push(n, commit: true) }.buttonStyle(PillButton(small: true))
            }
        }
        .padding(14)
        .frame(width: 340)
        .glassRect(20)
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
