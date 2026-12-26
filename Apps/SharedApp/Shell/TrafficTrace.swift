#if os(iOS)
import SwiftUI

/// The dotted baseline is the empty state. A fresh reading never inherits an old session.
struct TrafficTrace: View {
    let speed: Double?
    @State private var samples = [Double]()
    var body: some View {
        Canvas { canvas, size in
            let bottom = size.height - 4
            var baseline = Path()
            baseline.move(to: CGPoint(x: 0, y: bottom))
            baseline.addLine(to: CGPoint(x: size.width, y: bottom))
            canvas.stroke(baseline, with: .color(.white.opacity(0.42)), style: StrokeStyle(lineWidth: 1.2, dash: [2, 4]))
            guard !samples.isEmpty else { return }
            let scale = max(1, samples.max() ?? 1)
            var graph = Path()
            var end = CGPoint.zero
            for (index, value) in samples.enumerated() {
                let x = size.width * CGFloat(29 - samples.count + index) / 28
                let y = bottom - CGFloat(value / scale) * (bottom - 4)
                end = CGPoint(x: x, y: y)
                if index == 0 { graph.move(to: end) } else { graph.addLine(to: end) }
            }
            canvas.stroke(graph, with: .color(.white), style: StrokeStyle(lineWidth: 2, lineCap: .round, lineJoin: .round))
            canvas.fill(Path(ellipseIn: CGRect(x: end.x - 3, y: end.y - 3, width: 6, height: 6)), with: .color(.white))
        }
        .onChange(of: speed, initial: true) {
            guard let speed, speed.isFinite else { samples = []; return }
            samples.append(max(0, speed))
            if samples.count > 29 { samples.removeFirst() }
        }
        .accessibilityHidden(true)
    }
}
#endif
