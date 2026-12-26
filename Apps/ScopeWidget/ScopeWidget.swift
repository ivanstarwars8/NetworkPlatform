import SwiftUI
import WidgetKit

struct ScopeEntry: TimelineEntry {
    let date = Date()
    let tools: Bool
}

struct ScopeProvider: TimelineProvider {
    func placeholder(in context: Context) -> ScopeEntry { ScopeEntry(tools: true) }
    func getSnapshot(in context: Context, completion: @escaping (ScopeEntry) -> Void) {
        completion(ScopeEntry(tools: ScopeWidgetPreference.read()))
    }
    func getTimeline(in context: Context, completion: @escaping (Timeline<ScopeEntry>) -> Void) {
        completion(Timeline(entries: [ScopeEntry(tools: ScopeWidgetPreference.read())], policy: .never))
    }
}

@main
struct ScopeWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: "ScopeShortcuts", provider: ScopeProvider()) { entry in
            VStack(alignment: .leading) {
                Text("GO BULL Scope").font(.title2.weight(.light))
                HStack(spacing: 6) {
                    tile("Главная", "power", "home", .teal)
                    tile("Профили", "square.stack.3d.up", "profiles", .blue)
                    if entry.tools { tile("Проверки", "scope", "tools", .indigo) }
                }
            }
            .containerBackground(for: .widget) { Color.black }
            .foregroundStyle(.white)
        }
        .configurationDisplayName("GO BULL Scope")
        .description("Переход к профилям и проверкам сети.")
        .supportedFamilies([.systemMedium])
    }

    private func tile(_ title: String, _ symbol: String, _ route: String, _ color: Color) -> some View {
        Link(destination: URL(string: "gobullscope://" + route)!) {
            VStack {
                Image(systemName: symbol).font(.title2)
                Text(title).font(.caption).lineLimit(1).minimumScaleFactor(0.7)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(color.gradient, in: RoundedRectangle(cornerRadius: 7))
        }
    }
}
