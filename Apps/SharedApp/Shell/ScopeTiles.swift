#if os(iOS)
import DesignSystem
import SwiftUI
import EngineSelection
import DomainModels
import ProfileLibrary

enum ScopeTilePage: String, Hashable {
    case profiles, traffic, tools, diagnostics, subscriptions, dns, rules, engine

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
        }
    }
}

struct ScopeTiles: View {
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var library: ProfileLibraryModel
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage("scope.haptics") private var haptics = true
    @AppStorage("scope.photoTiles") private var photos = true
    let phase: ConnectionPhase
    let throughput: Throughput?
    @Binding var showingImport: Bool
    @Binding var page: ScopeTilePage?
    @State private var starting = false
    @Binding var scan: Bool
    @Environment(\.horizontalSizeClass) private var widthClass
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @ScaledMetric private var unit: CGFloat = 82
    private var side: CGFloat { max(unit, widthClass == .regular ? 97 : 82) }
    private var double: CGFloat { side * 2 + 7 }
    private var needsProfile: Bool { phase.action == .connect && library.connectBlocker != nil }
    private var engines: String { library.availableEngines.map(\.displayName).joined(separator: " + ") }

    var body: some View {
        VStack(spacing: 7) {
            header
            primaryAction
            if size.isAccessibilitySize {
                profiles
                traffic
                subscriptions
                dns
                rules
                engine
                tests
                diagnostics
            } else {
                HStack(alignment: .top, spacing: 7) {
                    VStack(spacing: 7) {
                        profiles
                        HStack(spacing: 7) { rules; engine }
                        tests
                    }
                    .frame(maxWidth: .infinity)
                    VStack(spacing: 7) {
                        HStack(spacing: 7) { subscriptions; dns }
                        traffic
                        diagnostics
                    }
                    .frame(maxWidth: .infinity)
                }
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    private var header: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(verbatim: "GO BULL SMART ENGINE")
                    .font(.subheadline.weight(.semibold)).tracking(1.7)
                Spacer(minLength: 4)
                Button { scan = true } label: {
                    Image(systemName: "qrcode.viewfinder").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Сканировать")
                Button { showingImport = true } label: {
                    Image(systemName: "plus").frame(width: 44, height: 44)
                }
                .accessibilityLabel("Добавить профиль")
            }
            .font(.title2.weight(.light))
            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 18) {
                    Text("главная").accessibilityAddTraits(.isHeader)
                    Button("профили") { page = .profiles }.foregroundStyle(Color.bykSecondaryInk.opacity(0.65))
                    Button("проверки") { page = .tools }.foregroundStyle(Color.bykSecondaryInk.opacity(0.65))
                }
                .font(.system(size: 52, weight: .light)).tracking(-1.6)
            }
        }
        .foregroundStyle(Color.bykInk)
        .padding(.bottom, 9)
    }

    private var primaryAction: some View {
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
                    Text(LocalizedStringKey(phase.stateWord))
                        .font(.largeTitle.weight(.light)).minimumScaleFactor(0.65)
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
                .frame(width: 80, height: 80)
                .background {
                    if opaque { Circle().fill(Color(white: 0.15)) }
                    else { Circle().fill(.ultraThinMaterial).environment(\.colorScheme, .light).opacity(0.56) }
                }
                .overlay(Circle().strokeBorder(LinearGradient(colors: [.white.opacity(0.9), .white.opacity(0.12),
                                                                       .white.opacity(0.72)],
                                                               startPoint: .topLeading, endPoint: .bottomTrailing)))
                .shadow(color: .black.opacity(0.16), radius: 10, y: 4)
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: double, alignment: .leading)
            .contentShape(Rectangle())
        }
        .disabled(phase.action == .none || starting)
        .scopeTileArtwork("connection", enabled: photos, hero: true)
    }

    private var profiles: some View {
        tile(.profiles, "Профили", "square.stack.3d.up", library.selectedProfile?.name)
    }
    private var traffic: some View { tile(.traffic, "Трафик", "waveform.path.ecg", rate) }
    private var tests: some View { wide(.tools, "Проверки", "gauge.with.dots.needle.67percent", "TCP · DNS · TLS") }
    private var diagnostics: some View { wide(.diagnostics, "Диагностика", "stethoscope", engines) }
    private var subscriptions: some View { shortcut(.subscriptions, "Подписки", "arrow.triangle.2.circlepath") }
    private var dns: some View { shortcut(.dns, "DNS", "globe") }
    private var rules: some View { shortcut(.rules, "Правила", "arrow.triangle.branch") }
    private var engine: some View { shortcut(.engine, "Ядро", "cpu") }

    private var rate: String? {
        guard let throughput else { return nil }
        let down = UnitFormat.speed(bitsPerSecond: throughput.downBitsPerSecond)
        let up = UnitFormat.speed(bitsPerSecond: throughput.upBitsPerSecond)
        return "↓ \(down.value) \(down.unit)  ↑ \(up.value) \(up.unit)"
    }

    private func tile(_ target: ScopeTilePage, _ title: LocalizedStringKey,
                      _ symbol: String, _ detail: String?) -> some View {
        Button { page = target } label: {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: symbol).font(.system(size: 45, weight: .light))
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                Text(title).font(.title3).minimumScaleFactor(0.8)
                if let detail {
                    Text(verbatim: detail).font(.caption.monospacedDigit())
                        .lineLimit(2).minimumScaleFactor(0.78)
                }
            }
            .shadow(color: .black.opacity(0.45), radius: 3)
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: double, maxHeight: double, alignment: .leading)
            .contentShape(Rectangle())
        }
        .scopeTileArtwork(target.rawValue, enabled: photos)
    }

    private func wide(_ target: ScopeTilePage, _ title: LocalizedStringKey,
                      _ symbol: String, _ detail: String) -> some View {
        Button { page = target } label: {
            HStack(spacing: 3) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.callout).minimumScaleFactor(0.72)
                    Text(verbatim: detail).font(.caption).lineLimit(2).minimumScaleFactor(0.75)
                }
                Spacer(minLength: 0)
                Image(systemName: symbol).font(.title3.weight(.light))
            }
            .padding(11)
            .frame(maxWidth: .infinity, minHeight: side, alignment: .leading)
            .contentShape(Rectangle())
        }
        .scopeTileArtwork(target.rawValue, enabled: photos)
    }

    private func shortcut(_ target: ScopeTilePage, _ title: LocalizedStringKey, _ symbol: String) -> some View {
        Button { page = target } label: {
            VStack(spacing: 10) {
                Image(systemName: symbol).font(.title2.weight(.light))
                Text(title).font(.caption).lineLimit(size.isAccessibilitySize ? 2 : 1).minimumScaleFactor(0.7)
            }
            .padding(5)
            .frame(maxWidth: .infinity, minHeight: side)
            .contentShape(Rectangle())
        }
        .scopeTileArtwork(target.rawValue, enabled: photos)
    }
}
#endif
