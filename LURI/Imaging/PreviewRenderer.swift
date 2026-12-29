import CoreImage

/// Scoped to the selected photo. Full resolution stays lazy for viewport rendering.
package actor PreviewRenderer {
    private var full: DevelopPipeline

    package init(_ frame: Frame) {
        full = DevelopPipeline(CIImage(cgImage: frame.image), baseline: frame.metadata.baseline,
                                alternate: frame.alternateLensImage, regions: frame.regions)
    }

    package func render(_ state: Development, includeMargins: Bool = false) throws -> CIImage {
        try Task.checkCancellation()
        let result = full.render(state.layers, crop: state.crop).applyingCrop(includeMargins ? nil : state.crop)
        return state.adjusted ? result.insertingIntermediate(cache: true) : result
    }
}

// Keep synchronous Vision requests and waits on the shared photo cache off MainActor.
private actor AnalyzedDragRenderer {
    private var pipeline: DevelopPipeline

    init(_ pipeline: DevelopPipeline) { self.pipeline = pipeline }

    func render(_ state: Development) throws -> CIImage {
        try Task.checkCancellation()
        return pipeline.render(state.layers, crop: state.crop)
    }
}

/// Ordinary slider input still builds its lazy recipe immediately.
@MainActor package final class DragPreview {
    private var pipeline: DevelopPipeline

    private let analyzed: AnalyzedDragRenderer

    package init(_ frame: Frame) {
        let source = CIImage(cgImage: frame.image)
        let factor = 1920 / max(source.extent.width, source.extent.height)
        func reduce(_ source: CIImage) -> CIImage {
            factor < 1
                ? source.transformed(by: .init(scaleX: factor, y: factor), highQualityDownsample: true)
                    .insertingIntermediate(cache: true)
                : source
        }
        pipeline = DevelopPipeline(reduce(source), baseline: frame.metadata.baseline,
                                   alternate: frame.alternateLensImage.map(reduce), regions: frame.regions)
        analyzed = AnalyzedDragRenderer(pipeline)
    }

    package func renderAnalyzed(_ state: Development) async throws -> CIImage {
        try await analyzed.render(state)
    }

    package func renderImmediately(_ state: Development) -> CIImage? {
        guard !state.layers.contains(where: \.needsAnalysis) else { return nil }
        return render(state)
    }

    func render(_ state: Development) -> CIImage {
        pipeline.render(state.layers, crop: state.crop)
    }
}
