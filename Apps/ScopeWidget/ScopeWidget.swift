import AppIntents
import SwiftUI
import WidgetKit

@main
struct ScopeBundle: WidgetBundle {
    var body: some Widget {
        ScopeWidget()
        ScopeSessionWidget()
        if #available(iOS 18.0, *) {
            ScopePowerControl()
            ScopeCountryControl()
            ScopeAutomaticControl()
            ScopeManualControl()
            ScopeModeControl()
        }
    }
}

struct ScopeWidgetSelection: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Сервер виджета"
    static let description = IntentDescription("Оставьте поле пустым для текущего выбора. При выборе сервера кнопка подключит его.")
    @Parameter(title: "Сервер") var server: ScopeServerEntity?
}

struct ScopeEntry: TimelineEntry {
    let date: Date
    let snapshot: ScopeSurfaceSnapshot
    let tools: Bool
    let target: String?

    var phase: ScopeSurfacePhase {
        date >= snapshot.validUntil ? .unknown : snapshot.phase
    }

    var action: ScopeSurfaceIntent {
        if let target {
            if phase.active && snapshot.selectedID == target { return .init(.disconnect) }
            return .init(.server, id: target)
        }
        // The app checks the actual status before executing this action, including after a long suspension.
        return .init(.power)
    }
}

struct ScopeProvider: AppIntentTimelineProvider {
    func placeholder(in context: Context) -> ScopeEntry {
        ScopeEntry(date: Date(), snapshot: .init(), tools: true, target: nil)
    }

    func snapshot(for configuration: ScopeWidgetSelection, in context: Context) async -> ScopeEntry {
        if context.isPreview { return placeholder(in: context) }
        return ScopeEntry(date: Date(), snapshot: ScopeSurfaceCache.read(),
                          tools: ScopeWidgetPreference.read(), target: configuration.server?.id)
    }

    func timeline(for configuration: ScopeWidgetSelection, in context: Context) async -> Timeline<ScopeEntry> {
        let first = await snapshot(for: configuration, in: context)
        var entries = [first]
        if first.snapshot.validUntil > first.date && first.snapshot.phase != .unknown {
            // Only a second, precomputed entry to expire cached status. No periodic networking or app wakes.
            entries.append(ScopeEntry(date: first.snapshot.validUntil, snapshot: first.snapshot,
                                      tools: first.tools, target: first.target))
        }
        return Timeline(entries: entries, policy: .never)
    }
}

struct ScopeWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "ScopeShortcuts", intent: ScopeWidgetSelection.self, provider: ScopeProvider()) { entry in
            ScopeCard(entry: entry)
                .containerBackground(for: .widget) { Color.black }
                .widgetURL(URL(string: "gobullscope://home"))
        }
        .configurationDisplayName("Go Bull Smart Engine")
        .description("Подключение, избранные серверы и подписка. В настройках можно закрепить один сервер.")
        .supportedFamilies([.systemSmall, .systemMedium, .systemLarge, .accessoryCircular, .accessoryRectangular, .accessoryInline])
    }
}

extension Color {
    static let scopeHoney = Color(red: 1, green: 181 / 255, blue: 116 / 255)
}

private struct ScopeCard: View {
    @Environment(\.widgetFamily) private var family
    @Environment(\.showsWidgetContainerBackground) private var hasBackground
    let entry: ScopeEntry
    private var state: ScopeSurfaceSnapshot { entry.snapshot }
    private var favorites: [ScopeSurfaceServer] { Array(state.servers.filter(\.favorite).prefix(2)) }
    private var pinned: ScopeSurfaceServer? { state.servers.first { $0.id == entry.target } }
    private var status: String { entry.phase == .unknown ? "Статус устарел" : entry.phase.title }
    private var server: String {
        if let pinned { return pinned.title }
        if entry.target != nil { return "Выберите сервер" }
        if let current = state.selected { return current.title }
        if state.automatic { return "Автовыбор" }
        return state.engine ?? "Smart Engine"
    }

    var body: some View {
        switch family {
        case .accessoryInline:
            Text("Go Bull · \(status)")
        case .accessoryCircular:
            Button(intent: entry.action) {
                ZStack {
                    AccessoryWidgetBackground()
                    Image(systemName: entry.phase.active ? "power.circle.fill" : "power")
                        .font(.title2).widgetAccentable()
                }
            }.buttonStyle(.plain).accessibilityLabel("Go Bull · \(status)")
        case .accessoryRectangular:
            HStack {
                Button(intent: entry.action) {
                    Image(systemName: "power.circle").font(.title).widgetAccentable()
                }.buttonStyle(.plain).accessibilityLabel("Переключить")
                VStack(alignment: .leading) {
                    Text("Go Bull").font(.headline)
                    Text(verbatim: status).font(.caption)
                }
            }
        default:
            Group {
                if family == .systemSmall { compact }
                else { expanded }
            }
            .foregroundStyle(hasBackground ? Color.white : Color.primary)
            .lineLimit(1)
            .minimumScaleFactor(0.74)
        }
    }

    private var compact: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("GO BULL").font(.caption.bold()).tracking(1)
                Spacer()
                if entry.target != nil { Image(systemName: "pin.fill").font(.caption) }
            }
            Spacer(minLength: 3)
            power
            Spacer(minLength: 3)
            Text(verbatim: status).font(.headline)
            Text(verbatim: server).font(.caption).opacity(0.8).privacySensitive()
        }
    }

    private var power: some View {
        Button(intent: entry.action) {
            Image(systemName: entry.phase.active ? "power.circle.fill" : "power")
                .font(.title2.weight(.medium))
                .frame(width: 48, height: 48)
                .foregroundStyle(hasBackground ? Color.black : Color.primary)
                .background(Color.scopeHoney, in: RoundedRectangle(cornerRadius: 13))
                .widgetAccentable()
        }
        .buttonStyle(.plain)
        .accessibilityLabel("Переключить подключение")
        .disabled(entry.target != nil && pinned == nil)
    }

    private var expanded: some View {
        VStack(alignment: .leading, spacing: 8) {
            HStack(spacing: 12) {
                power
                VStack(alignment: .leading, spacing: 2) {
                    Text(verbatim: status).font(.title3.weight(.medium))
                    Text(verbatim: server).font(.caption).opacity(0.8).privacySensitive()
                }
                Spacer(minLength: 0)
                if let since = state.start, entry.phase == .connected {
                    Text(since, style: .timer).font(.caption.monospacedDigit()).multilineTextAlignment(.trailing)
                        .frame(maxWidth: 75)
                }
            }
            if family == .systemLarge {
                Spacer(minLength: 0)
                metrics.privacySensitive()
            }
            Spacer(minLength: 0)
            HStack(spacing: 6) {
                if favorites.isEmpty {
                    shortcut("Профили", "server.rack", "profiles")
                } else {
                    ForEach(favorites) { item in
                        Button(intent: ScopeSurfaceIntent(.server, id: item.id)) {
                            actionLabel(item.title, icon: "star.fill")
                        }.buttonStyle(.plain).privacySensitive()
                    }
                }
                Button(intent: ScopeSurfaceIntent(.automatic)) {
                    actionLabel("Авто", icon: "wand.and.stars")
                }.buttonStyle(.plain)
                if entry.tools && (favorites.count < 2 || family == .systemLarge) {
                    shortcut("Проверки", "scope", "tools")
                }
            }
            if family == .systemLarge {
                HStack {
                    Text("Go Bull Smart Engine")
                    Spacer()
                    if state.phase != .unknown { Text(state.updated, style: .time) }
                }.font(.caption2).opacity(0.72)
            }
        }
    }

    private var metrics: some View {
        VStack(spacing: 9) {
            HStack {
                metric("Получено", value: bytes(state.down))
                metric("Отправлено", value: bytes(state.up))
            }
            HStack {
                Text("Подписка").font(.subheadline)
                Spacer()
                if let expiry = state.expires { Text(expiry, style: .date).font(.subheadline) }
                else { Text(state.subscription ? "Срок не указан" : "—").font(.caption) }
            }
            if let used = state.used, let quota = state.quota, quota > 0, used >= 0 {
                ProgressView(value: min(Double(used) / Double(quota), 1)).tint(.scopeHoney)
                HStack {
                    Text(verbatim: bytes(UInt64(used)) + " / " + bytes(UInt64(quota)))
                    Spacer()
                    if let engine = state.engine { Text(verbatim: engine) }
                }.font(.caption)
            }
        }
        .padding(12)
        .background(.gray.opacity(0.2), in: RoundedRectangle(cornerRadius: 12))
    }

    private func bytes(_ value: UInt64?) -> String {
        guard let value else { return "—" }
        return ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }

    private func metric(_ title: String, value: String) -> some View {
        VStack(alignment: .leading) {
            Text(verbatim: title).font(.caption).opacity(0.72)
            Text(verbatim: value).font(.title3.monospacedDigit())
        }.frame(maxWidth: .infinity, alignment: .leading)
    }

    private func actionLabel(_ title: String, icon: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).foregroundStyle(hasBackground ? Color.scopeHoney : Color.primary).widgetAccentable()
            Text(verbatim: title).font(.caption2)
        }
        .frame(maxWidth: .infinity, minHeight: 47)
        .background(.gray.opacity(0.19), in: RoundedRectangle(cornerRadius: 9))
    }

    private func shortcut(_ title: String, _ symbol: String, _ route: String) -> some View {
        Link(destination: URL(string: "gobullscope://" + route)!) { actionLabel(title, icon: symbol) }
    }
}
