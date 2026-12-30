import SwiftUI
import LURICore

struct EditedAdjustmentStyle: ViewModifier {
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    let changed: Bool

    func body(content: Content) -> some View {
        let foreground = appearance.foregroundColor(for: colorScheme) ?? .primary
        let edited = foreground.mix(with: appearance.accentColor(for: colorScheme), by: 0.4)
        content.foregroundStyle(changed ? edited : Color.secondary)
    }
}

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
    private var number: String { String(format: key == .exposure ? "%.2f" : key == .rotation ? "%.1f" : "%.0f", value) }
    private var formatted: String {
        let sign = value > 0 && limits.lowerBound < 0 ? "+" : ""
        return sign + number + (unit == .relative ? "" : " " + unit.rawValue)
    }
    private var changed: Bool { store.current.layers[store.index].values[key] != nil }

    private func set(_ value: Double) {
        let precision: Double = key == .exposure ? 100 : key == .rotation ? 10 : 1
        editor.edit(.set(store.selected, key, (value * precision).rounded() / precision, unit))
    }
    private func reset() { editor.edit(.reset(store.selected, key)) }
    private func cancel() {
        editing = false
        focused = false
        editor.inputActive = false
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        VStack(spacing: 1) {
            HStack {
                Text(key.label)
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
                    .modifier(EditedAdjustmentStyle(changed: changed))
                    .accessibilityValue(changed ? "編集済み" : "")
                    .accessibilityLabel("\(key.rawValue) \(formatted) を入力")
                    .help("数値を入力")
                }
            }.frame(height: 20).monospacedDigit()
            AdjustmentSlider(value: value, origin: store.current.inheritedValue(key, at: store.index),
                             limits: limits, step: key == .exposure ? 0.01 : key == .rotation ? 0.1 : 1,
                             gradient: MixerTracks.gradients[key], set: set, adjusting: editor.adjusting)
                .accessibilityLabel(key.rawValue).accessibilityValue(formatted)
                .simultaneousGesture(TapGesture(count: 2).onEnded { reset() })
        }
        .contextMenu { Button("\(key.rawValue)をリセット", action: reset) }
        .onDisappear { if editing { cancel() } }
    }
}

private struct AdjustmentSlider: View {
    let value: Double
    let origin: Double
    let limits: ClosedRange<Double>
    let step: Double
    let gradient: Gradient?
    let set: (Double) -> Void
    let adjusting: (Bool) -> Void
    @ViewState private var dragOffset: CGFloat?
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var hovering = false

    private var thumbColor: Color {
        let active = hovering || dragOffset != nil
        return Color(white: colorScheme == .dark ? (active ? 1 : 0.84) : (active ? 0 : 0.22))
    }

    private func move(_ delta: Double) {
        set(min(limits.upperBound, max(limits.lowerBound, value + delta)))
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        GeometryReader { proxy in
            let width = max(1, proxy.size.width - 13)
            let span = limits.upperBound - limits.lowerBound
            let x = 6.5 + width * (value - limits.lowerBound) / span
            let start = 6.5 + width * (origin - limits.lowerBound) / span
            ZStack(alignment: .leading) {
                Canvas { context, size in
                    let track = CGRect(x: 0, y: size.height / 2 - 1.5, width: size.width, height: 3)
                    var mask = Path(track)
                    mask.addRect(CGRect(x: x - 12, y: 0, width: 24, height: size.height))
                    context.clip(to: mask, style: FillStyle(eoFill: true))
                    let rail = Path(roundedRect: track, cornerRadius: 1.5)
                    if let gradient {
                        context.opacity = hovering || dragOffset != nil ? 1 : 0.72
                        context.fill(rail, with: .linearGradient(gradient,
                            startPoint: CGPoint(x: 6.5, y: track.midY),
                            endPoint: CGPoint(x: 6.5 + width, y: track.midY)))
                    } else {
                        context.fill(rail, with: .color(Color.primary.opacity(0.23)))
                        let segment = CGRect(x: min(start, x), y: track.minY, width: abs(start - x), height: 3)
                        context.fill(Path(segment), with: .color(Color.primary.opacity(0.82)))
                    }
                }
                Circle().fill(thumbColor)
                    .frame(width: 13, height: 13)
                    .offset(x: x - 6.5)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                if dragOffset == nil {
                    let offset = event.startLocation.x - x
                    dragOffset = abs(offset) <= 6.5 ? offset : 0
                    adjusting(true)
                }
                let fraction = (event.location.x - (dragOffset ?? 0) - 6.5) / width
                let next = limits.lowerBound + min(1, max(0, fraction)) * span
                if abs(next - value) >= step / 2 { set(next) }
            }.onEnded { _ in
                dragOffset = nil
                adjusting(false)
            })
        }
        .frame(height: 20)
        .onHover { hovering = $0 }
        .focusable()
        .focusEffectDisabled()
        .onKeyPress(.leftArrow) { move(-step); return .handled }
        .onKeyPress(.rightArrow) { move(step); return .handled }
        .accessibilityRepresentation {
            Slider(value: Binding(get: { value }, set: { set($0) }), in: limits, step: step)
        }
    }
}

private enum MixerTracks {
    // Representative hues match the interpolation anchors in Correction.mixer.
    static let gradients: [Adjustment: Gradient] = {
        var tracks: [Adjustment: Gradient] = [:]
        for band in MixerBand.allCases {
            let degrees: Double = switch band {
            case .red: 0
            case .orange: 30
            case .yellow: 60
            case .green: 120
            case .aqua: 180
            case .blue: 240
            case .purple: 270
            case .magenta: 315
            }
            func color(_ offset: Double = 0, saturation: Double = 0.8) -> Color {
                let hue = (degrees + offset + 360).truncatingRemainder(dividingBy: 360) / 360
                return Color(hue: hue, saturation: saturation, brightness: 0.93)
            }
            let keys = band.keys
            let range = keys[0].limits(raw: false)
            tracks[keys[0]] = Gradient(colors: stride(from: range.lowerBound, through: range.upperBound,
                                                     by: 15).map { color($0) })
            tracks[keys[1]] = Gradient(colors: [Color(white: 0.45), color(saturation: 0.5), color(saturation: 1)])
            tracks[keys[2]] = Gradient(colors: [.black, color(), .white])
        }
        return tracks
    }()
}
