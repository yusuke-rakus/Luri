import SwiftUI
import LURICore

struct HistogramView: View {
    private static let red = Color(red: 0.66, green: 0.32, blue: 0.30)
    private static let green = Color(red: 0.24, green: 0.55, blue: 0.25)
    private static let blue = Color(red: 0.20, green: 0.33, blue: 0.58)

    @Bindable var editor: Editor

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        let stats = editor.histogram
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                warning("黒つぶれ", count: stats?.blacks, active: $editor.showBlacks, color: Self.blue)
                Spacer(minLength: 4)
                warning("白飛び", count: stats?.whites, active: $editor.showWhites, color: Self.red)
            }
            Canvas { context, size in
                guard let stats else { return }
                let channels = [stats.red, stats.green, stats.blue]
                let maximum = CGFloat(max(1, channels.compactMap { $0.max() }.max() ?? 1))
                let colors = [Self.red, Self.green, Self.blue]
                for (values, color) in zip(channels, colors) {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: size.height))
                    for (i, n) in values.enumerated() {
                        path.addLine(to: CGPoint(x: 1 + (size.width - 2) * CGFloat(i) / 255,
                                                 y: size.height - (size.height - 3) * sqrt(CGFloat(n) / maximum)))
                    }
                    path.addLine(to: CGPoint(x: size.width, y: size.height))
                    context.fill(path, with: .color(color.opacity(0.52)))
                    context.stroke(path, with: .color(color.opacity(0.75)), lineWidth: 1)
                }
            }
            .frame(height: 78)
            .background(Color(white: 0.105))
            .clipShape(.rect(cornerRadius: 6))
            .accessibilityLabel("RGB ヒストグラム")
        }
    }

    private func warning(_ title: String, count: Int?, active: Binding<Bool>, color: Color) -> some View {
        let value: String
        if let count, let stats = editor.histogram {
            let percent = 100 * Double(count) / Double(stats.count)
            value = (stats.quick ? "約" : "") + (percent > 0 && percent < 0.1 ? "0.1%未満" : String(format: "%.1f%%", percent))
        } else { value = "—" }
        return Toggle(isOn: active) {
            HStack(spacing: 4) {
                Text(title)
                Text(value).monospacedDigit()
            }
            .font(.caption)
            .lineLimit(1)
            .minimumScaleFactor(0.85)
        }
        .controlSize(.small)
        .toggleStyle(.button).tint(color).help("\(title)の強調を切り替え")
        .accessibilityLabel("\(title) \(value)")
    }
}
