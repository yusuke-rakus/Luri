import CoreImage
import Testing
@testable import LumeCore

@Test func histogramAndMask() throws {
    let pixels: [UInt8] = [0,0,0,255, 255,255,255,255, 255,0,0,255, 128,128,128,255]
    func histogram(_ values: [UInt8]) throws -> Histogram {
        let input = CIImage(bitmapData: Data(values), bytesPerRow: values.count, size: CGSize(width: values.count / 4, height: 1),
                            format: .RGBA8, colorSpace: Imaging.sRGB)
        return try Histogram(input, quick: false)
    }
    let stats = try histogram(pixels)
    for channel in [stats.red, stats.green, stats.blue] { #expect(channel.reduce(0, +) == 4) }
    #expect(stats.red[255] == 2 && stats.green[255] == 1 && stats.blue[255] == 1)
    #expect(stats.count == 4 && stats.blacks == 1 && stats.whites == 1)
    let near = try histogram([1,1,1,255, 254,254,254,255])
    #expect(near.blacks == 0 && near.whites == 0)
    for white in [true, false] {
        var bytes = [UInt8](repeating: 0, count: 4)
        let mask = stats.warning(white: white)
        Imaging.context.render(mask, toBitmap: &bytes, rowBytes: 4, bounds: mask.extent, format: .R8, colorSpace: nil)
        #expect(bytes == (white ? [0,255,0,0] : [255,0,0,0]))
    }
}

@Test func warningPositionsAcrossStrips() throws {
    // Distinct features at both ends and on both sides of a strip boundary.
    let height = 1137, width = 4
    var input = [UInt8](repeating: 128, count: width * height * 4)
    let white = Set([0, 133, 511, 512, 1023, 1135])
    let black = Set([1024, 621, 1, 1136])
    for row in 0..<height {
        for col in 0..<width {
            let i = (row * width + col) * 4
            let level: UInt8 = white.contains(row) ? 255 : (black.contains(row) ? 0 : 128)
            input[i] = level
            input[i + 1] = level
            input[i + 2] = level
            input[i + 3] = 255
        }
    }
    let image = CIImage(bitmapData: Data(input), bytesPerRow: width * 4, size: CGSize(width: width, height: height),
                        format: .RGBA8, colorSpace: Imaging.sRGB)
    let stats = try Histogram(image, quick: false)
    for bright in [true, false] {
        let mask = stats.warning(white: bright)
        var pixels = [UInt8](repeating: 0, count: width * height)
        Imaging.context.render(mask, toBitmap: &pixels, rowBytes: width, bounds: image.extent,
                               format: .R8, colorSpace: nil)
        let actual = Set((0..<height).filter { pixels[$0 * width] == 255 })
        #expect(actual == (bright ? white : black))
    }
}
