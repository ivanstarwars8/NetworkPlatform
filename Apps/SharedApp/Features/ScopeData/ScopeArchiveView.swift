// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
#if os(iOS)
import ProfileLibrary
import SwiftUI
import UniformTypeIdentifiers

private struct EncryptedDocument: FileDocument {
    static let readableContentTypes: [UTType] = [.data]
    let data: Data
    init(_ data: Data) { self.data = data }
    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw CocoaError(.fileReadCorruptFile) }
        self.data = data
    }
    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        FileWrapper(regularFileWithContents: data)
    }
}

private enum ScopeFile {
    static func read(_ url: URL, limit: Int) async throws -> Data {
        try await Task.detached(priority: .userInitiated) {
            let securityAccess = url.startAccessingSecurityScopedResource()
            defer { if securityAccess { url.stopAccessingSecurityScopedResource() } }
            let handle = try FileHandle(forReadingFrom: url)
            defer { try? handle.close() }
            guard let data = try handle.read(upToCount: limit + 1), !data.isEmpty, data.count <= limit else {
                throw CocoaError(.fileReadCorruptFile)
            }
            return data
        }.value
    }
}

struct ScopeArchiveView: View {
    let backup: Bool
    @EnvironmentObject private var library: ProfileLibraryModel
    @AppStorage("scope.clipboard") private var clipboard = true
    @Environment(\.scenePhase) private var phase
    @State private var recovery = ScopeArchive.newKey()
    @State private var reveal = false
    @State private var savedKey = false
    @State private var document: EncryptedDocument?
    @State private var exporting = false
    @State private var report: String?

    var body: some View {
        Form {
            Section {
                Text(backup
                     ? "В копию войдут профили, подписки, ключи серверов, активные правила и DNS. Сохраните файл в iCloud Drive или на устройстве."
                     : "В экспорт войдут все профили, адреса подписок и ключи серверов. Файл откроется в Go Bull Smart Engine с ключом восстановления.")
                .font(.callout)
            }
            Section {
                Button(reveal ? "Скрыть ключ" : "Показать ключ") { reveal.toggle() }
                if reveal && phase == .active {
                    Text(recovery).font(.system(.body, design: .monospaced))
                        .fixedSize(horizontal: false, vertical: true)
                        .privacySensitive()
                    if clipboard {
                        Button("Скопировать на 1 минуту") {
                            UIPasteboard.general.setItems([[UTType.plainText.identifier: recovery]], options: [
                                .localOnly: true, .expirationDate: Date().addingTimeInterval(60)
                            ])
                        }
                    }
                    Toggle("Ключ сохранён отдельно", isOn: $savedKey)
                }
                Button {
                    do {
                        document = EncryptedDocument(try library.scopeArchive(key: recovery, includeConfiguration: backup))
                        exporting = true
                    } catch { report = "Проверьте доступ к ключам и размер копии. Максимум 32 МБ." }
                } label: {
                    Label(backup ? "Сохранить копию…" : "Сохранить серверы…", systemImage: "lock.doc")
                }
                .disabled(!savedKey || (!backup && library.profiles.isEmpty))
            } header: {
                Text("Ключ восстановления")
            } footer: {
                Text("Без ключа файл не открыть. Храните его отдельно от файла. Каждое новое сохранение использует новый ключ.")
            }
            if backup { ScopeArchiveImportView() }
        }
        .navigationTitle(backup ? "iCloud Drive" : "Экспорт")
        .onChange(of: phase) { if phase != .active { reveal = false } }
        .fileExporter(isPresented: $exporting, document: document, contentType: .data,
                      defaultFilename: backup ? "Scope-backup.scope" : "Scope-servers.scope") { result in
            document = nil
            switch result {
            case .success:
                reveal = false
                recovery = ScopeArchive.newKey()
                savedKey = false
                report = "Файл сохранён. Для него нужен сохранённый вами ключ."
            case .failure:
                report = "Не удалось записать файл."
            }
        }
        .scopeFileReport($report)
    }
}

private struct ScopeArchiveImportView: View {
    @EnvironmentObject private var library: ProfileLibraryModel
    @State private var importing = false
    @State private var key = ""
    @State private var data: Data?
    @State private var confirm = false
    @State private var report: String?

    var body: some View {
        Section {
            Button(data == nil ? "Выбрать файл…" : "Выбрать другой файл…") { importing = true }
                .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { result in
                    data = nil
                    Task {
                        do { data = try await ScopeFile.read(result.get(), limit: ScopeArchive.maximumBytes) }
                        catch { report = "Файл недоступен, пуст или больше 32 МБ." }
                    }
                }
            if data != nil {
                SecureField("Ключ восстановления", text: $key)
                    .autocorrectionDisabled().textInputAutocapitalization(.never)
                Button("Восстановить") { confirm = true }
                    .disabled(key.isEmpty || library.isImporting)
                    .confirmationDialog("Добавить данные из файла?", isPresented: $confirm, titleVisibility: .visible) {
                        Button("Добавить") {
                            guard let data else { return }
                            do {
                                report = try library.restoreScopeArchive(data, key: key)
                                self.data = nil
                                key = ""
                            } catch {
                                report = "Проверьте файл, ключ и свободное место."
                            }
                        }
                    } message: {
                        Text("Восстанавливайте только доверенные файлы. Существующие профили сохранятся, восстановленные добавятся отдельно.")
                    }
            }
        } header: {
            Text("Восстановление из .scope")
        } footer: {
            Text("Новые подписки обновляются вручную. После импорта конфигурации выберите её и обновите модули.")
        }
        .scopeFileReport($report)
    }
}

struct ScopeServerImportView: View {
    @EnvironmentObject private var library: ProfileLibraryModel
    @State private var showInput = false
    @State private var choose = false
    @State private var text = ""
    @State private var confirm = false
    @State private var report: String?

    var body: some View {
        Form {
            Section("Ссылки и подписки") {
                Button("Ввести ссылку или текст") { showInput = true }
                Button("Открыть текстовый файл…") { choose = true }
                    .fileImporter(isPresented: $choose, allowedContentTypes: [.data]) { result in
                        Task {
                            do {
                                let data = try await ScopeFile.read(result.get(), limit: SubscriptionHTTP.maximumBodyBytes)
                                guard let body = String(data: data, encoding: .utf8) else { throw CocoaError(.fileReadCorruptFile) }
                                text = body
                                confirm = true
                            } catch { report = "Выберите непустой текстовый файл UTF-8 допустимого размера." }
                        }
                    }
                    .confirmationDialog("Импортировать содержимое?", isPresented: $confirm, titleVisibility: .visible) {
                        Button("Импортировать") {
                            Task {
                                let added = await library.importText(text)
                                text = ""
                                report = added ? "Импорт завершён." : library.lastError
                            }
                        }
                        Button("Отмена", role: .cancel) { text = "" }
                    } message: {
                        Text("Если файл содержит адрес подписки, приложение загрузит её. Будут применены выбранные правила замены и переименования.")
                    }
            }
            ScopeArchiveImportView()
            if !library.importNotices.isEmpty {
                Section("Результат импорта") { NoticeList(notices: library.importNotices) }
            }
        }
        .navigationTitle("Импорт")
        .sheet(isPresented: $showInput) { ImportView(isPresented: $showInput) }
        .scopeFileReport($report)
    }
}

private extension View {
    func scopeFileReport(_ report: Binding<String?>) -> some View {
        alert("Файлы", isPresented: Binding(get: { report.wrappedValue != nil }, set: { if !$0 { report.wrappedValue = nil } })) {
            Button("Готово") { report.wrappedValue = nil }
        } message: { Text(report.wrappedValue ?? "") }
    }
}
#endif
