#if os(iOS)
import DesignSystem
import SwiftUI
import EngineSelection
import DomainModels
import ProfileLibrary

enum ScopeTilePage: String, Hashable {
    case profiles, traffic, tools, diagnostics, subscriptions, dns, rules, engine, source, smart, doctor, leaks, session, automation

    @ViewBuilder var destination: some View {
        switch self {
        case .profiles: ProfilesScreen()
        case .traffic: AnalyzerScreen()
        case .tools: ToolboxScreen()
        case .diagnostics: DiagnosticsView()
        case .subscriptions: ScopeSubscriptionsView()
        case .dns: DNSScreen()
        case .rules: RulesScreen()
        case .engine: ScopeEngineView()
        case .source: SmartSourceLink()
        case .smart: SmartConnectView()
        case .doctor: SmartDoctorView()
        case .leaks: DNSLeakTool()
        case .session: SmartSessionView()
        case .automation: AutomationScreen()
        }
    }
}

struct ScopeTiles: View {
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var library: ProfileLibraryModel
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage("scope.photoTiles") private var photos = true
    let phase: ConnectionPhase
    let throughput: Throughput?
    @Binding var showingImport: Bool
    @Binding var page: ScopeTilePage?
    @Environment(\.scenePhase) private var scene
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityVoiceOverEnabled) private var voiceOver
    @AppStorage("engine.tiles") private var liveTiles = true
    @AppStorage("engine.lastLeak") private var lastLeak = ""
    @AppStorage("engine.lastLeakAt") private var lastLeakAt = 0.0
    @AppStorage("engine.timer") private var timer = 0
    @State private var back = false
    @Binding var scan: Bool
    @Environment(\.horizontalSizeClass) private var widthClass
    @ScaledMetric private var unit: CGFloat = 82
    private var side: CGFloat { max(unit, widthClass == .regular ? 97 : 82) }
    private var double: CGFloat { side * 2 + 9 }
    private var shouldFlip: Bool {
        liveTiles && !reduceMotion && !voiceOver && scene == .active &&
            !ProcessInfo.processInfo.isLowPowerModeEnabled && (phase == .connected || library.selectedProfile?.sourceInfo != nil)
    }

    private var engines: String { library.availableEngines.map(\.displayName).joined(separator: " + ") }

    var body: some View {
        VStack(spacing: 9) {
            header
            if size.isAccessibilitySize {
                smart
                source
                profiles
                traffic
                doctor
                leaks
                automation
                session
                subscriptions
                dns
                rules
                engine
                tests
                diagnostics
            } else {
                HStack(alignment: .top, spacing: 9) {
                    VStack(spacing: 9) {
                        smart
                        HStack(spacing: 9) { rules; engine }
                        doctor
                        HStack(spacing: 9) { testsShortcut; automation }
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 9) {
                        traffic
                        HStack(spacing: 9) { subscriptions; dns }
                        source
                        HStack(spacing: 9) { leaks; session }
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .task(id: shouldFlip) {
            guard shouldFlip else { back = false; return }
            while !Task.isCancelled {
                try? await Task.sleep(for: .seconds(14))
                guard !Task.isCancelled, !ProcessInfo.processInfo.isLowPowerModeEnabled else { return }
                withAnimation(.easeInOut(duration: 0.42)) { back.toggle() }
            }
        }
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 15) {
            HStack(spacing: 10) {
                Image("BullMark").resizable().frame(width: 42, height: 42)
                    .clipShape(RoundedRectangle(cornerRadius: 12)).accessibilityHidden(true)
                VStack(alignment: .leading, spacing: 0) {
                    Text(verbatim: "Go Bull").font(.title2.weight(.semibold))
                    Text(verbatim: "Smart Engine").font(.footnote.weight(.medium)).foregroundStyle(.secondary)
                }.lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 0)
                HStack(spacing: 0) {
                    Button { scan = true } label: {
                        Image(systemName: "qrcode.viewfinder").frame(width: 46, height: 46)
                    }.accessibilityLabel("Сканировать")
                    Button { showingImport = true } label: {
                        Image(systemName: "plus").frame(width: 46, height: 46)
                    }.accessibilityLabel("Добавить профиль")
                }
                .font(.title3.weight(.medium))
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.white.opacity(0.13)))
            }
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(alignment: .firstTextBaseline, spacing: 21) {
                    Text("Обзор").foregroundStyle(Color.bykInk).font(.largeTitle.weight(.semibold)).accessibilityAddTraits(.isHeader)
                    Button("Профили") { page = .profiles }
                    Button("Проверки") { page = .tools }
                    Button("Диагностика") { page = .diagnostics }
                }
                .foregroundStyle(Color.bykSecondaryInk)
                .font(.title3.weight(.medium))
                .tracking(-0.4)
            }
        }
        .foregroundStyle(Color.bykInk)
        .padding(.bottom, 8)
    }

    private var selectedNode: Outbound? {
        guard let profile = library.selectedProfile else { return nil }
        if phase == .connected, let live = library.running, live.profileID == profile.id, let tag = live.currentTag {
            return profile.outbound(tagged: tag)
        }
        if case let .server(tag) = library.choice(of: profile.id) { return profile.outbound(tagged: tag) }
        return profile.outbounds.count == 1 ? profile.outbounds.first : nil
    }
    private var country: String {
        if let item = selectedNode, let profile = library.selectedProfile {
            return ScopeCountry.label(profile, item)
        }
        return library.selectedProfile == nil ? "Выбрать сервер" : "Авто · выбор узла"
    }
    private var smart: some View {
        let detail = selectedNode.map { ProfileLibraryModel.name(of: $0) } ?? library.selectedProfile?.name ?? "Страна и избранное"
        return tile(.smart, back ? "Сервер" : "Smart Connect", back ? "server.rack" : "location.north.fill", back ? detail : country)
    }
    private var source: some View {
        let info = library.selectedProfile?.sourceInfo
        let text = back ? (info?.announcement ?? info?.statusLabel) : (info?.usageLabel ?? info?.descriptionText)
        return wide(.source, "Подписка", "rectangle.stack", text ?? library.selectedProfile?.name ?? "Сведения и лимиты")
    }
    private var doctor: some View {
        let report = library.smartResult
        let detail: String
        if let state = tunnel.traffic?.flow?.phase, state != .observing {
            detail = state.caption
        } else if let report, report.reachable {
            detail = "HTTPS 204 · \(report.elapsedMs) мс"
        } else if let report, report.verified {
            if let date = report.checkedAt, Date().timeIntervalSince(date) < 120 {
                detail = back ? "64 КиБ · получено" : "Ответ · \(report.elapsedMs) мс"
            } else { detail = "Прошлый замер · \(report.elapsedMs) мс" }
        } else { detail = report == nil ? "DNS · TLS · IP" : "Маршрут не подтверждён" }
        return wide(.doctor, "Network Doctor", "stethoscope", detail)
    }
    private var leaks: some View {
        let recent = Date().timeIntervalSince1970 - lastLeakAt < 120 && lastLeakAt > (tunnel.scopeConnectedSince?.timeIntervalSince1970 ?? .greatestFiniteMagnitude)
        return shortcut(.leaks, recent && back ? LocalizedStringKey(lastLeak) : "Утечки", "drop")
    }
    private var session: some View {
        shortcut(.session, timer > 0 && !tunnel.automation.connectOnDemand ? LocalizedStringKey("\(timer) мин") : "Таймер", "timer")
    }
    private var automation: some View {
        shortcut(.automation, "Авто", tunnel.automation.connectOnDemand ? "bolt.fill" : "bolt")
    }
    private var testsShortcut: some View { shortcut(.tools, "Проверки", "gauge.with.dots.needle.67percent") }
    private var profiles: some View { shortcut(.profiles, "Профили", "square.stack.3d.up") }
    private var traffic: some View {
        let detail = tunnel.traffic.map { "↓ " + UnitFormat.bytes($0.downlinkBytes) + "  ↑ " + UnitFormat.bytes($0.uplinkBytes) }
        return tile(.traffic, back && detail != nil ? "За сессию" : "Трафик",
                    back ? "arrow.down.arrow.up" : "waveform.path.ecg", back ? detail : (rate ?? "Нет активной сессии"))
    }
    private var tests: some View { wide(.tools, "Проверки", "gauge.with.dots.needle.67percent", "TCP · DNS · TLS") }
    private var diagnostics: some View { wide(.diagnostics, "Диагностика", "stethoscope", engines) }
    private var subscriptions: some View { shortcut(.subscriptions, "Подписки", "arrow.triangle.2.circlepath") }
    private var dns: some View { shortcut(.dns, "DNS", "globe") }
    private var rules: some View { shortcut(.rules, "Правила", "arrow.triangle.branch") }
    private var engine: some View {
        let name = library.selectedProfile.map { library.plannedEngine(for: $0).displayName }
        return shortcut(.engine, LocalizedStringKey(library.running?.engine.displayName ?? name ?? "Ядро"), "cpu")
    }

    private var rate: String? {
        guard let throughput else { return nil }
        let down = UnitFormat.speed(bitsPerSecond: throughput.downBitsPerSecond)
        let up = UnitFormat.speed(bitsPerSecond: throughput.upBitsPerSecond)
        return "↓ \(down.value) \(down.unit)  ↑ \(up.value) \(up.unit)"
    }

    private func tile(_ target: ScopeTilePage, _ title: LocalizedStringKey,
                      _ symbol: String, _ detail: String?) -> some View {
        Button { page = target } label: {
            VStack(alignment: .leading, spacing: 5) {
                HStack {
                    Image(systemName: symbol).font(.title2.weight(.medium))
                    Spacer()
                    Image(systemName: "arrow.up.right").font(.footnote.weight(.semibold)).opacity(0.75)
                }
                Spacer(minLength: 0)
                if target == .traffic {
                    TrafficTrace(speed: throughput?.downBitsPerSecond).frame(height: 42)
                }
                Text(title).font(.headline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.75)
                if let detail {
                    Text(LocalizedStringKey(detail)).font(.caption.monospacedDigit())
                        .lineLimit(2).minimumScaleFactor(0.74).foregroundStyle(.white.opacity(0.89))
                }
            }
            .padding(15)
            .background {
                if target == .smart {
                    GeometryReader { geo in
                        Image(systemName: "globe.europe.africa.fill").resizable().scaledToFit()
                            .frame(width: geo.size.width * 0.81)
                            .foregroundStyle(.white.opacity(0.21))
                            .rotationEffect(.degrees(-20))
                            .position(x: geo.size.width * 0.84, y: geo.size.height * 0.26)
                    }.accessibilityHidden(true)
                }
            }
            .frame(maxWidth: .infinity, minHeight: double, maxHeight: double, alignment: .leading)
            .contentShape(Rectangle())
        }
        .scopeTileArtwork(target.rawValue, enabled: photos)
        .modifier(SmartFlip(reversed: back))
    }

    private func wide(_ target: ScopeTilePage, _ title: LocalizedStringKey,
                      _ symbol: String, _ detail: String) -> some View {
        Button { page = target } label: {
            HStack(spacing: 3) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.72)
                    Text(LocalizedStringKey(detail)).font(.caption).lineLimit(2).minimumScaleFactor(0.75)
                }
                Spacer(minLength: 0)
                Image(systemName: symbol).font(.title3.weight(.light))
            }
            .padding(12)
            .frame(maxWidth: .infinity, minHeight: side, alignment: .leading)
            .contentShape(Rectangle())
        }
        .scopeTileArtwork(target.rawValue, enabled: photos)
        .modifier(SmartFlip(reversed: back))
    }

    private func shortcut(_ target: ScopeTilePage, _ title: LocalizedStringKey, _ symbol: String) -> some View {
        Button { page = target } label: {
            VStack(spacing: 10) {
                Image(systemName: symbol).font(.title2.weight(.regular))
                Text(title).font(.caption.weight(.medium)).lineLimit(size.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.7)
            }
            .padding(5)
            .frame(maxWidth: .infinity, minHeight: side)
            .contentShape(Rectangle())
        }
        .scopeTileArtwork(target.rawValue, enabled: photos)
    }
}


private struct SmartFlip: ViewModifier, Animatable {
    var position: Double
    init(reversed: Bool) { position = reversed ? 1 : 0 }
    var animatableData: Double {
        get { position }
        set { position = newValue }
    }
    func body(content: Content) -> some View {
        content.rotation3DEffect(.degrees((position < 0.5 ? position : position - 1) * 160),
                                 axis: (x: 1, y: 0, z: 0), perspective: 0.24)
    }
}

private struct SmartSourceLink: View {
    @EnvironmentObject private var library: ProfileLibraryModel
    var body: some View {
        if let profile = library.selectedProfile, library.isSubscription(profile) {
            ScopeSourceView(profileID: profile.id)
        } else { ScopeSubscriptionsView() }
    }
}

struct ThumbControl: View {
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var library: ProfileLibraryModel
    @Environment(\.dynamicTypeSize) private var size
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @AppStorage("scope.haptics") private var haptics = true
    @AppStorage("scope.photoTiles") private var photos = true
    @State private var starting = false
    @Binding var showingImport: Bool
    private var phase: ConnectionPhase { tunnel.phase }
    private var needsProfile: Bool { phase.action == .connect && library.connectBlocker != nil }
    var body: some View {
        Button {
            if haptics { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
            if needsProfile {
                showingImport = true
            } else {
                starting = true
                Task {
                    defer { starting = false }
                    await tunnel.performPrimaryAction(library: library)
                }
            }
        } label: {
            let layout = size.isAccessibilitySize ? AnyLayout(VStackLayout(alignment: .leading)) : AnyLayout(HStackLayout())
            layout {
                VStack(alignment: .leading, spacing: 8) {
                    if phase == .connected, let state = tunnel.traffic?.flow?.phase, state != .observing {
                        Label(LocalizedStringKey(state.caption),
                              systemImage: state == .testing ? "arrow.clockwise" : state == .selected ? "checkmark.circle" : "exclamationmark.triangle")
                            .font(.title3.weight(.semibold)).lineLimit(2).minimumScaleFactor(0.76)
                    } else {
                        Text(LocalizedStringKey(phase.stateWord))
                            .font(.title.weight(.semibold)).minimumScaleFactor(0.65)
                    }
                    if needsProfile {
                        Text("Добавить профиль").font(.subheadline)
                    } else if let action = phase.actionTitle {
                        Text(LocalizedStringKey(action)).font(.subheadline)
                    }
                }
                .shadow(color: .black.opacity(0.55), radius: 4)
                Spacer(minLength: 0)
                Group {
                    if starting || phase.isWaiting {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: needsProfile ? "plus" : "power")
                            .font(.system(size: 36, weight: .light))
                    }
                }
                .frame(width: 72, height: 72)
                .background {
                    if opaque { Circle().fill(Color(white: 0.15)) }
                    else if #available(iOS 26, *) { Color.clear.glassEffect(.clear.interactive(), in: .circle) }
                    else { Circle().fill(.ultraThinMaterial).opacity(0.72) }
                }
                .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.12),
                                                                       .white.opacity(0.72)],
                                                               startPoint: .topLeading, endPoint: .bottomTrailing)))
                .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
            }
            .padding(15)
            .frame(maxWidth: .infinity, minHeight: 104, alignment: .leading)
            .contentShape(Rectangle())
        }
        .disabled(phase.action == .none || starting)
        .buttonStyle(.plain)
        .foregroundStyle(.white)
        .scopeTileArtwork("connection", enabled: photos, hero: true)
    }

}
#endif
