import SwiftUI

/// The bar over a tapped or freshly snapped shape (prototype `.shpbar`).
struct ShapeBar: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal
    @Binding var axisOpen: Bool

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
            if kind == "axes" { b("Axis settings", on: axisOpen) { axisOpen.toggle() } }
            if kind != nil {
                sep
                b(g?.free == true ? "Grid" : "Grid", icon: g?.free == true ? "lock.open" : "lock") { ed.shapeAction("lockg") }
                if kind == "ellipse" || kind == "rect" { b("Ratio", icon: g?.ratio == true ? "lock" : "lock.open") { ed.shapeAction("lockr") } }
            }
            if s?.raw != nil { sep; b("Freehand") { ed.shapeAction("free") } }
            sep
            Button { ed.shapeAction("del") } label: { Image(systemName: "trash").font(.system(size: 15, weight: .semibold)).foregroundStyle(Color(hex: "#ff6961")).frame(width: 36, height: 36) }.buttonStyle(.plain)
            Button { axisOpen = false; ed.shapeAction("x") } label: { Image(systemName: "xmark").font(.system(size: 14, weight: .semibold)).foregroundStyle(pal.ink).frame(width: 36, height: 36) }.buttonStyle(.plain)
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
    @Binding var open: Bool
    @State private var f: [String: String] = [:]
    @State private var arrows = true
    @State private var labels = true

    var body: some View {
        let g = ed.shpStroke?.geo
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Text("Graph axes").font(.system(size: 15, weight: .bold))
                Spacer()
                Button { open = false } label: { Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(pal.mut).frame(width: 28, height: 28) }.buttonStyle(.plain)
            }
            FlowRow {
                ForEach([("1", "1 quadrant"), ("top", "Top half"), ("right", "Right half"), ("4", "4 quadrants")], id: \.0) { v, l in
                    let q = g.map { ($0.xmin ?? 0) < 0 && ($0.ymin ?? 0) < 0 ? "4" : ($0.xmin ?? 0) < 0 ? "top" : ($0.ymin ?? 0) < 0 ? "right" : "1" }
                    Button { quad(v) } label: {
                        Text(l).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 11).frame(height: 30)
                            .foregroundStyle(q == v ? .white : pal.ink).background(q == v ? pal.acc : pal.field, in: Capsule())
                    }.buttonStyle(.plain)
                }
            }
            row([("xmin", "x from"), ("xmax", "x to"), ("xstep", "x tick every")])
            row([("ymin", "y from"), ("ymax", "y to"), ("ystep", "y tick every")])
            HStack(spacing: 16) {
                Toggle("Arrows", isOn: $arrows).toggleStyle(.button).onChange(of: arrows) { apply() }
                Toggle("Numbers", isOn: $labels).toggleStyle(.button).onChange(of: labels) { apply() }
            }
            .font(.system(size: 14, weight: .semibold))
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
        f = ["xmin": s(g.xmin), "xmax": s(g.xmax), "xstep": s(g.xstep), "ymin": s(g.ymin), "ymax": s(g.ymax), "ystep": s(g.ystep)]
        arrows = g.arrows == true; labels = g.labels == true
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
        for k in ["xmin", "xmax", "xstep", "ymin", "ymax", "ystep"] {
            guard let v = Double(f[k] ?? "") else { continue }
            switch k { case "xmin": g.xmin = v; case "xmax": g.xmax = v; case "xstep": g.xstep = v; case "ymin": g.ymin = v; case "ymax": g.ymax = v; default: g.ystep = v }
        }
        guard g.xmax! > g.xmin!, g.ymax! > g.ymin! else { load(); return }
        g.arrows = arrows; g.labels = labels
        ed.applyShape(Shapes.withGeo(s, grown(o, g)), commit: true, label: "Axes edited")
    }

    func quad(_ q: String) {
        guard let s = ed.shpStroke, let o = s.geo else { return }
        var g = o
        let xm = abs(o.xmax ?? 1), ym = abs(o.ymax ?? 1)
        g.xmin = (q == "top" || q == "4") ? -xm : 0
        g.ymin = (q == "right" || q == "4") ? -ym : 0
        if g.xmax! <= 0 { g.xmax = abs(o.xmin ?? 1) }
        if g.ymax! <= 0 { g.ymax = abs(o.ymin ?? 1) }
        ed.applyShape(Shapes.withGeo(s, grown(o, g)), commit: true, label: "Axes: quadrants")
        load()
    }
}
