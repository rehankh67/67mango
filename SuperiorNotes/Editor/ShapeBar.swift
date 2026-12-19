import SwiftUI
import UniformTypeIdentifiers

/// The bar over a tapped or freshly snapped shape: its shape symbols up front, then copy, cut, paste, duplicate,
/// style, and everything else under •••. (Graphs and curves have their own cards instead.)
struct ShapeBar: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal
    @State private var styling = false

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
                    Button { ed.shapeCopy() } label: { icon("doc.on.doc") }.buttonStyle(.plain).accessibilityLabel("Copy")
                    Button { ed.shapeCut() } label: { icon("scissors") }.buttonStyle(.plain).accessibilityLabel("Cut")
                    Button { ed.shapePaste() } label: { icon("doc.on.clipboard") }.buttonStyle(.plain).accessibilityLabel("Paste")
                        .disabled(EditorController.clips.isEmpty)
                    Button { ed.shapeDuplicate() } label: { icon("plus.square.on.square") }.buttonStyle(.plain).accessibilityLabel("Duplicate")
                    Divider().frame(height: 22).padding(.horizontal, 2)
                    Button { styling.toggle() } label: {
                        Circle().fill(Color(hex: s?.color ?? "#1d1d1f")).frame(width: 22, height: 22)
                            .overlay(Circle().stroke(Color.white, lineWidth: 2)).overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1).padding(-2))
                            .frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Style")
                    .popover(isPresented: $styling, arrowEdge: .bottom) {
                        ShapeStyle(ed: ed).frame(width: 290).presentationCompactAdaptation(.popover).popSurface().environmentObject(set)
                    }
                    Menu {
                        if kind != nil && kind != "plot" && kind != "fill" {
                            Toggle(isOn: Binding(get: { g?.free != true }, set: { _ in ed.shapeAction("lockg") })) { Label("Snap to grid", systemImage: "grid") }
                            if kind == "ellipse" || kind == "rect" {
                                Toggle(isOn: Binding(get: { g?.ratio == true }, set: { _ in ed.shapeAction("lockr") })) { Label("Keep proportions", systemImage: "aspectratio") }
                            }
                        }
                        if let o = s?.orig, o != kind, !["ellipse", "rect", "line", "sine"].contains(o) {
                            Button(["axes": "Back to axes", "poly": "Back to polygon"][o] ?? "Back to original", systemImage: "arrow.uturn.backward") { ed.shapeAction("orig") }
                        }
                        if s?.raw != nil { Button("Back to freehand", systemImage: "scribble") { ed.shapeAction("free") } }
                        Divider()
                        Button("Bring to front", systemImage: "square.3.layers.3d.top.filled") { ed.shapeArrange(front: true) }
                        Button("Send to back", systemImage: "square.3.layers.3d.bottom.filled") { ed.shapeArrange(front: false) }
                        Divider()
                        Button("Copy as image", systemImage: "photo.on.rectangle") { ed.shapeCopyImage() }
                        Button("Comment", systemImage: "text.bubble") {
                            if let sh = ed.shp, let st = ed.shpStroke { let b = Geo.bb(st); ed.closeShape(); ed.cmNew(sh.page, b, "#c9a3ff", sid: nil) }
                        }
                        if !set.t.aiOff { Button("Ask AI", systemImage: "sparkle") { ed.askAboutShape() } }
                    } label: { icon("ellipsis") }
                    .accessibilityLabel("More")
                    Button { ed.shapeAction("x") } label: { icon("checkmark") }.buttonStyle(.plain).accessibilityLabel("Done")
                }
                .padding(.horizontal, 4)
                .surface(in: Capsule())

                Button(role: .destructive) { ed.shapeAction("del") } label: {
                    Image(systemName: "trash").font(.system(size: 16, weight: .semibold)).foregroundStyle(.red).frame(width: 44, height: 44).contentShape(Circle())
                }
                .buttonStyle(.plain).surface(in: Circle()).accessibilityLabel("Delete shape")
            }
        }
    }
    func icon(_ sf: String, on: Bool = false) -> some View {
        Image(systemName: sf).font(.system(size: 16, weight: .semibold))
            .foregroundStyle(on ? Color.accentColor : Color.primary)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}

/// Colour, line width and dashes for the open shape.
struct ShapeStyle: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @State private var w: Double?
    var body: some View {
        let s = ed.shpStroke
        VStack(alignment: .leading, spacing: 12) {
            Text("Colour").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 8), spacing: 6) {
                ForEach(Ink.penColors + set.t.cpen, id: \.self) { c in
                    Button { ed.shapeRestyle(color: c) } label: { Swatch(hex: c, on: c.lowercased() == s?.color.lowercased(), size: 28) }.buttonStyle(.plain)
                }
            }
            Text("Line width").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            SafeSlider(value: w ?? s?.w ?? 2, lo: 0.5, hi: 12, curve: 1.6, live: { w = $0 }, done: { v in ed.shapeRestyle(width: v); w = nil })
            if ["rect", "ellipse", "poly"].contains(s?.kind ?? "") || (s?.kind == nil && s?.shape == true) {
                Text("Fill").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 8), spacing: 6) {
                    Button { ed.shapeFill(nil) } label: {
                        Circle().stroke(Color.secondary, lineWidth: 1.5).frame(width: 26, height: 26).overlay(Rectangle().fill(Color.red).frame(width: 1.5, height: 30).rotationEffect(.degrees(45)))
                    }.buttonStyle(.plain).accessibilityLabel("No fill")
                    ForEach(EditorController.fillColors + [s?.color ?? "#1d1d1f"], id: \.self) { c in
                        Button { ed.shapeFill(c) } label: { Swatch(hex: c, on: c.lowercased() == s?.fl?.lowercased(), size: 28) }.buttonStyle(.plain)
                    }
                }
            }
            if ed.nb.isBoard, !ed.boardColors.isEmpty {
                Text("On this board").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 8), spacing: 6) {
                    ForEach(ed.boardColors, id: \.self) { c in Button { ed.shapeRestyle(color: c) } label: { Swatch(hex: c, on: false, size: 28) }.buttonStyle(.plain) }
                }
            }
            Picker("Line", selection: Binding(get: { s?.dash ?? "solid" }, set: { ed.shapeRestyle(dash: $0) })) {
                Text("Solid").tag("solid"); Text("Dashed").tag("dash"); Text("Dotted").tag("dot")
            }
            .pickerStyle(.segmented)
        }
        .padding(16)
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
                    .presentationCompactAdaptation(.popover).popSurface()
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
    var back: (() -> Void)? = nil
    @ViewBuilder let content: C
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                if let back {
                    Button(action: back) { Image(systemName: "chevron.left").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30) }
                        .buttonStyle(.bordered).buttonBorderShape(.circle).accessibilityLabel("Graph")
                }
                Text(title).font(.title3.weight(.semibold))
                Spacer()
                Button(action: close) { Image(systemName: "xmark").font(.system(size: 13, weight: .bold)).frame(width: 30, height: 30) }
                    .buttonStyle(.bordered).buttonBorderShape(.circle).accessibilityLabel("Close")
            }
            content
        }
        .padding(16)
        .frame(width: 330)
        .surface(in: RoundedRectangle(cornerRadius: UIK.panel, style: .continuous))
    }
}

struct AxisPanel: View {
    @ObservedObject var ed: EditorController
    @Environment(\.pal) var pal
    static let steps: [Double] = [0.1, 0.2, 0.25, 0.5, 1, 2, 2.5, 5, 10, 20, 25, 50, 100]
    static let angleSteps: [Double] = [10, 15, 30, 45, 60, 90]
    @State private var base: ShapeGeo?      // geometry when the current drag started (keeps per-unit size)
    @State private var naming = false

    var geo: ShapeGeo? { guard var g = ed.shpStroke?.geo else { return nil }; Shapes.normAxes(&g); return g }
    static let layouts: [(String, String, String)] = [("1", "Quadrant I", "chart.xyaxis.line"), ("top", "Top half", "rectangle.tophalf.inset.filled"),
                                                      ("right", "Right half", "rectangle.righthalf.inset.filled"), ("4", "All four", "plus"), ("polar", "Polar", "circle.dotted")]

    /// A small glass card that sits on top of the graph: layout and tick spacing, the ranges, then on/off chips.
    var body: some View {
        let g = geo ?? ShapeGeo()
        let polar = g.polar == true
        let q = polar ? "polar" : (g.xmin ?? 0) < 0 && (g.ymin ?? 0) < 0 ? "4" : (g.xmin ?? 0) < 0 ? "top" : (g.ymin ?? 0) < 0 ? "right" : "1"
        let lay = Self.layouts.first { $0.0 == q } ?? Self.layouts[0]
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Menu {
                    Picker("Layout", selection: Binding(get: { q }, set: { quad($0) })) {
                        ForEach(Self.layouts, id: \.0) { l in Label(l.1, systemImage: l.2).tag(l.0) }
                    }
                } label: { chip(lay.1 + "  \u{2304}", icon: lay.2, on: false, bold: true) }
                Spacer(minLength: 6)
                if polar {
                    Text("Rings every").font(.subheadline).foregroundStyle(.secondary)
                    stepMenu(g.xstep ?? 1, Self.steps) { v in edit(true) { $0.xstep = v; $0.ystep = v } }
                } else {
                    Text("Ticks every").font(.subheadline).foregroundStyle(.secondary)
                    let same = abs((g.xstep ?? 1) - (g.ystep ?? 1)) < 1e-9
                    Menu {
                        ForEach(Self.steps, id: \.self) { v in Button(fmt(v)) { edit(true) { $0.xstep = v; $0.ystep = v } } }
                        Divider()
                        Menu("x only") { ForEach(Self.steps, id: \.self) { v in Button(fmt(v) + (g.pix == true ? "π" : "")) { edit(true) { $0.xstep = v } } } }
                        Menu("y only") { ForEach(Self.steps, id: \.self) { v in Button(fmt(v)) { edit(true) { $0.ystep = v } } } }
                    } label: { chip(same ? fmt(g.xstep ?? 1) + (g.pix == true ? "π" : "") + "  \u{2304}" : "x \(fmt(g.xstep ?? 1)) · y \(fmt(g.ystep ?? 1))  \u{2304}", on: false, bold: true) }
                }
                more(g, polar: polar)
                Button { ed.closeShape() } label: {
                    Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 34, height: 34).background(Color.accentColor, in: Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Done")
            }
            if polar {
                HStack(spacing: 8) {
                    Text("Radius").font(.subheadline).foregroundStyle(.secondary)
                    NumField(value: abs(g.xmax ?? 5), lo: 0.1, hi: 1000) { v in edit(true) { $0.polarR(v) } }
                    Spacer(minLength: 10)
                    Text("Angles every").font(.subheadline).foregroundStyle(.secondary)
                    stepMenu(g.tstep ?? 30, Self.angleSteps, unit: "°") { v in edit(true) { $0.tstep = v } }
                }
            } else {
                HStack(spacing: 7) {
                    letter("x")
                    NumField(value: g.xmin ?? 0, lo: -1e5, hi: 1e5) { v in edit(true) { $0.xmin = v } }
                    Text("to").font(.subheadline).foregroundStyle(.secondary)
                    NumField(value: g.xmax ?? 10, lo: -1e5, hi: 1e5) { v in edit(true) { $0.xmax = v } }
                    Spacer().frame(width: 18)
                    letter("y")
                    NumField(value: g.ymin ?? 0, lo: -1e5, hi: 1e5) { v in edit(true) { $0.ymin = v } }
                    Text("to").font(.subheadline).foregroundStyle(.secondary)
                    NumField(value: g.ymax ?? 10, lo: -1e5, hi: 1e5) { v in edit(true) { $0.ymax = v } }
                }
            }
            FlowRow(spacing: 7) {
                if polar {
                    toggle("Numbers", g.labels == true) { v in edit(true) { $0.labels = v } }
                    toggle("Angles", g.angles != false) { v in edit(true) { $0.angles = v } }
                    toggle("Angles in π", g.pia == true) { v in edit(true) { $0.pia = v } }
                    toggle("Rings", g.rings != false) { v in edit(true) { $0.rings = v } }
                    toggle("Ticks", g.ticks != false) { v in edit(true) { $0.ticks = v } }
                } else {
                    toggle("Arrows", g.arrows == true) { v in edit(true) { $0.arrows = v } }
                    toggle("Numbers", g.labels == true) { v in edit(true) { $0.labels = v } }
                    toggle("Ticks", g.ticks != false) { v in edit(true) { $0.ticks = v } }
                    toggle("Grid", g.grid == true) { v in edit(true) { $0.grid = v } }
                    toggle("x in π", g.pix == true) { v in edit(true) { $0.pix = v; if v { $0.setX(2 * .pi); $0.xstep = 0.5 } else { $0.xstep = 1 } } }
                    toggle("Names", !(g.xname ?? "").isEmpty || !(g.yname ?? "").isEmpty) { v in
                        edit(true) { $0.xname = v ? (xn.isEmpty ? "x" : xn) : nil; $0.yname = v ? (yn.isEmpty ? "y" : yn) : nil }
                    }
                }
                Button { addEquation(g) } label: {
                    Text(polar ? "+ r =" : "+ y =").font(.system(size: 14, weight: .semibold, design: .serif)).italic()
                        .foregroundStyle(Color.accentColor).padding(.horizontal, 13).frame(height: 34)
                        .background(Color.accentColor.opacity(0.12), in: Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(14)
        .frame(width: 480)
        .surface(in: RoundedRectangle(cornerRadius: 22, style: .continuous))
        .onAppear { xn = geo?.xname ?? ""; yn = geo?.yname ?? "" }
        .onChange(of: ed.shp) { xn = geo?.xname ?? ""; yn = geo?.yname ?? "" }
        .alert("Axis names", isPresented: $naming) {
            TextField("x axis", text: $xn); TextField("y axis", text: $yn)
            Button("Cancel", role: .cancel) {}
            Button("Done") { edit(true) { $0.xname = xn.isEmpty ? nil : xn; $0.yname = yn.isEmpty ? nil : yn } }
        }
    }

    @ViewBuilder func more(_ g: ShapeGeo, polar: Bool) -> some View {
        Menu {
            Picker("Number size", selection: Binding(get: { g.fs ?? 11 }, set: { v in edit(true) { $0.fs = v } })) {
                Text("Small numbers").tag(9.0); Text("Medium numbers").tag(11.0); Text("Large numbers").tag(14.0)
            }
            if !polar { Button("Axis names…", systemImage: "character.cursor.ibeam") { xn = g.xname ?? "x"; yn = g.yname ?? "y"; naming = true } }
            Toggle(isOn: Binding(get: { g.free != true }, set: { _ in ed.shapeAction("lockg") })) { Label("Snap to grid", systemImage: "grid") }
            Divider()
            Button("Copy", systemImage: "doc.on.doc") { ed.shapeCopy() }
            Button("Duplicate", systemImage: "plus.square.on.square") { ed.shapeDuplicate() }
            Button("Copy as image", systemImage: "photo.on.rectangle") { ed.shapeCopyImage() }
            Button("Bring to front", systemImage: "square.3.layers.3d.top.filled") { ed.shapeArrange(front: true) }
            Divider()
            Button("Delete graph", systemImage: "trash", role: .destructive) { ed.shapeAction("del") }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.primary)
                .frame(width: 34, height: 34).background(Color.primary.opacity(0.08), in: Circle())
        }
        .accessibilityLabel("More")
    }
    func letter(_ t: String) -> some View { Text(t).font(.system(size: 18, design: .serif)).italic().frame(width: 16) }
    func chip(_ t: String, icon: String? = nil, on: Bool, bold: Bool = false) -> some View {
        HStack(spacing: 6) {
            if let icon { Image(systemName: icon).font(.system(size: 13, weight: .semibold)) }
            Text(t).font(.system(size: 14, weight: bold ? .semibold : .medium)).lineLimit(1)
        }
        .foregroundStyle(on ? Color.white : Color.primary)
        .padding(.horizontal, 12).frame(height: 34)
        .background(on ? Color.accentColor : Color.primary.opacity(0.08), in: Capsule())
    }
    func toggle(_ t: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Button { set(!on) } label: { chip(t, on: on) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    func stepMenu(_ v: Double, _ list: [Double], unit: String = "", _ set: @escaping (Double) -> Void) -> some View {
        Menu { ForEach(list, id: \.self) { x in Button(fmt(x) + unit) { set(x) } } } label: { chip(fmt(v) + unit + "  \u{2304}", on: false, bold: true) }
    }
    @State private var xn = ""
    @State private var yn = ""

    /// A name typed for an axis (saved when you press return or leave the field).
    func nameField(_ ph: String, _ b: Binding<String>, _ save: @escaping (String?) -> Void) -> some View {
        TextField(ph, text: b).multilineTextAlignment(.trailing).frame(width: 120).submitLabel(.done)
            .onSubmit { save(b.wrappedValue.isEmpty ? nil : b.wrappedValue) }
            .onDisappear { save(b.wrappedValue.isEmpty ? nil : b.wrappedValue) }
    }

    /// The curves on this graph (tap one to edit it) and a way to type a new one.
    @ViewBuilder func curvesGroup(_ g: ShapeGeo) -> some View {
        let page = ed.shp?.page ?? 0
        let curves = page < ed.nb.pages.count ? ed.nb.pages[page].strokes.filter { $0.kind == "plot" && $0.geo?.gid == g.gid } : []
        MathGroup {
            ForEach(curves, id: \.id) { c in
                Button { ed.openShape(c.id) } label: {
                    VStack(spacing: 0) {
                        HStack(spacing: 10) {
                            Circle().fill(Color(hex: c.color)).frame(width: 10, height: 10)
                            Text((g.polar == true ? "r = " : "y = ") + Plots.pretty(Plots.text(c.geo ?? ShapeGeo()), polar: g.polar == true))
                                .font(.system(.body, design: .serif).italic()).lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Color.primary)
                            Spacer(minLength: 8)
                            Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(.tertiary)
                        }
                        .padding(.horizontal, 14).frame(minHeight: 46)
                        Divider().padding(.leading, 14)
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
            Button { addEquation(g) } label: {
                Label("Equation", systemImage: "plus").font(.body.weight(.semibold))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(minHeight: 46).contentShape(Rectangle())
            }
            .buttonStyle(.plain).foregroundStyle(Color.accentColor)
        }
    }

    /// A new typed curve across the whole graph, opened with the keypad up.
    func addEquation(_ A: ShapeGeo) {
        guard let s = ed.shpStroke, let sh = ed.shp else { return }
        var g = ShapeGeo(); g.tpl = "custom"; g.gid = A.gid
        if A.polar == true { g.polar = true; g.expr = "\(fmt(abs(A.xmax ?? 5) / 2))"; g.t0 = 0; g.t1 = 2 * .pi }
        else { g.expr = "x"; g.x0 = A.xmin; g.x1 = A.xmax }
        Settings.shared.t.graph.applyCurve(&g)
        var c = Stroke(); c.tool = "pen"; c.color = Settings.shared.t.pen.color; c.w = max(1.6, Settings.shared.t.pen.w)
        c.kind = "plot"; c.shape = true; c.closed = false; c.orig = "plot"; c.geo = g; c.pts = [0, 0, 0.5]
        let n = Plots.place(c, on: A)
        guard n.pts.count >= 6 else { return }
        _ = s
        ed.addCurve(n, page: sh.page)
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

    /// Docked under its graph, all glass: the equation (blue numbers you can drag), the curve's type, and a
    /// calculator keypad while you type.
    var body: some View {
        let g = ed.shpStroke?.geo ?? ShapeGeo()
        let polar = g.polar == true
        var A = axes ?? ShapeGeo(xmin: 0, xmax: 10, ymin: 0, ymax: 10)
        let _ = Shapes.normAxes(&A)
        let ps = params(g, A)
        let trig = g.tpl == "sin" || g.tpl == "cos" || (g.tpl == "custom" && ["sin", "cos", "tan"].contains(where: { (g.expr ?? "").contains($0) }))
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 8) {
                Circle().fill(Color(hex: ed.shpStroke?.color ?? "#007aff")).frame(width: 14, height: 14)
                    .overlay(Circle().stroke(Color.white, lineWidth: 2))
                if typing {
                    Text("Typing the equation").font(.subheadline).foregroundStyle(.secondary)
                } else {
                    Button { startTyping(g) } label: {
                        Text((polar ? "r = " : "y = ") + Plots.pretty(Plots.text(g), polar: polar))
                            .font(.system(size: 24, design: .serif)).italic().lineLimit(1).minimumScaleFactor(0.45)
                            .foregroundStyle(Color.primary).frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(.plain).accessibilityHint("Type the equation")
                }
                Spacer(minLength: 4)
                if !polar { roundBtn("circle.dotted", on: g.keyPts == true, label: "Mark points") { var n = g; n.keyPts = g.keyPts == true ? nil : true; push(n, commit: true); Settings.shared.t.graph.keyPts = n.keyPts == true } }
                roundBtn("textformat", on: g.eqLabel == true, label: "Show the equation on the graph") { var n = g; n.eqLabel = g.eqLabel == true ? nil : true; push(n, commit: true); Settings.shared.t.graph.eqLabel = n.eqLabel == true }
                if trig {
                    Button { var n = g; n.deg = g.deg == true ? nil : true; push(n, commit: true); Settings.shared.t.graph.deg = n.deg == true } label: {
                        Text("deg").font(.system(size: 13, weight: .semibold)).foregroundStyle(g.deg == true ? Color.white : Color.primary)
                            .frame(width: 38, height: 38).background(g.deg == true ? Color.accentColor : Color.primary.opacity(0.08), in: Circle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Degrees")
                }
                Menu {
                    if polar { Button("Full turn", systemImage: "arrow.clockwise") { var n = g; n.t0 = 0; n.t1 = g.tpl == "spiral" ? 4 * .pi : 2 * .pi; push(n, commit: true) } }
                    else { Button("Stretch across graph", systemImage: "arrow.left.and.right") { var n = g; n.x0 = A.xmin; n.x1 = A.xmax; push(n, commit: true) } }
                    Button("Graph settings", systemImage: "chart.xyaxis.line") { backToGraph() }
                    Button("Copy as image", systemImage: "photo.on.rectangle") { ed.shapeCopyImage() }
                    Divider()
                    Button("Delete curve", systemImage: "trash", role: .destructive) { ed.shapeAction("del") }
                } label: {
                    Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.primary)
                        .frame(width: 38, height: 38).background(Color.primary.opacity(0.08), in: Circle())
                }
                .accessibilityLabel("More")
                Button { if typing { applyExpr(); if !bad { typing = false } } else { ed.closeShape() } } label: {
                    Image(systemName: "checkmark").font(.system(size: 15, weight: .bold)).foregroundStyle(.white)
                        .frame(width: 38, height: 38).background(Color.accentColor, in: Circle())
                }
                .buttonStyle(.plain).accessibilityLabel("Done")
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 6) {
                    let types: [(String, String)] = polar ? [("pcirc", "Circle"), ("rose", "Rose"), ("card", "Cardioid"), ("spiral", "Spiral"), ("custom", "Custom")]
                        : [("lin", "Line"), ("quad", "Parabola"), ("sin", "Sine"), ("cos", "Cosine"), ("exp", "Exponential"), ("custom", "Custom")]
                    ForEach(types, id: \.0) { t in
                        let on = (g.tpl ?? (polar ? "pcirc" : "lin")) == t.0
                        Button { if t.0 == "custom" { startTyping(g) } else if polar { polarTemplate(t.0, abs(A.xmax ?? 5)) } else { template(t.0, A) } } label: {
                            Text(t.1).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? Color.white : Color.primary)
                                .padding(.horizontal, 13).frame(height: 34).background(on ? Color.accentColor : Color.primary.opacity(0.08), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                    if !polar {
                        Button { ed.openFit() } label: {
                            Text("Fit to points  \u{203A}").font(.system(size: 14, weight: .semibold)).foregroundStyle(Color.accentColor)
                                .padding(.horizontal, 13).frame(height: 34).background(Color.accentColor.opacity(0.12), in: Capsule())
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            if typing {
                MathKeypad(expr: $expr, polar: polar, deg: g.deg == true, live: { preview($0) }) { applyExpr(); if !bad { typing = false } }
            } else if !ps.isEmpty {
                FlowRow(spacing: 7) {
                    ForEach(Array(ps.enumerated()), id: \.offset) { _, p in
                        let (k, l, step, lo, hi) = p
                        DragNum(label: l, value: value(g, k), step: step, lo: lo, hi: hi) { v, done in set(k, v, commit: done) }
                    }
                }
            }
        }
        .padding(14)
        .frame(width: 600)
        .surface(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .onAppear { expr = Plots.text(g); openTyping() }
        .onChange(of: ed.shp) { expr = Plots.text(ed.shpStroke?.geo ?? ShapeGeo()); typing = false; openTyping() }
        .onChange(of: typing) { _, now in if !now { settle() } }
    }
    /// The numbers of the curve's type that you can drag: key, name, step, lowest, highest.
    func params(_ g: ShapeGeo, _ A: ShapeGeo) -> [(String, String, Double, Double, Double)] {
        let y0 = A.ymin ?? 0, y1 = A.ymax ?? 10, x0 = A.xmin ?? 0, x1 = A.xmax ?? 10
        let R = max(y1 - y0, 0.01), Wd = max(x1 - x0, 0.01), RR = abs(A.xmax ?? 5)
        func p(_ k: String, _ l: String, _ lo: Double, _ hi: Double, int: Bool = false) -> (String, String, Double, Double, Double) {
            (k, l, int ? 1 : MathStep.nice(hi - lo), int ? 1 : lo - (hi - lo) * 4, int ? 24 : hi + (hi - lo) * 4)
        }
        if g.polar == true {
            switch g.tpl ?? "pcirc" {
            case "pcirc": return [p("a", "Radius", 0, RR)]
            case "rose": return [p("a", "Size", 0, RR), p("b", "Petals", 1, 12, int: true)]
            case "card": return [p("a", "Size", 0, RR / 2)]
            case "spiral": return [p("a", "Growth", 0, RR / .pi)]
            default: return []
            }
        }
        switch g.tpl == "cos" ? "sin" : (g.tpl ?? "") {
        case "lin": return [p("a", "Slope", -10, 10), p("b", "Intercept", y0 - R, y1 + R)]
        case "quad": return [p("a", "x\u{00B2}", -5, 5), p("b", "x", -10, 10), p("c", "Constant", y0 - R, y1 + R)]
        case "sin": return [p("a", "Amplitude", -R, R), p("b", "Frequency", 0, 40 * .pi / Wd), p("c", "Phase", -.pi, .pi), p("d", "Shift up", y0 - R, y1 + R)]
        case "exp": return [p("a", "Scale", -R, R), p("b", "Rate", -5, 5), p("c", "Shift up", y0 - R, y1 + R)]
        default: return []
        }
    }
    func roundBtn(_ sf: String, on: Bool, label: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Image(systemName: sf).font(.system(size: 14, weight: .semibold)).foregroundStyle(on ? Color.accentColor : Color.primary)
                .frame(width: 38, height: 38).background(on ? Color.accentColor.opacity(0.15) : Color.primary.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain).accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
    /// Typing: a template curve turns into the same equation, ready to change.
    func startTyping(_ g: ShapeGeo) {
        if g.tpl != "custom" {
            var n = g; n.tpl = "custom"
            n.expr = Plots.text(g).replacingOccurrences(of: "·", with: "*").replacingOccurrences(of: "θ", with: "x").replacingOccurrences(of: "x²", with: "x^(2)")
            if Plots.parse(n.expr ?? "", deg: g.deg == true) != nil { push(n, commit: true); expr = n.expr ?? "" }
        }
        typing = true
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

    /// A curve just added from the graph panel opens with the keypad up.
    func openTyping() {
        guard ed.eqTyping else { return }
        ed.eqTyping = false
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { typing = true }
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
        guard var g = ed.shpStroke?.geo, Plots.parse(expr, deg: g.deg == true) != nil else { bad = true; return }
        bad = false; g.tpl = "custom"; g.expr = expr; push(g, commit: true)
    }
    /// While typing: the curve follows each valid equation (one Undo step when the keypad closes).
    func preview(_ e: String) {
        guard Settings.shared.t.graph.live != false, var g = ed.shpStroke?.geo, Plots.parse(e, deg: g.deg == true) != nil else { return }
        g.tpl = "custom"; g.expr = e; push(g, commit: false)
    }
    /// The keypad closed without Done: keep what was typed if it's a valid equation.
    func settle() {
        guard let g = ed.shpStroke?.geo, Plots.parse(expr, deg: g.deg == true) != nil, ed.shapeBefore != nil || g.expr != expr || g.tpl != "custom" else { return }
        if g.tpl == "custom" || ed.shapeBefore != nil { applyExpr() }
    }
    func backToGraph() {
        guard let gid = ed.shpStroke?.geo?.gid, let sh = ed.shp, let ax = ed.axesByID(sh.page, gid) else { return }
        typing = false
        ed.openShape(ax.id)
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
/// The equation is a row of pieces ("sin(" is one piece) with a cursor between them: ‹ › move it, ⌫ takes off
/// the piece before it, and new pieces go in at the cursor. It reads like paper (x², √, π) while you type.
struct MathKeypad: View {
    @Binding var expr: String
    var polar = false
    var deg = false
    var live: ((String) -> Void)? = nil
    let done: () -> Void
    @State private var toks: [String] = []
    @State private var cur = 0
    static let words = ["arcsin(", "arccos(", "arctan(", "asin(", "acos(", "atan(", "sqrt(", "sin(", "cos(", "tan(", "abs(", "exp(", "log(", "ln(", "^(2)", "^(3)", "pi"]
    let rows: [[(String, String)]] = [
        [("7", "7"), ("8", "8"), ("9", "9"), ("÷", "/"), ("(", "(")],
        [("4", "4"), ("5", "5"), ("6", "6"), ("×", "*"), (")", ")")],
        [("1", "1"), ("2", "2"), ("3", "3"), ("−", "-"), ("xʸ", "^")],
        [("0", "0"), (".", "."), ("x", "x"), ("+", "+"), ("x²", "^(2)")],
        [("sin", "sin("), ("cos", "cos("), ("tan", "tan("), ("√", "sqrt("), ("|x|", "abs(")],
        [("sin⁻¹", "asin("), ("cos⁻¹", "acos("), ("tan⁻¹", "atan("), ("ln", "ln("), ("log", "log(")],
        [("eˣ", "exp("), ("π", "pi"), ("e", "e"), ("‹", "<"), ("›", ">")],
    ]
    var ok: Bool { Plots.parse(expr, deg: deg) != nil }
    /// Splits an equation into pieces, the named functions whole.
    static func tokens(_ e: String) -> [String] {
        var out: [String] = [], s = Substring(e.replacingOccurrences(of: " ", with: ""))
        while !s.isEmpty {
            if let w = words.first(where: { s.hasPrefix($0) }) { out.append(w); s = s.dropFirst(w.count) }
            else { out.append(String(s.first!)); s = s.dropFirst() }
        }
        return out
    }
    func show(_ t: String) -> String {
        switch t {
        case "*": return "×"
        case "/": return "÷"
        case "-": return "−"
        case "^(2)": return "²"
        case "^(3)": return "³"
        case "sqrt(": return "√("
        case "pi": return "π"
        case "asin(", "arcsin(": return "sin⁻¹("
        case "acos(", "arccos(": return "cos⁻¹("
        case "atan(", "arctan(": return "tan⁻¹("
        case "exp(": return "e^("
        case "x": return polar ? "θ" : "x"
        default: return t
        }
    }
    var display: AttributedString {
        var a = AttributedString(toks.prefix(cur).map(show).joined())
        var c = AttributedString("|"); c.foregroundColor = .accentColor
        a += c
        a += AttributedString(toks.dropFirst(cur).map(show).joined())
        return a
    }
    /// The equation (with its cursor) over a calculator layout: numbers and operators on the left, powers, roots,
    /// brackets and π on the right, the functions in a row you can swipe.
    var body: some View {
        VStack(spacing: 8) {
            Text(toks.isEmpty ? AttributedString("|") : display).font(.system(size: 24, design: .serif)).lineLimit(1).minimumScaleFactor(0.4)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 46)
                .background(Color.primary.opacity(0.06), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 12, style: .continuous).stroke(expr.isEmpty || ok ? .clear : Color.red, lineWidth: 1.5))
            HStack(alignment: .top, spacing: 8) {
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach([[("7", "7"), ("8", "8"), ("9", "9"), ("÷", "/")], [("4", "4"), ("5", "5"), ("6", "6"), ("×", "*")],
                             [("1", "1"), ("2", "2"), ("3", "3"), ("−", "-")], [("0", "0"), ("x", "x"), (".", "."), ("+", "+")]], id: \.first!.0) { row in
                        GridRow { ForEach(row, id: \.0) { k in key(polar && k.0 == "x" ? "θ" : k.0, k.1, op: ["÷", "×", "−", "+"].contains(k.0)) } }
                    }
                }
                VStack(spacing: 6) {
                    Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow { key("x²", "^(2)", op: true); key("xʸ", "^", op: true); key("√", "sqrt(", op: true) }
                        GridRow { key("(", "(", op: true); key(")", ")", op: true); key("π", "pi", op: true) }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) {
                            ForEach([("sin", "sin("), ("cos", "cos("), ("tan", "tan("), ("ln", "ln("), ("log", "log("), ("eˣ", "exp("), ("|x|", "abs("),
                                     ("sin⁻¹", "asin("), ("cos⁻¹", "acos("), ("tan⁻¹", "atan("), ("e", "e")], id: \.0) { k in
                                Button { tap(k.1) } label: {
                                    Text(k.0).font(.system(size: 15, weight: .medium)).foregroundStyle(Color.primary)
                                        .padding(.horizontal, 13).frame(height: 40).background(Color.primary.opacity(0.07), in: Capsule())
                                }
                                .buttonStyle(.plain)
                            }
                        }
                    }
                    Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow { key("‹", "<", op: true); key("›", ">", op: true); key("⌫", "back", op: true) }
                    }
                }
                .frame(width: 210)
            }
        }
        .onAppear { toks = Self.tokens(expr); cur = toks.count }
    }
    func tap(_ ins: String) {
        switch ins {
        case "<": cur = max(0, cur - 1)
        case ">": cur = min(toks.count, cur + 1)
        case "back": back()
        default: toks.insert(ins, at: cur); cur += 1; changed()
        }
    }
    func key(_ label: String, _ ins: String, op: Bool = false) -> some View {
        Button { tap(ins) } label: {
            Text(label).font(.system(size: label.count > 2 ? 15 : 19, weight: .medium, design: label == "x" || label == "θ" ? .serif : .default))
                .italic(label == "x" || label == "θ")
                .foregroundStyle(Color.primary)
                .frame(maxWidth: .infinity, minHeight: 44)
                .background(op ? Color.primary.opacity(0.11) : Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 11, style: .continuous).stroke(Color.white.opacity(op ? 0.15 : 0.35), lineWidth: 1))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
    func back() {
        guard cur > 0 else { return }
        toks.remove(at: cur - 1); cur -= 1; changed()
    }
    func changed() {
        expr = toks.joined()
        if Plots.parse(expr, deg: deg) != nil { live?(expr) }
    }
}

/// A number you can drag sideways to change (one step per few points), or tap to type.
struct DragNum: View {
    let label: String
    let value: Double
    let step: Double
    let lo: Double, hi: Double
    let set: (Double, Bool) -> Void
    @State private var start: Double?
    @State private var last: Double?
    @State private var typing = false
    var body: some View {
        let v = last ?? value
        HStack(spacing: 7) {
            Text(label).font(.system(size: 13)).foregroundStyle(.secondary)
            Text(MathStep.fmt(v, step)).font(.system(size: 16, weight: .semibold).monospacedDigit()).foregroundStyle(Color.accentColor)
            Image(systemName: "arrow.left.and.right").font(.system(size: 10, weight: .bold)).foregroundStyle(Color.accentColor.opacity(0.6))
        }
        .padding(.horizontal, 12).frame(height: 38)
        .background(Color.accentColor.opacity(0.1), in: Capsule())
        .contentShape(Capsule())
        .gesture(DragGesture(minimumDistance: 4)
            .onChanged { g in
                let b = start ?? value; if start == nil { start = b }
                guard step > 0, step.isFinite else { return }
                let n = min(max(((b / step).rounded() + (g.translation.width / 9).rounded()) * step, lo), hi)
                if n != last { last = n; set(n, false) }
            }
            .onEnded { _ in if let n = last { set(n, true) }; start = nil; last = nil })
        .onTapGesture { typing = true }
        .popover(isPresented: $typing, arrowEdge: .bottom) {
            NumberPad(start: MathStep.fmt(value, step)) { n in set(min(max(n, lo), hi), true); typing = false }
                .presentationCompactAdaptation(.popover).popSurface()
        }
        .accessibilityElement(children: .combine)
        .accessibilityAdjustableAction { d in set(min(max(value + (d == .increment ? step : -step), lo), hi), true) }
    }
}

/// A number in a little field: tap to type it on a keypad.
struct NumField: View {
    let value: Double
    var lo: Double = -1e6, hi: Double = 1e6
    let set: (Double) -> Void
    @State private var typing = false
    var body: some View {
        Button { typing = true } label: {
            Text(NumField.fmt(value)).font(.system(size: 15, weight: .semibold).monospacedDigit()).foregroundStyle(Color.primary)
                .padding(.horizontal, 10).frame(minWidth: 48, minHeight: 34)
                .background(Color.primary.opacity(0.08), in: RoundedRectangle(cornerRadius: 9, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 9, style: .continuous).stroke(typing ? Color.accentColor : .clear, lineWidth: 2))
        }
        .buttonStyle(.plain)
        .popover(isPresented: $typing, arrowEdge: .bottom) {
            NumberPad(start: NumField.fmt(value)) { n in set(min(max(n, lo), hi)); typing = false }
                .presentationCompactAdaptation(.popover).popSurface()
        }
    }
    static func fmt(_ v: Double) -> String {
        guard v.isFinite else { return "–" }
        if abs(v - v.rounded()) < 1e-9 && abs(v) < 1e9 { return String(Int(v.rounded())) }
        let s = String(format: "%.3f", v)
        return s.replacingOccurrences(of: "0+$", with: "", options: .regularExpression)
    }
}

/// The points card, docked under its graph: a table of points (typed, pasted, imported, or tapped onto the graph
/// with the Pencil) and the fit through them.
struct FitPanel: View {
    @ObservedObject var ed: EditorController
    @State private var importing = false
    @State private var px: Double = 0
    var body: some View {
        let d = ed.fitData, n = d.count / 2
        let fit = ed.openFitCurve, fg = fit?.geo
        VStack(alignment: .leading, spacing: 10) {
            if ed.fitResize, let r = ed.fitRoom() {
                HStack(spacing: 10) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(ed.fitImported.map { "Imported \($0.1) points from \($0.0)" } ?? "Some points are off the graph").font(.subheadline.weight(.semibold))
                        Text("Resize the graph to x \(NumField.fmt(r.xmin))–\(NumField.fmt(r.xmax)), y \(NumField.fmt(r.ymin))–\(NumField.fmt(r.ymax))?").font(.footnote).foregroundStyle(.secondary)
                    }
                    Spacer(minLength: 6)
                    Button("Keep size") { ed.fitResize = false; ed.fitImported = nil }.buttonStyle(.bordered)
                    Button("Resize") { ed.resizeToPoints(); ed.fitImported = nil }.buttonStyle(.borderedProminent)
                }
                .padding(10).background(Color.accentColor.opacity(0.08), in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            HStack(alignment: .top, spacing: 14) {
                // the table
                VStack(alignment: .leading, spacing: 6) {
                    HStack {
                        Text("Points").font(.headline)
                        Spacer()
                        Button("Paste") { if let t = UIPasteboard.general.string { ed.importPoints(t, replace: false) } else { UIState.shared.say("Nothing to paste") } }
                            .font(.subheadline.weight(.semibold))
                        Button("Import CSV") { importing = true }.font(.subheadline.weight(.semibold))
                    }
                    HStack { Text("x").frame(maxWidth: .infinity); Text("y").frame(maxWidth: .infinity); Spacer().frame(width: 24) }
                        .font(.system(size: 13, design: .serif)).italic().foregroundStyle(.secondary)
                    ScrollView {
                        VStack(spacing: 5) {
                            ForEach(0..<n, id: \.self) { k in
                                HStack(spacing: 6) {
                                    NumField(value: d[k * 2]) { v in ed.editPoint(k, x: v) }.frame(maxWidth: .infinity)
                                    NumField(value: d[k * 2 + 1]) { v in ed.editPoint(k, y: v) }.frame(maxWidth: .infinity)
                                    Button { ed.removePoint(k) } label: { Image(systemName: "minus.circle.fill").foregroundStyle(.secondary) }
                                        .buttonStyle(.plain).frame(width: 24).accessibilityLabel("Remove point \(k + 1)")
                                }
                            }
                        }
                    }
                    .frame(maxHeight: 190)
                    Button {
                        let lx = n > 0 ? d[(n - 1) * 2] + 1 : 0, ly = n > 0 ? d[(n - 1) * 2 + 1] : 0
                        ed.addPoint(lx, ly)
                    } label: { Label("Row", systemImage: "plus").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 34) }
                    .buttonStyle(.bordered)
                    Text("Tap the graph with the Pencil to add a point. Drag a point to move it.").font(.caption).foregroundStyle(.secondary)
                }
                .frame(width: 230)
                // the fit
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text("Fit").font(.headline)
                        Spacer()
                        Menu {
                            Button("Graph settings", systemImage: "chart.xyaxis.line") { if let gid = ed.openGid, let sh = ed.shp, let ax = ed.axesByID(sh.page, gid) { ed.openShape(ax.id) } }
                            Button("Delete points", systemImage: "trash", role: .destructive) { ed.shapeAction("del") }
                        } label: {
                            Image(systemName: "ellipsis").font(.system(size: 15, weight: .bold)).foregroundStyle(Color.primary)
                                .frame(width: 34, height: 34).background(Color.primary.opacity(0.08), in: Circle())
                        }
                        Button { ed.closeShape() } label: {
                            Image(systemName: "checkmark").font(.system(size: 14, weight: .bold)).foregroundStyle(.white)
                                .frame(width: 34, height: 34).background(Color.accentColor, in: Circle())
                        }
                        .buttonStyle(.plain).accessibilityLabel("Done")
                    }
                    FlowRow(spacing: 6) {
                        ForEach(Fits.kinds, id: \.0) { k in
                            let on = fg?.fit == k.0
                            Button { ed.setFit(k.0) } label: {
                                Text(k.1).font(.system(size: 14, weight: .medium)).foregroundStyle(on ? Color.white : Color.primary)
                                    .padding(.horizontal, 12).frame(height: 32).background(on ? Color.accentColor : Color.primary.opacity(0.08), in: Capsule())
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    if let g = fg {
                        VStack(alignment: .leading, spacing: 4) {
                            Text(g.r2 == nil ? "Not enough points for this fit" : "y = " + Plots.pretty(Plots.text(g)))
                                .font(.system(size: 21, design: .serif)).italic().lineLimit(2).minimumScaleFactor(0.5)
                            if let r2 = g.r2 {
                                Text("R² = \(String(format: "%.4f", r2)) · \(n) points" + (g.fit == "best" ? " · " + (Fits.kinds.first { $0.0 == g.fitK }?.1 ?? "") : ""))
                                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
                            }
                        }
                        .padding(10).frame(maxWidth: .infinity, alignment: .leading)
                        .background(Color.primary.opacity(0.05), in: RoundedRectangle(cornerRadius: 12, style: .continuous))
                        Toggle("Show residuals", isOn: Binding(get: { ed.shpStroke?.geo?.res == true }, set: { ed.residuals($0) }))
                        Toggle("Show equation on graph", isOn: Binding(get: { g.eqLabel == true }, set: { v in ed.fitCurveSet { $0.eqLabel = v ? true : nil } }))
                        Toggle("Extend past the points", isOn: Binding(get: { g.ext == true }, set: { v in ed.fitCurveSet { $0.ext = v ? true : nil } }))
                        HStack(spacing: 8) {
                            Text("Predict").font(.subheadline)
                            Text("x =").font(.system(size: 15, design: .serif)).italic()
                            NumField(value: px) { px = $0 }
                            Text("→").foregroundStyle(.secondary)
                            Text(ed.predict(px).map { NumField.fmt(($0 * 1000).rounded() / 1000) } ?? "–").font(.body.weight(.semibold).monospacedDigit()).foregroundStyle(.orange)
                        }
                        HStack(spacing: 8) {
                            Button { ed.copyFitEquation() } label: { Text("Copy equation").frame(maxWidth: .infinity) }.buttonStyle(.bordered)
                            Button { ed.keepFit() } label: { Text("Keep as curve").frame(maxWidth: .infinity) }.buttonStyle(.borderedProminent)
                        }
                    } else {
                        Text(n < 2 ? "Add at least two points, then pick a fit." : "Pick a fit.").font(.subheadline).foregroundStyle(.secondary)
                    }
                }
                .toggleStyle(.switch).font(.subheadline)
            }
        }
        .padding(14)
        .frame(width: 640)
        .surface(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .text]) { r in
            if case .success(let u) = r { ed.importPoints(from: u) }
        }
    }
}
