import CoreImage
import Testing
@testable import LURICore

@Test func creativeLooksAndGeometry() {
    let image = patch(0.18)
    let warm = sample(image.creative(AdjustmentLayer(values: [.lut: 1])))
    let cool = sample(image.creative(AdjustmentLayer(values: [.lut: 2])))
    #expect(warm[0] > cool[0] && warm[2] < cool[2])
    let mono = sample(image.creative(AdjustmentLayer(values: [.monoMode: 1])))
    #expect(abs(mono[0] - mono[2]) < 0.001)
    #expect(Geometry(AdjustmentLayer(), bounds: image.extent, coverage: nil) == nil)
    #expect(Geometry(AdjustmentLayer(values: [.rotation: 5]), bounds: image.extent, coverage: nil) != nil)
}
