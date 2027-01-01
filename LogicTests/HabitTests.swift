import XCTest
@testable import SuperiorNotes

/// The pens and paper your notes show you use most.
@MainActor final class HabitTests: XCTestCase {
    private func ink(_ n: Int, _ color: String, _ w: Double, tool: String = "pen", len: Double = 20, _ f: ((inout Stroke) -> Void)? = nil) -> [Stroke] {
        (0..<n).map { k in var s = Stroke(); s.tool = tool; s.color = color; s.w = w; let y = Double(k % 40) * 20; s.pts = [100, y, 0.5, 100 + len, y, 0.5]; f?(&s); return s }
    }
    private func notes(_ ss: [Stroke], pages: Int = 12, paper: String = "lined") -> Notebook {
        var nb = Notebook(); nb.paper = paper; nb.pages = (0..<pages).map { _ in Page() }; nb.pages[0].strokes = ss; return nb
    }
    func testFindsYourUsualPens() {
        var h = Habits()
        // blue at nearly the same widths is one pen; a few stray reds aren't yours
        h.add(notes(ink(200, "#1a4fd0", 2.0) + ink(90, "#1b50d2", 2.2) + ink(120, "#1d1d1f", 3) + ink(4, "#e5322d", 3) + ink(40, "#1d1d1f", 3) { $0.dash = "dash" } + ink(20, "#ffe94d", 20, tool: "hl", len: 200)))
        XCTAssertEqual(h.pens.map(\.dash), ["solid", "solid", "dash"]); XCTAssertEqual(h.pens.first?.color, "#1a4fd0")
        XCTAssertEqual(h.highlighters.count, 1); XCTAssertTrue(h.markers.isEmpty); XCTAssertEqual(h.paper, "lined"); XCTAssertEqual(h.pageSize, "letter")
    }
    func testNeedsEnoughToTell() {
        var h = Habits(); h.add(notes(ink(40, "#1a4fd0", 2), pages: 3))
        XCTAssertTrue(h.pens.isEmpty); XCTAssertNil(h.paper)
        // more notes later add up
        h.add(notes(ink(130, "#1a4fd0", 2), pages: 9)); XCTAssertEqual(h.pens.count, 1); XCTAssertEqual(h.paper, "lined")
    }
    func testFourAtMost() {
        var h = Habits(); h.add(notes(["#e5322d", "#3cb54a", "#2f7ff0", "#1d1d1f", "#9b5de5", "#f2801f"].flatMap { ink(60, $0, 3) }))
        XCTAssertEqual(h.pens.count, 4)
    }
    func testLeavesOutWhatYouHaveAndWhatIsntYours() {
        var h = Habits()
        h.add(notes(ink(200, "#1d1d1f", 2.2) + ink(200, "#00aa88", 2.2) + ink(300, "#ff00ff", 5) { $0.ai = "x" } + ink(300, "#123456", 5) { $0.grp = "ad-circuits2-1" }))
        XCTAssertEqual(h.new(ToolState()).pens.map(\.color), ["#00aa88"])
    }
    func testBookletInkCountsAtItsRealSize() {
        var nb = notes(ink(200, "#00aa88", 1.5)); nb.pages[0].bs = 2; var h = Habits(); h.add(nb)
        XCTAssertEqual(h.pens.first?.w ?? 0, 3, accuracy: 0.11)
    }
    func testColorsHaveNames() {
        XCTAssertEqual(ColorWord.of("#1d1d1f"), "Black"); XCTAssertEqual(ColorWord.of("#2f7ff0"), "Blue"); XCTAssertEqual(ColorWord.of("#e5322d"), "Red"); XCTAssertEqual(ColorWord.of("#ffd60a"), "Yellow"); XCTAssertEqual(ColorWord.of("#1c6b33"), "Dark green")
    }
}
