import XCTest

/// A UI robot: launches the app into each screen and pokes everything a person can poke —
/// tools, sliders, chips, switches, menus, drawing — checking after every step that the app is still alive.
/// Any crash fails the run, and the crash log from the simulator says exactly where.
final class RobotTests: XCTestCase {
    var app: XCUIApplication!

    override func setUp() { continueAfterFailure = false }

    func launch(_ state: String) {
        app = XCUIApplication()
        app.launchArguments = ["-SNSnap", state, "-SNFinger", "YES"]
        app.launch()
        XCUIDevice.shared.orientation = .landscapeLeft
        sleep(3)
        alive("launch \(state)")
    }

    func alive(_ step: String, file: StaticString = #filePath, line: UInt = #line) {
        XCTAssertEqual(app.state, .runningForeground, "App died at: \(step)", file: file, line: line)
    }

    @discardableResult
    func tap(_ label: String, wait: TimeInterval = 1.5) -> Bool {
        let e = app.buttons[label].firstMatch
        guard e.waitForExistence(timeout: wait), e.isHittable else { return false }
        e.tap(); alive("tap \(label)")
        return true
    }
    func tapAny(_ label: String) {
        let e = app.descendants(matching: .any)[label].firstMatch
        if e.waitForExistence(timeout: 1), e.isHittable { e.tap(); alive("tap \(label)") }
    }

    func pt(_ x: CGFloat, _ y: CGFloat) -> XCUICoordinate { app.coordinate(withNormalizedOffset: CGVector(dx: x, dy: y)) }

    func stroke(_ a: (CGFloat, CGFloat), _ b: (CGFloat, CGFloat), hold: TimeInterval = 0) {
        pt(a.0, a.1).press(forDuration: 0.05, thenDragTo: pt(b.0, b.1), withVelocity: hold > 0 ? .slow : .fast, thenHoldForDuration: hold)
        alive("stroke")
    }
    /// Many quick strokes over the page — scribbling.
    func scribble(_ n: Int) {
        for k in 0..<n {
            let y = 0.25 + CGFloat(k % 12) * 0.045
            stroke((0.30 + CGFloat(k % 5) * 0.02, y), (0.70 - CGFloat(k % 7) * 0.02, y + 0.03))
        }
    }

    /// Drags every slider on screen: full left, full right, then back and forth quickly.
    func dragSliders(_ rounds: Int = 2) {
        for r in 0..<rounds {
            var i = 0
            while true {
                let all = app.descendants(matching: .any).matching(identifier: "slider")
                guard i < all.count else { break }
                let s = all.element(boundBy: i)
                if s.exists && s.isHittable {
                    let l = s.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: 0.5)), rr = s.coordinate(withNormalizedOffset: CGVector(dx: 0.98, dy: 0.5))
                    let m = s.coordinate(withNormalizedOffset: CGVector(dx: r == 0 ? 0.35 : 0.6, dy: 0.5))
                    l.press(forDuration: 0.02, thenDragTo: rr); alive("slider \(i) right")
                    rr.press(forDuration: 0.02, thenDragTo: l); alive("slider \(i) left")
                    l.press(forDuration: 0.02, thenDragTo: m, withVelocity: .fast, thenHoldForDuration: 0); alive("slider \(i) mid")
                    m.tap(); alive("slider \(i) tap")
                }
                i += 1
            }
        }
    }
    func flipSwitches() {
        let sw = app.switches
        for i in 0..<sw.count {
            let s = sw.element(boundBy: i)
            if s.exists && s.isHittable { s.tap(); alive("switch \(i)"); s.tap(); alive("switch \(i) back") }
        }
    }

    // MARK: tests

    func testDrawingTools() {
        launch("editor")
        for t in ["Pen", "Pencil", "Highlighter", "Eraser", "Select", "Pen"] {
            tap(t)
            scribble(t == "Eraser" ? 14 : 24)
            stroke((0.35, 0.6), (0.6, 0.62), hold: 1.6)       // hold to snap
            stroke((0.4, 0.3), (0.42, 0.55), hold: 1.6)
            tap("Options"); dragSliders(1); tap("Options")
        }
        for _ in 0..<25 { tap("Undo", wait: 0.3) }
        for _ in 0..<15 { tap("Redo", wait: 0.3) }
        tap("Text"); pt(0.5, 0.4).tap(); app.typeText("Robot text 123"); pt(0.5, 0.8).tap(); alive("text")
        tap("Pen"); scribble(40)
    }

    func testToolSliders() {
        for s in ["pen", "hl", "pencil"] {
            launch(s)
            dragSliders(3)
            for _ in 0..<12 { pt(0.5, 0.5).press(forDuration: 0.01) }   // taps on the page while the panel is open
            alive("taps")
        }
    }

    func testAxes() {
        for s in ["axes", "polaraxes"] {
            launch(s)
            dragSliders(2)
            for c in ["4 quadrants", "Top half", "Right half", "1 quadrant", "Polar", "4 quadrants", "Arrows", "Numbers", "Angles", "π"] { tap(c, wait: 0.6) }
            dragSliders(1)
            for _ in 0..<6 { tap("Undo", wait: 0.3) }
            for _ in 0..<6 { tap("Redo", wait: 0.3) }
        }
    }

    func testCurves() {
        launch("shape")
        for c in ["Line", "x²", "sin", "cos", "eˣ"] { tap(c); dragSliders(1) }
        tap("Full width")
        tap("Custom")
        let f = app.textFields.firstMatch
        for e in ["x^2+1", "((", "1/x", "sqrt(x-3)", "tan(x)", "x^x^x", "", "2x+"] {
            if f.waitForExistence(timeout: 1) { f.tap(); f.press(forDuration: 1.0); tapAny("Select All"); f.typeText(XCUIKeyboardKey.delete.rawValue + e + "\n"); alive("expr \(e)") }
        }
        for _ in 0..<10 { tap("Undo", wait: 0.3) }
        launch("polar")
        for c in ["Circle", "Rose", "Cardioid", "Spiral"] { tap(c); dragSliders(1) }
        tap("Full turn")
        for _ in 0..<8 { tap("Undo", wait: 0.3) }
    }

    func testSelection() {
        launch("select")
        for b in ["Copy", "Duplicate"] { tap(b) }
        launch("select"); tap("Snippet"); tap("Save")
        launch("select"); tap("Comment"); sleep(1); alive("comment")
        launch("select"); tap("Add to index")
        launch("select"); tap("Cut")
        tap("More"); tap("Clipboard"); sleep(1)
        let tiles = app.buttons.matching(NSPredicate(format: "label CONTAINS 'ago' OR label CONTAINS 'now'"))
        if tiles.count > 0, tiles.firstMatch.isHittable { tiles.firstMatch.tap(); alive("paste") }
        for _ in 0..<10 { tap("Undo", wait: 0.3) }
    }

    func testComments() {
        launch("comment"); sleep(1)
        let tv = app.textViews.firstMatch
        if tv.waitForExistence(timeout: 2) { tv.tap(); tv.typeText("Robot comment"); alive("typing") }
        tap("Write"); stroke((0.5, 0.5), (0.55, 0.52))
        tap("Type"); tap("Close comment")
        pt(0.5, 0.5).tap(); alive("tap page")
        tap("Select"); scribble(6)
    }

    func testMenus() {
        launch("editor")
        for m in ["Index", "Clipboard", "History"] { if tap("More") { tap(m); sleep(1); pt(0.5, 0.5).tap() } }
        if tap("More") { tap("Bookmark this spot") }
        if tap("More") { if tap("Page 1…") { tap("Add page after 1") } }
        if tap("More") { if tap("Page 1…") { tap("Duplicate page 1") } }
        if tap("More") { if tap("Page 2…") { tap("Delete page 2") } }
        for _ in 0..<6 { tap("Undo", wait: 0.3) }
        for _ in 0..<6 { tap("Redo", wait: 0.3) }
        app.swipeUp(); app.swipeDown(); alive("scroll")
        app.pinch(withScale: 2, velocity: 1); app.pinch(withScale: 0.5, velocity: -1); alive("zoom")
    }

    func testSettings() {
        launch("settings")
        for s in ["General", "Writing", "Shapes & Graphs", "Highlighter", "Gestures", "Library & Files", "Claude"] {
            tap(s); flipSwitches(); dragSliders(1)
            for seg in ["Light", "Dark", "Bottom", "Top", "Right", "Left", "2 pages", "1 page", "Short", "Long", "Normal", "Grid", "Engineering", "Name", "Recent"] { tap(seg, wait: 0.2) }
        }
        tap("Highlighter"); tap("Add rule"); tap("Add rule")
        let x = app.buttons.matching(identifier: "xmark")
        if x.count > 0 { x.firstMatch.tap(); alive("remove rule") }
        tap("Done")
    }

    func testLibrary() {
        launch("library")
        tap("Settings"); tap("Done")
        if tap("New") { tap("New folder"); sleep(1); app.typeText("Robot folder"); tap("Create") }
        tapAny("Physics 1"); sleep(1); alive("open folder")
        app.swipeDown(); alive("swipe")
    }
}
