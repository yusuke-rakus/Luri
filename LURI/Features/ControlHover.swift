import SwiftUI

private struct ControlHover<Background: Shape>: ViewModifier {
    let shape: Background
    @Environment(\.isEnabled) private var enabled
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @ViewState private var hovered = false

    func body(content: Content) -> some View {
        content
            .background {
                shape
                    .fill(.secondary)
                    .opacity(enabled && hovered ? 0.24 : 0)
                    .animation(reduceMotion ? nil : .easeInOut(duration: 0.18), value: hovered)
            }
            .onHover { hovered = $0 }
    }
}

extension View {
    func controlHover() -> some View {
        modifier(ControlHover(shape: RoundedRectangle(cornerRadius: 6)))
    }

    func sidebarToggleStyle() -> some View {
        toolbar {
            DefaultToolbarItem(kind: .sidebarToggle)
                .sharedBackgroundVisibility(.hidden)
        }
        .background(SidebarToggleAppearance())
    }
}

struct HistoryButtonStyle: ButtonStyle {
    @Environment(\.isEnabled) private var enabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .labelStyle(.iconOnly)
            .font(.system(size: 12, weight: .semibold))
            .frame(width: 28, height: 28)
            .contentShape(Rectangle())
            .opacity(enabled ? (configuration.isPressed ? 0.6 : 1) : 0.3)
            .modifier(ControlHover(shape: Circle()))
    }
}

struct IconButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .padding(.horizontal, 5)
            .frame(minWidth: 24, minHeight: 24)
            .contentShape(Rectangle())
            .opacity(configuration.isPressed ? 0.6 : 1)
            .controlHover()
    }
}

struct InspectorToggleButton: View {
    let isVisible: Bool
    let action: () -> Void

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        let title = isVisible ? "調整パネルを隠す" : "調整パネルを表示"
        Button(title, systemImage: "sidebar.right", action: action)
            .labelStyle(.iconOnly)
            .help(title)
    }
}

private struct PanelToggleButton: View {
    let symbol: String
    let title: String
    let help: String
    let action: () -> Void

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        Button(action: action) {
            Image(systemName: symbol)
                .imageScale(.small)
                .frame(width: 24, height: 18)
        }
        .buttonStyle(IconButtonStyle())
        .accessibilityLabel(title)
        .help(help)
    }
}

// Keep the native toolbar item in its existing slot and style its content.
private struct SidebarToggleAppearance: NSViewRepresentable {
    func makeNSView(context: Context) -> ToolbarObserver {
        ToolbarObserver()
    }

    func updateNSView(_ view: ToolbarObserver, context: Context) {
        view.updateSidebarToggle()
    }

    final class ToolbarObserver: NSView {
        private weak var configuredView: NSView?

        override func viewDidMoveToWindow() {
            super.viewDidMoveToWindow()
            let center = NotificationCenter.default
            center.removeObserver(self, name: NSToolbar.willAddItemNotification, object: nil)
            guard window != nil else { return }
            center.addObserver(self, selector: #selector(toolbarWillAddItem(_:)),
                               name: NSToolbar.willAddItemNotification, object: nil)
            updateSidebarToggle()
            // SwiftUI can finish installing the toolbar after the sidebar joins the window.
            DispatchQueue.main.async { [weak self] in self?.updateSidebarToggle() }
        }

        func updateSidebarToggle() {
            guard let item = window?.toolbar?.items.first(where: {
                $0.itemIdentifier == .toggleSidebar || $0.action == #selector(NSSplitViewController.toggleSidebar(_:))
            }) else { return }
            if let configuredView, item.view === configuredView { return }

            let action = item.action ?? #selector(NSSplitViewController.toggleSidebar(_:))

            let target = item.target
            let title = item.label.isEmpty ? "サイドバーを表示・非表示" : item.label
            let help = item.toolTip ?? title
            let size = item.view?.bounds.size
            let width = size.flatMap { $0.width > 0 ? $0.width : nil } ?? 34
            let height = size.flatMap { $0.height > 0 ? $0.height : nil } ?? 24
            let button = PanelToggleButton(symbol: "sidebar.left", title: title, help: help) { [weak item, weak target] in
                guard let item else { return }
                NSApp.sendAction(action, to: target, from: item)
            }
            .frame(width: width, height: height)

            let hostedButton = NSHostingView(rootView: button)
            configuredView = hostedButton
            // Let the hosted button draw the hover background without a native bezel.
            item.style = .plain
            item.isBordered = false
            item.view = hostedButton
        }

        @objc private func toolbarWillAddItem(_ notification: Notification) {
            guard let toolbar = window?.toolbar, notification.object as? NSToolbar === toolbar else { return }
            // The item becomes part of the toolbar after the notification.
            DispatchQueue.main.async { [weak self] in self?.updateSidebarToggle() }
        }
    }
}
