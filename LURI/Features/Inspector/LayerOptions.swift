import SwiftUI
import LURICore

struct LayerOptions: View {
    let editor: Editor
    let layer: AdjustmentLayer

    private var amount: Binding<Double> {
        Binding(get: { layer.style.opacity }, set: { value in
            var style = layer.style
            style.opacity = value
            editor.edit(.style(layer.id, style))
        })
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Text("適用量")
                Slider(value: amount.snapped(to: 1), in: 0...100, onEditingChanged: editor.adjusting)
                    .accessibilityLabel("適用量")
                Text(layer.style.opacity.formatted(.number.precision(.fractionLength(0...1))) + "%").monospacedDigit()
            }
            HStack {
                Button {
                    guard let store = editor.store, let frame = editor.frame, editor.crop == nil else { return }
                    editor.comparison = ComparisonState()
                    editor.maskSession = MaskSession(store: store, frame: frame)
                } label: {
                    Label(layer.style.masks.isEmpty ? "マスクを追加" : "マスクを編集（\(layer.style.masks.count)）",
                          systemImage: "circle.lefthalf.filled")
                }
                Spacer()
                Button("マスクと適用量をリセット", systemImage: "arrow.counterclockwise") {
                    editor.edit(.style(layer.id, .init()))
                }.labelStyle(.iconOnly).help("マスクと適用量をリセット")
                    .disabled(layer.style == LayerStyle())
            }
        }
        .padding(.top, 8).disabled(!layer.enabled)
    }
}

struct MaskSettings: View {
    let editor: Editor
    @Bindable var session: MaskSession

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            Text("対象").font(.headline)
            ScrollViewReader { reader in
                ScrollView {
                    VStack(alignment: .leading, spacing: 4) {
                        MaskBadge(title: "次の一筆", selected: session.selected == nil) {
                            session.index = nil
                            session.hand = false
                        }.id(-1)
                        ForEach(session.style.masks.indices, id: \.self) { i in
                            let mask = session.style.masks[i]
                            MaskBadge(title: "\(i+1)  \(mask.operation.rawValue)・\(mask.kind.rawValue)",
                                      selected: session.selected == i) {
                                session.index = i
                                session.hand = false
                            }.id(i)
                        }
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(height: CGFloat(min(5, session.style.masks.count+1)*28))
                .onChange(of: session.selected, initial: true) {
                    reader.scrollTo(session.selected ?? -1, anchor: .center)
                }
            }
            controls(Binding(get: { session.mask }, set: { session.update($0, editor: editor) }))
            if session.selected != nil {
                HStack {
                    Button("リセット") { session.update(LayerMask(session.mask.kind), editor: editor) }
                    Button("削除", role: .destructive) { session.update(nil, editor: editor) }
                }
            }
        }
        .frame(width: 245).padding()
    }

    @ViewBuilder private func controls(_ binding: Binding<LayerMask>) -> some View {
        let mask = binding.wrappedValue
        Picker("合成", selection: binding.operation) {
            ForEach(MaskOperation.allCases, id: \.self) { Text($0.rawValue).tag($0) }
        }.pickerStyle(.segmented).labelsHidden()
        Toggle("反転", isOn: binding.inverted)
        slider("ぼかし", binding.blur, 0...10, step: 0.1)
        switch mask.kind {
        case .brush:
            slider("半径", binding.radius, 0.1...50, step: 0.1)
            Text(session.selected == nil ? "ドラッグするたびに一筆追加します。" : "設定は選択した一筆に反映されます。")
        case .linear: Text("濃い側から薄い側へドラッグします。")
        case .radial: Text("中心から外周へドラッグします。")
        case .color:
            slider("色相", binding.hue, 0...359, unit: "°")
            slider("許容角", binding.tolerance, 1...180, unit: "°")
        case .depth, .luminance:
            if mask.kind == .depth { Text("推定距離　近 0% 〜 遠 100%") }
            slider("下限", Binding(get: { mask.lower }, set: { binding.lower.wrappedValue = min($0, mask.upper) }), 0...100)
            slider("上限", Binding(get: { mask.upper }, set: { binding.upper.wrappedValue = max($0, mask.lower) }), 0...100)
        default: EmptyView()
        }
    }

    private func slider(_ label: String, _ value: Binding<Double>, _ limits: ClosedRange<Double>,
                        step: Double = 1, unit: String = "%") -> some View {
        VStack(spacing: 3) {
            HStack {
                Text(label)
                Spacer()
                Text(value.wrappedValue.formatted(.number.precision(.fractionLength(0...1))) + unit).monospacedDigit()
            }
            Slider(value: value.snapped(to: step), in: limits, onEditingChanged: { active in
                if session.selected != nil { editor.adjusting(active) }
            }).accessibilityLabel(label)
        }
    }
}

private extension Binding where Value == Double {
    // Keep the native track continuous so macOS doesn't draw a tick below every step.
    func snapped(to step: Double) -> Binding<Double> {
        Binding(get: { wrappedValue }, set: { value in
            let snapped = (value / step).rounded() * step
            if snapped != wrappedValue { wrappedValue = snapped }
        })
    }
}
