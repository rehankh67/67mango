import SwiftUI

/// Used only by the GitHub build: `-SNSnap <screen>` opens a screen so the simulator can screenshot it.
@MainActor
enum Snapshot {
    static func startIfNeeded() {
        guard let s = UserDefaults.standard.string(forKey: "SNSnap") else { return }
        let tall = UserDefaults.standard.bool(forKey: "SNPortrait")
        Settings.shared.t.turn = tall ? "portrait" : "landscape"
        func rotate() {
            for case let scene as UIWindowScene in UIApplication.shared.connectedScenes {
                scene.requestGeometryUpdate(.iOS(interfaceOrientations: tall ? .portrait : .landscapeLeft)) { _ in }
                scene.keyWindow?.rootViewController?.setNeedsUpdateOfSupportedInterfaceOrientations()
            }
        }
        rotate()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) { rotate() }
        if let th = UserDefaults.standard.string(forKey: "SNTheme") { Settings.shared.t.theme = th }
        // UI robot: fingers draw (it has no Pencil), and no background handwriting reading
        if UserDefaults.standard.bool(forKey: "SNFinger") { Settings.shared.t.g.finger = "draw"; Settings.shared.t.localOcr = false }
        let lib = Library.shared, ui = UIState.shared
        lib.scan()
        func find(_ name: String) -> Item? { lib.items.values.first { $0.name == name } }
        if let sc = find("Scratch") { seedInk(sc) }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
            switch s {
            case "folder": if let f = find("Physics 1") { lib.go(.library(f.id)) }
            case "newmenu", "library": lib.go(.library(nil))
            case "settings": ui.modal = .settings
            case "setbars", "setrec", "setfiles", "setgest": SettingsDialog.first = ["setbars": "bars", "setrec": "rec", "setfiles": "files"][s] ?? "gestures"; ui.modal = .settings
            case "addonlist": ui.demo = "addons"
            case "habits":
                var h = Habits(); h.pen = [.init(color: "#1b3f9c", w: 2.4, style: "solid", n: 900, len: 9000), .init(color: "#1c6b33", w: 2.4, style: "solid", n: 300, len: 3000), .init(color: "#e8508f", w: 3.6, style: "dash", n: 120, len: 1500)]
                h.hl = [.init(color: "#7fd4ff", w: 18, style: "round", n: 60, len: 9000), .init(color: "#ffb84d", w: 26, style: "flat", n: 30, len: 4000)]; h.papers = ["lined": 40]; h.sizes = ["a4": 40]; h.save()
                ui.modal = .habits(scan: false)
            case "addonreview":
                if var a = Addons.shipped["logic"] { a.id = "gates_mine"; a.name = "My gates"; a.builtin = nil; a.from = "A file: gates.snaddon"; a.can = ["read"]; Addons.shared.offer(a, quiet: false) }
            case "newnb": ui.modal = .newNotebook(parent: nil)
            case "newgroup": ui.modal = .folder(type: .group, parent: nil, edit: nil)
            case "newfolder": ui.modal = .folder(type: .folder, parent: nil, edit: nil)
            case "starter":     // a few of what a new notebook can start as, with covers, then one of them open
                if find("Homework 4") == nil {
                    _ = lib.newNotebook("Lab 5", in: nil, .lab, paper: "eng", cover: Starter.cover("spine", "#30c85e")); _ = lib.newNotebook("Logbook", in: nil, .log, paper: "lined", cover: Starter.cover("dots", "#5e5ce6"))
                    _ = lib.newNotebook("Homework 4", in: nil, .homework, paper: "eng", cover: Starter.cover("band", "#ff5a4f"))
                } else if let h = find("Homework 4") { NotebookFile.update(h.url) { nb in if nb.pages[0].paper?.hasPrefix("cover:") == true { nb.pages.removeFirst() }; return true }; lib.openDoc(h.id) }
            case "customize": if let f = find("Physics 1") { ui.modal = .folder(type: .folder, parent: nil, edit: f.id) }
            case "group": if let g = find("Lab 4 — Projectile motion") { lib.openGroup(g.id) }
            case "search": lib.query = "lab"
            case "memtest": MemTest.run()
            case "memprofile": MemProfile.run()
            case "cpuprofile": CPUProfile.run()
            default:
                if let sc = find("Scratch") {
                    lib.openDoc(sc.id)
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                        guard let ed = ui.editor else { return }
                        switch s {
                        case "pen": ed.fly = "tool"
                        case "addons": AddonPanel.pick = "circuits2"; Addons.shared.change("circuits2") { $0.toolbar = true }; ed.fly = "addons"
                        case "addonform": Addons.shared.form = .init(addon: "beams", function: "sm"); ed.fly = "addons"
                        case "addonpage":       // a few drawings on a page, as they come out
                            ed.addPage(after: ed.curPage)
                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.8) {
                                for (id, fn, x, y) in [("circuits2", "circuit", 60.0, 60.0), ("beams", "sm", 400.0, 60.0), ("diffeq", "field", 60.0, 480.0), ("formulas", "convert", 60.0, 860.0)] {
                                    guard let a = Addons.shipped[id], let b = a.buttons?.first(where: { $0.function == fn }) else { continue }
                                    var i = AddonInput(ed, page: ed.cp); for f in b.fields ?? [] { i.arg[f.key] = f.value ?? "" }
                                    guard var d = Addons.shared.drawNow(a, fn, i) else { continue }
                                    let q = Geo.bounds(d.strokes, []), k = min(1, 330 / (q[2] - q[0]))
                                    for s in d.strokes.indices { for j in stride(from: 0, to: d.strokes[s].pts.count, by: 3) { d.strokes[s].pts[j] = x + (d.strokes[s].pts[j] - q[0]) * k; d.strokes[s].pts[j + 1] = y + (d.strokes[s].pts[j + 1] - q[1]) * k }; d.strokes[s].w *= k }
                                    Addons.shared.put(d, of: a, label: b.name, page: ed.cp, editor: ed, how: .page)
                                }
                            }
                        case "hl": Settings.shared.t.tool = "hl"; ed.fly = "tool"
                        case "index": ed.fly = "index"
                        case "arrange": ui.arranging = true
                        case "more": ui.demo = "more"
                        case "morepage": ui.demo = "morepage"
                        case "pagemenu": ui.demo = "pagemenu"
                        case "battery": ui.demo = "battery"
                        case "marker": Settings.shared.t.tool = "marker"
                        case "notebook": ui.modal = .notebookSettings(sc.id)
                        case "audio", "words":
                            var c = AudioClip(file: "demo.aac", start: Date().timeIntervalSince1970 - 4000, dur: 754, name: "Lecture 12, torsion")
                            c.peaks = (0..<160).map { k in 20 + Int(60 * abs(sin(Double(k) / 7) * cos(Double(k) / 23))) }; c.marks = [92, 410]
                            c.text = "0:00  Okay so last time we looked at circular shafts in pure torsion\n0:09  and the shear stress goes linearly from zero at the centre to its largest at the surface\n0:21  which is why a hollow shaft makes sense"
                            ed.nb.audio = [c]; ed.audioOpen = true; ui.demo = s
                        case "tutor": ed.fly = "ai"
                        case "select":
                            Settings.shared.t.tool = "lasso"
                            let ids = Set(ed.nb.pages[0].strokes.prefix(3).map(\.id))
                            ed.select(0, ids, [])
                        case "export": ui.modal = .export(sc.id, page: 0)
                        case "stress": StressTest.run(ed)
                        case "shape":
                            var st = Stroke(); st.pts = [200, 500, 0.5, 200, 630, 0.5, 200, 760, 0.5, 380, 760, 0.5, 560, 760, 0.5]
                            if let r = Shapes.recognize(st.pts, force: true, ctx: ed.shapeCtx(0, st.pts, free: false), xshapes: false) {
                                let sh = ed.shapeFrom(st, r.0, r.1, page: 0); ed.commit(sh, page: 0)
                            }
                            var cv = Stroke(); cv.color = "#e0352b"; cv.w = 2.6
                            cv.pts = (0...30).flatMap { k -> [Double] in let x = 215 + Double(k) * 8; return [x, 745 - 0.004 * (x - 215) * (x - 215), 0.5] }
                            if let r = Shapes.recognize(cv.pts, force: true, ctx: ed.shapeCtx(0, cv.pts, free: false), xshapes: false) {
                                let sh = ed.shapeFrom(cv, r.0, r.1, page: 0); ed.commit(sh, page: 0); ed.shp = ShapeSel(page: 0, id: sh.id); ed.eqOpen = true; ed.canvas?.refreshShape()
                            }
                            var el = Stroke(); el.pts = (0...40).flatMap { k -> [Double] in let a = Double(k) / 40 * 2 * .pi; return [620 + 80 * cos(a), 300 + 60 * sin(a), 0.5] }
                            if let r = Shapes.recognize(el.pts, force: false, ctx: ed.shapeCtx(0, el.pts, free: false), xshapes: false) { ed.commit(Shapes.make(el, r.0, r.1), page: 0) }
                        case "graphpanel", "graphaxes":       // the graph panel, with variables
                            ed.nb.pages[0].strokes.removeAll { $0.kind == "axes" || $0.kind == "plot" }
                            ed.insertGraph()
                            ed.nb.defs = [GraphDef(n: "a", e: "3.5"), GraphDef(n: "b", e: "0.8"), GraphDef(n: "c", e: "2a"), GraphDef(n: "f", e: "a*cos(b*x)", fn: true)]
                            for (e, c) in [("a*sin(b*x)", "#2f6fe0"), ("x^(2)/c-5", "#e5322d"), ("f(x)+3", "#3cb54a")] {
                                if let g = ed.panelGraph?.axes { ed.pickPart(0, g); AxisPanel(ed: ed).addEquation(g.geo!, e) }
                                if var s = ed.shpStroke { s.color = c; ed.applyShape(s, commit: true) }
                            }
                            ed.openGraphPanel()
                            if s == "graphaxes", let g = ed.panelGraph?.axes { DispatchQueue.main.asyncAfter(deadline: .now() + 0.6) { ed.pickPart(0, g); ui.demo = "graphaxes" } }
                        case "axes", "polaraxes":
                            ed.nb.pages[0].strokes.removeAll { $0.kind == "axes" || $0.kind == "plot" }
                            var st = Stroke(); st.pts = [300, 480, 0.5, 300, 600, 0.5, 300, 720, 0.5, 450, 720, 0.5, 600, 720, 0.5]
                            if let r = Shapes.recognize(st.pts, force: true, ctx: ed.shapeCtx(0, st.pts, free: false), xshapes: false) {
                                var ax = ed.shapeFrom(st, r.0, r.1, page: 0)
                                if s == "polaraxes" { ax = ed.makePolar(ax) }
                                ed.commit(ax, page: 0); ed.shp = ShapeSel(page: 0, id: ax.id); ed.eqOpen = true; ed.canvas?.refreshShape()
                            }
                        case "comment":
                            Settings.shared.t.tool = "lasso"
                            let ids = Set(ed.nb.pages[0].strokes.prefix(2).map(\.id))
                            ed.select(0, ids, [])
                            if let sl = ed.sel { ed.clearSel(); _ = ed.cmNew(0, sl.box, "#c9a3ff", sid: nil) }
                        case "polar":
                            ed.nb.pages[0].strokes.removeAll { $0.kind == "axes" || $0.kind == "plot" }
                            var st = Stroke(); st.pts = [400, 520, 0.5, 400, 610, 0.5, 400, 700, 0.5, 480, 700, 0.5, 560, 700, 0.5]
                            if let r = Shapes.recognize(st.pts, force: true, ctx: ed.shapeCtx(0, st.pts, free: false), xshapes: false) {
                                let ax = ed.makePolar(ed.shapeFrom(st, r.0, r.1, page: 0)); ed.commit(ax, page: 0)
                                if ax.kind == "axes", var A = ax.geo {
                                    Shapes.normAxes(&A); let m = Shapes.AxMap(g: A), a = A.xmax! * 0.45
                                    var pc = Stroke(); pc.color = "#2f6fe0"; pc.w = 2.6
                                    pc.pts = (0...80).flatMap { k -> [Double] in let t = Double(k) / 80 * 2 * .pi, q = a * (1 + cos(t)); return [m.X(q * cos(t)), m.Y(q * sin(t)), 0.5] }
                                    if let pr = Shapes.recognize(pc.pts, force: true, ctx: ed.shapeCtx(0, pc.pts, free: false), xshapes: false) {
                                        let sh = ed.shapeFrom(pc, pr.0, pr.1, page: 0); ed.commit(sh, page: 0); ed.shp = ShapeSel(page: 0, id: sh.id); ed.eqOpen = true; ed.canvas?.refreshShape()
                                    }
                                }
                            }
                        case "eraser": Settings.shared.t.tool = "eraser"; ed.fly = "tool"
                        case "lasso": Settings.shared.t.tool = "lasso"; ed.fly = "tool"
                        case "text":
                            Settings.shared.t.tool = "text"
                            ed.beginText(0, x: 160, y: 520)
                        case "timer": ed.study.shown = true; ed.study.toggle(); ed.study.lap()
                        case "peek": withAnimation { ui.peek = true }
                        case "split": if let o = lib.items.values.first(where: { $0.type == .notebook && $0.id != sc.id }) { lib.split = o.id }
                        case "cards":
                            for (n, k) in [(0, 2), (2, 4)] {
                                let ids = Set(ed.nb.pages[0].strokes[min(n, ed.nb.pages[0].strokes.count - 1)..<min(k, ed.nb.pages[0].strokes.count)].map(\.id))
                                ed.select(0, ids, [])
                                if let sl = ed.sel { ed.clearSel(); _ = ed.cmNew(0, sl.box, n == 0 ? "#c9a3ff" : "#ffd60a", sid: nil) }
                            }
                        case "shapebar":
                            var el = Stroke(); el.pts = (0...40).flatMap { k -> [Double] in let a = Double(k) / 40 * 2 * .pi; return [520 + 110 * cos(a), 560 + 70 * sin(a), 0.5] }
                            if let r = Shapes.recognize(el.pts, force: true, ctx: ed.shapeCtx(0, el.pts, free: false), xshapes: false) {
                                let sh = Shapes.make(el, r.0, r.1); ed.commit(sh, page: 0); ed.shp = ShapeSel(page: 0, id: sh.id); ed.canvas?.refreshShape()
                            }
                        case "crop", "picture":
                            let img = UIGraphicsImageRenderer(size: CGSize(width: 600, height: 400)).image { c in
                                UIColor.systemTeal.setFill(); c.fill(CGRect(x: 0, y: 0, width: 600, height: 400))
                                UIColor.systemOrange.setFill(); c.cgContext.fillEllipse(in: CGRect(x: 180, y: 80, width: 240, height: 240))
                            }
                            ed.addImage(img)
                            if s == "crop", let o = ed.selPicture { ed.cropping = o.id }
                        default: Settings.shared.t.tool = "pen"
                        }
                    }
                }
            }
        }
    }

    /// A little handwriting-like ink so editor screenshots aren't blank.
    static func seedInk(_ it: Item) {
        var nb = NotebookFile.load(it.url)
        guard nb.pages[0].strokes.isEmpty else { return }
        func stroke(_ pts: [(Double, Double)], tool: String = "pen", color: String = "#1d1d1f", w: Double = 2.2) -> Stroke {
            var s = Stroke(); s.tool = tool; s.color = color; s.w = w
            s.pts = pts.enumerated().flatMap { [$0.element.0, $0.element.1, 0.45 + 0.25 * sin(Double($0.offset) / 4)] }
            if tool == "pencil" { s.grade = "HB"; s.seed = 42 }
            return s
        }
        var ss: [Stroke] = []
        // a "word" of loops on several lines
        for line in 0..<5 {
            let y0 = 130.0 + Double(line) * 56
            var x = 120.0
            for word in 0..<(4 + line % 3) {
                var pts: [(Double, Double)] = []
                let len = 6 + (word * 3 + line) % 7
                for k in 0...(len * 8) {
                    let t = Double(k) / 8
                    pts.append((x + t * 9, y0 + 10 * sin(t * 2.6) - 6 * cos(t * 1.3 + Double(word))))
                }
                ss.append(stroke(pts, color: line == 2 ? "#0a60ff" : "#1d1d1f"))
                x += Double(len) * 9 + 26
            }
        }
        // axes and a curve
        ss.append(stroke([(140, 460), (140, 720), (520, 720)], w: 2.6))
        var curve: [(Double, Double)] = []
        for k in 0...60 { let x = Double(k); curve.append((150 + x * 6, 700 - 220 * sin(x / 60 * Double.pi))) }
        ss.append(stroke(curve, color: "#e0352b", w: 3))
        var pen: [(Double, Double)] = []
        for k in 0...40 { let x = Double(k); pen.append((580 + x * 4, 520 + 8 * sin(x / 3))) }
        ss.append(stroke(pen, color: "#55575c", w: 1.6))
        ss.append(stroke([(118, 186), (420, 186)], tool: "hl", color: "#ffd60a", w: 22))
        nb.pages[0].strokes = ss
        NotebookFile.save(nb, at: it.url)
    }
}
