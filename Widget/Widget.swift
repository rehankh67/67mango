import WidgetKit
import SwiftUI

/// Home Screen widget: straight into a new note, a recording or a whiteboard. It only opens the app (no notes are read here).
@main
struct SuperiorNotesWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "new", provider: Always()) { _ in QuickView() }
            .configurationDisplayName("New note")
            .description("Start writing in one tap.")
            .supportedFamilies([.systemSmall, .systemMedium])
    }
}
struct Always: TimelineProvider {
    struct Entry: TimelineEntry { let date: Date }
    func placeholder(in: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in: Context, completion: @escaping (Entry) -> Void) { completion(Entry(date: .now)) }
    func getTimeline(in: Context, completion: @escaping (Timeline<Entry>) -> Void) { completion(Timeline(entries: [Entry(date: .now)], policy: .never)) }
}
struct QuickView: View {
    @Environment(\.widgetFamily) var family
    var body: some View {
        Group {
            if family == .systemSmall {
                VStack(alignment: .leading, spacing: 8) {
                    Image(systemName: "square.and.pencil").font(.system(size: 34, weight: .semibold)).foregroundStyle(.tint)
                    Spacer()
                    Text("New note").font(.headline)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
                .widgetURL(URL(string: "superiornotes://new")!)
            } else {
                HStack(spacing: 10) {
                    tile("New note", "square.and.pencil", "new")
                    tile("Record", "mic", "record")
                    tile("Whiteboard", "rectangle.on.rectangle.angled", "board")
                }
            }
        }
        .containerBackground(for: .widget) { Color(.systemBackground) }
    }
    func tile(_ t: String, _ s: String, _ u: String) -> some View {
        Link(destination: URL(string: "superiornotes://\(u)")!) {
            VStack(spacing: 10) { Image(systemName: s).font(.system(size: 26, weight: .semibold)).foregroundStyle(.tint); Text(t).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8) }
                .frame(maxWidth: .infinity, maxHeight: .infinity).background(.fill.tertiary, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
        }
    }
}
