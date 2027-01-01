import LURICore
import SwiftUI

struct CurveEditor: View {
    let editor: Editor
    let store: EditorStore
    @ViewState private var channel = CurveChannel.rgb
    @ViewState private var selected: Int?
    @ViewState private var dragging = false

    private var layer: AdjustmentLayer { store.current.layers[store.index] }
    private var points: [CurvePoint] { layer.curves[channel] ?? [] }
    private var tint: Color {
        switch channel {
        case .rgb: .primary
        case .red: .red
        case .green: .green
        case .blue: .blue
        }
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        Picker("チャンネル", selection: $channel) {
            ForEach(CurveChannel.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }
        .labelsHidden().pickerStyle(.segmented)
        .onChange(of: points.isEmpty) { if points.isEmpty { selected = nil } }
        .onChange(of: channel) { selected = nil }

        GeometryReader { proxy in
            let size = proxy.size
            let curve = ToneCurve(points)
            Canvas { context, size in
                var grid = Path()
                for i in 0...4 {
                    let x = size.width * Double(i) / 4, y = size.height * Double(i) / 4
                    grid.move(to: CGPoint(x: x, y: 0))
                    grid.addLine(to: CGPoint(x: x, y: size.height))
                    grid.move(to: CGPoint(x: 0, y: y))
                    grid.addLine(to: CGPoint(x: size.width, y: y))
                }
                grid.move(to: CGPoint(x: 0, y: size.height))
                grid.addLine(to: CGPoint(x: size.width, y: 0))
                context.stroke(grid, with: .color(.secondary.opacity(0.3)))
                var line = Path()
                line.move(to: CGPoint(x: 0, y: size.height))
                for i in 1...256 {
                    let x = Double(i) / 256
                    line.addLine(to: CGPoint(x: x * size.width, y: (1 - curve.output(x)) * size.height))
                }
                context.stroke(line, with: .color(tint), lineWidth: 1.7)
                for (index, point) in points.enumerated() {
                    let p = position(point, size)
                    let circle = Path(ellipseIn: CGRect(x: p.x - 4, y: p.y - 4, width: 8, height: 8))
                    context.fill(circle, with: .color(tint))
                    if selected == index {
                        context.stroke(Path(ellipseIn: circle.boundingRect.insetBy(dx: -3, dy: -3)), with: .color(tint))
                    }
                }
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                update(event, size)
            }.onEnded { _ in finish() })
            .accessibilityLabel(channel.name)
            .help("クリックで点を追加・選択、ドラッグで移動")
        }
        .frame(height: 156).padding(7).background(.quaternary, in: .rect(cornerRadius: 5))
        .onDisappear { finish() }
        HStack {
            if let selected, points.indices.contains(selected) {
                let p = points[selected]
                Text("\(p.x) → \(p.y)%").monospacedDigit()
                    .modifier(EditedAdjustmentStyle(changed: true))
                Button("点を削除", systemImage: "minus.circle") {
                    var next = points
                    next.remove(at: selected)
                    self.selected = nil
                    editor.edit(.curve(layer.id, channel, next))
                }.labelStyle(.iconOnly).help("選択した点を削除")
            } else {
                Text("クリックで点を追加").foregroundStyle(.secondary)
            }
            Spacer()
            Button("カーブをリセット") {
                selected = nil
                editor.edit(.resetCurves(layer.id))
            }.disabled(layer.curves.isEmpty && !Adjustment.regions.contains { layer.values[$0] != nil })
        }.font(.caption)
    }

    private func position(_ p: CurvePoint, _ size: CGSize) -> CGPoint {
        CGPoint(x: Double(p.x) * size.width / 100, y: Double(100 - p.y) * size.height / 100)
    }

    private func finish() {
        if dragging { dragging = false; editor.adjusting(false) }
    }

    private func update(_ event: DragGesture.Value, _ size: CGSize) {
        guard size.width > 0, size.height > 0 else { return }
        let x = min(99, max(1, Int((event.location.x * 100 / size.width).rounded())))
        let y = min(100, max(0, Int((100 - event.location.y * 100 / size.height).rounded())))
        var next = points
        if !dragging {
            func distance(_ i: Int) -> CGFloat {
                let p = position(next[i], size)
                return hypot(p.x - event.startLocation.x, p.y - event.startLocation.y)
            }
            if let i = next.indices.min(by: { distance($0) < distance($1) }), distance(i) <= 9 {
                selected = i
            } else if let i = next.firstIndex(where: { $0.x == x }) {
                selected = i
            } else {
                guard next.count < CurvePoint.limit else { NSSound.beep(); return }
                let index = next.firstIndex { $0.x > x } ?? next.count
                next.insert(CurvePoint(x, y), at: index)
                selected = index
            }
            dragging = true
            editor.adjusting(true)
            if next != points { editor.edit(.curve(layer.id, channel, next)) }
            return
        }
        guard let i = selected, next.indices.contains(i) else { return }
        let low = i == 0 ? 1 : next[i - 1].x + 1
        let high = i + 1 == next.count ? 99 : next[i + 1].x - 1
        next[i] = CurvePoint(min(high, max(low, x)), y)
        editor.edit(.curve(layer.id, channel, next))
    }
}
