import SwiftUI

/// Formatting bar over the text box being typed in.
struct TextBar: View {
    @ObservedObject var ed: EditorController
    var room: CGFloat = 2000            // how wide the page's screen is: two rows when one won't fit
    @EnvironmentObject var set: Settings
    @Environment(\.pal) var pal
    @State private var colors = false

    var body: some View {
        let d = ed.textDraft ?? PageObject(kind: "text"), u = ed.textEditing.map { ed.unit($0.page) } ?? 1      // (sizes as they look on a normal page)
        GlassEffectContainer(spacing: 6) {
            VStack(alignment: .leading, spacing: 6) {
                let rows = room < 900 ? AnyLayout(VStackLayout(alignment: .leading, spacing: 6)) : AnyLayout(HStackLayout(spacing: 6))
                rows {
                  HStack(spacing: 6) {
                    HStack(spacing: 0) {
                        Menu {
                            ForEach(TextStyle.fonts, id: \.0) { k, l in
                                Button { ed.canvas?.textSet { $0.font = k == "system" ? nil : k }; set.t.text.font = k } label: {
                                    if (d.font ?? "system") == k { Label(l, systemImage: "checkmark") } else { Text(l) }
                                }
                            }
                        } label: {
                            Text(TextStyle.fontName(d.font)).font(.subheadline.weight(.semibold)).lineLimit(1)
                                .foregroundStyle(Color.primary).frame(width: 96, height: 44).contentShape(Rectangle())
                        }
                        .accessibilityLabel("Font")
                        sep
                        icon("minus") { ed.canvas?.textSet { $0.size = max(8, ($0.size ?? 18 / u) * u - 1) / u } }.accessibilityLabel("Smaller")
                        Text("\(Int(((d.size ?? 18 / u) * u).rounded()))").font(.subheadline.monospacedDigit().weight(.semibold)).foregroundStyle(Color.primary).frame(width: 26)
                        icon("plus") { ed.canvas?.textSet { $0.size = min(96, ($0.size ?? 18 / u) * u + 1) / u } }.accessibilityLabel("Larger")
                    }
                    .padding(.horizontal, 4).surface(in: Capsule())

                    HStack(spacing: 0) {
                        Button { colors.toggle() } label: {
                            Circle().fill(Color(hex: d.color ?? TextStyle.defColor)).frame(width: 22, height: 22)
                                .overlay(Circle().stroke(.white.opacity(0.7), lineWidth: 1.5)).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.buttonStyle(.plain).accessibilityLabel("Colour")
                        icon("bold", on: d.bold == true) { ed.canvas?.textToggle("b") }.accessibilityLabel("Bold")
                        icon("italic", on: d.italic == true) { ed.canvas?.textToggle("i") }.accessibilityLabel("Italic")
                        icon("underline", on: d.underline == true) { ed.canvas?.textToggle("u") }.accessibilityLabel("Underline")
                    }
                    .padding(.horizontal, 4).surface(in: Capsule())

                  }
                  HStack(spacing: 6) {
                    HStack(spacing: 0) {
                        Menu {
                            ForEach([("left", "Left", "text.alignleft"), ("center", "Centre", "text.aligncenter"), ("right", "Right", "text.alignright")], id: \.0) { k, l, ic in
                                Button(l, systemImage: ic) { ed.canvas?.textSet { $0.align = k == "left" ? nil : k } }
                            }
                        } label: {
                            Image(systemName: d.align == "center" ? "text.aligncenter" : d.align == "right" ? "text.alignright" : "text.alignleft")
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.primary).frame(width: 44, height: 44).contentShape(Rectangle())
                        }.accessibilityLabel("Alignment")
                        icon("decrease.indent") { ed.canvas?.textParagraphs(indent: -1) }.accessibilityLabel("Outdent")
                        icon("increase.indent") { ed.canvas?.textParagraphs(indent: 1) }.accessibilityLabel("Indent")
                        icon("list.bullet") { ed.canvas?.textParagraphs(bullets: true) }.accessibilityLabel("Bullets")
                        icon("grid", on: set.t.text.grid) { set.t.text.grid.toggle() }.accessibilityLabel("Snap to grid")
                    }
                    .padding(.horizontal, 4).surface(in: Capsule())

                    Button { ed.canvas?.textDone() } label: {
                        Image(systemName: "checkmark").font(.system(size: 16, weight: .bold)).frame(width: 44, height: 44)
                    }
                    .appButton(prominent: true, circle: true).accessibilityLabel("Done")
                  }
                }
                if colors {
                    HStack(spacing: 2) {
                        ForEach(Array((Ink.penColors.prefix(8) + ["#1d1d1f", "#5c5c5a", "#ffffff"] + set.t.cpen.suffix(5)).enumerated()), id: \.offset) { _, c in
                            Button { ed.canvas?.textColor(c); colors = false } label: {
                                Swatch(hex: c, on: c.lowercased() == (d.color ?? "").lowercased(), size: 22).frame(width: 34, height: 40)
                            }.buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 8)
                    .surface(in: Capsule())
                }
            }
        }
    }
    var sep: some View { Divider().frame(height: 22) }
    func icon(_ sf: String, on: Bool = false, _ a: @escaping () -> Void) -> some View {
        Button(action: a) {
            Image(systemName: sf).font(.system(size: 16, weight: .semibold))
                .foregroundStyle(on ? Color.accentColor : Color.primary)
                .frame(width: 44, height: 44).contentShape(Rectangle())
        }.buttonStyle(.plain)
    }
}
