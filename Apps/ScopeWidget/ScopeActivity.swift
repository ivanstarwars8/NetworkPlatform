import ActivityKit
import AppIntents
import SwiftUI
import WidgetKit

struct ScopeSessionWidget: Widget {
    var body: some WidgetConfiguration {
        ActivityConfiguration(for: ScopeSessionAttributes.self) { context in
            HStack(spacing: 14) {
                symbol(context)
                    .font(.title2)
                    .frame(width: 44, height: 44)
                    .background(Color.scopeHoney.opacity(0.13), in: RoundedRectangle(cornerRadius: 13))
                VStack(alignment: .leading, spacing: 4) {
                    Text("Go Bull Smart Engine").font(.caption).foregroundStyle(Color.scopeHoney)
                    Text(verbatim: phase(context)).font(.headline)
                    detail(context)
                }
                .lineLimit(1)
                .minimumScaleFactor(0.8)
                Spacer(minLength: 0)
                VStack(alignment: .trailing, spacing: 5) {
                    timer(context)
                    stop
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 12)
            .activityBackgroundTint(.black)
            .activitySystemActionForegroundColor(.white)
            .foregroundStyle(.white)
            .widgetURL(URL(string: "gobullscope://home"))
        } dynamicIsland: { context in
            DynamicIsland {
                DynamicIslandExpandedRegion(.leading) {
                    Label("Go Bull", systemImage: "bolt.circle.fill").foregroundStyle(Color.scopeHoney)
                }
                DynamicIslandExpandedRegion(.trailing) { timer(context) }
                DynamicIslandExpandedRegion(.bottom) {
                    HStack {
                        VStack(alignment: .leading, spacing: 3) {
                            Text(verbatim: phase(context)).font(.headline)
                            detail(context)
                        }
                        Spacer()
                        stop
                    }
                }
            } compactLeading: {
                symbol(context)
            } compactTrailing: {
                if context.isStale { Image(systemName: "clock") }
                else if context.state.phase == .connected { timer(context) }
                else { Image(systemName: "arrow.triangle.2.circlepath") }
            } minimal: {
                symbol(context)
            }
            .widgetURL(URL(string: "gobullscope://home"))
            .keylineTint(.scopeHoney)
        }
    }

    private func phase(_ context: ActivityViewContext<ScopeSessionAttributes>) -> String {
        context.isStale ? "Статус устарел" : context.state.phase.title
    }

    private func symbol(_ context: ActivityViewContext<ScopeSessionAttributes>) -> some View {
        Image(systemName: context.isStale ? "clock" :
                context.state.phase == .connected ? "bolt.circle.fill" : "arrow.triangle.2.circlepath")
            .foregroundStyle(Color.scopeHoney)
            .accessibilityLabel(Text(verbatim: phase(context)))
    }

    @ViewBuilder private func timer(_ context: ActivityViewContext<ScopeSessionAttributes>) -> some View {
        if let date = context.state.start, !context.isStale {
            Text(date, style: .timer)
                .font(.caption.monospacedDigit()).multilineTextAlignment(.trailing).frame(width: 68)
                .minimumScaleFactor(0.7)
        }
    }

    @ViewBuilder private func detail(_ context: ActivityViewContext<ScopeSessionAttributes>) -> some View {
        if context.isStale {
            Text("Откройте для обновления").font(.caption).foregroundStyle(.secondary)
        } else if let server = context.state.server {
            Text(verbatim: context.state.displayName.map { server.title + " · " + $0 } ?? server.title)
                .font(.caption).lineLimit(1).foregroundStyle(.secondary).privacySensitive()
        } else if context.state.automatic {
            Text("Автовыбор").font(.caption).foregroundStyle(.secondary)
        }
    }

    private var stop: some View {
        Button(intent: ScopeSurfaceIntent(.disconnect)) {
            Label("Отключить", systemImage: "power")
                .font(.caption.weight(.medium))
                .lineLimit(1).minimumScaleFactor(0.75)
        }
        .buttonStyle(.bordered).tint(.scopeHoney)
    }
}
