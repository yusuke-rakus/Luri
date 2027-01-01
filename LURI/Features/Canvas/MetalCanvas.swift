import SwiftUI
import MetalKit
import CoreImage
import LURICore

struct MetalCanvas: NSViewRepresentable {
    let editor: Editor
    let frame: Frame
    let developed: CIImage?
    let viewport: Viewport
    let animationsEnabled: Bool

    func makeNSView(context: Context) -> PhotoSurface { PhotoSurface(editor: editor) }

    func updateNSView(_ surface: PhotoSurface, context: Context) {
        let session = editor.maskSession
        surface.maskArea = session?.display == .hidden ? nil : session?.coverage
        surface.setAccessibilityValue(session?.style.summary)
        surface.cursor = session?.hand == true ? .openHand : MaskCursor.cursor(for: session?.tool)
        surface.show(frame, viewport: viewport, animationID: editor.viewportAnimationID,
                     animationsEnabled: animationsEnabled, developed: session?.temporaryImage ?? developed,
                     comparison: editor.crop == nil ? editor.comparison : ComparisonState(),
                     histogram: editor.crop == nil ? editor.histogram : nil,
                     blacks: editor.showBlacks, whites: editor.showWhites)
    }
}

final class PhotoSurface: MTKView, NSGestureRecognizerDelegate {
    private let editor: Editor
    private let queue: MTLCommandQueue?
    var maskArea: CIImage?
    var cursor: NSCursor = .arrow {
        didSet { if cursor !== oldValue { window?.invalidateCursorRects(for: self) } }
    }
    private var tracking: NSTrackingArea?
    override func updateTrackingAreas() {
        super.updateTrackingAreas()
        if let tracking { removeTrackingArea(tracking) }
        let area = NSTrackingArea(rect: .zero, options: [.activeInKeyWindow, .mouseMoved, .mouseEnteredAndExited,
                                                        .inVisibleRect], owner: self)
        addTrackingArea(area)
        tracking = area
    }
    override func resetCursorRects() {
        guard editor.maskSession != nil, drawableSize.width > 0 else { return }
        let rect = convertFromBacking(viewport.rect(size, in: drawableSize)).intersection(visibleRect)
        if !rect.isEmpty { addCursorRect(rect, cursor: cursor) }
    }
    override func mouseMoved(with event: NSEvent) {
        guard let session = editor.maskSession, !session.hand else { return }
        session.pointer = session.projection.source(location(event), in: viewport.rect(size, in: drawableSize))
    }
    override func mouseExited(with event: NSEvent) { editor.maskSession?.pointer = nil }

    private var image: CIImage?
    private var developed: CIImage?
    private var comparison = ComparisonState()
    private var warnings: [(mask: CIImage, white: Bool)] = []
    private var original: CGImage?
    private var size = CGSize.zero
    private var viewport = Viewport()
    private var targetViewport = Viewport()
    private var viewportAnimation: (from: Viewport, to: Viewport, start: CFTimeInterval)?
    private var viewportAnimationID: UInt64?
    private var lastDragLocation: CGPoint?
    private var sample: PresentationSample?
    private var measureNextFrame = false
    private var animationsEnabled = true
    private let outputSpace = CGColorSpace(name: CGColorSpace.displayP3)!
    private let background = CIImage(color: CIColor(red: 0.12, green: 0.12, blue: 0.12))

    init(editor: Editor) {
        self.editor = editor
        let device = MTLCreateSystemDefaultDevice()
        queue = device?.makeCommandQueue()
        super.init(frame: .zero, device: device)
        isPaused = true
        enableSetNeedsDisplay = true
        framebufferOnly = false
        colorPixelFormat = .bgra8Unorm
        colorspace = outputSpace
        setAccessibilityElement(true)
        setAccessibilityLabel("写真プレビュー")
        setAccessibilityIdentifier("photo-preview")
        for count in [1, 2] {
            let click = NSClickGestureRecognizer(target: self, action: #selector(activatePhotoClick(_:)))
            click.numberOfClicksRequired = count
            click.delaysPrimaryMouseButtonEvents = false
            click.delegate = self
            addGestureRecognizer(click)
        }
    }
    required init(coder: NSCoder) { fatalError() }

    func show(_ frame: Frame, viewport: Viewport, animationID: UInt64, animationsEnabled: Bool,
              developed: CIImage?, comparison: ComparisonState, histogram: Histogram?,
              blacks: Bool, whites: Bool) {
        let refreshCursor = editor.maskSession != nil && targetViewport != viewport
        defer { if refreshCursor { window?.invalidateCursorRects(for: self) } }
        self.comparison = comparison
        warnings = []
        if let histogram {
            if blacks && histogram.blacks > 0 { warnings.append((histogram.warning(white: false), false)) }
            if whites && histogram.whites > 0 { warnings.append((histogram.warning(white: true), true)) }
        }
        let imageChanged = frame.image !== original
        if imageChanged {
            measureNextFrame = QualityMetrics.enabled
            original = frame.image
        }
        image = CIImage(cgImage: frame.image).applyingCrop(editor.displayCrop)
        size = editor.displaySize ?? frame.metadata.size
        sample = editor.presentation
        self.developed = developed
        self.animationsEnabled = animationsEnabled
        if imageChanged {
            viewportAnimation = nil
            self.viewport = viewport
            targetViewport = viewport
            viewportAnimationID = animationID
            isPaused = true
            enableSetNeedsDisplay = true
        } else if targetViewport != viewport {
            let shouldAnimate = animationsEnabled && viewportAnimationID != animationID
            viewportAnimationID = animationID
            targetViewport = viewport
            if shouldAnimate {
                viewportAnimation = (self.viewport, viewport, CACurrentMediaTime())
                enableSetNeedsDisplay = false
                isPaused = false
            } else {
                viewportAnimation = nil
                self.viewport = viewport
                isPaused = true
                enableSetNeedsDisplay = true
            }
        } else {
            viewportAnimationID = animationID
        }
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, drawableSize.width > 0, drawableSize.height > 0,
              let drawable = currentDrawable, let buffer = queue?.makeCommandBuffer() else { return }
        let pixels = drawableSize
        if pixels != editor.pixels {
            Task { @MainActor in self.editor.pixels = self.drawableSize }
        }
        let currentViewport = viewportForFrame(at: CACurrentMediaTime(), in: pixels)
        let rect = currentViewport.rect(size, in: pixels)
        let visible = rect.intersection(CGRect(origin: .zero, size: pixels))
        func aligned(_ input: CIImage) -> CIImage {
            let t = CGAffineTransform(translationX: rect.minX, y: rect.minY)
                .scaledBy(x: rect.width / input.extent.width, y: rect.height / input.extent.height)
            return input.transformed(by: t, highQualityDownsample: true)
        }

        var output = background
        if comparison.visible != .normal { output = aligned(image).composited(over: output) }
        if comparison.visible != .before {
            var after = aligned(developed ?? image)
            for (mask, white) in warnings {
                let stripes = Self.stripes(white: white)
                after = stripes.applyingFilter("CIBlendWithMask", parameters: [
                    kCIInputBackgroundImageKey: after, kCIInputMaskImageKey: aligned(mask)
                ]).cropped(to: rect)
            }
            if let maskArea {
                after = after.showingMask(aligned(maskArea), in: rect)
            }
            if comparison.visible == .split {
                let x = comparison.boundary(in: visible)
                if x < visible.maxX {
                    let right = CGRect(x: x, y: visible.minY, width: visible.maxX - x, height: visible.height)
                    output = after.cropped(to: right).composited(over: output)
                }
            } else {
                output = after.composited(over: output)
            }
        }
        Imaging.context.render(output, to: drawable.texture, commandBuffer: buffer,
                               bounds: CGRect(origin: .zero, size: pixels), colorSpace: outputSpace)
        if let sample, comparison.visible != .before {
            self.sample = nil
            drawable.addPresentedHandler { sample.present(at: $0.presentedTime) }
        }
        if measureNextFrame {
            measureNextFrame = false
            let start = editor.selectionTime
            let stage = editor.loading ? "preview" : "full"
            drawable.addPresentedHandler { presented in
                guard presented.presentedTime >= start else { return }
                let elapsed = (presented.presentedTime - start) * 1000
                print("LURI \(stage): \(Int(elapsed)) ms \(QualityMetrics.memory())")
            }
        }
        buffer.present(drawable)
        buffer.commit()
    }

    private static func stripes(white: Bool) -> CIImage {
        let light = white ? CIColor(red: 1, green: 0.04, blue: 0.02) : CIColor(red: 0.04, green: 0.28, blue: 1)
        let dark = white ? CIColor(red: 0.5, green: 0, blue: 0) : CIColor(red: 0, green: 0.06, blue: 0.48)
        return CIFilter(name: "CIStripesGenerator", parameters: [
            "inputColor0": light, "inputColor1": dark, "inputWidth": 7, "inputSharpness": 0.96
        ])!.outputImage!.transformed(by: .init(rotationAngle: white ? .pi / 4 : -.pi / 4))
    }

    private func viewportForFrame(at time: CFTimeInterval, in view: CGSize) -> Viewport {
        guard let animation = viewportAnimation else { return viewport }
        let progress = min(1, max(0, (time - animation.start) / 0.24))
        let eased = progress * progress * (3 - 2 * progress)
        let result = animation.from.interpolated(to: animation.to, progress: eased,
                                                 image: size, view: view)
        viewport = result
        if progress >= 1 {
            viewport = animation.to
            viewportAnimation = nil
            isPaused = true
            enableSetNeedsDisplay = true
        }
        return result
    }

    override var acceptsFirstResponder: Bool { true }
    override var mouseDownCanMoveWindow: Bool { false }
    override func keyDown(with event: NSEvent) {
        if event.keyCode == 49 && editor.crop == nil && editor.store != nil {
            if !event.isARepeat { editor.comparison.temporary = true }
        } else { super.keyDown(with: event) }
    }
    override func keyUp(with event: NSEvent) {
        if event.keyCode == 49 { editor.comparison.temporary = false }
        else { super.keyUp(with: event) }
    }
    override func resignFirstResponder() -> Bool {
        editor.comparison.temporary = false
        return super.resignFirstResponder()
    }

    private func location(_ event: NSEvent) -> CGPoint {
        convertToBacking(convert(event.locationInWindow, from: nil))
    }

    func canPanHorizontally(at windowPoint: CGPoint) -> Bool {
        guard editor.crop == nil, image != nil, drawableSize.width > 0, drawableSize.height > 0 else { return false }
        let rect = editor.viewport.rect(size, in: drawableSize)
        let point = convertToBacking(convert(windowPoint, from: nil))
        return rect.width - drawableSize.width > 0.5 && rect.contains(point)
    }

    func gestureRecognizer(_ gestureRecognizer: NSGestureRecognizer,
                           shouldRequireFailureOf otherGestureRecognizer: NSGestureRecognizer) -> Bool {
        guard let click = gestureRecognizer as? NSClickGestureRecognizer,
              let otherClick = otherGestureRecognizer as? NSClickGestureRecognizer else { return false }
        return otherClick.view === self && click.numberOfClicksRequired == 1 && otherClick.numberOfClicksRequired == 2
    }

    func gestureRecognizerShouldBegin(_ gestureRecognizer: NSGestureRecognizer) -> Bool {
        let point = convertToBacking(gestureRecognizer.location(in: self))
        return editor.maskSession == nil && editor.crop == nil && image != nil && viewport.rect(size, in: drawableSize).contains(point)
    }

    @objc private func activatePhotoClick(_ gesture: NSClickGestureRecognizer) {
        guard editor.maskSession == nil, editor.crop == nil else { return }
        if gesture.numberOfClicksRequired == 2 {
            editor.returnToGrid()
        } else if editor.viewport.zoom == nil {
            editor.zoom(1, at: convertToBacking(gesture.location(in: self)), animated: animationsEnabled)
        } else {
            editor.fit(animated: animationsEnabled)
        }
    }

    override func magnify(with event: NSEvent) {
        editor.zoom(editor.viewport.scale(size, in: drawableSize) * (1 + event.magnification),
                    at: location(event), animated: false)
        syncViewport()
    }
    override func mouseDown(with event: NSEvent) {
        guard editor.crop == nil else {
            lastDragLocation = nil
            return
        }
        window?.makeFirstResponder(self)
        if let session = editor.maskSession, !session.hand {
            lastDragLocation = nil
            guard !editor.comparison.temporary, session.active else { return }
            session.stroke = []
            session.move(session.projection.source(location(event), in: viewport.rect(size, in: drawableSize)), begin: true)
            return
        }
        lastDragLocation = location(event)
    }
    override func mouseDragged(with event: NSEvent) {
        guard editor.crop == nil else { return }
        let current = location(event)
        if let session = editor.maskSession, !session.hand {
            session.move(session.projection.source(current, in: viewport.rect(size, in: drawableSize)))
            return
        }
        defer { lastDragLocation = current }
        guard let last = lastDragLocation else { return }
        editor.viewport.pan(CGSize(width: current.x - last.x, height: current.y - last.y),
                            image: size, view: drawableSize)
        syncViewport()
    }
    override func mouseUp(with event: NSEvent) {
        if let session = editor.maskSession, !session.stroke.isEmpty {
            session.move(session.projection.source(location(event), in: viewport.rect(size, in: drawableSize)))
            session.finish(editor)
        }
        lastDragLocation = nil
    }
    override func scrollWheel(with event: NSEvent) {
        guard editor.crop == nil else { return }
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
            editor.viewport.pan(convertToBacking(NSSize(width: event.scrollingDeltaX, height: -event.scrollingDeltaY)),
                                image: size, view: drawableSize)
        } else {
            let change = exp(event.scrollingDeltaY * 0.06)
            editor.zoom(editor.viewport.scale(size, in: drawableSize) * change,
                        at: location(event), animated: false)
        }
        syncViewport()
    }
    private func syncViewport() {
        editor.maskSession?.pointer = nil
        viewportAnimation = nil
        viewport = editor.viewport
        targetViewport = editor.viewport
        if editor.maskSession != nil { window?.invalidateCursorRects(for: self) }
        isPaused = true
        enableSetNeedsDisplay = true
        needsDisplay = true
    }
}
