import CoreImage
import Testing
@testable import LURICore

@Test func sceneLightingChangesImage() {
    let image = patch(0.3)
    let regions = RegionAnalysis(image)
    let before = sample(image)
    let after = sample(image.adjustScene([.nearLight: 60], regions: regions))
    #expect(after[0] > before[0])
    #expect(after.allSatisfy { $0.isFinite })
}
