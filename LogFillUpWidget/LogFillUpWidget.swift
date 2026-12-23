import SwiftUI
import WidgetKit

private struct Entry: TimelineEntry {
    let date: Date
    var draft: WidgetDraft? = nil
}

private struct Provider: TimelineProvider {
    func placeholder(in context: Context) -> Entry { Entry(date: .now) }
    func getSnapshot(in context: Context, completion: @escaping (Entry) -> Void) {
        completion(Entry(date: .now, draft: WidgetDraft.load()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<Entry>) -> Void) {
        completion(Timeline(entries: [Entry(date: .now, draft: WidgetDraft.load())], policy: .never))
    }
}

private struct ShortcutView: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.redactionReasons) private var redactionReasons

    let draft: WidgetDraft?
    private var title: String { draft == nil ? "Log Fill-Up" : "Resume Fill-Up" }
    private var symbol: String { draft == nil ? "fuelpump.fill" : "arrow.uturn.forward.circle.fill" }
    private var accessibleDetail: String? {
        redactionReasons.contains(.privacy) ? nil : draft?.detail
    }

    var body: some View {
        Group {
            switch family {
            case .accessoryCircular:
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: symbol).font(.title3)
                }
            case .accessoryRectangular:
                VStack(alignment: .leading) {
                    Label(title, systemImage: symbol).font(.headline)
                    if let draft { Text(draft.detail).font(.caption).privacySensitive() }
                }
            default:
                VStack(alignment: .leading) {
                    Image(systemName: symbol)
                        .font(.largeTitle)
                        .foregroundStyle(.teal)
                    Spacer()
                    Text(title).font(.headline)
                    if let draft { Text(draft.detail).font(.caption).privacySensitive() }
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            }
        }
        .accessibilityElement(children: .combine)
        .accessibilityLabel([title, accessibleDetail].compactMap { $0 }.joined(separator: ", "))
        .containerBackground(.background, for: .widget)
        .widgetURL(WidgetDraft.url(for: draft))
    }
}

@main
struct LogFillUpWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetDraft.kind, provider: Provider()) { entry in ShortcutView(draft: entry.draft) }
            .configurationDisplayName("Log Fill-Up")
            .description("Start a fill-up or resume your mileage draft.")
            .supportedFamilies([.systemSmall, .accessoryCircular, .accessoryRectangular])
    }
}
