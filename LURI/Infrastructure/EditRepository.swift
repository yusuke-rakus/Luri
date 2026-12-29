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

struct Original: Codable, Equatable {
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
    let curves: [String: [CurvePoint]]?
    let style: LayerStyle?
    let cube: ColorCube?
    let adjustments: [String: Double]

    init(_ layer: AdjustmentLayer) {
        cube = layer.cube
        style = layer.style.global ? nil : layer.style
        id = layer.id
        source = layer.source
        enabled = layer.enabled
        curves = layer.curves.isEmpty ? nil : Dictionary(uniqueKeysWithValues: layer.curves.map { ($0.key.rawValue, $0.value) })
        adjustments = Dictionary(uniqueKeysWithValues: layer.values.map { ($0.key.storageKey, $0.value) })
    }

    func restore(raw: Bool) throws -> AdjustmentLayer {
        var values: [Adjustment: Double] = [:]
        for (name, value) in adjustments {
            guard let key = Adjustment.byStorageKey[name] else { throw EditFileError.incompatible }
            values[key] = value
        }
        var restored: Curves = [:]
        for (name, points) in curves ?? [:] {
            guard let channel = CurveChannel(rawValue: name)
            else { throw EditFileError.incompatible }
            restored[channel] = points
        }
        let layer = AdjustmentLayer(id: id, source: source, enabled: enabled, values: values,
                                    curves: restored, style: style ?? .init(), cube: cube)
        guard layer.isValid(raw: raw) else { throw EditFileError.incompatible }
        return layer
    }
}

extension Development {
    var requiredPipelineVersion: Int {
        var version = 1
        for layer in layers {
            if !layer.style.global { version = max(version, 5) }
            if !layer.curves.isEmpty { version = max(version, 2) }
            for key in layer.values.keys {
                version = max(version, key.requiredVersion)
                if version == 7 { return version }
            }
        }
        return version
    }
}

private extension Adjustment {
    static let byStorageKey = Dictionary(uniqueKeysWithValues: allCases.map { ($0.storageKey, $0) })

    var requiredVersion: Int {
        if Self.sceneControls.contains(self) { return 7 }
        if Self.creative.contains(self) { return 6 }
        if Self.opticsAndDetail.contains(self) { return 4 }
        if Self.finishing.contains(self) { return 3 }
        return isOriginal ? 1 : 2
    }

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
        case .midtones: "midtones"
        case .gamma: "gamma"
        case .hue: "hue"
        case .castRemoval: "castRemoval"
        case .texture: "texture"
        case .clarity: "clarity"
        case .dehaze: "dehaze"
        case .structure: "structure"
        case .softness: "softness"
        case .redHue: "redHue"
        case .redSaturation: "redSaturation"
        case .redLightness: "redLightness"
        case .orangeHue: "orangeHue"
        case .orangeSaturation: "orangeSaturation"
        case .orangeLightness: "orangeLightness"
        case .yellowHue: "yellowHue"
        case .yellowSaturation: "yellowSaturation"
        case .yellowLightness: "yellowLightness"
        case .greenHue: "greenHue"
        case .greenSaturation: "greenSaturation"
        case .greenLightness: "greenLightness"
        case .aquaHue: "aquaHue"
        case .aquaSaturation: "aquaSaturation"
        case .aquaLightness: "aquaLightness"
        case .blueHue: "blueHue"
        case .blueSaturation: "blueSaturation"
        case .blueLightness: "blueLightness"
        case .purpleHue: "purpleHue"
        case .purpleSaturation: "purpleSaturation"
        case .purpleLightness: "purpleLightness"
        case .magentaHue: "magentaHue"
        case .magentaSaturation: "magentaSaturation"
        case .magentaLightness: "magentaLightness"
        case .curveHighlights: "curveHighlights"
        case .curveLights: "curveLights"
        case .curveDarks: "curveDarks"
        case .curveShadows: "curveShadows"
        case .shadowHue: "shadowHue"
        case .shadowSaturation: "shadowSaturation"
        case .shadowLuminance: "shadowLuminance"
        case .midHue: "midHue"
        case .midSaturation: "midSaturation"
        case .midLuminance: "midLuminance"
        case .highlightHue: "highlightHue"
        case .highlightSaturation: "highlightSaturation"
        case .highlightLuminance: "highlightLuminance"
        case .globalToneHue: "globalToneHue"
        case .globalToneSaturation: "globalToneSaturation"
        case .globalToneLuminance: "globalToneLuminance"
        case .gradeBlend: "gradeBlend"
        case .gradeBalance: "gradeBalance"
        case .vignetteAmount: "vignetteAmount"
        case .vignetteMidpoint: "vignetteMidpoint"
        case .vignetteRoundness: "vignetteRoundness"
        case .vignetteFeather: "vignetteFeather"
        case .vignetteProtection: "vignetteProtection"
        case .vignetteX: "vignetteX"
        case .vignetteY: "vignetteY"
        case .grain: "grain"
        case .grainSize: "grainSize"
        case .roughness: "roughness"
        case .fade: "fade"
        case .halation: "halation"
        case .sharpAmount: "sharpAmount"
        case .sharpRadius: "sharpRadius"
        case .sharpDetail: "sharpDetail"
        case .sharpMask: "sharpMask"
        case .fineDetail: "fineDetail"
        case .mediumDetail: "mediumDetail"
        case .largeDetail: "largeDetail"
        case .lumaNoise: "lumaNoise"
        case .lumaDetail: "lumaDetail"
        case .lumaContrast: "lumaContrast"
        case .colorNoise: "colorNoise"
        case .colorDetail: "colorDetail"
        case .smoothness: "smoothness"
        case .distortion: "distortion"
        case .falloff: "falloff"
        case .aberration: "aberration"
        case .purpleFringe: "purpleFringe"
        case .greenFringe: "greenFringe"
        case .lensProfile: "lensProfile"
        case .monoMode: "monoMode"
        case .monoRed: "monoRed"
        case .monoOrange: "monoOrange"
        case .monoYellow: "monoYellow"
        case .monoGreen: "monoGreen"
        case .monoAqua: "monoAqua"
        case .monoBlue: "monoBlue"
        case .monoPurple: "monoPurple"
        case .monoMagenta: "monoMagenta"
        case .monoHue: "monoHue"
        case .monoStrength: "monoStrength"
        case .shadowCast: "shadowCast"
        case .redAngle: "redAngle"
        case .redChroma: "redChroma"
        case .greenAngle: "greenAngle"
        case .greenChroma: "greenChroma"
        case .blueAngle: "blueAngle"
        case .blueChroma: "blueChroma"
        case .glowAmount: "glowAmount"
        case .glowRadius: "glowRadius"
        case .glowThreshold: "glowThreshold"
        case .glowSoftness: "glowSoftness"
        case .glowWarmth: "glowWarmth"
        case .orton: "orton"
        case .lut: "lut"
        case .lutAmount: "lutAmount"
        case .lookContrast: "lookContrast"
        case .lookSaturation: "lookSaturation"
        case .vertical: "vertical"
        case .horizontal: "horizontal"
        case .rotation: "rotation"
        case .aspect: "aspect"
        case .scale: "scale"
        case .offsetX: "offsetX"
        case .offsetY: "offsetY"
        case .golden: "golden"
        case .foliage: "foliage"
        case .foliageHue: "foliageHue"
        case .skyBoost: "skyBoost"
        case .clouds: "clouds"
        case .distant: "distant"
        case .water: "water"
        case .skinSmooth: "skinSmooth"
        case .skinLight: "skinLight"
        case .skinRed: "skinRed"
        case .skinWarm: "skinWarm"
        case .shine: "shine"
        case .faceLight: "faceLight"
        case .eyeClarity: "eyeClarity"
        case .sclera: "sclera"
        case .teeth: "teeth"
        case .backgroundBlur: "backgroundBlur"
        case .nearLight: "nearLight"
        case .nearWarm: "nearWarm"
        case .farLight: "farLight"
        case .farWarm: "farWarm"
        case .splitDepth: "splitDepth"
        case .boundary: "boundary"
        case .fog: "fog"
        case .mist: "mist"
        case .airDepth: "airDepth"
        case .rays: "rays"
        case .sunX: "sunX"
        case .sunY: "sunY"
        case .rayLength: "rayLength"
        case .rayCount: "rayCount"
        case .sunWarm: "sunWarm"
        case .bloom: "bloom"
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
        guard (1...7).contains(pipelineVersion),
              pipelineVersion >= 5 || layers.allSatisfy({ $0.style == nil }), decoderVersion == baseline?.version,
              !layers.isEmpty, Set(layers.map(\.id)).count == layers.count else { throw EditFileError.incompatible }
        let restored = try layers.map { try $0.restore(raw: baseline != nil) }
        guard pipelineVersion >= 7 || restored.allSatisfy({ Adjustment.sceneControls.isDisjoint(with: $0.values.keys) }),
              pipelineVersion >= 6 || restored.allSatisfy({ Adjustment.creative.isDisjoint(with: $0.values.keys) })
        else { throw EditFileError.incompatible }
        return Development(initialKelvin: baseline?.temperature, layers: restored, crop: crop, revision: 1)
    }
}

/// All filesystem work is serialized off the main actor. Never overwrite an unreadable document.
package actor EditRepository {
    package static var defaultDirectory: URL {
        URL.applicationSupportDirectory.appending(path: Bundle.main.bundleIdentifier ?? "LURI")
            .appending(path: "Edits")
    }
    // Serial actor access coalesces tile, sidebar and quick-preview reads, including misses.
    private struct ThumbnailState {
        let photo: Photo
        let edits: Development?
    }
    private var thumbnails: [FileID: ThumbnailState] = [:]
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
        try Task.checkCancellation()
        if thumbnail, photo.modified != nil, let entry = thumbnails[photo.id], entry.photo == photo {
            return entry.edits
        }
        let state = try readState(photo, baseline: baseline, thumbnail: thumbnail)
        if thumbnail, photo.modified != nil {
            if thumbnails.count >= 512, thumbnails[photo.id] == nil, let key = thumbnails.keys.first {
                thumbnails.removeValue(forKey: key)
            }
            thumbnails[photo.id] = ThumbnailState(photo: photo, edits: state)
        }
        return state
    }

    private func readState(_ photo: Photo, baseline: RawBaseline?, thumbnail: Bool) throws -> Development? {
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
        try persist(photo, state: state, baseline: baseline, fingerprint: nil)
    }

    private func persist(_ photo: Photo, state: Development, baseline: RawBaseline?, fingerprint: Data?) throws {
        let original = try Original(photo)
        let destination = file(original)
        let existing = try read(destination)
        if let existing {
            guard fingerprint == nil, existing.original == original else { throw EditFileError.changed }
            _ = try existing.restore(baseline, url: photo.url)
        }
        let document = EditDocument(formatVersion: state.crop == nil ? 1 : 2,
                                    pipelineVersion: state.requiredPipelineVersion,
                                    decoderVersion: baseline?.version,
                                    original: original, path: photo.url.path,
                                    digest: try existing?.digest ?? fingerprint ?? digest(photo.url), updated: Date(),
                                    layers: state.layers.map(StoredLayer.init), crop: state.crop)
        _ = try document.restore(baseline, url: photo.url)
        guard try Original(photo) == original else { throw EditFileError.changed }
        try FileManager.default.createDirectory(at: directory, withIntermediateDirectories: true)
        try JSONEncoder().encode(document).write(to: destination, options: .atomic)
        thumbnails[photo.id] = nil
    }

    /// Cross-volume moves get a new file ID. Only reattach a unique, byte-identical missing original.
    package func relink(_ photo: Photo, baseline: RawBaseline?) throws {
        let original = try Original(photo)
        guard try read(file(original)) == nil else { throw EditFileError.changed }
        guard FileManager.default.fileExists(atPath: directory.path) else { throw EditFileError.missing }
        let files = try FileManager.default.contentsOfDirectory(at: directory, includingPropertiesForKeys: nil)
        var match: EditDocument?
        var fingerprint: Data?
        for url in files where url.pathExtension == "json" {
            try Task.checkCancellation()
            guard let candidate = try? read(url), candidate.original.size == original.size,
                  !FileManager.default.fileExists(atPath: candidate.path) else { continue }
            if fingerprint == nil { fingerprint = try digest(photo.url) }
            guard candidate.digest == fingerprint else { continue }
            guard match == nil else { throw EditFileError.ambiguous }
            match = candidate
        }
        guard let match else { throw EditFileError.missing }
        try persist(photo, state: match.restore(baseline, url: photo.url), baseline: baseline, fingerprint: match.digest)
    }
}
