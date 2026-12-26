import SwiftUI
import MetalKit
import CoreImage
import LumeCore

struct MetalCanvas: NSViewRepresentable {
    let editor: Editor
    let frame: Frame
    let developed: CIImage?
    let viewport: Viewport

    func makeNSView(context: Context) -> PhotoSurface { PhotoSurface(editor: editor) }

    func updateNSView(_ surface: PhotoSurface, context: Context) {
        surface.show(frame, viewport: viewport, developed: developed,
                     comparison: editor.crop == nil ? editor.comparison : ComparisonState(),
                     histogram: editor.crop == nil ? editor.histogram : nil,
                     blacks: editor.showBlacks, whites: editor.showWhites)
    }
}

final class PhotoSurface: MTKView {
    private let editor: Editor
    private let queue: MTLCommandQueue?
    private var image: CIImage?
    private var developed: CIImage?
    private var comparison = ComparisonState()
    private var warnings: [(mask: CIImage, white: Bool)] = []
    private var original: CGImage?
    private var size = CGSize.zero
    private var viewport = Viewport()
    private var sample: PresentationSample?
    private var measureNextFrame = false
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
        setAccessibilityLabel("写真プレビュー")
    }
    required init(coder: NSCoder) { fatalError() }

    func show(_ frame: Frame, viewport: Viewport, developed: CIImage?, comparison: ComparisonState,
              histogram: Histogram?, blacks: Bool, whites: Bool) {
        self.comparison = comparison
        warnings = []
        if let histogram {
            if blacks && histogram.blacks > 0 { warnings.append((histogram.warning(white: false), false)) }
            if whites && histogram.whites > 0 { warnings.append((histogram.warning(white: true), true)) }
        }
        if frame.image !== original {
            measureNextFrame = QualityMetrics.enabled
            original = frame.image
        }
        image = CIImage(cgImage: frame.image).applyingCrop(editor.displayCrop)
        size = editor.displaySize ?? frame.metadata.size
        sample = editor.presentation
        self.developed = developed
        self.viewport = viewport
        needsDisplay = true
    }

    override func draw(_ dirtyRect: NSRect) {
        guard let image, drawableSize.width > 0, drawableSize.height > 0,
              let drawable = currentDrawable, let buffer = queue?.makeCommandBuffer() else { return }
        let pixels = drawableSize
        if pixels != editor.pixels {
            Task { @MainActor in self.editor.pixels = self.drawableSize }
        }
        let rect = viewport.rect(size, in: pixels)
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
                print("Lume \(stage): \(Int(elapsed)) ms \(QualityMetrics.memory())")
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

    override var acceptsFirstResponder: Bool { true }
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
    override func magnify(with event: NSEvent) {
        editor.zoom(viewport.scale(size, in: drawableSize) * (1 + event.magnification), at: location(event))
    }
    override func mouseDown(with event: NSEvent) {
        guard editor.crop == nil else { return }
        window?.makeFirstResponder(self)
        if event.clickCount == 2 {
            if viewport.zoom == nil { editor.zoom(1, at: location(event)) } else { editor.fit() }
        }
    }
    override func mouseDragged(with event: NSEvent) {
        guard editor.crop == nil else { return }
        editor.viewport.pan(convertToBacking(NSSize(width: event.deltaX, height: -event.deltaY)),
                            image: size, view: drawableSize)
    }
    override func scrollWheel(with event: NSEvent) {
        guard editor.crop == nil else { return }
        if event.hasPreciseScrollingDeltas && !event.modifierFlags.contains(.command) {
            editor.viewport.pan(convertToBacking(NSSize(width: event.scrollingDeltaX, height: -event.scrollingDeltaY)),
                                image: size, view: drawableSize)
        } else {
            let change = exp(event.scrollingDeltaY * 0.06)
            editor.zoom(viewport.scale(size, in: drawableSize) * change, at: location(event))
        }
    }
}
