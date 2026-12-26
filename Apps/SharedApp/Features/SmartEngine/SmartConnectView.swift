#if os(iOS)
import SwiftUI
import Foundation
import ProfileLibrary
import DomainModels
import DesignSystem

@MainActor
enum SmartPreferences {
    static func endpointKey(_ id: UUID) -> String { "engine.check." + id.uuidString }
    static func address(_ profile: Profile) -> String? {
        guard let value = UserDefaults.standard.string(forKey: endpointKey(profile.id)),
              SmartCheckPlan.allowed(value) else { return nil }
        return value
    }

    /// Keep a representative subset from independent domains before filling duplicates.
    /// No endpoints, account tokens or UI names are part of the history keys.
    static func plan(_ profile: Profile, selection: ServerSelectionPlan) -> SmartCheckPlan? {
        let full = address(profile)
        let recover = UserDefaults.standard.object(forKey: "engine.recovery") as? Bool ?? true
        guard full != nil || recover else { return nil }
        let url = full ?? SmartCheckPlan.recoveryURL
        var unique: [SmartCheckPlan.Member] = []
        var rest: [SmartCheckPlan.Member] = []
        var domains = Set<String>()
        let ordered = profile.outbounds.filter { ScopeCountry.favorite(profile, $0) }
            + profile.outbounds.filter { !ScopeCountry.favorite(profile, $0) }
        for item in ordered {
            guard let tag = selection.members[item.tag] else { continue }
            let key = ScopeCountry.key(profile, item)
            let member = SmartCheckPlan.Member(tag: tag, key: key)
            let suffix = item.server.host.lowercased().split(separator: ".").suffix(2).joined(separator: ".")
            let family = (ScopeCountry.code(profile, item) ?? "") + "|" + suffix
            if domains.insert(family).inserted { unique.append(member) }
            else if rest.count < 48 { rest.append(member) }
            if unique.count == 48 { break }
        }
        let members = Array((unique + rest).prefix(48))
        guard !members.isEmpty else { return nil }
        let defaults = UserDefaults.standard
        return SmartCheckPlan(group: selection.group, url: url, members: members,
                              automaticMember: selection.automaticMember,
                              recheck: full != nil && (defaults.object(forKey: "engine.pathCheck") as? Bool ?? true),
                              economical: defaults.bool(forKey: "engine.economy"), recovery204: full == nil, recover: recover)
    }
}

struct SmartConnectView: View {
    @EnvironmentObject private var library: ProfileLibraryModel
    @EnvironmentObject private var tunnel: TunnelController
    @AppStorage("engine.recovery") private var recovery = true
    @AppStorage("engine.pathCheck") private var onPath = true
    @AppStorage("engine.economy") private var economy = false
    @State private var endpoint = ""
    @State private var confirm = false
    @State private var filter = ""
    @State private var revision = 0
    @State private var applying = false
    @State private var notice: String?
    var body: some View {
        List {
            if let profile = library.selectedProfile {
                Section {
                    Text(verbatim: profile.name).font(.headline)
                    NavigationLink("Выбор ядра") { ScopeEngineView() }
                    NavigationLink("Автоподключение и доверенные сети") { AutomationScreen() }
                    if library.isSubscription(profile) {
                        NavigationLink("Источник подписки") { ScopeSourceView(profileID: profile.id) }
                    }
                }
                if AutomaticGroup.applies(to: profile) {
                    Section {
                        Button { select(.automatic, profile) } label: {
                            Label("Автоматический выбор", systemImage: library.choice(of: profile.id) == .automatic
                                  ? "checkmark.circle.fill" : "circle")
                        }
                        .disabled(applying)
                        if let value = library.smartResult, value.reachable {
                            Text("Есть ответ HTTPS 204. Передача 64 КиБ не проверялась.")
                        } else if let value = library.smartResult {
                            Text(value.verified ? "Проверено 64 КиБ · \(value.elapsedMs) мс" : "Нет подтверждённого ответа. Выбор оставлен ядру.")
                        }
                        NavigationLink("Network Doctor") { SmartDoctorView() }
                    } footer: {
                        Text("Авто выбирает узел внутри одного профиля. Выбор Xray или Mihomo задаётся отдельно. Ручной выбор сервера имеет приоритет.")
                    }
                    Section {
                        Toggle("Восстановление при зависании", isOn: $recovery)
                    } footer: {
                        Text("В режиме «Авто» после длительной отправки без ответа клиент проверит до трёх узлов. Он использует разрешённый адрес 64 КиБ либо штатный HTTPS-тест www.gstatic.com с ответом 204. Смена действует для новых соединений. Вручную выбранный узел сохраняется. Изменения вступят в силу при следующем подключении.")
                    }
                    Section {
                        if let current = SmartPreferences.address(profile), let host = URL(string: current)?.host {
                            LabeledContent("Разрешённый адрес", value: host)
                            Button("Отключить проверку", role: .destructive) {
                                UserDefaults.standard.removeObject(forKey: SmartPreferences.endpointKey(profile.id))
                                endpoint = ""
                                notice = "Применится при следующем подключении из приложения."
                            }
                        }
                        if let suggestion = profile.sourceInfo?.testURL {
                            Button("Вставить адрес из подписки") { endpoint = suggestion.absoluteString }
                        }
                        TextField("https://probe.example.org/scope-probe", text: $endpoint)
                            .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                        Button("Разрешить проверку…") { confirm = true }
                            .disabled(!SmartCheckPlan.allowed(endpoint))
                        Toggle("Повторять при смене сети", isOn: $onPath)
                        Toggle("Экономия трафика", isOn: $economy)
                        if let notice { Text(LocalizedStringKey(notice)).foregroundStyle(.secondary) }
                    } header: {
                        Text("Подтверждение маршрута")
                    } footer: {
                        Text("Нужен специальный HTTPS-адрес без токена и параметров. В режиме «Авто» клиент проверяет до восьми узлов за 2,8 с. Один ответ занимает 64 КиБ. В экономном режиме проверяются до трёх узлов. Без адреса работает штатный выбор ядра. Изменения вступят в силу при следующем подключении из приложения.")
                    }
                    .confirmationDialog("Разрешить запросы к этому адресу?", isPresented: $confirm, titleVisibility: .visible) {
                        Button("Разрешить для этого профиля") {
                            guard SmartCheckPlan.allowed(endpoint) else { return }
                            UserDefaults.standard.set(endpoint, forKey: SmartPreferences.endpointKey(profile.id))
                            notice = "Адрес сохранён. Переподключитесь в режиме «Авто»."
                        }
                        Button("Отмена", role: .cancel) {}
                    } message: { Text(verbatim: endpoint) }
                }
                Section("Серверы и страны") {
                    TextField("Страна или имя узла", text: $filter)
                    let matches = servers(profile)
                    ForEach(matches, id: \.tag) { outbound in
                        HStack {
                            Button { select(.server(tag: outbound.tag), profile) } label: {
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(verbatim: ProfileLibraryModel.name(of: outbound)).lineLimit(2)
                                    Text(verbatim: ScopeCountry.label(profile, outbound)).font(.caption).foregroundStyle(.secondary)
                                }
                            }.disabled(applying)
                            Spacer()
                            if library.choice(of: profile.id) == .server(tag: outbound.tag) { Image(systemName: "checkmark") }
                            Button {
                                ScopeCountry.toggle(profile, outbound)
                                revision &+= 1
                            } label: {
                                Image(systemName: ScopeCountry.favorite(profile, outbound) ? "star.fill" : "star")
                                    .frame(width: 44, height: 44)
                            }.accessibilityLabel("Избранное")
                        }.buttonStyle(.borderless)
                    }
                    if matches.isEmpty { Text("Нет подходящих серверов") }
                }
                if let error = library.selectionError { Text(error).foregroundStyle(.secondary) }
            } else {
                NavigationLink("Добавить профиль") { ProfilesScreen() }
            }
        }
        .onChange(of: library.selectedProfileID, initial: true) {
            endpoint = library.selectedProfile.flatMap { SmartPreferences.address($0) } ?? ""
            notice = nil
            filter = ""
        }
        .modifier(ScopeSettingsBackground())
        .navigationTitle("Smart Connect")
        .navigationBarTitleDisplayMode(.inline)
    }
    private func servers(_ profile: Profile) -> [Outbound] {
        _ = revision
        let matches = profile.outbounds.filter { item in
            filter.isEmpty || item.name.localizedCaseInsensitiveContains(filter)
                || ScopeCountry.label(profile, item).localizedCaseInsensitiveContains(filter)
                || (ScopeCountry.code(profile, item) ?? "").localizedCaseInsensitiveContains(filter)
        }
        return matches.filter { ScopeCountry.favorite(profile, $0) } + matches.filter { !ScopeCountry.favorite(profile, $0) }
    }
    private func select(_ choice: ServerChoice, _ profile: Profile) {
        applying = true
        Task {
            defer { applying = false }
            await library.choose(choice, inProfile: profile.id, tunnel: tunnel)
            if choice == .automatic, tunnel.phase == .connected, tunnel.currentStart?.request.smartCheck?.recovery204 == false {
                await library.recheckSmart(tunnel: tunnel)
            }
        }
    }
}
#endif
