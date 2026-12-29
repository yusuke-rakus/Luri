import CoreImage
import Testing
@testable import LURICore

@Test func colorMixerChangesOnlyMatchingHue() {
    let blue = CIImage(color: CIColor(red: 0.2, green: 0.2, blue: 0.8, colorSpace: Imaging.sRGB)!)
        .cropped(to: patch(1).extent)
    let green = CIImage(color: CIColor(red: 0.2, green: 0.8, blue: 0.2, colorSpace: Imaging.sRGB)!)
        .cropped(to: patch(1).extent)
    let changed = sample(blue.mixColors([.blueLightness: -50]))
    let unaffected = sample(green.mixColors([.blueLightness: -50]))
    #expect(changed[2] < sample(blue)[2] - 0.1)
    #expect(zip(unaffected, sample(green)).allSatisfy { abs($0 - $1) < 0.002 })
}
