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
            let u = ed.shp.map { ed.unit($0.page) } ?? 1       // (a whiteboard's widths, as they look on screen)
            SafeSlider(value: w ?? (s?.w ?? 2 / u) * u, lo: 0.5, hi: 12, curve: 1.6, live: { w = $0 }, done: { v in ed.shapeRestyle(width: v / u); w = nil })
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
            Text(t.isEmpty ? "0" : t).font(.system(.title, design: .rounded).monospacedDigit().weight(.semibold)).lineLimit(1).minimumScaleFactor(0.5)
                .frame(maxWidth: .infinity, alignment: .trailing).padding(.horizontal, 14).frame(height: 54)
                .fieldBG()
            Grid(horizontalSpacing: 8, verticalSpacing: 8) {
                ForEach([["7", "8", "9"], ["4", "5", "6"], ["1", "2", "3"], ["−", "0", "."]], id: \.self) { row in
                    GridRow { ForEach(row, id: \.self) { k in key(k) } }
                }
                GridRow {
                    Button { fresh = false; if !t.isEmpty { t.removeLast() } } label: { Image(systemName: "delete.left").frame(maxWidth: .infinity, minHeight: 50) }
                        .buttonStyle(.panel)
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
        .buttonStyle(.panel)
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

// MARK: - graph cards (the graph's settings, a curve, points and fits)

/// An icon on a graph card: the same size and look as the shape bar's.
struct CardIcon: View {
    let sf: String
    let label: String
    var on = false
    let act: () -> Void
    var body: some View {
        Button(action: act) { Self.face(sf, on: on) }.buttonStyle(.plain)
            .accessibilityLabel(label).accessibilityAddTraits(on ? .isSelected : [])
    }
    static func face(_ sf: String, on: Bool = false) -> some View {
        Image(systemName: sf).font(.system(size: 16, weight: .semibold)).foregroundStyle(on ? Color.accentColor : Color.primary)
            .frame(width: 44, height: 44).contentShape(Rectangle())
    }
}
/// A chip's look on a graph card: the field colour, or the accent colour with white words when it's on. 36 high, 44 to touch.
struct CardChip: View {
    let text: String
    var icon: String? = nil
    var dot: String? = nil              // a curve's colour
    var on = false
    var menu = false                    // opens a menu
    var body: some View {
        HStack(spacing: 6) {
            if let dot { Circle().fill(Color(hex: dot)).frame(width: 10, height: 10) }
            if let icon { Image(systemName: icon).font(.system(size: 13, weight: .semibold)) }
            Text(text).font(.system(size: 14, weight: .medium)).lineLimit(1)
            if menu { Image(systemName: "chevron.down").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary) }
        }
        .foregroundStyle(on ? Color.white : Color.primary)
        .padding(.horizontal, 13).frame(height: 36)
        .background(on ? AnyShapeStyle(Color.accentColor) : AnyShapeStyle(.fill.tertiary), in: Capsule())
        .frame(minHeight: 44).contentShape(Rectangle())
    }
}
/// The open graph's or curve's colour: tap for colour, line width and dashes (as on the shape bar).
struct StyleDot: View {
    @ObservedObject var ed: EditorController
    @State private var open = false
    var body: some View {
        Button { open.toggle() } label: {
            Circle().fill(Color(hex: ed.shpStroke?.color ?? "#1d1d1f")).frame(width: 22, height: 22)
                .overlay(Circle().stroke(Color.white, lineWidth: 2)).overlay(Circle().stroke(Color.primary.opacity(0.25), lineWidth: 1).padding(-2))
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("Style")
        .popover(isPresented: $open, arrowEdge: .bottom) {
            ShapeStyle(ed: ed).frame(width: 290).presentationCompactAdaptation(.popover).popSurface().environmentObject(Settings.shared)
        }
    }
}

/// A graph card's box, or nothing when it sits in the graph panel.
struct GraphCard: ViewModifier {
    let width: CGFloat?
    func body(content: Content) -> some View {
        if let width { content.padding(.horizontal, 16).padding(.vertical, 12).frame(width: width).glassRect(UIK.panel) } else { content }
    }
}
/// From a graph's card to the panel at the side.
struct ToSideButton: View {
    @ObservedObject var ed: EditorController
    var body: some View { if ed.hasRail, !ed.inPeek { CardIcon(sf: "sidebar.right", label: "Open the graph panel") { ed.openGraphPanel() } } }
}

/// The card on top of a graph: layout and tick spacing, the ranges, what's shown, then its curves.
struct AxisPanel: View {
    @ObservedObject var ed: EditorController
    var room: CGFloat = 540                 // how wide it may be
    var bare = false                        // inside the graph panel: no card of its own, and the curves are listed there
    static let steps: [Double] = [0.1, 0.2, 0.25, 0.5, 1, 2, 2.5, 5, 10, 20, 25, 50, 100]
    static let angleSteps: [Double] = [10, 15, 30, 45, 60, 90]
    @State private var naming = false
    @State private var xn = ""
    @State private var yn = ""

    var geo: ShapeGeo? { guard var g = ed.shpStroke?.geo else { return nil }; Shapes.normAxes(&g); return g }
    static let layouts: [(String, String, String)] = [("1", "Quadrant I", "chart.xyaxis.line"), ("top", "Top half", "rectangle.tophalf.inset.filled"),
                                                      ("right", "Right half", "rectangle.righthalf.inset.filled"), ("4", "All four", "plus"), ("polar", "Polar", "circle.dotted")]

    var body: some View {
        let g = geo ?? ShapeGeo(), polar = g.polar == true
        VStack(alignment: .leading, spacing: 4) {
            header(g, polar: polar)
            ranges(g, polar: polar)
            FlowRow(spacing: 6) { toggles(g, polar: polar) }
            if !bare { curves(g, polar: polar) }
        }
        .modifier(GraphCard(width: bare ? nil : min(540, max(300, room))))
        .alert("Axis names", isPresented: $naming) {
            TextField("x axis", text: $xn); TextField("y axis", text: $yn)
            Button("Cancel", role: .cancel) {}
            Button("Done") { edit(true) { $0.xname = xn.isEmpty ? nil : xn; $0.yname = yn.isEmpty ? nil : yn } }
        }
    }

    func header(_ g: ShapeGeo, polar: Bool) -> some View {
        let q = polar ? "polar" : (g.xmin ?? 0) < 0 && (g.ymin ?? 0) < 0 ? "4" : (g.xmin ?? 0) < 0 ? "top" : (g.ymin ?? 0) < 0 ? "right" : "1"
        let lay = Self.layouts.first { $0.0 == q } ?? Self.layouts[0]
        // (two rows in the narrow panel)
        let rows = bare ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 6))
        return rows {
            HStack(spacing: 6) {
            Menu {
                Picker("Layout", selection: Binding(get: { q }, set: { quad($0) })) {
                    ForEach(Self.layouts, id: \.0) { l in Label(l.1, systemImage: l.2).tag(l.0) }
                }
            } label: { CardChip(text: lay.1, icon: lay.2, menu: true) }
            Spacer(minLength: 4)
            if bare { HStack(spacing: 0) { StyleDot(ed: ed); more(g, polar: polar) } }
            }
            HStack(spacing: 6) {
            if room > 500 || bare { Text(polar ? "Rings every" : "Ticks every").font(.subheadline).foregroundStyle(.secondary).lineLimit(1) }
            if polar {
                Menu {
                    autoButton(g)
                    Divider()
                    stepButtons(choices(abs(g.xmax ?? 5)), pi: false) { v in step { $0.xstep = v; $0.ystep = v } }
                } label: { CardChip(text: g.auto == true ? "Auto" : fmt(g.xstep ?? 1), menu: true) }
            }
            else { ticks(g) }
            if bare { Spacer(minLength: 0) } else {
                HStack(spacing: 0) {
                    StyleDot(ed: ed)
                    more(g, polar: polar)
                    ToSideButton(ed: ed)
                    CardIcon(sf: "checkmark", label: "Done") { ed.closeShape() }
                }
            }
            }
            .layoutPriority(1)
        }
    }
    /// Tick spacing for both axes at once, or each on its own.
    func ticks(_ g: ShapeGeo) -> some View {
        let sx = g.xstep ?? 1, sy = g.ystep ?? 1, pi = g.pix == true
        let xs = choices(((g.xmax ?? 10) - (g.xmin ?? 0)) / (pi ? .pi : 1)), ys = choices((g.ymax ?? 10) - (g.ymin ?? 0))
        let same = !pi && abs(sx - sy) < 1e-9 * abs(sx)
        let xt: String = pi ? Shapes.fmtPi(sx * .pi) : fmt(sx), now: String = g.auto == true ? "Auto" : same ? xt : "x " + xt + " · y " + fmt(sy)
        return Menu { autoButton(g); Divider(); tickMenu(xs, ys, pi: pi) } label: { CardChip(text: now, menu: true) }
    }
    @ViewBuilder func tickMenu(_ xs: [Double], _ ys: [Double], pi: Bool) -> some View {
        if !pi { stepButtons(xs, pi: false) { v in step { $0.xstep = v; $0.ystep = v } }; Divider() }
        Menu("x only") { stepButtons(xs, pi: pi) { v in step { $0.xstep = v } } }
        Menu("y only") { stepButtons(ys, pi: false) { v in step { $0.ystep = v } } }
    }
    /// Ticks that follow what's on the graph.
    func autoButton(_ g: ShapeGeo) -> some View {
        Button { edit(true) { $0.auto = true }; Settings.shared.t.graph.auto = nil } label: { if g.auto == true { Label("Auto", systemImage: "checkmark") } else { Text("Auto") } }
    }
    /// A step picked by hand stays.
    func step(_ f: (inout ShapeGeo) -> Void) { Settings.shared.t.graph.auto = false; edit(true) { $0.auto = nil; f(&$0) } }
    func stepButtons(_ list: [Double], pi: Bool, _ pick: @escaping (Double) -> Void) -> some View {
        ForEach(list, id: \.self) { v in Button(pi ? Shapes.fmtPi(v * .pi) : fmt(v)) { pick(v) } }
    }
    /// Steps that make sense on a range this long.
    func choices(_ span: Double) -> [Double] {
        guard span > 0, span.isFinite else { return Self.steps }
        let e = pow(10, floor(log10(span / 40)))
        var out: [Double] = []
        for k in [e, e * 10, e * 100] { for d in [1.0, 2, 2.5, 5] where d * k >= span / 41 && d * k <= span / 1.9 { out.append(d * k) } }
        return out
    }

    @ViewBuilder func ranges(_ g: ShapeGeo, polar: Bool) -> some View {
        if polar {
            FlowRow(spacing: 14) {
                HStack(spacing: 7) {
                    Text("Radius").font(.subheadline).foregroundStyle(.secondary)
                    NumField(value: abs(g.xmax ?? 5), lo: 0.001, hi: 1e5) { v in edit(true) { $0.polarR(v) } }
                }
                HStack(spacing: 7) {
                    Text("Angles every").font(.subheadline).foregroundStyle(.secondary)
                    stepMenu(g.tstep ?? 30, Self.angleSteps, unit: "°") { v in edit(true) { $0.tstep = v } }
                }
            }
        } else {
            let k = g.pix == true ? Double.pi : 1, unit = g.pix == true ? "π" : ""
            FlowRow(spacing: 14) {
                HStack(spacing: 7) {
                    letter("x")
                    NumField(value: (g.xmin ?? 0) / k, lo: -1e5, hi: 1e5, unit: unit) { v in edit(true) { $0.xmin = v * k } }
                    Text("to").font(.subheadline).foregroundStyle(.secondary)
                    NumField(value: (g.xmax ?? 10) / k, lo: -1e5, hi: 1e5, unit: unit) { v in edit(true) { $0.xmax = v * k } }
                }
                HStack(spacing: 7) {
                    letter("y")
                    NumField(value: g.ymin ?? 0, lo: -1e5, hi: 1e5) { v in edit(true) { $0.ymin = v } }
                    Text("to").font(.subheadline).foregroundStyle(.secondary)
                    NumField(value: g.ymax ?? 10, lo: -1e5, hi: 1e5) { v in edit(true) { $0.ymax = v } }
                }
            }
        }
    }

    @ViewBuilder func toggles(_ g: ShapeGeo, polar: Bool) -> some View {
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
            toggle("x in π", g.pix == true) { inPi($0) }
            toggle("Names", !(g.xname ?? "").isEmpty || !(g.yname ?? "").isEmpty) { v in edit(true) { $0.xname = v ? "x" : nil; $0.yname = v ? "y" : nil } }
        }
    }

    /// Adding a curve or points, then the curves already there (each opens its card, also one that's out of sight or
    /// under another).
    func curves(_ g: ShapeGeo, polar: Bool) -> some View {
        let list = ed.curves(g.gid)
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                Button { addEquation(g) } label: { CardChip(text: polar ? "r =" : "y =", icon: "plus") }.buttonStyle(.plain).accessibilityLabel("Add an equation")
                if !polar { Button { ed.openFit() } label: { CardChip(text: "Points", icon: "circle.dotted") }.buttonStyle(.plain) }
                ForEach(list, id: \.id) { c in
                    Button { ed.openShape(c.id) } label: {
                        let r = c.geo?.polar == true, t = Plots.pretty(Plots.text(c.geo ?? ShapeGeo()), polar: r)
                        CardChip(text: (r ? "r = " : "y = ") + (t.isEmpty ? "–" : t), dot: c.color).frame(maxWidth: 240)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    func more(_ g: ShapeGeo, polar: Bool) -> some View {
        Menu {
            Picker("Number size", selection: Binding(get: { g.fs ?? 11 }, set: { v in edit(true) { $0.fs = v } })) {
                Text("Small numbers").tag(9.0); Text("Medium numbers").tag(11.0); Text("Large numbers").tag(14.0)
            }
            if !polar { Button("Axis names…", systemImage: "character.cursor.ibeam") { xn = g.xname ?? "x"; yn = g.yname ?? "y"; naming = true } }
            Toggle(isOn: Binding(get: { g.free != true }, set: { _ in ed.shapeAction("lockg") })) { Label("Snap to grid", systemImage: "grid") }
            Divider()
            Button("Copy", systemImage: "doc.on.doc") { ed.shapeCopy() }
            Button("Cut", systemImage: "scissors") { ed.shapeCut() }
            Button("Duplicate", systemImage: "plus.square.on.square") { ed.shapeDuplicate() }
            Button("Copy as image", systemImage: "photo.on.rectangle") { ed.shapeCopyImage() }
            Button("Bring to front", systemImage: "square.3.layers.3d.top.filled") { ed.shapeArrange(front: true) }
            Button("Send to back", systemImage: "square.3.layers.3d.bottom.filled") { ed.shapeArrange(front: false) }
            Divider()
            Button("Delete graph", systemImage: "trash", role: .destructive) { ed.shapeAction("del") }
        } label: { CardIcon.face("ellipsis") }
        .accessibilityLabel("More")
    }
    func letter(_ t: String) -> some View { Text(t).font(.system(size: 18, design: .serif)).italic().frame(width: 16) }
    func toggle(_ t: String, _ on: Bool, _ set: @escaping (Bool) -> Void) -> some View {
        Button { set(!on) } label: { CardChip(text: t, on: on) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
    }
    func stepMenu(_ v: Double, _ list: [Double], unit: String = "", _ set: @escaping (Double) -> Void) -> some View {
        Menu { ForEach(list, id: \.self) { x in Button(fmt(x) + unit) { set(x) } } } label: { CardChip(text: fmt(v) + unit, menu: true) }
    }

    /// x counted in π (the axis goes to 2π in the same space), or back in whole numbers.
    func inPi(_ on: Bool) {
        edit(true, keep: true) { g in
            g.pix = on
            let neg = (g.xmin ?? 0) < 0
            if on { g.xmin = neg ? -2 * .pi : 0; g.xmax = 2 * .pi; g.xstep = 0.5 }
            else { let m = max(1, abs(g.xmax ?? 10).rounded()); g.xmin = neg ? -m : 0; g.xmax = m; g.xstep = Shapes.niceStep(neg ? 2 * m : m) }
        }
    }

    /// A new typed curve across the whole graph, opened with the keypad up.
    func addEquation(_ A: ShapeGeo, _ expr: String? = nil) {
        guard let sh = ed.shp else { return }
        var g = ShapeGeo(); g.tpl = "custom"; g.gid = A.gid
        if A.polar == true { g.polar = true; g.expr = fmt(abs(A.xmax ?? 5) / 2); g.t0 = 0; g.t1 = 2 * .pi }
        else { g.expr = "x"; g.x0 = A.xmin; g.x1 = A.xmax }
        if let expr { g.expr = expr; g = ed.withDefs(g) }
        Settings.shared.t.graph.applyCurve(&g)
        var c = Stroke(); c.tool = "pen"; c.color = Settings.shared.t.pen.color; c.w = max(1.6, Settings.shared.t.pen.w) / ed.unit(sh.page)
        c.kind = "plot"; c.shape = true; c.closed = false; c.orig = "plot"; c.geo = g; c.pts = [0, 0, 0.5]
        var n = Plots.place(c, on: A)
        // y = x isn't on every graph (0 to 10 across, 20 to 30 up): a level line through the middle always is
        if expr == nil, n.count < 2, A.polar != true { c.geo?.expr = Fits.num(((A.ymin ?? 0) + (A.ymax ?? 10)) / 2, 6); n = Plots.place(c, on: A) }
        ed.addCurve(n, page: sh.page)
        if expr != nil { ed.eqTyping = false }
    }

    func fmt(_ v: Double) -> String { guard v.isFinite else { return "–" }; return v == v.rounded() && abs(v) < 1e9 ? String(Int(v)) : String(format: "%g", v) }

    /// Applies a change. New ranges keep the same size per unit while the axis still fits the page; an axis that wouldn't
    /// (0 to 1000), or would end up tiny, keeps its length and the units change instead. `keep`: the graph keeps its size.
    func edit(_ commit: Bool, keep: Bool = false, _ f: (inout ShapeGeo) -> Void) {
        guard let s = ed.shpStroke, s.kind == "axes", let cur = geo, let sh = ed.shp, sh.page < ed.nb.pages.count else { return }
        var g = cur
        f(&g)
        guard let a = g.xmin, let b = g.xmax, let c = g.ymin, let d = g.ymax, [a, b, c, d].allSatisfy({ $0.isFinite && abs($0) < 1e6 }) else { return }
        // an end typed past the other one takes it along: 20 to 30 can be typed on a graph from 0 to 10
        if a >= b { if b == cur.xmax { g.xmax = a + cur.xmax! - cur.xmin! } else if a == cur.xmin { g.xmin = b - cur.xmax! + cur.xmin! } }
        if c >= d { if d == cur.ymax { g.ymax = c + cur.ymax! - cur.ymin! } else if c == cur.ymin { g.ymin = d - cur.ymax! + cur.ymin! } }
        guard g.xmax! > g.xmin!, g.ymax! > g.ymin! else { return }
        let wide = g.xmin != cur.xmin || g.xmax != cur.xmax, tall = g.ymin != cur.ymin || g.ymax != cur.ymax
        for k in [\ShapeGeo.xstep, \ShapeGeo.ystep, \ShapeGeo.tstep] where !((g[keyPath: k] ?? 1).isFinite && (g[keyPath: k] ?? 1) > 0) { g[keyPath: k] = cur[keyPath: k] }
        // ticks that suit the new ranges, unless they were set in this change
        var suited = g; Shapes.suitSteps(&suited)
        if wide && g.xstep == cur.xstep { g.xstep = suited.xstep }
        if tall && g.ystep == cur.ystep { g.ystep = suited.ystep }
        for k in [\ShapeGeo.xstep, \ShapeGeo.ystep] {
            let span = k == \ShapeGeo.xstep ? g.xmax! - g.xmin! : g.ymax! - g.ymin!
            if let st = g[keyPath: k], st > 0, span / st > 200 { g[keyPath: k] = span / 200 }
        }
        if wide || tall || g.polar != cur.polar {
            let p = pageRoom(sh.page, cur), W = p.hi - p.lo - 2 * p.pad, H = p.h - 2 * p.pad, least = 96 / ed.unit(sh.page)
            func fits(_ l: Double, _ most: Double) -> Bool { l <= most && l >= least }
            if g.polar == true {
                let b = Shapes.polarBox(cur, abs(g.xmax!))
                if fits(abs(b.xe - b.ox), min(W, H)) { g.ox = b.ox; g.xe = b.xe; g.oy = b.oy; g.ye = b.ye }
            } else if !keep {
                let m = Shapes.AxMap(g: cur), x = (m.X(g.xmin!), m.X(g.xmax!)), y = (m.Y(g.ymin!), m.Y(g.ymax!))
                if wide, tall || fits(abs(x.1 - x.0), W) { g.ox = x.0; g.xe = x.1 }
                if tall, wide || fits(abs(y.1 - y.0), H) { g.oy = y.0; g.ye = y.1 }
            }
            guard [g.ox!, g.xe!, g.oy!, g.ye!].allSatisfy({ $0.isFinite && abs($0) < 1e6 }) else { return }
            Shapes.fitPage(&g, lo: p.lo, hi: p.hi, h: p.h, pad: p.pad)
        }
        g.u = ed.unit(sh.page) > 1 ? ed.unit(sh.page) : nil          // (a graph from before these were sized for booklets and boards)
        ed.applyShape(Shapes.withGeo(s, g), commit: commit, label: "Axes edited")
        if commit { Settings.shared.t.graph.learn(g) }     // the next graph starts the same way
    }
    /// Where a graph may go: its page, or its half of a booklet page.
    func pageRoom(_ i: Int, _ g: ShapeGeo) -> (lo: Double, hi: Double, h: Double, pad: Double) {
        let p = ed.nb.pages[i], W = Double(Ink.PW), half = Page.fold
        let a = min(g.ox ?? 0, g.xe ?? 0), b = max(g.ox ?? 0, g.xe ?? 0)
        let left = p.booklet && b <= half, right = p.booklet && a >= half
        return (right ? half : 0, left ? half : W, p.height, 24 / ed.unit(i))
    }

    func quad(_ q: String) {
        guard let s = ed.shpStroke, s.kind == "axes", let cur = geo, let sh = ed.shp, sh.page < ed.nb.pages.count else { return }
        if q == "polar" {
            guard cur.polar != true else { return }
            var n = ed.makePolar(s)
            if var g = n.geo {
                let p = pageRoom(sh.page, cur)
                Shapes.suitSteps(&g); Shapes.fitPage(&g, lo: p.lo, hi: p.hi, h: p.h, pad: p.pad)
                n = Shapes.withGeo(n, g)
            }
            ed.applyShape(n, commit: true, label: "Axes: polar"); return
        }
        edit(true) { g in
            if g.polar == true { g.polar = false; g.arrows = true }
            let xm = max(abs(g.xmax ?? 1), abs(g.xmin ?? 0)), ym = max(abs(g.ymax ?? 1), abs(g.ymin ?? 0))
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

/// The card under a graph for one of its curves: the equation, its type, the numbers you can drag, and a calculator
/// keypad while you type.
struct CurvePanel: View {
    @ObservedObject var ed: EditorController
    var room: CGFloat = 600                 // how wide it may be
    var bare = false                        // inside the graph panel
    @State private var expr = ""
    @State private var typing = false
    @State private var fresh = false                // a new curve: the first key replaces the equation it starts with
    @State private var start: ShapeGeo?             // the curve when typing began

    var axes: ShapeGeo? {
        guard let s = ed.shpStroke, let sh = ed.shp, var A = ed.axesByID(sh.page, s.geo?.gid)?.geo else { return nil }
        Shapes.normAxes(&A); return A
    }

    var body: some View {
        let g = ed.shpStroke?.geo ?? ShapeGeo(), polar = g.polar == true
        let A = axes ?? ShapeGeo(xmin: 0, xmax: 10, ymin: 0, ymax: 10)
        VStack(alignment: .leading, spacing: 4) {
            header(g, A, polar: polar)
            types(g, A, polar: polar)
            if typing {
                MathKeypad(expr: $expr, polar: polar, deg: g.deg == true && !polar, fresh: fresh, slim: room < 520, defs: ed.defMap(g), live: { preview($0) })
            } else {
                let ps = params(g, A)
                if !ps.isEmpty {
                    FlowRow(spacing: 6) {
                        ForEach(ps, id: \.key) { p in
                            DragNum(label: p.name, value: value(g, p.key), step: p.step, lo: p.lo, hi: p.hi, whole: p.whole) { v, done in set(p.key, v, commit: done) }
                        }
                    }
                }
            }
        }
        .modifier(GraphCard(width: bare ? nil : min(600, max(300, room))))
        .onAppear { openTyping() }
        .onChange(of: ed.shp) { typing = false; openTyping() }
        .onChange(of: ed.redoN) { typing = false }          // Undo took the equation back: the keypad would put it in again
    }

    func header(_ g: ShapeGeo, _ A: ShapeGeo, polar: Bool) -> some View {
        let trig = !polar && (g.tpl == "sin" || g.tpl == "cos" || (g.tpl == "custom" && ["sin", "cos", "tan", "sec", "csc", "cot"].contains(where: { (g.expr ?? "").contains($0) })))
        let t = Plots.pretty(Plots.text(g), polar: polar)
        // (two rows in the narrow panel)
        let lay = bare ? AnyLayout(VStackLayout(alignment: .leading, spacing: 0)) : AnyLayout(HStackLayout(spacing: 6))
        return lay {
            HStack(spacing: 6) {
            StyleDot(ed: ed)
            Button { startTyping(g) } label: {
                VStack(alignment: .leading, spacing: 0) {
                    Text((polar ? "r = " : "y = ") + t).font(.system(size: 22, design: .serif)).italic().lineLimit(1).minimumScaleFactor(0.45).foregroundStyle(Color.primary)
                    if (ed.shpStroke?.count ?? 2) < 2, !t.isEmpty { Text("Outside the graph").font(.caption).foregroundStyle(.secondary) }
                }
                .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain).disabled(typing).accessibilityHint("Type the equation")
            }
            HStack(spacing: 0) {
                if bare { Spacer(minLength: 0) }
                if !polar { CardIcon(sf: "circle.dotted", label: "Mark points", on: g.keyPts == true) { keep { $0.keyPts = g.keyPts == true ? nil : true }; Settings.shared.t.graph.keyPts = g.keyPts != true } }
                CardIcon(sf: "textformat", label: "Show the equation on the graph", on: g.eqLabel == true) { keep { $0.eqLabel = g.eqLabel == true ? nil : true }; Settings.shared.t.graph.eqLabel = g.eqLabel != true }
                if trig {
                    Button { degrees(g.deg != true) } label: {
                        Text("deg").font(.system(size: 14, weight: .semibold)).foregroundStyle(g.deg == true ? Color.accentColor : Color.primary).frame(width: 44, height: 44).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain).accessibilityLabel("Degrees").accessibilityAddTraits(g.deg == true ? .isSelected : [])
                }
                Menu {
                    if polar { Button("Full turn", systemImage: "arrow.clockwise") { var n = g; n.t0 = 0; n.t1 = g.tpl == "spiral" ? 4 * .pi : 2 * .pi; push(n, commit: true) } }
                    else { Button("Stretch across graph", systemImage: "arrow.left.and.right") { keep { $0.x0 = A.xmin; $0.x1 = A.xmax; if g.fit != nil { $0.ext = true } } } }
                    if !bare { Button("Graph settings", systemImage: "chart.xyaxis.line") { backToGraph() } }
                    Button("Copy as image", systemImage: "photo.on.rectangle") { ed.shapeCopyImage() }
                    Divider()
                    Button("Delete curve", systemImage: "trash", role: .destructive) { ed.shapeAction("del") }
                } label: { CardIcon.face("ellipsis") }
                .accessibilityLabel("More")
                if !bare { ToSideButton(ed: ed) }
                CardIcon(sf: "checkmark", label: "Done") { if typing { finishTyping() } else { ed.closeShape() } }
            }
        }
    }

    func types(_ g: ShapeGeo, _ A: ShapeGeo, polar: Bool) -> some View {
        let list: [(String, String)] = polar ? [("pcirc", "Circle"), ("rose", "Rose"), ("card", "Cardioid"), ("spiral", "Spiral"), ("custom", "Custom")]
            : [("lin", "Line"), ("quad", "Parabola"), ("sin", "Sine"), ("cos", "Cosine"), ("exp", "Exponential"), ("custom", "Custom")]
        let now = g.tpl ?? (polar ? "pcirc" : "lin")
        return ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(list, id: \.0) { t in
                    let on = typing ? t.0 == "custom" : g.fit == nil && now == t.0
                    Button {
                        if t.0 == "custom" { if !typing { startTyping(g) } } else if polar { polarTemplate(t.0, abs(A.xmax ?? 5)) } else { template(t.0, A) }
                    } label: { CardChip(text: t.1, on: on) }
                    .buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
                if !polar { Button { ed.openFit() } label: { CardChip(text: "Fit to points", icon: "circle.dotted", on: g.fit != nil && !typing) }.buttonStyle(.plain) }
            }
        }
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    struct Param { var key: String, name: String, step: Double, lo: Double, hi: Double, whole = false }
    /// The numbers of the curve's type that you can drag. How far and how finely depends on the graph: on one that goes
    /// to 1000, a parabola's x² number is in thousandths.
    func params(_ g: ShapeGeo, _ A: ShapeGeo) -> [Param] {
        let y0 = A.ymin ?? 0, y1 = A.ymax ?? 10, x0 = A.xmin ?? 0, x1 = A.xmax ?? 10
        let R = max(y1 - y0, 1e-9), Wd = max(x1 - x0, 1e-9), RR = abs(A.xmax ?? 5)
        func p(_ k: String, _ l: String, _ lo: Double, _ hi: Double) -> Param { Param(key: k, name: l, step: MathStep.nice(hi - lo), lo: lo - (hi - lo) * 4, hi: hi + (hi - lo) * 4) }
        if g.fit != nil { return [] }
        if g.polar == true {
            switch g.tpl ?? "pcirc" {
            case "pcirc": return [p("a", "Radius", 0, RR)]
            case "rose": return [p("a", "Size", 0, RR), Param(key: "b", name: "Petals", step: 1, lo: 1, hi: 24, whole: true)]
            case "card": return [p("a", "Size", 0, RR / 2)]
            case "spiral": return [p("a", "Growth", 0, RR / .pi)]
            default: return []
            }
        }
        let far = max(abs(x0), abs(x1), Wd / 2), k = g.deg == true ? 180 / Double.pi : 1
        switch g.tpl == "cos" ? "sin" : (g.tpl ?? "") {
        case "lin": return [p("a", "Slope", -4 * R / Wd, 4 * R / Wd), p("b", "Intercept", y0 - R, y1 + R)]
        case "quad": return [p("a", "x\u{00B2}", -4 * R / (far * far), 4 * R / (far * far)), p("b", "x", -4 * R / far, 4 * R / far), p("c", "Constant", y0 - R, y1 + R)]
        case "sin": return [p("a", "Amplitude", -R, R), p("b", "Frequency", 0, 40 * .pi / Wd * k), p("c", "Phase", -.pi * k, .pi * k), p("d", "Shift up", y0 - R, y1 + R)]
        case "exp": return [p("a", "Scale", -R, R), p("b", "Rate", -20 / far, 20 / far), p("c", "Shift up", y0 - R, y1 + R)]
        default: return []
        }
    }

    // MARK: typing
    /// The equation goes onto the keypad as it is; the curve only changes once you change something.
    func startTyping(_ g: ShapeGeo) { start = g; expr = Plots.typed(g); fresh = false; typing = true }
    /// A curve just added from the graph's card opens with the keypad up.
    func openTyping() {
        guard ed.eqTyping else { return }
        ed.eqTyping = false
        let id = ed.shp?.id
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard let g = ed.shpStroke?.geo, ed.shp?.id == id else { return }
            startTyping(g); fresh = true
        }
    }
    /// While typing: the curve follows each valid equation (one Undo step when the keypad closes).
    func preview(_ e: String) {
        guard Settings.shared.t.graph.live != false else { return }
        enter(e, commit: false)
    }
    private func enter(_ e: String, commit: Bool) {
        guard let g = ed.shpStroke?.geo, ed.reads(e, g) else { return }
        var n = Plots.unfit(g); n.tpl = "custom"; n.expr = e; push(n, commit: commit)
    }
    /// Done on the keypad. An equation that can't be read keeps it open (it has a red edge); one that's as it was leaves
    /// the curve what it was, its numbers still there to drag.
    func finishTyping() {
        guard let g = ed.shpStroke?.geo, ed.reads(expr, g) else { return }
        if let s = start, expr == Plots.typed(s) { if ed.shapeBefore != nil { push(s, commit: false); ed.finishShape() } }
        else { enter(expr, commit: true) }
        typing = false
    }
    func backToGraph() {
        guard let gid = ed.shpStroke?.geo?.gid, let sh = ed.shp, let ax = ed.axesByID(sh.page, gid) else { return }
        typing = false
        ed.openShape(ax.id)
    }

    // MARK: changes
    func value(_ g: ShapeGeo, _ k: String) -> Double { let v = k == "a" ? g.a ?? 0 : k == "b" ? g.b ?? 0 : k == "c" ? g.c ?? 0 : g.d ?? 0; return v.isFinite ? v : 0 }
    func set(_ k: String, _ v0: Double, commit: Bool) {
        guard v0.isFinite, abs(v0) < 1e6, let g0 = ed.shpStroke?.geo else { return }
        var g = Plots.unfit(g0)
        let v = v0 == 0 ? 0 : Double(Fits.num(v0, 10)) ?? v0          // 0.3, not 0.30000000000000004
        switch k { case "a": g.a = v; case "b": g.b = v; case "c": g.c = v; default: g.d = v }
        push(g, commit: commit)
    }
    /// A change to how it's shown: a fit stays a fit.
    func keep(_ f: (inout ShapeGeo) -> Void) { guard var g = ed.shpStroke?.geo else { return }; f(&g); push(g, commit: true) }
    func push(_ g: ShapeGeo, commit: Bool) {
        guard let s = ed.shpStroke, let sh = ed.shp else { return }
        ed.applyShape(ed.plotStroke(s, g, sh.page), commit: commit, label: "Curve edited")
    }
    /// Trig in degrees or radians. A sine or cosine keeps its shape (its numbers change); a typed equation is read the other way.
    func degrees(_ on: Bool) {
        keep { g in
            if g.tpl == "sin" || g.tpl == "cos" { let k = on ? 180 / Double.pi : Double.pi / 180; g.b = g.b.map { Plots.tidy($0 * k) }; g.c = g.c.map { Plots.tidy($0 * k) } }
            g.deg = on ? true : nil
        }
        Settings.shared.t.graph.deg = on
    }

    func polarTemplate(_ t: String, _ RR: Double) {
        guard let g0 = ed.shpStroke?.geo else { return }
        var g = Plots.unfit(g0)
        let old = Plots.typed(g)
        typing = false
        g.tpl = t; g.t0 = 0; g.t1 = 2 * .pi
        switch t {
        case "pcirc": g.a = Plots.tidy(RR / 2)
        case "rose": g.a = Plots.tidy(RR * 0.8); g.b = 3
        case "card": g.a = Plots.tidy(RR / 2.2)
        case "spiral": g.a = Plots.tidy(RR / (4 * .pi)); g.t1 = 4 * .pi
        default: g.expr = old.isEmpty ? "x" : old
        }
        push(g, commit: true)
    }
    /// A line, parabola, wave or exponential that fills the graph it's on.
    func template(_ t: String, _ A0: ShapeGeo) {
        guard let g0 = ed.shpStroke?.geo else { return }
        var g = Plots.unfit(g0), A = A0; Shapes.normAxes(&A)
        let ymin = A.ymin ?? 0, ymax = A.ymax ?? 10, xmin = A.xmin ?? 0, xmax = A.xmax ?? 10
        let R = max(ymax - ymin, 1e-9), Wd = max(xmax - xmin, 1e-9), mid = (ymax + ymin) / 2
        let h = xmin <= 0 && xmax >= 0 ? 0 : (xmin + xmax) / 2         // a parabola's lowest point: at 0, or the middle when 0 isn't there
        let old = Plots.typed(g)
        typing = false
        g.tpl = t; g.deg = t == "custom" ? g.deg : nil
        switch t {
        case "lin": g.a = Plots.tidy(R / Wd); g.b = Plots.tidy(ymin - R / Wd * xmin)
        case "quad": let a = R / (Wd * Wd) * 2; g.a = Plots.tidy(a); g.b = Plots.tidy(-2 * a * h); g.c = Plots.tidy(ymin + a * h * h)
        case "sin", "cos": g.a = Plots.tidy(R / 4); g.b = Plots.tidy(4 * .pi / Wd); g.c = 0; g.d = Plots.tidy(mid)
        case "exp": let b = log(max(R, 1.1)) / Wd; g.a = xmin > 0 ? Plots.tidy(exp(-b * xmin)) : 1; g.b = Plots.tidy(b); g.c = Plots.tidy(ymin)
        default: g.expr = old.isEmpty ? "x" : old
        }
        push(g, commit: true)
    }
}

/// Typing an equation without the system keyboard: numbers, x, operators, powers, roots and the usual functions.
/// The equation is a row of pieces ("sin(" is one piece) with a cursor between them: ‹ › move it, ⌫ takes off
/// the piece before it, and new pieces go in at the cursor. It reads like paper (x², √, π) while you type.
struct MathKeypad: View {
    @Binding var expr: String
    var polar = false
    var deg = false
    var fresh = false                       // the first key replaces what's there (a new curve)
    var slim = false                        // a narrow card: the functions go under the numbers
    var defs: [String: String] = [:]        // the notebook's variables and functions: each has a key
    var letters = true                      // other letters can be typed (they become variables)
    var live: ((String) -> Void)? = nil
    @State private var toks: [String] = []
    @State private var cur = 0
    @State private var used = false         // a key has been pressed
    static let words = ["arcsin(", "arccos(", "arctan(", "asin(", "acos(", "atan(", "sqrt(", "sin(", "cos(", "tan(", "abs(", "exp(", "log(", "ln(", "^(2)", "^(3)", "pi", "theta"] + Plots.funcs.flatMap { [$0 + "(", $0] }
    var ok: Bool { Plots.parse(expr, deg: deg, defs: GraphDefs.filled(expr, defs)) != nil }
    var names: Set<String> { Set(defs.keys.map { $0.replacingOccurrences(of: "()", with: "") }) }
    /// Splits an equation into pieces, the named functions whole.
    static func tokens(_ e: String, names: Set<String> = []) -> [String] {
        let words = names.filter { $0.count > 1 }.sorted { $0.count > $1.count } + Self.words
        var out: [String] = [], s = Substring(e.replacingOccurrences(of: " ", with: ""))
        while !s.isEmpty {
            if let w = words.first(where: { s.hasPrefix($0) }) { out.append(w); s = s.dropFirst(w.count) }
            else { out.append(String(s.first!)); s = s.dropFirst() }
        }
        // the × that only keeps a name apart from what's next to it isn't shown (see GraphDefs.join)
        var i = 1
        while i + 1 < out.count {
            if out[i] == "*", GraphDefs.join([out[i - 1], out[i + 1]], names: named(out, names)) == out[i - 1] + "*" + out[i + 1] { out.remove(at: i) } else { i += 1 }
        }
        return out
    }
    /// Which pieces are names: the ones there are, and any other single letter.
    static func named(_ toks: [String], _ names: Set<String>) -> Set<String> { names.union(toks.filter { $0.count == 1 && GraphDefs.clean($0) == $0 }) }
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
        case "theta": return "θ"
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
    static let digits: [[(String, String)]] = [[("7", "7"), ("8", "8"), ("9", "9"), ("÷", "/")], [("4", "4"), ("5", "5"), ("6", "6"), ("×", "*")],
                                               [("1", "1"), ("2", "2"), ("3", "3"), ("−", "-")], [("0", "0"), ("x", "x"), (".", "."), ("+", "+")]]
    static let functions: [(String, String)] = [("sin", "sin("), ("cos", "cos("), ("tan", "tan("), ("ln", "ln("), ("log", "log("), ("eˣ", "exp("), ("|x|", "abs("),
                                                ("sin⁻¹", "asin("), ("cos⁻¹", "acos("), ("tan⁻¹", "atan("), ("e", "e")]
    /// The equation (with its cursor) over a calculator layout: numbers and operators on the left, powers, roots,
    /// brackets and π on the right, the functions in a row you can swipe.
    var body: some View {
        let side = slim ? AnyLayout(VStackLayout(spacing: 6)) : AnyLayout(HStackLayout(alignment: .top, spacing: 8))
        VStack(spacing: 8) {
            Text(display).font(.system(size: 24, design: .serif)).lineLimit(1).minimumScaleFactor(0.4)
                .foregroundStyle(fresh && !used ? Color.secondary : Color.primary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 14).frame(height: 46).fieldBG()
                .overlay(RoundedRectangle(cornerRadius: UIK.field, style: .continuous).stroke(expr.isEmpty || ok ? .clear : Color.red, lineWidth: 1.5))
            side {
                Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                    ForEach(Self.digits, id: \.first!.0) { row in
                        GridRow { ForEach(row, id: \.0) { k in key(polar && k.0 == "x" ? "θ" : k.0, k.1) } }
                    }
                }
                VStack(spacing: 6) {
                    Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow { key("x²", "^(2)"); key("xʸ", "^"); key("√", "sqrt(") }
                        GridRow { key("(", "("); key(")", ")"); key("π", "pi") }
                    }
                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 6) { ForEach(Self.functions, id: \.0) { k in Button { tap(k.1) } label: { Text(k.0).font(.system(size: 15, weight: .medium)).frame(minHeight: 44) }.buttonStyle(.panel) } }
                    }
                    if letters || !defs.isEmpty { nameKeys }
                    Grid(horizontalSpacing: 6, verticalSpacing: 6) {
                        GridRow { key("‹", "<", say: "Move left"); key("›", ">", say: "Move right"); key("⌫", "back", say: "Delete") }
                    }
                }
                .frame(width: slim ? nil : 226)
            }
        }
        .padding(.top, 4)
        .onAppear { toks = Self.tokens(expr, names: names); cur = toks.count }
    }
    /// Your variables and functions, then any other letter (it becomes a variable with a slider).
    var nameKeys: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 6) {
                ForEach(defs.keys.sorted { ($0.hasSuffix("()") ? 1 : 0, $0) < ($1.hasSuffix("()") ? 1 : 0, $1) }, id: \.self) { k in
                    let fn = k.hasSuffix("()"), n = fn ? String(k.dropLast(2)) : k
                    Button { tap(n); if fn { tap("(") } } label: { Text(fn ? n + "(x)" : n).font(.system(size: 17, weight: .medium, design: .serif)).italic().foregroundStyle(Color.accentColor).frame(minWidth: 18, minHeight: 44) }.buttonStyle(.panel)
                }
                if letters {
                    ForEach(GraphDefs.letters.filter { !names.contains($0) }.prefix(defs.isEmpty ? 6 : 4), id: \.self) { n in
                        Button { tap(n) } label: { Text(n).font(.system(size: 17, weight: .medium, design: .serif)).italic().frame(minWidth: 18, minHeight: 44) }.buttonStyle(.panel).accessibilityLabel("New variable \(n)")
                    }
                }
            }
        }
    }
    func tap(_ ins: String) {
        if fresh && !used, !["<", ">", "back"].contains(ins) {
            // what's there goes, unless the key carries on from it
            if !["+", "-", "*", "/", "^", "^(2)"].contains(ins) { toks = []; cur = 0 }
        }
        used = true
        switch ins {
        case "<": cur = max(0, cur - 1)
        case ">": cur = min(toks.count, cur + 1)
        case "back": back()
        default: toks.insert(ins, at: min(cur, toks.count)); cur += 1; changed()
        }
    }
    func key(_ label: String, _ ins: String, say: String? = nil) -> some View {
        Button { tap(ins) } label: {
            Text(label).font(.system(size: 19, weight: .medium, design: label == "x" || label == "θ" ? .serif : .default))
                .italic(label == "x" || label == "θ")
                .frame(maxWidth: .infinity, minHeight: 44)
        }
        .buttonStyle(.panel).accessibilityLabel(say ?? label)
    }
    func back() {
        guard cur > 0, cur <= toks.count else { return }
        toks.remove(at: cur - 1); cur -= 1; changed()
    }
    func changed() {
        expr = GraphDefs.join(toks, names: Self.named(toks, names))
        if ok { live?(expr) }
    }
}

/// A number you can drag sideways to change (one step per few points), or tap to type.
struct DragNum: View {
    let label: String
    let value: Double
    let step: Double
    let lo: Double, hi: Double
    var whole = false                       // whole numbers only (a rose's petals)
    let set: (Double, Bool) -> Void
    @State private var start: Double?
    @State private var last: Double?
    @State private var typing = false
    var body: some View {
        let v = last ?? value
        HStack(spacing: 7) {
            Text(label).font(.system(size: 14)).foregroundStyle(.secondary)
            Text(Plots.num(v)).font(.system(size: 16, weight: .semibold).monospacedDigit()).foregroundStyle(Color.accentColor)
            Image(systemName: "arrow.left.and.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
        }
        .padding(.horizontal, 13).frame(height: 36).fieldBG(capsule: true)
        .frame(minHeight: 44).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 4)
            .onChanged { g in
                let b = start ?? value; if start == nil { start = b }
                guard step > 0, step.isFinite else { return }
                // (a number typed past the usual range is dragged from where it is)
                let n = min(max(((b / step).rounded() + (g.translation.width / 9).rounded()) * step, min(lo, b)), max(hi, b))
                if n != last { last = n; set(n, false) }
            }
            .onEnded { _ in if let n = last { set(n, true) }; start = nil; last = nil })
        .onTapGesture { typing = true }
        .popover(isPresented: $typing, arrowEdge: .bottom) {
            NumberPad(start: Fits.num(value, 8)) { n in set(whole ? min(max(n.rounded(), lo), hi) : n, true); typing = false }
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
    var unit = ""
    let set: (Double) -> Void
    @State private var typing = false
    var body: some View {
        Button { typing = true } label: {
            Text(NumField.show(value, unit)).font(.system(size: 15, weight: .semibold).monospacedDigit()).foregroundStyle(Color.primary).lineLimit(1)
                .padding(.horizontal, 10).frame(minWidth: 50, minHeight: 36).fieldBG()
                .overlay(RoundedRectangle(cornerRadius: UIK.field, style: .continuous).stroke(typing ? Color.accentColor : .clear, lineWidth: 2))
                .frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .popover(isPresented: $typing, arrowEdge: .bottom) {
            // (the whole number, not the rounded one that's shown)
            NumberPad(start: Fits.num(value, 10)) { n in set(min(max(n, lo), hi)); typing = false }
                .presentationCompactAdaptation(.popover).popSurface()
        }
    }
    static func show(_ v: Double, _ unit: String) -> String { let t = fmt(v); return unit.isEmpty || t == "0" ? t : t == "1" ? unit : t == "-1" ? "-" + unit : t + unit }
    /// Three decimals, or three figures when it's smaller than that.
    static func fmt(_ v: Double) -> String {
        guard v.isFinite else { return "–" }
        if abs(v) < 1e9, abs(v) >= 0.1 || v == 0 { return Fits.num((v * 1000).rounded() / 1000, 12) }
        return abs(v) < 1 ? Fits.num(v, 3) : String(format: "%g", v)
    }
}

/// The points card, docked under its graph: a table of points (typed, pasted, imported, or tapped onto the graph) and
/// the fit through them.
struct FitPanel: View {
    @ObservedObject var ed: EditorController
    var room: CGFloat = 640                 // how wide it may be
    var bare = false                        // inside the graph panel
    @State private var importing = false
    @State private var px: Double = 0
    var body: some View {
        // side by side, or the table over the fit on a narrow screen
        let wide = room >= 600
        let both = wide ? AnyLayout(HStackLayout(alignment: .top, spacing: 18)) : AnyLayout(VStackLayout(alignment: .leading, spacing: 8))
        VStack(alignment: .leading, spacing: 8) {
            if ed.fitResize, let r = ed.fitRoom() { resize(r) }
            both {
                table(wide ? 190 : 140).frame(width: wide ? 230 : nil)
                fit
            }
        }
        .modifier(GraphCard(width: bare ? nil : min(640, max(300, room))))
        .onDisappear { ed.fitResize = false; ed.fitImported = nil }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.commaSeparatedText, .tabSeparatedText, .plainText, .text]) { r in
            if case .success(let u) = r { ed.importPoints(from: u) }
        }
    }

    func resize(_ r: (xmin: Double, xmax: Double, ymin: Double, ymax: Double)) -> some View {
        HStack(spacing: 8) {
            VStack(alignment: .leading, spacing: 2) {
                Text(ed.fitImported.map { "Imported \($0.1) points from \($0.0)" } ?? "Some points are off the graph").font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("Resize to x \(NumField.fmt(r.xmin)) to \(NumField.fmt(r.xmax)), y \(NumField.fmt(r.ymin)) to \(NumField.fmt(r.ymax))?").font(.footnote).foregroundStyle(.secondary).lineLimit(2)
            }
            Spacer(minLength: 6)
            Button("Keep size") { ed.fitResize = false; ed.fitImported = nil }.buttonStyle(.panel)
            Button("Resize") { ed.resizeToPoints(); ed.fitImported = nil }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        }
        .padding(10).fieldBG()
    }

    func table(_ most: CGFloat) -> some View {
        let d = ed.fitData, n = d.count / 2
        return VStack(alignment: .leading, spacing: 2) {
            HStack {
                Text("Points").font(.headline)
                Spacer()
                Menu {
                    Button("Paste", systemImage: "doc.on.clipboard") { if let t = UIPasteboard.general.string { ed.importPoints(t, replace: false) } else { UIState.shared.say("Nothing to paste") } }
                    Button("Import CSV", systemImage: "square.and.arrow.down") { importing = true }
                    Divider()
                    Button("Delete points", systemImage: "trash", role: .destructive) { ed.shapeAction("del") }
                } label: { CardIcon.face("ellipsis") }
                .accessibilityLabel("More for points")
            }
            if n > 0 {
                HStack(spacing: 6) { Text("x").frame(maxWidth: .infinity); Text("y").frame(maxWidth: .infinity); Spacer().frame(width: 44) }
                    .font(.system(size: 14, design: .serif)).italic().foregroundStyle(.secondary)
                // (rows are made as they're scrolled to: an imported file can have thousands)
                ScrollView {
                    LazyVStack(spacing: 2) {
                        ForEach(0..<n, id: \.self) { k in
                            if k * 2 + 1 < d.count {
                                HStack(spacing: 6) {
                                    NumField(value: d[k * 2]) { v in ed.editPoint(k, x: v); ed.checkFitRoom() }.frame(maxWidth: .infinity)
                                    NumField(value: d[k * 2 + 1]) { v in ed.editPoint(k, y: v); ed.checkFitRoom() }.frame(maxWidth: .infinity)
                                    Button { ed.removePoint(k) } label: { Image(systemName: "minus.circle.fill").font(.system(size: 17)).foregroundStyle(.secondary).frame(width: 44, height: 44).contentShape(Rectangle()) }
                                        .buttonStyle(.plain).accessibilityLabel("Remove point \(k + 1)")
                                }
                            }
                        }
                    }
                }
                .frame(height: min(most, CGFloat(n) * 46))
            }
            Button { ed.addRow(); ed.checkFitRoom() } label: { Label("Row", systemImage: "plus").font(.subheadline.weight(.semibold)).frame(maxWidth: .infinity, minHeight: 44) }
                .buttonStyle(.panel)
            Text("Tap the graph to add a point. Drag a point to move it.").font(.caption).foregroundStyle(.secondary).padding(.top, 4)
        }
    }

    var fit: some View {
        let n = ed.fitData.count / 2, fg = ed.openFitCurve?.geo
        return VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 0) {
                Text("Fit").font(.headline)
                Spacer()
                StyleDot(ed: ed)
                if !bare { ToSideButton(ed: ed) }
                if !bare { CardIcon(sf: "chart.xyaxis.line", label: "Graph settings") { if let gid = ed.openGid, let sh = ed.shp, let ax = ed.axesByID(sh.page, gid) { ed.openShape(ax.id) } } }
                CardIcon(sf: "checkmark", label: "Done") { ed.closeShape() }
            }
            FlowRow(spacing: 6) {
                ForEach(Fits.kinds, id: \.0) { k in
                    let on = fg?.fit == k.0
                    Button { ed.setFit(k.0) } label: { CardChip(text: k.1, on: on) }.buttonStyle(.plain).accessibilityAddTraits(on ? .isSelected : [])
                }
            }
            .disabled(n < 2).opacity(n < 2 ? 0.4 : 1)
            if let g = fg, n >= 2 { result(g, n) }
        }
        .toggleStyle(.switch).font(.subheadline)
    }

    @ViewBuilder func result(_ g: ShapeGeo, _ n: Int) -> some View {
        if let r2 = g.r2 {
            VStack(alignment: .leading, spacing: 4) {
                Text("y = " + Plots.pretty(Plots.text(g))).font(.system(size: 21, design: .serif)).italic().lineLimit(2).minimumScaleFactor(0.5)
                Text("R² = \(String(format: "%.4f", r2)) · \(n) points" + (g.fit == "best" ? " · " + (Fits.kinds.first { $0.0 == g.fitK }?.1 ?? "") : ""))
                    .font(.footnote.monospacedDigit()).foregroundStyle(.secondary)
            }
            .padding(.horizontal, 12).padding(.vertical, 8).frame(maxWidth: .infinity, alignment: .leading).fieldBG()
            Toggle("Show residuals", isOn: Binding(get: { ed.shpStroke?.geo?.res == true }, set: { ed.residuals($0) })).frame(minHeight: 38)
            Toggle("Show equation on graph", isOn: Binding(get: { g.eqLabel == true }, set: { v in ed.fitCurveSet { $0.eqLabel = v ? true : nil } })).frame(minHeight: 38)
            Toggle("Extend past the points", isOn: Binding(get: { g.ext == true }, set: { v in ed.fitCurveSet { $0.ext = v ? true : nil } })).frame(minHeight: 38)
            HStack(spacing: 8) {
                Text("Predict")
                Text("x =").font(.system(size: 15, design: .serif)).italic()
                NumField(value: px) { px = $0 }
                Text("y =").font(.system(size: 15, design: .serif)).italic()
                Text(ed.predict(px).map(NumField.fmt) ?? "–").font(.body.weight(.semibold).monospacedDigit())
            }
            HStack(spacing: 8) {
                Button { ed.copyFitEquation() } label: { Text("Copy equation").frame(maxWidth: .infinity, minHeight: 44) }.buttonStyle(.panel)
                Button { ed.keepFit() } label: { Text("Keep as curve").frame(maxWidth: .infinity, minHeight: 30) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
            }
        } else {
            let need = g.fit == "quad" ? 3 : g.fit == "cubic" || g.fit == "sin" ? 4 : g.fit == "best" ? 3 : 2
            Text(n < need ? "Needs \(need) points" : "These points don't suit this fit").foregroundStyle(.secondary).frame(minHeight: 38)
        }
    }
}
