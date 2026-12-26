import SwiftUI

@main
struct GoBullWatch: App {
    @StateObject private var link = WatchCompanion()
    @Environment(\.scenePhase) private var phase

    var body: some Scene {
        WindowGroup {
            WatchHome(link: link)
                .onChange(of: phase, initial: true) { _, phase in
                    if phase == .active { link.refresh() }
                }
        }
    }
}

private struct WatchHome: View {
    @ObservedObject var link: WatchCompanion
    private let honey = Color(red: 1, green: 181 / 255, blue: 116 / 255)

    var body: some View {
        NavigationStack {
            List {
                TimelineView(.explicit([Date(), link.state.validUntil].sorted())) { context in
                    let phase = link.state.status(at: max(context.date, Date()))
                    VStack(alignment: .leading, spacing: 6) {
                        HStack {
                            Image(systemName: phase.active ? "bolt.fill" : "iphone").foregroundStyle(honey)
                            Text(phase == .unknown ? "Обновите статус" : phase.title)
                                .font(.headline).minimumScaleFactor(0.7)
                        }
                        if let server = link.state.server {
                            Text(verbatim: server).font(.footnote).foregroundStyle(.secondary).privacySensitive()
                        } else if link.state.automatic {
                            Text("Автовыбор").font(.footnote)
                        }
                        if let start = link.state.start, phase == .connected {
                            Text(start, style: .timer).font(.title3.monospacedDigit())
                        }
                        if link.state.updated != .distantPast {
                            HStack {
                                Text("Снимок")
                                Text(link.state.updated, style: .time)
                            }.font(.caption2).foregroundStyle(.secondary)
                        }
                        Button {
                            link.request(phase == .unknown ? "status" : phase.active ? "disconnect" : "connect")
                        } label: {
                            Label(phase == .unknown ? "Обновить" : phase.active ? "Отключить" : "Подключить",
                                  systemImage: phase == .unknown ? "arrow.clockwise" : "power")
                                .font(.body.weight(.medium)).minimumScaleFactor(0.7)
                        }
                        .buttonStyle(.borderedProminent)
                        .tint(honey).foregroundStyle(.black)
                        .disabled(!link.reachable || link.working || phase == .stopping)
                    }
                }
                if link.working { ProgressView() }
                if !link.reachable {
                    Text("Нет связи с iPhone. Команды не отправляются.").font(.footnote)
                }
                if let message = link.message { Text(verbatim: message).font(.footnote).foregroundStyle(honey) }
                Section("На iPhone") {
                    Button { link.request("status") } label: { Label("Обновить", systemImage: "arrow.clockwise") }
                    Button { link.request("automatic") } label: { Label("Автовыбор", systemImage: "wand.and.stars") }
                    Button { link.request("disconnect") } label: { Label("Отключить", systemImage: "power") }
                }.disabled(!link.reachable || link.working)
                Section("Избранное") {
                    if link.favorites.isEmpty {
                        Text("Отметьте серверы звездой на iPhone.").font(.footnote)
                    }
                    ForEach(link.favorites) { item in
                        Button { link.request("server", id: item.id) } label: {
                            Label(item.title, systemImage: item.id == link.selection ? "checkmark" : "star.fill")
                                .privacySensitive()
                        }
                        .disabled(!link.reachable || link.working)
                    }
                }
                if let up = link.state.upload, let down = link.state.download {
                    Section("Трафик сессии") {
                        Text(verbatim: "↓ " + bytes(down))
                        Text(verbatim: "↑ " + bytes(up))
                    }.privacySensitive()
                }
                Section {
                    Toggle("При разрыве", isOn: Binding(get: { link.alerts }, set: { link.setAlerts($0) }))
                } header: {
                    Text("Уведомления")
                } footer: {
                    Text("Часы уведомят, если iPhone зафиксирует ошибку и успеет передать её. Фоновая доставка зависит от системы.")
                }
            }
            .navigationTitle("Go Bull")
        }
    }

    private func bytes(_ value: UInt64) -> String {
        ByteCountFormatter.string(fromByteCount: Int64(clamping: value), countStyle: .file)
    }
}
