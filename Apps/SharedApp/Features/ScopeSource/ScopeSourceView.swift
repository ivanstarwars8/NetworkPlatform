// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
#if os(iOS)
import DomainModels
import EngineSelection
import ProfileLibrary
import SwiftUI

/// The host is always visible alongside the untrusted display name.
/// All side effects use a local confirmation, even for an already-known source.
struct ScopeSourceView: View {
    let profileID: UUID
    @EnvironmentObject private var library: ProfileLibraryModel
    @EnvironmentObject private var tunnel: TunnelController
    @Environment(\.openURL) private var openURL
    @Environment(\.locale) private var locale
    @Environment(\.colorScheme) private var scheme
    @AppStorage("scope.probe") private var probe = "CONNECT"
    @State private var pending: Request?
    @State private var busy = false
    @State private var report: String?

    private enum Action {
        case open(URL), configuration(URL), preference(EnginePreference), method(String), interval(SubscriptionInterval)
    }

    private struct Request: Identifiable {
        let id = UUID()
        let action: Action
        let question: String
        let detail: String
        let info: SubscriptionSourceInfo?
    }

    private func tr(_ ru: String, _ en: String) -> String {
        locale.language.languageCode?.identifier == "ru" ? ru : en
    }

    var body: some View {
        List {
            if let profile = library.profile(profileID), let url = SubscriptionManager.url(of: profile) {
                overview(profile, url: url)
                if let info = profile.sourceInfo {
                    usage(info)
                    announcements(info)
                    recommendations(info, profile: profile)
                }
                refresh
            } else {
                Text(tr("Выберите профиль с подпиской.", "Choose a subscription profile."))
                NavigationLink { ProfilesScreen() } label: { Label("Профили", systemImage: "square.stack.3d.up") }
            }
        }
        .navigationTitle(tr("Источник подписки", "Subscription source"))
        .navigationBarTitleDisplayMode(.inline)
        .scrollContentBackground(scheme == .dark ? .hidden : .automatic)
        .background(scheme == .dark ? Color.black : Color.clear)
        .alert(item: $pending) { request in
            Alert(title: Text(verbatim: request.question), message: Text(verbatim: request.detail),
                  primaryButton: .default(Text(tr("Продолжить", "Continue"))) { perform(request) },
                  secondaryButton: .cancel())
        }
    }

    private func overview(_ profile: Profile, url: URL) -> some View {
        Section {
            VStack(alignment: .leading, spacing: 10) {
                Label { Text(verbatim: url.host ?? "—") } icon: { Image(systemName: "network") }
                    .font(.subheadline.monospaced()).foregroundStyle(.secondary)
                Text(verbatim: profile.name).font(.largeTitle.weight(.light)).fixedSize(horizontal: false, vertical: true)
                if let name = profile.sourceInfo?.title, name != profile.name {
                    Text(verbatim: name).font(.headline)
                }
                if let description = profile.sourceInfo?.descriptionText { Text(verbatim: description) }
            }
            .padding(.vertical, 8)
            LabeledContent("Серверы", value: String(profile.outbounds.count))
            if let info = profile.sourceInfo {
                if let url = info.accountURL {
                    external(url, title: tr("Сайт источника", "Source website"), symbol: "safari")
                }
                if let url = info.supportURL {
                    external(url, title: tr("Поддержка", "Support"), symbol: "questionmark.bubble")
                }
            }
        }
    }

    @ViewBuilder private func usage(_ info: SubscriptionSourceInfo) -> some View {
        if info.hasCounters {
            Section {
                HStack {
                    Text(verbatim: info.usageLabel).font(.title3.monospacedDigit())
                    Spacer()
                    if let total = info.totalBytes, total > 0, let used = info.usedBytes {
                        Text((Double(used) / Double(total)).formatted(.percent.precision(.fractionLength(0))))
                            .foregroundStyle(.secondary)
                    }
                }
                if let total = info.totalBytes, total > 0, let used = info.usedBytes {
                    ProgressView(value: min(Double(used) / Double(total), 1))
                    LabeledContent(tr("Осталось", "Remaining"), value: bytes(max(total-used, 0)))
                }
                if let download = info.downloadBytes { LabeledContent("Получено", value: bytes(download)) }
                if let upload = info.uploadBytes { LabeledContent("Отправлено", value: bytes(upload)) }
                if let expiry = info.expiresAt {
                    LabeledContent(tr("Срок действия", "Expires")) {
                        Text(expiry.formatted(date: .abbreviated, time: .shortened))
                            .foregroundStyle(expiry <= Date() ? Color.orange : Color.secondary)
                    }
                } else if info.hasUnlimitedTime {
                    Text(tr("Без ограничения срока", "No expiration date"))
                }
            } header: {
                Text(tr("Трафик подписки", "Subscription traffic"))
            } footer: {
                Text(tr("Данные при последнем обновлении. Счётчики устройства могут отличаться.",
                        "Reported on the last refresh. Device counters may differ."))
            }
        }
    }

    private func bytes(_ value: Int64) -> String {
        ByteCountFormatter.string(fromByteCount: value, countStyle: .file)
    }

    @ViewBuilder private func announcements(_ info: SubscriptionSourceInfo) -> some View {
        let soon = info.expiresAt.map { $0.timeIntervalSinceNow <= 72 * 3600 } ?? false
        if let message = info.announcement {
            Section(tr("Объявление", "Announcement")) {
                Text(verbatim: message)
                if let url = info.announcementURL {
                    external(url, title: tr("Подробнее", "Learn more"), symbol: "arrow.up.right.square")
                }
            }
        }
        if let message = info.bannerText {
            Section(tr("Сообщение источника", "Source message")) {
                Text(verbatim: message).font(.headline)
                if let url = info.bannerURL {
                    external(url, title: info.bannerButtonText ?? tr("Подробнее", "Learn more"), symbol: "arrow.up.right.square")
                }
            }
        }
        if soon, let message = info.expiryBannerText {
            Section(tr("Срок действия", "Expiration")) {
                Text(verbatim: message).foregroundStyle(.orange)
                if let url = info.expiryURL {
                    external(url, title: info.expiryButtonText ?? tr("Подробнее", "Learn more"), symbol: "arrow.up.right.square")
                }
            }
        }
    }

    private func external(_ url: URL, title: String, symbol: String) -> some View {
        Button {
            ask(.open(url), tr("Открыть внешнюю ссылку?", "Open an external link?"),
                tr("Сайт получит запрос. Проверьте домен.", "This website will receive a request. Check the domain.")
                + "\n" + (url.host ?? "—"))
        } label: {
            Label {
                VStack(alignment: .leading, spacing: 3) {
                    Text(verbatim: title)
                    Text(verbatim: url.host ?? "—").font(.caption.monospaced()).foregroundStyle(.secondary)
                }
            } icon: { Image(systemName: symbol) }
        }
    }

    @ViewBuilder private func recommendations(_ info: SubscriptionSourceInfo, profile: Profile) -> some View {
        if info.updateHours != nil || info.recommendedEngine != nil || info.testMethod != nil ||
            info.configurationURL != nil || info.testURL != nil {
            Section {
                if let hours = info.updateHours, let interval = SubscriptionInterval(rawValue: hours * 3600) {
                    let label = tr("Период обновления · ", "Refresh interval · ") + String(hours) + tr(" ч", " h")
                    Button(label) {
                        ask(.interval(interval), tr("Изменить период?", "Change interval?"),
                            label + "\n" + tr("Только для этой подписки. Возможны фоновые загрузки.",
                                               "Applies to this subscription only. Background downloads may occur."))
                    }.disabled(library.subscriptionRecords[profileID]?.interval == interval)
                }
                if let raw = info.recommendedEngine, let choice = EnginePreference(rawValue: raw == "auto" ? "automatic" : raw) {
                    let title = choice == .automatic ? tr("Авто", "Auto") : choice.title
                    let allowed = compatible(choice, profile: profile)
                    Button(tr("Движок · ", "Engine · ") + title) {
                        ask(.preference(choice), tr("Сменить движок?", "Change engine?"),
                            title + "\n" + tr("При следующем подключении этого профиля.", "For the next connection with this profile."))
                    }.disabled(!allowed || library.enginePreference(for: profileID) == choice)
                    if !allowed {
                        Text(tr("Отключите туннель. Для смены нужна полная поддержка профиля.",
                                "Disconnect the tunnel. This change requires full profile support."))
                            .font(.footnote).foregroundStyle(.secondary)
                    }
                }
                if let method = info.testMethod {
                    Button(tr("Метод проверки · ", "Test method · ") + method) {
                        ask(.method(method), tr("Изменить метод проверки?", "Change test method?"),
                            method + "\n" + tr("Для ручных проверок всех профилей.", "For manual tests of all profiles."))
                    }.disabled(method == probe)
                }
                if let url = info.testURL {
                    LabeledContent(tr("Адрес проверки", "Test endpoint"), value: url.host ?? "—")
                }
                if let url = info.configurationURL {
                    Button(tr("Скачать конфигурацию", "Download configuration")) {
                        ask(.configuration(url), tr("Скачать файл?", "Download file?"),
                            (url.host ?? "—") + "\n" + tr("Проверьте правила и DNS перед выбором файла. Текущий файл останется активным.",
                                                       "Review the rules and DNS before selecting the file. The current file stays active."))
                    }.disabled(busy)
                }
            } header: {
                Text(tr("Рекомендации источника", "Source suggestions"))
            } footer: {
                Text(tr("Изменения требуют подтверждения. Новые рекомендации при обновлении применяются только по вашему выбору.",
                        "Changes require confirmation. Updated suggestions are applied only if you choose them."))
            }
        }
    }

    private var refresh: some View {
        Section {
            if let last = library.subscriptionRecords[profileID]?.lastSuccess {
                LabeledContent("Обновлено", value: last.formatted(date: .abbreviated, time: .shortened))
            }
            if case .failed? = library.subscriptionRecords[profileID]?.lastOutcome {
                Text(tr("Обновление не удалось. Показаны сохранённые данные.", "Refresh failed. Showing saved data."))
                    .foregroundStyle(.orange)
            }
            Button("Обновить сейчас") {
                Task { await library.refreshSubscription(profileID) }
            }.disabled(library.refreshingSubscriptions.contains(profileID) || busy)
            if let report { Text(verbatim: report).font(.footnote) }
        }
    }

    private func compatible(_ preference: EnginePreference, profile: Profile) -> Bool {
        guard tunnel.phase.action == .connect else { return false }
        guard let engine = preference.engine else { return true }
        return library.engineSupports(for: profile).contains { $0.engine == engine && $0.level == .complete }
    }

    private func ask(_ action: Action, _ question: String, _ detail: String) {
        pending = Request(action: action, question: question, detail: detail, info: library.profile(profileID)?.sourceInfo)
    }

    private func perform(_ request: Request) {
        guard let profile = library.profile(profileID), profile.sourceInfo == request.info else {
            report = tr("Данные изменились. Проверьте их ещё раз.", "Source data changed. Review it again.")
            return
        }
        let failed = tr("Настройка не сохранена.", "Could not save setting.")
        let saved = tr("Настройка сохранена.", "Setting saved.")
        switch request.action {
        case let .open(url):
            openURL(url)
        case let .interval(interval):
            library.setInterval(interval, for: profileID)
            report = library.subscriptionRecords[profileID]?.interval == interval ? saved : failed
        case let .preference(preference):
            guard compatible(preference, profile: profile) else { report = failed; return }
            library.setEnginePreference(preference, for: profileID)
            report = library.enginePreference(for: profileID) == preference ? saved : failed
        case let .method(method):
            probe = method
            report = saved
        case let .configuration(url):
            busy = true
            Task {
                defer { busy = false }
                do {
                    try await library.routing.downloadConfiguration(url, name: "Source")
                    report = tr("Файл сохранён в разделе «Конфигурация».", "Saved to Configuration.")
                } catch { report = tr("Не удалось получить конфигурацию.", "Could not download configuration.") }
            }
        }
    }
}
#endif
