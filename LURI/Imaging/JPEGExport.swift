import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

package struct JPEGExport: Sendable {
    package enum Failure: LocalizedError {
        case unsafe, encode
        package var errorDescription: String? {
            switch self {
            case .unsafe: "原本または変更されたファイルには書き出せません。別の保存先を指定してください。"
            case .encode: "JPEG を作成できません。保存先と空き容量を確認してください。"
            }
        }
    }

    let photo: Photo
    let state: Development
    let destination: URL
    let quality: Int
    let existing: Photo?
    let protected: Set<FileID>

    package init(photo: Photo, state: Development, destination: URL, quality: Int,
                 originals: Set<FileID> = []) {
        self.photo = photo
        self.state = state
        self.destination = destination
        self.quality = quality
        protected = originals.union([photo.id])
        existing = FileManager.default.fileExists(atPath: destination.path) ? Photo(destination) : nil
    }

    private func validate() throws {
        try Task.checkCancellation()
        let path = destination.standardizedFileURL.resolvingSymlinksInPath()
        let target = FileManager.default.fileExists(atPath: destination.path) ? Photo(destination) : nil
        guard Photo(photo.url) == photo, existing == target, !protected.contains(FileID(path)),
              path != photo.url.standardizedFileURL.resolvingSymlinksInPath(),
              (try? destination.resourceValues(forKeys: [.isSymbolicLinkKey]).isSymbolicLink) != true
        else { throw Failure.unsafe }
    }

    @concurrent
    package func write() async throws {
        let timer = QualityMetrics.Timer()
        try validate()
        let frame = try Imaging.decode(photo.url)
        var pipeline = DevelopPipeline(CIImage(cgImage: frame.image), baseline: frame.metadata.baseline,
                                alternate: frame.alternateLensImage)
        if let crop = state.crop, crop.source != frame.metadata.size { throw EditFileError.incompatible }
        let output = pipeline.render(state.layers, crop: state.crop).applyingCrop(state.crop)
        try Task.checkCancellation()
        guard let image = Imaging.context.createCGImage(output, from: output.extent, format: .RGBA8,
                                                         colorSpace: Imaging.sRGB, deferred: false) else { throw Failure.encode }
        let temp = destination.deletingLastPathComponent().appendingPathComponent(".\(UUID()).jpg")
        let fm = FileManager.default
        defer { try? fm.removeItem(at: temp) }
        try Task.checkCancellation()
        guard let writer = CGImageDestinationCreateWithURL(temp as CFURL, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw Failure.encode }
        // A fresh CGImage carries the color space but none of the source EXIF/GPS dictionaries.
        let options: [CFString: Any] = [kCGImageDestinationLossyCompressionQuality: Double(quality) / 100,
                                        kCGImagePropertyOrientation: 1]
        CGImageDestinationAddImage(writer, image, options as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw Failure.encode }
        try validate()
        if existing == nil {
            try fm.moveItem(at: temp, to: destination)
        } else {
            _ = try fm.replaceItemAt(destination, withItemAt: temp, options: .usingNewMetadataOnly)
        }
        timer?.mark("export \(QualityMetrics.memory())")
    }
}
