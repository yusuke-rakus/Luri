import CoreImage
import Testing
@testable import LURICore

private func stripe(_ rgb: [CGFloat], scale: Int = 1) -> CIImage {
    let bounds = CGRect(x: 0, y: 0, width: 1920*scale, height: 480*scale)
    let color = CIColor(red: rgb[0], green: rgb[1], blue: rgb[2], colorSpace: Imaging.linear)!
    let gray = CIColor(red: 0.2, green: 0.2, blue: 0.2, colorSpace: Imaging.linear)!
    return CIImage(color: color).cropped(to: CGRect(x: 1600*scale, y: 0, width: 3*scale, height: 480*scale))
        .composited(over: CIImage(color: gray).cropped(to: bounds))
}

private func pixel(_ image: CIImage, _ x: Int, _ y: Int = 240) -> [Float] {
    var pixel = [Float](repeating: 0, count: 4)
    Imaging.context.render(image, toBitmap: &pixel, rowBytes: 16, bounds: CGRect(x: x, y: y, width: 1, height: 1), format: .RGBAf, colorSpace: Imaging.linear)
    return pixel
}

@Test func opticsDetailBandsAndNoise() {
    let input = stripe([0.26,0.23,0.24])
    func red(_ v: [Adjustment: Double]) -> Float {
        pixel(input.reduceNoise(v).sharpen(v), 1600)[0]
    }
    let original = red([:])
    let sharpened = red([.sharpAmount: 80])
    #expect(sharpened > original)
    #expect(red([.sharpAmount: 80, .sharpRadius: 4]) > sharpened)
    #expect(red([.sharpAmount: 80, .sharpDetail: 100]) > sharpened)
    #expect(red([.sharpAmount: 80, .sharpMask: 100]) < sharpened)
    for key in [Adjustment.fineDetail, .mediumDetail, .largeDetail] {
        #expect(red([key: 100]) > original)
        #expect(red([key: -100]) < original)
    }
    let smooth = red([.lumaNoise: 100])
    #expect(smooth < original)
    #expect(red([.lumaNoise: 100, .lumaDetail: 100]) > smooth)
    #expect(red([.lumaNoise: 100, .lumaContrast: 100]) > smooth)
    let neutral = red([.colorNoise: 100])
    #expect(neutral < original)
    #expect(red([.colorNoise: 100, .colorDetail: 100]) > neutral)
    #expect(red([.colorNoise: 100, .smoothness: 100]) < neutral)
    #expect(red([.sharpDetail: 95, .sharpRadius: 5, .smoothness: 0]) == original)
}

@Test func opticsGeometryAndFringes() {
    let input = stripe([0.9,0.9,0.9])
    let corrected = input.correctLens([.distortion: 50, .falloff: 20])
    let large = stripe([0.9,0.9,0.9], scale: 3).correctLens([.distortion: 50, .falloff: 20])
    #expect(pixel(corrected, 1600)[0] < 0.3)
    #expect(pixel(corrected, 1632)[0] > 0.7)
    for x in [40, 960, 1600, 1632, 1890] {
        #expect(abs(pixel(corrected, x)[0] - pixel(large, 3*x+1, 721)[0]) < 0.02)
    }
    #expect(pixel(corrected, 40)[0] > pixel(corrected, 960)[0])
    let shifted = pixel(input.correctLens([.aberration: 100]), 1599)
    #expect(shifted[0] > shifted[2]+0.3)
    for (rgb, key, other) in [([0.9,0.1,0.9], Adjustment.purpleFringe, Adjustment.greenFringe),
                               ([0.1,0.9,0.1], .greenFringe, .purpleFringe)] {
        let color = stripe(rgb.map { CGFloat($0) })
        let filtered = pixel(color.correctLens([key: 100]), 1600)
        #expect(abs(filtered[0]-filtered[1]) < 0.65)
        #expect(zip(pixel(color.correctLens([other: 100]), 1600), pixel(color, 1600)).allSatisfy { abs($0 - $1) < 0.001 })
    }
}
