import SwiftUI
import LURICore

@Observable @MainActor
final class CropSession {
    let photo: FileID
    let revision: Int
    let previousInspector: Bool
    let original: CropRect?
    var rect: CropRect
    var preset = "自由"
    var swapped = false
    static let presets = ["自由", "原本", "1:1", "3:2", "4:3", "4:5", "16:9"]

    init(store: EditorStore, size: CGSize, inspector: Bool) {
        photo = store.photo.id
        revision = store.current.revision
        original = store.current.crop
        rect = original ?? CropRect(source: size)
        previousInspector = inspector
    }

    var ratio: CGFloat? {
        if preset == "自由" { return nil }
        let parts = preset.split(separator: ":").compactMap { Double($0) }
        let value = parts.count == 2 ? CGFloat(parts[0] / parts[1]) : rect.source.width / rect.source.height
        return swapped ? 1 / value : value
    }

    func choose(_ value: String) {
        preset = value
        swapped = false
        if let ratio { rect = rect.fitting(ratio) }
    }

    func swap() {
        swapped.toggle()
        rect = rect.swappingAxes()
    }

    func reset() {
        choose("自由")
        rect = CropRect(source: rect.source)
    }
}

extension Editor {
    var canCrop: Bool {
        store?.dragging == false && maskSession == nil && crop == nil && !inputActive && chat?.busy != true && fullPreview != nil
    }

    func beginCrop() {
        guard canCrop, let store, let frame else { return }
        comparison.temporary = false
        crop = CropSession(store: store, size: frame.metadata.size, inspector: inspector)
        inspector = true
    }

    func cancelCrop() {
        guard let crop else { return }
        inspector = crop.previousInspector
        self.crop = nil
    }

    func applyCrop() {
        guard let crop, let store, store.photo.id == crop.photo, store.current.revision == crop.revision,
              crop.rect.valid, crop.rect.source == frame?.metadata.size else { cancelCrop(); return }
        cancelCrop()
        comparison = ComparisonState()
        fit()
        edit(.setCrop(crop.rect.selection))
    }

    func resolveCrop() -> Bool {
        guard let crop else { return true }
        guard crop.rect.selection != crop.original else { cancelCrop(); return true }
        let alert = NSAlert()
        alert.messageText = "トリミングを適用しますか？"
        alert.addButton(withTitle: "適用")
        alert.addButton(withTitle: "変更を破棄")
        alert.addButton(withTitle: "キャンセル").keyEquivalent = "\u{1b}"
        switch alert.runModal() {
        case .alertFirstButtonReturn: applyCrop()
        case .alertSecondButtonReturn: cancelCrop()
        default: return false
        }
        return true
    }
}
