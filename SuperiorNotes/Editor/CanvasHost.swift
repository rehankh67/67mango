import UIKit
import PencilKit
import SwiftUI

/// Draws every page's paper (or PDF page) behind the ink. Tiled so it stays sharp at any zoom.
final class PageBackgroundView: UIView {
    weak var doc: NotebookDocument?
    private let lock = NSLock()
    private var _frames: [PageFrame] = []
    var frames: [PageFrame] {
        get { lock.lock(); defer { lock.unlock() }; return _frames }
        set { lock.lock(); _frames = newValue; lock.unlock() }
    }
    override class var layerClass: AnyClass { CATiledLayer.self }

    init(doc: NotebookDocument) {
        self.doc = doc
        super.init(frame: .zero)
        let tl = layer as! CATiledLayer
        tl.levelsOfDetail = 5
        tl.levelsOfDetailBias = 4
        tl.tileSize = CGSize(width: 512, height: 512)
        isOpaque = false
        backgroundColor = .clear
        isUserInteractionEnabled = false
        layer.anchorPoint = .zero
    }
    required init?(coder: NSCoder) { fatalError() }

    override func draw(_ rect: CGRect) {
        guard let doc, let ctx = UIGraphicsGetCurrentContext() else { return }
        for f in frames where f.rect.intersects(rect) {
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 2), blur: 10, color: UIColor.black.withAlphaComponent(0.25).cgColor)
            ctx.setFillColor(UIColor.white.cgColor)
            ctx.fill(f.rect)
            ctx.restoreGState()
            doc.drawPageBackground(f, ctx: ctx)
        }
    }
}

/// Tutor marks and comment pins, drawn above the ink.
final class OverlayView: UIView {
    var marks: [TutorMark] = [] { didSet { setNeedsDisplay() } }
    var comments: [NoteComment] = [] { didSet { setNeedsDisplay() } }
    var selected: UUID? { didSet { setNeedsDisplay() } }
    var zoom: CGFloat = 1 { didSet { if abs(oldValue - zoom) > 0.01 { contentScaleFactor = min(3, traitCollection.displayScale * zoom); setNeedsDisplay() } } }

    override init(frame: CGRect) {
        super.init(frame: frame)
        isOpaque = false; backgroundColor = .clear; isUserInteractionEnabled = false
        layer.anchorPoint = .zero
        contentMode = .redraw
    }
    required init?(coder: NSCoder) { fatalError() }

    static func color(_ kind: String) -> UIColor {
        switch kind {
        case "error": return UIColor(red: 0.93, green: 0.18, blue: 0.20, alpha: 1)
        case "warn": return UIColor(red: 0.96, green: 0.55, blue: 0.05, alpha: 1)
        case "good": return UIColor(red: 0.13, green: 0.66, blue: 0.33, alpha: 1)
        default: return UIColor(red: 0.20, green: 0.45, blue: 0.95, alpha: 1)
        }
    }

    static func badgeRect(_ m: TutorMark) -> CGRect { CGRect(x: m.rect.maxX - 4, y: m.rect.minY - 18, width: 22, height: 22) }
    static func pinRect(_ c: NoteComment) -> CGRect { CGRect(x: c.point.x - 13, y: c.point.y - 13, width: 26, height: 26) }

    override func draw(_ rect: CGRect) {
        guard let ctx = UIGraphicsGetCurrentContext() else { return }
        for m in marks where m.rect.insetBy(dx: -30, dy: -30).intersects(rect) {
            let c = OverlayView.color(m.kind).withAlphaComponent(m.done ? 0.35 : 0.95)
            let r = m.rect.insetBy(dx: -4, dy: -4)
            let path: UIBezierPath = m.shape == "circle" ? UIBezierPath(ovalIn: r) : UIBezierPath(roundedRect: r, cornerRadius: 6)
            path.lineWidth = m.id == selected ? 3.2 : 2.2
            if m.id == selected { c.withAlphaComponent(0.10).setFill(); path.fill() }
            c.setStroke(); path.stroke()
            let b = OverlayView.badgeRect(m)
            c.setFill(); UIBezierPath(ovalIn: b).fill()
            let s = NSAttributedString(string: "\(m.number)", attributes: [.font: UIFont.systemFont(ofSize: 12, weight: .bold), .foregroundColor: UIColor.white])
            let sz = s.size()
            s.draw(at: CGPoint(x: b.midX - sz.width / 2, y: b.midY - sz.height / 2))
        }
        for cm in comments {
            let b = OverlayView.pinRect(cm)
            guard b.insetBy(dx: -4, dy: -4).intersects(rect) else { continue }
            ctx.saveGState()
            ctx.setShadow(offset: CGSize(width: 0, height: 1), blur: 3, color: UIColor.black.withAlphaComponent(0.3).cgColor)
            (CommentPalette.ui(cm.color)).setFill()
            UIBezierPath(roundedRect: b, cornerRadius: 8).fill()
            ctx.restoreGState()
            if let img = UIImage(systemName: "text.bubble.fill")?.withTintColor(.white, renderingMode: .alwaysOriginal) {
                img.draw(in: b.insetBy(dx: 5, dy: 6))
            }
        }
    }
}

enum CommentPalette {
    static let names = ["purple", "yellow", "blue", "green", "pink", "orange"]
    static func ui(_ n: String) -> UIColor {
        switch n {
        case "yellow": return UIColor(red: 0.95, green: 0.74, blue: 0.10, alpha: 1)
        case "blue": return UIColor(red: 0.24, green: 0.56, blue: 0.94, alpha: 1)
        case "green": return UIColor(red: 0.20, green: 0.70, blue: 0.40, alpha: 1)
        case "pink": return UIColor(red: 0.95, green: 0.40, blue: 0.62, alpha: 1)
        case "orange": return UIColor(red: 0.98, green: 0.55, blue: 0.20, alpha: 1)
        default: return UIColor(red: 0.55, green: 0.42, blue: 0.95, alpha: 1)
        }
    }
}

final class CanvasHostView: UIView, PKCanvasViewDelegate, UIGestureRecognizerDelegate {
    let canvas = PKCanvasView()
    let background: PageBackgroundView
    let overlay = OverlayView(frame: .zero)
    let toolPicker = PKToolPicker()
    weak var model: EditorModel?
    private var didInitialZoom = false
    private var saveTask: Task<Void, Never>?

    init(model: EditorModel) {
        self.model = model
        background = PageBackgroundView(doc: model.doc)
        super.init(frame: .zero)
        backgroundColor = UIColor { $0.userInterfaceStyle == .dark ? UIColor(white: 0.11, alpha: 1) : UIColor(white: 0.90, alpha: 1) }

        canvas.translatesAutoresizingMaskIntoConstraints = false
        addSubview(canvas)
        NSLayoutConstraint.activate([
            canvas.leadingAnchor.constraint(equalTo: leadingAnchor), canvas.trailingAnchor.constraint(equalTo: trailingAnchor),
            canvas.topAnchor.constraint(equalTo: topAnchor), canvas.bottomAnchor.constraint(equalTo: bottomAnchor)
        ])
        canvas.backgroundColor = .clear
        canvas.isOpaque = false
        canvas.overrideUserInterfaceStyle = .light
        canvas.delegate = self
        canvas.drawing = model.doc.drawing
        canvas.alwaysBounceVertical = true
        canvas.showsHorizontalScrollIndicator = false
        canvas.contentInsetAdjustmentBehavior = .always
        canvas.isScrollEnabled = true
        applySettings()

        canvas.insertSubview(background, at: 0)
        canvas.addSubview(overlay)

        toolPicker.colorUserInterfaceStyle = .light
        toolPicker.showsDrawingPolicyControls = true
        toolPicker.addObserver(canvas)
        toolPicker.setVisible(true, forFirstResponder: canvas)

        let undo = UITapGestureRecognizer(target: self, action: #selector(twoFingerTap))
        undo.numberOfTouchesRequired = 2
        undo.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        undo.delegate = self
        canvas.addGestureRecognizer(undo)
        let redo = UITapGestureRecognizer(target: self, action: #selector(threeFingerTap))
        redo.numberOfTouchesRequired = 3
        redo.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        redo.delegate = self
        canvas.addGestureRecognizer(redo)
        let tap = UITapGestureRecognizer(target: self, action: #selector(oneTap(_:)))
        tap.delegate = self
        tap.cancelsTouchesInView = false
        tap.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue), NSNumber(value: UITouch.TouchType.indirectPointer.rawValue)]
        canvas.addGestureRecognizer(tap)
        let hold = UILongPressGestureRecognizer(target: self, action: #selector(hold(_:)))
        hold.minimumPressDuration = 0.5
        hold.delegate = self
        hold.allowedTouchTypes = [NSNumber(value: UITouch.TouchType.direct.rawValue)]
        canvas.addGestureRecognizer(hold)

        reloadPages()
    }
    required init?(coder: NSCoder) { fatalError() }

    func applySettings() {
        let s = AppSettings.shared
        canvas.drawingPolicy = s.fingerDraws ? .anyInput : .pencilOnly
    }

    func activate() {
        DispatchQueue.main.async { [weak self] in
            guard let self else { return }
            self.toolPicker.setVisible(true, forFirstResponder: self.canvas)
            self.canvas.becomeFirstResponder()
        }
    }

    // MARK: layout & zoom
    var docSize: CGSize { CGSize(width: DocGeometry.width, height: (model?.doc.totalHeight ?? DocGeometry.letterHeight) + 400) }

    func reloadPages() {
        guard let model else { return }
        background.frames = model.doc.frames
        let size = docSize
        for v in [background as UIView, overlay] {
            v.bounds = CGRect(origin: .zero, size: size)
            v.layer.position = .zero
        }
        background.setNeedsDisplay()
        refreshOverlay()
        updateContentSize()
    }

    func refreshOverlay() {
        guard let model else { return }
        overlay.marks = AppSettings.shared.showTutorMarks ? model.doc.meta.tutorMarks : []
        overlay.comments = model.doc.meta.comments
        overlay.selected = model.selectedMark
    }

    override func layoutSubviews() {
        super.layoutSubviews()
        guard bounds.width > 0 else { return }
        let fit = (bounds.width - 32) / DocGeometry.width
        canvas.minimumZoomScale = fit * 0.45
        canvas.maximumZoomScale = fit * 6
        if !didInitialZoom {
            didInitialZoom = true
            canvas.zoomScale = fit
            canvas.contentOffset = CGPoint(x: 0, y: -canvas.adjustedContentInset.top)
        }
        updateContentSize()
    }

    func updateContentSize() {
        let z = canvas.zoomScale
        let size = docSize
        canvas.contentSize = CGSize(width: size.width * z, height: size.height * z)
        let t = CGAffineTransform(scaleX: z, y: z)
        background.transform = t
        overlay.transform = t
        background.layer.position = .zero
        overlay.layer.position = .zero
        overlay.zoom = z
        let side = max(16, (canvas.bounds.width - size.width * z) / 2)
        if abs(canvas.contentInset.left - side) > 0.5 {
            canvas.contentInset = UIEdgeInsets(top: 16, left: side, bottom: 16, right: side)
        }
    }

    func scrollViewDidZoom(_ scrollView: UIScrollView) { updateContentSize() }

    func scrollViewDidScroll(_ scrollView: UIScrollView) {
        guard let model else { return }
        let z = canvas.zoomScale
        let mid = (canvas.contentOffset.y + canvas.bounds.height * 0.4) / z
        let i = model.doc.pageIndex(at: mid)
        if i != model.pageIndex { model.pageIndex = i }
    }

    func scroll(toPage i: Int, y: CGFloat? = nil, animated: Bool = true) {
        guard let model, i < model.doc.frames.count else { return }
        let f = model.doc.frames[i]
        let target = (y ?? f.rect.minY) - (y == nil ? 8 : 120)
        let maxY = max(0, canvas.contentSize.height - canvas.bounds.height + canvas.adjustedContentInset.bottom)
        let oy = min(maxY, max(-canvas.adjustedContentInset.top, target * canvas.zoomScale - canvas.adjustedContentInset.top))
        canvas.setContentOffset(CGPoint(x: canvas.contentOffset.x, y: oy), animated: animated)
    }

    func visibleDocRect() -> CGRect {
        let z = canvas.zoomScale
        return CGRect(x: canvas.contentOffset.x / z, y: canvas.contentOffset.y / z, width: canvas.bounds.width / z, height: canvas.bounds.height / z)
    }

    // MARK: drawing
    func canvasViewDrawingDidChange(_ canvasView: PKCanvasView) {
        guard let model else { return }
        model.doc.drawing = canvasView.drawing
        model.dirty = true
        saveTask?.cancel()
        saveTask = Task { @MainActor [weak model] in
            try? await Task.sleep(for: .milliseconds(1200))
            guard !Task.isCancelled else { return }
            model?.saveNow()
        }
    }

    func setDrawing(_ d: PKDrawing) {
        canvas.drawing = d
    }

    // MARK: gestures
    @objc private func twoFingerTap() { if AppSettings.shared.twoFingerUndo { canvas.undoManager?.undo() } }
    @objc private func threeFingerTap() { if AppSettings.shared.threeFingerRedo { canvas.undoManager?.redo() } }

    private func docPoint(_ g: UIGestureRecognizer) -> CGPoint {
        let p = g.location(in: canvas)
        return CGPoint(x: p.x / canvas.zoomScale, y: p.y / canvas.zoomScale)
    }

    @objc private func oneTap(_ g: UITapGestureRecognizer) {
        guard let model else { return }
        let p = docPoint(g)
        if let c = model.doc.meta.comments.first(where: { OverlayView.pinRect($0).insetBy(dx: -8, dy: -8).contains(p) }) {
            model.openComment = c
            return
        }
        if AppSettings.shared.showTutorMarks, let m = model.doc.meta.tutorMarks.last(where: { $0.rect.insetBy(dx: -10, dy: -10).contains(p) || OverlayView.badgeRect($0).insetBy(dx: -6, dy: -6).contains(p) }) {
            model.selectMark(m.id, scroll: false)
            return
        }
        if model.selectedMark != nil { model.selectMark(nil, scroll: false) }
    }

    @objc private func hold(_ g: UILongPressGestureRecognizer) {
        guard g.state == .began, let model, !AppSettings.shared.fingerDraws else { return }
        let p = docPoint(g)
        guard model.doc.frames.contains(where: { $0.rect.contains(p) }) else { return }
        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
        model.addComment(at: p)
    }

    func gestureRecognizer(_ g: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

struct CanvasRepresentable: UIViewRepresentable {
    @ObservedObject var model: EditorModel
    func makeUIView(context: Context) -> CanvasHostView {
        let v = CanvasHostView(model: model)
        model.host = v
        v.activate()
        return v
    }
    func updateUIView(_ v: CanvasHostView, context: Context) {
        v.applySettings()
        v.overlay.selected = model.selectedMark
    }
}
