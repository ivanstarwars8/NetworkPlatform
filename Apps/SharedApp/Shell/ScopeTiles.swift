#if os(iOS)
import DesignSystem
import SwiftUI
import EngineSelection
import DomainModels
import ProfileLibrary

struct ScopeTiles: View {
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var library: ProfileLibraryModel
    @Environment(\.scopeTint) private var tint
    @Environment(\.dynamicTypeSize) private var size
    @AppStorage("scope.haptics") private var haptics = true
    let phase: ConnectionPhase
    let throughput: Throughput?
    @Binding var showingImport: Bool
    @State private var starting = false

    var body: some View {
        VStack(spacing: 7) {
            Button {
                if haptics { UIImpactFeedbackGenerator(style: .soft).impactOccurred() }
                if phase.action == .connect && library.connectBlocker != nil {
                    showingImport = true
                } else {
                    starting = true
                    Task {
                        defer { starting = false }
                        await tunnel.performPrimaryAction(library: library)
                    }
                }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 10) {
                        Text(LocalizedStringKey(phase.stateWord)).font(.largeTitle.weight(.light)).minimumScaleFactor(0.66)
                        if phase.action == .connect && library.connectBlocker != nil {
                            Text("Добавить профиль").font(.headline)
                        } else {
                            Text(LocalizedStringKey(phase.actionTitle ?? phase.stateWord)).font(.headline)
                        }
                    }
                    Spacer()
                    if starting || phase.isWaiting {
                        ProgressView().tint(.white)
                    } else {
                        Image(systemName: phase.action == .connect && library.connectBlocker != nil ? "plus.circle" : "power.circle")
                            .font(.system(size: 48, weight: .thin))
                    }
                }
                .padding(18).frame(maxWidth: .infinity, minHeight: 128)
                .background { Rectangle().fill(tint.gradient).opacity(0.72) }
                .background(.black)
                .clipShape(RoundedRectangle(cornerRadius: 9))
            }
            .disabled(phase.action == .none || starting)
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 7), count: size.isAccessibilitySize ? 1 : 2), spacing: 7) {
                NavigationLink { ProfilesScreen() } label: {
                    tile("Профили", "square.stack.3d.up", library.selectedProfile?.name ?? "＋", Color(red: 0.05, green: 0.36, blue: 0.62))
                }
                NavigationLink { AnalyzerScreen() } label: {
                    tile("Трафик", "waveform.path.ecg", rate, Color(red: 0.02, green: 0.41, blue: 0.38))
                }
                NavigationLink { ToolboxScreen() } label: {
                    tile("Проверки", "scope", "TCP · DNS · TLS", Color(red: 0.32, green: 0.22, blue: 0.61))
                }
                NavigationLink { DiagnosticsView() } label: {
                    tile("Диагностика", "cpu", library.availableEngines.map(\.displayName).joined(separator: " + "), Color(red: 0.13, green: 0.22, blue: 0.31))
                }
            }
        }
        .foregroundStyle(.white)
        .buttonStyle(.plain)
    }

    private var rate: String {
        guard let throughput else { return "↓ —   ↑ —" }
        let down = UnitFormat.speed(bitsPerSecond: throughput.downBitsPerSecond)
        let up = UnitFormat.speed(bitsPerSecond: throughput.upBitsPerSecond)
        return "↓ \(down.value) \(down.unit)  ↑ \(up.value) \(up.unit)"
    }

    private func tile(_ title: LocalizedStringKey, _ symbol: String, _ detail: String, _ color: Color) -> some View {
        VStack(alignment: .leading, spacing: 5) {
            Image(systemName: symbol).font(.title2.weight(.light)).padding(.bottom, 6)
            Text(title).font(.title3.weight(.regular)).minimumScaleFactor(0.8)
            Text(detail).font(.caption.monospacedDigit()).lineLimit(2).minimumScaleFactor(0.75)
        }
        .frame(maxWidth: .infinity, minHeight: 90, alignment: .topLeading)
        .padding(13).background(color.gradient, in: RoundedRectangle(cornerRadius: 8))
        .contentShape(Rectangle())
    }
}
#endif
