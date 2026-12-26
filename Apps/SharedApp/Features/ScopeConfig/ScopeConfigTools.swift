#if os(iOS)
import RoutingPolicy
import SwiftUI

struct ScopeConfigUpdateView: View {
    @EnvironmentObject private var routing: RoutingSettingsModel
    @State private var address: String
    @State private var working = false
    @State private var result: String?
    @State private var failed = false

    init(initial: String = "") {
        _address = State(initialValue: initial)
    }

    var body: some View {
        Form {
            Section {
                TextField("https://example.com/scope.conf", text: $address)
                    .autocorrectionDisabled().textInputAutocapitalization(.never).keyboardType(.URL)
                    .privacySensitive()
                Button("Скачать копию") {
                    let text = address.trimmingCharacters(in: .whitespacesAndNewlines)
                    guard let url = URL(string: text) else {
                        failed = true
                        result = "Проверьте ссылку HTTPS."
                        return
                    }
                    fetch(url, name: url.host ?? "scope")
                }.disabled(address.isEmpty || working)
            } header: {
                Text("Ссылка HTTPS")
            } footer: {
                Text("До 2 МБ. Формат Scope или .conf с [General] dns-server и [Rule]. Копия появится в локальных файлах. Откройте её сведения для проверки и выбора.")
            }
            if working { ProgressView("Получение файла…") }
            if let result {
                Label(result, systemImage: failed ? "exclamationmark.triangle" : "checkmark.circle")
            }
            let remote = routing.configFiles.filter { $0.source != nil }
            if !remote.isEmpty {
                Section {
                    ForEach(remote) { file in
                        if let url = file.source {
                            Button {
                                fetch(url, name: url.host ?? "scope")
                            } label: {
                                Label {
                                    VStack(alignment: .leading) {
                                        Text(file.name)
                                        Text(url.host ?? "").font(.caption).foregroundStyle(.secondary)
                                    }
                                } icon: { Image(systemName: "arrow.clockwise") }
                            }.disabled(working)
                        }
                    }
                } header: {
                    Text("Обновить из источника")
                } footer: {
                    Text("Каждое обновление сохраняется отдельно. Текущие правки и кэш остаются на устройстве.")
                }
            }
        }
        .navigationTitle("Загрузка")
    }

    private func fetch(_ url: URL, name: String) {
        working = true
        result = nil
        Task {
            defer { working = false }
            do {
                try await routing.downloadConfiguration(url, name: name)
                failed = false
                result = "Сохранено — " + (routing.configFiles.last?.name ?? "файл .conf")
            } catch {
                failed = true
                result = (error as? PolicyInputError)?.message ?? "Загрузка не удалась."
            }
        }
    }
}

struct ScopeModulesView: View {
    @EnvironmentObject private var routing: RoutingSettingsModel
    @State private var add = false

    var body: some View {
        List {
            Section {
                Button { add = true } label: {
                    Label("Добавить по ссылке", systemImage: "plus")
                }
                Button {
                    Task { await routing.downloadAll() }
                } label: {
                    Label("Обновить все", systemImage: "arrow.triangle.2.circlepath")
                }
                .disabled(routing.settings.remoteRuleSets.isEmpty || !routing.downloading.isEmpty)
            } footer: {
                Text("Модули задают маршрут для списков доменов и IP-сетей. Перед загрузкой проверьте источник. Скрипты не исполняются.")
            }
            Section {
                ForEach(routing.settings.remoteRuleSets) { list in
                    VStack(alignment: .leading, spacing: 10) {
                        RemoteListRow(list: list, isDownloading: routing.downloading.contains(list.id),
                                      hasEntries: (routing.cachedEntryCounts[list.id] ?? 0) > 0)
                        if let host = URL(string: list.url)?.host {
                            Text(host).foregroundStyle(.secondary).font(.footnote)
                        }
                        Picker("Маршрут", selection: Binding(get: { list.target }, set: { target in
                            routing.update { settings in
                                guard let i = settings.remoteRuleSets.firstIndex(where: { $0.id == list.id }) else { return }
                                settings.remoteRuleSets[i].target = target
                            }
                        })) {
                            ForEach(RuleTarget.allCases, id: \.self) { target in
                                Text(target.title).tag(target)
                            }
                        }
                    }
                }
                .onDelete { routing.deleteLists(at: $0) }
                .onMove { routing.moveLists(from: $0, to: $1) }
            } header: {
                Text("Порядок применения")
            } footer: {
                Text("Модули выполняются после собственных правил. Первое совпадение определяет маршрут. Обновления вступят в силу при следующем подключении.")
            }
            if let error = routing.lastError { Text(error).foregroundStyle(.red) }
        }
        .navigationTitle("Модули")
        .toolbar { EditButton() }
        .sheet(isPresented: $add) { RemoteListEditor() }
    }
}

struct ScopeConfigSharing: View {
    @EnvironmentObject private var routing: RoutingSettingsModel
    @State private var file: URL?
    @State private var failed = false
    @State private var transferring = false

    var body: some View {
        Form {
            Section {
                if let file {
                    Button { transferring = true } label: {
                        Label("По локальной сети", systemImage: "wifi")
                    }
                    ShareLink(item: file) {
                        Label("AirDrop или сохранить в Файлы", systemImage: "square.and.arrow.up")
                    }
                } else if failed {
                    Text("Не удалось подготовить копию конфигурации.")
                } else {
                    ProgressView("Подготовка…")
                }
            } header: {
                Text(routing.configFiles.first(where: { $0.id == routing.activeConfig })?.name ?? "Конфигурация")
            } footer: {
                Text("В файле есть правила, DNS и ссылки модулей. Ссылки могут содержать ключи доступа. Передавайте файл только доверенным получателям.")
            }
        }
        .navigationTitle("Отправка")
        .navigationDestination(isPresented: $transferring) {
            if let file { ScopeTransferView(file: file) }
        }
        .onAppear {
            guard file == nil else { return }
            do { file = try routing.exportConfiguration() }
            catch { failed = true }
        }
        .onDisappear {
            if !transferring, let file {
                try? FileManager.default.removeItem(at: file)
                self.file = nil
            }
        }
    }
}
#endif
