import SwiftUI
import LumeCore
import UniformTypeIdentifiers

extension Editor {
    var canExport: Bool { crop == nil && store != nil && exportTask == nil && !inputActive && store?.dragging == false }

    func exportJPEG() {
        guard canExport, let store else { return }
        let panel = NSSavePanel()
        panel.allowedContentTypes = [.jpeg]
        panel.canCreateDirectories = true
        panel.nameFieldStringValue = store.photo.url.deletingPathExtension().lastPathComponent + "-edited.jpg"
        panel.prompt = "書き出し"
        let quality = NSSlider(value: 90, minValue: 1, maxValue: 100, target: nil, action: nil)
        quality.widthAnchor.constraint(equalToConstant: 190).isActive = true
        quality.setAccessibilityLabel("JPEG 品質")
        let value = NSTextField(labelWithString: "90")
        value.widthAnchor.constraint(equalToConstant: 32).isActive = true
        let control = QualityControl(value)
        quality.target = control
        quality.action = #selector(QualityControl.changed(_:))
        let accessory = NSStackView(views: [NSTextField(labelWithString: "JPEG 品質"), quality, value])
        accessory.edgeInsets = NSEdgeInsets(top: 8, left: 12, bottom: 8, right: 12)
        accessory.setFrameSize(accessory.fittingSize)
        panel.accessoryView = accessory
        guard withExtendedLifetime(control, { panel.runModal() }) == .OK, let url = panel.url else { return }
        let job = JPEGExport(photo: store.photo, state: store.committed, destination: url,
                             quality: quality.integerValue, originals: Set(library.groups.flatMap { $0.photos.map(\.id) }))
        exported = nil
        exportTask = Task {
            defer { exportTask = nil }
            do {
                try await job.write()
                exported = url
            } catch is CancellationError {
            } catch { notice = error.localizedDescription }
        }
    }
}

@MainActor private final class QualityControl: NSObject {
    let label: NSTextField
    init(_ label: NSTextField) { self.label = label }
    @objc func changed(_ sender: NSSlider) { label.integerValue = sender.integerValue }
}
