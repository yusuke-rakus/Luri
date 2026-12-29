import CoreImage

extension CIImage {
    func blurred(sigma: Double) -> CIImage {
        clampedToExtent().applyingGaussianBlur(sigma: sigma).cropped(to: extent)
    }

    // Masks use upright, zero-origin coordinates at every preview resolution.
    func scaledMask(to bounds: CGRect) -> CIImage {
        guard bounds != extent else { return self }
        return clampedToExtent().transformed(by: .init(scaleX: bounds.width / extent.width,
                                                      y: bounds.height / extent.height)).cropped(to: bounds)
    }
}
