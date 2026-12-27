import Foundation
import CoreImage
import ImageIO
import Testing
@testable import LURICore

@Test func safeJPEG() async throws {
    let dir = try temporaryFolder()
    let fm = FileManager.default
    defer { try? fm.removeItem(at: dir) }
    let url = dir.appending(path: "a.jpg")
    try makeFixture(url, type: .jpeg)
    let original = try Data(contentsOf: url)
    let state = Development(initialKelvin: nil, layers: [AdjustmentLayer(values: [.saturation: -100])])
    let photo = Photo(url)
    @Sendable func job(_ target: URL) -> JPEGExport {
        JPEGExport(photo: photo, state: state, destination: target, quality: 90)
    }
    let link = dir.appending(path: "link.jpg")
    let hard = dir.appending(path: "hard.jpg")
    try fm.createSymbolicLink(at: link, withDestinationURL: url)
    try fm.linkItem(at: url, to: hard)
    for target in [url, link, hard] {
        await #expect(throws: JPEGExport.Failure.self) { try await job(target).write() }
    }
    let output = dir.appending(path: "result.jpg")
    let pending = job(output)
    try Data("prior".utf8).write(to: output)
    await #expect(throws: JPEGExport.Failure.self) { try await pending.write() }
    let task = Task {
        withUnsafeCurrentTask { $0?.cancel() }
        try await job(output).write()
    }
    await #expect(throws: CancellationError.self) { try await task.value }
    #expect(try Data(contentsOf: output) == Data("prior".utf8))
    try await job(output).write()
    let source = try #require(CGImageSourceCreateWithURL(output as CFURL, nil))
    let props = try #require(CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any])
    #expect(props[kCGImagePropertyGPSDictionary] == nil)
    #expect((props[kCGImagePropertyOrientation] as? Int ?? 1) == 1)
    #expect((props[kCGImagePropertyProfileName] as? String)?.contains("sRGB") == true)
    let frame = try Imaging.decode(output)
    #expect(frame.image.width == 120 && frame.image.height == 240)
    var pixel = [UInt8](repeating: 0, count: 4)
    Imaging.context.render(CIImage(cgImage: frame.image), toBitmap: &pixel, rowBytes: 4,
                           bounds: CGRect(x: 5, y: 5, width: 1, height: 1), format: .RGBA8, colorSpace: Imaging.sRGB)
    #expect(abs(Int(pixel[0]) - Int(pixel[1])) < 3 && pixel[1] > 0)
    #expect(try Data(contentsOf: url) == original)
    #expect(try fm.contentsOfDirectory(atPath: dir.path).count == 4)
}

@Test(.enabled(if: ProcessInfo.processInfo.environment["LURI_TEST_ARW"] != nil))
func rawRoundTrip() async throws {
    let dir = try temporaryFolder()
    defer { try? FileManager.default.removeItem(at: dir) }
    let url = URL(fileURLWithPath: try #require(ProcessInfo.processInfo.environment["LURI_TEST_ARW"]))
    let photo = Photo(url)
    let original = try Data(contentsOf: url)
    let frame = try Imaging.decode(url)
    let baseline = try #require(frame.metadata.baseline)
    let repo = EditRepository(directory: dir.appending(path: "settings"))
    let state = Development(initialKelvin: baseline.temperature,
                            layers: [AdjustmentLayer(values: [.temperature: 5600, .exposure: -0.5])])
    try await repo.save(photo, state: state, baseline: baseline)
    let restored = try #require(try await repo.load(photo, thumbnail: true))
    #expect(restored.layers == state.layers)
    let output = dir.appending(path: "raw.jpg")
    try await JPEGExport(photo: photo, state: restored, destination: output, quality: 90).write()
    #expect(try Imaging.decode(output).metadata.size == frame.metadata.size)
    #expect(try Data(contentsOf: url) == original)
}
