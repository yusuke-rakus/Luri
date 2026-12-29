import Foundation
import Testing
@testable import LURICore

@Test func layerMaskSettingsValidateAndRoundTrip() throws {
    var style = LayerStyle()
    var mask = LayerMask(.linear)
    style.masks = [mask]
    #expect(style.valid)
    let restored = try JSONDecoder().decode(LayerStyle.self, from: JSONEncoder().encode(style))
    #expect(restored == style)
    mask.points = [.init(x: 20, y: 20), .init(x: 20, y: 20)]
    style.masks = [mask]
    #expect(!style.valid)
    style.masks = []
    style.opacity = 101
    #expect(!style.valid)
}
