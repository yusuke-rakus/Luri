import SwiftUI
import LURICore

struct MaskOverlay: View {
    let editor: Editor
    @Bindable var session: MaskSession
    @ViewState private var settings = false
    @ViewState private var offset = CGSize.zero
    @GestureState private var translation = CGSize.zero
    @ViewState private var barSize = CGSize.zero

    var body: some View {
        GeometryReader { proxy in
            let pixels = editor.pixels
            if let size = editor.displaySize, pixels.width > 0, pixels.height > 0, !editor.comparison.temporary {
                let bounds = editor.viewport.rect(size, in: pixels)
                let scale = proxy.size.width / pixels.width
                let rect = CGRect(x: bounds.minX*scale, y: proxy.size.height-bounds.maxY*scale,
                                  width: bounds.width*scale, height: bounds.height*scale)
                let visible = rect.intersection(CGRect(origin: .zero, size: proxy.size))
                if let tool = session.tool {
                    MaskGuides(mask: tool, pointer: session.pointer, projection: session.projection, rect: rect)
                        .mask(alignment: .topLeading) {
                            Rectangle().frame(width: visible.width, height: visible.height)
                                .offset(x: visible.minX, y: visible.minY)
                        }.allowsHitTesting(false)
                }
                toolbar(in: proxy.size)
                    .onGeometryChange(for: CGSize.self) { $0.size } action: { barSize = $0 }
                    .position(center(in: proxy.size))
            }
        }
        .task(id: session.request) { await session.render() }
    }

    private func center(in size: CGSize) -> CGPoint {
        let w = barSize.width/2, h = barSize.height/2
        let x = size.width/2 + offset.width + translation.width
        let y = h + 12 + offset.height + translation.height
        return CGPoint(x: max(w, min(size.width-w, x)), y: max(h, min(size.height-h, y)))
    }

    private func toolbar(in size: CGSize) -> some View {
        VStack(spacing: 4) {
            HStack(spacing: 4) {
                Image(systemName: "line.3.horizontal")
                    .frame(width: 24, height: 28).contentShape(Rectangle())
                    .help("ツールバーを移動")
                    .gesture(DragGesture(coordinateSpace: .global).updating($translation) { drag, value, _ in
                        value = drag.translation
                    }.onEnded { drag in
                        let x = offset.width + drag.translation.width
                        let y = offset.height + drag.translation.height
                        let limit = max(0, (size.width-barSize.width)/2)
                        offset = CGSize(width: min(limit, max(-limit, x)),
                                        height: max(-12, min(size.height-barSize.height-12, y)))
                    })
                Menu("マスクを追加", systemImage: "plus") {
                    ForEach(MaskKind.allCases.filter { !MaskSession.objects.contains($0) }, id: \.self) { kind in
                        Button(kind.rawValue) {
                            session.add(kind, editor: editor)
                            if [.color, .depth, .luminance].contains(kind) { settings = true }
                        }
                    }
                }.accessibilityIdentifier("mask-add").disabled(session.full)
                tool("ブラシ", "paintbrush", session.tool?.kind == .brush && session.mask.operation != .subtract) {
                    session.useBrush(erase: false)
                }.disabled(session.full)
                tool("消しゴム", "eraser", session.tool?.operation == .subtract && session.tool?.kind == .brush) {
                    session.useBrush(erase: true)
                }.disabled(session.full || session.style.masks.isEmpty)
                tool("手のひら", "hand.raised", session.hand) { session.hand.toggle() }
                Divider().frame(height: 18)
                Button("マスク設定", systemImage: "slider.horizontal.3") { settings.toggle() }
                    .help("マスク設定")
                    .popover(isPresented: $settings) { MaskSettings(editor: editor, session: session) }
                Menu {
                    Picker("マスク表示", selection: $session.display) {
                        ForEach(MaskDisplay.allCases, id: \.self) { mode in
                            Text(mode.rawValue).tag(mode)
                        }
                    }.pickerStyle(.inline)
                } label: {
                    Label("マスク表示", systemImage: session.display == .hidden ? "eye.slash" : "eye")
                }.help("マスク表示・\(session.display.rawValue)")
                    .accessibilityIdentifier("mask-display").accessibilityValue(session.display.rawValue)
                Button("完了") { editor.maskSession = nil }.buttonStyle(.borderedProminent)
            }
            .buttonStyle(.borderless).labelStyle(.iconOnly).menuIndicator(.hidden).fixedSize()
            HStack(spacing: 4) {
                ForEach(MaskSession.objects, id: \.self) { kind in
                    let applied = session.style.masks.contains { $0.kind == kind }
                    MaskBadge(title: kind.rawValue, selected: applied, selectedValue: "適用中") {
                        session.toggleObject(kind, editor: editor)
                    }
                    .disabled(session.full && !applied)
                    .help(kind.rawValue + (applied ? "のマスクを外す" : "を追加"))
                    .contextMenu {
                        Button("\(kind.rawValue)を追加") { session.add(kind, editor: editor) }
                            .disabled(session.full)
                    }
                }
            }.fixedSize()
            if session.failed { Text("範囲を表示できませんでした") }
            if session.projection.paused { Text("一部の変形を一時停止中") }
            if session.full { Text("上限の64操作です。設定から操作を削除できます。") }
        }
        .padding(8).contentShape(Rectangle()).background(.regularMaterial, in: RoundedRectangle(cornerRadius: 14))
        .shadow(color: .black.opacity(0.2), radius: 4, y: 2)
    }

    private func tool(_ name: String, _ icon: String, _ active: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Label(name, systemImage: icon).frame(width: 28, height: 28)
                .background(active ? Color.accentColor.opacity(0.28) : .clear, in: RoundedRectangle(cornerRadius: 6))
        }.help(name).accessibilityValue(active ? "選択中" : "")
    }
}

struct MaskBadge: View {
    let title: String
    let selected: Bool
    var selectedValue = "選択中"
    let action: () -> Void
    @ViewState private var hovering = false

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.callout.weight(.medium))
                .lineLimit(1)
                .padding(.horizontal, 8)
                .frame(height: 24)
                .background(selected ? Color.accentColor.opacity(0.22) :
                            Color.secondary.opacity(hovering ? 0.24 : 0.1), in: Capsule())
                .overlay(Capsule().strokeBorder(selected ? Color.accentColor : .clear))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .onHover { hovering = $0 }
        .accessibilityValue(selected ? selectedValue : "")
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}
