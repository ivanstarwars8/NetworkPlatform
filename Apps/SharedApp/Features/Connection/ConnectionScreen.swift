// compiled on macOS CI, never run: Xcode 16.4, iOS/iPadOS, macOS, tvOS, visionOS, flavours XrayOnly,
// MihomoOnly and Dual, unsigned (CODE_SIGNING_ALLOWED=NO), GitHub Actions run 46079098963 (workflow apple.yml)
// (Changed from the file compiled on macOS CI in GitHub Actions run 46073714202: «Авто», live server switch.)
//
// Подключение (level Обычный): the horn connect control, the profile and server in use, and what went wrong.
// Live speed comes from the extension's byte counters, sampled once per second only while this screen is
// visible, the app is active and the tunnel is connected (the `.task` below ends otherwise). Nothing here sits
// in the packet path.

import DesignSystem
import DomainModels
import EngineSelection
import ProfileLibrary
import SwiftUI

struct ConnectionScreen: View {
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var library: ProfileLibraryModel
    @Environment(\.scenePhase) private var scenePhase

    @State private var meter = ThroughputMeter()
    @State private var throughput: Throughput?
    @State private var showingImport = false

    #if os(iOS)
    @State private var tilePage: ScopeTilePage?
    @State private var scan = false
    @State private var pendingQR = ""
    @State private var confirmQR = false
    #endif

    private var phase: ConnectionPhase { tunnel.phase }

    /// Sampling runs only for this combination; any change restarts or ends the task.
    private var sampling: Bool { phase.showsThroughput && scenePhase == .active }

    /// The engine's group report is read only for this combination.
    private var readsEngine: Bool {
        phase == .connected && scenePhase == .active && library.running?.plan != nil
            && library.running?.profileID == library.selectedProfileID
    }

    var body: some View {
        List {
            #if os(iOS)
            Section {
                ScopeTiles(phase: phase, throughput: throughput, showingImport: $showingImport, page: $tilePage)
                    .listRowBackground(Color.clear)
                    .listRowInsets(EdgeInsets(top: 6, leading: 16, bottom: 12, trailing: 16))
                    .listSectionSeparator(.hidden)
                    .plainListRow()
            }
            if library.selectedProfile != nil { profileSection }
            if let profile = library.selectedProfile {
                EngineChoiceSection(profile: profile, isLocked: phase.action != .connect)
            }
            #else
            Section {
                HornConnectControl(
                    phase: phase,
                    throughput: throughput,
                    isEnabled: phase.action != .connect || library.connectBlocker == nil,
                    disabledHint: library.connectBlocker
                ) {
                    Task { await tunnel.performPrimaryAction(library: library) }
                }
                .padding(.vertical, CGFloat(Spacing.l))
                .listRowBackground(Color.clear)
                .plainListRow()
            }

            if library.profiles.isEmpty {
                Section {
                    EmptyStateView(
                        title: "Профилей пока нет",
                        message: "Добавьте ссылку на сервер или адрес подписки — и можно подключаться.",
                        actionTitle: "Добавить профиль"
                    ) {
                        showingImport = true
                    }
                    .listRowBackground(Color.clear)
                    .plainListRow()
                }
            } else {
                profileSection
            }

            #endif
            let messages = self.messages
            if !messages.isEmpty {
                Section {
                    ForEach(Array(messages.enumerated()), id: \.offset) { _, message in
                        MessageRow(message.kind, message.text).bykRow()
                    }
                } header: {
                    SectionHeader("Сообщения")
                }
            }
        }
        .bykGroupedList()
        #if os(iOS)
        .listStyle(.plain)
        .navigationDestination(item: $tilePage) { $0.destination }
        .navigationTitle("GO BULL Scope")
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button { scan = true } label: { Label("Сканировать", systemImage: "qrcode.viewfinder") }
            }
            ToolbarItem(placement: .topBarTrailing) {
                Button { showingImport = true } label: { Label("Добавить профиль", systemImage: "plus") }
            }
        }
        .sheet(isPresented: $scan, onDismiss: { confirmQR = !pendingQR.isEmpty }) {
            ScopeQRScanner { pendingQR = $0 }
        }
        .alert("Импортировать профиль?", isPresented: $confirmQR) {
            Button("Отмена", role: .cancel) { pendingQR = "" }
            Button("Импортировать") {
                let text = pendingQR
                pendingQR = ""
                Task { _ = await library.importText(text) }
            }
        } message: {
            if let host = (try? ScopeProviderLink.parse(pendingQR))?.host {
                Text("Загрузить подписку с \(host)?")
            } else {
                Text("Адрес подписки будет запрошен по сети. Продолжайте только для доверенного QR-кода.")
            }
        }
        #else
        .navigationTitle("Подключение")
        #endif
        .sheet(isPresented: $showingImport) {
            ImportView(isPresented: $showingImport)
                .environmentObject(library)
        }
        .task(id: sampling) {
            await sampleTraffic()
        }
        .task(id: readsEngine) {
            // Which server «Авто» uses: the engine's report, about every 10 s while this screen is visible.
            guard readsEngine else { return }
            while !Task.isCancelled {
                await library.refreshEngineMeasurements(tunnel: tunnel)
                try? await Task.sleep(for: .seconds(10))
            }
        }
    }

    // MARK: Profile and server

    @ViewBuilder private var profileSection: some View {
        let busy = phase.action == .disconnect || phase.action == .none
        Section {
            Picker(selection: profileSelection) {
                ForEach(library.profiles, id: \.id) { profile in
                    Text(profile.name).tag(Optional(profile.id))
                }
            } label: {
                Text("Профиль").font(.bykBody)
            }
            .disabled(busy)
            .bykRow()

            if let profile = library.selectedProfile, profile.outbounds.count > 1 {
                let live = library.switchesLive(profile.id, tunnel: tunnel)
                Picker(selection: serverSelection(of: profile)) {
                    if AutomaticGroup.applies(to: profile) {
                        Text("Авто").tag(ServerChoice.automatic)
                    }
                    ForEach(profile.outbounds, id: \.tag) { outbound in
                        Text(ProfileLibraryModel.name(of: outbound)).tag(ServerChoice.server(tag: outbound.tag))
                    }
                } label: {
                    Text("Сервер").font(.bykBody)
                }
                .disabled(busy && !live)
                .bykRow()

                if let current = currentServerName(profile) {
                    ValueRow("Сейчас через", value: current).bykRow()
                }
            }

            if let profile = library.selectedProfile, library.availableEngines.count > 1 {
                ValueRow("Движок", value: engineLine(for: profile)).bykRow()
            }
        } header: {
            SectionHeader("Маршрут")
        } footer: {
            if let profile = library.selectedProfile, busy {
                Text(library.switchesLive(profile.id, tunnel: tunnel)
                     ? "Сервер переключается сразу, без переподключения. Профиль меняется после отключения."
                     : "Профиль и сервер меняются после отключения.")
                    .font(.bykFootnote)
                    .foregroundStyle(Color.bykSecondaryInk)
            }
        }
    }

    private var profileSelection: Binding<UUID?> {
        Binding(
            get: { library.selectedProfileID },
            set: { id in if let id = id { library.select(id) } }
        )
    }

    private func serverSelection(of profile: Profile) -> Binding<ServerChoice> {
        Binding(
            get: {
                AutomaticGroup.applies(to: profile)
                    ? library.choice(of: profile.id)
                    : .server(tag: profile.selectedTag ?? profile.outbounds.first?.tag ?? "")
            },
            set: { choice in Task { await library.choose(choice, inProfile: profile.id, tunnel: tunnel) } }
        )
    }

    /// The server the engine reports for the running profile, with «Авто» chosen; nothing when it did not say.
    private func currentServerName(_ profile: Profile) -> String? {
        guard phase == .connected, let running = library.running, running.profileID == profile.id,
              !running.pinned, let tag = running.currentTag, let outbound = profile.outbound(tagged: tag) else { return nil }
        return ProfileLibraryModel.name(of: outbound)
    }

    /// The engine running now (when this profile is up) or the one the next start will use.
    private func engineLine(for profile: Profile) -> String {
        _ = library.engineChoiceRevision
        if let start = tunnel.currentStart, start.attempt.profileID == profile.id, phase.action != .connect {
            let name = start.attempt.engine.displayName
            return start.attempt.origin == .rollback ? "\(name), последняя рабочая настройка" : name
        }
        let decision = library.engineDecision(for: profile)
        guard let engine = decision.engine else { return "не подходит ни один" }
        return decision.preference == .automatic ? "Авто: \(engine.displayName)" : engine.displayName
    }

    // MARK: Messages

    private var messages: [(kind: MessageKind, text: String)] {
        var list: [(kind: MessageKind, text: String)] = []
        if let notice = tunnel.supervisorNotice { list.append((.warning, notice)) }
        if let error = tunnel.lastError { list.append((.error, error)) }
        if phase.action == .connect, library.compileNotices.isEmpty, let profile = library.selectedProfile {
            let decision = library.engineDecision(for: profile)
            if let engine = decision.engine, !decision.losses.isEmpty {
                let count = RussianPlural.phrase(decision.losses.count, one: "возможность", few: "возможности", many: "возможностей")
                list.append((.warning, "\(engine.displayName) не передаст \(count) профиля. Подробности — в профиле, раздел «Движок»."))
            }
        }
        if let error = library.lastError { list.append((.error, error)) }
        if let error = library.selectionError { list.append((.warning, error)) }
        if phase == .disconnected || phase == .notConfigured, let reason = tunnel.lastDisconnectError {
            list.append((.warning, "Туннель остановился: \(reason)"))
        }
        for notice in library.compileNotices {
            list.append((kind: notice.severity.messageKind, text: notice.text))
        }
        return list
    }

    // MARK: Live speed

    private func sampleTraffic() async {
        meter.reset()
        throughput = nil
        guard sampling else { return }
        while !Task.isCancelled {
            await tunnel.refreshTraffic()
            if let counters = tunnel.traffic {
                let sample = TrafficSample(
                    uplinkBytes: counters.uplinkBytes,
                    downlinkBytes: counters.downlinkBytes,
                    time: ProcessInfo.processInfo.systemUptime
                )
                if let measured = meter.add(sample) {
                    throughput = measured
                }
            }
            try? await Task.sleep(for: .seconds(1))
        }
    }
}

extension ProfileNotice.Severity {
    var messageKind: MessageKind {
        switch self {
        case .info: return .info
        case .warning: return .warning
        case .error: return .error
        }
    }
}

extension View {
    /// A list row without separators where the platform has them (the horn and empty state are not rows).
    func plainListRow() -> some View {
        #if os(iOS) || os(macOS) || os(visionOS)
        return self.listRowSeparator(.hidden)
        #else
        return self
        #endif
    }
}
