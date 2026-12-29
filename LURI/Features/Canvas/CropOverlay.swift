import SwiftUI
import LURICore

struct CropOverlay: View {
    let session: CropSession
    @FocusState private var focus: Int?
    @ViewState private var start: CropRect?
    private let names = ["左上", "上", "右上", "左", "枠を移動", "右", "左下", "下", "右下"]

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        GeometryReader { proxy in
            let r = session.rect
            let scale = Viewport().scale(r.source, in: proxy.size)
            let photo = CGRect(x: (proxy.size.width - r.source.width * scale) / 2,
                               y: (proxy.size.height - r.source.height * scale) / 2,
                               width: r.source.width * scale, height: r.source.height * scale)
            let box = CGRect(x: photo.minX + CGFloat(r.x) * scale, y: photo.minY + CGFloat(r.y) * scale,
                             width: r.size.width * scale, height: r.size.height * scale)
            ZStack(alignment: .topLeading) {
                Canvas { context, _ in
                    var shade = Path(photo)
                    shade.addRect(box)
                    context.fill(shade, with: .color(.black.opacity(0.62)), style: FillStyle(eoFill: true))
                    context.stroke(Path(box.insetBy(dx: 0.5, dy: 0.5)), with: .color(.white), lineWidth: 1)
                    var grid = Path()
                    for step in 1...2 {
                        let x = box.minX + box.width * CGFloat(step) / 3
                        let y = box.minY + box.height * CGFloat(step) / 3
                        grid.move(to: CGPoint(x: x, y: box.minY))
                        grid.addLine(to: CGPoint(x: x, y: box.maxY))
                        grid.move(to: CGPoint(x: box.minX, y: y))
                        grid.addLine(to: CGPoint(x: box.maxX, y: y))
                    }
                    context.stroke(grid, with: .color(.black.opacity(0.25)), lineWidth: 1.5)
                    context.stroke(grid, with: .color(.white.opacity(0.85)), lineWidth: 0.75)
                }.allowsHitTesting(false)
                target(4, box, scale)
                // Place corners above the edge strips so diagonal resizing wins at their intersections.
                ForEach([1, 3, 5, 7, 0, 2, 6, 8], id: \.self) { index in
                    target(index, box, scale)
                }
            }
        }.onAppear { focus = 4 }
    }

    private func pointer(for index: Int) -> PointerStyle {
        switch index {
        case 0: .frameResize(position: .topLeading)
        case 1: .frameResize(position: .top)
        case 2: .frameResize(position: .topTrailing)
        case 3: .frameResize(position: .leading)
        case 4: start != nil && focus == 4 ? .grabActive : .grabIdle
        case 5: .frameResize(position: .trailing)
        case 6: .frameResize(position: .bottomLeading)
        case 7: .frameResize(position: .bottom)
        case 8: .frameResize(position: .bottomTrailing)
        default: .default
        }
    }

    private func target(_ index: Int, _ box: CGRect, _ scale: CGFloat) -> some View {
        let handle = CGPoint(x: index % 3 - 1, y: index / 3 - 1)
        let moving = index == 4
        let r = session.rect
        return ZStack {
            if !moving {
                RoundedRectangle(cornerRadius: 2)
                    .fill(focus == index ? Color.accentColor : .white)
                    .frame(width: handle.y == 0 ? 5 : handle.x == 0 ? 18 : 10,
                           height: handle.x == 0 ? 5 : handle.y == 0 ? 18 : 10)
                    .shadow(color: .black, radius: 2)
            }
        }
        // Keep the middle available for moving even when the selection is small.
        .frame(width: handle.x == 0 ? box.width : min(26, box.width / 2),
               height: handle.y == 0 ? box.height : min(26, box.height / 2))
        .contentShape(Rectangle())
        .pointerStyle(pointer(for: index))
        .focusable().focused($focus, equals: index).focusEffectDisabled()
        .onKeyPress(keys: [.upArrow, .downArrow, .leftArrow, .rightArrow]) { key in
            let amount: CGFloat = key.modifiers.contains(.shift) ? 10 : 1
            let dx = key.key == .leftArrow ? -amount : key.key == .rightArrow ? amount : 0
            let dy = key.key == .upArrow ? -amount : key.key == .downArrow ? amount : 0
            session.rect = r.dragging(handle, by: CGSize(width: dx, height: dy), ratio: session.ratio)
            return .handled
        }
        .gesture(DragGesture(minimumDistance: 0, coordinateSpace: .global).onChanged { drag in
            if start == nil { start = r; focus = index }
            guard let start, scale > 0 else { return }
            let delta = CGSize(width: drag.translation.width / scale, height: drag.translation.height / scale)
            session.rect = start.dragging(handle, by: delta, ratio: session.ratio)
        }.onEnded { _ in start = nil })
        .accessibilityElement()
        .accessibilityLabel(names[index])
        .accessibilityValue("左 \(r.x)、上 \(r.y)、幅 \(r.width)、高さ \(r.height)")
        .position(x: box.midX + handle.x * box.width / 2, y: box.midY + handle.y * box.height / 2)
    }
}
