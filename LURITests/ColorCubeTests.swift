import Foundation
import Testing
@testable import LURICore

private let swap = """
    TITLE "Swap red and blue"
    DOMAIN_MIN 0 0 0
    DOMAIN_MAX 1 1 1
    LUT_3D_SIZE 2
    0 0 0
    0 0 1 # red
    0 1 0
    0 1 1
    1 0 0
    1 0 1
    1 1 0
    1 1 1
    """

@Test func creativeCubeValidation() throws {
    for invalid in [swap+"\n0 0 0", String(swap.dropLast(6)), "LUT_3D_SIZE 999",
                    swap.replacingOccurrences(of: "0 0 1", with: "0 nan 1"),
                    swap.replacingOccurrences(of: "DOMAIN_MAX 1", with: "DOMAIN_MAX 0")] {
        #expect(throws: ColorCube.Failure.self) { try ColorCube(invalid, name: "invalid") }
    }
    let cube = try ColorCube(swap, name: "sample.cube")
    let encoded = try JSONEncoder().encode(cube)
    var object = try #require(JSONSerialization.jsonObject(with: encoded) as? [String: Any])
    // The size is correct, but all alpha components are zero.
    object["rgba"] = Data(count: cube.rgba.count).base64EncodedString()
    let corrupted = try JSONSerialization.data(withJSONObject: object)
    #expect(throws: ColorCube.Failure.self) { try JSONDecoder().decode(ColorCube.self, from: corrupted) }
    let broken = String(decoding: encoded, as: UTF8.self)
        .replacingOccurrences(of: "\"size\":2", with: "\"size\":3")
    #expect(throws: ColorCube.Failure.self) { try JSONDecoder().decode(ColorCube.self, from: Data(broken.utf8)) }
}
