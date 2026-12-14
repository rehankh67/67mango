import XCTest
import PDFKit
@testable import SuperiorNotes

/// Import and export: Office files turned into pages on the iPad, live tables and formulas, PDF annotations,
/// slides' notes, Notability strokes, zips, Word/PowerPoint/text/flashcard exports, page ranges.
@MainActor
final class ImportExportTests: XCTestCase {
    var dir: URL!
    override func setUp() async throws {
        dir = FileManager.default.temporaryDirectory.appendingPathComponent("ie-\(UUID().uuidString)")
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }
    override func tearDown() async throws { try? FileManager.default.removeItem(at: dir) }
    func file(_ d: Data, _ name: String) -> URL { let u = dir.appendingPathComponent(name); try? d.write(to: u); return u }
    func editor(_ fill: ((inout Notebook) -> Void)? = nil) -> EditorController {
        var nb = Notebook(); nb.pages = [Page(), Page()]
        fill?(&nb)
        let u = dir.appendingPathComponent("N\(UUID().uuidString.prefix(6)).snote")
        try? NotebookFile.create(at: u, nb)
        return EditorController(item: Item(id: u.lastPathComponent, type: .notebook, name: "N", parent: nil, url: u, created: Date(), modified: Date()))
    }

    // MARK: converting files on the iPad (WebKit)
    func testWordBecomesPages() async throws {
        let pdf = try await Convert.pdf(file(Fixture.docx, "Review.docx"))
        let doc = try XCTUnwrap(PDFDocument(url: pdf))
        print("WORD pages:", doc.pageCount, "text:", (doc.string ?? "").prefix(120))
        XCTAssertGreaterThanOrEqual(doc.pageCount, 1)
        XCTAssertTrue((doc.string ?? "").contains("Entropy"), "the Word text is in the PDF")
    }
    func testSlidesBecomeOnePagePerSlide() async throws {
        let pdf = try await Convert.pdf(file(Fixture.pptx, "Deck.pptx"))
        let doc = try XCTUnwrap(PDFDocument(url: pdf))
        let b = doc.page(at: 0)?.bounds(for: .mediaBox) ?? .zero
        print("SLIDES pages:", doc.pageCount, "size:", b.size, "text:", (doc.string ?? "").prefix(120))
        XCTAssertGreaterThanOrEqual(doc.pageCount, 1)
        XCTAssertTrue((doc.string ?? "").contains("Slide One"), "the slide text is in the PDF")
    }
    func testSpreadsheetBecomesPages() async throws {
        let pdf = try await Convert.pdf(file(Fixture.xlsx, "Grades.xlsx"))
        let doc = try XCTUnwrap(PDFDocument(url: pdf))
        print("SHEET pages:", doc.pageCount, "text:", (doc.string ?? "").prefix(120))
        XCTAssertTrue((doc.string ?? "").contains("Exam"))
    }
    func testMarkdownAndTextAndCSV() async throws {
        let md = try await Convert.pdf(file(Data("# Title\n\nSome **bold** words\n\n- one\n- two\n\n| a | b |\n|---|---|\n| 1 | 2 |\n".utf8), "n.md"))
        XCTAssertTrue((PDFDocument(url: md)?.string ?? "").contains("bold"))
        let txt = try await Convert.pdf(file(Data("plain words here".utf8), "n.txt"))
        XCTAssertTrue((PDFDocument(url: txt)?.string ?? "").contains("plain words"))
        let csv = try await Convert.pdf(file(Data("Name,Score\n\"Smith, J\",9\n".utf8), "n.csv"))
        XCTAssertTrue((PDFDocument(url: csv)?.string ?? "").contains("Smith, J"))
    }
    func testMarkdownHTML() {
        let h = Markdown.html("# Head\n\nA *b* `c` [d](https://x.y)\n\n1. one\n2. two\n\n```\ncode <x>\n```\n", title: "T")
        XCTAssertTrue(h.contains("<h1>Head</h1>")); XCTAssertTrue(h.contains("<i>b</i>")); XCTAssertTrue(h.contains("<code>c</code>"))
        XCTAssertTrue(h.contains("<a href=\"https://x.y\">d</a>")); XCTAssertTrue(h.contains("<ol>")); XCTAssertTrue(h.contains("code &lt;x&gt;"))
    }

    // MARK: tables
    func testXLSXCellsFormulasAndRecalc() {
        let sheets = SheetData.xlsx(Fixture.xlsx)
        XCTAssertEqual(sheets.count, 1)
        var s = sheets[0]
        XCTAssertEqual(s.name, "Grades")
        XCTAssertEqual(s.cell(0, 0)?.v, "Item")
        XCTAssertEqual(s.cell(2, 1)?.v, "80")
        XCTAssertEqual(s.cell(3, 1)?.f, "B2*C2+B3*C3")
        XCTAssertEqual(s.cell(3, 1)?.v, "82", "results worked out when the file didn't store them")
        XCTAssertEqual(s.cell(3, 3)?.v, "82")
        s.set(1, 1, "100")                         // change a score
        XCTAssertEqual(s.cell(3, 1)?.v, "84")
        XCTAssertEqual(s.cell(3, 3)?.v, "84")
        s.set(5, 0, "=AVERAGE(B2:B3)")
        XCTAssertEqual(s.cell(5, 0)?.v, "90")
        s.set(5, 1, "=A6/0")
        XCTAssertEqual(s.cell(5, 1)?.v, "#ERR")
        s.set(6, 0, "=A7+1")                       // a loop doesn't hang
        XCTAssertEqual(s.cell(6, 0)?.v, "#ERR")
    }
    func testFormulaFunctions() {
        var s = SheetData()
        s.cells = [[SheetCell(v: "3", num: true), SheetCell(v: "4", num: true)], [SheetCell(), SheetCell()]]
        func f(_ x: String) -> String { s.set(1, 0, x); return s.cell(1, 0)?.v ?? "" }
        XCTAssertEqual(f("=SQRT(A1^2+B1^2)"), "5")
        XCTAssertEqual(f("=IF(A1>B1,1,2)"), "2")
        XCTAssertEqual(f("=MAX(A1:B1)*-1"), "-4")
        XCTAssertEqual(f("=ROUND(10/3,2)"), "3.33")
        XCTAssertEqual(f("=SUM(A1:B1)+50%"), "7.5")
        XCTAssertEqual(f("=MEDIAN(1,2,3,10)"), "2.5")
        XCTAssertEqual(SheetData.ref("$C$12")?.r, 11); XCTAssertEqual(SheetData.ref("AA3")?.c, 26)
        XCTAssertEqual(SheetData.colName(27), "AB")
    }
    func testCSVQuotes() {
        let s = SheetData.csv("a,b,c\n\"x, y\",\"say \"\"hi\"\"\",3\n", name: "t")
        XCTAssertEqual(s.rows, 2)
        XCTAssertEqual(s.cell(1, 0)?.v, "x, y")
        XCTAssertEqual(s.cell(1, 1)?.v, "say \"hi\"")
        XCTAssertEqual(s.cell(1, 2)?.num, true)
    }
    func testTableOnPageEditsAndUndo() {
        let e = editor()
        var s = SheetData.csv("A,B\n1,2\n", name: "t"); s.set(1, 1, "2")
        e.addSheet(s, source: nil)
        let o = e.nb.pages[0].images.first { $0.kind == "sheet" }!
        XCTAssertEqual(o.w / o.h, s.width / s.height, accuracy: 0.01)
        let cell = o.sheet!.hit(o.x + o.w * 0.75, o.y + o.h * 0.75, box: CGRect(x: o.x, y: o.y, width: o.w, height: o.h))
        XCTAssertEqual(cell?.r, 1); XCTAssertEqual(cell?.c, 1)
        e.setCell(CellEdit(page: 0, obj: o.id, r: 1, c: 1), "=A2*10")
        XCTAssertEqual(e.nb.pages[0].images.first { $0.kind == "sheet" }?.sheet?.cell(1, 1)?.v, "10")
        e.undo()
        XCTAssertEqual(e.nb.pages[0].images.first { $0.kind == "sheet" }?.sheet?.cell(1, 1)?.v, "2")
    }

    // MARK: PDFs from other apps
    func testPDFAnnotationsOutlineAndLinksComeIn() throws {
        let doc = PDFDocument()
        for _ in 0..<2 { doc.insert(PDFPage(image: UIGraphicsImageRenderer(size: CGSize(width: 612, height: 792)).image { c in UIColor.white.setFill(); c.fill(CGRect(x: 0, y: 0, width: 612, height: 792)) })!, at: doc.pageCount) }
        let p0 = doc.page(at: 0)!
        let ink = PDFAnnotation(bounds: CGRect(x: 100, y: 600, width: 200, height: 100), forType: .ink, withProperties: nil)
        let path = UIBezierPath(); path.move(to: CGPoint(x: 0, y: 0)); path.addLine(to: CGPoint(x: 100, y: 50)); path.addLine(to: CGPoint(x: 200, y: 0))
        ink.add(path); ink.color = .red
        p0.addAnnotation(ink)
        let note = PDFAnnotation(bounds: CGRect(x: 50, y: 700, width: 20, height: 20), forType: .text, withProperties: nil)
        note.contents = "Check this step"; p0.addAnnotation(note)
        let link = PDFAnnotation(bounds: CGRect(x: 300, y: 300, width: 100, height: 20), forType: .link, withProperties: nil)
        link.url = URL(string: "https://example.com"); p0.addAnnotation(link)
        let root = PDFOutline(); let ch = PDFOutline(); ch.label = "Chapter 2"; ch.destination = PDFDestination(page: doc.page(at: 1)!, at: CGPoint(x: 0, y: 792)); root.insertChild(ch, at: 0); doc.outlineRoot = root
        let src = dir.appendingPathComponent("a.pdf"); XCTAssertTrue(doc.write(to: src))
        let pkg = dir.appendingPathComponent("A.snote")
        try NotebookFile.createPDF(at: pkg, from: src, paper: "blank")
        let nb = NotebookFile.load(pkg)
        let st = try XCTUnwrap(nb.pages[0].strokes.first)
        XCTAssertEqual(st.color, "#ff0000")
        XCTAssertEqual(st.pts[0], 100 * 800 / 612, accuracy: 1)              // x: 100pt from the left
        XCTAssertEqual(st.pts[1], (792 - 600) * 800 / 612, accuracy: 1)      // y: flipped (PDF y goes up)
        XCTAssertEqual(nb.comments.first?.text, "Check this step")
        XCTAssertEqual(nb.pages[0].images.first { $0.kind == "link" }?.link, "https://example.com")
        XCTAssertEqual(nb.index.first?.label, "Chapter 2"); XCTAssertEqual(nb.index.first?.page, 1)
    }
    func testSlideTitlesAndNotes() throws {
        let z = try XCTUnwrap(ZipFile(Fixture.pptx))
        let info = OfficeExtras.slideInfo(z)
        XCTAssertEqual(info.count, 2)
        XCTAssertEqual(info[0].title, "Slide One Title")
        XCTAssertEqual(info[1].notes, "Remember the units")
    }

    // MARK: Notability
    func testNotabilityStrokes() throws {
        func f32(_ a: [Float]) -> Data { var d = Data(); for v in a { d.le32(v.bitPattern) }; return d }
        func i32(_ a: [Int32]) -> Data { var d = Data(); for v in a { d.le32(UInt32(bitPattern: v)) }; return d }
        let curves: [String: Any] = ["curvespoints": f32([10, 10, 50, 60, 100, 900, 120, 950]), "curvesnumpoints": i32([2, 2]),
                                     "curveswidth": f32([2, 3]), "curvescolors": Data([255, 0, 0, 255, 255, 255, 0, 80])]
        let plist = try PropertyListSerialization.data(fromPropertyList: ["$objects": ["$null", curves]], format: .binary, options: 0)
        let ink = try XCTUnwrap(NotabilityImport.ink(plist))
        XCTAssertEqual(ink.strokes.count, 2)
        XCTAssertEqual(ink.strokes[1].pts[1].1, 950)
        // as a .note zip, made into a notebook
        let note = dir.appendingPathComponent("n.note")
        let w = try XCTUnwrap(ZipWriter(note)); w.add("My Note/Session.plist", plist); XCTAssertTrue(w.close())
        let pkg = try XCTUnwrap(NotabilityImport.one(try Data(contentsOf: note), name: "My Note", in: dir))
        let nb = NotebookFile.load(pkg)
        XCTAssertEqual(nb.pages.count, 2, "576 wide, letter pages: y 950 is on page 2")
        XCTAssertEqual(nb.pages[0].strokes.first?.color, "#ff0000")
        XCTAssertEqual(nb.pages[1].strokes.first?.tool, "hl", "see-through ink is highlighter")
    }

    // MARK: zips
    func testZipWriterRoundTrip() throws {
        let u = dir.appendingPathComponent("t.zip")
        let big = Data(String(repeating: "abc123 ", count: 5000).utf8)
        let w = try XCTUnwrap(ZipWriter(u))
        w.add("a/b.txt", big); w.add("pic.bin", Data((0..<3000).map { UInt8($0 % 251) }), compress: false)
        let f = dir.appendingPathComponent("disk.bin"); try Data(repeating: 7, count: 70_000).write(to: f)
        XCTAssertTrue(w.addFile("disk.bin", from: f))
        XCTAssertTrue(w.close())
        let z = try XCTUnwrap(ZipFile(url: u))
        XCTAssertEqual(z.read("a/b.txt"), big)
        XCTAssertEqual(z.read("pic.bin")?.count, 3000)
        XCTAssertEqual(z.read("disk.bin"), Data(repeating: 7, count: 70_000))
        XCTAssertLessThan(z.entries["a/b.txt"]!.csize, big.count, "text is compressed")
    }

    // MARK: exports
    func testWordAndPowerPointExportsAreWellFormed() throws {
        let e = editor { nb in
            nb.index = [IndexEntry(page: 0, y: 10, label: "Kinematics")]
            nb.comments = [Comment(page: 0, y: 200, text: "ask about this")]
            var t = PageObject(kind: "text", x: 40, y: 100, w: 300, h: 30); t.text = "v = d / t & more"; nb.pages[0].images = [t]
        }
        let u = dir.appendingPathComponent("o.docx")
        let pic = UIGraphicsImageRenderer(size: CGSize(width: 80, height: 100)).image { c in UIColor.blue.setFill(); c.fill(CGRect(x: 0, y: 0, width: 80, height: 100)) }.jpegData(compressionQuality: 0.8)!
        XCTAssertTrue(ExportKit.docx(e.nb, pkg: e.pkg, pages: [0, 1], title: "Notes", pictures: [pic, pic], to: u))
        let z = try XCTUnwrap(ZipFile(url: u))
        let doc = try XCTUnwrap(z.xml("word/document.xml"), "document.xml parses")
        let text = doc.all("t").map(\.text).joined(separator: "|")
        XCTAssertTrue(text.contains("Kinematics")); XCTAssertTrue(text.contains("v = d / t & more")); XCTAssertTrue(text.contains("ask about this"))
        XCTAssertEqual(doc.all("blip").count, 2)
        XCTAssertNotNil(z.xml("word/styles.xml")); XCTAssertNotNil(z.read("word/media/page1.jpeg"))
        let p = dir.appendingPathComponent("o.pptx")
        XCTAssertTrue(ExportKit.pptx(pictures: [pic, pic, pic], aspect: 1.29, to: p))
        let pz = try XCTUnwrap(ZipFile(url: p))
        XCTAssertEqual(pz.xml("ppt/presentation.xml")?.all("sldId").count, 3)
        for n in ["ppt/slides/slide3.xml", "ppt/theme/theme1.xml", "ppt/slideMasters/slideMaster1.xml", "ppt/slideLayouts/slideLayout1.xml", "[Content_Types].xml"] { XCTAssertNotNil(pz.xml(n), n) }
    }
    func testTextExportAndFlashcards() throws {
        let e = editor { nb in
            nb.index = [IndexEntry(page: 0, y: 50, label: "Newton's laws")]
            var t = PageObject(kind: "text", x: 40, y: 80, w: 300, h: 30); t.text = "F equals m a"; nb.pages[0].images = [t]
            nb.comments = [Comment(page: 0, y: 300, text: "units!")]
        }
        // the handwriting as read
        let ocr = [e.nb.pages[0].id: PageOCR(sig: "", lines: [OCRLine(text: "first law inertia", box: [40, 120, 300, 150])])]
        try JSONEncoder().encode(ocr).write(to: e.pkg.appendingPathComponent("ocr.json"))
        let md = ExportKit.text(e.nb, pkg: e.pkg, pages: [0], title: "Physics", markdown: true)
        XCTAssertTrue(md.hasPrefix("# Physics"))
        let h = md.range(of: "## Newton's laws")!.lowerBound, t = md.range(of: "F equals m a")!.lowerBound, w = md.range(of: "first law inertia")!.lowerBound
        XCTAssertTrue(h < t && t < w, "reading order follows the page")
        XCTAssertTrue(md.contains("> 💬 units!"))
        let cards = ExportKit.flashcards(e.nb, pkg: e.pkg, pages: [0])
        XCTAssertTrue(cards.contains("Newton's laws\tfirst law inertia"))
    }
    func testEditablePDFAndPasswordAndList() throws {
        let e = editor { nb in
            var s = Stroke(); s.pts = [100, 100, 0.5, 200, 150, 0.5, 300, 100, 0.5]; s.color = "#0000ff"; nb.pages[0].strokes = [s]
            nb.comments = [Comment(page: 0, y: 40, text: "remember")]
        }
        var o = ExportOptions(); o.paper = false
        let d = ExportKit.editablePDF(e.nb, pkg: e.pkg, pages: [0], o: o)
        let doc = try XCTUnwrap(PDFDocument(data: d))
        XCTAssertEqual(doc.page(at: 0)?.annotations.filter { $0.type == "Ink" }.count, 1)
        let listed = try XCTUnwrap(PDFDocument(data: ExportKit.appendList(d, nb: e.nb, pages: [0])))
        XCTAssertEqual(listed.pageCount, 2); XCTAssertTrue((listed.page(at: 1)?.string ?? "").contains("remember"))
        let locked = try XCTUnwrap(PDFDocument(data: ExportKit.protect(d, password: "pw123")))
        XCTAssertTrue(locked.isLocked); XCTAssertTrue(locked.unlock(withPassword: "pw123"))
    }
    func testPageRanges() {
        XCTAssertEqual(ExportDialog.parse("3-5, 1, 9-", count: 10), [2, 3, 4, 0, 8, 9])
        XCTAssertEqual(ExportDialog.parse("12, 0, 4-2", count: 5), [3, 2, 1])
    }
    func testFileKinds() {
        XCTAssertEqual(Convert.kind(URL(fileURLWithPath: "a.PPTX")), .slides)
        XCTAssertEqual(Convert.kind(URL(fileURLWithPath: "a.numbers")), .sheet)
        XCTAssertEqual(Convert.kind(URL(fileURLWithPath: "a.note")), .notability)
        XCTAssertEqual(Convert.kind(URL(fileURLWithPath: "a.heic")), .image)
        XCTAssertTrue(Convert.isTable(URL(fileURLWithPath: "a.xlsx")))
    }
}
