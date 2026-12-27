import CoreImage

extension CIImage {
    package func applyingCrop(_ crop: CropRect?) -> CIImage {
        guard let crop else { return self }
        let sx = extent.width / crop.source.width, sy = extent.height / crop.source.height
        let left = floor(CGFloat(crop.x) * sx)
        let bottom = floor(CGFloat(crop.sourceHeight - crop.y - crop.height) * sy)
        let right = ceil(CGFloat(crop.x + crop.width) * sx)
        let top = ceil(CGFloat(crop.sourceHeight - crop.y) * sy)
        let bounds = CGRect(x: extent.minX + left, y: extent.minY + bottom,
                            width: right - left, height: top - bottom).intersection(extent)
        return cropped(to: bounds).transformed(by: .init(translationX: -bounds.minX, y: -bounds.minY))
    }
}
