import CoreImage
import CryptoKit
import Foundation

package enum EditFileError: LocalizedError {
    case changed, incompatible, missing, ambiguous
    package var errorDescription: String? {
        switch self {
        case .changed: "原本が変更されています。以前の設定は保護されています。"
        case .incompatible: "編集設定が破損しているか、対応していない形式です。設定を保護しました。"
        case .missing: "移動前の写真と一致する設定がありません。"
        case .ambiguous: "一致する設定が複数あるため、原本を再指定できません。"
        }
    }
}

private struct Original: Codable, Equatable {
    let id: String
    let size: Int
    let modified: Date

    init(_ photo: Photo) throws {
        let url = photo.url.standardizedFileURL.resolvingSymlinksInPath()
        let info = try url.resourceValues(forKeys: [.volumeUUIDStringKey, .fileSizeKey, .contentModificationDateKey])
        let attrs = try FileManager.default.attributesOfItem(atPath: url.path)
        guard let inode = attrs[.systemFileNumber] as? NSNumber,
              let size = info.fileSize, let date = info.contentModificationDate,
              size == photo.size, date == photo.modified, FileID(url) == photo.id else { throw EditFileError.changed }
        let volume = info.volumeUUIDString ?? (attrs[.systemNumber] as? NSNumber)?.stringValue ?? "local"
        id = "\(volume)-\(inode)"
        self.size = size
        modified = date
    }
}

private struct StoredLayer: Codable {
    let id: UUID
    let source: AdjustmentLayer.Source
    let enabled: Bool
    let adjustments: [String: Double]

    init(_ layer: AdjustmentLayer) {
        id = layer.id
        source = layer.source
        enabled = layer.enabled
        adjustments = Dictionary(uniqueKeysWithValues: layer.values.map { ($0.key.storageKey, $0.value) })
    }

    func restore(raw: Bool) throws -> AdjustmentLayer {
        var values: [Adjustment: Double] = [:]
        for (name, value) in adjustments {
            guard let key = Adjustment.allCases.first(where: { $0.storageKey == name }),
                  value.isFinite, key.limits(raw: raw).contains(value) else { throw EditFileError.incompatible }
            values[key] = value
        }
        return AdjustmentLayer(id: id, source: source, enabled: enabled, values: values)
    }
}

private extension Adjustment {
    var storageKey: String {
        switch self {
        case .exposure: "exposure"
        case .contrast: "contrast"
        case .highlights: "highlights"
        case .shadows: "shadows"
        case .whites: "whites"
        case .blacks: "blacks"
        case .temperature: "temperature"
        case .tint: "tint"
        case .saturation: "saturation"
        case .vibrance: "vibrance"
        }
    }
}

private struct EditDocument: Codable {
    let formatVersion: Int
    let pipelineVersion: Int
    let decoderVersion: String?
    let original: Original
    let path: String
    let digest: Data
    let updated: Date
    let layers: [StoredLayer]
    let crop: CropRect?

    func restore(_ baseline: RawBaseline?, url: URL) throws -> Development {
        if let crop {
            guard formatVersion == 2, crop.valid, crop.selection != nil,
                  try Imaging.orientedSize(url, raw: baseline != nil) == crop.source else { throw EditFileError.incompatible }
        } else if formatVersion != 1 { throw EditFileError.incompatible }
        guard pipelineVersion == 1, decoderVersion == baseline?.version,
              !layers.isEmpty, Set(layers.map(\.id)).count == layers.count else { throw EditFileError.incompatible }
        return Development(initialKelvin: baseline?.temperature,
                           layers: try layers.map { try $0.restore(raw: baseline != nil) }, crop: crop, revision: 1)
    }
}

/// All filesystem work is serialized off the main actor. Never overwrite an unreadable document.
package actor EditRepository {
    package static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "Lume")
            .appending(path: "Edits")
    }
    private let directory: URL
    package init(directory: URL = EditRepository.defaultDirectory) { self.directory = directory }

    private func file(_ original: Original) -> URL {
        directory.appendingPathComponent(original.id + ".json")
    }

    private func read(_ url: URL) throws -> EditDocument? {
        let data: Data
        do { data = try Data(contentsOf: url) }
        catch CocoaError.fileReadNoSuchFile { return nil }
        guard let document = try? JSONDecoder().decode(EditDocument.self, from: data) else {
            throw EditFileError.incompatible
        }
        return document
    }

    private func digest(_ url: URL) throws -> Data {
        let handle = try FileHandle(forReadingFrom: url)
        defer { try? handle.close() }
        var hash = SHA256()
        while let block = try handle.read(upToCount: 1024 * 1024), !block.isEmpty {
            try Task.checkCancellation()
            hash.update(data: block)
        }
        return Data(hash.finalize())
    }

    package func load(_ photo: Photo, baseline: RawBaseline? = nil, thumbnail: Bool = false) throws -> Development? {
        let original = try Original(photo)
        guard let document = try read(file(original)) else { return nil }
        guard document.original == original else { throw EditFileError.changed }
        if thumbnail, document.decoderVersion != nil {
            guard let filter = CIRAWFilter(imageURL: photo.url) else { throw ImageFailure.raw }
            return try document.restore(RawBaseline(filter), url: photo.url)
        }
        return try document.restore(baseline, url: photo.url)
    }

    package func save(_ photo: Photo, state: Development, baseline: RawBaseline?) throws {
        let original = try Original(photo)
        let destination = file(original)
        let existing = try read(destination)
        if let existing {
            guard existing.original == original else { throw EditFileError.changed }
            _ = try existing.restore(baseline, url: photo.url)
        }
        let document = EditDocument(formatVersion: state.crop == nil ? 1 : 2, pipelineVersion: 1, decoderVersion: baseline?.version,
                                    original: original, path: photo.url.path,
                                    digest: try existing?.digest ?? digest(photo.url), updated: Date(),
                                    layers: state.layers.map(StoredLayer.init), crop: state.crop)
        _ = try document.restore(baseline, url: photo.url)
        guard try Original(photo) == original else { throw EditFileError.changed }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(document).write(to: destination, options: .atomic)
    }

    /// Cross-volume moves get a new file ID. Only reattach a unique, byte-identical missing original.
    package func relink(_ photo: Photo, baseline: RawBaseline?) throws {
        let original = try Original(photo)
        guard try read(file(original)) == nil else { throw EditFileError.changed }
        let fingerprint = try digest(photo.url)
        guard FileManager.default.fileExists(atPath: directory.path) else { throw EditFileError.missing }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        let matches = files.filter { $0.pathExtension == "json" }.compactMap { try? read($0) }.filter {
            $0.original.size == original.size && $0.digest == fingerprint &&
            !FileManager.default.fileExists(atPath: $0.path)
        }
        guard let match = matches.first else { throw EditFileError.missing }
        guard matches.count == 1 else { throw EditFileError.ambiguous }
        try save(photo, state: match.restore(baseline, url: photo.url), baseline: baseline)
    }
}
