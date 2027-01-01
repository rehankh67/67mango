import UIKit

/// Turns a text box into styled text (for drawing and editing) and back.
/// Paragraphs that start with tabs are indented; "•\t" after the tabs makes a bullet with a hanging indent.
enum TextStyle {
    static let kB = NSAttributedString.Key("snB"), kI = NSAttributedString.Key("snI")
    static let kU = NSAttributedString.Key("snU"), kC = NSAttributedString.Key("snC")
    static let bullet = "•\t"
    static let indentStep: CGFloat = 24
    static let defColor = "#1d1d1f"

    static let fonts: [(String, String)] = [("system", "System"), ("serif", "New York"), ("rounded", "Rounded"), ("mono", "Monospaced"),
                                            ("Avenir Next", "Avenir Next"), ("Georgia", "Georgia"), ("Futura", "Futura"),
                                            ("Noteworthy", "Noteworthy"), ("Marker Felt", "Marker Felt"), ("Chalkboard SE", "Chalkboard")]
    static func fontName(_ f: String?) -> String { fonts.first { $0.0 == (f ?? "system") }?.1 ?? "System" }

    private static let cache = NSCache<NSString, UIFont>()
    static func font(_ family: String?, _ size: CGFloat, bold: Bool, italic: Bool) -> UIFont {
        let size = max(1, size), fam = family ?? "system"
        let key = "\(fam)|\(Int(size * 10))|\(bold)|\(italic)" as NSString
        if let f = cache.object(forKey: key) { return f }
        var f: UIFont
        switch fam {
        case "system", "serif", "rounded", "mono":
            f = .systemFont(ofSize: size, weight: bold ? .bold : .regular)
            let design: UIFontDescriptor.SystemDesign? = fam == "serif" ? .serif : fam == "rounded" ? .rounded : fam == "mono" ? .monospaced : nil
            if let design, let d = f.fontDescriptor.withDesign(design) { f = UIFont(descriptor: d, size: size) }
        default:
            f = UIFont(name: fam, size: size) ?? .systemFont(ofSize: size)
            if bold, let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.traitBold)) { f = UIFont(descriptor: d, size: size) }
        }
        if italic {
            if let d = f.fontDescriptor.withSymbolicTraits(f.fontDescriptor.symbolicTraits.union(.traitItalic)) { f = UIFont(descriptor: d, size: size) }
        }
        cache.setObject(f, forKey: key)
        return f
    }

    /// The box's text with every style applied, at `k` screen points per page unit.
    static func attributed(_ o: PageObject, scale k: CGFloat = 1) -> NSMutableAttributedString {
        let a = NSMutableAttributedString(string: o.text ?? "")
        let full = NSRange(location: 0, length: a.length)
        if a.length > 0 {
            a.addAttributes([kB: o.bold == true, kI: o.italic == true, kU: o.underline == true, kC: o.color ?? defColor], range: full)
            for r in o.runs ?? [] {
                let rg = NSRange(location: r.loc, length: r.len)
                guard r.loc >= 0, r.len > 0, NSMaxRange(rg) <= a.length else { continue }
                if let v = r.b { a.addAttribute(kB, value: v, range: rg) }
                if let v = r.i { a.addAttribute(kI, value: v, range: rg) }
                if let v = r.u { a.addAttribute(kU, value: v, range: rg) }
                if let v = r.c { a.addAttribute(kC, value: v, range: rg) }
            }
        }
        restyle(a, o, k)
        return a
    }

    /// The attributes a newly typed character gets, from the style keys.
    static func typing(_ keys: [NSAttributedString.Key: Any], _ o: PageObject, _ k: CGFloat) -> [NSAttributedString.Key: Any] {
        let b = keys[kB] as? Bool ?? (o.bold == true), i = keys[kI] as? Bool ?? (o.italic == true)
        let u = keys[kU] as? Bool ?? (o.underline == true), c = keys[kC] as? String ?? (o.color ?? defColor)
        var t: [NSAttributedString.Key: Any] = [kB: b, kI: i, kU: u, kC: c,
                                                .font: font(o.font, CGFloat(o.size ?? 18) * k, bold: b, italic: i),
                                                .foregroundColor: UIColor(hex: c), .underlineStyle: u ? NSUnderlineStyle.single.rawValue : 0]
        if let ps = keys[.paragraphStyle] { t[.paragraphStyle] = ps } else { t[.paragraphStyle] = para(o, k, tabs: 0, bulleted: false) }
        return t
    }

    /// Re-derives fonts, colours, underline and paragraph layout from the style keys.
    static func restyle(_ a: NSMutableAttributedString, _ o: PageObject, _ k: CGFloat) {
        let full = NSRange(location: 0, length: a.length)
        guard a.length > 0 else { return }
        let size = CGFloat(o.size ?? 18) * k
        a.beginEditing()
        a.enumerateAttributes(in: full) { at, r, _ in
            let b = at[kB] as? Bool ?? (o.bold == true), i = at[kI] as? Bool ?? (o.italic == true)
            let u = at[kU] as? Bool ?? (o.underline == true), c = at[kC] as? String ?? (o.color ?? defColor)
            a.addAttributes([kB: b, kI: i, kU: u, kC: c, .font: font(o.font, size, bold: b, italic: i),
                             .foregroundColor: UIColor(hex: c), .underlineStyle: u ? NSUnderlineStyle.single.rawValue : 0], range: r)
        }
        let ns = a.string as NSString
        ns.enumerateSubstrings(in: full, options: [.byParagraphs, .substringNotRequired]) { _, _, enc, _ in
            let (tabs, bul) = prefix(ns, at: enc.location)
            a.addAttribute(.paragraphStyle, value: para(o, k, tabs: tabs, bulleted: bul), range: enc)
        }
        a.endEditing()
    }

    static func para(_ o: PageObject, _ k: CGFloat, tabs: Int, bulleted: Bool) -> NSParagraphStyle {
        let ps = NSMutableParagraphStyle()
        ps.lineHeightMultiple = 1.1
        ps.alignment = o.align == "center" ? .center : o.align == "right" ? .right : .left
        let step = indentStep * k
        ps.tabStops = (1...16).map { NSTextTab(textAlignment: .left, location: CGFloat($0) * step) }
        ps.defaultTabInterval = step
        ps.headIndent = CGFloat(tabs + (bulleted ? 1 : 0)) * step
        return ps
    }

    /// Leading tabs, and whether a bullet follows them, for the paragraph starting at `loc`.
    static func prefix(_ ns: NSString, at loc: Int) -> (Int, Bool) {
        var i = loc, tabs = 0
        while i < ns.length, ns.character(at: i) == 9 { tabs += 1; i += 1 }
        let bul = i + 1 < ns.length && ns.substring(with: NSRange(location: i, length: 2)) == bullet
        return (tabs, bul)
    }

    /// The marker a line starts with (its tabs, then a bullet, a dash or a number), and what the next line of the same
    /// list starts with. Nil for an ordinary line.
    static func list(_ line: String) -> (marker: String, next: String)? {
        let tabs = String(line.prefix { $0 == "\t" }), rest = line.dropFirst(tabs.count)
        if rest.hasPrefix(bullet) { return (tabs + bullet, tabs + bullet) }
        if let m = rest.prefixMatch(of: #/[-–*][ \t]/#) { return ("\(tabs)\(m.output)", "\(tabs)\(m.output)") }
        if let m = rest.prefixMatch(of: #/(\d{1,3})([.)])([ \t])/#), let n = Int(m.output.1) {
            return ("\(tabs)\(m.output.0)", "\(tabs)\(n + 1)\(m.output.2)\(m.output.3)")
        }
        return tabs.isEmpty ? nil : (tabs, tabs)
    }

    /// Parts of the text styled differently from the box.
    static func runs(_ a: NSAttributedString, base o: PageObject) -> [TextRun]? {
        var out: [TextRun] = []
        a.enumerateAttributes(in: NSRange(location: 0, length: a.length)) { at, r, _ in
            var run = TextRun(loc: r.location, len: r.length)
            if let b = at[kB] as? Bool, b != (o.bold == true) { run.b = b }
            if let v = at[kI] as? Bool, v != (o.italic == true) { run.i = v }
            if let v = at[kU] as? Bool, v != (o.underline == true) { run.u = v }
            if let v = at[kC] as? String, v.lowercased() != (o.color ?? defColor).lowercased() { run.c = v }
            guard run.b != nil || run.i != nil || run.u != nil || run.c != nil else { return }
            if var last = out.last, last.loc + last.len == run.loc, last.b == run.b, last.i == run.i, last.u == run.u, last.c == run.c {
                last.len += run.len; out[out.count - 1] = last
            } else { out.append(run) }
        }
        return out.isEmpty ? nil : out
    }

    /// Height of the box's text at its width, in page units.
    static func height(_ o: PageObject) -> Double {
        // a sticky note: its text inside the margin, and never shorter than a little card
        if o.fill != nil {
            let p = o.pad ?? 0
            var t = o; t.fill = nil; t.pad = nil; t.w = max(1, o.w - p * 2)
            return max(o.w * 0.62, height(t) + p * 2)
        }
        var m = o; if (m.text ?? "").isEmpty { m.text = " " }
        let r = attributed(m).boundingRect(with: CGSize(width: max(1, m.w), height: 100_000), options: [.usesLineFragmentOrigin], context: nil)
        return Double(ceil(r.height)) + 4
    }
    /// Width the text wants on one line (longest paragraph), in page units.
    static func naturalWidth(_ o: PageObject) -> Double {
        var m = o; if (m.text ?? "").isEmpty { m.text = "M" }
        let r = attributed(m).boundingRect(with: CGSize(width: 100_000, height: 100_000), options: [.usesLineFragmentOrigin], context: nil)
        return Double(ceil(r.width)) + 6
    }
}
