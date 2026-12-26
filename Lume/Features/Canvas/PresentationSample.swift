import Foundation
import LumeCore
import os

/// Travels with the accepted render, not the most recent input. Repaints of
/// the same render (e.g. histogram overlays) must not count as new frames.
final class PresentationSample: Sendable {
    private let once = OSAllocatedUnfairLock(initialState: false)
    private let timer: QualityMetrics.Timer
    private let series: DragSeries?

    init(_ timer: QualityMetrics.Timer, series: DragSeries?) {
        self.timer = timer
        self.series = series
    }

    func present(at time: Double) {
        guard time > 0, once.withLock({ used in
            guard !used else { return false }
            used = true
            return true
        }) else { return }
        guard let series else {
            timer.mark("ai.display", at: time)
            return
        }
        if let sample = series.record(time) {
            timer.mark(String(format: "drag frameMs=%.2f fps=%.2f", sample.interval * 1000, sample.fps), at: time)
        } else {
            timer.mark("drag.first", at: time)
        }
    }
}
