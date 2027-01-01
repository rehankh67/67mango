import SwiftUI

/// Everything about a graph in one panel at the side: its equations and points, the variables and functions every graph in
/// the notebook can use, and the axes. It shares its place with the AI window, the index and the side window: one at a time.
struct GraphPanel: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var ui: UIState
    @State private var tab = "eq"
    @State private var width: CGFloat = 300
    @State private var open: String?                // the variable whose row is open
    @State private var typing: String?              // the variable being typed
    @State private var expr = ""
    @State private var naming = false
    @State private var name = ""

    var body: some View {
        let at = ed.panelGraph
        VStack(spacing: 8) {
            header(at)
            if at != nil {
                Picker("Show", selection: $tab) { Text("Equations").tag("eq"); Text("Axes").tag("axes") }.pickerStyle(.segmented)
            }
            ScrollViewReader { sp in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if let at, tab == "axes" {
                            if ed.shpStroke?.kind == "axes" { AxisPanel(ed: ed, room: width, bare: true) }
                            else { Color.clear.frame(height: 1).onAppear { ed.pickPart(at.page, at.axes) } }
                        } else {
                            if let at { equations(at) } else { none }
                            variables
                        }
                    }
                    .padding(.bottom, 12)
                    .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
                }
                .scrollIndicators(.hidden).scrollBounceBehavior(.basedOnSize)
                .onChange(of: ed.shp?.id) { _, id in if let id { withAnimation(.snappy) { sp.scrollTo(id, anchor: .top) } } }
            }
        }
        .padding(12)
        .onAppear { ed.gatherDefs() }
        .onChange(of: ui.demo) { _, d in if d == "graphaxes" { tab = "axes" } }
        .onChange(of: tab) { _, t in if t == "axes", let at { ed.pickPart(at.page, at.axes) } }
        .onChange(of: ed.shp) { _, s in if let k = ed.shpStroke?.kind, s != nil { if k != "axes" { tab = "eq" } } else { tab = "eq" } }
        .onChange(of: ed.redoN) { was, now in
            if let n = open, !ed.defs.contains(where: { $0.n == n }) { open = nil }
            if now > was { typing = nil }         // Undo took back what was being typed
        }
        .onDisappear { ed.finishDefs() }
        .alert("Name", isPresented: $naming) {
            TextField("a", text: $name).textInputAutocapitalization(.never).autocorrectionDisabled()
            Button("Cancel", role: .cancel) {}
            Button("Rename") { if let n = open { ed.renameDef(n, to: name); open = nil } }
        } message: { Text("One letter, or one with an index like v_0.") }
    }

    func header(_ at: (page: Int, axes: Stroke)?) -> some View {
        let all = ed.graphs(at?.page ?? ed.curPage), k = all.firstIndex { $0.id == at?.axes.id }
        return HStack(spacing: 8) {
            if all.count > 1, let at, let k {
                Menu {
                    ForEach(Array(all.enumerated()), id: \.element.id) { i, a in
                        Button { ed.pickPart(at.page, a); tab = "eq" } label: { if i == k { Label(title(a, i), systemImage: "checkmark") } else { Text(title(a, i)) } }
                    }
                } label: {
                    HStack(spacing: 5) { Text(title(all[k], k)).font(.system(size: 15, weight: .semibold)).lineLimit(1); Image(systemName: "chevron.down").font(.system(size: 11, weight: .bold)).foregroundStyle(.secondary) }
                        .foregroundStyle(Color.primary).frame(minHeight: 36).contentShape(Rectangle())
                }
            } else { Text("Graph").font(.system(size: 15, weight: .semibold)).frame(minHeight: 36) }
            Spacer(minLength: 4)
            Button { ed.closeGraphPanel() } label: { Image(systemName: "xmark").font(.system(size: 12, weight: .bold)).frame(width: 30, height: 30) }
                .buttonStyle(.bordered).buttonBorderShape(.circle).accessibilityLabel("Close the graph panel")
        }
        .contentShape(Rectangle())
        // swiped back to its edge
        .gesture(DragGesture(minimumDistance: 24).onEnded { g in if abs(g.translation.width) > 70, abs(g.translation.height) < 60 { ed.closeGraphPanel() } })
    }
    func title(_ a: Stroke, _ i: Int) -> String {
        let x = a.geo?.xname ?? "", y = a.geo?.yname ?? ""
        return !x.isEmpty && !y.isEmpty && (x != "x" || y != "y") ? "\(y) against \(x)" : "Graph \(i + 1)"
    }
    var none: some View {
        VStack(alignment: .leading, spacing: 8) {
            Text("No graph on this page").foregroundStyle(.secondary)
            Button { ed.insertGraph() } label: { Label("Add a graph", systemImage: "plus").frame(maxWidth: .infinity, minHeight: 32) }.buttonStyle(.borderedProminent).buttonBorderShape(.capsule)
        }
        .padding(.vertical, 6)
    }

    // MARK: equations
    @ViewBuilder func equations(_ at: (page: Int, axes: Stroke)) -> some View {
        let gid = at.axes.geo?.gid, polar = at.axes.geo?.polar == true
        let list = (ed.nb.pages[safe: at.page]?.strokes ?? []).filter { ($0.kind == "plot" || $0.kind == "pts") && $0.geo?.gid == gid }
        ForEach(list, id: \.id) { c in
            Group {
                if ed.shp?.id == c.id {
                    if c.kind == "pts" { FitPanel(ed: ed, room: width, bare: true).padding(10).fieldBG() }
                    else { CurvePanel(ed: ed, room: width, bare: true).padding(10).fieldBG() }
                } else { row(c, at.page) }
            }
            .id(c.id)
        }
        HStack(spacing: 6) {
            Button { ed.pickPart(at.page, at.axes); if let g = ed.shpStroke?.geo { AxisPanel(ed: ed).addEquation(g) } } label: { CardChip(text: "Equation", icon: "plus") }.buttonStyle(.plain)
            if !polar, !list.contains(where: { $0.kind == "pts" }) { Button { ed.pickPart(at.page, at.axes); ed.openFit() } label: { CardChip(text: "Points", icon: "plus") }.buttonStyle(.plain) }
        }
    }
    func row(_ c: Stroke, _ page: Int) -> some View {
        let g = c.geo ?? ShapeGeo(), r = g.polar == true, off = g.off == true
        let t = c.kind == "pts" ? "\((g.data?.count ?? 0) / 2) points" : (r ? "r = " : "y = ") + Plots.pretty(Plots.text(g), polar: r)
        return HStack(spacing: 2) {
            // the colour is the switch: hollow when it's hidden
            if c.kind == "plot" {
                Button { ed.hideCurve(page, c.id) } label: {
                    Circle().strokeBorder(Color(hex: c.color), lineWidth: off ? 2 : 11).frame(width: 22, height: 22).frame(width: 40, height: 44).contentShape(Rectangle())
                }
                .buttonStyle(.plain).accessibilityLabel(off ? "Show" : "Hide")
            } else { Image(systemName: "circle.dotted").foregroundStyle(.secondary).frame(width: 40, height: 44) }
            Button { ed.pickPart(page, c) } label: {
                Text(t).font(c.kind == "pts" ? .system(size: 16) : .system(size: 18, design: .serif).italic()).lineLimit(1).minimumScaleFactor(0.6)
                    .foregroundStyle(off ? Color.secondary : Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 4).fieldBG()
    }

    // MARK: variables
    @ViewBuilder var variables: some View {
        VStack(alignment: .leading, spacing: 1) {
            Text("Variables").font(.headline)
            Text("For every graph in this notebook").font(.caption).foregroundStyle(.secondary)
        }
        .padding(.top, 10)
        ForEach(ed.defs) { d in
            VStack(alignment: .leading, spacing: 4) {
                if typing == d.n { type(d) }
                else if let v = d.number { slider(d, v) }
                else { worked(d) }
                if open == d.n, typing != d.n { more(d) }
            }
            .padding(.horizontal, 10).padding(.vertical, 4).fieldBG()
        }
        HStack(spacing: 6) {
            Button { _ = ed.addDef() } label: { CardChip(text: "Variable", icon: "plus") }.buttonStyle(.plain)
            Button { let d = ed.addDef(fn: true); start(d) } label: { CardChip(text: "f(x)", icon: "plus") }.buttonStyle(.plain).accessibilityLabel("Add a function")
        }
    }
    func label(_ d: GraphDef) -> some View {
        Button { withAnimation(.snappy(duration: 0.2)) { open = open == d.n ? nil : d.n } } label: {
            Text(d.n + (d.fn == true ? "(x)" : "") + " =").font(.system(size: 18, design: .serif)).italic().foregroundStyle(Color.primary).frame(minHeight: 44).contentShape(Rectangle())
        }
        .buttonStyle(.plain).accessibilityLabel("\(d.n), options")
    }
    func slider(_ d: GraphDef, _ v: Double) -> some View {
        let (lo, hi) = GraphDefs.ends(d), st = MathStep.nice(hi - lo)
        return HStack(spacing: 8) {
            label(d)
            NumField(value: v) { x in ed.setDef(d.n) { $0.e = Fits.num(x, 10) } }
            SafeSlider(value: v, lo: lo, hi: hi, step: st, live: { x in ed.setDef(d.n, live: true) { $0.e = Fits.num(x, 8) } }, done: { x in ed.setDef(d.n, live: true) { $0.e = Fits.num(x, 8) }; ed.finishDefs() })
                .accessibilityLabel(d.n)
        }
    }
    func worked(_ d: GraphDef) -> some View {
        HStack(spacing: 8) {
            label(d)
            Button { start(d) } label: {
                Text(Plots.pretty(d.e)).font(.system(size: 18, design: .serif)).italic().lineLimit(1).minimumScaleFactor(0.6).foregroundStyle(Color.primary)
                    .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if d.fn == true {
                if let at = ed.panelGraph, at.axes.geo?.polar != true {
                    Button("Plot") { ed.pickPart(at.page, at.axes); if let g = ed.shpStroke?.geo { AxisPanel(ed: ed).addEquation(g, d.n + "(x)") } }.buttonStyle(.panel)
                }
            } else {
                Text(GraphDefs.value(d.n, GraphDefs.map(ed.defs)).map { NumField.fmt($0) } ?? "–").font(.system(size: 15, weight: .semibold)).monospacedDigit().foregroundStyle(.secondary)
            }
        }
    }
    func more(_ d: GraphDef) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            if d.number != nil {
                let (lo, hi) = GraphDefs.ends(d)
                HStack(spacing: 7) {
                    Text("Slider from").font(.subheadline).foregroundStyle(.secondary)
                    NumField(value: lo) { x in ed.setDef(d.n) { $0.lo = x; if let h = $0.hi ?? Optional(10), h <= x { $0.hi = x + 10 } } }
                    Text("to").font(.subheadline).foregroundStyle(.secondary)
                    NumField(value: hi) { x in ed.setDef(d.n) { $0.hi = x; if let l = $0.lo ?? Optional(-10), l >= x { $0.lo = x - 10 } } }
                }
            }
            FlowRow(spacing: 6) {
                Button("Rename") { name = d.n; naming = true }.buttonStyle(.panel)
                Button(d.number != nil ? "Use an equation" : "Edit") { start(d) }.buttonStyle(.panel)
                Button("Delete", role: .destructive) { ed.removeDef(d.n); if !ed.defs.contains(where: { $0.n == d.n }) { open = nil } }.buttonStyle(.panel)
            }
            .font(.system(size: 14, weight: .medium)).padding(.bottom, 6)
        }
    }
    func start(_ d: GraphDef) { ed.finishDefs(); if ed.shp != nil { ed.closeShape() }; expr = d.e; withAnimation(.snappy(duration: 0.2)) { typing = d.n } }
    func type(_ d: GraphDef) -> some View {
        let others = GraphDefs.map(ed.defs.filter { $0.n != d.n })
        return VStack(alignment: .leading, spacing: 4) {
            HStack {
                label(d).disabled(true)
                Spacer()
                CardIcon(sf: "checkmark", label: "Done") { finish(d) }
            }
            MathKeypad(expr: $expr, slim: true, defs: others, letters: true, live: { e in if good(d, e) { ed.setDef(d.n, live: true) { $0.e = e } } })
        }
    }
    /// It reads, and comes to something: a variable to one number, a function without needing itself.
    func good(_ d: GraphDef, _ e: String) -> Bool {
        var m = GraphDefs.map(ed.defs.filter { $0.n != d.n })
        m[d.n + (d.fn == true ? "()" : "")] = e
        m = GraphDefs.filled(e, m)
        return d.fn == true ? Plots.parse(d.n + "(x)", defs: m) != nil : GraphDefs.value(d.n, m) != nil
    }
    func finish(_ d: GraphDef) {
        guard good(d, expr) else { UIState.shared.say(d.fn == true ? "That equation isn't finished" : "A variable needs to come to one number"); return }
        let e = expr
        ed.setDefs(live: true, "") { l in
            if let k = l.firstIndex(where: { $0.n == d.n }) { l[k].e = e }
            for n in GraphDefs.missing(e, GraphDefs.map(l)) { l.append(GraphDef(n: n, e: "1")) }
        }
        typing = nil
        ed.finishDefs()
    }
}

/// The tab at the edge that pulls the graph panel out: there when the page has a graph and nothing else is at the side.
struct GraphTab: View {
    @ObservedObject var ed: EditorController
    var onRight = true
    var body: some View {
        Button { ed.openGraphPanel() } label: {
            VStack(spacing: 7) {
                Image(systemName: "function").font(.system(size: 17, weight: .semibold))
                Image(systemName: onRight ? "chevron.left" : "chevron.right").font(.system(size: 10, weight: .bold)).foregroundStyle(.secondary)
            }
            .foregroundStyle(Color.primary).frame(width: 32, height: 72).glass(Capsule())
            .frame(width: 44, height: 84).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .simultaneousGesture(DragGesture(minimumDistance: 12).onEnded { g in if (onRight ? -g.translation.width : g.translation.width) > 18 { ed.openGraphPanel() } })
        .accessibilityLabel("Graph equations and variables")
    }
}
