import AppKit
import SwiftUI

enum BrowsingDirection: Equatable {
    case back, forward

    init?(mouseButton: Int) {
        switch mouseButton {
        case 3: self = .back
        case 4: self = .forward
        default: return nil
        }
    }

    init?(scrollX: CGFloat, scrollY: CGFloat) {
        guard abs(scrollX) > abs(scrollY) else { return nil }
        self = scrollX < 0 ? .forward : .back
    }
}

struct BrowsingNavigationInput: NSViewRepresentable {
    let editor: Editor

    func makeNSView(context: Context) -> BrowsingNavigationView {
        BrowsingNavigationView(editor: editor)
    }

    func updateNSView(_ view: BrowsingNavigationView, context: Context) {}

    static func dismantleNSView(_ view: BrowsingNavigationView, coordinator: ()) {
        view.stopMonitoring()
    }
}

final class BrowsingNavigationView: NSView {
    private let editor: Editor
    private var monitor: Any?
    private var awaitingScrollDirection = false

    init(editor: Editor) {
        self.editor = editor
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        guard window != nil else { return }
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe, .otherMouseDown, .otherMouseUp]) {
            [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        awaitingScrollDirection = false
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window, window.isKeyWindow, !editor.showSettings else { return event }

        switch event.type {
        case .otherMouseDown, .otherMouseUp:
            // AppKit numbers the first two extra mouse buttons after left, right, and middle.
            guard let direction = BrowsingDirection(mouseButton: event.buttonNumber) else { return event }
            if event.type == .otherMouseDown { navigate(direction) }
        case .swipe:
            guard event.deltaX != 0, !photoCanPan(at: event.locationInWindow, in: window) else { return event }
            navigate(event.deltaX > 0 ? .forward : .back)
        case .scrollWheel:
            return handleScroll(event, in: window)
        default:
            return event
        }
        return nil
    }

    private func handleScroll(_ event: NSEvent, in window: NSWindow) -> NSEvent? {
        guard event.momentumPhase.isEmpty else { return event }
        if event.phase == .began {
            awaitingScrollDirection = NSEvent.isSwipeTrackingFromScrollEventsEnabled
                && event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command)
                && !photoCanPan(at: event.locationInWindow, in: window)
        }
        guard event.phase == .began || event.phase == .changed else {
            awaitingScrollDirection = false
            return event
        }
        let x = event.scrollingDeltaX, y = event.scrollingDeltaY
        guard awaitingScrollDirection, x != 0 || y != 0 else { return event }
        awaitingScrollDirection = false
        // Choose the axis once, so a vertical scroll cannot turn into a history swipe.
        guard let direction = BrowsingDirection(scrollX: x, scrollY: y),
              direction == .forward ? editor.canGoForward : editor.canGoBack else { return event }
        event.trackSwipeEvent(options: .lockDirection, dampenAmountThresholdMin: -1, max: 1) {
            [weak self, weak window] _, phase, _, stop in
            guard phase == .ended else { return }
            stop.pointee = true
            guard let self, let window, self.window === window, window.isKeyWindow else { return }
            self.navigate(direction)
        }
        return nil
    }

    private func photoCanPan(at point: NSPoint, in window: NSWindow) -> Bool {
        guard let content = window.contentView else { return false }
        let hitPoint = content.superview?.convert(point, from: nil) ?? point
        var view = content.hitTest(hitPoint)
        while let current = view {
            if let photo = current as? PhotoSurface { return photo.canPanHorizontally(at: point) }
            view = current.superview
        }
        return false
    }

    private func navigate(_ direction: BrowsingDirection) {
        // History navigation may open a modal crop confirmation. Dispatch it after the input callback.
        Task { @MainActor [weak self] in
            guard let self, self.window?.isKeyWindow == true else { return }
            switch direction {
            case .back: self.editor.goBack()
            case .forward: self.editor.goForward()
            }
        }
    }
}
