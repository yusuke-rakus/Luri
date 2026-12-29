import SwiftUI
import LURICore

struct GradingWheel: View {
    let editor: Editor
    let store: EditorStore
    let zone: GradeZone
    private let radius = 72.0

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        let hue = store.current.value(zone.keys[0], at: store.index)
        let angle = hue * .pi / 180
        let distance = radius * store.current.value(zone.keys[1], at: store.index) / 100
        let spectrum = (0...12).map { Color(hue: Double($0) / 12, saturation: 1, brightness: 1) }
        Circle()
            .fill(AngularGradient(colors: spectrum, center: .center))
            .overlay(Circle().fill(RadialGradient(colors: [.white, .white.opacity(0)], center: .center,
                                                   startRadius: 0, endRadius: radius)))
            .overlay(Circle().stroke(.black, lineWidth: 4)
                .overlay(Circle().stroke(.white, lineWidth: 2))
                .frame(width: 12, height: 12)
                .offset(x: cos(angle) * distance, y: sin(angle) * distance))
            .frame(width: radius * 2, height: radius * 2)
            .contentShape(Circle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { event in
                let x = event.location.x - radius, y = event.location.y - radius
                let saturation = min(100, (hypot(x, y) * 100 / radius).rounded())
                let degrees = (atan2(y, x) * 180 / .pi + 360).rounded().truncatingRemainder(dividingBy: 360)
                if !store.dragging { editor.adjusting(true) }
                editor.edit(.wheel(store.selected, zone, hue: saturation == 0 ? hue : degrees, saturation: saturation))
            }.onEnded { _ in editor.adjusting(false) })
            .padding(8)
            .help("角度で色相、中心からの距離で彩度を調整")
            .accessibilityHidden(true)
    }
}
