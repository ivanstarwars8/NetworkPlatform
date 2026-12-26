#if os(iOS)
import Foundation

/// A single index drives both the list and search. Only static UI copy is indexed.
/// No server names, imported URLs or diagnostic history enter the index.
struct ScopeSetting: Identifiable, Sendable {
    enum ID: Hashable, Sendable {
        case smart, doctor, session, sync
        case profiles, subscriptions, appearance, automation, dns, routes, engine, retry
        case diagnostics, probe, geo, mtu, tcp, udp, tailnet, zero
        case language, widget, links, rotation, haptics, keyboard, reminder, location, notifications, clipboard
        case config, modules, about, provider, reset, backup, transfer, proxyLog, dnsLog, retention, overwrite, rename
        case importServers, exportServers, deleteServers, statistics, files, shareFile, simulator
        case ping, port, lookup, leak, addresses, timing, certificate
    }

    enum Group: String, CaseIterable, Hashable, Sendable {
        case frequent = "Часто используемые"
        case connection = "Подключение"
        case diagnostics = "Диагностика и тесты"
        case transport = "Параметры туннеля"
        case interface = "Приложение"
        case permissions = "Разрешения и напоминания"
        case config = "Конфигурация"
        case data = "Данные"
        case tools = "Проверки сети"
        case service = "Справка и сброс"
    }

    static let providerGuide = URL(string: "https://github.com/ivanstarwars8/NetworkPlatform/blob/scope/ios/Documentation/Providers/README.md")!
    private static let english = Bundle.main.url(forResource: "en", withExtension: "lproj").flatMap { Bundle(url: $0) }

    let id: ID
    let group: Group
    let icon: String
    let title: String
    let detail: String
    private let terms: String
    private let searchOnly: Bool

    private init(_ id: ID, _ group: Group, _ icon: String, _ title: String, _ detail: String,
                 _ aliases: String, searchOnly: Bool = false) {
        self.id = id
        self.group = group
        self.icon = icon
        self.title = title
        self.detail = detail
        self.searchOnly = searchOnly
        let translated = [title, detail].filter { !$0.isEmpty }.compactMap { key in
            Self.english?.localizedString(forKey: key, value: nil, table: nil)
        }
        self.terms = Self.fold(([title, detail, aliases] + translated).joined(separator: " "))
    }

    // Treat "Wi-Fi", "Wi‑Fi", "wifi" and "wi fi" alike. Also match ё/е and inflected forms.
    private static func fold(_ text: String) -> String {
        text.folding(options: [.diacriticInsensitive, .caseInsensitive], locale: Locale(identifier: "ru"))
            .replacingOccurrences(of: "ё", with: "е")
            .replacingOccurrences(of: "й", with: "и")
            .components(separatedBy: CharacterSet.alphanumerics.inverted)
            .filter { !$0.isEmpty }.joined(separator: " ")
    }

    static func sections(matching query: String, xray: Bool) -> [(group: Group, rows: [ScopeSetting])] {
        let terms = fold(query).split(separator: " ").map(String.init)
        let searching = !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        let rows = catalog.filter { item in
            if !xray && item.id == .tcp { return false }
            if !searching { return !item.searchOnly }
            guard !terms.isEmpty else { return false }
            return terms.allSatisfy { item.terms.contains($0) }
        }
        let groups = Dictionary(grouping: rows, by: \.group)
        return Group.allCases.compactMap { group in
            guard let matches = groups[group] else { return nil }
            return (group, matches)
        }
    }

    static let catalog: [ScopeSetting] = [
        .init(.smart, .frequent, "bolt.horizontal.circle", "Smart Connect",
              "Страна, избранное и проверка передачи 64 КиБ через узел.",
              "выбор сервер проверка автоматически переключение сеть страна избранные быстрый скорость smart connect favorite country latency failure timeout"),
        .init(.doctor, .frequent, "stethoscope", "Network Doctor", "Причина сбоя и фактические замеры соединения.",
              "диагностика ошибка не работает не подключается блокировки утечка dns tls tcp ping doctor connection leak"),
        .init(.session, .interface, "timer", "Сессия и защита", "Таймер, Face ID, Spotlight и живые плитки.",
              "таймер отключение блокировка пароль фейс айди стекло переворот плиток экран таймер сессии privacy lock touch id timer live activity dynamic island widget"),
        .init(.sync, .interface, "icloud", "Синхронизация оформления", "Общие настройки внешнего вида через файл.",
              "icloud drive cloud sync синхронизировать синхронизация настройки облако"),
        .init(.profiles, .frequent, "server.rack", "Серверы и профили",
              "Выбор сервера, импорт ссылок и проверка скорости отклика.",
              "proxies profile profiles proxy servers connection add import выбрать сменить прокси добавить пинг скорость задержка профиль профилей профильный"),
        .init(.subscriptions, .frequent, "arrow.triangle.2.circlepath", "Подписки",
              "Обновление серверов вручную или по расписанию.",
              "subscriptions refresh update interval schedule auto подписка подписку подписок обновить обновлять автообновление интервал частота расписание"),
        .init(.automation, .frequent, "bolt", "Автоподключение",
              "Wi-Fi, сотовая сеть, доверенные сети и блокировка трафика при обрыве.",
              "auto connect on demand automation trusted networks wi fi wifi ssid drop kill switch cellular mobile lan local network connect автоматически автозапуск автоподключения включить по требованию вайфай мобильная сотовые защита утечка отключение сеть блокировать локальная короткие команды shortcuts"),
        .init(.appearance, .frequent, "paintpalette", "Внешний вид",
              "Тема, цвет акцента и фотографии на плитках.",
              "appearance display themes change color colour accent honey dark light mode system amber тема темы оформление дизайн авто мед голубой синий лайм оранжевый розовый ночной светлая темная черный фон фото плитки обои картинки фотографии выключить отключить убрать сменить изменить выбрать фото на плитках photos tiles background wallpaper black images hide disable"),

        .init(.engine, .connection, "cpu", "Движок профиля",
              "Автовыбор, Xray или Mihomo для выбранного профиля.",
              "core engine fallback mihomo clash xray auto сменить ядро профиль движок переключить выбрать"),
        .init(.dns, .connection, "globe", "Серверы DNS",
              "Как находить сайты по имени. Здесь же защита от утечек и ответы IPv6.",
              "domain name doh dot resolver leak protection ipv4 ipv6 dns server менять изменить добавить домены сервер адреса запросы днс резолвер защита от утечки зашифрованный"),
        .init(.routes, .connection, "arrow.triangle.branch", "Маршруты",
              "Какие сайты открывать через туннель, напрямую или блокировать.",
              "rules routes routing direct split block policy domain cidr list исключения списки правила политика блокировка домен адрес трафик маршрутизация обход сплит"),
        .init(.retry, .connection, "arrow.clockwise", "Повтор при сбое запуска",
              "Можно вернуть рабочую конфигурацию или сменить движок в режиме «Авто».",
              "retry rollback fallback reconnect auto engine policy повторный запуск ошибка подключения откат восстановление резерв модерируемый механизм политики"),

        .init(.diagnostics, .diagnostics, "waveform.path.ecg", "Диагностика движка",
              "Причина ошибки, расход памяти и трафик текущего сеанса.",
              "diagnostics errors memory troubleshooting status disconnect issue не работает не подключается проблема соединение сбой причина обрыв отключение xray mihomo"),
        .init(.probe, .diagnostics, "stopwatch", "Проверка серверов",
              "Метод и время ожидания при замере отклика в профиле.",
              "connect tcp tls handshake test method timeout ping latency probe таймаут замер тестирование метод тестирования пинг скорость сертификат"),
        .init(.geo, .diagnostics, "globe.europe.africa", "Страна по IP-адресу",
              "Импорт базы GeoLite2 и поиск без подключения к сети.",
              "country geoip lookup mmdb maxmind geolite update database база данных обновить геолокация регион"),

        .init(.mtu, .transport, "rectangle.split.3x1", "Размер пакета (MTU)",
              "Сколько байтов можно передать в одном пакете.",
              "packet size tunnel network fragmentation фрагментация размер пакетов туннель мту 1500 1280"),
        .init(.tcp, .transport, "arrow.left.arrow.right", "Таймауты TCP",
              "Сколько Xray ждёт ответа и держит соединение без трафика.",
              "connection timeout idle handshake рукопожатие простой ожидание таймаут тайм-аут"),
        .init(.udp, .transport, "arrow.up.arrow.down", "Трафик UDP",
              "Ограничения для UDP, включая QUIC на порту 443.",
              "block udp quic http3 http 3 port 443 блокировка ограничение запрет пакеты"),
        .init(.tailnet, .transport, "circle.grid.3x3", "Адреса Tailscale",
              "Исключение диапазонов Tailnet из туннеля.",
              "network bypass exclude local direct subnet исключения 100.64.0.0/10 fd7a:115c:a1e0::/48 маршруты исключить сеть локальная напрямую"),
        .init(.zero, .transport, "arrow.turn.up.right", "Исключить 0.0.0.0/31",
              "Трафик к 0.0.0.0 и 0.0.0.1 пойдёт вне туннеля.",
              "exclude bypass direct route network исключения исключение маршруты нулевой диапазон"),

        .init(.language, .interface, "globe", "Язык", "",
              "language locale russian english system change switch app сменить поменять изменить выбрать язык интерфейс русский английский системный перевод"),
        .init(.widget, .interface, "square.grid.2x2", "Виджет",
              "Быстрый доступ к инструментам с экрана «Домой».",
              "widget home screen tools главный экран рабочего стола"),
        .init(.links, .interface, "link", "Быстрые ссылки",
              "Открывайте нужный раздел из приложения «Команды».",
              "deep links quick shortcuts automation url схема автоматизация шорткаты ярлыки"),
        .init(.rotation, .interface, "rotate.right", "Автоповорот на iPhone", "",
              "rotate rotation orientation landscape portrait ориентация альбомная экран поворот"),
        .init(.haptics, .interface, "hand.tap", "Вибрация при выборе вкладки", "",
              "vibration haptics feedback tactile вибро отклик тактильная обратная связь"),
        .init(.keyboard, .interface, "keyboard", "Сторонние клавиатуры",
              "Разрешить ввод с помощью других клавиатур в этом приложении.",
              "third party keyboards разрешить третью клавиатуру ввод сторонняя клавиатура раскладка экранная"),

        .init(.notifications, .permissions, "bell", "Уведомления",
              "Разрешение iOS для напоминаний.",
              "notifications permission alert оповещение пуш разрешить разрешения"),
        .init(.reminder, .permissions, "bell.badge", "Напомнить через час",
              "Проверить, нужен ли ещё туннель. Соединение останется активным.",
              "connection reminder notification time timer hour таймер напоминание уведомление час разрешения"),
        .init(.clipboard, .permissions, "doc.on.clipboard", "Буфер обмена",
              "Показывать кнопки копирования и вставки в приложении.",
              "clipboard copy paste permission буфер вставить скопировать разрешения"),
        .init(.location, .permissions, "location", "Местоположение",
              "Открыть разрешения iOS. Приложение не собирает координаты.",
              "location gps permission privacy доступ разрешить геолокация конфиденциальность"),

        .init(.config, .config, "arrow.down.doc", "Обновить конфигурацию",
              "Загрузить новую версию из ссылки и сохранить отдельным файлом.",
              "configuration update import refresh url download config conf настройка параметры импорт загрузка скачать обновление"),
        .init(.modules, .config, "curlybraces", "Модули",
              "Подключение и обновление списков адресов для правил.",
              "module modules rule set lists rules update remote правила списки подписка обновить"),

        .init(.about, .service, "info.circle", "О программе", "Версия, движки и лицензии.",
              "version build about license fonts программа приложение сборка шрифты"),
        .init(.provider, .service, "book", "Для интеграторов",
              "Открыть документацию на GitHub.",
              "providers guide docs github setup instructions link subscription источник настройка подписки инструкция справка интеграция", searchOnly: true),
        .init(.reset, .service, "arrow.counterclockwise", "Сбросить настройки", "Профили и файлы сохранятся.",
              "reset restore default settings all заводские вернуть сброс по умолчанию все настройки"),

        // Cross-tab shortcuts are offered only when searching.
        .init(.files, .config, "folder", "Файлы конфигурации",
              "Создать, восстановить или импортировать файл по QR-коду.",
              "qr code camera scan config reset default file конфигурация сканировать камера куар создать файл по умолчанию локальные импорт", searchOnly: true),
        .init(.shareFile, .config, "wifi", "Передать конфигурацию по Wi-Fi",
              "Отправить активный файл на другое устройство.",
              "share send wi fi wifi transfer file configuration отправка передача сеть вайфай", searchOnly: true),
        .init(.simulator, .config, "testtube.2", "Проверить правило",
              "Узнать, по какому маршруту пойдёт запрос.",
              "route rule simulator test тестирование правил симулятор маршруты", searchOnly: true),
        .init(.backup, .data, "icloud", "Резервная копия",
              "Сохранить или восстановить профили и настройки из iCloud Drive или «Файлов».",
              "backup restore cloud file archive резервное копирование восстановление бэкап бекап бэкапа восстановить айклауд ключ", searchOnly: true),
        .init(.transfer, .data, "appletv", "Передача на Apple TV",
              "Обмен профилями и настройками по Wi-Fi.",
              "wi fi wifi local network share transfer send tv экран отправить файлы телевизор сеть", searchOnly: true),
        .init(.proxyLog, .data, "list.bullet.rectangle", "Журнал прокси", "События подключения и ошибки.",
              "proxy logs history очистить журналы история логи", searchOnly: true),
        .init(.dnsLog, .data, "list.bullet.rectangle", "Журнал DNS", "История ручных проверок DNS.",
              "dns logs history очистить журналы логи", searchOnly: true),
        .init(.retention, .data, "clock.arrow.circlepath", "Автоудаление записей", "Срок хранения журналов прокси и DNS.",
              "log retention auto delete logs time clear cleanup очистка истории время хранение удалить журналы логи", searchOnly: true),
        .init(.overwrite, .data, "square.on.square", "Обновлять совпавший профиль",
              "При импорте текста заменить профиль с теми же серверами или ссылкой подписки.",
              "server overwrite import existing перезаписать существующий перезапись обновление серверы", searchOnly: true),
        .init(.rename, .data, "textformat", "Нумеровать одинаковые имена", "При импорте добавлять номер к совпадающим названиям.",
              "auto rename duplicate server автоматически автоматическое переименовать переименование дубли", searchOnly: true),
        .init(.importServers, .data, "square.and.arrow.down", "Импорт серверов", "Добавить серверы по ссылке или из файла.",
              "import add servers links subscriptions добавить профиль подписка загрузить сервер", searchOnly: true),
        .init(.exportServers, .data, "square.and.arrow.up", "Экспорт серверов", "Сохранить профили в зашифрованный файл.",
              "export save servers экспортировать серверы", searchOnly: true),
        .init(.deleteServers, .data, "trash", "Удаление всех серверов", "Перейдите в раздел «Данные» и подтвердите удаление.",
              "delete remove all servers удалить все профили серверы очистить", searchOnly: true),
        .init(.statistics, .data, "chart.xyaxis.line", "Статистика", "График скорости и активные соединения.",
              "statistics speed traffic analyzer usage трафик расход загрузка анализатор", searchOnly: true),
        .init(.ping, .tools, "arrow.left.arrow.right", "Пинг TCP", "Измерить задержку до узла.",
              "ping latency response network test проверить отклик", searchOnly: true),
        .init(.port, .tools, "door.left.hand.open", "Проверка порта", "Проверить доступность порта на сервере.",
              "check port tcp open открыт ли порт", searchOnly: true),
        .init(.lookup, .tools, "globe", "Запрос DNS", "Посмотреть адреса домена.",
              "dns query lookup ipv4 ipv6 aaaa резолвер домен", searchOnly: true),
        .init(.leak, .tools, "drop", "Проверка утечки DNS", "Проверить, как идут запросы DNS.",
              "dns leak test protection утечка тест защита", searchOnly: true),
        .init(.addresses, .tools, "network", "Мой IP-адрес", "Адреса устройства, внешний IP и доступность IPv6.",
              "public external address network ipv4 ipv6 my ip какой айпи сеть", searchOnly: true),
        .init(.timing, .tools, "timer", "Время HTTPS-запроса", "Проверить задержку на каждом этапе загрузки.",
              "https timing ttfb запрос сайта время соединения", searchOnly: true),
        .init(.certificate, .tools, "checkmark.seal", "Сертификат TLS", "Посмотреть срок действия сертификата сайта.",
              "tls ssl certificate trust expiry доверие даты", searchOnly: true)
    ]
}
#endif
