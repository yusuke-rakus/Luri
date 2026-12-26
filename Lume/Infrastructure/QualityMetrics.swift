import Foundation
import QuartzCore
import os

/// Opt-in process-local timings. No photo identifiers or request content.
package enum QualityMetrics {
    package static let enabled = ProcessInfo.processInfo.environment["LUME_MEASURE"] == "1"

    package static func memory() -> String {
        var info = mach_task_basic_info()
        var count = mach_msg_type_number_t(MemoryLayout.size(ofValue: info) / MemoryLayout<integer_t>.size)
        let status = withUnsafeMutablePointer(to: &info) {
            $0.withMemoryRebound(to: integer_t.self, capacity: Int(count)) {
                task_info(mach_task_self_, task_flavor_t(MACH_TASK_BASIC_INFO), $0, &count)
            }
        }
        guard status == KERN_SUCCESS else { return "rss=unknown" }
        return "rssMiB=\(info.resident_size >> 20) peakMiB=\(info.resident_size_max >> 20)"
    }

    package struct Timer: Sendable {
        private let start = CACurrentMediaTime()

        package init?() {
            guard QualityMetrics.enabled else { return nil }
        }

        package func mark(_ stage: String, at time: Double = CACurrentMediaTime()) {
            guard time >= start else { return }
            print("Lume \(stage) ms=\(Int((time - start) * 1000))")
        }
    }
}

/// One series per continuous drag. Metal callbacks may arrive off the main actor.
package final class DragSeries: Sendable {
    package init() {}
    package struct Sample {
        package let interval: Double
        package let fps: Double
    }
    private struct State {
        var first: Double?
        var last: Double = 0
        var intervals = 0
    }
    private let state = OSAllocatedUnfairLock(initialState: State())

    package func record(_ time: Double) -> Sample? {
        state.withLock { value in
            guard time.isFinite, time > value.last else { return nil }
            let interval = time - value.last
            value.last = time
            guard let first = value.first else {
                value.first = time
                return nil
            }
            value.intervals += 1
            return Sample(interval: interval, fps: Double(value.intervals) / (time - first))
        }
    }
}
