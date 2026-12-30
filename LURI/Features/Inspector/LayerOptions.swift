import SwiftUI
import LURICore

struct LayerOptions: View {
    let editor: Editor
    let layer: AdjustmentLayer
    @ViewState private var editing = false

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
                    editing = true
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
        .sheet(isPresented: $editing) {
            if let frame = editor.frame {
                MaskEditor(frame: frame, style: layer.style) { style in
                    editor.edit(.style(layer.id, style))
                }
            }
        }
    }
}

private struct MaskEditor: View {
    let frame: Frame
    let apply: (LayerStyle) -> Void
    @Environment(\.dismiss) private var dismiss
    @ViewState private var style: LayerStyle
    @ViewState private var index = 0
    @ViewState private var preview: CGImage?
    @ViewState private var failure = false
    @ViewState private var loading = true
    @ViewState private var stroke: [CGPoint] = []
    @ViewState private var single = false

    init(frame: Frame, style: LayerStyle, apply: @escaping (LayerStyle) -> Void) {
        self.frame = frame
        self.apply = apply
        _style = ViewState(initialValue: style)
    }

    private var displayed: [LayerMask] {
        single && style.masks.indices.contains(index) ? [style.masks[index]] : style.masks
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("マスク").font(.headline)
                Spacer()
                Toggle("選択中の操作のみ", isOn: $single).disabled(style.masks.isEmpty)
            }
            HStack(alignment: .top, spacing: 18) {
                canvas.frame(width: 460, height: 400).background(.black.opacity(0.85))
                VStack(alignment: .leading, spacing: 10) {
                    Menu("マスクを追加") {
                        ForEach(MaskKind.allCases, id: \.self) { kind in
                            Button(kind.rawValue) {
                                index = style.masks.count
                                style.masks.append(LayerMask(kind))
                            }
                        }
                    }.disabled(style.masks.count >= 64)
                    if style.masks.indices.contains(index) {
                        Picker("対象", selection: $index) {
                            ForEach(style.masks.indices, id: \.self) { i in
                                let mask = style.masks[i]
                                Text("\(i + 1)  \(mask.operation.rawValue)・\(mask.kind.rawValue)").tag(i)
                            }
                        }.labelsHidden()
                        controls(selectedMask(at: index)).id(index)
                        HStack {
                            Button("リセット") { style.masks[index] = LayerMask(style.masks[index].kind) }
                            Button("削除", role: .destructive) {
                                style.masks.remove(at: index)
                                index = max(0, min(index, style.masks.count - 1))
                            }
                        }
                    } else {
                        Text("マスクがない場合は写真全体に適用します。").foregroundStyle(.secondary)
                    }
                }.frame(width: 235)
            }
            HStack {
                if loading { ProgressView().controlSize(.small) }
                Text(failure ? "範囲を表示できませんでした" : "クロップ前の写真で、適用範囲を赤く表示します。")
                    .foregroundStyle(.secondary)
                Spacer()
                Button("キャンセル") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("適用") { apply(style); dismiss() }.keyboardShortcut(.defaultAction).disabled(!style.valid)
            }
        }.padding(20)
        .task(id: displayed) {
            loading = true
            do {
                let masks = displayed
                let image = try await frame.maskPreview(masks)
                try Task.checkCancellation()
                preview = image
                failure = false
                loading = false
            } catch {
                if !Task.isCancelled { failure = true; loading = false }
            }
        }
    }

    private func selectedMask(at i: Int) -> Binding<LayerMask> {
        let snapshot = style.masks[i]
        return Binding(get: { snapshot }, set: { mask in
            guard style.masks.indices.contains(i), style.masks[i].kind == mask.kind else { return }
            style.masks[i] = mask
        })
    }

    private var canvas: some View {
        let size = frame.metadata.size
        let scale = min(460/size.width, 400/size.height)
        let w = size.width*scale, h = size.height*scale
        func point(_ p: CGPoint) -> CGPoint {
            CGPoint(x: min(100,max(0,p.x*100/w)), y: min(100,max(0,p.y*100/h)))
        }
        return ZStack {
            if let preview {
                Image(decorative: preview, scale: 1).resizable()
            } else if !failure { ProgressView() }
            Path { path in
                path.addLines(stroke.map { CGPoint(x: $0.x*w/100, y: $0.y*h/100) })
            }.stroke(.white, lineWidth: 2)
        }
        .frame(width: w, height: h).contentShape(Rectangle())
        .gesture(DragGesture(minimumDistance: 0).onChanged { drag in
            guard style.masks.indices.contains(index) else { return }
            switch style.masks[index].kind {
            case .brush:
                let next = point(drag.location)
                if stroke.count < 4096, stroke.last != next { stroke.append(next) }
            case .linear, .radial: stroke = [point(drag.startLocation), point(drag.location)]
            default: break
            }
        }.onEnded { _ in
            defer { stroke = [] }
            guard !stroke.isEmpty, style.masks.indices.contains(index) else { return }
            var next = style
            next.masks[index].points = stroke
            if next.valid { style = next }
        })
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
            Text("ドラッグで一筆を描き直します。描き足すときはブラシを追加します。")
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
            Slider(value: value.snapped(to: step), in: limits).accessibilityLabel(label)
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
