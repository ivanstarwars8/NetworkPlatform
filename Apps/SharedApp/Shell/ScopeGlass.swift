#if os(iOS)
import SwiftUI

/// The material is clipped to each tile, leaving the space between tiles completely black.
struct ScopeGlass: View {
    let name: String
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.scopeTint) private var accent
    @AppStorage("scope.accent") private var theme = "honey"

    private var hero: Bool { name == "connection" }
    private var traffic: Bool { name == "traffic" }
    private var warmEdge: Bool { name == "profiles" || name == "diagnostics" }
    private var light: Color {
        switch theme {
        case "honey": return Color(red: 1, green: 0.57, blue: 0.25)
        case "graphite": return Color(red: 0.70, green: 0.80, blue: 0.88)
        case "cyan": return Color(red: 0, green: 0.76, blue: 0.96)
        default: return accent
        }
    }
    private var reflection: Color {
        switch theme {
        case "honey": return Color(red: 0.81, green: 0.26, blue: 0.40)
        case "graphite": return Color(red: 0.43, green: 0.44, blue: 0.52)
        case "cyan": return Color(red: 0.34, green: 0.31, blue: 0.96)
        default: return accent.opacity(0.82)
        }
    }

    var body: some View {
        GeometryReader { area in
            let w = area.size.width
            let h = area.size.height
            ZStack {
                LinearGradient(colors: [Color(white: 0.145), Color(white: 0.06)],
                               startPoint: .topLeading, endPoint: .bottomTrailing)
                if opaque {
                    (warmEdge ? light : reflection).opacity(hero ? 0.38 : 0.16)
                } else {
                    if hero {
                        RadialGradient(colors: [reflection, .clear], center: .trailing,
                                       startRadius: 0, endRadius: w * 0.72)
                        RadialGradient(colors: [light.opacity(0.94), .clear], center: UnitPoint(x: 0.80, y: 1),
                                       startRadius: 0, endRadius: w * 0.52)
                    } else {
                        RadialGradient(colors: [(warmEdge ? light : reflection).opacity(traffic || warmEdge ? 0.5 : 0.32), .clear],
                                       center: origin, startRadius: 0, endRadius: max(w, h) * 0.96)
                    }
                    Rectangle().fill(.ultraThinMaterial).opacity(0.19)
                    if hero || traffic {
                        let ring = Ellipse()
                        ring.stroke(light.opacity(0.46), lineWidth: 29)
                            .blur(radius: 17)
                            .overlay(ring.stroke(.white.opacity(0.19), lineWidth: 0.8))
                            .frame(width: w * 1.65, height: h * 1.75)
                            .rotationEffect(.degrees(hero ? -26 : 22))
                            .position(x: w * (hero ? 0.73 : 0.16), y: h * (hero ? 1.54 : 1.31))
                    }
                }
            }
            .frame(width: w, height: h).clipped()
        }
        .environment(\.colorScheme, .dark)
    }

    private var origin: UnitPoint {
        switch name {
        case "traffic", "engine": return .topLeading
        case "profiles", "dns", "diagnostics": return .bottomLeading
        case "rules": return .topTrailing
        default: return .bottomTrailing
        }
    }
}
#endif
