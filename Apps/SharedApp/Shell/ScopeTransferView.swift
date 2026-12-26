#if os(iOS) || os(tvOS)
import SwiftUI
import CryptoKit
import Network
import ProfileLibrary
import RoutingPolicy

/// A temporary local transfer. Bonjour advertises only a random session name.
/// Only ciphertext travels on the wire. The key must be shared separately.
@MainActor
final class ScopeTransfer: ObservableObject {
    @Published var note = ""
    @Published var offers: [NWEndpoint] = []
    @Published var key = ""
    @Published var received: Data?
    @Published var active = false
    private var listener: NWListener?
    private var browser: NWBrowser?
    private var connection: NWConnection?
    private var expiry: Task<Void, Never>?
    private let service = "_gbscope._tcp"
    private var payload: Data?
    private static let configHeader = Data("SCOPE-CONF-1\n".utf8)
    private let limit = ScopeArchive.maximumBytes

    private func start() {
        stop()
        active = true
        expiry = Task { [weak self] in
            do { try await Task.sleep(for: .seconds(180)) } catch { return }
            self?.stop("Сеанс завершён по таймеру.")
        }
    }

    func stop(_ message: String = "") {
        expiry?.cancel()
        connection?.cancel()
        browser?.cancel()
        listener?.cancel()
        browser = nil
        connection = nil
        listener = nil
        active = false
        payload = nil
        received = nil
        offers = []
        key = ""
        note = message
    }

    #if os(iOS)
    func send(file: URL?, library: ProfileLibraryModel) {
        start()
        let name = "Scope-" + UUID().uuidString.prefix(6)
        do {
            key = ScopeArchive.newKey()
            if let file {
                let plain = try Data(contentsOf: file)
                guard let secret = Data(base64Encoded: key), plain.count < limit - 128,
                      let box = try AES.GCM.seal(plain, using: SymmetricKey(data: secret),
                                                 authenticating: Self.configHeader).combined else { throw Failure.invalid }
                payload = Self.configHeader + box
            } else {
                payload = try library.scopeArchive(key: key, includeConfiguration: true)
            }
            let parameters = NWParameters.tcp
            parameters.requiredInterfaceType = .wifi
            let server = try NWListener(using: parameters)
            listener = server
            server.service = .init(name: String(name), type: service)
            server.stateUpdateHandler = { [weak self, weak server] state in
                Task { @MainActor in
                    guard let self, let server, self.listener === server else { return }
                    switch state {
                    case .ready: self.note = "На принимающем устройстве выберите \(name)."
                    case .failed: self.stop("Не удалось открыть сеанс. Проверьте Wi-Fi и доступ к локальной сети.")
                    default: break
                    }
                }
            }
            server.newConnectionHandler = { [weak self, weak server] client in
                Task { @MainActor in
                    guard let self, let server, self.listener === server,
                          self.connection == nil, let bytes = self.payload else { client.cancel(); return }
                    self.connection = client
                    client.start(queue: .main)
                    client.send(content: bytes, contentContext: .finalMessage, isComplete: true, completion: .contentProcessed { [weak self, weak client] error in
                        Task { @MainActor in
                            guard let self, let client, self.connection === client else { return }
                            if error != nil { self.stop("Передача прервана."); return }
                            self.listener?.cancel()
                            self.listener = nil
                            self.payload = nil
                            self.note = "Архив отправлен. Введите ключ на втором устройстве."
                        }
                    })
                }
            }
            server.start(queue: .main)
        } catch { stop("Не удалось подготовить зашифрованный файл.") }
    }
    #endif

    func browse() {
        start()
        note = "Поиск устройств в локальной сети…"
        let finder = NWBrowser(for: .bonjour(type: service, domain: nil), using: .tcp)
        browser = finder
        finder.browseResultsChangedHandler = { [weak self, weak finder] results, _ in
            Task { @MainActor in
                guard let self, let finder, self.browser === finder else { return }
                self.offers = results.map(\.endpoint).sorted { $0.debugDescription < $1.debugDescription }
            }
        }
        finder.stateUpdateHandler = { [weak self, weak finder] state in
            Task { @MainActor in
                guard let self, let finder, self.browser === finder else { return }
                if case .failed = state { self.stop("Проверьте доступ к локальной сети.") }
            }
        }
        finder.start(queue: .main)
    }

    func fetch(_ endpoint: NWEndpoint) {
        browser?.cancel()
        browser = nil
        offers = []
        note = "Получение архива…"
        let client = NWConnection(to: endpoint, using: .tcp)
        connection = client
        client.start(queue: .main)
        receive(client, buffer: Data())
    }

    private func receive(_ client: NWConnection, buffer: Data) {
        client.receive(minimumIncompleteLength: 1, maximumLength: 128 * 1024) { [weak self, weak client] bytes, _, end, error in
            Task { @MainActor in
                guard let self, let client, self.connection === client else { return }
                var data = buffer
                if let bytes { data.append(bytes) }
                guard data.count <= self.limit, error == nil else { self.stop("Сбой передачи или превышен лимит размера."); return }
                if end {
                    client.cancel()
                    self.connection = nil
                    self.received = data
                    self.note = "Введите ключ с экрана отправителя."
                } else { self.receive(client, buffer: data) }
            }
        }
    }

    enum Failure: Error { case invalid }

    func restore(library: ProfileLibraryModel) {
        guard let received else { return }
        do {
            if received.starts(with: Self.configHeader) {
                guard let data = Data(base64Encoded: key.trimmingCharacters(in: .whitespacesAndNewlines)),
                      data.count == 32 else { throw Failure.invalid }
                let box = try AES.GCM.SealedBox(combined: received.dropFirst(Self.configHeader.count))
                let plain = try AES.GCM.open(box, using: SymmetricKey(data: data), authenticating: Self.configHeader)
                #if os(iOS)
                try library.routing.importConfiguration(data: plain, name: "Wi-Fi")
                #else
                let decoded = try ScopeConfiguration.decode(plain)
                library.routing.update { $0 = decoded }
                #endif
                stop("Конфигурация получена.")
            } else {
                stop(try library.restoreScopeArchive(received, key: key))
            }
        } catch { note = "Проверьте ключ и формат архива." }
    }
}

struct ScopeTransferView: View {
    @StateObject private var transfer = ScopeTransfer()
    @EnvironmentObject private var library: ProfileLibraryModel
    @EnvironmentObject private var tunnel: TunnelController
    @Environment(\.scenePhase) private var scene
    var file: URL? = nil

    var body: some View {
        List {
            Section {
                if !transfer.active {
                    #if os(iOS)
                    Button(file == nil ? "Передать профили и настройки" : "Передать конфигурацию") {
                        transfer.send(file: file, library: library)
                    }
                    #endif
                    Button("Принять по Wi-Fi") { transfer.browse() }
                } else {
                    ForEach(transfer.offers, id: \.self) { offer in
                        if case let .service(name, _, _, _) = offer {
                            Button(name) { transfer.fetch(offer) }
                        }
                    }
                    if transfer.received != nil {
                        SecureField("Ключ архива", text: $transfer.key)
                            .autocorrectionDisabled()
                        Button("Импортировать на устройство") { transfer.restore(library: library) }
                            .disabled(transfer.key.isEmpty || tunnel.phase.action != .connect)
                    } else if !transfer.key.isEmpty {
                        Text(transfer.key).font(.body.monospaced()).privacySensitive()
                    }
                    Button("Завершить сеанс", role: .cancel) { transfer.stop() }
                }
                if !transfer.note.isEmpty { Text(transfer.note) }
            } footer: {
                Text("Откройте Go Bull Smart Engine на втором устройстве в той же сети. В течение трёх минут выберите сеанс и введите ключ. Ключ даёт доступ к содержимому архива, включая секреты серверов. При импорте отключите туннель.")
            }
        }
        .navigationTitle("Передача по Wi-Fi")
        .onDisappear { transfer.stop() }
        .onChange(of: scene) { if scene == .background { transfer.stop() } }
    }
}
#endif
