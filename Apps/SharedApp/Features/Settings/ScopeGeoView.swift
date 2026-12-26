#if os(iOS)
import SwiftUI
import Foundation
import UniformTypeIdentifiers
import Network
import NetworkToolbox

struct ScopeGeoView: View {
    @Environment(\.locale) private var locale
    @State private var database: CountryDatabase?
    @State private var importing = false
    @State private var loading = false
    @State private var deleting = false
    @State private var error: String?
    @State private var address = ""
    @State private var result: String?

    var body: some View {
        Form {
            Section {
                if let database {
                    LabeledContent("Файл", value: database.name)
                    if let date = database.timestamp {
                        LabeledContent("Выпуск") { Text(date, style: .date) }
                    }
                    LabeledContent("Поддержка", value: database.version == 6 ? "IPv4, IPv6" : "IPv4")
                }
                if loading { ProgressView() }
                Button(database == nil ? "Выбрать файл .mmdb" : "Заменить файл .mmdb") { importing = true }
                if database != nil {
                    Button("Удалить базу", role: .destructive) { deleting = true }
                }
                if let error { Text(LocalizedStringKey(error)).foregroundStyle(.secondary) }
            } footer: {
                Text("Импортируйте свою базу GeoLite2 Country или City в формате MMDB до 128 МБ. Для обновления выберите новый файл. База используется для локальной проверки страны IP-адреса.")
            }
            .disabled(loading)
            if let database {
                Section("Проверка без сети") {
                    TextField("IPv4 или IPv6", text: $address)
                        .autocorrectionDisabled().textInputAutocapitalization(.never)
                        .onChange(of: address) { result = nil }
                    Button("Определить страну") { lookup(database) }
                        .disabled(address.isEmpty)
                    if let result { Text(LocalizedStringKey(result)) }
                }
            }
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("GeoLite2")
        .task { if database == nil { await load(nil) } }
        .fileImporter(isPresented: $importing, allowedContentTypes: [.data]) { selection in
            switch selection {
            case .success(let url): Task { await load(url) }
            case .failure: error = "Не удалось открыть файл."
            }
        }
        .confirmationDialog("Удалить локальную базу?", isPresented: $deleting, titleVisibility: .visible) {
            Button("Удалить", role: .destructive) {
                do {
                    try FileManager.default.removeItem(at: Self.storage)
                    database = nil
                    error = nil
                    result = nil
                } catch { self.error = "Не удалось удалить локальную базу." }
            }
        }
    }

    private func lookup(_ database: CountryDatabase) {
        let input = address.trimmingCharacters(in: .whitespacesAndNewlines)
        guard let data = IPv4Address(input)?.rawValue ?? IPv6Address(input)?.rawValue else {
            result = "Некорректный IP-адрес."
            return
        }
        do {
            if let code = try database.country(address: data) {
                result = locale.localizedString(forRegionCode: code) ?? code
            } else {
                result = "Адреса нет в базе."
            }
        } catch { result = "Запись повреждена или её формат не поддерживается." }
    }

    private static var storage: URL {
        URL.applicationSupportDirectory.appendingPathComponent("country.mmdb")
    }

    private func load(_ source: URL?) async {
        guard !loading else { return }
        loading = true
        error = nil
        defer { loading = false }
        let target = Self.storage
        if source == nil && !FileManager.default.fileExists(atPath: target.path) { return }
        do {
            database = try await Task.detached(priority: .userInitiated) {
                let input = source ?? target
                let scoped = source?.startAccessingSecurityScopedResource() == true
                defer { if scoped { input.stopAccessingSecurityScopedResource() } }
                let handle = try FileHandle(forReadingFrom: input)
                defer { try? handle.close() }
                guard let data = try handle.read(upToCount: CountryDatabase.maxBytes + 1)
                else { throw CountryDatabase.Failure.invalid }
                let checked = try CountryDatabase(data: data)
                if source != nil {
                    try FileManager.default.createDirectory(at: target.deletingLastPathComponent(), withIntermediateDirectories: true)
                    try data.write(to: target, options: [.atomic, .completeFileProtection])
                }
                return checked
            }.value
            result = nil
        } catch CountryDatabase.Failure.size { error = "Размер базы превышает 128 МБ." }
        catch { self.error = "Проверьте доступ к файлу и формат базы MMDB Country или City." }
    }
}
#endif
