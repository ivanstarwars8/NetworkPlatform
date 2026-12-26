#if os(iOS)
import SwiftUI

/// The highlights are static. Only the data in the foreground changes during a session.
struct ScopeGlass: View {
    let name: String
    @Environment(\.accessibilityReduceTransparency) private var opaque
    @Environment(\.scopeTint) private var accent
    @AppStorage("scope.accent") private var theme = "aurora"

    private var colors: (Color, Color) {
        let aqua = Color(red: 0.02, green: 0.95, blue: 0.88)
        let blue = Color(red: 0.16, green: 0.41, blue: 1)
        let iris = Color(red: 0.61, green: 0.36, blue: 1)
        let rose = Color(red: 1, green: 0.36, blue: 0.61)
        switch theme {
        case "graphite": return (Color(white: 0.86), Color(red: 0.44, green: 0.55, blue: 0.72))
        case "honey": return (Color(red: 1, green: 0.73, blue: 0.20), Color(red: 1, green: 0.28, blue: 0.15))
        case "aurora":
            switch name {
            case "smart", "automation", "doctor": return (aqua, blue)
            case "traffic", "engine", "session": return (iris, blue)
            case "source", "subscriptions": return (rose, iris)
            case "dns", "profiles": return (.cyan, aqua)
            case "connection": return (aqua, blue)
            default: return (blue, iris)
            }
        case "blue", "cyan": return (.cyan, blue)
        case "pink": return (rose, iris)
        case "lime": return (accent, aqua)
        default: return (accent, rose)
        }
    }

    var body: some View {
        let power = name == "connection"
        let primary = name == "smart" || name == "traffic"
        let (light, depth) = colors
        GeometryReader { geo in
            let size = max(geo.size.width, geo.size.height)
            ZStack {
                if opaque {
                    Color(white: 0.10)
                    depth.opacity(power || primary ? 0.55 : 0.15)
                } else {
                    Color(white: 0.08).opacity(0.52)
                    LinearGradient(colors: [depth.opacity(power ? 0.62 : primary ? 0.45 : 0.15),
                                            light.opacity(0.045)], startPoint: .topLeading, endPoint: .bottomTrailing)
                    RadialGradient(colors: [light.opacity(power ? 0.90 : primary ? 0.84 : 0.28), .clear],
                                   center: UnitPoint(x: power ? 0.94 : 0.93, y: power ? 0.75 : 0.03),
                                   startRadius: 0, endRadius: size * (power ? 0.64 : 0.85))
                    RadialGradient(colors: [depth.opacity(primary ? 0.84 : power ? 0.56 : 0.13), .clear],
                                   center: UnitPoint(x: 0.45, y: 1.15), startRadius: 0, endRadius: size * 0.78)
                    LinearGradient(colors: [.white.opacity(0.09), .clear, .black.opacity(0.22)],
                                   startPoint: .topLeading, endPoint: .bottomLeading)
                    if #available(iOS 26, *) {
                        Color.clear.glassEffect(.clear, in: .rect(cornerRadius: power ? 29 : 21))
                    } else {
                        Rectangle().fill(.ultraThinMaterial).opacity(0.26)
                    }
                }
            }
        }
        .environment(\.colorScheme, .dark)
    }
}
#endif
