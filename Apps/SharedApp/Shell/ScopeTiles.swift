#if os(iOS)
import DesignSystem
import SwiftUI
import EngineSelection
import DomainModels
import ProfileLibrary

enum ScopeTilePage: Hashable {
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
    @Environment(\.scopeTint) private var tint
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage("scope.haptics") private var haptics = true
    @AppStorage("scope.photoTiles") private var photos = true
    let phase: ConnectionPhase
    let throughput: Throughput?
    @Binding var showingImport: Bool
    @Binding var page: ScopeTilePage?
    @State private var starting = false
    @ScaledMetric private var height: CGFloat = 134

    private var needsProfile: Bool { phase.action == .connect && library.connectBlocker != nil }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 6, style: .continuous) }

    var body: some View {
        VStack(spacing: 7) {
            primaryAction
            LazyVGrid(columns: columns(size.isAccessibilitySize ? 1 : 2), spacing: 7) {
                tile(.profiles, "ScopeCabin", "Профили", "square.stack.3d.up", library.selectedProfile?.name)
                tile(.traffic, "ScopeTrail", "Трафик", "waveform.path.ecg", rate)
                tile(.tools, "ScopeBeacon", "Проверки", "scope", "TCP · DNS · TLS")
                tile(.diagnostics, "ScopeSky", "Диагностика", "stethoscope",
                     library.availableEngines.map(\.displayName).joined(separator: " + "))
            }
            LazyVGrid(columns: columns(size.isAccessibilitySize ? 2 : 4), spacing: 7) {
                shortcut(.subscriptions, "Подписки", "arrow.triangle.2.circlepath")
                shortcut(.dns, "DNS", "globe")
                shortcut(.rules, "Правила", "arrow.triangle.branch")
                shortcut(.engine, "Ядро", "cpu")
            }
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white)
    }

    private func columns(_ count: Int) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 7), count: count)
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
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 10) {
                    Text(LocalizedStringKey(phase.stateWord))
                        .font(.largeTitle.weight(.light)).minimumScaleFactor(0.65)
                    if needsProfile {
                        Text("Добавить профиль").font(.headline)
                    } else if let action = phase.actionTitle {
                        Text(LocalizedStringKey(action)).font(.headline)
                    }
                }
                .shadow(color: .black.opacity(0.6), radius: 4)
                Spacer(minLength: 0)
                Group {
                    if starting || phase.isWaiting {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: needsProfile ? "plus" : "power")
                            .font(.system(size: 28, weight: .light))
                    }
                }
                .frame(width: 56, height: 56)
                .background(.black.opacity(0.4), in: Circle())
                .overlay(Circle().strokeBorder(phase == .connected ? tint : .white, lineWidth: 1.4))
            }
            .padding(18)
            .frame(maxWidth: .infinity, minHeight: height * 1.14, alignment: .leading)
            .contentShape(Rectangle())
        }
        .disabled(phase.action == .none || starting)
        .scopeTileArtwork("ScopeAlps", enabled: photos, hero: true)
        .clipShape(shape)
    }

    private var rate: String? {
        guard let throughput else { return nil }
        let down = UnitFormat.speed(bitsPerSecond: throughput.downBitsPerSecond)
        let up = UnitFormat.speed(bitsPerSecond: throughput.upBitsPerSecond)
        return "↓ \(down.value) \(down.unit)  ↑ \(up.value) \(up.unit)"
    }

    private func tile(_ target: ScopeTilePage, _ asset: String, _ title: LocalizedStringKey,
                      _ symbol: String, _ detail: String?) -> some View {
        Button { page = target } label: {
            VStack(alignment: .leading, spacing: 4) {
                Image(systemName: symbol).font(.title2.weight(.light))
                    .shadow(color: .black, radius: 3)
                Spacer(minLength: 14)
                Text(title).font(.title3.weight(.medium)).minimumScaleFactor(0.78)
                if let detail {
                    Text(verbatim: detail).font(.caption.monospacedDigit())
                        .lineLimit(1).minimumScaleFactor(0.75)
                }
            }
            .shadow(color: .black.opacity(0.6), radius: 3)
            .padding(13)
            .frame(maxWidth: .infinity, minHeight: height, alignment: .leading)
            .contentShape(Rectangle())
        }
        .scopeTileArtwork(asset, enabled: photos)
        .clipShape(shape)
    }

    private func shortcut(_ target: ScopeTilePage, _ title: LocalizedStringKey, _ symbol: String) -> some View {
        Button { page = target } label: {
            VStack(spacing: 8) {
                Image(systemName: symbol).font(.title3.weight(.regular)).foregroundStyle(tint)
                Text(title).font(.caption).lineLimit(2).minimumScaleFactor(0.8)
            }
            .padding(.vertical, 12)
            .frame(maxWidth: .infinity, minHeight: 76)
            .background(Color.bykSurface, in: shape)
            .foregroundStyle(Color.bykInk)
            .contentShape(Rectangle())
        }
    }
}
#endif
