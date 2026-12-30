import Foundation
import Testing
@testable import LURICore

@Test func layerMaskSettingsValidateAndRoundTrip() throws {
    let saved = Data(#"{"opacity":75,"masks":[],"blend":"オーバーレイ"}"#.utf8)
    var style = try JSONDecoder().decode(LayerStyle.self, from: saved)
    #expect(style.opacity == 75)
    let data = try JSONEncoder().encode(style)
    let fields = try #require(JSONSerialization.jsonObject(with: data) as? [String: Any])
    #expect(Set(fields.keys) == ["opacity", "masks"])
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
