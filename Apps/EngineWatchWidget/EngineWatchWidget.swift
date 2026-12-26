import SwiftUI
import WidgetKit

struct EngineWatchEntry: TimelineEntry {
    let date: Date
    let state: WatchDisplay
}

struct EngineWatchProvider: TimelineProvider {
    func placeholder(in context: Context) -> EngineWatchEntry { .init(date: Date(), state: .init()) }
    func getSnapshot(in context: Context, completion: @escaping (EngineWatchEntry) -> Void) {
        completion(context.isPreview ? placeholder(in: context) : .init(date: Date(), state: WatchDisplayCache.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<EngineWatchEntry>) -> Void) {
        let state = WatchDisplayCache.read()
        let now = Date()
        var entries = [EngineWatchEntry(date: now, state: state)]
        if state.validUntil > now { entries.append(.init(date: state.validUntil, state: state)) }
        completion(Timeline(entries: entries, policy: .never))
    }
}

@main
struct EngineWatchWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "EngineWatchDisplay", provider: EngineWatchProvider()) { entry in
            WatchFace(entry: entry).containerBackground(.fill.tertiary, for: .widget)
        }
        .configurationDisplayName("Go Bull Smart Engine")
        .description("Последнее состояние соединения iPhone.")
        .supportedFamilies([.accessoryCircular, .accessoryInline, .accessoryRectangular, .accessoryCorner])
    }
}

private struct WatchFace: View {
    @Environment(\.widgetFamily) private var family
    let entry: EngineWatchEntry
    private var phase: WatchDisplay.Phase { entry.state.status(at: entry.date) }
    private var symbol: String { phase == .unknown ? "clock" : phase.active ? "bolt.fill" : "power" }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text("Go Bull · \(phase.title)")
        case .accessoryCorner:
            Image(systemName: symbol).widgetAccentable().widgetLabel { Text(verbatim: phase.title) }
        case .accessoryCircular:
            ZStack {
                AccessoryWidgetBackground()
                Image(systemName: symbol).font(.title3).widgetAccentable()
            }.accessibilityLabel(Text(verbatim: phase.title))
        default:
            HStack {
                Image(systemName: symbol).font(.title2).foregroundStyle(.orange).widgetAccentable()
                VStack(alignment: .leading) {
                    Text("Go Bull").font(.caption)
                    Text(verbatim: phase.title).font(.headline).lineLimit(1).minimumScaleFactor(0.7)
                    if phase == .connected, let start = entry.state.start {
                        Text(start, style: .timer).font(.caption.monospacedDigit()).privacySensitive()
                    } else if entry.state.updated != .distantPast {
                        Text(entry.state.updated, style: .time).font(.caption)
                    }
                }
            }
        }
    }
}
