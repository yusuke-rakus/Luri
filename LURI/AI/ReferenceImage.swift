import CoreImage
import Foundation
import ImageIO
import UniformTypeIdentifiers

/// The only representation passed to the model and retained in chat history.
package struct ReferenceImage: Codable, Equatable, Sendable {
    package let jpeg: Data

    init(data: Data) throws {
        guard data.count <= ReferenceLoader.maxBytes,
              let source = CGImageSourceCreateWithData(data as CFData, nil),
              let type = CGImageSourceGetType(source) as String?,
              let format = UTType(type),
              [UTType.jpeg, .png, .heic, .heif, .webP, .tiff, .gif, .rawImage].contains(where: { format.conforms(to: $0) }),
              let properties = CGImageSourceCopyPropertiesAtIndex(source, 0, nil) as? [CFString: Any],
              let w = properties[kCGImagePropertyPixelWidth] as? Int,
              let h = properties[kCGImagePropertyPixelHeight] as? Int,
              w > 0, h > 0, w <= 120_000_000 / h else { throw ReferenceError.image }
        let options: [CFString: Any] = [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceThumbnailMaxPixelSize: min(768, max(w, h))
        ]
        guard let thumb = CGImageSourceCreateThumbnailAtIndex(source, 0, options as CFDictionary) else {
            throw ReferenceError.image
        }
        let image = CIImage(cgImage: thumb).composited(over: CIImage(color: .white))
        let bounds = CGRect(x: 0, y: 0, width: thumb.width, height: thumb.height)
        let output = NSMutableData()
        guard let pixels = Imaging.context.createCGImage(image, from: bounds, format: .RGBA8, colorSpace: Imaging.sRGB),
              let writer = CGImageDestinationCreateWithData(output, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw ReferenceError.image }
        CGImageDestinationAddImage(writer, pixels, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw ReferenceError.image }
        jpeg = try AssistantRequest.strippingAPP1(output as Data)
    }
}

package enum ReferenceError: LocalizedError {
    case image, link, multipleLinks, size, page, response
    package var errorDescription: String? {
        switch self {
        case .image: "画像を読み込めません。別の画像を選んでください。"
        case .link: "公開されているHTTPSの画像またはWebページを指定してください。"
        case .multipleLinks: "参考リンクは1回の送信につき1件にしてください。"
        case .size: "画像は32 MB以下、Webページは2 MB以下にしてください。"
        case .page: "画像が見つかりません。画像のURLを直接指定してください。"
        case .response: "リンク先を読み込めません。URLと接続を確認してください。"
        }
    }
}
