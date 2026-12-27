import Foundation
import Testing
import LURICore

@Test func comparison() {
    var state = ComparisonState()
    state.toggle(.split)
    state.move(to: 0.75)
    state.temporary = true
    #expect(state.visible == .before)
    state.temporary = false
    #expect(state.visible == .split && state.fraction == 0.75)
    state.edited()
    #expect(state.visible == .split)
    let rect = CGRect(x: 32, y: 10, width: 400, height: 200)
    #expect(state.boundary(in: rect) == 332)
    state.toggle(.split)
    #expect(state.visible == .normal && state.fraction == 0.75)
    state.toggle(.before)
    state.edited()
    #expect(state.visible == .normal)
    state.move(to: -1)
    #expect(state.boundary(in: rect) == 32)
    state.move(to: 2)
    #expect(state.boundary(in: rect) == 432)
}
