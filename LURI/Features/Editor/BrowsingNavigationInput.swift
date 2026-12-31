import AppKit
import LURICore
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

struct BrowsingSwipe: Equatable {
    private static let commitDistance: CGFloat = 56
    let direction: BrowsingDirection
    private var distance: CGFloat = 0

    var progress: CGFloat { min(max(distance / Self.commitDistance, 0), 1) }
    var isReady: Bool { distance >= Self.commitDistance }

    init(direction: BrowsingDirection, completed: Bool = false) {
        self.direction = direction
        if completed { distance = Self.commitDistance }
    }

    mutating func advance(by horizontalDelta: CGFloat) {
        distance += direction == .back ? horizontalDelta : -horizontalDelta
    }
}

struct BrowsingSwipeIndicator: View {
    let swipe: BrowsingSwipe?
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            if let swipe {
                let back = swipe.direction == .back
                let inset = reduceMotion ? 28 : -8 + 36 * swipe.progress
                Image(systemName: back ? "arrow.left" : "arrow.right")
                    .font(.system(size: 17, weight: .medium))
                    .foregroundStyle(.white)
                    .frame(width: 38, height: 38)
                    .background(appearance.accentColor(for: colorScheme).opacity(swipe.isReady ? 0.90 : 0.58),
                                in: Circle())
                    .opacity(reduceMotion && swipe.progress > 0 ? 1 : min(1, swipe.progress * 5))
                    .position(x: back ? inset : geometry.size.width - inset, y: geometry.size.height / 2)
                    .transition(.opacity)
            }
        }
        .clipped()
        .animation(reduceMotion ? nil : .easeOut(duration: 0.16), value: swipe != nil)
        .allowsHitTesting(false)
        .accessibilityHidden(true)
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
    private var trackedSwipe: BrowsingSwipe?
    private var suppressMomentum = false
    private var clearFeedback: Task<Void, Never>?

    init(editor: Editor) {
        self.editor = editor
        super.init(frame: .zero)
    }

    required init?(coder: NSCoder) { fatalError() }

    override func hitTest(_ point: NSPoint) -> NSView? { nil }

    override func viewDidMoveToWindow() {
        super.viewDidMoveToWindow()
        stopMonitoring()
        guard let window else { return }
        NotificationCenter.default.addObserver(self, selector: #selector(windowResignedKey(_:)),
                                               name: NSWindow.didResignKeyNotification, object: window)
        monitor = NSEvent.addLocalMonitorForEvents(matching: [.scrollWheel, .swipe, .otherMouseDown, .otherMouseUp]) {
            [weak self] event in
            guard let self else { return event }
            return self.handle(event)
        }
    }

    func stopMonitoring() {
        if let monitor { NSEvent.removeMonitor(monitor) }
        monitor = nil
        NotificationCenter.default.removeObserver(self, name: NSWindow.didResignKeyNotification, object: nil)
        resetSwipe()
    }

    private func handle(_ event: NSEvent) -> NSEvent? {
        guard let window, event.window === window, window.isKeyWindow else { return event }
        if editor.showSettings {
            resetSwipe()
            return event
        }

        switch event.type {
        case .otherMouseDown, .otherMouseUp:
            // AppKit numbers the first two extra mouse buttons after left, right, and middle.
            guard let direction = BrowsingDirection(mouseButton: event.buttonNumber) else { return event }
            if event.type == .otherMouseDown { navigate(direction) }
        case .swipe:
            guard event.deltaX != 0, !photoCanPan(at: event.locationInWindow, in: window) else { return event }
            let direction: BrowsingDirection = event.deltaX > 0 ? .forward : .back
            if trackedSwipe == nil, canNavigate(direction) {
                // Some devices send a completed swipe without progress events.
                finish(BrowsingSwipe(direction: direction, completed: true))
            }
        case .scrollWheel:
            return handleScroll(event, in: window)
        default:
            return event
        }
        return nil
    }

    private func handleScroll(_ event: NSEvent, in window: NSWindow) -> NSEvent? {
        guard event.momentumPhase.isEmpty else { return suppressMomentum ? nil : event }
        if event.phase == .began {
            resetSwipe()
            awaitingScrollDirection = NSEvent.isSwipeTrackingFromScrollEventsEnabled
                && event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command)
                && !photoCanPan(at: event.locationInWindow, in: window)
        }
        if var swipe = trackedSwipe {
            if event.phase == .ended || event.phase == .cancelled {
                trackedSwipe = nil
                if event.phase == .ended, swipe.isReady, canNavigate(swipe.direction) {
                    finish(swipe)
                } else {
                    editor.browsingSwipe = nil
                }
            } else if event.phase == .changed {
                swipe.advance(by: event.scrollingDeltaX)
                trackedSwipe = swipe
                editor.browsingSwipe = swipe
            }
            return nil
        }
        guard event.phase == .began || event.phase == .changed else {
            awaitingScrollDirection = false
            return event
        }
        let x = event.scrollingDeltaX, y = event.scrollingDeltaY
        guard awaitingScrollDirection, x != 0 || y != 0 else { return event }
        awaitingScrollDirection = false
        // Choose the axis once, so a vertical scroll cannot turn into a history swipe.
        guard let direction = BrowsingDirection(scrollX: x, scrollY: y), canNavigate(direction) else { return event }
        var swipe = BrowsingSwipe(direction: direction)
        swipe.advance(by: x)
        suppressMomentum = true
        trackedSwipe = swipe
        editor.browsingSwipe = swipe
        return nil
    }

    @objc private func windowResignedKey(_ notification: Notification) { resetSwipe() }

    private func resetSwipe() {
        awaitingScrollDirection = false
        trackedSwipe = nil
        suppressMomentum = false
        clearFeedback?.cancel()
        clearFeedback = nil
        if editor.browsingSwipe != nil { editor.browsingSwipe = nil }
    }

    private func finish(_ swipe: BrowsingSwipe) {
        clearFeedback?.cancel()
        editor.browsingSwipe = swipe
        navigate(swipe.direction)
        clearFeedback = Task { @MainActor [weak self] in
            try? await Task.sleep(for: .milliseconds(180))
            guard !Task.isCancelled else { return }
            self?.editor.browsingSwipe = nil
        }
    }

    private func canNavigate(_ direction: BrowsingDirection) -> Bool {
        direction == .back ? editor.canGoBack : editor.canGoForward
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
