import SwiftUI
import LURICore

struct ComparisonHandle: View {
    @Bindable var editor: Editor
    @FocusState private var focused: Bool
    @ViewState private var hovering = false
    @ViewState private var start: CGFloat?

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        GeometryReader { proxy in
            let pixels = editor.pixels
            if let size = editor.displaySize, pixels.width > 0, pixels.height > 0 {
                let rect = editor.viewport.rect(size, in: pixels)
                    .intersection(CGRect(origin: .zero, size: pixels))
                let scale = proxy.size.width / pixels.width
                let width = rect.width * scale
                let height = rect.height * scale
                let boundary = (editor.comparison.boundary(in: rect) - rect.minX) * scale
                ZStack(alignment: .topLeading) {
                    if editor.comparison.visible == .split {
                        divider(width: width, height: height, x: boundary)
                        if width - boundary > 74 {
                            label("編集後").frame(width: width, alignment: .trailing)
                        }
                    }
                    if editor.comparison.visible == .before || boundary > 74 { label("編集前") }
                }
                .frame(width: width, height: height, alignment: .topLeading)
                .clipped()
                .position(x: rect.midX * scale, y: proxy.size.height - rect.midY * scale)
            }
        }
    }

    private func label(_ text: String) -> some View {
        Text(text).font(.caption.weight(.medium)).foregroundStyle(.white)
            .padding(.horizontal, 9).padding(.vertical, 4)
            .background(.black.opacity(0.6), in: Capsule()).padding(9).allowsHitTesting(false)
    }

    private func divider(width: CGFloat, height: CGFloat, x: CGFloat) -> some View {
        let center = min(max(15, x), max(15, width - 15))
        return ZStack {
            Rectangle().fill(.black.opacity(0.55)).frame(width: 3)
                .overlay(Rectangle().fill(.white).frame(width: 1)).offset(x: x - center)
            Image(systemName: "arrow.left.and.right")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(.black).frame(width: 28, height: 28)
                .background(.white, in: Circle())
                .overlay(Circle().stroke(focused ? Color.accentColor : .black.opacity(0.5), lineWidth: focused ? 3 : 1))
                .shadow(radius: 2)
        }
        .frame(width: 30, height: height).contentShape(Rectangle())
        .focusable().focused($focused).focusEffectDisabled()
        .onKeyPress(keys: [.leftArrow, .rightArrow]) { press in
            shift(press.key == .leftArrow ? -0.01 : 0.01)
            return .handled
        }
        .onHover(perform: updateCursor)
        .onDisappear { updateCursor(false) }
        .gesture(DragGesture(minimumDistance: 1, coordinateSpace: .global).onChanged { event in
            if start == nil { start = editor.comparison.fraction }
            focused = true
            editor.comparison.move(to: (start ?? 0.5) + event.translation.width / max(1, width))
        }.onEnded { _ in start = nil })
        .onTapGesture(count: 2) { editor.comparison.move(to: 0.5) }
        .onTapGesture { focused = true }
        .accessibilityElement()
        .accessibilityLabel("比較境界")
        .accessibilityValue("編集前 \(Int((editor.comparison.fraction * 100).rounded()))%")
        .accessibilityAdjustableAction { action in shift(action == .increment ? 0.01 : -0.01) }
        .position(x: center, y: height / 2)
    }

    private func updateCursor(_ inside: Bool) {
        guard hovering != inside else { return }
        hovering = inside
        if inside { NSCursor.resizeLeftRight.push() } else { NSCursor.pop() }
    }

    private func shift(_ amount: CGFloat) {
        editor.comparison.move(to: editor.comparison.fraction + amount)
    }
}
