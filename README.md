# Go Bull Smart Engine · NetworkPlatform

Сетевой клиент для проверки профилей, маршрутов, DNS и соединений. Для каждого профиля можно выбрать Xray, Mihomo или автоматический режим. Приложение сравнивает возможности движков с учётом активных правил и настроек транспорта. Движки работают в отдельных расширениях, одновременно запускается один.

## Для интеграторов

[Выдача подписок, кнопка импорта, схемы ссылок, HTTP и обновления](Documentation/Providers/README.md) · [Маршруты и модули](Documentation/Providers/Configuration.md) · [Скачать руководство с генератором ссылок](Documentation/Providers/Go-Bull-Smart-Engine.html?raw=1)

## iOS и iPadOS · 0.3.1 (441)

Внутренняя сборка для iOS и iPadOS 17.0 и новее. [Статус TestFlight](STATUS.md).

Если отправка идёт, а ответов нет, откройте «Network Doctor → Доставка пакетов». Для автоматической группы проверьте опцию «Smart Connect → Восстановление при зависании». После обновления завершите старый сеанс и подключитесь из приложения.

Новая палитра «Сияние» доступна в разделе «Настройки → Внешний вид → Акцент». Выбранный ранее цвет сохраняется.

На главной доступны выбор страны и сервера, Network Doctor, сведения о подписке, трафик, правила, DNS и таймер. Удерживайте плитку, чтобы поставить своё фото. Для подключения используйте большую кнопку внизу. Основные настройки доступны через поиск.

- [Smart Connect и проверка маршрута через каждое ядро](Documentation/Apple/SMART_CONNECT.md)
- [Виджеты, Siri, Пункт управления и Apple Watch](Documentation/Apple/SYSTEM_ACTIONS.md)
- [Сценарии проверки на устройстве](Documentation/Apple/SCOPE_TEST.md) и [результаты сборки](STATUS.md)

## История разработки

## Состояние на 2026-11-28 (этап 4 + приложение)

**Phase 1. Работающий туннель на устройстве не проверен.** 2026-11-28 в ветку `byk/integration` слиты шесть веток приложения: дизайн-система и оболочка, подписки и «Авто» силами движка с переключением сервера без перезапуска, правила маршрутов и DNS, сетевые инструменты и анализатор (Профи), выбор движка на профиль с откатом, автоподключение и действия «Команд» (`CHANGELOG.md`, `STATUS.md` §2.11). Всё это проверено тестами на Linux и скомпилировано на macOS CI, на устройстве не запускалось. На раннерах macOS CI код для Apple скомпилирован без подписи. Вариант `XrayOnly` для iPhone/iPad подписан и загружен во внутреннее тестирование TestFlight (сборки 0.1.0 (409) и (410), обе `VALID`; в 410 — импорт ссылки или подписки, список профилей, Connect и диагностика) — см. [`Documentation/Apple/TESTFLIGHT.md`](Documentation/Apple/TESTFLIGHT.md). Ни одна сборка не установлена и не запущена на устройстве, туннель не поднимался.

- Мост Xray (`Cores/Bridge`, Go, Xray-core v26.11.9) собран и проверен на Linux: шесть протоколов против штатного xray, трафик через настоящий tun ядра в netns, пропускная способность 90–129 % от штатного xray на стенде Linux. Под детектором гонок падают случаи с VLESS+REALITY+Vision (`TestFlowThroughProxyWithDNS`, на CI также `TestProtocolsOverLoopback/VLESS+REALITY+Vision`) из-за гонки внутри ядра.
- Компилятор модели → Xray JSON проверен настоящим Xray 26.11.9: 53 конфига приняты, 16 из 16 interop-конфигов передали трафик (Xray ↔ Xray, Linux).
- Компилятор модели → Mihomo (Clash) YAML: `mihomo -t` v1.19.34 принял 58 конфигов (0 отвергнуто, 7 заблокированы компилятором с причиной); вывод компилятора для VLESS+REALITY+Vision, SS-2022, Trojan и Hysteria2 прошёл через мост Mihomo и tun ядра Linux против штатного xray: TCP, UDP, DNS, IPv6, без утечек DNS. Адаптер Mihomo принимает вывод компилятора (`MihomoCompiledConfiguration`); приложение профиль пока не компилирует.
- Профиль памяти `mobile` моста Xray: на Linux плато RSS 48–49 МиБ вместо 138–164 при той же скорости (±6 %); ориентир iOS (≤ 45 МиБ при лимите расширения ~50 МиБ) не достигнут, на устройстве не мерилось. Адаптер передаёт мосту этот профиль.
- Компилятор выпускает TUN-inbound, перехват DNS и исключения маршрутов из общего описания адресов туннеля; вывод компилятора прогнан в мосте на tun ядра Linux: TCP, UDP, DNS, IPv6, без утечек DNS и петель. Значения конфигурации вырезаются из сообщений об ошибках моста и отчётов компилятора.
- Swift-пакет (`DomainModels`, `CoreAbstraction`, `ConfigurationEngine`, `RoutingEngine`, `AdaptiveBalancer`, `EngineBridge`, `EngineXray`, `EngineMihomo`, `ProfileLibrary`, `RoutingPolicy`, `EngineSelection`, `DesignSystem`, `NetworkToolbox`, `TunnelAutomation` и тестовые подделки `EngineBridgeTestSupport`) — 761 тест, 0 падений на Linux (Swift 5.10.1, 1 пропущен).
- Сборки: `XrayOnly`, `MihomoOnly` и `Dual` компилируются на CI для всех платформ Apple (без подписи) — iOS/iPadOS, симулятор iOS, macOS, tvOS, visionOS; по одному расширению Packet Tunnel на движок (ADR-0009); оба моста — XCFramework по 10 срезов. **Ни разу не запускались**. Для запуска нужны аккаунт Apple Developer с Network Extension и устройство.
- Движки — Xray-core и Mihomo (ADR-0007, окончательно). Мост Mihomo (`Cores/MihomoBridge`, Mihomo v1.19.34, тот же C ABI) собран и проверен на Linux против штатного xray; профиль памяти `mobile` — на Linux RssAnon 24–26 МиБ за 30 мин, RSS ~57 МиБ (цель ~50 не достигнута); под Apple собран на CI, на устройстве не запускался.

Подробно, с разделением на «сделано / не проверено / заблокировано»: [`STATUS.md`](STATUS.md).

Функции приложения перечислены в `CHANGELOG.md`; ни одна не проверена на устройстве. План — в [`ROADMAP.md`](ROADMAP.md). Устройство экранов — [`Documentation/Design/DESIGN.md`](Documentation/Design/DESIGN.md).

## Что есть в репозитории

| Путь | Содержимое | Проверено сборкой |
|---|---|---|
| `Package.swift`, `Packages/` | модули `DomainModels`, `CoreAbstraction`, `ConfigurationEngine`, `RoutingEngine`, `AdaptiveBalancer`, `EngineBridge`, `EngineXray`, `EngineMihomo`, `ProfileLibrary`, `RoutingPolicy`, `EngineSelection`, `DesignSystem`, `NetworkToolbox`, `TunnelAutomation` с тестами XCTest | Linux (Swift 5.10.1): 761 тест, 0 падений; macOS CI swift-package зелёный |
| `Cores/Bridge/` | мост Xray на Go с C ABI | Linux — тесты и стенд; Apple — 10 срезов собраны на CI, тест C ABI выполнен на macOS arm64; на iOS/tvOS/visionOS не запускался |
| `Cores/MihomoBridge/` | мост Mihomo на Go с тем же C ABI | Linux — тесты против штатного xray, C ABI, стенд `npmlab` на tun ядра; Apple — 10 срезов собраны на CI, тест C ABI выполнен на macOS arm64; на устройствах не запускался |
| `Extensions/PacketTunnel/` | `NEPacketTunnelProvider`: сетевые настройки, старт и стоп, сообщения приложения, контроль памяти, привязка адаптеров `EngineXray`/`EngineMihomo` к мостам (расширение на движок) | скомпилировано на macOS CI без подписи; не запускалось |
| `Apps/` | приложение на SwiftUI (экраны Подключение, Профили, Настройки, Правила, DNS, Автоподключение, инструменты Профи; строка меню macOS, панель tvOS) и спецификация XcodeGen для iOS/iPadOS, macOS, tvOS, visionOS | скомпилировано на macOS CI без подписи; не запускалось |
| `Cores/BuildScripts/` | сборка и проверка XCFramework обоих мостов; скрипты проверки мостов на Linux (C ABI, netns, стенд tun, правка Apple для Mihomo) | Linux — да; XCFramework — на macOS CI |
| `Benchmarks/` | замеры моста и маршрутизации, тест паритета с роутером Xray | Linux — да |
| `Tests/Fixtures/`, `Tools/` | корпус ссылок и конфигов, проверка настоящими Xray и Mihomo, обёртки сборки | Linux — да |
| `RESEARCH.md`, `Documentation/Research/` | результаты аудита движков, референс-клиентов и платформ | — |
| `PROTOCOL_MATRIX.md`, `PLATFORM_MATRIX.md`, `COMPETITOR_MATRIX.md`, `LICENSE_AUDIT.md` | матрицы и аудит лицензий | — |
| `TECHNICAL_RISKS.md` | реестр рисков R-01…R-22 | — |
| `Documentation/ADR/` | архитектурные решения 0001–0009, ревью ADR | — |
| `Documentation/Architecture/`, `Documentation/Performance/`, `Documentation/Protocols/` | архитектура, замеры, форматы и справочник Xray | — |
| `Documentation/Security/THREAT_MODEL.md` | модель угроз, первая версия | — |

Исходников движков в репозитории нет: мосты подключают Xray-core и Mihomo как Go-зависимости (`Cores/Bridge/go.mod`, `Cores/MihomoBridge/go.mod`). Собранные библиотеки в git не хранятся.

## Сборка и тесты

Чистые Swift-модули не зависят от движков и от Xcode-проекта:

```sh
swift build
swift test
```

Нужен Swift 5.9 или новее (`// swift-tools-version:5.9` в `Package.swift`); проверено на 5.10.1. Внешних зависимостей у пакета нет.

Те же две команды выполняет CI (`.github/workflows/swift-package.yml`) на macOS и в Linux-контейнере; мосты на Linux проверяют `bridge-go.yml` и `mihomo-bridge-go.yml`, сборку для Apple — `apple.yml`. Все четыре зелёные на 2026-11-27, коммит `67016bd` (`STATUS.md` §2.0).

Приложение и расширение этой командой не собираются: `Cores/BuildScripts/bridge-apple-xcframework.sh`, затем `cd Apps && xcodegen generate`, затем `xcodebuild` со схемой `NetworkPlatform-<вариант>-<платформа>` и конфигурацией `Debug-<вариант>` (или `Tools/apple-build-flavour.sh`) — см. [`Documentation/Apple/BUILD_ON_MAC.md`](Documentation/Apple/BUILD_ON_MAC.md). Неподписанная сборка проверена на CI. Подписанная сборка для TestFlight — `.github/workflows/testflight.yml` (только владелец репозитория, `gh workflow run testflight.yml -f marketing_version=0.1.0`, вариант `-f flavour=Dual|XrayOnly`), подробно в [`Documentation/Apple/TESTFLIGHT.md`](Documentation/Apple/TESTFLIGHT.md). Установка на устройство не проверена.

## Архитектура в пяти строках

1. Один движок на процесс Packet Tunnel; каждый движок — отдельный артефакт в отдельном расширении (ADR-0001).
2. Приложение не линкует Go: разбор профилей и компиляция конфигурации — на Swift (ADR-0001, ADR-0002).
3. Источник истины — собственная типизированная модель; конфиг движка — результат компиляции с отчётом о потерях (ADR-0002).
4. Swift не разбирает пакеты: для Xray он передаёт их пачками между `NEPacketTunnelFlow` и мостом (ADR-0001 §4.1; ADR-0003 §2 требует правки); приложение и расширение общаются через `sendProviderMessage`, без сетевых сокетов (ADR-0003).
5. Минимальные версии: iOS/iPadOS 17.0, macOS 14.0, tvOS 17.0, visionOS 1.0; visionOS — экспериментальный уровень (ADR-0005).

Все пять решений приняты по чтению исходников и документации и условны до проверки на Mac (ADR-0001 §7).

## Лицензия

**Лицензия не выбрана. Файла `LICENSE` в репозитории нет намеренно.**

Решение отложено до ответа владельца проекта: варианты, временные правила и вопросы — в [`Documentation/ADR/0006-licence-decision-deferred.md`](Documentation/ADR/0006-licence-decision-deferred.md), основание — в [`LICENSE_AUDIT.md`](LICENSE_AUDIT.md). До решения все права на код сохранены за автором, сторонние изменения не принимаются. ADR-0006 предполагал, что репозиторий не публикуется, но `origin` фактически — публичный репозиторий GitHub; это расхождение ждёт решения владельца (`STATUS.md` §3).

## Документы

- [`STATUS.md`](STATUS.md) — текущее состояние.
- [`ROADMAP.md`](ROADMAP.md) — этапы 0–10 и критерии выхода.
- [`CLAUDE.md`](CLAUDE.md) — постоянный контекст для кодовых агентов.
- [`SECURITY.md`](SECURITY.md), [`PRIVACY.md`](PRIVACY.md), [`CONTRIBUTING.md`](CONTRIBUTING.md), [`THIRD_PARTY_NOTICES.md`](THIRD_PARTY_NOTICES.md), [`CHANGELOG.md`](CHANGELOG.md).
