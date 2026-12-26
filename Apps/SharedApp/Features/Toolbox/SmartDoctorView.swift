// UNVERIFIED: written on Linux, never compiled or run — requires macOS + Xcode
#if os(iOS)
import DesignSystem
import DomainModels
import Foundation
#if canImport(FoundationModels)
import FoundationModels
#endif
import NetworkToolbox
import ProfileLibrary
import SwiftUI

extension FlowReport.Phase {
    var caption: String {
        switch self {
        case .observing: return "Наблюдение"
        case .suspect: return "Ждём ответ"
        case .stalled: return "Нет входящих данных"
        case .testing: return "Проверяем маршруты…"
        case .selected: return "Узел ответил"
        case .noReply: return "Нет ответа от узлов"
        case .writeError: return "iOS отклонила пакеты"
        }
    }
}

struct SmartDoctorView: View {
    @EnvironmentObject private var library: ProfileLibraryModel
    @EnvironmentObject private var tunnel: TunnelController
    @State private var address = ""
    @State private var manual: HTTPSProbeResult?
    @State private var inputError: String?
    @State private var running = false
    @State private var rechecking = false
    @State private var recheckError: String?

    private var automatic: Bool {
        guard let id = library.running?.profileID else { return false }
        return tunnel.status == .connected && library.choice(of: id) == .automatic
    }

    var body: some View {
        List {
            if tunnel.status == .connected, let flow = tunnel.traffic?.flow {
                Section {
                    ValueRow("Состояние", value: flow.phase.caption)
                    ValueRow("Устройство → ядро", value: UnitFormat.bytes(flow.fromDevice))
                    ValueRow("Принято системой", value: UnitFormat.bytes(flow.toDevice))
                    ValueRow("Отклонено записей", value: String(flow.refused))
                    ValueRow("Автопроверки", value: String(flow.checks))
                    ValueRow("Успешные ответы", value: String(flow.selections))
                    if let date = flow.lastCheck {
                        ValueRow("Последняя попытка", value: date.formatted(date: .omitted, time: .standard))
                    }
                } header: {
                    SectionHeader("Доставка пакетов")
                } footer: {
                    MethodNote("Системные счётчики включают служебные пакеты. Если ответов нет, откройте другой сайт или повторите автовыбор. При отказах записи переподключите туннель. Выбранный вручную сервер автоматически не меняется.")
                }.bykRow()
            }
            Section {
                TechnicalField(title: "https://example.org", text: $address)
                    .disabled(running)
                    .onChange(of: address) { _, _ in
                        manual = nil
                        inputError = nil
                    }
                Button(action: start) {
                    if running {
                        ProgressView("Измеряем…")
                    } else {
                        Label("Проверить адрес", systemImage: "waveform.path.ecg")
                    }
                }
                .disabled(running || rechecking || address.isEmpty)
                if let inputError { MessageRow(.error, inputError) }
            } header: {
                SectionHeader("Ручная проверка HTTPS")
            } footer: {
                MethodNote("Один GET по текущему маршруту без cookie и переходов по ссылкам. Укажите публичный адрес без ключей и личных данных. После 64 КиБ останавливаем чтение. Лимит времени — 15 с.")
            }
            .bykRow()

            if let manual { manualReport(manual) }
            engineReport

            #if canImport(FoundationModels)
            if #available(iOS 26.0, *), manual != nil || library.smartResult != nil {
                let facts = DoctorFacts(manual: manual, engine: library.smartResult)
                DoctorExplanation(facts: facts).id(facts)
            }
            #endif

            Section {
                NavigationLink { DNSLeakTool() } label: { Label("Утечки DNS", systemImage: "shield.lefthalf.filled") }
                NavigationLink { AddressesTool() } label: { Label("IP-адреса", systemImage: "network") }
                NavigationLink { DNSLookupTool() } label: { Label("Запрос DNS", systemImage: "magnifyingglass") }
                NavigationLink { CertificateTool() } label: { Label("Сертификат TLS", systemImage: "lock") }
            } header: {
                SectionHeader("Проверить отдельно")
            }
            .bykRow()
        }
        .bykGroupedList()
        .navigationTitle("Network Doctor")
        .task(id: tunnel.status.rawValue) {
            guard tunnel.status == .connected else { return }
            var previous: Int?
            while !Task.isCancelled {
                await tunnel.refreshTraffic()
                let completed = tunnel.traffic?.flow
                if completed?.phase != .testing && completed?.checks != previous {
                    await library.refreshEngineMeasurements(tunnel: tunnel)
                    previous = completed?.checks
                }
                try? await Task.sleep(for: .seconds(3))
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }

    private func start() {
        let url: URL
        switch URLInput.httpsURL(address) {
        case .failure(let error):
            inputError = error.message
            return
        case .success(let value):
            guard value.query == nil, value.fragment == nil, (1...65535).contains(value.port ?? 443) else {
                inputError = "Введите адрес без параметров и фрагмента, с портом от 1 до 65535."
                return
            }
            url = value
        }
        inputError = nil
        manual = nil
        running = true
        Task {
            manual = await HTTPSProbe.run(url, followsRedirects: false)
            running = false
        }
    }

    private func manualReport(_ result: HTTPSProbeResult) -> some View {
        let phases = result.timestamps.map(HTTPPhases.init)
        let finding = DoctorFinding(result)
        let quic = result.protocolName?.lowercased().hasPrefix("h3") == true
        return Section {
            VerdictRow(finding.title, detail: finding.detail, tone: finding.tone)
            if let code = result.statusCode { ValueRow("HTTP", value: String(code), technical: true) }
            if let name = result.protocolName { ValueRow("Протокол", value: name, technical: true) }
            if let trusted = result.trusted {
                ValueRow("Сертификат", value: trusted ? "iOS доверяет" : "iOS не доверяет")
            }
            ValueRow("DNS", value: Measure.optionalDuration(phases?.dns))
            ValueRow(quic ? "Соединение QUIC" : "Соединение TCP", value: Measure.optionalDuration(phases?.connect))
            ValueRow("TLS", value: Measure.optionalDuration(phases?.tls))
            ValueRow("До первого байта", value: Measure.optionalDuration(phases?.firstByte))
            ValueRow("Приём ответа", value: Measure.optionalDuration(result.receiveTime))
            ValueRow("Получено", value: UnitFormat.bytes(UInt64(result.bytesRead)))
            if result.truncated { MethodNote("Чтение остановлено по лимиту. Размер всего ответа неизвестен.") }
        } header: {
            SectionHeader("Разбор запроса")
        } footer: {
            MethodNote("DNS ищет адрес, транспорт открывает соединение, TLS защищает обмен. Ожидание первого байта отсчитывается от отправки запроса. Приём включает заголовки и тело. Если iOS не передала метки времени, оценить задержку нельзя.")
        }
        .bykRow()
    }

    private var engineReport: some View {
        Section {
            if let check = library.smartResult {
                VerdictRow(check.verified ? "Маршрут подтверждён" : check.reachable ? "Есть ответ HTTPS 204" : "Нет подтверждённого маршрута",
                           detail: "Вся проверка заняла \(check.elapsedMs) мс", tone: check.verified ? .good : .neutral)
                if let date = check.checkedAt {
                    ValueRow("Проверено", value: date.formatted(date: .abbreviated, time: .standard))
                }
                ForEach(check.members.indices, id: \.self) { i in
                    let sample = check.members[i]
                    DoctorSample(sample: sample, name: name(for: sample, index: i),
                                 winner: (check.verified || check.reachable) && sample.tag == check.winner)
                }
            } else {
                MethodNote("Пока нет результатов Smart Connect. Для автовыбора подключитесь в режиме «Авто».")
            }
            Button {
                rechecking = true
                recheckError = nil
                Task {
                    await library.recheckSmart(tunnel: tunnel)
                    recheckError = library.selectionError
                    rechecking = false
                }
            } label: {
                if rechecking {
                    ProgressView("Проверяем маршруты…")
                } else {
                    Label("Повторить автовыбор", systemImage: "arrow.triangle.2.circlepath")
                }
            }
            .disabled(!automatic || rechecking || running)
            if let recheckError { MessageRow(.error, recheckError) }
        } header: {
            SectionHeader("Последняя проверка ядра")
        } footer: {
            MethodNote("Автовыбор может сменить узел для новых соединений. С разрешённым адресом проверяется передача 64 КиБ. Без него восстановление использует короткий ответ HTTPS 204 от www.gstatic.com. Он не подтверждает передачу большого файла.")
        }
        .bykRow()
    }

    private func name(for sample: SmartCheckResult.Sample, index: Int) -> String {
        guard let running = library.running, let tag = running.plan?.profileTag(ofEngineTag: sample.tag),
              let outbound = library.profile(running.profileID)?.outbound(tagged: tag) else {
            return "Маршрут №\(index + 1)"
        }
        return ProfileLibraryModel.name(of: outbound)
    }
}

private extension HTTPSProbeResult {
    var receiveTime: Double? {
        guard let start = timestamps?.responseStart, let end = timestamps?.responseEnd, end >= start else { return nil }
        return end.timeIntervalSince(start)
    }
}

private enum DoctorFinding: String {
    case success, redirect, access, busy, http, offline, dns, connect, certificate, tls, timeout, lost, unknown

    init(_ result: HTTPSProbeResult) {
        if result.trusted == false { self = .certificate; return }
        if let code = result.urlErrorCode {
            switch code {
            case NSURLErrorNotConnectedToInternet: self = .offline
            case NSURLErrorCannotFindHost, NSURLErrorDNSLookupFailed: self = .dns
            case NSURLErrorCannotConnectToHost: self = .connect
            case NSURLErrorServerCertificateUntrusted, NSURLErrorServerCertificateHasBadDate,
                 NSURLErrorServerCertificateHasUnknownRoot, NSURLErrorServerCertificateNotYetValid: self = .certificate
            case NSURLErrorSecureConnectionFailed: self = .tls
            case NSURLErrorTimedOut: self = .timeout
            case NSURLErrorNetworkConnectionLost: self = .lost
            default: self = .unknown
            }
            return
        }
        guard result.error == nil, let code = result.statusCode else { self = .unknown; return }
        switch code {
        case 200...299: self = .success
        case 301, 302, 303, 307, 308: self = .redirect
        case 401, 403, 407: self = .access
        case 429, 503: self = .busy
        default: self = .http
        }
    }

    var tone: VerdictRow.Tone {
        switch self {
        case .success: return .good
        case .redirect, .http, .unknown: return .neutral
        default: return .problem
        }
    }

    var title: String {
        switch self {
        case .success: return "Сервер ответил"
        case .redirect: return "Перенаправление"
        case .access: return "Доступ ограничен"
        case .busy: return "Запрос временно отклонён"
        case .http: return "Получен ответ HTTP"
        case .offline: return "Нет подключения к сети"
        case .dns: return "Не удалось определить IP"
        case .connect: return "Соединение не установлено"
        case .certificate: return "Сертификат не прошёл проверку"
        case .tls: return "Сбой при согласовании TLS"
        case .timeout: return "Время ожидания истекло"
        case .lost: return "Связь прервалась"
        case .unknown: return "Причина неизвестна"
        }
    }

    var detail: String {
        switch self {
        case .success: return "Этот адрес доступен. Для проверки других маршрутов повторите автовыбор."
        case .redirect: return "Переход не выполнялся. Для замера укажите конечный HTTPS-адрес."
        case .access: return "Проверьте доступность публичной страницы без авторизации."
        case .busy: return "Повторите позже. Ответ сервера сам по себе не доказывает сбой сети."
        case .http: return "Проверьте путь к странице и код ответа сервиса."
        case .offline: return "Проверьте Wi-Fi или мобильные данные."
        case .dns: return "Проверьте имя сайта и выполните отдельный запрос DNS."
        case .connect: return "Проверьте адрес и порт. По этому замеру нельзя определить, где прервался маршрут."
        case .certificate: return "Проверьте дату устройства, имя сайта и цепочку сертификатов. Сохраняйте проверку доверия включённой."
        case .tls: return "Точную причину определить не удалось. Проверьте сертификат и поддержку TLS на сервере."
        case .timeout: return "Отведённое время закончилось. Повторите с другим доступным адресом для сравнения."
        case .lost: return "iOS сообщила о разрыве соединения. Повторите в стабильной сети."
        case .unknown: return "Данных недостаточно. Сравните результаты проверки DNS и TLS."
        }
    }
}

private struct DoctorSample: View {
    let sample: SmartCheckResult.Sample
    let name: String
    let winner: Bool

    var body: some View {
        DisclosureGroup {
            Text(LocalizedStringKey(reason)).font(.subheadline)
            if sample.status != "skipped" {
                ValueRow("До первого байта", value: time(sample.ttfbMs))
                ValueRow("16 КиБ", value: time(sample.ms16))
                ValueRow("32 КиБ", value: time(sample.ms32))
                ValueRow("64 КиБ", value: time(sample.ms64))
                ValueRow("Всего", value: time(sample.elapsedMs))
                ValueRow("Получено, байт", value: String(sample.bytes))
            }
        } label: {
            VStack(alignment: .leading, spacing: 4) {
                Text(verbatim: name).lineLimit(2)
                Text(LocalizedStringKey(status)).font(.caption).foregroundStyle(.secondary)
            }
        }
    }

    private func time(_ ms: Int) -> String { ms > 0 ? "\(ms) мс" : "Нет замера" }

    private var status: String {
        if sample.status == "reachable" { return "HTTPS 204 · \(sample.elapsedMs) мс" }
        if winner { return "Выбран · \(sample.ms64) мс" }
        switch sample.status {
        case "ready": return "Проверка пройдена"
        case "skipped": return "Пропущен"
        case "cancelled": return "Проверка отменена"
        case "degraded": return "Частичный результат"
        case "failed": return "Проверка не пройдена"
        default: return "Нет заключения"
        }
    }

    private var reason: String {
        switch sample.status {
        case "reachable": return "Получен ответ без тела. Передача 64 КиБ не проверялась."
        case "ready": return "Получены все 64 КиБ и проверены заголовки ответа."
        case "skipped": return "Этот маршрут не запускался. Его доступность неизвестна."
        case "cancelled": return "Замер остановлен до завершения, например при выборе другого маршрута."
        default: break
        }
        switch sample.reason {
        case "dial": return "Ядро не смогло открыть соединение. Разделить причины на уровне DNS, транспорта и сервера по этому замеру нельзя."
        case "tls": return "Согласование TLS не завершилось. Точная причина неизвестна."
        case "write": return "Не удалось отправить запрос по открытому соединению."
        case "headers": return "Не удалось получить или разобрать заголовки HTTP."
        case "nonce": return "Адрес проверки должен вернуть исходный nonce в одном заголовке X-Probe-Nonce."
        case "cache": return "В ответе нужен Cache-Control с директивой no-store."
        case "length": return "Проверьте Content-Length 65536 и размер тела. Передача частями в формате chunked не поддерживается."
        case "encoding": return "Проверочный адрес должен отдавать тело без сжатия."
        case "body": return "Передача оборвалась до получения всех 64 КиБ."
        case "timeout": return "Превышено время проверки. Точное место задержки неизвестно."
        case "url": return "Проверьте HTTPS-адрес в Smart Connect."
        case "internal": return "Внутренняя ошибка проверки. Повторите замер."
        case "http_429": return "Сервис ограничил частоту запросов. Повторите позже."
        default:
            if sample.reason.hasPrefix("http_"), let code = Int(sample.reason.dropFirst(5)), (100...599).contains(code) {
                return "Проверочный адрес вернул HTTP \(code). Нужен ответ 200 без перенаправления."
            }
            return "Причина неизвестна. Данных для вывода недостаточно."
        }
    }
}

#if canImport(FoundationModels)
/// Whitelist at the view boundary. Only enum constants and bounded measurements enter the model.
/// No URL, profile, route name, metadata, device identifier, server response or error text survives.
private struct DoctorFacts: Hashable {
    let summary: String

    init(manual: HTTPSProbeResult?, engine: SmartCheckResult?) {
        var fields = [String]()
        if let result = manual {
            fields.append("HTTPS verdict=\(DoctorFinding(result).rawValue)")
            if let code = result.statusCode, (100...599).contains(code) { fields.append("HTTP=\(code)") }
            if let stamps = result.timestamps {
                let phases = HTTPPhases(stamps)
                let times = [("DNS", phases.dns), ("transport", phases.connect), ("TLS", phases.tls),
                             ("request_to_first_byte", phases.firstByte), ("receive", result.receiveTime)]
                for (key, value) in times {
                    if let seconds = value, (0...60).contains(seconds) {
                        fields.append("\(key)=\(Int((seconds * 1000).rounded()))ms")
                    }
                }
            }
        }
        if let engine {
            let samples = engine.members.prefix(8)
            fields.append(engine.verified ? "engine verified" : "engine unverified")
            for key in ["ready", "degraded", "failed", "cancelled", "skipped"] {
                fields.append("\(key)=\(samples.filter { $0.status == key }.count)")
            }
            for key in ["timeout", "dial", "tls", "headers", "body", "nonce", "cache", "length", "encoding"] {
                let count = samples.filter { $0.reason == key }.count
                if count > 0 { fields.append("\(key) failures=\(count)") }
            }
        }
        summary = fields.joined(separator: ", ")
    }
}

@available(iOS 26.0, *)
private struct DoctorExplanation: View {
    let facts: DoctorFacts
    @Environment(\.locale) private var locale
    @State private var explaining = false
    @State private var answer: String?
    @State private var failed = false

    private var russian: Bool {
        locale.language.languageCode?.identifier == "ru" &&
        SystemLanguageModel.default.supportsLocale(Locale(identifier: "ru"))
    }

    @ViewBuilder var body: some View {
        if case .available = SystemLanguageModel.default.availability,
           SystemLanguageModel.default.supportsLocale(Locale(identifier: "en")) {
            Section {
                Button(action: explain) {
                    if explaining { ProgressView("Готовим объяснение…") }
                    else {
                        Label(russian ? "Объяснить на устройстве" : "Объяснить на устройстве по-английски", systemImage: "sparkles")
                    }
                }
                .disabled(explaining)
                if let answer { Text(verbatim: answer).font(.subheadline) }
                if failed { MethodNote("Не удалось получить объяснение на устройстве. Проверьте доступность языка Apple Intelligence.") }
            } header: {
                SectionHeader("Apple Intelligence")
            } footer: {
                MethodNote("Локальная модель получает только числовые замеры и типы результатов без адресов и имён. Ответ может содержать ошибки. Модель не управляет соединением.")
            }
            .bykRow()
        }
    }

    private func explain() {
        failed = false
        answer = nil
        explaining = true
        Task {
            defer { explaining = false }
            do {
                let session = LanguageModelSession(model: SystemLanguageModel.default, instructions: """
                    Explain network diagnostics in three short sentences. Explain only the supplied
                    measurements. Separate the manual HTTPS request from the independent engine checks of 64 KiB.
                    Do not guess missing information or the cause of failures. Cancelled or skipped checks are
                    inconclusive. Do not propose changes to settings or security, commands, URLs or actions.
                    """)
                let language = russian ? "Reply in Russian. " : "Reply in English. "
                let response = try await session.respond(to: language + facts.summary)
                answer = response.content
            } catch {
                failed = true
            }
        }
    }
}
#endif
#endif
