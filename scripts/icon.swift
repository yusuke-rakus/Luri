import AppKit
import Foundation
import ImageIO
import UniformTypeIdentifiers

func fail(_ message: String) -> Never {
    FileHandle.standardError.write(Data("アイコン生成: \(message)\n".utf8))
    exit(1)
}

guard CommandLine.arguments.count == 3 else { fail("入力 PNG と出力先を指定してください。") }
let input = URL(fileURLWithPath: CommandLine.arguments[1])
let output = URL(fileURLWithPath: CommandLine.arguments[2])
guard let source = CGImageSourceCreateWithURL(input as CFURL, nil),
      CGImageSourceGetType(source) == UTType.png.identifier as CFString,
      let image = CGImageSourceCreateImageAtIndex(source, 0, nil),
      image.width == 1024, image.height == 1024 else {
    fail("Resources/LURIIcon.png には 1024 × 1024 px の PNG を指定してください。")
}

func uint32(_ value: Int) -> Data {
    var value = UInt32(value).bigEndian
    return withUnsafeBytes(of: &value) { Data($0) }
}

let sizes = [("icp4", 16), ("ic11", 32), ("icp5", 32), ("ic12", 64),
             ("ic07", 128), ("ic13", 256), ("ic08", 256), ("ic14", 512),
             ("ic09", 512), ("ic10", 1024)]
func resizedPNG(_ size: Int) -> Data {
    guard let context = CGContext(data: nil, width: size, height: size, bitsPerComponent: 8,
                                  bytesPerRow: 0, space: CGColorSpace(name: CGColorSpace.sRGB)!,
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else {
        fail("画像をリサイズできません。")
    }
    context.interpolationQuality = .high
    context.draw(image, in: CGRect(x: 0, y: 0, width: size, height: size))
    guard let resized = context.makeImage() else { fail("画像をリサイズできません。") }
    let png = NSMutableData()
    guard let destination = CGImageDestinationCreateWithData(png, UTType.png.identifier as CFString, 1, nil) else {
        fail("PNG を作成できません。")
    }
    CGImageDestinationAddImage(destination, resized, nil)
    guard CGImageDestinationFinalize(destination) else { fail("PNG を作成できません。") }
    return png as Data
}

var chunks = Data()
var images = [Int: Data]()
for (type, size) in sizes {
    let png = images[size] ?? resizedPNG(size)
    images[size] = png
    chunks.append(Data(type.utf8))
    chunks.append(uint32(png.count + 8))
    chunks.append(png)
}
var icon = Data("icns".utf8)
icon.append(uint32(chunks.count + 8))
icon.append(chunks)
do { try icon.write(to: output, options: .atomic) }
catch { fail("書き込みに失敗しました: \(error.localizedDescription)") }
