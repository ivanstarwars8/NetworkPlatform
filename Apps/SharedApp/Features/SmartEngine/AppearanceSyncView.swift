// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
#if os(iOS)
import Foundation
import SwiftUI
import UniformTypeIdentifiers

// File contents use a closed schema. No defaults dictionary, file path, profile data or free-form strings.
private struct StyleValues: Codable, Equatable, Sendable {
    enum Theme: String, Codable, Sendable {
        case system, light, dark
        var title: String {
            switch self {
            case .system: return "Авто"
            case .light: return "Светлая"
            case .dark: return "Тёмная"
            }
        }
    }

    enum Accent: String, Codable, Sendable {
        case aurora, honey, graphite, blue, lime, orange, pink, cyan
        var title: String {
            switch self {
            case .aurora: return "Сияние"
            case .honey: return "Мёд"
            case .graphite: return "Графит"
            case .blue: return "Синий"
            case .lime: return "Лайм"
            case .orange: return "Оранжевый"
            case .pink: return "Розовый"
            case .cyan: return "Голубой"
            }
        }
    }

    let theme: Theme
    let accent: Accent
    let haptics: Bool
    let liveTiles: Bool

    static var local: Self {
        let defaults = UserDefaults.standard
        return Self(theme: Theme(rawValue: defaults.string(forKey: "scope.appearance") ?? "") ?? .dark,
                    accent: Accent(rawValue: defaults.string(forKey: "scope.accent") ?? "") ?? .aurora,
                    haptics: defaults.object(forKey: "scope.haptics") as? Bool ?? true,
                    liveTiles: defaults.object(forKey: "engine.tiles") as? Bool ?? true)
    }

    @MainActor func apply() {
        let defaults = UserDefaults.standard
        defaults.set(theme.rawValue, forKey: "scope.appearance")
        defaults.set(accent.rawValue, forKey: "scope.accent")
        defaults.set(haptics, forKey: "scope.haptics")
        defaults.set(liveTiles, forKey: "engine.tiles")
    }
}

private enum StyleIssue: Error {
    case unavailable, invalid, conflict, changed, localChanges
    var explanation: String {
        switch self {
        case .unavailable: return "Файл недоступен. Проверьте подключение и доступ в «Файлах». При необходимости отвяжите файл и выберите его заново."
        case .invalid: return "Нужен файл оформления Go Bull Smart Engine без изменений структуры. Создайте новый файл на первом устройстве."
        case .conflict: return "Обнаружены разные версии файла. Разрешите конфликт в «Файлах» или создайте отдельную копию оформления."
        case .changed: return "После просмотра файл или местные настройки изменились. Сравните их ещё раз."
        case .localChanges: return "На устройстве есть свои изменения. Выберите чтение или запись и сравните обе версии."
        }
    }
}

private struct StyleDocument: FileDocument, Codable, Equatable, Sendable {
    static let readableContentTypes: [UTType] = [.json]
    private static let format = "GoBullSmartEngine.Appearance.v1"
    private static let limit = 4096
    private let schema: String
    let fileID: UUID
    let revision: Int
    let values: StyleValues

    init(values: StyleValues, previous: Self? = nil) {
        schema = Self.format
        fileID = previous?.fileID ?? UUID()
        revision = (previous?.revision ?? 0) + 1
        self.values = values
    }

    init(configuration: ReadConfiguration) throws {
        guard let data = configuration.file.regularFileContents else { throw StyleIssue.invalid }
        self = try Self.checked(data)
    }

    func fileWrapper(configuration: WriteConfiguration) throws -> FileWrapper {
        try FileWrapper(regularFileWithContents: encoded())
    }

    private func encoded() throws -> Data {
        let encoder = JSONEncoder()
        encoder.outputFormatting = [.sortedKeys]
        return try encoder.encode(self)
    }

    // Only the canonical file generated here is accepted. Even duplicate and unknown keys fail closed.
    private static func checked(_ data: Data) throws -> Self {
        guard data.count <= limit, let file = try? JSONDecoder().decode(Self.self, from: data),
              file.schema == format, (1...Int.max - 1).contains(file.revision),
              try file.encoded() == data else { throw StyleIssue.invalid }
        return file
    }

    private static func inspect(_ url: URL) throws -> Self {
        let attrs = try url.resourceValues(forKeys: [.fileSizeKey, .isRegularFileKey, .isSymbolicLinkKey,
                                                       .ubiquitousItemHasUnresolvedConflictsKey])
        guard attrs.ubiquitousItemHasUnresolvedConflicts != true,
              NSFileVersion.unresolvedConflictVersionsOfItem(at: url)?.isEmpty != false else {
            throw StyleIssue.conflict
        }
        guard attrs.isRegularFile == true, attrs.isSymbolicLink != true,
              let count = attrs.fileSize, (1...limit).contains(count) else { throw StyleIssue.invalid }
        let file = try FileHandle(forReadingFrom: url)
        defer { try? file.close() }
        guard let data = try file.read(upToCount: limit + 1), data.count == count else { throw StyleIssue.invalid }
        return try checked(data)
    }

    static func coordinate(_ url: URL, expected: Self?, replacingWith values: StyleValues?) throws -> Self {
        let coordinator = NSFileCoordinator(filePresenter: nil)
        var coordinationError: NSError?
        var outcome: Result<Self, Error>?
        func access(_ location: URL) {
            outcome = Result {
                let current = try inspect(location)
                if let expected, current != expected { throw StyleIssue.changed }
                guard let values else { return current }
                guard expected != nil, current.revision < Int.max - 1 else { throw StyleIssue.invalid }
                let replacement = Self(values: values, previous: current)
                try replacement.encoded().write(to: location, options: .atomic)
                return replacement
            }
        }
        if values != nil {
            coordinator.coordinate(writingItemAt: url, options: .forReplacing, error: &coordinationError, byAccessor: access)
        } else {
            coordinator.coordinate(readingItemAt: url, options: [], error: &coordinationError, byAccessor: access)
        }
        guard coordinationError == nil, let outcome else { throw StyleIssue.unavailable }
        return try outcome.get()
    }
}

// iOS grants implicit security scope to URLs opened with the document picker. The bookmark
// stays local and is refreshed while access is held. Never coordinate iCloud I/O on the UI thread.
private struct StyleAccess: Sendable {
    let bookmark: Data
    let name: String
    let file: StyleDocument

    enum Source: Sendable {
        case picker(URL)
        case saved(Data)
    }

    static func open(_ source: Source, expected: StyleDocument? = nil,
                     writing values: StyleValues? = nil) async throws -> Self {
        try await withCheckedThrowingContinuation { continuation in
            DispatchQueue.global(qos: .utility).async {
                continuation.resume(with: Result {
                    let url: URL
                    switch source {
                    case .picker(let picked):
                        url = picked
                    case .saved(let data):
                        var stale = false
                        url = try URL(resolvingBookmarkData: data, options: [.withoutUI], relativeTo: nil,
                                      bookmarkDataIsStale: &stale)
                    }
                    guard url.isFileURL, url.startAccessingSecurityScopedResource() else { throw StyleIssue.unavailable }
                    defer { url.stopAccessingSecurityScopedResource() }
                    let file = try StyleDocument.coordinate(url, expected: expected, replacingWith: values)
                    let bookmark = try url.bookmarkData(options: .minimalBookmark, includingResourceValuesForKeys: nil,
                                                        relativeTo: nil)
                    return Self(bookmark: bookmark, name: url.lastPathComponent, file: file)
                })
            }
        }
    }
}

private struct StyleReview: Identifiable {
    let id = UUID()
    let local: StyleValues
    let remote: StyleDocument
    let writing: Bool
    let changedElsewhere: Bool
}

@MainActor
final class AppearanceSync: ObservableObject {
    static let shared = AppearanceSync()
    private static let key = "engine.appearance.link.v1"

    private struct Link: Codable {
        var bookmark: Data
        var name: String
        var last: StyleDocument
        var automatic: Bool
    }

    @Published private var link: Link?
    @Published fileprivate var review: StyleReview?
    @Published fileprivate var message: String?
    @Published fileprivate private(set) var busy = false

    fileprivate var name: String? { link?.name }
    fileprivate var automatic: Bool {
        get { link?.automatic ?? false }
        set {
            guard !busy, var current = link else { return }
            current.automatic = newValue
            store(current)
        }
    }

    private init() {
        if let data = UserDefaults.standard.data(forKey: Self.key) {
            link = try? JSONDecoder().decode(Link.self, from: data)
        }
    }

    private func store(_ value: Link) {
        guard let data = try? JSONEncoder().encode(value) else { return }
        UserDefaults.standard.set(data, forKey: Self.key)
        link = value
    }

    func unlink() {
        UserDefaults.standard.removeObject(forKey: Self.key)
        link = nil
        review = nil
        message = "Связь отключена. Файл и оформление на этом устройстве сохранены."
    }

    private func perform(_ operation: () async throws -> Void) async {
        guard !busy, review == nil else { return }
        busy = true
        message = nil
        defer { busy = false }
        do { try await operation() }
        catch { message = ((error as? StyleIssue) ?? .unavailable).explanation }
    }

    fileprivate func select(_ url: URL) async {
        await perform {
            guard link == nil else { return }
            let initial = try await StyleAccess.open(.picker(url))
            store(Link(bookmark: initial.bookmark, name: initial.name, last: initial.file, automatic: false))
            message = "Файл выбран. Нажмите «Прочитать» для сравнения и применения оформления."
        }
    }

    fileprivate func compare(writing: Bool) async {
        await perform {
            guard var current = link else { return }
            let result = try await StyleAccess.open(.saved(current.bookmark))
            guard link != nil else { return }
            guard current.last.fileID == result.file.fileID else { throw StyleIssue.conflict }
            current.bookmark = result.bookmark
            current.name = result.name
            store(current)
            if result.file.values == .local {
                current.last = result.file
                store(current)
                message = "Оформление совпадает. Запись не требуется."
                return
            }
            review = StyleReview(local: .local, remote: result.file, writing: writing,
                                 changedElsewhere: current.last != result.file)
        }
    }

    fileprivate func confirm(_ item: StyleReview) async {
        guard review?.id == item.id else { return }
        review = nil
        await perform {
            guard let current = link, item.local == .local else { throw StyleIssue.changed }
            let result = try await StyleAccess.open(.saved(current.bookmark), expected: item.remote,
                                                    writing: item.writing ? item.local : nil)
            guard link != nil else { return }
            if !item.writing {
                guard item.local == .local else { throw StyleIssue.changed }
                result.file.values.apply()
            }
            store(Link(bookmark: result.bookmark, name: result.name, last: result.file, automatic: current.automatic))
            message = item.writing ? "Файл обновлён." : "Оформление применено."
        }
    }

    func refreshIfEnabled() async {
        guard automatic else { return }
        await perform {
            guard let current = link, current.automatic else { return }
            let result = try await StyleAccess.open(.saved(current.bookmark))
            guard automatic, !Task.isCancelled else { return }
            let remote = result.file
            guard remote.fileID == current.last.fileID else { throw StyleIssue.conflict }
            guard remote == current.last || remote.revision > current.last.revision else { throw StyleIssue.conflict }
            if remote.values != .local {
                guard current.last.values == .local else { throw StyleIssue.localChanges }
                remote.values.apply()
                message = "Оформление обновлено из файла."
            }
            store(Link(bookmark: result.bookmark, name: result.name, last: remote, automatic: true))
        }
    }
}

struct AppearanceSyncView: View {
    @ObservedObject private var sync = AppearanceSync.shared
    @State private var document: StyleDocument?
    @State private var exporting = false
    @State private var choosing = false
    @State private var confirmUnlink = false

    var body: some View {
        Form {
            Section {
                Label("Оформление на устройствах", systemImage: "icloud")
                    .font(.title2.weight(.light))
                Text("Передаются только тема, цвет акцента, виброотклик и анимация живых плиток. Фотографии, профили, адреса серверов, подписки, пароли и ключи в файл не попадают.")
                    .font(.subheadline)
            }
            if let name = sync.name {
                Section {
                    Label { Text(verbatim: name) } icon: { Image(systemName: "doc") }
                    Button { Task { await sync.compare(writing: false) } } label: {
                        Label("Прочитать", systemImage: "icloud.and.arrow.down")
                    }
                    Button { Task { await sync.compare(writing: true) } } label: {
                        Label("Записать в файл", systemImage: "icloud.and.arrow.up")
                    }
                    Toggle("Читать при входе", isOn: $sync.automatic)
                } footer: {
                    Text("При открытии приложения новая версия применяется только при отсутствии местных изменений. Запись всегда требует подтверждения. Дождитесь синхронизации iCloud Drive перед записью с другого устройства.")
                }
                Section {
                    Button("Отвязать файл", role: .destructive) { confirmUnlink = true }
                }
            } else {
                Section {
                    Button {
                        document = StyleDocument(values: .local)
                        exporting = true
                    } label: {
                        Label("Создать файл…", systemImage: "doc.badge.plus")
                    }
                    Button { choosing = true } label: {
                        Label("Выбрать файл…", systemImage: "folder")
                    }
                } footer: {
                    Text("На первом устройстве создайте новый файл в iCloud Drive. Затем на каждом устройстве, включая первое, выберите этот файл через «Файлы». Локальная копия останется только на устройстве.")
                }
            }
            if sync.busy { ProgressView("Обращаемся к файлу…") }
            if let message = sync.message { Text(message).font(.callout) }
        }
        .disabled(sync.busy)
        .modifier(ScopeSettingsBackground())
        .navigationTitle("Синхронизация")
        .fileExporter(isPresented: $exporting, document: document, contentType: .json,
                      defaultFilename: "Go-Bull-Style-" + String(document?.fileID.uuidString.prefix(8) ?? "")) { result in
            document = nil
            switch result {
            case .success: sync.message = "Файл создан. Выберите его для постоянного доступа."
            case .failure: sync.message = "Не удалось создать файл. Проверьте доступ к выбранной папке."
            }
        }
        .fileImporter(isPresented: $choosing, allowedContentTypes: [.json]) { result in
            switch result {
            case .success(let url): Task { await sync.select(url) }
            case .failure: sync.message = "Не удалось открыть выбранный файл."
            }
        }
        .confirmationDialog("Отвязать файл на этом устройстве?", isPresented: $confirmUnlink, titleVisibility: .visible) {
            Button("Отвязать", role: .destructive) { sync.unlink() }
            Button("Отмена", role: .cancel) {}
        } message: { Text("Авточтение отключится. Файл останется в «Файлах».") }
        .sheet(item: $sync.review) { item in
            NavigationStack {
                Form {
                    if item.changedElsewhere {
                        Label("Файл изменился после последней синхронизации. Проверьте обе версии перед заменой.", systemImage: "exclamationmark.triangle")
                    }
                    summary("На устройстве", values: item.local)
                    summary("В файле", values: item.remote.values)
                    Section {
                        Button(role: item.writing ? .destructive : nil) {
                            Task { await sync.confirm(item) }
                        } label: {
                            Text(item.writing ? "Заменить оформление в файле" : "Применить на этом устройстве")
                        }
                    } footer: {
                        Text(item.writing ? "Другие устройства смогут прочитать новую версию." : "Местные настройки оформления будут заменены.")
                    }
                }
                .navigationTitle("Сравнение")
                .toolbar {
                    ToolbarItem(placement: .cancellationAction) { Button("Отмена") { sync.review = nil } }
                }
            }
        }
    }

    private func summary(_ title: String, values: StyleValues) -> some View {
        Section(title) {
            LabeledContent("Тема", value: values.theme.title)
            LabeledContent("Акцент", value: values.accent.title)
            LabeledContent("Виброотклик", value: values.haptics ? "Вкл." : "Выкл.")
            LabeledContent("Живые плитки", value: values.liveTiles ? "Вкл." : "Выкл.")
        }
    }
}
#endif
