import AppKit
import LURICore
import SwiftUI

@main
struct LURIApp: App {
    @NSApplicationDelegateAdaptor(TerminationDelegate.self) private var delegate
    @ViewState private var editor = Self.makeEditor()
    @ViewState private var appearance = Appearance()

    private static func makeEditor() -> Editor {
        let library = LibraryRepository()
        if Bundle.main.bundleIdentifier?.hasPrefix("com.yusukematsumoto.luri.uitest.") == true,
           ProcessInfo.processInfo.environment["LURI_UI_TEST_ASSISTANT"] == "1" {
            return Editor(assistant: UITestAssistant(), libraryRepository: library,
                          loadReference: UITestAssistant.loadReference)
        }
        return Editor(libraryRepository: library)
    }

    private func undo(redo: Bool) {
        if let text = NSApp.keyWindow?.firstResponder as? NSTextView {
            if redo { text.undoManager?.redo() } else { text.undoManager?.undo() }
        } else if !editor.inputActive {
            editor.history(redo: redo)
        }
    }

    var body: some Scene {
        Window("LURI", id: "editor") {
            EditorView(editor: editor)
                .background { BrowsingNavigationInput(editor: editor) }
                .onAppear {
                    delegate.editor = editor
                    #if DEBUG
                    HotReload.shared.start()
                    #endif
                }
                .environment(appearance)
                .theme(appearance)
                .onChange(of: appearance.mode, initial: true) { _, mode in
                    // Clear the AppKit override when returning to the system appearance.
                    NSApp.appearance = switch mode {
                    case .system: nil
                    case .light: NSAppearance(named: .aqua)
                    case .dark: NSAppearance(named: .darkAqua)
                    }
                }
        }
        .defaultSize(width: 1280, height: 800)
        .commands {
            CommandGroup(replacing: .appSettings) {
                Button("設定…") { editor.showSettings.toggle() }.keyboardShortcut(",")
            }
            CommandGroup(replacing: .newItem) {
                Button("開く…") { editor.open() }.keyboardShortcut("o")
            }
            CommandGroup(after: .newItem) {
                Button("原本を再指定…", action: editor.relink).disabled(editor.crop != nil)
                Button("書き出し…", action: editor.exportJPEG)
                    .keyboardShortcut("e", modifiers: [.command, .shift])
                    .disabled(!editor.canExport)
            }
            CommandGroup(replacing: .undoRedo) {
                Button("取り消す") { undo(redo: false) }.keyboardShortcut("z")
                    .disabled(
                        editor.crop != nil
                            || !editor.inputActive
                                && (editor.store?.canUndo != true || editor.store?.dragging == true)
                    )
                Button("やり直す") { undo(redo: true) }.keyboardShortcut(
                    "z", modifiers: [.command, .shift]
                )
                .disabled(
                    editor.crop != nil
                        || !editor.inputActive
                            && (editor.store?.canRedo != true || editor.store?.dragging == true)
                )
            }
            CommandMenu("移動") {
                Button("戻る", action: editor.goBack).keyboardShortcut("[")
                    .disabled(!editor.canGoBack)
                Button("進む", action: editor.goForward).keyboardShortcut("]")
                    .disabled(!editor.canGoForward)
            }
            CommandGroup(after: .toolbar) {
                if editor.crop != nil {
                    Button("トリミングを適用", action: editor.applyCrop).keyboardShortcut(
                        .return, modifiers: [])
                    Button("トリミングをキャンセル", action: editor.cancelCrop).keyboardShortcut(
                        .escape, modifiers: [])
                } else if editor.gridID != nil {
                    Button("1枚表示", action: editor.openTile)
                        .disabled(editor.library.selected == nil)
                } else {
                    Button("フォルダの一覧に戻る", action: editor.returnToGrid)
                        .keyboardShortcut(.escape, modifiers: [])
                        .disabled(editor.library.selected == nil || editor.inputActive)
                    Button("トリミング", action: editor.beginCrop)
                        .keyboardShortcut("r", modifiers: []).disabled(!editor.canCrop)
                    Button("全体表示") { editor.fit() }.keyboardShortcut("0")
                    Button("100% 表示") { editor.zoom(1) }.keyboardShortcut("1")
                    Button("拡大") { editor.step(1.25) }.keyboardShortcut("+")
                    if editor.store != nil && editor.maskSession == nil {
                        Button("編集前") { editor.comparison.toggle(.before) }
                        Button("分割比較") { editor.comparison.toggle(.split) }
                    }
                    Button("縮小") { editor.step(0.8) }.keyboardShortcut("-")
                }
            }
        }
    }
}

// The Command Line Tools SDK exposes both State forms but ships without SwiftUIMacros.
typealias ViewState<Value> = SwiftUI.State<Value>
