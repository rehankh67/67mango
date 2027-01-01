import SwiftUI
import UIKit

/// Colours and sizes taken from the prototype's CSS (:root tokens).
struct Palette {
    let dark: Bool
    var ink: Color { dark ? Color(hex: "#f5f5f7") : Color(hex: "#1d1d1f") }
    var mut: Color { dark ? Color(red: 235/255, green: 235/255, blue: 245/255, opacity: 0.58) : Color(red: 60/255, green: 60/255, blue: 67/255, opacity: 0.62) }
    var line: Color { dark ? Color.white.opacity(0.09) : Color.black.opacity(0.08) }
    var acc: Color { dark ? Color(hex: "#0a84ff") : Color(hex: "#007aff") }
    var accS: Color { dark ? Color(hex: "#0a84ff").opacity(0.2) : Color(hex: "#007aff").opacity(0.14) }
    var danger: Color { dark ? Color(hex: "#ff453a") : Color(hex: "#ff3b30") }
    var desk: Color { dark ? Color(hex: "#131316") : Color(hex: "#dfe1e6") }
    var field: Color { dark ? Color.white.opacity(0.07) : Color.black.opacity(0.05) }
}

private struct PaletteKey: EnvironmentKey { static let defaultValue = Palette(dark: true) }
extension EnvironmentValues {
    var pal: Palette { get { self[PaletteKey.self] } set { self[PaletteKey.self] = newValue } }
}

extension Color {
    init(hex: String) {
        let (r, g, b) = Hex.rgb(hex)
        self.init(red: Double(r) / 255, green: Double(g) / 255, blue: Double(b) / 255, opacity: Hex.alpha(hex))
    }
}

extension UIColor {
    convenience init(hex: String, alpha: CGFloat = 1) {
        let (r, g, b) = Hex.rgb(hex)
        self.init(red: CGFloat(r) / 255, green: CGFloat(g) / 255, blue: CGFloat(b) / 255, alpha: alpha * CGFloat(Hex.alpha(hex)))
    }
    var hexString: String {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        getRed(&r, green: &g, blue: &b, alpha: &a)
        return String(format: "#%02x%02x%02x", Int(round(max(0, min(1, r)) * 255)), Int(round(max(0, min(1, g)) * 255)), Int(round(max(0, min(1, b)) * 255)))
    }
}

enum Hex {
    static func rgb(_ h: String) -> (Int, Int, Int) {
        var s = h.trimmingCharacters(in: .whitespaces)
        if s.hasPrefix("#") { s.removeFirst() }
        if s.count == 3 { s = s.map { "\($0)\($0)" }.joined() }
        if s.count == 8 { s = String(s.prefix(6)) }        // #rrggbbaa: the last two are how see-through it is
        let n = Int(s, radix: 16) ?? 0
        return ((n >> 16) & 255, (n >> 8) & 255, n & 255)
    }
    /// 1 unless the colour carries its own see-through part (#rrggbbaa).
    static func alpha(_ h: String) -> Double {
        let s = h.trimmingCharacters(in: .whitespaces).drop { $0 == "#" }
        return s.count == 8 ? Double(Int(s.suffix(2), radix: 16) ?? 255) / 255 : 1
    }
    /// shade() from the prototype: a>0 mixes toward white, a<0 toward black.
    static func shade(_ h: String, _ a: Double) -> String {
        let (r, g, b) = rgb(h)
        let t: Double = a < 0 ? 0 : 255, p = abs(a)
        func m(_ c: Int) -> Int { Int((Double(c) + (t - Double(c)) * p).rounded()) }
        return String(format: "#%02x%02x%02x", m(r), m(g), m(b))
    }
    static func lum(_ h: String) -> Double {
        let (r, g, b) = rgb(h)
        return (0.299 * Double(r) + 0.587 * Double(g) + 0.114 * Double(b)) / 255
    }
}

/// The desk behind everything: near-black with two soft colour glows (the prototype's --wall).
/// The desk behind pages: a plain system background (no gradient), so glass shows the content, not a wash.
struct DeskBackground: View {
    @Environment(\.pal) private var pal
    var body: some View {
        (pal.dark ? Color(red: 0.11, green: 0.11, blue: 0.12) : Color(red: 0.93, green: 0.93, blue: 0.95)).ignoresSafeArea()
    }
}

/// Every floating bar, panel and chip goes through here: Liquid Glass, or (Settings → Simple look) a solid fill.
struct GlassBG<S: Shape>: ViewModifier {
    let shape: S
    var interactive = false
    @Environment(\.pal) private var pal
    @Environment(\.simpleUI) private var simple
    func body(content: Content) -> some View {
        if simple {
            // no glass at all: an opaque fill in the theme's colour and a hairline edge. Nothing behind it is
            // sampled or blurred, so it costs the iPad nothing while you write, and it never changes colour.
            content
                .background { shape.fill(UIK.solid(pal.dark)) }
                .overlay { shape.strokeBorderIfPossible(UIK.edge(pal.dark)) }
                .environment(\.colorScheme, pal.dark ? .dark : .light)
        } else {
            // interactive glass is left out: on older iPads (A12X, iPadOS 26.7) its touch effect updated off the main
            // thread and iOS stopped the app (TestFlight crash, Dec 8).
            // Glass takes its light or dark look from what's behind it: over a white page it went light even in dark
            // mode (iPadOS 26), and a bar half over the page and half over the dark margin looked half black. A
            // nearly solid backing in the theme's colour means it only ever sees that colour: dark stays dark.
            content.glassEffect(.regular, in: shape)
                .background { shape.fill(UIK.solid(pal.dark).opacity(0.88)) }
                .environment(\.colorScheme, pal.dark ? .dark : .light)
        }
    }
}

extension Shape {
    /// A hairline just inside the edge (a plain stroke would straddle it and be half cut off by clipping).
    func strokeBorderIfPossible(_ c: Color) -> some View { self.stroke(c, lineWidth: 1).padding(0.5) }
}

private struct SimpleUIKey: EnvironmentKey { static let defaultValue = false }
extension EnvironmentValues {
    var simpleUI: Bool { get { self[SimpleUIKey.self] } set { self[SimpleUIKey.self] = newValue } }
}

/// The glass buttons, or plain bordered ones with Simple look.
struct AppButton: ViewModifier {
    var prominent = false
    var circle = false
    @Environment(\.simpleUI) private var simple
    @Environment(\.pal) private var pal
    func body(content: Content) -> some View {
        if simple {
            // the same colours as the bars and panels (a .bordered button is a see-through grey that never matched them)
            if prominent { content.buttonStyle(.borderedProminent).round(circle) }
            else { content.buttonStyle(SolidButton(circle: circle, dark: pal.dark)).environment(\.colorScheme, pal.dark ? .dark : .light) }
        } else if prominent {
            content.buttonStyle(.glassProminent).round(circle)
        } else {
            // round glass buttons float over the page (tab bar, library): the same steady backing as the bars, so
            // they don't turn light over a white page
            content.buttonStyle(.glass).round(circle)
                .background { if circle { Circle().fill(UIK.solid(pal.dark).opacity(0.88)) } }
                .environment(\.colorScheme, pal.dark ? .dark : .light)
        }
    }
}
private extension View {
    @ViewBuilder func round(_ on: Bool) -> some View { if on { self.buttonBorderShape(.circle) } else { self } }
}

/// Simple look's plain button: the bars' solid colour and hairline, the size of a standard button.
struct SolidButton: ButtonStyle {
    var circle = false
    var dark = false
    func makeBody(configuration c: Configuration) -> some View {
        c.label
            .padding(.horizontal, circle ? 9 : 14).padding(.vertical, circle ? 9 : 7)
            .background { if circle { Circle().fill(UIK.solid(dark)) } else { Capsule().fill(UIK.solid(dark)) } }
            .overlay { if circle { Circle().strokeBorderIfPossible(UIK.edge(dark)) } else { Capsule().strokeBorderIfPossible(UIK.edge(dark)) } }
            .opacity(c.isPressed ? 0.6 : 1)
            .contentShape(Rectangle())
    }
}

/// Popovers follow Simple look too: solid, in the same colour as the bars, in the app's light or dark.
struct PopSurface: ViewModifier {
    @Environment(\.simpleUI) private var simple
    @Environment(\.pal) private var pal
    func body(content: Content) -> some View {
        // popovers always follow the app's dark or light setting (not the iPad's); Simple look makes them solid like the bars
        if simple { content.presentationBackground(UIK.solid(pal.dark)).environment(\.colorScheme, pal.dark ? .dark : .light) }
        else { content.environment(\.colorScheme, pal.dark ? .dark : .light) }
    }
}
extension View { func popSurface() -> some View { modifier(PopSurface()) } }

/// One set of measurements for every floating element, so bars, panels and fields match everywhere.
enum UIK {
    /// Simple look's one fill: the colour the glass shows (its backing), so both looks match.
    static func solid(_ dark: Bool) -> Color { dark ? Color(white: 0.1) : Color.white }
    static func edge(_ dark: Bool) -> Color { dark ? Color.white.opacity(0.1) : Color.black.opacity(0.08) }
    static var bar: CGFloat { ToolState.cell / 2 - 2 }      // toolbars on the screen grid: half their width (25), so one-column bars have round ends
    static let panel: CGFloat = 24    // panels and cards (AI & index box, side window, explorer, comments, equation panel)
    static let field: CGFloat = 12    // fields, chips and bubbles inside panels
}

/// The one fill for fields, chips and bubbles inside glass (never glass on glass).
struct FieldBG: ViewModifier {
    var capsule = false
    func body(content: Content) -> some View {
        if capsule { content.background(.fill.tertiary, in: Capsule()) }
        else { content.background(.fill.tertiary, in: RoundedRectangle(cornerRadius: UIK.field, style: .continuous)) }
    }
}
/// A quiet button inside a glass panel: plain text on the field colour. (The system's tinted one is blue on blue-grey there.)
struct PanelButton: ButtonStyle {
    @Environment(\.isEnabled) private var enabled
    func makeBody(configuration c: Configuration) -> some View {
        c.label.lineLimit(1).foregroundStyle(c.role == .destructive ? Color.red : Color.primary).padding(.horizontal, 14).frame(minHeight: 36)
            .background(.fill.tertiary, in: Capsule()).opacity(enabled ? c.isPressed ? 0.6 : 1 : 0.4).contentShape(Capsule())
    }
}
extension ButtonStyle where Self == PanelButton { static var panel: PanelButton { PanelButton() } }

extension View {
    func fieldBG(capsule: Bool = false) -> some View { modifier(FieldBG(capsule: capsule)) }
}

/// The same standard glass for the few UIKit pieces on the page (AI keep/remove chips, New page).
enum UIGlass {
    @MainActor static func make() -> UIVisualEffect? { Power.simpleUI ? nil : UIGlassEffect() }
    /// Glass (optionally tinted), or with Simple look a solid fill in the theme's colour. Safe to call every layout.
    @MainActor static func style(_ v: UIVisualEffectView, tint: UIColor? = nil) {
        if Power.simpleUI {
            if v.effect != nil { v.effect = nil }
            let dark = Settings.shared.dark
            v.contentView.backgroundColor = tint ?? (dark ? UIColor(white: 0.1, alpha: 1) : .white)
        } else {
            let wantTint = tint
            if let g = v.effect as? UIGlassEffect, g.tintColor == wantTint { return }
            let g = UIGlassEffect(); g.tintColor = wantTint
            v.effect = g; v.contentView.backgroundColor = nil
        }
    }
}

extension View {
    func glass<S: Shape>(_ shape: S, interactive: Bool = false) -> some View { modifier(GlassBG(shape: shape, interactive: interactive)) }
    /// Glass in any shape (the old direct `.glassEffect(.regular, in:)`), following Simple look.
    func surface<S: Shape>(in shape: S) -> some View { modifier(GlassBG(shape: shape)) }
    func appButton(prominent: Bool = false, circle: Bool = false) -> some View { modifier(AppButton(prominent: prominent, circle: circle)) }
    func glassRect(_ r: CGFloat, interactive: Bool = false) -> some View { modifier(GlassBG(shape: RoundedRectangle(cornerRadius: r, style: .continuous), interactive: interactive)) }
}

/// Icons. SF Symbols that match the prototype's line icons.
enum Icon {
    static func sf(_ name: String) -> String {
        switch name {
        case "library": return "square.grid.2x2"
        case "folder": return "folder"
        case "group": return "paperclip"
        case "notebook": return "doc.text"
        case "pdf": return "doc.richtext"
        case "link": return "link"
        case "search": return "magnifyingglass"
        case "gear": return "gearshape"
        case "plus": return "plus"
        case "close": return "xmark"
        case "more": return "ellipsis"
        case "pen": return "pencil"
        case "pencil": return "pencil.and.outline"
        case "hl": return "highlighter"
        case "marker": return "paintbrush.pointed"
        case "tape": return "bandage"
        case "laser": return "laser.burst"
        case "eraser": return "eraser"
        case "lasso": return "lasso"
        case "review": return "hand.point.up.left"
        case "image": return "photo"
        case "sliders": return "slider.horizontal.3"
        case "undo": return "arrow.uturn.backward"
        case "redo": return "arrow.uturn.forward"
        case "spark": return "sparkles"
        case "trash": return "trash"
        case "copy": return "doc.on.doc"
        case "paste": return "doc.on.clipboard"
        case "share": return "square.and.arrow.up"
        case "print": return "printer"
        case "export": return "arrow.down.doc"
        case "rename": return "pencil.line"
        case "move": return "folder.badge.plus"
        case "dup": return "plus.square.on.square"
        case "paper": return "doc.plaintext"
        case "bookmark": return "bookmark"
        case "index": return "list.bullet.indent"
        case "history": return "clock.arrow.circlepath"
        case "clip": return "list.clipboard"
        case "cols": return "rectangle.split.2x1"
        case "palette": return "paintpalette"
        case "chev": return "chevron.down"
        case "check": return "checkmark"
        case "comment": return "text.bubble"
        case "save": return "square.and.arrow.down"
        case "text": return "textformat"
        // folder symbols
        case "book": return "book.closed"
        case "flask": return "flask"
        case "bolt": return "bolt"
        case "atom": return "atom"
        case "fx": return "function"
        case "sigma": return "sum"
        case "ruler": return "ruler"
        case "code": return "chevron.left.forwardslash.chevron.right"
        case "calc": return "plus.forwardslash.minus"
        case "globe": return "globe.americas"
        case "plane": return "airplane"
        case "star": return "star"
        case "heart": return "heart"
        case "music": return "music.note"
        default: return name
        }
    }
}

/// Small icon used across the app. The text tool uses a plain "T" like the prototype.
struct Ic: View {
    let name: String
    var size: CGFloat = 21
    var weight: Font.Weight = .regular
    var body: some View {
        if name == "text" {
            Text("T").font(.system(size: size * 1.05, weight: .light)).frame(width: size + 2, height: size + 2)
        } else {
            Image(systemName: Icon.sf(name)).font(.system(size: size * 0.86, weight: weight)).frame(width: size + 2, height: size + 2)
        }
    }
}

enum Folder {
    static let colors: [(String, String)] = [("blue", "#3d8eef"), ("red", "#ff5a4f"), ("orange", "#ff9f0a"), ("yellow", "#f5c400"), ("green", "#30c85e"), ("teal", "#36c3dd"), ("indigo", "#5e5ce6"), ("purple", "#bf5af2"), ("pink", "#ff6ba8"), ("gray", "#8e8e93")]
    static func hex(_ key: String?) -> String { key?.hasPrefix("#") == true ? key! : colors.first { $0.0 == key }?.1 ?? "#3d8eef" }
    static let symbols = ["none", "book", "books.vertical", "graduationcap", "pencil.and.ruler", "flask", "testtube.2", "atom", "fx", "sigma", "x.squareroot", "percent",
                          "calc", "chart.xyaxis.line", "chart.bar", "ruler", "cube", "gear", "gearshape.2", "wrench.and.screwdriver", "hammer", "bolt", "cpu", "memorychip",
                          "antenna.radiowaves.left.and.right", "waveform", "code", "brain.head.profile", "lightbulb", "globe", "map", "building.columns", "plane", "car",
                          "bicycle", "figure.run", "leaf", "tree", "mountain.2", "drop", "flame", "snowflake", "sun.max", "moon", "cloud", "pawprint", "bird", "fish",
                          "paintpalette", "camera", "film", "music", "gamecontroller", "theatermasks", "briefcase", "dollarsign", "calendar", "house", "person.2",
                          "flag", "bookmark", "star", "heart", "sparkles"]
}

enum Ink {
    static let PW: CGFloat = 800
    static let PH: CGFloat = 1035
    /// One-tap colours in the brush panel.
    static let quick = ["#1d1d1f", "#5c5c5a", "#2f7ff0", "#e5322d", "#3cb54a", "#f2801f", "#9b5de5", "#e8508f"]
    static let penColors = ["#e5322d", "#f2801f", "#f2c12e", "#3cb54a", "#2bb3c6", "#2f7ff0", "#9b5de5", "#e8508f", "#8c1d18", "#94481a", "#8a6a0c", "#1c6b33", "#155e6b", "#1d3f8f", "#5a2d91", "#8c2457", "#ffffff", "#d9d9d6", "#a3a3a0", "#5c5c5a", "#1d1d1f", "#9cc8ff", "#ffc2e0", "#fff3a8", "#bfe8c4", "#a6d4ff", "#d9c2ff", "#ffb8a8", "#ffd8a8", "#b8f0ee", "#e6f0a3", "#cfd4ff"]
    static let hlColors = ["#ffd60a", "#ffb84d", "#ff7fc4", "#c9a3ff", "#7fd4ff", "#5ee07a", "#ff9e8f", "#f5f08a", "#ffd0e6", "#cde7ff", "#d8f5c2", "#ffe3c2"]
    static let builtInPapers: [(String, String)] = [("eng", "Engineering"), ("grid", "Grid"), ("lined", "Lined"), ("dots", "Dots"), ("blank", "Blank"),
                                                    ("college", "College"), ("small", "Small grid"), ("graph", "Graph"), ("cornell", "Cornell"),
                                                    ("iso", "Isometric"), ("music", "Music"), ("legal", "Legal pad")]
    /// Built-in papers, then your own backgrounds.
    @MainActor static var papers: [(String, String)] { builtInPapers + Backgrounds.list().map { ("bg:" + $0, "Custom") } }
}
