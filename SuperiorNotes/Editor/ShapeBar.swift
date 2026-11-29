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

/// Graph axis settings: quadrants, ranges, tick spacing, arrows, numbers (prototype equation panel for axes).
struct AxisPanel: View {
    @ObservedObject var ed: EditorController
    @Environment(\.pal) var pal
    @State private var f: [String: String] = [:]
    @State private var arrows = true
    @State private var labels = true
    @State private var angles = true
    @State private var pia = false

    var body: some View {
        let g = ed.shpStroke?.geo
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Graph axes").font(.system(size: 15, weight: .bold))
                Spacer()
                Button { ed.eqOpen = false } label: { Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(pal.mut).frame(width: 28, height: 28) }.buttonStyle(.plain)
            }
            FlowRow {
                ForEach([("1", "1 quadrant"), ("top", "Top half"), ("right", "Right half"), ("4", "4 quadrants"), ("polar", "Polar")], id: \.0) { v, l in
                    let q = g.map { $0.polar == true ? "polar" : ($0.xmin ?? 0) < 0 && ($0.ymin ?? 0) < 0 ? "4" : ($0.xmin ?? 0) < 0 ? "top" : ($0.ymin ?? 0) < 0 ? "right" : "1" }
                    Button { quad(v) } label: {
                        Text(l).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 11).frame(height: 30)
                            .foregroundStyle(q == v ? .white : pal.ink).background(q == v ? pal.acc : pal.field, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            if g?.polar == true {
                row([("rmax", "r max"), ("rstep", "Ring every"), ("tstep", "Angle every °")])
                HStack(spacing: 16) {
                    Toggle("Numbers", isOn: $labels).toggleStyle(.button).onChange(of: labels) { apply() }
                    Toggle("Angles", isOn: $angles).toggleStyle(.button).onChange(of: angles) { apply() }
                    Toggle("π", isOn: $pia).toggleStyle(.button).onChange(of: pia) { apply() }
                }
                .font(.system(size: 14, weight: .semibold))
            } else {
                row([("xmin", "x from"), ("xmax", "x to"), ("xstep", "x tick every")])
                row([("ymin", "y from"), ("ymax", "y to"), ("ystep", "y tick every")])
                HStack(spacing: 16) {
                    Toggle("Arrows", isOn: $arrows).toggleStyle(.button).onChange(of: arrows) { apply() }
                    Toggle("Numbers", isOn: $labels).toggleStyle(.button).onChange(of: labels) { apply() }
                }
                .font(.system(size: 14, weight: .semibold))
            }
        }
        .padding(14)
        .frame(width: 330)
        .glassRect(20)
        .onAppear(perform: load)
        .onChange(of: ed.shp) { load() }
    }

    func row(_ items: [(String, String)]) -> some View {
        HStack(spacing: 8) {
            ForEach(items, id: \.0) { k, l in
                VStack(alignment: .leading, spacing: 4) {
                    Text(l).font(.system(size: 12, weight: .semibold)).foregroundStyle(pal.mut)
                    TextField("", text: Binding(get: { f[k] ?? "" }, set: { f[k] = $0 }))
                        .keyboardType(.numbersAndPunctuation).font(.system(size: 15)).monospacedDigit()
                        .padding(.horizontal, 10).padding(.vertical, 7).background(pal.field, in: RoundedRectangle(cornerRadius: 9))
                        .onSubmit(apply)
                }
            }
        }
    }

    func load() {
        guard let g = ed.shpStroke?.geo else { return }
        func s(_ v: Double?) -> String { guard let v else { return "" }; return v == v.rounded() ? String(Int(v)) : String(v) }
        f = ["xmin": s(g.xmin), "xmax": s(g.xmax), "xstep": s(g.xstep), "ymin": s(g.ymin), "ymax": s(g.ymax), "ystep": s(g.ystep),
             "rmax": s(g.xmax), "rstep": s(g.xstep), "tstep": s(g.tstep ?? 30)]
        arrows = g.arrows == true; labels = g.labels == true; angles = g.angles != false; pia = g.pia == true
    }

    /// New ranges grow or shrink the graph while keeping the same size per unit.
    func grown(_ o: ShapeGeo, _ g0: ShapeGeo) -> ShapeGeo {
        var g = g0
        let m = Shapes.AxMap(g: o)
        g.ox = m.X(g.xmin!); g.xe = m.X(g.xmax!); g.oy = m.Y(g.ymin!); g.ye = m.Y(g.ymax!)
        return g
    }

    func apply() {
        guard let s = ed.shpStroke, let o = s.geo else { return }
        var g = o
        if o.polar == true {
            guard let rm = Double(f["rmax"] ?? ""), rm > 0, rm.isFinite, rm < 1e6 else { load(); return }
            let rs = Double(f["rstep"] ?? "") ?? 0, ts = Double(f["tstep"] ?? "") ?? 0
            g.xmin = -rm; g.xmax = rm; g.ymin = -rm; g.ymax = rm
            g.xstep = rs > 0 && rm / rs < 400 ? rs : 0; g.ystep = g.xstep; g.tstep = ts >= 1 ? ts : 0
            let b = Shapes.polarBox(o, rm); g.ox = b.ox; g.xe = b.xe; g.oy = b.oy; g.ye = b.ye
            g.labels = labels; g.angles = angles; g.pia = pia
            ed.applyShape(Shapes.withGeo(s, g), commit: true, label: "Axes edited")
            return
        }
        for k in ["xmin", "xmax", "xstep", "ymin", "ymax", "ystep"] {
            guard let v = Double(f[k] ?? "") else { continue }
            switch k { case "xmin": g.xmin = v; case "xmax": g.xmax = v; case "xstep": g.xstep = v; case "ymin": g.ymin = v; case "ymax": g.ymax = v; default: g.ystep = v }
        }
        guard g.xmax! > g.xmin!, g.ymax! > g.ymin!, g.xstep ?? 1 > 0, g.ystep ?? 1 > 0,
              (g.xmax! - g.xmin!) / (g.xstep ?? 1) < 400, (g.ymax! - g.ymin!) / (g.ystep ?? 1) < 400 else { load(); return }
        g.arrows = arrows; g.labels = labels
        ed.applyShape(Shapes.withGeo(s, grown(o, g)), commit: true, label: "Axes edited")
    }

    func quad(_ q: String) {
        guard let s = ed.shpStroke, let o = s.geo else { return }
        var g = o
        if q == "polar" {
            guard o.polar != true else { return }
            let r = max(abs(o.xmin ?? 0), abs(o.xmax ?? 0), abs(o.ymin ?? 0), abs(o.ymax ?? 0), 1)
            g.polar = true; g.arrows = false; g.xmin = -r; g.xmax = r; g.ymin = -r; g.ymax = r
            g.xstep = o.xstep ?? 1; g.ystep = g.xstep; g.tstep = o.tstep ?? 30
            var o2 = o; Shapes.normAxes(&o2)
            let b = Shapes.polarBox(o2, r); g.ox = b.ox; g.xe = b.xe; g.oy = b.oy; g.ye = b.ye
            ed.applyShape(Shapes.withGeo(s, g), commit: true, label: "Axes: polar"); load(); return
        }
        if o.polar == true { g.polar = false; g.arrows = true }
        let xm = abs(o.xmax ?? 1), ym = abs(o.ymax ?? 1)
        g.xmin = (q == "top" || q == "4") ? -xm : 0
        g.ymin = (q == "right" || q == "4") ? -ym : 0
        if g.xmax! <= 0 { g.xmax = abs(o.xmin ?? 1) }
        if g.ymax! <= 0 { g.ymax = abs(o.ymin ?? 1) }
        ed.applyShape(Shapes.withGeo(s, grown(o, g)), commit: true, label: "Axes: quadrants")
        load()
    }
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
                Button { ed.eqOpen = false } label: { Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(pal.mut).frame(width: 28, height: 28) }.buttonStyle(.plain)
            }
            FlowRow {
                ForEach([("pcirc", "Circle"), ("rose", "Rose"), ("card", "Cardioid"), ("spiral", "Spiral"), ("custom", "Custom")], id: \.0) { v, l in
                    Button { polarTemplate(v, RR) } label: {
                        Text(l).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 11).frame(height: 30)
                            .foregroundStyle(g.tpl == v ? .white : pal.ink).background(g.tpl == v ? pal.acc : pal.field, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Text("r =").font(.system(size: 15, weight: .semibold, design: .serif))
                TextField("", text: $expr).font(.system(size: 15, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 10).padding(.vertical, 7).background(pal.field, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(bad ? pal.danger : .clear))
                    .onSubmit(applyExpr)
            }
            ForEach(P[g.tpl ?? ""] ?? [], id: \.0) { k, l, mn, mx in
                let v = value(g, k)
                VStack(spacing: 2) {
                    HStack { Text(l).font(.system(size: 13, weight: .semibold)); Spacer(); Text(String(format: k == "b" ? "%.0f" : "%.2f", v)).font(.system(size: 13)).monospacedDigit().foregroundStyle(pal.mut) }
                    Slider(value: Binding(get: { v }, set: { set(k, k == "b" ? $0.rounded() : $0, commit: false) }), in: min(mn, v)...max(mx, v, mn + 0.01),
                           onEditingChanged: { if !$0 { set(k, value(ed.shpStroke?.geo ?? g, k), commit: true) } })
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
                Button { ed.eqOpen = false } label: { Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(pal.mut).frame(width: 28, height: 28) }.buttonStyle(.plain)
            }
            FlowRow {
                ForEach([("lin", "Line"), ("quad", "x²"), ("sin", "sin"), ("cos", "cos"), ("exp", "eˣ"), ("custom", "Custom")], id: \.0) { v, l in
                    Button { template(v, A) } label: {
                        Text(l).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 11).frame(height: 30)
                            .foregroundStyle(g.tpl == v ? .white : pal.ink).background(g.tpl == v ? pal.acc : pal.field, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            HStack(spacing: 8) {
                Text("y =").font(.system(size: 15, weight: .semibold, design: .serif))
                TextField("", text: $expr).font(.system(size: 15, design: .monospaced)).textInputAutocapitalization(.never).autocorrectionDisabled()
                    .padding(.horizontal, 10).padding(.vertical, 7).background(pal.field, in: RoundedRectangle(cornerRadius: 9))
                    .overlay(RoundedRectangle(cornerRadius: 9).stroke(bad ? pal.danger : .clear))
                    .onSubmit(applyExpr)
            }
            ForEach(ps, id: \.0) { k, l, mn, mx in
                let v = value(g, k)
                VStack(spacing: 2) {
                    HStack { Text(l).font(.system(size: 13, weight: .semibold)); Spacer(); Text(String(format: "%.2f", v)).font(.system(size: 13)).monospacedDigit().foregroundStyle(pal.mut) }
                    Slider(value: Binding(get: { v }, set: { set(k, $0, commit: false) }), in: min(mn, v)...max(mx, v), onEditingChanged: { if !$0 { set(k, value(ed.shpStroke?.geo ?? g, k), commit: true) } })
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

    func value(_ g: ShapeGeo, _ k: String) -> Double { k == "a" ? g.a ?? 0 : k == "b" ? g.b ?? 0 : k == "c" ? g.c ?? 0 : g.d ?? 0 }
    func set(_ k: String, _ v: Double, commit: Bool) {
        guard var g = ed.shpStroke?.geo else { return }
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
