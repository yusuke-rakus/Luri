import Foundation
import CoreImage
import ImageIO
import UniformTypeIdentifiers

package protocol AssistantClient: Sendable {
    func models() async throws -> [AssistantModel]
    func send(_ request: AssistantRequest, conversation: UUID,
              progress: @escaping @Sendable (AssistantProgress) async -> Void) async throws -> AssistantReply
    func shutdown() async
}

package enum AssistantProgress: Sendable {
    case receiving
    case reasoningSummary(String)
}

package enum AssistantFailure: Error, LocalizedError {
    case reviewLimit, selection, version, isolation, login, unavailable, limit, timeout, invalid, image, connection

    package var errorDescription: String? {
        switch self {
        case .reviewLimit: "再評価の上限に達しました。確認済みの補正が採用されなかったため、編集は適用していません。"
        case .selection: "モデルか推論強度が利用できません。選び直してください。"
        case .version: "同梱の Codex App Server が見つかりません。AI 対応の LURI をビルドし直してください。"
        case .isolation: "Codex の隔離を確認できません。AI の利用を停止しました。"
        case .login: "利用できる Codex の ChatGPT ログインがありません。Codex 側でログインを確認してください。"
        case .unavailable: "画像に対応するモデルがありません。"
        case .limit: "Codex の利用上限に達しました。時間をおいてお試しください。"
        case .timeout: "Codex の応答がタイムアウトしました。"
        case .invalid: "補正内容を検証できなかったため適用しませんでした。"
        case .image: "送信用の画像を作成できませんでした。"
        case .connection: "Codex に接続できません。接続状況をご確認ください。"
        }
    }
}

package struct AssistantRequest: Sendable {
    let jpeg: Data
    let text: String
    let raw: Bool
    var context: [[String: String]] = []
    var reference: ReferenceImage?
    package var referenceCandidates: [ReferenceImage] = []
    package var inference = InferenceSettings()

    // Only complete exchanges. Do not forward status messages, layer IDs or timestamps.
    package static func recentContext(_ messages: [ChatMessage]) -> [[String: String]] {
        var pairs: [[String: String]] = []
        for i in messages.indices.reversed() where i > 0 && messages[i].role == .assistant {
            guard messages[i - 1].role == .user else { continue }
            pairs.append(["user": String(ReferenceLoader.withoutLinks(messages[i - 1].text, replacement: "[参考リンク]").prefix(1000)),
                          "assistant": String(ReferenceLoader.withoutLinks(messages[i].text, replacement: "[参考リンク]").prefix(1000))])
            if pairs.count == 3 { break }
        }
        return pairs.reversed()
    }

    func inputText(newThread: Bool) throws -> String {
        let includeContext = newThread && !context.isEmpty
        guard includeContext || !referenceCandidates.isEmpty else { return text }
        guard var payload = try JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any] else {
            throw AssistantFailure.invalid
        }
        if includeContext { payload["recentConversation"] = context }
        if !referenceCandidates.isEmpty { payload["referenceCandidates"] = Array(1...referenceCandidates.count) }
        return String(decoding: try JSONSerialization.data(withJSONObject: payload), as: UTF8.self)
    }

    // ImageIO adds a new EXIF block for pixel dimensions even for a metadata-free CGImage.
    // Remove APP1 segments before SOS, leaving ICC (APP2) and compressed pixels untouched.
    static func strippingAPP1(_ data: Data) throws -> Data {
        guard data.starts(with: [0xff, 0xd8]) else { throw AssistantFailure.image }
        var result = Data(data.prefix(2))
        var offset = 2
        while offset + 4 <= data.count {
            guard data[offset] == 0xff else { throw AssistantFailure.image }
            let marker = data[offset + 1]
            if marker == 0xda {
                result.append(data[offset...])
                return result
            }
            let length = Int(data[offset + 2]) * 256 + Int(data[offset + 3])
            let end = offset + 2 + length
            guard length >= 2, end <= data.count else { throw AssistantFailure.image }
            if marker != 0xe1 { result.append(data[offset..<end]) }
            offset = end
        }
        throw AssistantFailure.image
    }

    // Only pixels and the allowlisted values below cross the transport boundary.
    @concurrent
    package static func make(image: CIImage, state: Development, histogram: Histogram?,
                             instruction: String, context: [[String: String]] = [],
                             agent: DevelopmentAgent, reference: ReferenceImage? = nil) async throws -> Self {
        try Task.checkCancellation()
        let scale = min(1, 1536 / max(image.extent.width, image.extent.height))
        let resized = image.transformed(by: .init(scaleX: scale, y: scale), highQualityDownsample: true)
        let size = resized.extent.size
        let bounds = CGRect(origin: resized.extent.origin,
                            size: CGSize(width: max(1, size.width.rounded()), height: max(1, size.height.rounded())))
        let data = NSMutableData()
        guard let pixels = Imaging.context.createCGImage(resized, from: bounds, format: .RGBA8,
                                                          colorSpace: Imaging.sRGB, deferred: false),
              let writer = CGImageDestinationCreateWithData(data, UTType.jpeg.identifier as CFString, 1, nil)
        else { throw AssistantFailure.image }
        if QualityMetrics.enabled { print("LURI ai.image \(pixels.width)x\(pixels.height)") }
        CGImageDestinationAddImage(writer, pixels, [kCGImageDestinationLossyCompressionQuality: 0.88] as CFDictionary)
        guard CGImageDestinationFinalize(writer) else { throw AssistantFailure.image }
        try Task.checkCancellation()
        var specs: [[String: Any]] = Adjustment.allCases.filter { $0 != .lensProfile || agent.supportsProfile }.map { key in
            let range = key.limits(raw: state.isRaw)
            return ["name": key.rawValue, "default": key == .temperature ? state.initialKelvin ?? 0 : key.defaultValue,
                    "integerOnly": !key.isOriginal && key != .rotation, "min": range.lowerBound, "max": key == .lut && state.availableCube == nil ? 2 : range.upperBound,
                    "unit": key.unit(raw: state.isRaw).rawValue]
        }
        for channel in CurveChannel.allCases {
            specs.append(["name": channel.name, "unit": "%", "maxPoints": CurvePoint.limit,
                          "value": "整数の{x,y}配列。xは1〜99で昇順、yは0〜100。両端(0,0),(100,100)は自動"])
        }
        var maskSpec: [String: Any] = ["name": "マスク", "unit": "", "kinds": MaskKind.allCases.map(\.rawValue)]
        if let crop = state.crop {
            maskSpec["visibleXYWH"] = [Double(crop.x)/crop.source.width, Double(crop.y)/crop.source.height,
                                       crop.size.width/crop.source.width, crop.size.height/crop.source.height].map { $0 * 100 }
        }
        specs.append(maskSpec)
        specs.append(["name": "適用量", "min": 0, "max": 100, "default": 100, "unit": "%"])

        let layers = try state.layers.filter(\.enabled).map { layer in
            var entries: [String: Any] = [:]
            for (key, value) in layer.values { entries[key.rawValue] = value }
            for (channel, points) in layer.curves { entries[channel.name] = points.map { ["x": $0.x, "y": $0.y] } }
            if !layer.style.global {
                entries["マスク"] = try JSONSerialization.jsonObject(with: JSONEncoder().encode(layer.style.masks.map(MaskProposal.init)))
                entries["適用量"] = layer.style.opacity
            }
            return entries
        }
        var payload: [String: Any] = [
            "instruction": instruction, "layers": layers, "parameters": specs,
            "autoDevelop": ["pass": agent.pass, "limit": agent.limit]
        ]
        if reference != nil { payload["referenceImage"] = true }
        if let kelvin = state.initialKelvin { payload["initialKelvin"] = kelvin }
        if let h = histogram, !h.quick, h.count > 0 {
            payload["histogram"] = ["red": h.red, "green": h.green, "blue": h.blue,
                                    "blackPercent": 100 * Double(h.blacks) / Double(h.count),
                                    "whitePercent": 100 * Double(h.whites) / Double(h.count)] as [String: Any]
        }
        let json = try JSONSerialization.data(withJSONObject: payload)
        return Self(jpeg: try strippingAPP1(data as Data), text: String(decoding: json, as: UTF8.self), raw: state.isRaw, context: context, reference: reference)
    }
}

package struct AssistantReply: Sendable {
    package enum Kind: String, Sendable { case edit, accept, explanation, question, reference }
    package let kind: Kind
    package let message: String
    package let changes: [Adjustment: Double]

    package var style = LayerStyle()
    package var curves: Curves = [:]
    package var candidate: Int? = nil
    package var isEmpty: Bool { changes.isEmpty && curves.isEmpty }

    static var schema: [String: Any] {
        let point: [String: Any] = [
            "type": "object", "additionalProperties": false, "required": ["x", "y"],
            "properties": ["x": ["type": "integer"], "y": ["type": "integer"]]
        ]
        let names = Adjustment.allCases.map(\.rawValue) + CurveChannel.allCases.map(\.name) + ["マスク", "適用量"]
        let valueTypes: [[String: Any]] = [["type": "number"], ["type": "array", "items": point],
            MaskProposal.schema]
        let item: [String: Any] = [
            "type": "object", "additionalProperties": false, "required": ["name", "value", "unit"],
            "properties": ["name": ["type": "string", "enum": names],
                           "value": ["anyOf": valueTypes],
                           "unit": ["type": "string", "enum": ["", "EV", "K", "°", "%", "px", "本"]]]
        ]
        return ["type": "object", "additionalProperties": false, "required": ["kind", "message", "changes"],
                "properties": ["kind": ["type": "string", "enum": ["edit", "accept", "explanation", "question"]],
                               "message": ["type": "string"], "changes": ["type": "array", "items": item]]]
    }

    static func referenceSchema(count: Int) -> [String: Any] {
        ["type": "object", "additionalProperties": false, "required": ["kind", "message", "candidate"],
         "properties": ["kind": ["type": "string", "enum": ["reference", "question"]],
                        "message": ["type": "string"], "candidate": ["type": "integer", "enum": Array(0...count)]]]
    }

    static func parseReference(_ text: String, count: Int) throws -> Self {
        guard let object = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              object.count == 3, let name = object["kind"] as? String, let kind = Kind(rawValue: name),
              let message = object["message"] as? String, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let number = object["candidate"] as? NSNumber, CFGetTypeID(number) != CFBooleanGetTypeID(),
              let candidate = Int(exactly: number.doubleValue),
              (kind == .question && candidate == 0) || (kind == .reference && (1...count).contains(candidate))
        else { throw AssistantFailure.invalid }
        return Self(kind: kind, message: message, changes: [:], candidate: candidate == 0 ? nil : candidate)
    }

    static func parse(_ text: String, raw: Bool) throws -> Self {
        guard let obj = try? JSONSerialization.jsonObject(with: Data(text.utf8)) as? [String: Any],
              obj.count == 3, let type = obj["kind"] as? String, let kind = Kind(rawValue: type), kind != .reference,
              let message = obj["message"] as? String, !message.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty,
              let entries = obj["changes"] as? [[String: Any]], kind == .edit || entries.isEmpty
        else { throw AssistantFailure.invalid }
        var changes: [Adjustment: Double] = [:]
        var curves: Curves = [:]
        var style = LayerStyle()
        var seen = Set<String>()
        for entry in entries {
            guard entry.count == 3, let name = entry["name"] as? String, let unitName = entry["unit"] as? String
            else { throw AssistantFailure.invalid }
            guard name == "マスク" || seen.insert(name).inserted else { throw AssistantFailure.invalid }
            if name == "マスク" {
                guard unitName.isEmpty, style.masks.count < 64,
                      let object = entry["value"] as? [String: Any], object.count == 5,
                      let data = try? JSONSerialization.data(withJSONObject: object),
                      let mask = try? JSONDecoder().decode(MaskProposal.self, from: data)
                else { throw AssistantFailure.invalid }
                style.masks.append(try mask.validated())
                continue
            }
            if name == "適用量" {
                guard unitName == "%", let value = entry["value"] as? NSNumber,
                      CFGetTypeID(value) != CFBooleanGetTypeID(), (0...100).contains(value.doubleValue)
                else { throw AssistantFailure.invalid }
                style.opacity = value.doubleValue
                continue
            }
            if let channel = CurveChannel.allCases.first(where: { $0.name == name }) {
                guard curves[channel] == nil, unitName == "%", let rows = entry["value"] as? [[String: Any]],
                      !rows.isEmpty, rows.count <= CurvePoint.limit, rows.allSatisfy({ $0.count == 2 }),
                      let data = try? JSONSerialization.data(withJSONObject: rows),
                      let points = try? JSONDecoder().decode([CurvePoint].self, from: data),
                      CurvePoint.valid(points) else { throw AssistantFailure.invalid }
                curves[channel] = points
                continue
            }
            guard let key = Adjustment(rawValue: name), changes[key] == nil,
                  let unit = Adjustment.Unit(rawValue: unitName), let number = entry["value"] as? NSNumber,
                  CFGetTypeID(number) != CFBooleanGetTypeID(),
                  key.accepts(number.doubleValue, unit: unit, raw: raw) else { throw AssistantFailure.invalid }
            changes[key] = number.doubleValue
        }
        let values = changes.filter { $0.value != $0.key.defaultValue }
        guard kind != .edit || !values.isEmpty || !curves.isEmpty else { throw AssistantFailure.invalid }
        return Self(kind: kind, message: message, changes: values, style: style, curves: curves)
    }
}
