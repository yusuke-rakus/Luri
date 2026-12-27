import Foundation
import CoreImage
import UniformTypeIdentifiers
import ImageIO
import Testing
@testable import LURICore

func temporaryFolder() throws -> URL {
    let url = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
    try FileManager.default.createDirectory(at: url, withIntermediateDirectories: true)
    return url
}

func makeFixture(_ url: URL, type: UTType, orientation: Int = 6) throws {
    let ci = CIImage(color: CIColor(red: 1, green: 0, blue: 0)).cropped(to: CGRect(x: 0, y: 0, width: 240, height: 120))
    let image = try #require(Imaging.context.createCGImage(ci, from: ci.extent))
    let dest = try #require(CGImageDestinationCreateWithURL(url as CFURL, type.identifier as CFString, 1, nil))
    CGImageDestinationAddImage(dest, image, [kCGImagePropertyOrientation: orientation] as CFDictionary)
    try #require(CGImageDestinationFinalize(dest))
}

@Test(arguments: [UTType.jpeg, .heic])
func decodeAndOrient(_ type: UTType) throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = dir.appendingPathComponent("photo").appendingPathExtension(for: type)
    try makeFixture(url, type: type)
    let original = try Data(contentsOf: url)
    #expect(PhotoFiles.accepts(url))
    let frame = try Imaging.decode(url)
    #expect(frame.image.width == 120)
    #expect(frame.image.height == 240)
    #expect(frame.image.bitsPerComponent == 16)
    #expect(frame.image.colorSpace?.name == CGColorSpace.extendedLinearSRGB)
    #expect(frame.metadata.size == CGSize(width: 120, height: 240))
    #expect(try Imaging.thumbnail(url).width == 120)
    #expect(try Imaging.decode(url, quick: true).image.height == 240)
    var pixel = [UInt8](repeating: 0, count: 4)
    Imaging.context.render(CIImage(cgImage: frame.image), toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 10, y: 10, width: 1, height: 1), format: .RGBA8, colorSpace: Imaging.sRGB)
    #expect(pixel[0] > 240 && pixel[1] < 20 && pixel[2] < 20)
    #expect(try Data(contentsOf: url) == original)
}

@Test func badInputs() throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    for name in ["bad.jpg", "bad.ARW"] {
        let url = dir.appendingPathComponent(name)
        try Data("broken".utf8).write(to: url)
        #expect(throws: ImageFailure.self) { try Imaging.decode(url) }
    }
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LURI_TEST_ARW"] != nil))
func realCamera() throws {
    let url = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["LURI_TEST_ARW"]))
    #expect(PhotoFiles.accepts(url))
    for (quick, scale, draft) in [(true, Float(1), false), (false, 1, false), (false, 0.25, false), (false, 1, true)] {
        try autoreleasepool {
            let start = ContinuousClock.now
            let frame = try Imaging.decode(url, quick: quick, rawScale: scale, draft: draft)
            print("RAW quick=\(quick) scale=\(scale) draft=\(draft) \(frame.metadata.model ?? "-") \(frame.image.width)x\(frame.image.height) \(start.duration(to: .now))")
            #expect(frame.metadata.isRaw)
            if !quick && scale == 1 {
                #expect(CGSize(width: frame.image.width, height: frame.image.height) == frame.metadata.size)
            }
        }
    }
}
