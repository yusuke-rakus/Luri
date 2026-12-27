import Foundation
import UniformTypeIdentifiers

package enum PhotoFiles {
    // macOS may not register Sigma X3F as a RAW type. Keep it visible for error recovery.
    package static let inputTypes = [UTType.jpeg, .heif, .heic, .rawImage]
        + [UTType(filenameExtension: "x3f")].compactMap { $0 }

    package static func accepts(_ url: URL) -> Bool {
        guard let type = UTType(filenameExtension: url.pathExtension) else { return false }
        return inputTypes.contains { type.conforms(to: $0) }
    }

    @concurrent
    package static func scan(_ folder: URL, receive: @Sendable ([Photo]) async -> Void) async throws {
        let urls = try FileManager.default.contentsOfDirectory(
            at: folder, includingPropertiesForKeys: [.isRegularFileKey, .contentModificationDateKey],
            options: [.skipsHiddenFiles, .skipsPackageDescendants]
        )
        var batch = [Photo]()
        for url in urls {
            try Task.checkCancellation()
            guard accepts(url), (try? url.resourceValues(forKeys: [.isDirectoryKey]).isDirectory) != true else { continue }
            batch.append(Photo(url))
            if batch.count == 48 {
                await receive(batch)
                batch.removeAll(keepingCapacity: true)
            }
        }
        if !batch.isEmpty { await receive(batch) }
    }
}
