import CoreImage

/// Scoped to the selected photo. Full resolution stays lazy for viewport rendering.
package actor PreviewRenderer {
    private var full: DevelopPipeline

    package init(_ frame: Frame) {
        full = DevelopPipeline(CIImage(cgImage: frame.image), baseline: frame.metadata.baseline)
    }

    package func render(_ state: Development) throws -> CIImage {
        try Task.checkCancellation()
        let result = full.render(state.layers).applyingCrop(state.crop)
        return state.adjusted ? result.insertingIntermediate(cache: true) : result
    }
}

/// Only build the lazy recipe on input. Metal evaluates it on the next draw,
/// so a faster stream of slider events can't starve the preview.
@MainActor package final class DragPreview {
    private var pipeline: DevelopPipeline

    package init(_ frame: Frame) {
        let source = CIImage(cgImage: frame.image)
        let factor = 1920 / max(source.extent.width, source.extent.height)
        let reduced = factor < 1
            ? source.transformed(by: .init(scaleX: factor, y: factor), highQualityDownsample: true)
                .insertingIntermediate(cache: true)
            : source
        pipeline = DevelopPipeline(reduced, baseline: frame.metadata.baseline)
    }

    package func render(_ state: Development) -> CIImage {
        pipeline.render(state.layers)
    }
}
