import SwiftUI
import LumeCore

struct HistogramView: View {
    @Bindable var editor: Editor

    var body: some View {
        let stats = editor.histogram
        VStack(spacing: 8) {
            HStack(spacing: 0) {
                warning("黒つぶれ", count: stats?.blacks, active: $editor.showBlacks, color: .blue)
                Spacer(minLength: 4)
                warning("白飛び", count: stats?.whites, active: $editor.showWhites, color: .red)
            }
            Canvas { context, size in
                guard let stats else { return }
                let channels = [stats.red, stats.green, stats.blue]
                let maximum = CGFloat(max(1, channels.compactMap { $0.max() }.max() ?? 1))
                context.blendMode = .screen
                for (values, color) in zip(channels, [Color.red, .green, .blue]) {
                    var path = Path()
                    path.move(to: CGPoint(x: 0, y: size.height))
                    for (i, n) in values.enumerated() {
                        path.addLine(to: CGPoint(x: 1 + (size.width - 2) * CGFloat(i) / 255,
                                                 y: size.height - (size.height - 3) * sqrt(CGFloat(n) / maximum)))
                    }
                    path.addLine(to: CGPoint(x: size.width, y: size.height))
                    context.fill(path, with: .color(color.opacity(0.55)))
                    context.stroke(path, with: .color(color), lineWidth: 1)
                }
            }
            .frame(height: 78)
            .background(Color(white: 0.12))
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
