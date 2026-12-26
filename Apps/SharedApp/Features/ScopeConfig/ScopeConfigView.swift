#if os(iOS)
import RoutingPolicy
import SwiftUI
import UniformTypeIdentifiers

private func configError(_ error: Error) -> String {
    if let input = error as? PolicyInputError { return input.message }
    if let store = error as? RoutingStoreError { return store.message }
    return "Проверьте доступ к файлу и свободное место."
}

struct ScopeConfigView: View {
    @EnvironmentObject private var routing: RoutingSettingsModel
    @State private var add = false
    @State private var name = ""
    @State private var duplicate = false
    @State private var scanner = false
    @State private var scanned: String?
    @State private var showImport = false
    @State private var importFile = false
    @State private var restore = false
    @State private var message: String?
    @State private var details: ScopeConfigLibrary.File?

    var body: some View {
        List {
            Section {
                Button { restore = true } label: {
                    Label("Восстановить по умолчанию", systemImage: "arrow.uturn.backward")
                }
                .disabled(!routing.downloading.isEmpty)
                Menu {
                    Button("Из Файлов", systemImage: "folder") { importFile = true }
                    Button("По ссылке", systemImage: "link") { scanned = nil; showImport = true }
                    Button("Сканировать QR-код", systemImage: "qrcode.viewfinder") { scanned = nil; scanner = true }
                } label: {
                    Label("Импортировать", systemImage: "icloud.and.arrow.down")
                }
                NavigationLink {
                    ScopeConfigSharing()
                } label: {
                    Label("Отправка по Wi-Fi", systemImage: "wifi")
                }
                NavigationLink {
                    ScopeModulesView()
                } label: {
                    Label("Модули", systemImage: "shippingbox")
                }
                NavigationLink {
                    RouteSimulatorScreen()
                } label: {
                    Label("Проверить правило", systemImage: "testtube.2")
                }
            }
            files
            if routing.settings.remoteRuleSets.contains(where: { $0.isEnabled && routing.cachedEntryCounts[$0.id] == nil }) {
                Section {
                    NavigationLink { ScopeModulesView() } label: {
                        Label("Есть незагруженные модули. Проверьте адреса и обновите списки.", systemImage: "exclamationmark.triangle")
                    }
                }
            }
            Section {
                NavigationLink { RulesScreen() } label: {
                    Label("Маршруты", systemImage: "arrow.triangle.branch")
                }
                NavigationLink { DNSScreen() } label: {
                    Label("DNS", systemImage: "globe")
                }
                NavigationLink { ScopeConfigUpdateView() } label: {
                    Label("Обновить конфигурацию", systemImage: "arrow.clockwise")
                }
            } header: {
                Text("Активная конфигурация")
            } footer: {
                Text("Правки сохраняются в выбранном файле и применяются при следующем подключении.")
            }
            if let error = routing.lastError {
                Text(error).foregroundStyle(.red)
            }
        }
        .navigationTitle("Конфигурация")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button("Сканировать", systemImage: "qrcode.viewfinder") { scanned = nil; scanner = true }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Menu("Добавить", systemImage: "plus") {
                    Button("Новый файл") { duplicate = false; name = ""; add = true }
                    Button("Копия активного") { duplicate = true; name = ""; add = true }
                    Button("Импорт из Файлов") { importFile = true }
                }
            }
        }
        .alert("Новая конфигурация", isPresented: $add) {
            TextField("Имя файла", text: $name)
            Button("Создать") {
                perform {
                    let settings = duplicate ? routing.settings : RoutingSettings()
                    try routing.importConfiguration(data: ScopeConfiguration.encode(settings), name: name)
                }
            }
            Button("Отмена", role: .cancel) {}
        }
        .alert("Восстановить default.conf?", isPresented: $restore) {
            Button("Восстановить", role: .destructive) { perform { try routing.selectConfiguration(nil) } }
            Button("Отмена", role: .cancel) {}
        } message: {
            Text("Сбросит правила, модули и DNS в default.conf и сделает его активным. Остальные файлы и серверы сохранятся.")
        }
        .alert("Конфигурация", isPresented: Binding(get: { message != nil }, set: { if !$0 { message = nil } })) {
            Button("Закрыть") {}
        } message: { Text(message ?? "") }
        .navigationDestination(isPresented: $showImport) {
            ScopeConfigUpdateView(initial: scanned ?? "")
        }
        .sheet(item: $details) { file in
            NavigationStack { ScopeConfigDetails(file: file) }
        }
        .sheet(isPresented: $scanner, onDismiss: handleScan) {
            ScopeQRScanner { scanned = $0 }
        }
        .fileImporter(isPresented: $importFile, allowedContentTypes: [.item]) { result in
            perform {
                let url = try result.get()
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let reader = try FileHandle(forReadingFrom: url)
                defer { try? reader.close() }
                let data = try reader.read(upToCount: ScopeConfiguration.maximumBytes + 1) ?? Data()
                try routing.importConfiguration(data: data, name: url.deletingPathExtension().lastPathComponent)
            }
        }
    }

    private var files: some View {
        Section {
            ForEach(routing.configFiles) { file in
                let selected = file.id == routing.activeConfig
                let (modified, size) = routing.configAttributes(file.id)
                HStack {
                    Button {
                        if !selected { perform { try routing.selectConfiguration(file.id) } }
                    } label: {
                        HStack {
                            if file.isDefault { Circle().fill(.orange).frame(width: 8, height: 8) }
                            VStack(alignment: .leading, spacing: 4) {
                                Text(file.name).font(.body).foregroundStyle(.primary)
                                HStack {
                                    if modified == nil && size == 0 && file.isDefault { Text("Стандартные параметры") }
                                    if let modified {
                                        Text(modified, format: .dateTime.day().month().hour().minute())
                                    }
                                    if size > 0 {
                                        Text(ByteCountFormatter.string(fromByteCount: Int64(size), countStyle: .file))
                                    }
                                }
                                .font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                            if selected { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }.contentShape(Rectangle())
                    }
                    .disabled(!routing.downloading.isEmpty)
                    .accessibilityValue(selected ? "Активная" : "Выбрать")
                    Button { details = file } label: {
                        Image(systemName: "info.circle").frame(width: 40, height: 44)
                    }.accessibilityLabel("Сведения о " + file.name)
                }
                .buttonStyle(.borderless)
            }
        } header: {
            Text("Локальные файлы")
        } footer: {
            Text("Точка отмечает стандартный файл, галочка — активный. Нажмите на имя для выбора. Проверяйте источники модулей перед их загрузкой.")
        }
    }

    private func perform(_ action: () throws -> Void) {
        do { try action() } catch { message = configError(error) }
    }

    private func handleScan() {
        guard let scanned else { return }
        let content = scanned.trimmingCharacters(in: .whitespacesAndNewlines)
        if content.hasPrefix("{") || content.hasPrefix("[") || content.contains("\n") {
            perform { try routing.importConfiguration(data: Data(scanned.utf8), name: "QR") }
        } else {
            showImport = true
        }
    }
}

private struct ScopeConfigDetails: View {
    @EnvironmentObject private var routing: RoutingSettingsModel
    @Environment(\.dismiss) private var dismiss
    let file: ScopeConfigLibrary.File
    @State private var deleting = false
    @State private var error: String?
    @State private var preview: RoutingSettings?

    var body: some View {
        Form {
            if let preview {
                Section {
                    LabeledContent("Основа", value: preview.preset.title)
                    LabeledContent("Правила", value: String(preview.customRules.count))
                    LabeledContent("Модули", value: String(preview.remoteRuleSets.count))
                    LabeledContent("DNS", value: preview.dns.servers.isEmpty ? "Стандартные" : String(preview.dns.servers.count))
                    LabeledContent("Защита DNS", value: preview.dns.leakProtection ? "Да" : "Нет")
                    if let host = file.source?.host { LabeledContent("Источник", value: host) }
                }
                if !preview.remoteRuleSets.isEmpty {
                    Section("Источники модулей") {
                        ForEach(preview.remoteRuleSets) { list in
                            LabeledContent(list.name, value: URL(string: list.url)?.host ?? "—")
                        }
                    }
                }
            }
            if let error { Text(error).foregroundStyle(.red) }
            if file.id != routing.activeConfig {
                Button("Выбрать файл") {
                    do { try routing.selectConfiguration(file.id); dismiss() }
                    catch { self.error = configError(error) }
                }.disabled(!routing.downloading.isEmpty || preview == nil)
                if !file.isDefault {
                    Button("Удалить", role: .destructive) { deleting = true }
                }
            }
        }
        .navigationTitle(file.name)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar { Button("Готово") { dismiss() } }
        .task {
            do { preview = try routing.configPreview(file.id) }
            catch { self.error = configError(error) }
        }
        .alert("Удалить файл и кэш модулей?", isPresented: $deleting) {
            Button("Удалить", role: .destructive) {
                do { try routing.deleteConfiguration(file.id); dismiss() }
                catch { self.error = configError(error) }
            }
            Button("Отмена", role: .cancel) {}
        }
    }
}
#endif
