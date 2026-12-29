import SwiftUI
import LURICore

@Observable @MainActor
final class SaveQueue {
    struct Pending {
        let photo: Photo
        let state: Development
        let baseline: RawBaseline?
    }

    let repository: EditRepository
    @ObservationIgnored private var latest: [FileID: Pending] = [:]
    private(set) var errors: [FileID: String] = [:]
    @ObservationIgnored private var tasks: [FileID: Task<Void, Never>] = [:]

    init(_ repository: EditRepository) { self.repository = repository }

    func enqueue(_ item: Pending) {
        let id = item.photo.id
        latest[id] = item
        guard tasks[id] == nil else { return }
        tasks[id] = Task {
            defer { tasks[id] = nil }
            while let next = latest.removeValue(forKey: id) {
                do {
                    try await repository.save(next.photo, state: next.state, baseline: next.baseline)
                    errors[id] = nil
                } catch {
                    // A newer commit supersedes both an old failure and its retry.
                    if latest[id] != nil { continue }
                    latest[id] = next
                    errors[id] = "\(next.photo.name) を保存できません。\(error.localizedDescription)"
                    break
                }
            }
        }
    }

    func retry() {
        for id in errors.keys {
            if let item = latest[id] { enqueue(item) }
        }
    }

    func flush() async {
        while let task = tasks.values.first { await task.value }
    }
}

@MainActor final class TerminationDelegate: NSObject, NSApplicationDelegate {
    private var pendingURLs: [URL] = []
    weak var editor: Editor? {
        didSet {
            guard let editor, !pendingURLs.isEmpty else { return }
            editor.add(pendingURLs)
            pendingURLs.removeAll()
        }
    }

    func applicationWillFinishLaunching(_ notification: Notification) {
        // Xcode runs the Swift package executable outside the .app bundle.
        guard Bundle.main.bundleURL.pathExtension != "app" else { return }
        NSApp.setActivationPolicy(.regular)
    }

    func applicationDidFinishLaunching(_ notification: Notification) {
        guard Bundle.main.bundleURL.pathExtension != "app" else { return }
        NSApp.activate()
    }

    func application(_ application: NSApplication, open urls: [URL]) {
        // Launch Services can deliver a batch before the editor window appears.
        if let editor { editor.add(urls) }
        else { pendingURLs.append(contentsOf: urls) }
    }

    func applicationShouldTerminate(_ sender: NSApplication) -> NSApplication.TerminateReply {
        guard let editor else { return .terminateNow }
        guard editor.resolveCrop() else { return .terminateCancel }
        editor.adjusting(false)
        editor.exportTask?.cancel()
        editor.chat?.stop()
        Task {
            await editor.restoration?.value
            await editor.assistant.shutdown()
            await editor.exportTask?.value
            while true {
                await editor.saves.flush()
                guard let message = editor.saves.errors.values.first else {
                    sender.reply(toApplicationShouldTerminate: true)
                    return
                }
                let alert = NSAlert()
                alert.messageText = "未保存の編集があります"
                alert.informativeText = message
                alert.addButton(withTitle: "再試行")
                alert.addButton(withTitle: "終了をキャンセル")
                alert.addButton(withTitle: "未保存分を破棄して終了")
                switch alert.runModal() {
                case .alertFirstButtonReturn: editor.saves.retry()
                case .alertThirdButtonReturn: sender.reply(toApplicationShouldTerminate: true); return
                default: sender.reply(toApplicationShouldTerminate: false); return
                }
            }
        }
        return .terminateLater
    }
}
