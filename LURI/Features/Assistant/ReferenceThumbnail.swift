import SwiftUI
import LURICore

struct ReferenceThumbnail: View {
    let reference: ReferenceImage
    let size: CGFloat

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        if let image = NSImage(data: reference.jpeg) {
            Image(nsImage: image).resizable().scaledToFit()
                .frame(maxWidth: size, maxHeight: size)
                .clipShape(.rect(cornerRadius: 5))
                .accessibilityLabel("参考画像")
        }
    }
}
