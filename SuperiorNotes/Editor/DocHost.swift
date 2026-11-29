import SwiftUI
import PhotosUI

/// An open document tab: the canvas with the floating rail, options panel, page pill and selection bar.
struct DocHost: View {
    let item: Item
    var showsRail = true                   // the right side of split view uses the left side's rail
    @EnvironmentObject var lib: Library
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @StateObject private var ed: EditorController

    init(item: Item, showsRail: Bool = true) {
        self.item = item
        self.showsRail = showsRail
        let e = EditorController(item: item); e.hasRail = showsRail
        _ed = StateObject(wrappedValue: e)
    }
    /// The editor the rail works on: the side last touched (split view), otherwise this one.
    var railTarget: EditorController {
        let _ = ui.focusTick
        if lib.split != nil, let e = ui.editor, e !== ed, !e.gone, ui.editors.contains(e) { return e }
        return ed
    }

    var body: some View {
        Group {
            if item.type == .link { LinkView(item: item) }
            else { editor }
        }
    }

    var editor: some View {
        GeometryReader { geo in
            ZStack(alignment: .topLeading) {
                CanvasHost(ctrl: ed).ignoresSafeArea(edges: .bottom)
                if showsRail { rail(geo.size) }

                if ed.fly == "ai" { TutorPanel(ed: ed).frame(width: 352).frame(maxHeight: .infinity).padding(.vertical, 12).padding(.trailing, set.t.railPos == "right" ? 82 : 12).frame(maxWidth: .infinity, alignment: .trailing) }
                pill.frame(maxWidth: .infinity, alignment: .topTrailing).padding(.top, 16).padding(.trailing, ed.fly == "ai" ? 380 : 16)
                if let id = ed.cmOpen, let p = ed.cmPins.first(where: { $0.id == id }) {
                    CommentPop(ed: ed, id: id).id(id).fixedSize()
                        .alignmentGuide(.leading) { _ in -max(10, min(p.pt.x - 320, geo.size.width - 310)) }
                        .alignmentGuide(.top) { _ in -max(10, min(p.pt.y - 20, geo.size.height - 330)) }
                }
                if let r = ed.selRect, ed.sel != nil {
                    if let id = ed.cropping, let o = ed.selPicture, o.id == id {
                        CropOverlay(ed: ed, obj: o, rect: r.insetBy(dx: 8, dy: 8), size: geo.size).id(id)
                    } else { SelBar(ed: ed).modifier(SelPlace(rect: r, size: geo.size)) }
                }
                if let r = ed.shpRect, ed.shp != nil { ShapeBar(ed: ed).modifier(SelPlace(rect: r, size: geo.size)) }
                if let r = ed.textRect, ed.textDraft != nil { TextBar(ed: ed).modifier(SelPlace(rect: r, size: geo.size)) }
                if ed.eqOpen, ed.shp != nil {
                    Group {
                        if ed.shpStroke?.kind == "axes" { AxisPanel(ed: ed) }
                        else if ed.shpStroke?.kind == "plot" { CurvePanel(ed: ed) }
                    }
                    .modifier(SidePlace(rect: ed.shpRect ?? CGRect(x: geo.size.width / 2, y: geo.size.height / 2, width: 0, height: 0), size: geo.size,
                                        leftSide: set.t.hand != "left", railLeft: set.t.railPos == "left", railRight: set.t.railPos == "right"))
                }
            }
            .coordinateSpace(.named("doc"))
        }
        .onAppear {
            ui.editor = ed; ui.editors.add(ed)
            if let j = Jump.pending, j.0 == item.id { Jump.pending = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { ed.canvas?.jump(page: j.1, y: j.2) } }
        }
        .onDisappear { ed.close(); if ui.editor === ed { ui.editor = nil }; UIApplication.shared.isIdleTimerDisabled = false }
        .onAppear { UIApplication.shared.isIdleTimerDisabled = set.t.awake }
        .onChange(of: set.t.awake) { UIApplication.shared.isIdleTimerDisabled = set.t.awake }
        .onChange(of: set.t.pageNums) { ed.canvas?.layoutPages() }
        .onChange(of: set.t.railPos) { ed.canvas?.layoutPages() }
        .onChange(of: set.t.cols) { ed.canvas?.layoutPages() }
        .onChange(of: ed.fly) { old, new in
            ed.canvas?.refreshMarks()
            if (old == "ai") != (new == "ai") { withAnimation(.snappy) { ed.canvas?.layoutPages() } }
        }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.willResignActiveNotification)) { _ in ed.flush() }
    }

    var pill: some View {
        Button { ed.canvas?.resetZoom() } label: {
            Text("\(ed.curPage + 1) / \(ed.nb.pages.count)\(abs(ed.zoom - 1) > 0.01 ? " · \(Int((ed.zoom * 100).rounded()))%" : "")")
                .font(.system(size: 13, weight: .semibold)).monospacedDigit().foregroundStyle(pal.mut)
                .padding(.horizontal, 12).padding(.vertical, 6)
                .glass(Capsule())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder func rail(_ size: CGSize) -> some View {
        let pos = set.t.railPos
        switch pos {
        case "right": Rail(ed: railTarget, vertical: true).frame(maxHeight: size.height - 24).fixedSize(horizontal: true, vertical: false).padding(.top, 12).frame(maxWidth: .infinity, alignment: .trailing).padding(.trailing, 12)
        case "top": Rail(ed: railTarget, vertical: false).frame(maxWidth: size.width - 24).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity).padding(.top, 10)
        case "bottom": Rail(ed: railTarget, vertical: false).frame(maxWidth: size.width - 24).fixedSize(horizontal: false, vertical: true).frame(maxWidth: .infinity).frame(maxHeight: .infinity, alignment: .bottom).padding(.bottom, 10)
        default: Rail(ed: railTarget, vertical: true).frame(maxHeight: size.height - 24).fixedSize(horizontal: true, vertical: false).padding(.top, 12).padding(.leading, 12)
        }
    }
}

struct FlyPlace: ViewModifier {
    let size: CGSize
    let kind: String
    let anchor: CGRect
    @EnvironmentObject var set: Settings
    /// Opens beside the rail button that opened it, kept on screen.
    func body(content: Content) -> some View {
        let w: CGFloat = kind == "tool" ? 262 : 300
        let a = anchor == .zero ? CGRect(x: 0, y: 80, width: 0, height: 0) : anchor
        func cl(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(v, max(lo, hi))) }
        return content.frame(width: w).frame(maxHeight: size.height - 24, alignment: .top).fixedSize(horizontal: false, vertical: true)
            .alignmentGuide(.leading) { d in
                switch set.t.railPos {
                case "right": return -(size.width - 82 - d.width)
                case "top", "bottom": return -cl(a.midX - d.width / 2, 12, size.width - d.width - 12)
                default: return -82
                }
            }
            .alignmentGuide(.top) { d in
                switch set.t.railPos {
                case "top": return -78
                case "bottom": return -(size.height - 78 - d.height)
                default: return -cl(a.minY - 8, 12, size.height - d.height - 12)
                }
            }
    }
}

/// Puts a graph panel on the side away from the writing hand, level with the shape, kept on screen.
struct SidePlace: ViewModifier {
    let rect: CGRect
    let size: CGSize
    let leftSide: Bool
    let railLeft: Bool, railRight: Bool
    func body(content: Content) -> some View {
        func cl(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(v, max(lo, hi))) }
        return content.fixedSize()
            .alignmentGuide(.leading) { d in leftSide ? -(railLeft ? 84 : 16) : -(size.width - d.width - (railRight ? 84 : 16)) }
            .alignmentGuide(.top) { d in -cl(rect.midY - d.height / 2, 12, size.height - d.height - 12) }
    }
}

/// Puts a panel right beside a shape on the page (right if it fits, else left), kept on screen.
struct NearPlace: ViewModifier {
    let rect: CGRect
    let size: CGSize
    func body(content: Content) -> some View {
        func cl(_ v: CGFloat, _ lo: CGFloat, _ hi: CGFloat) -> CGFloat { max(lo, min(v, max(lo, hi))) }
        return content.fixedSize()
            .alignmentGuide(.leading) { d in
                let gap: CGFloat = 16
                if rect.maxX + gap + d.width < size.width - 12 { return -(rect.maxX + gap) }
                if rect.minX - gap - d.width > 82 { return -(rect.minX - gap - d.width) }
                return -cl(rect.maxX - d.width, 82, size.width - d.width - 12)
            }
            .alignmentGuide(.top) { d in -cl(rect.minY, 12, size.height - d.height - 12) }
    }
}

struct SelPlace: ViewModifier {
    let rect: CGRect
    let size: CGSize
    func body(content: Content) -> some View {
        // above the selection (below if no room), always fully on screen — never pushes or clips
        content.fixedSize()
            .alignmentGuide(.leading) { d in -max(8, min(rect.midX - d.width / 2, size.width - d.width - 8)) }
            .alignmentGuide(.top) { d in let top = rect.minY - d.height - 10; return -(top < 8 ? min(rect.maxY + 10, size.height - d.height - 8) : top) }
    }
}

// MARK: - rail

struct Rail: View {
    @ObservedObject var ed: EditorController
    let vertical: Bool
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var picking = false
    @State private var photo: PhotosPickerItem?

    var t: ToolState { self.set.t }
    var inkTool: Bool { ["pen", "hl", "pencil"].contains(t.tool) }

    var body: some View {
        let stack = vertical ? AnyLayout(VStackLayout(spacing: 2)) : AnyLayout(HStackLayout(spacing: 2))
        ScrollView(vertical ? .vertical : .horizontal, showsIndicators: false) {
            stack {
                ForEach([("pen", "Pen"), ("pencil", "Pencil"), ("hl", "Highlighter"), ("eraser", "Eraser"), ("lasso", "Select"), ("text", "Text"), ("image", "Add image")], id: \.0) { k, l in
                    RailButton(on: t.tool == k) { Ic(name: k, size: 21) } action: { toolTap(k) }
                        .accessibilityLabel(l)
                        .modifier(FlyPopover(ed: ed, kinds: ["tool"], active: t.tool == k && k != "image", edge: arrowEdge))
                }
                if inkTool {
                    collapseToggle
                    if t.railColl["pre"] != true { presets }
                }
                sep
                RailButton(on: false) { Ic(name: "undo", size: 21) } action: { ed.undo() }
                    .disabled(ed.undoN == 0).opacity(ed.undoN == 0 ? 0.3 : 1)
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in ed.fly = "hist" })
                    .accessibilityLabel("Undo")
                    .modifier(FlyPopover(ed: ed, kinds: ["hist"], active: true, edge: arrowEdge))
                RailButton(on: false) { Ic(name: "redo", size: 21) } action: { ed.redo() }
                    .disabled(ed.redoN == 0).opacity(ed.redoN == 0 ? 0.3 : 1)
                    .simultaneousGesture(LongPressGesture(minimumDuration: 0.45).onEnded { _ in ed.fly = "hist" })
                    .accessibilityLabel("Redo")
                RailButton(on: ed.fly == "ai") { Ic(name: "spark", size: 21).foregroundStyle(Color(hex: "#c49bff")) } action: { ed.fly = ed.fly == "ai" ? nil : "ai" }.accessibilityLabel("Claude")
                moreMenu.accessibilityLabel("More")
                    .modifier(FlyPopover(ed: ed, kinds: ["index", "clip"], active: true, edge: arrowEdge))
            }
            .padding(vertical ? .vertical : .horizontal, 8)
        }
        .frame(width: vertical ? 60 : nil, height: vertical ? nil : 58)
        .glassRect(24)
        .photosPicker(isPresented: $picking, selection: $photo, matching: .images)
        .onChange(of: photo) {
            guard let p = photo else { return }
            Task {
                if let d = try? await p.loadTransferable(type: Data.self), let img = UIImage(data: d) { ed.addImage(img.normalizedUp()) }
                photo = nil
            }
        }
    }

    var arrowEdge: Edge { switch t.railPos { case "right": return .trailing; case "top": return .top; case "bottom": return .bottom; default: return .leading } }

    func toolTap(_ k: String) {
        if k == "image" { picking = true; return }
        if t.tool == k { ed.fly = ed.fly == "tool" ? nil : "tool"; return }
        ed.prevTool = t.tool
        set.t.tool = k
        if k != "lasso" { ed.clearSel() }
        ed.fly = nil
    }

    var sep: some View {
        Rectangle().fill(pal.line).frame(width: vertical ? 28 : 1, height: vertical ? 1 : 28).padding(vertical ? .vertical : .horizontal, 5)
    }

    var collapseToggle: some View {
        let shut = t.railColl["pre"] == true
        return Button { set.t.railColl["pre"] = !shut } label: {
            let l = Rectangle().fill(pal.line).frame(width: vertical ? 12 : 1, height: vertical ? 1 : 12)
            let ch = Image(systemName: "chevron.down").font(.system(size: 9, weight: .bold)).rotationEffect(.degrees(vertical ? (shut ? -90 : 0) : (shut ? 0 : -90)))
            Group {
                if vertical { HStack(spacing: 4) { l; ch; l } } else { VStack(spacing: 4) { l; ch; l } }
            }
            .foregroundStyle(pal.mut)
            .frame(width: vertical ? 46 : 18, height: vertical ? 18 : 46)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    /// Presets: tap to use, hold for Update / Delete. When the brush doesn't match a preset, it shows on top
    /// as the current (unsaved) brush with a +, tap to save it.
    @ViewBuilder var presets: some View {
        switch t.tool {
        case "pencil":
            if !t.presets.pencil.contains(where: { pencilMatch($0) }) { current { set.t.presets.pencil.append(t.pencil); trim() } }
            ForEach(Array(t.presets.pencil.enumerated()), id: \.offset) { i, p in
                PencilPreset(p: p, on: pencilMatch(p)) { set.t.pencil = p }
                    .contextMenu { presetMenu(update: { if i < set.t.presets.pencil.count { set.t.presets.pencil[i] = t.pencil } }, delete: { if i < set.t.presets.pencil.count { set.t.presets.pencil.remove(at: i) } }) }
            }
        case "hl":
            if !t.presets.hl.contains(where: { hlMatch($0) }) { current { set.t.presets.hl.append(t.hl); trim() } }
            ForEach(Array(t.presets.hl.enumerated()), id: \.offset) { i, p in
                InkPreset(color: p.color, w: p.w, hl: true, dash: "solid", flat: p.cap == "flat", cm: p.cm == true, on: hlMatch(p)) { set.t.hl = p }
                    .contextMenu { presetMenu(update: { if i < set.t.presets.hl.count { set.t.presets.hl[i] = t.hl } }, delete: { if i < set.t.presets.hl.count { set.t.presets.hl.remove(at: i) } }) }
            }
        default:
            if !t.presets.pen.contains(where: { penMatch($0) }) { current { set.t.presets.pen.append(t.pen); trim() } }
            ForEach(Array(t.presets.pen.enumerated()), id: \.offset) { i, p in
                InkPreset(color: p.color, w: p.w, hl: false, dash: p.dash, flat: false, cm: false, on: penMatch(p)) { set.t.pen = p }
                    .contextMenu { presetMenu(update: { if i < set.t.presets.pen.count { set.t.presets.pen[i] = t.pen } }, delete: { if i < set.t.presets.pen.count { set.t.presets.pen.remove(at: i) } }) }
            }
        }
    }
    func pencilMatch(_ p: PencilCfg) -> Bool { p.grade == t.pencil.grade && abs(p.w - t.pencil.w) < 0.05 && p.tip == t.pencil.tip }
    func hlMatch(_ p: HLCfg) -> Bool { p.color.lowercased() == t.hl.color.lowercased() && abs(p.w - t.hl.w) < 0.05 && p.cap == t.hl.cap && (p.cm == true) == (t.hl.cm == true) }
    func penMatch(_ p: PenCfg) -> Bool { p.color.lowercased() == t.pen.color.lowercased() && abs(p.w - t.pen.w) < 0.05 && p.dash == t.pen.dash }
    func trim() {
        if set.t.presets.pen.count > 10 { set.t.presets.pen.removeFirst() }
        if set.t.presets.hl.count > 10 { set.t.presets.hl.removeFirst() }
        if set.t.presets.pencil.count > 10 { set.t.presets.pencil.removeFirst() }
    }
    @ViewBuilder func presetMenu(update: @escaping () -> Void, delete: @escaping () -> Void) -> some View {
        Button("Update to current brush", systemImage: "arrow.triangle.2.circlepath") { update() }
        Button("Delete", systemImage: "trash", role: .destructive) { delete() }
    }
    /// The brush in use when it isn't saved: its swatch with a small +.
    func current(_ save: @escaping () -> Void) -> some View {
        RailButton(on: true) {
            optionsGlyph.overlay(alignment: .bottomTrailing) {
                Image(systemName: "plus.circle.fill").font(.system(size: 12, weight: .bold)).foregroundStyle(.white, pal.acc).offset(x: 7, y: 7)
            }
        } action: { save() }
        .accessibilityLabel("Save brush as preset")
    }

    @ViewBuilder var optionsGlyph: some View {
        if t.tool == "lasso" || t.tool == "eraser" || t.tool == "text" { Ic(name: "sliders", size: 21) }
        else {
            let hl = t.tool == "hl"
            let w = t.tool == "hl" ? t.hl.w : t.tool == "pencil" ? t.pencil.w : t.pen.w
            let col = t.tool == "hl" ? t.hl.color : t.tool == "pencil" ? (Graphite.grades[t.pencil.grade]?.c ?? "#55575c") : t.pen.color
            let d = CGFloat(Geo.clamp((w * (hl ? 0.55 : 1.6)).rounded(), 8, 26))
            RoundedRectangle(cornerRadius: hl && t.hl.cap == "flat" ? 2 : d / 2).fill(Color(hex: col)).frame(width: d, height: d)
                .overlay(RoundedRectangle(cornerRadius: hl && t.hl.cap == "flat" ? 2 : d / 2).stroke(Color.white.opacity(0.5), lineWidth: 1.5).padding(-0.75))
        }
    }

    var moreMenu: some View {
        let i = ed.curPage
        let pg = i < ed.nb.pages.count ? ed.nb.pages[i] : Page()
        return Menu {
            Button("Index", systemImage: Icon.sf("index")) { ed.fly = "index" }
            Button("Clipboard", systemImage: Icon.sf("clip")) { ed.fly = "clip" }
            Button("History", systemImage: Icon.sf("history")) { ed.fly = "hist" }
            Button(t.cols == 2 ? "One page at a time" : "Two pages side by side", systemImage: t.cols == 2 ? "rectangle.portrait" : "rectangle.split.2x1") { ed.setCols() }
            Divider()
            Menu("Page \(i + 1)…", systemImage: Icon.sf("paper")) {
                Button("Add page after \(i + 1)", systemImage: "plus") { ed.addPage(after: i) }
                Button("Duplicate page \(i + 1)", systemImage: Icon.sf("dup")) { ed.dupPage(i) }
                if pg.pdf == nil {
                    Menu("Paper for page \(i + 1)", systemImage: Icon.sf("paper")) {
                        ForEach(Ink.papers, id: \.0) { p in Button(p.1) { ed.setPaper(p.0, page: i) } }
                    }
                }
                Divider()
                Button("Delete page \(i + 1)", systemImage: "trash", role: .destructive) { ed.deletePage(i) }.disabled(ed.nb.pages.count < 2)
            }
            Button("Bookmark this spot", systemImage: Icon.sf("bookmark")) {
                let c = ed.canvas?.visibleCenter(page: i)
                ed.addBookmark(page: i, y: max(0, (c?.y ?? 0) - 200))
            }
            Button("Print page \(i + 1)", systemImage: Icon.sf("print")) {
                ed.flush(); Exporter.print(Exporter.pdf(ed.nb, pkg: ed.pkg, pages: [i], o: ExportOptions.load()), name: ed.itemID)
            }
            Button("Print or export…", systemImage: Icon.sf("share")) { ed.flush(); ui.modal = .export(ed.itemID, page: i) }
            Divider()
            Button("Notebook settings", systemImage: "gearshape") { ui.modal = .notebookSettings(ed.itemID) }
        } label: {
            Ic(name: "more", size: 21).foregroundStyle(pal.ink).frame(width: 46, height: 42).contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// Records where a rail button sits so the panel it opens can appear beside it.
struct RailFrame: ViewModifier {
    let ed: EditorController
    let key: String
    func body(content: Content) -> some View {
        content.onGeometryChange(for: CGRect.self) { $0.frame(in: .named("doc")) } action: { ed.railFrames[key] = $0 }
    }
}

struct RailButton<L: View>: View {
    let on: Bool
    @ViewBuilder let label: L
    let action: () -> Void
    @Environment(\.pal) var pal
    var body: some View {
        Button(action: action) {
            label.foregroundStyle(on ? pal.acc : pal.ink)
                .frame(width: 46, height: 42)
                .background(on ? pal.accS : .clear, in: RoundedRectangle(cornerRadius: 13, style: .continuous))
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

/// The prototype's preset button: a coloured disc with a bar showing width and line style.
struct InkPreset: View {
    let color: String, w: Double, hl: Bool, dash: String, flat: Bool, cm: Bool, on: Bool
    let action: () -> Void
    @Environment(\.pal) var pal
    var body: some View {
        let dark = Hex.lum(color) < 0.55
        let bc = dark ? Color.white : Color(hex: "#1d1d1f")
        let h = CGFloat(Geo.clamp(hl ? w * 0.16 : w * 0.75, 1.5, 8))
        Button(action: action) {
            ZStack {
                RoundedRectangle(cornerRadius: flat ? 8 : 14, style: .continuous).fill(Color(hex: color)).frame(width: 28, height: 28)
                    .overlay(RoundedRectangle(cornerRadius: flat ? 8 : 14, style: .continuous).stroke(Color.white.opacity(0.3), lineWidth: 1))
                    .overlay(RoundedRectangle(cornerRadius: (flat ? 8 : 14) + 4, style: .continuous).stroke(on ? pal.acc : .clear, lineWidth: 2).padding(-4))
                if !hl && dash != "solid" {
                    HStack(spacing: dash == "dash" ? 3 : 3) { ForEach(0..<(dash == "dash" ? 2 : 3), id: \.self) { _ in Rectangle().fill(bc).frame(width: dash == "dash" ? 4 : 2, height: h) } }.frame(width: 16)
                } else {
                    RoundedRectangle(cornerRadius: 2).fill(bc).frame(width: 16, height: h)
                }
                if cm {
                    RoundedRectangle(cornerRadius: 3).fill(.white).frame(width: 10, height: 9).overlay(RoundedRectangle(cornerRadius: 3).stroke(Color(hex: "#1d1d1f"), lineWidth: 1.5)).offset(x: 13, y: -13)
                }
            }
            .frame(width: 44, height: 38)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct PencilPreset: View {
    let p: PencilCfg
    let on: Bool
    let action: () -> Void
    @Environment(\.pal) var pal
    var body: some View {
        let G = Graphite.grades[p.grade] ?? Graphite.grades["HB"]!
        Button(action: action) {
            ZStack(alignment: .bottomTrailing) {
                ZStack {
                    Circle().fill(Color(hex: "#fffdf6")).frame(width: 28, height: 28)
                        .overlay(Circle().stroke(Color.white.opacity(0.3), lineWidth: 1))
                        .overlay(Circle().stroke(on ? pal.acc : .clear, lineWidth: 2).padding(-4))
                    RoundedRectangle(cornerRadius: 2).fill(Color(hex: G.c)).opacity(Double(G.a)).frame(width: 16, height: CGFloat(Geo.clamp(p.w * 1.3, 1.5, 7)))
                }
                .frame(width: 44, height: 38)
                Text(p.grade).font(.system(size: 9, weight: .heavy)).foregroundStyle(pal.mut).offset(x: -2, y: 1)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - options panel ("fly")

struct FlyPanel: View {
    @ObservedObject var ed: EditorController
    let kind: String
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                switch kind {
                case "index": IndexFly(ed: ed)
                case "clip": ClipFly(ed: ed)
                case "hist": HistFly(ed: ed)
                default: toolFly
                }
            }
            .padding(16)
        }
        .scrollBounceBehavior(.basedOnSize)
    }

    func h4(_ s: String, first: Bool = false) -> some View {
        Text(s).font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.bottom, 10).padding(.top, first ? 0 : 14)
    }

    func slider(_ label: String, _ v: Binding<Double>, _ r: ClosedRange<Double>, _ step: Double, curve: Double = 1) -> some View {
        ToolSlider(label: label, value: v, lo: r.lowerBound, hi: r.upperBound, step: step, curve: curve).padding(.bottom, 12)
    }

    func colorGrid(_ cols: [String], _ sel: String, add: Bool, pick: @escaping (String) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0), count: 8), spacing: 2) {
            ForEach(cols, id: \.self) { c in
                Button { pick(c) } label: { Swatch(hex: c, on: c.lowercased() == sel.lowercased(), size: 20).frame(width: 29, height: 30) }.buttonStyle(.plain)
            }
            if add {
                ColorPicker("", selection: Binding(get: { Color(hex: sel) }, set: { c in
                    // the wheel reports every colour it passes through: keep one custom swatch per pick, not dozens
                    let hex = UIColor(c).hexString, hl = set.t.tool == "hl"
                    var list = hl ? set.t.chl : set.t.cpen
                    if let last = CustomColor.last, last.hl == hl, Date().timeIntervalSince(last.t) < 2, let k = list.firstIndex(of: last.hex) { list[k] = hex }
                    else if !list.contains(hex) { list.append(hex) }
                    if list.count > 24 { list.removeFirst(list.count - 24) }
                    CustomColor.last = (hex, hl, Date())
                    if hl { set.t.chl = list; set.t.hl.color = hex } else { set.t.cpen = list; set.t.pen.color = hex }
                }), supportsOpacity: false).labelsHidden().frame(width: 29, height: 30)
            }
        }
        .padding(.horizontal, -6).padding(.bottom, 10)
    }

    @ViewBuilder var toolFly: some View {
        let t = set.t
        VStack(alignment: .leading, spacing: 12) {
            switch t.tool {
            case "pencil":
                MathGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Lead").font(.subheadline).foregroundStyle(.secondary)
                        Picker("Lead", selection: $set.t.pencil.grade) { ForEach(Graphite.order, id: \.self) { Text($0).tag($0) } }.pickerStyle(.segmented)
                    }.padding(14)
                }
                MathGroup {
                    ToolSlider(label: "Size", value: $set.t.pencil.w, lo: 0.6, hi: 6, step: 0.1, curve: 2).padding(14)
                    Divider().padding(.leading, 14)
                    Picker("Tip", selection: $set.t.pencil.tip) { Text("Sharp").tag("sharp"); Text("Blunt").tag("blunt") }.pickerStyle(.segmented).padding(14)
                }
            case "pen", "hl":
                let hl = t.tool == "hl"
                MathGroup { colors(hl).padding(12) }
                MathGroup {
                    if hl {
                        ToolSlider(label: "Size", value: $set.t.hl.w, lo: 6, hi: 48, step: 1, curve: 1.6).padding(14)
                        Divider().padding(.leading, 14)
                        Picker("Tip", selection: $set.t.hl.cap) { Text("Round").tag("round"); Text("Flat").tag("flat") }.pickerStyle(.segmented).padding(14)
                    } else {
                        ToolSlider(label: "Size", value: $set.t.pen.w, lo: 0.6, hi: 16, step: 0.1, curve: 2.2).padding(14)
                        Divider().padding(.leading, 14)
                        Picker("Line", selection: $set.t.pen.dash) { Text("Solid").tag("solid"); Text("Dashed").tag("dash"); Text("Dotted").tag("dot") }
                            .pickerStyle(.segmented).padding(14)
                    }
                }
                if hl {
                    MathGroup {
                        MathRow(label: "Makes a comment", divider: false) {
                            Toggle("", isOn: Binding(get: { set.t.hl.cm == true }, set: { set.t.hl.cm = $0 ? true : nil })).labelsHidden()
                        }
                    }
                }
            case "text":
                MathGroup {
                    MathRow(label: "Font") {
                        Picker("Font", selection: $set.t.text.font) { ForEach(TextStyle.fonts, id: \.0) { k, l in Text(l).tag(k) } }.pickerStyle(.menu).labelsHidden()
                    }
                    ToolSlider(label: "Size", value: $set.t.text.size, lo: 8, hi: 72, step: 1).padding(14)
                    Divider().padding(.leading, 14)
                    MathRow(label: "Snap to grid", divider: false) { Toggle("", isOn: $set.t.text.grid).labelsHidden() }
                }
                MathGroup { swatchRow(Ink.quick + t.cpen.suffix(4), t.text.color, wheel: false) { set.t.text.color = $0 }.padding(12) }
            case "eraser":
                MathGroup {
                    Picker("Erase", selection: $set.t.er.mode) { Text("Whole stroke").tag("stroke"); Text("Precise").tag("precision") }.pickerStyle(.segmented).padding(14)
                    Divider().padding(.leading, 14)
                    ToolSlider(label: "Size", value: $set.t.er.r, lo: 3, hi: 60, step: 1).padding(14)
                }
            case "lasso":
                MathGroup {
                    VStack(alignment: .leading, spacing: 8) {
                        Text("Select").font(.subheadline).foregroundStyle(.secondary)
                        Picker("Select", selection: $set.t.sel) { Text("Whole strokes").tag("stroke"); Text("Precise").tag("precision") }.pickerStyle(.segmented)
                    }.padding(14)
                    Divider().padding(.leading, 14)
                    MathRow(label: "Scale line width", divider: false) {
                        Toggle("", isOn: Binding(get: { set.t.wmode == "scale" }, set: { set.t.wmode = $0 ? "scale" : "keep" })).labelsHidden()
                    }
                }
            default: EmptyView()
            }
        }
    }

    /// Colours: one row of big swatches (one tap), plus Apple's colour picker for anything else.
    func colors(_ hl: Bool) -> some View {
        let t = set.t
        let base = hl ? Ink.hlQuick : Ink.quick
        let custom = (hl ? t.chl : t.cpen).filter { !base.contains($0) }.suffix(hl ? 5 : 4)
        return swatchRow(base + custom, hl ? t.hl.color : t.pen.color, wheel: true) { c in if hl { set.t.hl.color = c } else { set.t.pen.color = c } }
    }
    func swatchRow(_ cols: [String], _ sel: String, wheel: Bool, pick: @escaping (String) -> Void) -> some View {
        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 6), count: 6), spacing: 8) {
            ForEach(Array(cols.enumerated()), id: \.offset) { _, c in
                Button { pick(c) } label: {
                    Circle().fill(Color(hex: c)).frame(width: 32, height: 32)
                        .overlay(Circle().stroke(Color.primary.opacity(0.15), lineWidth: 1))
                        .overlay(Circle().stroke(Color.accentColor, lineWidth: 3).padding(-4).opacity(c.lowercased() == sel.lowercased() ? 1 : 0))
                        .frame(width: 40, height: 40).contentShape(Circle())
                }.buttonStyle(.plain)
            }
            if wheel {
                ColorPicker("", selection: Binding(get: { Color(hex: sel) }, set: { c in
                    // the wheel reports every colour it passes through: keep one custom swatch per pick
                    let hex = UIColor(c).hexString, hl = set.t.tool == "hl"
                    var list = hl ? set.t.chl : set.t.cpen
                    if let last = CustomColor.last, last.hl == hl, Date().timeIntervalSince(last.t) < 2, let k = list.firstIndex(of: last.hex) { list[k] = hex }
                    else if !list.contains(hex) { list.append(hex) }
                    if list.count > 24 { list.removeFirst(list.count - 24) }
                    CustomColor.last = (hex, hl, Date())
                    if hl { set.t.chl = list; set.t.hl.color = hex } else { set.t.cpen = list; set.t.pen.color = hex }
                }), supportsOpacity: false).labelsHidden().scaleEffect(1.25).frame(width: 40, height: 40)
            }
        }
    }

}

struct DashSample: View {
    let dash: String
    var body: some View {
        Canvas { ctx, size in
            var p = Path(); p.move(to: CGPoint(x: 4, y: size.height / 2)); p.addLine(to: CGPoint(x: size.width - 4, y: size.height / 2))
            let d: [CGFloat] = dash == "dash" ? [8, 6] : dash == "dot" ? [0.1, 7] : []
            ctx.stroke(p, with: .foreground, style: StrokeStyle(lineWidth: 3, lineCap: .round, dash: d))
        }
    }
}

/// Wrapping row for preset lists.
struct FlowRow: Layout {
    var spacing: CGFloat = 4
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let w = proposal.width ?? 300
        var x: CGFloat = 0, y: CGFloat = 0, rh: CGFloat = 0
        for s in subviews { let z = s.sizeThatFits(.unspecified); if x + z.width > w && x > 0 { x = 0; y += rh + spacing; rh = 0 }; x += z.width + spacing; rh = max(rh, z.height) }
        return CGSize(width: w, height: y + rh)
    }
    func placeSubviews(in b: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = b.minX, y = b.minY, rh: CGFloat = 0
        for s in subviews { let z = s.sizeThatFits(.unspecified); if x + z.width > b.maxX && x > b.minX { x = b.minX; y += rh + spacing; rh = 0 }; s.place(at: CGPoint(x: x, y: y), proposal: .unspecified); x += z.width + spacing; rh = max(rh, z.height) }
    }
}

// MARK: - selection bar

struct SelBar: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var styling = false
    var hasInk: Bool { ed.sel?.strokes.isEmpty == false || ed.sel?.objects.isEmpty == false }
    var hasText: Bool { ed.sel?.tx?.isEmpty == false }

    /// A short row of icons in one glass group; everything else lives in the system More menu.
    var body: some View {
        GlassEffectContainer(spacing: 6) {
            HStack(spacing: 6) {
                HStack(spacing: 0) {
                    if hasText && !hasInk {
                        icon("doc.on.doc", "Copy text") { ed.copySelText() }
                        icon("highlighter", "Highlight") { ed.highlightSelText() }
                    }
                    if hasInk {
                        icon("doc.on.doc", "Copy") { ed.copy() }
                        icon("scissors", "Cut") { ed.cut() }
                        icon("plus.square.on.square", "Duplicate") { ed.dup() }
                        if ed.selPicture != nil { icon("crop", "Crop") { ed.cropping = ed.selPicture?.id } }
                        icon("paintpalette", "Style") { styling.toggle() }
                            .popover(isPresented: $styling, arrowEdge: .bottom) {
                                SelStyle(ed: ed).frame(width: 290).presentationCompactAdaptation(.popover)
                                    .environmentObject(set).environment(\.pal, pal)
                            }
                    }
                    more
                }
                .padding(.horizontal, 4)
                .glassEffect(.regular, in: Capsule())

                Button(role: .destructive) { ed.delSel() } label: {
                    Image(systemName: "trash").font(.system(size: 16, weight: .semibold)).frame(width: 44, height: 44)
                }
                .buttonStyle(.glass).buttonBorderShape(.circle).tint(.red)
                .accessibilityLabel("Delete")
            }
        }
    }

    var more: some View {
        Menu {
            if hasText {
                Button("Copy text", systemImage: "doc.on.doc") { ed.copySelText() }
                Button("Highlight text", systemImage: "highlighter") { ed.highlightSelText() }
            }
            if hasInk {
                Button("Save as snippet", systemImage: "square.and.arrow.down") { if let c = ed.copy(quiet: true) { ui.pendingClip = c; ui.modal = .snippet(existing: nil) } }
                Button("Comment", systemImage: "text.bubble") { if let s = ed.sel { let box = s.box, p = s.page; ed.clearSel(); ed.cmNew(p, box, "#c9a3ff", sid: nil) } }
                Button("Add to index", systemImage: "list.bullet.indent") { ed.addSelToIndex() }
                Button("Ask Claude", systemImage: "sparkle") { ed.askAboutSelection() }
                Divider()
                Button("Share image", systemImage: "square.and.arrow.up") { if let s = ed.sel, let im = ed.selImage(ink: true, page: s.page) { ui.share = ShareItems(items: [im]) } }
                Button("Copy as image", systemImage: "photo.on.rectangle") { if let s = ed.sel { UIPasteboard.general.image = ed.selImage(ink: true, page: s.page); ui.say("Image copied") } }

                Divider()
                Toggle(isOn: Binding(get: { set.t.wmode == "scale" }, set: { set.t.wmode = $0 ? "scale" : "keep" })) { Label("Scale line width with size", systemImage: "arrow.up.left.and.arrow.down.right") }
            }
        } label: {
            Image(systemName: "ellipsis").font(.system(size: 17, weight: .semibold)).frame(width: 44, height: 44).contentShape(Rectangle())
        }
        .accessibilityLabel("More")
    }

    func icon(_ sf: String, _ label: String, _ a: @escaping () -> Void) -> some View {
        Button(action: a) { Image(systemName: sf).font(.system(size: 16, weight: .semibold)).foregroundStyle(pal.ink).frame(width: 44, height: 44).contentShape(Rectangle()) }
            .buttonStyle(.plain).accessibilityLabel(label)
    }
}

/// Colour and line width for whatever is selected.
struct SelStyle: View {
    @ObservedObject var ed: EditorController
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal
    @State private var scale = 1.0
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("Colour").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            LazyVGrid(columns: Array(repeating: GridItem(.fixed(30), spacing: 6), count: 8), spacing: 6) {
                ForEach(Ink.penColors + set.t.cpen, id: \.self) { c in
                    Button { ed.restyleSel(color: c, scale: nil) } label: { Swatch(hex: c, on: false, size: 28) }.buttonStyle(.plain)
                }
            }
            Text("Line width").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
            HStack {
                Image(systemName: "minus").foregroundStyle(.secondary)
                SafeSlider(value: scale, lo: 0.25, hi: 4, curve: 1.6, live: { scale = $0 }, done: { v in ed.restyleSel(color: nil, scale: v); scale = 1 })
                Image(systemName: "plus").foregroundStyle(.secondary)
            }
        }
        .padding(16)
    }
}

// MARK: - index, clipboard, history

struct IndexFly: View {
    @ObservedObject var ed: EditorController
    @Environment(\.pal) var pal
    @State private var filter = "all"
    var body: some View {
        let kinds = ["all"] + Array(Set(ed.nb.index.map { $0.kind == "smart" ? ($0.label.components(separatedBy: " ").dropLast().joined(separator: " ")) : $0.kind })).sorted()
        let list = ed.nb.index.filter { e in filter == "all" || (e.kind == "smart" ? e.label.hasPrefix(filter) : e.kind == filter) }.sorted { ($0.page, $0.y) < ($1.page, $1.y) }
        VStack(alignment: .leading, spacing: 0) {
            Text("Index").font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.bottom, 10)
            if kinds.count > 2 {
                FlowRow {
                    ForEach(kinds, id: \.self) { k in
                        Button { filter = k } label: {
                            Text(k == "all" ? "All" : k == "bookmark" ? "Bookmarks" : k == "manual" ? "Added" : k).font(.system(size: 13, weight: .semibold))
                                .padding(.horizontal, 11).frame(height: 30).foregroundStyle(filter == k ? .white : pal.ink)
                                .background(filter == k ? pal.acc : pal.field, in: Capsule())
                        }.buttonStyle(.plain)
                    }
                }
                .padding(.bottom, 10)
            }
            if list.isEmpty { Text("None yet").font(.system(size: 13)).foregroundStyle(pal.mut).padding(.bottom, 10) }
            ForEach(list) { e in
                HStack(spacing: 2) {
                    Button { ed.canvas?.jump(page: e.page, y: e.y); ed.fly = nil } label: {
                        VStack(alignment: .leading, spacing: 4) {
                            HStack(spacing: 6) {
                                if let c = e.color { RoundedRectangle(cornerRadius: 3).fill(Color(hex: c)).frame(width: 10, height: 10) }
                                Text(e.label).font(.system(size: 14, weight: .semibold))
                            }
                            Text("Page \(e.page + 1)").font(.system(size: 12)).foregroundStyle(pal.mut)
                        }
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                    Button { ed.nb.index.removeAll { $0.id == e.id }; ed.changed() } label: { Image(systemName: "xmark").font(.system(size: 11)).foregroundStyle(pal.mut).frame(width: 28, height: 28) }.buttonStyle(.plain)
                }
            }
            if !ed.nb.comments.isEmpty {
                Text("Comments").font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.top, 14).padding(.bottom, 6)
                ForEach(ed.nb.comments.sorted { ($0.page, $0.y) < ($1.page, $1.y) }) { c in
                    Button { ed.fly = nil; ed.canvas?.jump(page: c.page, y: c.y - 80); DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { ed.cmOpen = c.id } } label: {
                        HStack(spacing: 8) {
                            RoundedRectangle(cornerRadius: 3).fill(Color(hex: c.color)).frame(width: 10, height: 10)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(c.text.isEmpty ? (c.ink.isEmpty ? "Empty comment" : "Handwritten comment") : c.text).font(.system(size: 14, weight: .semibold)).lineLimit(2)
                                Text("Page \(c.page + 1)").font(.system(size: 12)).foregroundStyle(pal.mut)
                            }
                            Spacer()
                        }
                        .padding(.horizontal, 10).padding(.vertical, 8).contentShape(Rectangle())
                    }.buttonStyle(.plain)
                }
            }
            Text("Pages").font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.top, 14).padding(.bottom, 10)
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 40), spacing: 4)], spacing: 4) {
                ForEach(0..<ed.nb.pages.count, id: \.self) { j in
                    Button { ed.canvas?.jump(page: j, y: nil) } label: {
                        Text("\(j + 1)").font(.system(size: 14, weight: .semibold)).monospacedDigit().frame(maxWidth: .infinity).frame(height: 38)
                            .foregroundStyle(j == ed.curPage ? .white : pal.ink)
                            .background(j == ed.curPage ? pal.acc : pal.field, in: RoundedRectangle(cornerRadius: 10))
                    }.buttonStyle(.plain)
                }
            }
        }
    }
}

struct ClipFly: View {
    @ObservedObject var ed: EditorController
    @ObservedObject var store = SnippetStore.shared
    @EnvironmentObject var ui: UIState
    @Environment(\.pal) var pal
    @State private var filter = "all"
    var body: some View {
        let colls = store.collections
        let f = colls.contains(filter) ? filter : "all"
        let shown = store.all.filter { f == "all" || $0.coll == f }
        VStack(alignment: .leading, spacing: 0) {
            h("Recent copies")
            if EditorController.clips.isEmpty { none }
            grid {
                ForEach(Array(EditorController.clips.enumerated()), id: \.offset) { _, c in
                    tile(c.image, c.t.ago) { ed.paste(c); ed.fly = nil }
                        .contextMenu { Button("Save as snippet…", systemImage: "square.and.arrow.down") { ui.pendingClip = c; ui.modal = .snippet(existing: nil) } }
                }
            }
            h("Saved snippets").padding(.top, 14)
            if colls.count > 1 {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 6) { ForEach(["all"] + colls, id: \.self) { c in chip(c == "all" ? "All" : c, f == c) { filter = c } } }
                }.padding(.bottom, 8)
            }
            if shown.isEmpty { none }
            grid {
                ForEach(shown) { s in
                    tile(store.thumb(s), s.name) { ed.paste(store.clip(s)); ed.fly = nil }
                        .contextMenu {
                            Button("Rename or move…", systemImage: "pencil") { ui.modal = .snippet(existing: s.id) }
                            Button("Delete", systemImage: "trash", role: .destructive) { store.delete(s.id) }
                        }
                }
            }
        }
        .id(ed.rev)
    }
    var none: some View { Text("None yet").font(.system(size: 13)).foregroundStyle(pal.mut).padding(.bottom, 4) }
    func h(_ s: String) -> some View { Text(s).font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.bottom, 10) }
    func grid<C: View>(@ViewBuilder _ c: () -> C) -> some View {
        LazyVGrid(columns: [GridItem(.flexible(), spacing: 6), GridItem(.flexible(), spacing: 6)], spacing: 6, content: c)
    }
    func chip(_ l: String, _ on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(l).font(.system(size: 13, weight: .semibold)).padding(.horizontal, 12).frame(height: 32)
                .foregroundStyle(on ? .white : pal.ink).background(on ? pal.acc : pal.field, in: Capsule()).contentShape(Capsule())
        }.buttonStyle(.plain)
    }
    func tile(_ im: UIImage?, _ label: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(alignment: .leading, spacing: 4) {
                Group { if let im { Image(uiImage: im).resizable().scaledToFit() } else { Color.white } }
                    .frame(height: 54).frame(maxWidth: .infinity).background(Color.white, in: RoundedRectangle(cornerRadius: 7))
                Text(label).font(.system(size: 12, weight: .semibold)).lineLimit(1)
            }
            .padding(6).background(pal.field, in: RoundedRectangle(cornerRadius: 12)).contentShape(RoundedRectangle(cornerRadius: 12))
        }.buttonStyle(.plain)
    }
}

struct HistFly: View {
    @ObservedObject var ed: EditorController
    @Environment(\.pal) var pal
    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text("History").font(.system(size: 13, weight: .semibold)).foregroundStyle(pal.mut).padding(.bottom, 8)
            if ed.undoS.isEmpty && ed.redoS.isEmpty { Text("None yet").font(.system(size: 13)).foregroundStyle(pal.mut) }
            ForEach(Array(ed.redoS.enumerated()), id: \.offset) { j, op in
                row(op, cur: false, fut: true).onTapGesture { for _ in 0..<(ed.redoS.count - j) { ed.redo() } }
            }
            ForEach(Array(ed.undoS.enumerated().reversed()), id: \.offset) { j, op in
                row(op, cur: j == ed.undoS.count - 1, fut: false).onTapGesture { while ed.undoS.count > j + 1 { ed.undo() } }
            }
        }
        .id(ed.undoN * 1000 + ed.redoN)
    }
    func row(_ op: UndoOp, cur: Bool, fut: Bool) -> some View {
        let big = op.pages.contains { (i, s, _) in i < ed.nb.pages.count && abs(s.count - ed.nb.pages[i].strokes.count) >= 10 }
        return VStack(alignment: .leading, spacing: 2) {
            Text(op.label).font(.system(size: 14, weight: .semibold)).foregroundStyle(big ? Color(hex: "#ff9f0a") : pal.ink)
            Text(op.t.formatted(date: .omitted, time: .shortened)).font(.system(size: 12)).foregroundStyle(pal.mut)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(.horizontal, 10).padding(.vertical, 8)
        .background(cur ? pal.accS : .clear, in: RoundedRectangle(cornerRadius: 11))
        .overlay(alignment: .leading) { Rectangle().fill(cur ? pal.acc : .clear).frame(width: 3) }
        .opacity(fut ? 0.45 : 1)
        .contentShape(Rectangle())
    }
}

/// A saved link in a group: opens the page, shows the note.
struct LinkView: View {
    let item: Item
    @Environment(\.pal) var pal
    var body: some View {
        VStack(spacing: 18) {
            LinkArt()
            Text(item.name).font(.system(size: 22, weight: .bold))
            if let n = item.note { Text(n).foregroundStyle(pal.mut).multilineTextAlignment(.center).frame(maxWidth: 480) }
            if let s = item.link, let u = URL(string: s) {
                Link(destination: u) { Label(u.host() ?? s, systemImage: "safari").font(.system(size: 16, weight: .semibold)) }.buttonStyle(.glassProminent)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

enum CustomColor { static var last: (hex: String, hl: Bool, t: Date)? }

/// A tool-size slider: the thumb and number move smoothly; the setting is written once on release.
struct ToolSlider: View {
    let label: String
    @Binding var value: Double
    let lo: Double, hi: Double, step: Double
    var curve: Double = 1
    @Environment(\.pal) var pal
    @State private var live: Double?
    var body: some View {
        let v = live ?? value
        VStack(spacing: 6) {
            HStack {
                Text(label).font(.system(size: 14, weight: .semibold)); Spacer()
                Text(step < 1 ? String(format: "%.1f", v) : "\(Int(v.isFinite ? v : 0))").font(.system(size: 14, weight: .semibold)).monospacedDigit().foregroundStyle(pal.mut)
            }
            SafeSlider(value: value, lo: lo, hi: hi, step: step, curve: curve, live: { live = $0 }, done: { value = $0; live = nil }).tint(pal.acc)
        }
    }
}

/// Shows a tool panel as a system popover anchored to the button that opened it (Liquid Glass comes from the system).
struct FlyPopover: ViewModifier {
    @ObservedObject var ed: EditorController
    let kinds: Set<String>
    let active: Bool
    let edge: Edge
    @Environment(\.pal) var pal
    func body(content: Content) -> some View {
        content.popover(isPresented: Binding(
            get: { active && ed.fly.map { kinds.contains($0) } == true },
            set: { if !$0, let f = ed.fly, kinds.contains(f) { ed.fly = nil } }
        ), arrowEdge: edge) {
            FlyPanel(ed: ed, kind: ed.fly ?? kinds.first!)
                .frame(width: ed.fly == "tool" ? 320 : 330)
                .frame(maxHeight: 660)
                .presentationCompactAdaptation(.popover)
                .environmentObject(Settings.shared).environmentObject(UIState.shared).environmentObject(Library.shared)
                .environment(\.pal, pal)
        }
    }
}
extension Edge { var opposite: Edge { switch self { case .leading: return .trailing; case .trailing: return .leading; case .top: return .bottom; case .bottom: return .top } } }
