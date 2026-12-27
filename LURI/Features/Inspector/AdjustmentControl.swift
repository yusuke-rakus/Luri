import SwiftUI
import LURICore

struct AdjustmentControl: View {
    let editor: Editor
    let store: EditorStore
    let key: Adjustment
    @ViewState private var draft = ""
    @ViewState private var editing = false
    @FocusState private var focused: Bool

    private var value: Double { store.current.value(key, at: store.index) }
    private var unit: Adjustment.Unit { key.unit(raw: store.current.isRaw) }
    private var limits: ClosedRange<Double> { key.limits(raw: store.current.isRaw) }
    private var number: String { String(format: key == .exposure ? "%.2f" : "%.0f", value) }
    private var formatted: String {
        let sign = value > 0 && unit != .kelvin ? "+" : ""
        return sign + number + (unit == .relative ? "" : " " + unit.rawValue)
    }
    private var changed: Bool { store.current.layers[store.index].values[key] != nil }

    private func set(_ value: Double) {
        let precision: Double = key == .exposure ? 100 : 1
        editor.edit(.set(store.selected, key, (value * precision).rounded() / precision, unit))
    }
    private func reset() { editor.edit(.reset(store.selected, key)) }
    private func cancel() {
        editing = false
        focused = false
        editor.inputActive = false
    }

    var body: some View {
        VStack(spacing: 1) {
            HStack {
                Text(key.rawValue)
                Spacer()
                if editing {
                    TextField(key.rawValue, text: $draft)
                        .labelsHidden().multilineTextAlignment(.trailing).frame(width: 80)
                        .textFieldStyle(.roundedBorder).focused($focused)
                        .task {
                            await Task.yield()
                            if editing { focused = true }
                        }
                        .onSubmit {
                            guard let input = Double(draft.trimmingCharacters(in: .whitespaces)),
                                  input.isFinite, limits.contains(input) else {
                                NSSound.beep()
                                cancel()
                                return
                            }
                            set(input)
                            cancel()
                        }
                        .onExitCommand(perform: cancel)
                        .onChange(of: focused) { _, active in if !active { cancel() } }
                } else {
                    Button(formatted) {
                        editor.inputActive = true
                        draft = number
                        editing = true
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(changed ? AnyShapeStyle(.tint) : AnyShapeStyle(.secondary))
                    .accessibilityLabel("\(key.rawValue) \(formatted) を入力")
                    .help("数値を入力")
                }
            }.frame(height: 20).monospacedDigit()
            Slider(value: Binding(get: { value }, set: set), in: limits,
                   onEditingChanged: editor.adjusting)
                .controlSize(.small)
                .accessibilityLabel(key.rawValue).accessibilityValue(formatted)
                .simultaneousGesture(TapGesture(count: 2).onEnded { reset() })
        }
        .contextMenu { Button("\(key.rawValue)をリセット", action: reset) }
        .onDisappear { if editing { cancel() } }
    }
}
