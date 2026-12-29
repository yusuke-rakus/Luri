import SwiftUI
import LURICore

struct Thumbnail: View {
    let photo: Photo
    let editor: Editor
    let width: CGFloat
    let mode: ContentMode
    @Environment(\.displayScale) private var scale
    @ViewState private var image: CGImage?
    @ViewState private var failed = false

    private struct Load: Hashable {
        let photo: Photo
        let edge: Int
        let revision: Int
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        // Bucket physical pixels so that resizing the window doesn't trigger a decode for every point.
        let edge = [48, 128, 256, 384, 512, 768].first { CGFloat($0) >= width * scale } ?? 768
        let store = editor.stores[photo.id]
        let edits = store?.photo == photo ? store?.committed : nil
        ZStack {
            if let image {
                Image(decorative: image, scale: scale).resizable().aspectRatio(contentMode: mode)
            } else {
                Image(systemName: failed ? "exclamationmark.triangle" : "photo")
                    .foregroundStyle(.secondary)
            }
        }
        .task(id: Load(photo: photo, edge: edge, revision: edits?.revision ?? 0)) {
            failed = false
            do {
                try Task.checkCancellation()
                var state = edits
                if state == nil { state = try? await editor.saves.repository.load(photo, thumbnail: true) }
                try Task.checkCancellation()
                let result = try await editor.thumbnails.image(photo, edge: edge, edits: state)
                if !Task.isCancelled { image = result }
            } catch {
                guard !Task.isCancelled else { return }
                image = nil
                failed = true
                editor.failures.insert(photo.id)
            }
        }
        .onDisappear { image = nil }
    }
}
