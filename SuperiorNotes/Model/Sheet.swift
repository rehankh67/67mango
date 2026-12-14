import UIKit

/// A spreadsheet that lives on a page: its cells (value, formula, format), column widths, and the file it came from.
struct SheetCell: Codable, Equatable {
    var v: String = ""            // what it shows (formulas: their last result)
    var f: String? = nil          // formula, without "="
    var fmt: String? = nil        // "0.00", "#,##0", "%", "0.0%", "$", "date"
    var b: Bool? = nil            // bold
    var num: Bool? = nil          // a number (right-aligned)
}

struct SheetData: Codable, Equatable {
    var name: String = "Sheet"
    var cells: [[SheetCell]] = []
    var colW: [Double] = []       // in points at 100%
    var rowH: Double = 20
    var header: Bool = true       // first row bold and shaded

    var rows: Int { cells.count }
    var cols: Int { cells.map(\.count).max() ?? 0 }
    var width: Double { (0..<cols).reduce(0) { $0 + w($1) } }
    var height: Double { Double(rows) * rowH }
    func w(_ c: Int) -> Double { c < colW.count ? colW[c] : 80 }

    static let maxRows = 300, maxCols = 40

    // MARK: cell names
    static func colName(_ c: Int) -> String {
        var n = c + 1, s = ""
        while n > 0 { let r = (n - 1) % 26; s = String(UnicodeScalar(65 + r)!) + s; n = (n - 1) / 26 }
        return s
    }
    /// "B12" → (row 11, col 1)
    static func ref(_ s: String) -> (r: Int, c: Int)? {
        let t = s.replacingOccurrences(of: "$", with: "").uppercased()
        var col = 0, i = t.startIndex
        while i < t.endIndex, let a = t[i].asciiValue, a >= 65, a <= 90 { col = col * 26 + Int(a - 64); i = t.index(after: i) }
        guard col > 0, let row = Int(t[i...]), row > 0 else { return nil }
        return (row - 1, col - 1)
    }
    func cell(_ r: Int, _ c: Int) -> SheetCell? { r >= 0 && r < rows && c >= 0 && c < cells[r].count ? cells[r][c] : nil }

    /// Puts what was typed in a cell: "=…" is a formula; then every formula is worked out again.
    mutating func set(_ r: Int, _ c: Int, _ typed: String) {
        while cells.count <= r { cells.append([]) }
        while cells[r].count <= c { cells[r].append(SheetCell()) }
        var x = cells[r][c]
        let t = typed.trimmingCharacters(in: .whitespaces)
        if t.hasPrefix("=") { x.f = String(t.dropFirst()); x.num = true }
        else { x.f = nil; x.v = t; x.num = Double(t.replacingOccurrences(of: ",", with: "")) != nil }
        cells[r][c] = x
        recalc()
    }
    /// Works out every formula from the cells it uses.
    mutating func recalc() {
        var memo: [Int: Double] = [:], busy: Set<Int> = []
        let snap = self
        func val(_ r: Int, _ c: Int) -> Double {
            let k = r * 10_000 + c
            if let m = memo[k] { return m }
            guard let x = snap.cell(r, c) else { return 0 }
            guard let f = x.f else { return Self.number(x.v) ?? 0 }
            if busy.contains(k) { return .nan }      // a loop
            busy.insert(k)
            var fm = Formula(f, cell: val, range: { a, b in
                var out: [Double] = []
                for rr in min(a.r, b.r)...max(a.r, b.r) { for cc in min(a.c, b.c)...max(a.c, b.c) {
                    if let y = snap.cell(rr, cc), y.f != nil || Self.number(y.v) != nil { out.append(val(rr, cc)) } } }
                return out
            })
            let v = fm.value()
            busy.remove(k); memo[k] = v
            return v
        }
        for r in 0..<rows { for c in 0..<cells[r].count where cells[r][c].f != nil {
            let v = val(r, c)
            cells[r][c].v = v.isNaN ? "#ERR" : Self.show(v, cells[r][c].fmt)
        } }
    }
    static func number(_ s: String) -> Double? {
        var t = s.trimmingCharacters(in: .whitespaces).replacingOccurrences(of: ",", with: "").replacingOccurrences(of: "$", with: "")
        var pct = false
        if t.hasSuffix("%") { t.removeLast(); pct = true }
        guard let d = Double(t) else { return nil }
        return pct ? d / 100 : d
    }
    static func show(_ v: Double, _ fmt: String?) -> String {
        guard v.isFinite else { return "#ERR" }
        let nf = NumberFormatter()
        nf.locale = Locale(identifier: "en_US")
        switch fmt {
        case "0": return String(Int(v.rounded()))
        case "0.00": nf.minimumFractionDigits = 2; nf.maximumFractionDigits = 2; nf.usesGroupingSeparator = false
        case "#,##0": nf.numberStyle = .decimal; nf.maximumFractionDigits = 0
        case "#,##0.00": nf.numberStyle = .decimal; nf.minimumFractionDigits = 2; nf.maximumFractionDigits = 2
        case "%": nf.numberStyle = .percent; nf.maximumFractionDigits = 0
        case "0.0%", "0.00%": nf.numberStyle = .percent; nf.minimumFractionDigits = fmt == "0.0%" ? 1 : 2; nf.maximumFractionDigits = nf.minimumFractionDigits
        case "$": nf.numberStyle = .currency; nf.currencyCode = "USD"
        case "date":
            let d = Date(timeIntervalSince1970: (v - 25569) * 86400)
            let df = DateFormatter(); df.dateStyle = .short; df.timeZone = TimeZone(identifier: "UTC")
            return df.string(from: d)
        default:
            if v == v.rounded(), abs(v) < 1e15 { return String(Int64(v)) }
            nf.maximumSignificantDigits = 10; nf.usesSignificantDigits = true; nf.usesGroupingSeparator = false
        }
        return nf.string(from: NSNumber(value: v)) ?? String(v)
    }

    // MARK: drawing
    /// Draws the table into `r` (the object's box): grid, header, text clipped to its cell.
    func draw(in r: CGRect, ctx: CGContext) {
        guard rows > 0, cols > 0, width > 0 else { return }
        let k = r.width / CGFloat(width)
        let rh = CGFloat(rowH) * k
        ctx.saveGState()
        ctx.clip(to: r)
        ctx.setFillColor(UIColor.white.cgColor); ctx.fill(r)
        if header { ctx.setFillColor(UIColor(white: 0.94, alpha: 1).cgColor); ctx.fill(CGRect(x: r.minX, y: r.minY, width: r.width, height: rh)) }
        let fs = max(4, 11 * k)
        UIGraphicsPushContext(ctx)
        var y = r.minY
        for row in 0..<rows {
            var x = r.minX
            for c in 0..<cols {
                let cw = CGFloat(w(c)) * k
                if let cl = cell(row, c), !cl.v.isEmpty {
                    let bold = cl.b == true || (header && row == 0)
                    let p = NSMutableParagraphStyle(); p.lineBreakMode = .byTruncatingTail
                    p.alignment = cl.num == true && !(header && row == 0) ? .right : .left
                    let a: [NSAttributedString.Key: Any] = [.font: bold ? UIFont.boldSystemFont(ofSize: fs) : UIFont.systemFont(ofSize: fs),
                                                             .foregroundColor: cl.v == "#ERR" ? UIColor.systemRed : UIColor(white: 0.12, alpha: 1), .paragraphStyle: p]
                    let pad = 3 * k
                    (cl.v as NSString).draw(with: CGRect(x: x + pad, y: y + (rh - fs * 1.25) / 2, width: max(1, cw - 2 * pad), height: fs * 1.3),
                                            options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: a, context: nil)
                }
                x += cw
            }
            y += rh
        }
        UIGraphicsPopContext()
        // grid
        ctx.setStrokeColor(UIColor(white: 0.78, alpha: 1).cgColor); ctx.setLineWidth(max(0.3, 0.6 * k))
        var x = r.minX
        for c in 0...cols { ctx.move(to: CGPoint(x: x, y: r.minY)); ctx.addLine(to: CGPoint(x: x, y: r.maxY)); if c < cols { x += CGFloat(w(c)) * k } }
        for row in 0...rows { let yy = r.minY + CGFloat(row) * rh; ctx.move(to: CGPoint(x: r.minX, y: yy)); ctx.addLine(to: CGPoint(x: r.maxX, y: yy)) }
        ctx.strokePath()
        ctx.restoreGState()
    }
    /// The cell under a point of the object's box (in page units).
    func hit(_ px: Double, _ py: Double, box: CGRect) -> (r: Int, c: Int)? {
        guard width > 0 else { return nil }
        let k = Double(box.width) / width
        let row = Int((py - Double(box.minY)) / (rowH * k))
        var x = Double(box.minX)
        for c in 0..<cols { let cw = w(c) * k; if px >= x && px < x + cw { return row >= 0 && row < rows ? (row, c) : nil }; x += cw }
        return nil
    }

    /// As an HTML table (for a PDF of a CSV).
    var html: String {
        var h = "<table>"
        for (i, r) in cells.enumerated() { h += "<tr>" + r.map { i == 0 && header ? "<th>\($0.v.xml)</th>" : "<td\($0.num == true ? " style=\"text-align:right\"" : "")>\($0.v.xml)</td>" }.joined() + "</tr>" }
        return Markdown.page(h + "</table>", title: name)
    }
    /// As CSV text.
    var csvText: String {
        cells.map { r in r.map { c in c.v.contains(",") || c.v.contains("\"") || c.v.contains("\n") ? "\"" + c.v.replacingOccurrences(of: "\"", with: "\"\"") + "\"" : c.v }.joined(separator: ",") }.joined(separator: "\n")
    }

    // MARK: reading files
    static func csv(_ s: String, name: String, tabs: Bool = false) -> SheetData {
        let sep: Character = tabs ? "\t" : (s.prefix(2000).filter { $0 == ";" }.count > s.prefix(2000).filter { $0 == "," }.count ? ";" : ",")
        var rows: [[String]] = [], row: [String] = [], cur = "", quoted = false
        var it = Array(s).makeIterator()
        var prevQuote = false
        while let ch = it.next() {
            if quoted {
                if ch == "\"" { quoted = false; prevQuote = true; continue }
                cur.append(ch); continue
            }
            if ch == "\"" { if prevQuote { cur.append("\"") }; quoted = true; prevQuote = false; continue }
            prevQuote = false
            if ch == sep { row.append(cur); cur = "" }
            else if ch == "\n" || ch == "\r\n" { row.append(cur); cur = ""; rows.append(row); row = [] }
            else if ch == "\r" { continue }
            else { cur.append(ch) }
            if rows.count >= maxRows { break }
        }
        if !cur.isEmpty || !row.isEmpty { row.append(cur); rows.append(row) }
        var d = SheetData(); d.name = name
        d.cells = rows.prefix(maxRows).map { r in r.prefix(maxCols).map { v in SheetCell(v: v, num: number(v) != nil && !v.isEmpty) } }
        d.fitColumns()
        return d
    }
    /// Columns wide enough for what's in them (within reason).
    mutating func fitColumns() {
        let f = UIFont.systemFont(ofSize: 11)
        colW = (0..<cols).map { c in
            let m = cells.prefix(60).compactMap { $0.count > c ? $0[c].v : nil }.map { ($0 as NSString).size(withAttributes: [.font: f]).width }.max() ?? 40
            return Double(min(220, max(36, m + 12)))
        }
    }

    /// Every sheet of an .xlsx file (values, formulas, simple number formats, bold).
    static func xlsx(_ d: Data) -> [SheetData] {
        guard let z = ZipFile(d), let wb = z.xml("xl/workbook.xml") else { return [] }
        let rels = z.xml("xl/_rels/workbook.xml.rels")?.all("Relationship") ?? []
        let strings: [String] = (z.xml("xl/sharedStrings.xml")?.children("si") ?? []).map { si in si.all("t").map(\.text).joined() }
        // styles: number format and bold per style index
        let st = z.xml("xl/styles.xml")
        var custom: [Int: String] = [:]
        for n in st?.all("numFmt") ?? [] { if let i = n.attr("numFmtId").flatMap(Int.init) { custom[i] = n.attr("formatCode") } }
        let fonts = (st?.child("fonts")?.children("font") ?? []).map { $0.child("b") != nil }
        let xfs: [(fmt: String?, bold: Bool)] = (st?.child("cellXfs")?.children("xf") ?? []).map { x in
            let id = Int(x.attr("numFmtId") ?? "0") ?? 0
            let code = custom[id] ?? builtin(id)
            let fi = Int(x.attr("fontId") ?? "0") ?? 0
            return (simplify(code), fi < fonts.count ? fonts[fi] : false)
        }
        var out: [SheetData] = []
        for s in wb.all("sheet") {
            guard let rid = s.attr("id"), let target = rels.first(where: { $0.attr("Id") == rid })?.attr("Target") else { continue }
            let path = target.hasPrefix("/") ? String(target.dropFirst()) : "xl/" + target
            guard let ws = z.xml(path) else { continue }
            var sd = SheetData(); sd.name = s.attr("name") ?? "Sheet"
            var grid: [[SheetCell]] = []
            for row in ws.all("row") {
                guard let rn = row.attr("r").flatMap(Int.init), rn <= maxRows else { continue }
                for c in row.children("c") {
                    guard let ref = c.attr("r").flatMap(ref), ref.c < maxCols else { continue }
                    var cell = SheetCell()
                    let raw = c.child("v")?.text ?? c.child("is")?.all("t").map(\.text).joined() ?? ""
                    let style = c.attr("s").flatMap(Int.init).flatMap { $0 < xfs.count ? xfs[$0] : nil }
                    switch c.attr("t") {
                    case "s": cell.v = Int(raw).flatMap { $0 < strings.count ? strings[$0] : nil } ?? ""
                    case "inlineStr", "str": cell.v = raw
                    case "b": cell.v = raw == "1" ? "TRUE" : "FALSE"
                    case "e": cell.v = raw
                    default:
                        if let n = Double(raw) { cell.v = show(n, style?.fmt); cell.num = true } else { cell.v = raw }
                    }
                    if let f = c.child("f")?.text, !f.isEmpty { cell.f = f }
                    cell.fmt = style?.fmt
                    if style?.bold == true { cell.b = true }
                    while grid.count <= ref.r { grid.append([]) }
                    while grid[ref.r].count <= ref.c { grid[ref.r].append(SheetCell()) }
                    grid[ref.r][ref.c] = cell
                }
            }
            // trailing empty rows and columns go
            while let l = grid.last, l.allSatisfy({ $0.v.isEmpty }) { grid.removeLast() }
            guard !grid.isEmpty else { continue }
            sd.cells = grid
            // widths from the file (in characters) when given
            sd.fitColumns()
            for col in ws.all("col") {
                guard let a = col.attr("min").flatMap(Int.init), let b = col.attr("max").flatMap(Int.init), let w = col.attr("width").flatMap(Double.init) else { continue }
                for c in (a - 1)..<min(b, sd.cols) where c >= 0 && c < sd.colW.count { sd.colW[c] = min(260, max(24, w * 6.5)) }
            }
            sd.header = grid.first.map { r in r.contains { $0.b == true } || r.allSatisfy { $0.num != true } } ?? true
            // formulas saved without their results (some apps don't store them): work them out here
            if sd.cells.contains(where: { $0.contains { $0.f != nil && $0.v.isEmpty } }) { sd.recalc() }
            out.append(sd)
        }
        return out
    }
    static func builtin(_ id: Int) -> String? {
        switch id {
        case 1: return "0"; case 2: return "0.00"; case 3: return "#,##0"; case 4: return "#,##0.00"
        case 9: return "0%"; case 10: return "0.00%"; case 14...22: return "date"
        case 5...8: return "$"
        default: return nil
        }
    }
    static func simplify(_ code: String?) -> String? {
        guard let c = code?.lowercased() else { return nil }
        if c == "date" || c.contains("yy") || c.contains("mm/") || c.contains("d/") || c.contains("dd") { return "date" }
        if c.contains("$") || c.contains("[$") { return "$" }
        if c.contains("%") { return c.contains(".00") ? "0.00%" : c.contains(".0") ? "0.0%" : "%" }
        if c.contains("#,##0.00") { return "#,##0.00" }
        if c.contains("#,##0") { return "#,##0" }
        if c.contains("0.00") { return "0.00" }
        if c == "0" { return "0" }
        return nil
    }
}

/// A spreadsheet formula: + − × ÷ ^, comparisons, cells (A1, $B$2), ranges (A1:C3), and the usual functions.
struct Formula {
    let src: [Character]
    var i = 0
    let cell: (Int, Int) -> Double
    let range: ((r: Int, c: Int), (r: Int, c: Int)) -> [Double]
    init(_ s: String, cell: @escaping (Int, Int) -> Double, range: @escaping ((r: Int, c: Int), (r: Int, c: Int)) -> [Double]) {
        src = Array(s.uppercased().replacingOccurrences(of: " ", with: "")); self.cell = cell; self.range = range
    }
    mutating func value() -> Double { let v = compare(); return i == src.count ? v : .nan }
    private mutating func peek() -> Character? { i < src.count ? src[i] : nil }
    private mutating func eat(_ c: Character) -> Bool { if peek() == c { i += 1; return true }; return false }
    private mutating func compare() -> Double {
        let a = add()
        for op in ["<=", ">=", "<>", "<", ">", "="] {
            let o = Array(op)
            if i + o.count <= src.count, Array(src[i..<i + o.count]) == o {
                i += o.count
                let b = add()
                switch op {
                case "<=": return a <= b ? 1 : 0; case ">=": return a >= b ? 1 : 0; case "<>": return a != b ? 1 : 0
                case "<": return a < b ? 1 : 0; case ">": return a > b ? 1 : 0; default: return a == b ? 1 : 0
                }
            }
        }
        return a
    }
    private mutating func add() -> Double {
        var v = mul()
        while true { if eat("+") { v += mul() } else if eat("-") { v -= mul() } else if eat("&") { _ = mul() } else { return v } }
    }
    private mutating func mul() -> Double {
        var v = pow()
        while true { if eat("*") { v *= pow() } else if eat("/") { let d = pow(); v = d == 0 ? .nan : v / d } else { return v } }
    }
    private mutating func pow() -> Double {
        let b = unary()
        if eat("^") { return Foundation.pow(b, pow()) }
        return b
    }
    private mutating func unary() -> Double {
        if eat("-") { return -unary() }
        if eat("+") { return unary() }
        var v = atom()
        if eat("%") { v /= 100 }
        return v
    }
    private mutating func args() -> [Double] {
        var out: [Double] = []
        guard eat("(") else { return [] }
        if eat(")") { return [] }
        repeat {
            // a range inside a function: all its numbers
            let save = i
            if let a = refHere(), eat(":"), let b = refHere() { out += range(a, b) }
            else { i = save; out.append(compare()) }
        } while eat(",") || eat(";")
        _ = eat(")")
        return out
    }
    private mutating func refHere() -> (r: Int, c: Int)? {
        let start = i
        while let c = peek(), c == "$" || c.isLetter { i += 1 }
        while let c = peek(), c == "$" || c.isNumber { i += 1 }
        if let r = SheetData.ref(String(src[start..<i])) { return r }
        i = start; return nil
    }
    private mutating func atom() -> Double {
        if eat("(") { let v = compare(); _ = eat(")"); return v }
        if let c = peek(), c.isNumber || c == "." {
            let s = i
            while let d = peek(), d.isNumber || d == "." || d == "E" { if d == "E" { i += 1; _ = eat("-") || eat("+") } else { i += 1 } }
            return Double(String(src[s..<i])) ?? .nan
        }
        // a function name or a cell
        let s = i
        while let c = peek(), c.isLetter || c == "." { i += 1 }
        let name = String(src[s..<i])
        if peek() == "(" {
            let save = i
            switch name {
            case "IF":
                // IF(cond, a, b): all three are worked out (no side effects here)
                let a = args()
                guard a.count >= 2 else { return .nan }
                return a[0] != 0 ? a[1] : (a.count > 2 ? a[2] : 0)
            default: break
            }
            i = save
            let a = args()
            switch name {
            case "SUM": return a.reduce(0, +)
            case "AVERAGE", "AVG", "MEAN": return a.isEmpty ? .nan : a.reduce(0, +) / Double(a.count)
            case "MIN": return a.min() ?? 0
            case "MAX": return a.max() ?? 0
            case "COUNT": return Double(a.count)
            case "PRODUCT": return a.reduce(1, *)
            case "ABS": return abs(a.first ?? .nan)
            case "SQRT": return (a.first ?? .nan).squareRoot()
            case "ROUND": let p = Foundation.pow(10, a.count > 1 ? a[1] : 0); return ((a.first ?? .nan) * p).rounded() / p
            case "ROUNDUP": let p = Foundation.pow(10, a.count > 1 ? a[1] : 0); return ((a.first ?? .nan) * p).rounded(.awayFromZero) / p
            case "ROUNDDOWN", "TRUNC": let p = Foundation.pow(10, a.count > 1 ? a[1] : 0); return ((a.first ?? .nan) * p).rounded(.towardZero) / p
            case "POWER": return a.count > 1 ? Foundation.pow(a[0], a[1]) : .nan
            case "MOD": return a.count > 1 && a[1] != 0 ? a[0].truncatingRemainder(dividingBy: a[1]) : .nan
            case "PI": return .pi
            case "SIN": return sin(a.first ?? .nan); case "COS": return cos(a.first ?? .nan); case "TAN": return tan(a.first ?? .nan)
            case "LN": return log(a.first ?? .nan); case "LOG10": return log10(a.first ?? .nan)
            case "LOG": return a.count > 1 ? log(a[0]) / log(a[1]) : log10(a.first ?? .nan)
            case "EXP": return exp(a.first ?? .nan)
            case "AND": return a.allSatisfy { $0 != 0 } ? 1 : 0
            case "OR": return a.contains { $0 != 0 } ? 1 : 0
            case "NOT": return (a.first ?? 0) == 0 ? 1 : 0
            case "MEDIAN":
                let s = a.sorted(); guard !s.isEmpty else { return .nan }
                return s.count % 2 == 1 ? s[s.count / 2] : (s[s.count / 2 - 1] + s[s.count / 2]) / 2
            case "STDEV", "STDEV.S":
                guard a.count > 1 else { return .nan }
                let m = a.reduce(0, +) / Double(a.count)
                return (a.map { ($0 - m) * ($0 - m) }.reduce(0, +) / Double(a.count - 1)).squareRoot()
            default: return .nan
            }
        }
        if name == "TRUE" { return 1 }
        if name == "FALSE" { return 0 }
        i = s
        if let r = refHere() { return cell(r.r, r.c) }
        return .nan
    }
}
