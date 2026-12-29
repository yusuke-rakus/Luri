import CoreImage
import Foundation
import Testing
@testable import LURICore

private func gray(_ level: CGFloat, width: Int = 1920) -> CIImage {
    CIImage(color: CIColor(red: level, green: level, blue: level, colorSpace: Imaging.linear)!)
        .cropped(to: CGRect(x: 0, y: 0, width: width, height: width / 2))
}

@Test func finishingGrades() {
    let split: [Adjustment: Double] = [.shadowHue: 240, .shadowSaturation: 80,
                                      .highlightHue: 30, .highlightSaturation: 80]
    let dark = sample(gray(0.05).finish(split, crop: nil))
    let bright = sample(gray(0.8).finish(split, crop: nil))
    #expect(dark[2] > dark[0] + 0.03)
    #expect(bright[0] > bright[2] + 0.05)
    for (zone, level) in zip(GradeZone.allCases, [0.04, 0.25, 0.81, 0.36]) {
        let input = gray(level)
        let keys = zone.keys
        let green = sample(input.finish([keys[0]: 120, keys[1]: 100], crop: nil))
        #expect(green[1] > green[0] && green[3] == 1)
        #expect(sample(input.finish([keys[2]: 100], crop: nil))[0] > Float(level)*1.9)
    }
    let mid = gray(0.25)
    let sharp = sample(mid.finish([.shadowSaturation: 100, .gradeBlend: 0], crop: nil))
    let soft = sample(mid.finish([.shadowSaturation: 100, .gradeBlend: 100], crop: nil))
    #expect(soft[0] > sharp[0])
    #expect(sample(mid.finish([.shadowSaturation: 100, .gradeBalance: -100], crop: nil))[0] > soft[0])
}
