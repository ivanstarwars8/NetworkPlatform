// compiled on macOS CI, never run: Xcode 16.4, iOS/iPadOS, macOS, tvOS, visionOS, flavours XrayOnly,
// MihomoOnly and Dual, unsigned (CODE_SIGNING_ALLOWED=NO), GitHub Actions run 46077240856 (workflow apple.yml)
//
// Настройки: the level (which screens are shown) and about the app
// (version, engines in this build, bundled fonts and their licences).

import DesignSystem
import ProfileLibrary
import SwiftUI

struct SettingsScreen: View {
    @EnvironmentObject private var tunnel: TunnelController
    @EnvironmentObject private var library: ProfileLibraryModel
    @AppStorage(ExperienceLevel.storageKey) private var storedLevel = ExperienceLevel.basic.rawValue
    @Environment(\.areaSubdestinations) private var subdestinations

    private var level: ExperienceLevel { .effective(storedRawValue: storedLevel) }

    var body: some View {
        List {
            if !subdestinations.isEmpty {
                Section {
                    ForEach(subdestinations) { destination in
                        NavigationLink {
                            destination.screen
                        } label: {
                            DestinationLabel(destination: destination, showsSummary: true)
                        }
                        .bykRow()
                    }
                }
            }

            #if !os(iOS)
            Section {
                ForEach(ExperienceLevel.selectable, id: \.self) { candidate in
                    Button {
                        storedLevel = candidate.rawValue
                    } label: {
                        SelectableRow(candidate.title, subtitle: candidate.summary, isSelected: candidate == level)
                    }
                    .bykRow()
                }
            } header: {
                SectionHeader("Уровень")
            } footer: {
                Text("Уровень определяет, какие экраны видны. Скрытые экраны не работают в фоне.")
                    .font(.bykFootnote)
                    .foregroundStyle(Color.bykSecondaryInk)
            }

            #endif
            Section {
                ValueRow("Версия", value: SettingsScreen.versionText)
                ValueRow("Движки в сборке", value: library.availableEngines.map(SettingsScreen.engineName).joined(separator: ", "))
                #if os(iOS)
                Link(destination: ScopeSetting.providerGuide) {
                    Label("Руководство для провайдеров", systemImage: "book")
                }
                .bykRow()
                #endif
                NavigationLink {
                    FontLicencesView()
                } label: {
                    Text("Шрифты и лицензии").font(.bykBody)
                }
            } header: {
                SectionHeader("О приложении")
            } footer: {
                if library.availableEngines.count > 1 {
                    Text("Движок выбирается для каждого профиля: Профили → профиль → Движок.")
                        .font(.bykFootnote)
                        .foregroundStyle(Color.bykSecondaryInk)
                }
            }
            .bykRow()
        }
        .bykGroupedList()
        .navigationTitle("Настройки")
    }

    static func engineName(_ engine: TunnelEngine) -> String {
        switch engine {
        case .xray: return "Xray"
        case .mihomo: return "Mihomo"
        }
    }

    static var versionText: String {
        let info = Bundle.main.infoDictionary
        let version = info?["CFBundleShortVersionString"] as? String ?? "?"
        let build = info?["CFBundleVersion"] as? String ?? "?"
        return "\(version) (\(build))"
    }
}

/// The bundled fonts and their SIL Open Font License texts (the licence requires shipping them).
struct FontLicencesView: View {
    var body: some View {
        List {
            ForEach(FontFamily.allCases, id: \.self) { family in
                Section {
                    Text(BykFonts.available.contains(family) ? "Загружен" : "Не загрузился — используется системный шрифт.")
                        .font(.bykFootnote)
                        .foregroundStyle(Color.bykSecondaryInk)
                        .bykRow()
                    if let licence = BykFonts.licence(of: family) {
                        Text(licence)
                            .font(.bykCaption)
                            .foregroundStyle(Color.bykInk)
                            .bykRow()
                    }
                } header: {
                    SectionHeader(family.familyName)
                }
            }
        }
        .bykGroupedList()
        .navigationTitle("Шрифты и лицензии")
    }
}
