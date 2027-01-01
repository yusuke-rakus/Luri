import Foundation

package enum Adjustment: String, CaseIterable, Sendable {
    case exposure = "露出", contrast = "コントラスト", highlights = "ハイライト"
    case shadows = "シャドウ", whites = "白レベル", blacks = "黒レベル"
    case temperature = "色温度", tint = "色かぶり補正", saturation = "彩度", vibrance = "自然な彩度"

    case midtones = "中間調"
    case gamma = "ガンマ"
    case hue = "全体の色相"
    case castRemoval = "色かぶり除去"
    case texture = "テクスチャ"
    case clarity = "明瞭度"
    case dehaze = "かすみの除去"
    case structure = "ストラクチャ"
    case softness = "ソフトネス"
    case redHue = "レッド・色相"
    case redSaturation = "レッド・彩度"
    case redLightness = "レッド・輝度"
    case orangeHue = "オレンジ・色相"
    case orangeSaturation = "オレンジ・彩度"
    case orangeLightness = "オレンジ・輝度"
    case yellowHue = "イエロー・色相"
    case yellowSaturation = "イエロー・彩度"
    case yellowLightness = "イエロー・輝度"
    case greenHue = "グリーン・色相"
    case greenSaturation = "グリーン・彩度"
    case greenLightness = "グリーン・輝度"
    case aquaHue = "アクア・色相"
    case aquaSaturation = "アクア・彩度"
    case aquaLightness = "アクア・輝度"
    case blueHue = "ブルー・色相"
    case blueSaturation = "ブルー・彩度"
    case blueLightness = "ブルー・輝度"
    case purpleHue = "パープル・色相"
    case purpleSaturation = "パープル・彩度"
    case purpleLightness = "パープル・輝度"
    case magentaHue = "マゼンタ・色相"
    case magentaSaturation = "マゼンタ・彩度"
    case magentaLightness = "マゼンタ・輝度"
    case curveHighlights = "カーブ・ハイライト"
    case curveLights = "カーブ・ライト"
    case curveDarks = "カーブ・ダーク"
    case curveShadows = "カーブ・シャドウ"

    case shadowHue = "グレーディング・シャドウ・色相"
    case shadowSaturation = "グレーディング・シャドウ・彩度"
    case shadowLuminance = "グレーディング・シャドウ・輝度"
    case midHue = "グレーディング・中間調・色相"
    case midSaturation = "グレーディング・中間調・彩度"
    case midLuminance = "グレーディング・中間調・輝度"
    case highlightHue = "グレーディング・ハイライト・色相"
    case highlightSaturation = "グレーディング・ハイライト・彩度"
    case highlightLuminance = "グレーディング・ハイライト・輝度"
    case globalToneHue = "グレーディング・全体・色相"
    case globalToneSaturation = "グレーディング・全体・彩度"
    case globalToneLuminance = "グレーディング・全体・輝度"
    case gradeBlend = "グレーディング・ブレンド"
    case gradeBalance = "グレーディング・バランス"
    case vignetteAmount = "ビネット・適用量"
    case vignetteMidpoint = "ビネット・中点"
    case vignetteRoundness = "ビネット・丸み"
    case vignetteFeather = "ビネット・ぼかし"
    case vignetteProtection = "ビネット・ハイライト保護"
    case vignetteX = "ビネット・中心X"
    case vignetteY = "ビネット・中心Y"
    case grain = "フィルム・粒子量"
    case grainSize = "フィルム・粒子サイズ"
    case roughness = "フィルム・粗さ"
    case fade = "フィルム・フェード"
    case halation = "フィルム・ハレーション"
    case bloom = "フィルム・ブルーム"

    case sharpAmount = "シャープネス・適用量"
    case sharpRadius = "シャープネス・半径"
    case sharpDetail = "シャープネス・ディテール"
    case sharpMask = "シャープネス・輪郭のマスキング"
    case fineDetail = "シャープネス・微細ディテール"
    case mediumDetail = "シャープネス・中程度のディテール"
    case largeDetail = "シャープネス・大きなディテール"
    case lumaNoise = "ノイズ除去・輝度ノイズ"
    case lumaDetail = "ノイズ除去・輝度ディテール"
    case lumaContrast = "ノイズ除去・輝度コントラスト"
    case colorNoise = "ノイズ除去・カラーノイズ"
    case colorDetail = "ノイズ除去・カラーディテール"
    case smoothness = "ノイズ除去・滑らかさ"
    case distortion = "レンズ補正・歪曲補正"
    case falloff = "レンズ補正・周辺光量補正"
    case aberration = "レンズ補正・色収差補正"
    case purpleFringe = "レンズ補正・パープルフリンジ除去"
    case greenFringe = "レンズ補正・グリーンフリンジ除去"
    case lensProfile = "レンズ補正・レンズプロファイル"

    case monoMode = "モノクロ・モノクロ変換"
    case monoRed = "モノクロ・レッド輝度"
    case monoOrange = "モノクロ・オレンジ輝度"
    case monoYellow = "モノクロ・イエロー輝度"
    case monoGreen = "モノクロ・グリーン輝度"
    case monoAqua = "モノクロ・アクア輝度"
    case monoBlue = "モノクロ・ブルー輝度"
    case monoPurple = "モノクロ・パープル輝度"
    case monoMagenta = "モノクロ・マゼンタ輝度"
    case monoHue = "モノクロ・色調"
    case monoStrength = "モノクロ・色調の強さ"
    case shadowCast = "キャリブレーション・シャドウの色かぶり"
    case redAngle = "キャリブレーション・レッド原色の色相"
    case redChroma = "キャリブレーション・レッド原色の彩度"
    case greenAngle = "キャリブレーション・グリーン原色の色相"
    case greenChroma = "キャリブレーション・グリーン原色の彩度"
    case blueAngle = "キャリブレーション・ブルー原色の色相"
    case blueChroma = "キャリブレーション・ブルー原色の彩度"
    case glowAmount = "グロー・グロー量"
    case glowRadius = "グロー・半径"
    case glowThreshold = "グロー・しきい値"
    case glowSoftness = "グロー・柔らかさ"
    case glowWarmth = "グロー・暖かさ"
    case orton = "グロー・オートン効果"
    case lut = "ルック・LUT選択"
    case lutAmount = "ルック・適用量"
    case lookContrast = "ルック・コントラスト"
    case lookSaturation = "ルック・彩度"
    case vertical = "ジオメトリ・垂直方向"
    case horizontal = "ジオメトリ・水平方向"
    case rotation = "ジオメトリ・回転"
    case aspect = "ジオメトリ・アスペクト"
    case scale = "ジオメトリ・拡大・縮小"
    case offsetX = "ジオメトリ・Xオフセット"
    case offsetY = "ジオメトリ・Yオフセット"

    case golden = "風景・ゴールデンアワー"
    case foliage = "風景・緑の強調"
    case foliageHue = "風景・緑の色相"
    case skyBoost = "風景・空の強調"
    case clouds = "風景・雲の強調"
    case distant = "風景・遠景の明瞭度"
    case water = "風景・水面の強調"
    case skinSmooth = "ポートレート・肌の滑らかさ"
    case skinLight = "ポートレート・肌の明るさ"
    case skinRed = "ポートレート・肌の赤み"
    case skinWarm = "ポートレート・肌の色温度"
    case shine = "ポートレート・テカリ除去"
    case faceLight = "ポートレート・顔の明るさ"
    case eyeClarity = "ポートレート・目の明瞭度"
    case sclera = "ポートレート・白目の明るさ"
    case teeth = "ポートレート・歯のホワイトニング"
    case backgroundBlur = "ポートレート・背景ぼかし"
    case nearLight = "リライト・前景の明るさ"
    case nearWarm = "リライト・前景の色温度"
    case farLight = "リライト・背景の明るさ"
    case farWarm = "リライト・背景の色温度"
    case splitDepth = "リライト・奥行き"
    case boundary = "リライト・境界の柔らかさ"
    case fog = "大気・光の演出・霧"
    case mist = "大気・光の演出・もや"
    case airDepth = "大気・光の演出・奥行き"
    case rays = "大気・光の演出・光芒"
    case sunX = "大気・光の演出・光源位置X"
    case sunY = "大気・光の演出・光源位置Y"
    case rayLength = "大気・光の演出・光線の長さ"
    case rayCount = "大気・光の演出・光線の本数"
    case sunWarm = "大気・光の演出・光の暖かさ"

    package static let landscape: [Self] = [.golden, .foliage, .foliageHue, .skyBoost, .clouds, .distant, .water]
    package static let portrait: [Self] = [.skinSmooth, .skinLight, .skinRed, .skinWarm, .shine, .faceLight, .eyeClarity, .sclera, .teeth, .backgroundBlur]
    package static let relight: [Self] = [.nearLight, .nearWarm, .farLight, .farWarm, .splitDepth, .boundary]
    package static let atmosphere: [Self] = [.fog, .mist, .airDepth, .rays, .sunX, .sunY, .rayLength, .rayCount, .sunWarm]
    static let sceneControls = Set(landscape + portrait + relight + atmosphere)

    package static let mono: [Self] = [.monoMode, .monoRed, .monoOrange, .monoYellow, .monoGreen, .monoAqua, .monoBlue, .monoPurple, .monoMagenta, .monoHue, .monoStrength]
    package static let calibration: [Self] = [.shadowCast, .redAngle, .redChroma, .greenAngle, .greenChroma, .blueAngle, .blueChroma]
    package static let glow: [Self] = [.glowAmount, .glowRadius, .glowThreshold, .glowSoftness, .glowWarmth, .orton]
    package static let look: [Self] = [.lut, .lutAmount, .lookContrast, .lookSaturation]
    package static let geometry: [Self] = [.vertical, .horizontal, .rotation, .aspect, .scale, .offsetX, .offsetY]
    static let creative = Set(mono + calibration + glow + look + geometry)

    package static let sharpening: [Self] = [.sharpAmount, .sharpRadius, .sharpDetail, .sharpMask, .fineDetail, .mediumDetail, .largeDetail]
    package static let denoising: [Self] = [.lumaNoise, .lumaDetail, .lumaContrast, .colorNoise, .colorDetail, .smoothness]
    package static let lens: [Self] = [.distortion, .falloff, .aberration, .purpleFringe, .greenFringe, .lensProfile]
    static let opticsAndDetail = Set(sharpening + denoising + lens)

    package static let vignette: [Self] = [.vignetteAmount, .vignetteMidpoint, .vignetteRoundness,
        .vignetteFeather, .vignetteProtection, .vignetteX, .vignetteY]
    package static let film: [Self] = [.grain, .grainSize, .roughness, .fade, .halation, .bloom]
    static let finishing = Set(GradeZone.allCases.flatMap(\.keys) + [.gradeBlend, .gradeBalance] + vignette + film)

    var defaultValue: Double {
        switch self {
        case .splitDepth, .airDepth, .sunX: 50
        case .boundary, .sunY: 25
        case .rayLength: 60
        case .rayCount: 12
        case .scale, .lutAmount: 100
        case .glowRadius: 30
        case .glowThreshold: 60
        case .glowSoftness: 50
        case .gradeBlend, .vignetteMidpoint, .vignetteFeather, .vignetteX, .vignetteY, .roughness: 50
        case .grainSize, .sharpDetail: 25
        case .sharpRadius: 1
        case .lumaDetail, .colorDetail, .smoothness: 50
        default: 0
        }
    }

    package static let regions: [Self] = [.curveHighlights, .curveLights, .curveDarks, .curveShadows]
    private static let mixerLabels = Dictionary(uniqueKeysWithValues: MixerBand.allCases.flatMap { band in
        band.keys.map { ($0, band.rawValue) }
    })

    package var label: String {
        if let color = Self.mixerLabels[self] { return color }
        return self == .scale ? "拡大・縮小" : String(rawValue.split(separator: "・").last!)
    }

    package enum Unit: String, Sendable { case ev = "EV", relative = "", kelvin = "K", degrees = "°", percent = "%", pixels = "px", count = "本" }

    package func unit(raw: Bool) -> Unit {
        if self == .rayCount { return .count }
        if [.splitDepth, .boundary, .airDepth, .sunX, .sunY, .rayLength].contains(self) { return .percent }
        if [.foliageHue, .monoHue, .redAngle, .greenAngle, .blueAngle, .rotation].contains(self) { return .degrees }
        if [.scale, .offsetX, .offsetY, .lutAmount].contains(self) { return .percent }
        if self == .sharpRadius || self == .glowRadius { return .pixels }
        if self == .temperature && raw { return .kelvin }
        if self == .vignetteX || self == .vignetteY { return .percent }
        if GradeZone.allCases.contains(where: { $0.keys.first == self }) { return .degrees }
        if self == .hue || MixerBand.allCases.contains(where: { $0.keys.first == self }) { return .degrees }
        return self == .exposure ? .ev : .relative
    }

    var isOriginal: Bool {
        switch self {
        case .exposure, .contrast, .highlights, .shadows, .whites, .blacks, .temperature, .tint, .saturation, .vibrance: true
        default: false
        }
    }

    package func accepts(_ value: Double, unit: Unit, raw: Bool) -> Bool {
        self.unit(raw: raw) == unit && accepts(value, raw: raw)
    }

    func accepts(_ value: Double, raw: Bool) -> Bool {
        guard (self != .lensProfile || raw), value.isFinite,
              limits(raw: raw).contains(value) else { return false }
        if self == .rotation { return (value*10).rounded() == value*10 }
        return isOriginal || value.rounded() == value
    }

    package func limits(raw: Bool) -> ClosedRange<Double> {
        switch self {
        case .rayCount: 1...64
        case .rayLength: 1...100
        case .golden, .foliage, .skyBoost, .clouds, .distant, .water, .skinSmooth, .shine, .eyeClarity,
             .sclera, .teeth, .backgroundBlur, .splitDepth, .boundary, .fog, .mist, .airDepth, .rays, .sunX, .sunY: 0...100
        case .monoMode: 0...1
        case .lut: 0...3
        case .monoHue: 0...359
        case .monoStrength, .glowAmount, .glowThreshold, .glowSoftness, .orton, .lutAmount: 0...100
        case .glowRadius: 1...150
        case .rotation: -45...45
        case .scale: 25...200
        case .sharpRadius: 1...5
        case .lensProfile: -1...1
        case .sharpAmount, .sharpDetail, .sharpMask, .lumaNoise, .lumaDetail, .lumaContrast,
             .colorNoise, .colorDetail, .smoothness, .purpleFringe, .greenFringe: 0...100
        case .exposure: -5...5
        case .temperature where raw: 2000...50000
        case .hue: -180...180
        case .shadowHue, .midHue, .highlightHue, .globalToneHue: 0...359
        case .shadowSaturation, .midSaturation, .highlightSaturation, .globalToneSaturation,
             .gradeBlend, .vignetteMidpoint, .vignetteFeather, .vignetteProtection, .vignetteX, .vignetteY,
             .grain, .grainSize, .roughness, .fade, .halation, .bloom, .castRemoval, .softness: 0...100
        case _ where unit(raw: raw) == .degrees: -60...60
        case .tint: -150...150
        default: -100...100
        }
    }
}

package struct AdjustmentLayer: Identifiable, Equatable, Sendable {
    package enum Source: String, Codable, Sendable { case manual, ai }
    package let id: UUID
    package let source: Source

    package init(id: UUID = UUID(), source: Source = .manual, enabled: Bool = true, values: [Adjustment: Double] = [:],
                 curves: Curves = [:], style: LayerStyle = .init(), cube: ColorCube? = nil) {
        self.cube = cube
        self.id = id
        self.source = source
        self.enabled = enabled
        self.values = values
        self.curves = curves
        self.style = style
    }
    package var cube: ColorCube?
    package var style: LayerStyle
    package var curves: Curves
    var isActive: Bool { enabled && style.opacity > 0 && !isEmpty }

    func isValid(raw: Bool) -> Bool {
        style.valid && (values[.lut] == 3) == (cube != nil)
            && curves.values.allSatisfy { !$0.isEmpty && CurvePoint.valid($0) }
            && values.allSatisfy { $0.key.accepts($0.value, raw: raw) }
    }

    package var isEmpty: Bool { values.isEmpty && curves.isEmpty }
    package var enabled = true
    package var values: [Adjustment: Double] = [:]
}

package enum Edit: Sendable {
    case importCube(UUID, ColorCube)
    case style(UUID, LayerStyle), duplicate(UUID), paste(UUID, AdjustmentLayer)
    case wheel(UUID, GradeZone, hue: Double, saturation: Double)
    case setCrop(CropRect?)
    case addAI([Adjustment: Double], curves: Curves = [:], style: LayerStyle = .init())
    case curve(UUID, CurveChannel, [CurvePoint]), resetCurves(UUID)
    case add, delete(UUID), move(UUID, Int), toggle(UUID)
    case set(UUID, Adjustment, Double, Adjustment.Unit)
    case reset(UUID, Adjustment?)
    case resetCategory(UUID, [Adjustment])
}

package struct Development: Equatable, Sendable {
    package let initialKelvin: Double?
    package var layers: [AdjustmentLayer]
    package var crop: CropRect? = nil
    package var revision = 0

    package var isRaw: Bool { initialKelvin != nil }
    // Only enabled corrections in application order can change the pixels of one source.
    package func hasSameRendering(as other: Development) -> Bool {
        guard crop == other.crop, initialKelvin == other.initialKelvin else { return false }
        func corrections(_ layers: [AdjustmentLayer]) -> some Sequence<AdjustmentLayer> {
            layers.lazy.filter(\.isActive)
        }
        return corrections(layers).elementsEqual(corrections(other.layers)) {
            $0.cube == $1.cube && $0.values == $1.values && $0.curves == $1.curves && $0.style == $1.style
        }
    }

    func aiLayer(id: UUID = UUID(), values: [Adjustment: Double], curves: Curves, style: LayerStyle) -> AdjustmentLayer? {
        let cube = values[.lut] == 3 ? availableCube : nil
        let layer = AdjustmentLayer(id: id, source: .ai, values: values, curves: curves, style: style, cube: cube)
        return layer.isValid(raw: isRaw) ? layer : nil
    }

    package var availableCube: ColorCube? {
        layers.last { $0.enabled && $0.cube != nil }?.cube
    }

    package var adjusted: Bool { crop != nil || layers.contains(where: \.isActive) }

    package func value(_ key: Adjustment, at index: Int) -> Double {
        layers[index].values[key] ?? inheritedValue(key, at: index)
    }

    package func inheritedValue(_ key: Adjustment, at index: Int) -> Double {
        guard key == .temperature, let initialKelvin else { return key.defaultValue }
        for layer in layers[..<index].reversed() where layer.enabled && layer.style.global {
            if let value = layer.values[key] { return value }
        }
        return initialKelvin
    }
}

extension Dictionary where Key == Adjustment, Value == Double {
    func value(_ key: Adjustment) -> Double { self[key] ?? key.defaultValue }
    func fraction(_ key: Adjustment) -> Double { value(key) / 100 }
    func hasChanges(_ keys: Adjustment...) -> Bool {
        keys.contains { value($0) != $0.defaultValue }
    }
}
