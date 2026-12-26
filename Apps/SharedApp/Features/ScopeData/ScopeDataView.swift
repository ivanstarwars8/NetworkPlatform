// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
#if os(iOS)
import ProfileLibrary
import SwiftUI

struct ScopeDataView: View {
    @EnvironmentObject private var library: ProfileLibraryModel
    @EnvironmentObject private var tunnel: TunnelController
    @AppStorage("scope.overwrite") private var overwrite = false
    @AppStorage("scope.rename") private var rename = false
    @AppStorage("scope.retention") private var retention = 0
    @State private var confirmRemoval = false
    @State private var report: String?

    private var canRemove: Bool {
        !library.profiles.isEmpty && !library.isImporting && library.refreshingSubscriptions.isEmpty &&
        (tunnel.status == .disconnected || tunnel.status == .invalid)
    }

    var body: some View {
        List {
            Section {
                NavigationLink { ScopeArchiveView(backup: true) } label: {
                    Label("iCloud Drive", systemImage: "icloud")
                }
            } footer: {
                Text("Сохраните зашифрованную копию профилей, активных маршрутов и DNS через «Файлы».")
            }
            Section {
                NavigationLink { ScopeTransferView() } label: {
                    Label("Apple TV", systemImage: "appletv")
                }
            } footer: {
                Text("Передача между устройствами в одной сети Wi-Fi.")
            }
            Section("Журналы") {
                Picker(selection: $retention) {
                    Text("Выключено").tag(0)
                    Text("Через 5 минут").tag(300)
                    Text("Через час").tag(3600)
                    Text("Через сутки").tag(86400)
                } label: {
                    Label("Автоудаление", systemImage: "clock.arrow.circlepath")
                }
                .onChange(of: retention) { ScopeJournal.shared.prune() }
                NavigationLink { ScopeLogView(kind: .proxy) } label: {
                    Label("Прокси", systemImage: "square.3.layers.3d")
                }
                NavigationLink { ScopeLogView(kind: .dns) } label: {
                    Label("DNS", systemImage: "flag")
                }
            }
            Section {
                Toggle(isOn: $overwrite) { Label("Перезаписать существующий", systemImage: "square.on.square") }
                Toggle(isOn: $rename) { Label("Автоматическое переименование", systemImage: "textformat") }
            } header: {
                Text("Серверы")
            } footer: {
                Text("При импорте текста обновлять профиль с тем же набором протоколов, адресов и портов или с тем же URL подписки. При совпадении имён добавлять номер.")
            }
            Section {
                NavigationLink { ProfilesScreen() } label: {
                    Label("Профили · \(library.profiles.count)", systemImage: "server.rack")
                }
                NavigationLink { ScopeServerImportView() } label: {
                    Label("Импорт серверов…", systemImage: "square.and.arrow.down")
                }
                NavigationLink { ScopeArchiveView(backup: false) } label: {
                    Label("Экспортировать серверы", systemImage: "square.and.arrow.up")
                }
                .disabled(library.profiles.isEmpty)
                Button(role: .destructive) {
                    confirmRemoval = true
                } label: {
                    Label("Удалить все серверы", systemImage: "trash")
                }
                .disabled(!canRemove)
                .confirmationDialog("Удалить все серверы?", isPresented: $confirmRemoval, titleVisibility: .visible) {
                    Button("Удалить с устройства", role: .destructive) {
                        if canRemove { report = library.deleteScopeProfiles() }
                    }
                    Button("Отмена", role: .cancel) {}
                } message: {
                    Text("Все профили, подписки и их ключи будут удалены. Резервные копии останутся в «Файлах».")
                }
            } footer: {
                if !library.profiles.isEmpty && !canRemove { Text("Для удаления отключите туннель и дождитесь завершения загрузок.") }
            }
            Section("Статистика") {
                NavigationLink { AnalyzerScreen() } label: {
                    Label("Статистика", systemImage: "chart.xyaxis.line")
                }
                LabeledContent("Серверы", value: String(library.profiles.reduce(0) { $0 + $1.outbounds.count }))
                LabeledContent("Подписки", value: String(library.subscriptionRecords.count))
            }
        }
        .navigationTitle("Данные")
        .alert("Серверы", isPresented: Binding(get: { report != nil }, set: { if !$0 { report = nil } })) {
            Button("Закрыть") { report = nil }
        } message: { Text(report ?? "") }
    }
}
#endif
