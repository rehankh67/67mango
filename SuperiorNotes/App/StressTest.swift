import UIKit

/// CI-only: hammers the editor's ink, eraser, lasso, shapes, undo and page code with random input,
/// renders every page, and reports. If anything crashes, the simulator screenshot shows it.
@MainActor
enum StressTest {
    static var ops = 0
    static var t0 = Date()
    static let total = 3000
    static func log(_ m: String) {
        let u = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0].appendingPathComponent("stress.txt")
        let line = "\(String(format: "%.1f", Date().timeIntervalSince(t0)))s \(m)\n"
        if let h = try? FileHandle(forWritingTo: u) { h.seekToEndOfFile(); h.write(line.data(using: .utf8)!); try? h.close() }
        else { try? line.write(to: u, atomically: true, encoding: .utf8) }
    }
    /// Runs in small chunks on the main queue so the tiled canvas keeps redrawing on its background threads in between.
    static func run(_ ed: EditorController) {
        t0 = Date(); ops = 0; log("start")
        chunk(ed)
    }
    static func chunk(_ ed: EditorController) {
        for _ in 0..<20 { one(ed, round: ops); ops += 1 }
        if ops % 250 == 0 { log("ops \(ops) pages \(ed.nb.pages.count) strokes \(ed.nb.pages.reduce(0) { $0 + $1.strokes.count }) undo \(ed.undoN)") }
        if ops < total { DispatchQueue.main.asyncAfter(deadline: .now() + 0.005) { chunk(ed) } } else { finish(ed) }
    }
    static func one(_ ed: EditorController, round: Int) {
        var rng = SystemRandomNumberGenerator()
        func r(_ a: Double, _ b: Double) -> Double { Double.random(in: a...b, using: &rng) }
        func stroke(tool: String) -> Stroke {
            var s = Stroke(); s.tool = tool
            s.color = Ink.penColors.randomElement()!; s.w = r(0.6, 8)
            if tool == "hl" { s.w = r(6, 40); s.cap = Bool.random() ? "flat" : "round" }
            if tool == "pencil" { s.grade = Graphite.order.randomElement(); s.seed = Int.random(in: 1..<99999); s.tip = Bool.random() ? "sharp" : "blunt" }
            if tool == "pen" && Int.random(in: 0..<4) == 0 { s.dash = Bool.random() ? "dash" : "dot" }
            var x = r(40, 760), y = r(40, 1000)
            let n = Int.random(in: 1..<160)
            for _ in 0..<n { x = Geo.clamp(x + r(-14, 14), 0, 800); y = Geo.clamp(y + r(-14, 14), 0, 1035); s.pts += [x, y, r(0.05, 1)] }
            if tool == "pencil" { s.tl = (0..<n).map { _ in r(0.3, 1.5) } }
            return s
        }
        do {
            let i = Int.random(in: 0..<ed.nb.pages.count)
            if Int.random(in: 0..<6) == 0 { ed.canvas?.refresh(i) }
            switch Int.random(in: 0..<22) {
            case 0...8: ed.commit(stroke(tool: ["pen", "pen", "pencil", "hl"].randomElement()!), page: i)
            case 9:
                ed.set.t.er.mode = Bool.random() ? "stroke" : "precision"; ed.set.t.er.r = r(3, 60)
                ed.eraseBegin(); for _ in 0..<20 { ed.eraseAt(i, r(0, 800), r(0, 1035)) }; ed.eraseEnd()
            case 10:
                ed.set.t.sel = Bool.random() ? "stroke" : "precision"
                let cx = r(100, 700), cy = r(100, 900), rad = r(20, 300)
                let poly = (0..<40).flatMap { k -> [Double] in let a = Double(k) / 40 * 2 * .pi; return [cx + rad * cos(a), cy + rad * sin(a)] }
                ed.finishLasso(poly, page: i)
                if let s = ed.sel {
                    let ss = ed.selStrokes, os = ed.selObjects
                    ed.transformSel(dx: r(-50, 50), dy: r(-50, 50), scale: r(0.5, 1.8), from: s, baseStrokes: ss, baseObjs: os, done: true)
                    switch Int.random(in: 0..<5) { case 0: ed.copy(quiet: true); ed.paste(); case 1: ed.dup(); case 2: ed.delSel(); case 3: ed.cut(); default: ed.clearSel() }
                }
            case 11: ed.undo()
            case 12: ed.redo()
            case 13:
                let s = stroke(tool: "pen")
                if let res = Shapes.recognize(s.pts, force: true, ctx: ed.shapeCtx(i, s.pts, free: false), xshapes: true) { ed.commit(ed.shapeFrom(s, res.0, res.1, page: i), page: i) }
            case 14:
                var s = Stroke(); s.pts = [100, 100, 0.5, 100, 250, 0.5, 100, 400, 0.5, 300, 400, 0.5, 500, 400, 0.5]
                if let res = Shapes.recognize(s.pts, force: true, ctx: ed.shapeCtx(i, s.pts, free: false), xshapes: false) {
                    var ax = ed.shapeFrom(s, res.0, res.1, page: i)
                    if ax.kind == "axes" && Bool.random() {
                        ax = ed.makePolar(ax, page: i); ed.commit(ax, page: i)
                        if var A = ax.geo {
                            Shapes.normAxes(&A); let m = Shapes.AxMap(g: A), rr = r(0.2, 1.2) * A.xmax!, turns = r(0.3, 2.5)
                            var pc = Stroke(); pc.pts = (0...60).flatMap { k -> [Double] in let t = Double(k) / 60 * 2 * .pi * turns, q = rr * (Bool.random() ? 1 : 1 + cos(t)) * r(0.95, 1.05); return [m.X(q * cos(t)), m.Y(q * sin(t)), 0.5] }
                            if let pr = Shapes.recognize(pc.pts, force: Bool.random(), ctx: ed.shapeCtx(i, pc.pts, free: false), xshapes: false) { ed.commit(ed.shapeFrom(pc, pr.0, pr.1, page: i), page: i) }
                        }
                    } else { ed.commit(ax, page: i) }
                }
                var cv = Stroke(); cv.pts = (0...30).flatMap { k -> [Double] in let x = 120 + Double(k) * 12; return [x, 380 - 0.002 * (x - 120) * (x - 120) - r(0, 3), 0.5] }
                if let res = Shapes.recognize(cv.pts, force: Bool.random(), ctx: ed.shapeCtx(i, cv.pts, free: false), xshapes: false) { ed.commit(ed.shapeFrom(cv, res.0, res.1, page: i), page: i) }
            case 15: if ed.nb.pages.count < 6 { ed.addPage(after: i) } else { ed.deletePage(i) }
            case 16: if ed.nb.pages.count < 6 { ed.dupPage(i) }
            case 17: _ = ed.scribbleErase(stroke(tool: "pen").pts, page: i)
            case 18:
                if let s = ed.nb.pages[i].strokes.filter({ $0.kind != nil }).randomElement() {
                    ed.shp = ShapeSel(page: i, id: s.id)
                    for a in ["ellipse", "rect", "line", "lockg", "lockr", "free", "orig", "tri"].shuffled().prefix(3) { ed.shapeAction(a) }
                    if let cur = ed.shpStroke, let h = ed.handles(cur, page: i).randomElement() {
                        ed.applyShape(ed.moved(cur, h.0, r(0, 800), r(0, 1000), page: i), commit: true)
                    }
                    ed.closeShape()
                }
            case 19:
                // equation panel: templates, slider values (incl. extreme), custom expressions, x range
                if let s = ed.nb.pages[i].strokes.filter({ $0.kind == "plot" }).randomElement(), var g = s.geo {
                    ed.shp = ShapeSel(page: i, id: s.id)
                    g.tpl = (g.polar == true ? ["pcirc", "rose", "card", "spiral", "custom"] : ["lin", "quad", "sin", "cos", "exp", "custom"]).randomElement()!
                    if g.polar == true { g.t0 = [0, r(-20, 20), .nan].randomElement()!; g.t1 = [2 * .pi, r(-50, 50), 1e9].randomElement()! }
                    g.a = r(-50, 50); g.b = [r(-10, 10), 0, 1e9, -1e9].randomElement()!; g.c = r(-100, 100); g.d = r(-20, 20)
                    g.expr = ["x^2", "sin(x)/x", "1/x", "ln(x)", "sqrt(x-3)", "2x+", "((", "e^x", "tan(x)", "x^x^x", "", "3(x+1)(x-2)"].randomElement()!
                    if Bool.random() { g.x0 = r(-100, 100); g.x1 = r(-100, 100) }
                    ed.applyShape(ed.plotStroke(s, g, i), commit: Bool.random(), label: "Curve edited")
                    ed.closeShape()
                }
            case 20:
                // move axes so their curves follow
                if let s = ed.nb.pages[i].strokes.filter({ $0.kind == "axes" }).randomElement() {
                    ed.shp = ShapeSel(page: i, id: s.id)
                    if let h = ed.handles(s, page: i).randomElement() { ed.applyShape(ed.moved(s, h.0, r(0, 800), r(0, 1000), page: i), commit: true) }
                    ed.closeShape()
                }
            default: ed.addBookmark(page: i, y: r(0, 1000))
            }
            if round % 250 == 0 {
                for p in ed.nb.pages { _ = PageRenderer.image(page: p, nb: ed.nb, pkg: ed.pkg, width: 400) }
            }
        }
    }
    static func finish(_ ed: EditorController) {
        _ = Exporter.pdf(ed.nb, pkg: ed.pkg, pages: Array(ed.nb.pages.indices), o: ExportOptions())
        ed.flush()
        ed.canvas?.rebuild()
        let n = ed.nb.pages.reduce(0) { $0 + $1.strokes.count }
        log("OK \(ops) ops \(n) strokes")
        UIState.shared.say("Stress OK: \(ops) ops, \(n) strokes, \(String(format: "%.1f", Date().timeIntervalSince(t0)))s")
    }
}
