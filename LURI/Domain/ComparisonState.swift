import Foundation

package struct ComparisonState: Equatable, Sendable {
    package enum Mode: String, Sendable { case normal, before = "編集前", split = "分割比較" }

    package private(set) var mode = Mode.normal
    package private(set) var fraction: CGFloat = 0.5
    package var temporary = false
    package var visible: Mode { temporary ? .before : mode }

    package init() {}

    package mutating func toggle(_ next: Mode) {
        temporary = false
        mode = mode == next ? .normal : next
    }

    package mutating func move(to value: CGFloat) {
        fraction = min(1, max(0, value))
    }

    package mutating func edited() {
        if mode == .before { mode = .normal }
        temporary = false
    }

    package func boundary(in rect: CGRect) -> CGFloat {
        (rect.minX + fraction * rect.width).rounded()
    }
}
