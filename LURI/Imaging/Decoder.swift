import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

package struct RawBaseline: Sendable {
    package let temperature, tint, exposure, boost, localTone: Double

    package let version: String
    package let lensEnabled: Bool

    init(_ filter: CIRAWFilter) {
        lensEnabled = filter.isLensCorrectionEnabled
        version = filter.decoderVersion.rawValue
        temperature = Double(filter.neutralTemperature)
        tint = Double(filter.neutralTint)
        exposure = Double(filter.baselineExposure)
        boost = Double(filter.boostAmount)
        localTone = Double(filter.localToneMapAmount)
    }
}

package struct Metadata: Sendable {
    package fileprivate(set) var size: CGSize
    package let model: String?
    package let profile: String
    package let iso: Int?
    package let aperture: Double?
    package let exposure: Double?
    package let focalLength: Double?
    package fileprivate(set) var baseline: RawBaseline?
    package let isRaw: Bool

    init(_ properties: [CFString: Any], isRaw: Bool) {
        self.isRaw = isRaw
        let exif = properties[kCGImagePropertyExifDictionary] as? [CFString: Any]
        let tiff = properties[kCGImagePropertyTIFFDictionary] as? [CFString: Any]
        model = tiff?[kCGImagePropertyTIFFModel] as? String
        profile = isRaw ? "Camera RAW" : properties[kCGImagePropertyProfileName] as? String ?? "sRGB（推定）"
        iso = (exif?[kCGImagePropertyExifISOSpeedRatings] as? [Int])?.first
        aperture = exif?[kCGImagePropertyExifFNumber] as? Double
        exposure = exif?[kCGImagePropertyExifExposureTime] as? Double
        focalLength = exif?[kCGImagePropertyExifFocalLength] as? Double
        let swap = properties[kCGImagePropertyOrientation] as? Int ?? 1 >= 5
        let w = properties[kCGImagePropertyPixelWidth] as? CGFloat ?? 0
        let h = properties[kCGImagePropertyPixelHeight] as? CGFloat ?? 0
        size = CGSize(width: swap ? h : w, height: swap ? w : h)
    }
}

package struct Frame: Sendable {
    package let image: CGImage
    package let metadata: Metadata
    package var alternateLensImage: CIImage?
    let regions: RegionAnalysis

    init(image: CGImage, metadata: Metadata, alternateLensImage: CIImage? = nil) {
        self.image = image
        self.metadata = metadata
        self.alternateLensImage = alternateLensImage
        regions = RegionAnalysis(CIImage(cgImage: image))
    }
}

// Capture the other RAW recipe lazily. Keep the original decode for comparison and old edits.
private func alternateLensImage(_ filter: CIRAWFilter, matching bounds: CGRect) -> CIImage? {
    guard filter.isLensCorrectionSupported else { return nil }
    let enabled = filter.isLensCorrectionEnabled
    filter.isLensCorrectionEnabled = !enabled
    defer { filter.isLensCorrectionEnabled = enabled }
    guard filter.isLensCorrectionEnabled != enabled, let image = filter.outputImage,
          !image.extent.isEmpty else { return nil }
    return image.transformed(by: .init(translationX: -image.extent.minX, y: -image.extent.minY))
        .transformed(by: .init(scaleX: bounds.width / image.extent.width, y: bounds.height / image.extent.height))
        .cropped(to: CGRect(origin: .zero, size: bounds.size))
}

package enum ImageFailure: LocalizedError {
    case unreadable, raw
    package var errorDescription: String? {
        switch self {
        case .unreadable: "写真を開けません。形式やアクセス権を確認してください。"
        case .raw: "この RAW を現像できません。機種やファイルの状態を確認してください。"
        }
    }
}

package enum Imaging {
    package static let linear = CGColorSpace(name: CGColorSpace.extendedLinearSRGB)!
    package static let sRGB = CGColorSpace(name: CGColorSpace.sRGB)!
    package static let context = CIContext(options: [
        .workingColorSpace: linear, .workingFormat: CIFormat.RGBAh, .cacheIntermediates: false
    ])

    private static func source(_ url: URL) throws -> CGImageSource {
        guard let source = CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary),
              CGImageSourceGetCount(source) > 0 else { throw ImageFailure.unreadable }
        return source
    }

    private static func small(_ source: CGImageSource, edge: Int, raw: Bool) -> CGImage? {
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: !raw,
            kCGImageSourceCreateThumbnailFromImageIfAbsent: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: edge,
            kCGImageSourceDecodeRequest: kCGImageSourceDecodeToSDR,
            kCGImageSourceShouldCacheImmediately: true
        ]
        return CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary)
    }

    static func orientedSize(_ url: URL, raw: Bool) throws -> CGSize {
        if raw {
            guard let output = CIRAWFilter(imageURL: url)?.outputImage else { throw ImageFailure.raw }
            return output.extent.size
        }
        guard let props = CGImageSourceCopyPropertiesAtIndex(try source(url), 0, nil) as? [CFString: Any]
        else { throw ImageFailure.unreadable }
        return Metadata(props, isRaw: false).size
    }

    static func thumbnail(_ url: URL, edge: Int = 320) throws -> CGImage {
        let source = try source(url)
        let raw = CGImageSourceGetType(source).map { UTType($0 as String)?.conforms(to: .rawImage) == true } ?? false
        if let image = small(source, edge: edge, raw: raw) { return image }
        if raw, let filter = CIRAWFilter(imageURL: url) {
            let longest = max(filter.nativeSize.width, filter.nativeSize.height)
            filter.scaleFactor = min(1, Float(CGFloat(edge) / max(1, longest)))
            if let output = filter.outputImage,
               let image = context.createCGImage(output, from: output.extent) { return image }
        }
        throw ImageFailure.unreadable
    }

    static func decode(_ url: URL, quick: Bool = false, rawScale: Float = 1, draft: Bool = false) throws -> Frame {
        let source: CGImageSource
        do {
            source = try self.source(url)
        } catch {
            if url.pathExtension.lowercased() == "x3f" { throw ImageFailure.raw }
            throw error
        }
        guard let typeID = CGImageSourceGetType(source), let type = UTType(typeID as String),
              let props = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any]
        else { throw ImageFailure.unreadable }
        var info = Metadata(props, isRaw: type.conforms(to: .rawImage))
        guard info.size.width > 0, info.size.height > 0,
              info.isRaw || type.conforms(to: .jpeg) || type.conforms(to: .heic) || type.conforms(to: .heif)
        else { throw ImageFailure.unreadable }
        if quick {
            guard let image = small(source, edge: 1024, raw: info.isRaw) else { throw ImageFailure.unreadable }
            return Frame(image: image, metadata: info)
        }
        let input: CIImage
        var alternate: CIImage?
        if info.isRaw {
            guard let filter = CIRAWFilter(imageURL: url) else { throw ImageFailure.raw }
            filter.scaleFactor = rawScale
            filter.isDraftModeEnabled = draft
            // CIRAWFilter already honors the sensor orientation.
            guard let output = filter.outputImage else { throw ImageFailure.raw }
            info.baseline = RawBaseline(filter)
            if rawScale == 1 { info.size = output.extent.size }
            input = output
            alternate = alternateLensImage(filter, matching: output.extent)
        } else {
            let options: [CFString: Any] = [
                kCGImageSourceDecodeRequest: kCGImageSourceDecodeToSDR,
                kCGImageSourceShouldCacheImmediately: true
            ]
            guard let cg = CGImageSourceCreateImageAtIndex(source, 0, options as CFDictionary),
                  CGImageSourceGetStatusAtIndex(source, 0) == .statusComplete else { throw ImageFailure.unreadable }
            let orientation = props[kCGImagePropertyOrientation] as? Int32 ?? 1
            input = CIImage(cgImage: cg, options: [.colorSpace: cg.colorSpace ?? sRGB])
                .oriented(forExifOrientation: orientation)
        }
        try Task.checkCancellation()
        guard let image = context.createCGImage(input, from: input.extent, format: .RGBAh, colorSpace: linear,
                                                deferred: false) else {
            throw info.isRaw ? ImageFailure.raw : ImageFailure.unreadable
        }
        return Frame(image: image, metadata: info, alternateLensImage: alternate)
    }
}

// Serial isolation bounds the number of simultaneous full-size buffers during rapid selection.
package actor Decoder {
    package init() {}
    package func load(_ photo: Photo, quick: Bool) throws -> Frame {
        try Task.checkCancellation()
        return try autoreleasepool { try Imaging.decode(photo.url, quick: quick) }
    }
}

package actor Thumbnails {
    private final class Entry {
        let photo: Photo
        let image: CGImage
        let edge: Int
        let edits: Development?

        func matches(_ state: Development?) -> Bool {
            guard let state else { return edits == nil }
            return edits?.hasSameRendering(as: state) == true
        }

        init(photo: Photo, image: CGImage, edge: Int, edits: Development?) {
            self.edits = edits
            self.photo = photo
            self.image = image
            self.edge = edge
        }
    }

    private let cache = NSCache<NSURL, Entry>()
    package init() { cache.totalCostLimit = 64 * 1024 * 1024 }

    package func image(_ photo: Photo, edge: Int, edits: Development? = nil) throws -> CGImage {
        let adjusted = edits?.adjusted == true ? edits : nil
        try Task.checkCancellation()
        let key = photo.url as NSURL
        if photo.modified != nil, let entry = cache.object(forKey: key), entry.photo == photo,
           entry.edge >= edge, entry.matches(adjusted) {
            return entry.image
        }
        let result = try autoreleasepool {
            guard let edits = adjusted else { return try Imaging.thumbnail(photo.url, edge: edge) }
            let source: CIImage
            var baseline: RawBaseline?
            var alternate: CIImage?
            let analyze = edits.layers.contains(where: \.needsAnalysis)
            let cropEdge = edits.crop.map {
                Int(ceil(Double(edge) * Double(max($0.sourceWidth, $0.sourceHeight)) / Double(max($0.width, $0.height))))
            } ?? edge
            // Tiny sidebar thumbnails do not contain enough detail for Vision.
            let decodeEdge = analyze ? max(1024, cropEdge) : cropEdge
            if edits.isRaw {
                guard let raw = CIRAWFilter(imageURL: photo.url) else { throw ImageFailure.raw }
                raw.scaleFactor = min(1, Float(CGFloat(decodeEdge) / max(1, raw.nativeSize.width, raw.nativeSize.height)))
                guard let image = raw.outputImage else { throw ImageFailure.raw }
                baseline = RawBaseline(raw)
                source = image
                alternate = alternateLensImage(raw, matching: image.extent)
            } else {
                source = CIImage(cgImage: try Imaging.thumbnail(photo.url, edge: decodeEdge))
            }
            try Task.checkCancellation()
            var pipeline = DevelopPipeline(source, baseline: baseline, alternate: alternate)
            var output = pipeline.render(edits.layers, crop: edits.crop).applyingCrop(edits.crop)
            if analyze {
                let scale = min(1, CGFloat(edge) / max(output.extent.width, output.extent.height))
                output = output.transformed(by: .init(scaleX: scale, y: scale), highQualityDownsample: true)
            }
            guard let cg = Imaging.context.createCGImage(output, from: output.extent,
                format: .RGBA8, colorSpace: CGColorSpace(name: CGColorSpace.displayP3)!, deferred: false)
            else { throw ImageFailure.unreadable }
            return cg
        }
        try Task.checkCancellation()
        cache.setObject(Entry(photo: photo, image: result, edge: edge, edits: adjusted), forKey: key, cost: result.bytesPerRow * result.height)
        return result
    }
}
