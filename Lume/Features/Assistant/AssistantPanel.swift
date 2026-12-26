import SwiftUI
import LumeCore

struct AssistantPanel: View {
    let editor: Editor
    let store: EditorStore
    @Bindable var chat: Conversation
    @FocusState private var focused: Bool
    private var canSend: Bool {
        !store.dragging && !chat.busy && chat.proposal == nil &&
        !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Label(store.photo.name, systemImage: "photo").lineLimit(1).truncationMode(.middle)
                Spacer()
                if chat.busy {
                    ProgressView().controlSize(.small)
                    Text(chat.receiving ? "回答を確認中" : "調整を検討中")
                    Button("停止") { chat.stop() }
                }
                Button("閉じる", systemImage: "xmark") { editor.showAssistant = false }
                    .labelStyle(.iconOnly).buttonStyle(.plain)
            }.font(.callout)
            ScrollViewReader { proxy in
                ScrollView {
                    VStack(alignment: .leading, spacing: 8) {
                        if !editor.disclosed {
                            Text("送信すると、指示・縮小した現像画像・有効な補正値・必要に応じた明るさの集計を Codex 経由で OpenAI に送ります。原本やファイル名は送りません。")
                                .foregroundStyle(.secondary)
                        }
                        ForEach(chat.messages) { message in
                            Text(verbatim: message.text)
                                .textSelection(.enabled)
                                .padding(.horizontal, message.user ? 10 : 0)
                                .padding(.vertical, message.user ? 6 : 0)
                                .background {
                                    if message.user { RoundedRectangle(cornerRadius: 12).fill(.quaternary) }
                                }
                                .frame(maxWidth: .infinity, alignment: message.user ? .trailing : .leading)
                            if let layer = message.layer, layer == store.undoLayer {
                                Button("元に戻す") { focused = false; editor.history(redo: false) }.disabled(store.dragging)
                            }
                        }
                        if let reply = chat.proposal { conflict(reply) }
                        if let error = chat.error {
                            Text(error).foregroundStyle(.secondary)
                            Button("再試行") { editor.send(retry: true) }.disabled(store.dragging || chat.busy)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.defaultScrollAnchor(.bottom, for: .initialOffset)
                .onChange(of: chat.messages.count) { proxy.scrollTo("bottom") }
                .onChange(of: chat.error) { proxy.scrollTo("bottom") }
                .onChange(of: chat.proposal != nil) { proxy.scrollTo("bottom") }
            }
            HStack(alignment: .bottom) {
                TextField("写真の調整を依頼…", text: $chat.draft, axis: .vertical)
                    .lineLimit(1...3).textFieldStyle(.plain).focused($focused)
                    .onKeyPress(.return, phases: .down) { event in
                        if let text = NSApp.keyWindow?.firstResponder as? NSTextView, text.hasMarkedText() {
                            return .ignored
                        }
                        if event.modifiers.contains(.shift) {
                            (NSApp.keyWindow?.firstResponder as? NSTextView)?.insertNewlineIgnoringFieldEditor(nil)
                        } else if canSend { editor.send() }
                        return .handled
                    }
                    .onSubmit { if canSend { editor.send() } }
                    .onExitCommand { focused = false }
                    .onChange(of: focused) { _, value in editor.inputActive = value }
                    .onDisappear { editor.inputActive = false }
                    .padding(.vertical, 4)
                Button("送信", systemImage: "arrow.up") { editor.send() }
                    .labelStyle(.iconOnly).buttonStyle(.borderedProminent).buttonBorderShape(.circle)
                    .disabled(!canSend).help("送信（Return）・改行（⇧Return）")
            }
            .padding(8).padding(.leading, 4)
            .background(.background, in: .rect(cornerRadius: 15))
            .overlay(RoundedRectangle(cornerRadius: 15).stroke(focused ? AnyShapeStyle(.tint) : AnyShapeStyle(.separator)))
        }.padding(.horizontal, 16).padding(.bottom, 12)
    }

    @ViewBuilder private func conflict(_ reply: AssistantReply) -> some View {
        Text("送信後に編集されました").fontWeight(.medium)
        Text(verbatim: reply.message)
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading) {
                Text("現在の設定").foregroundStyle(.secondary)
                ForEach(Array(store.current.layers.enumerated()), id: \.element.id) { index, layer in
                    let values = Conversation.summary(layer.values, raw: store.current.isRaw)
                    Text("\(index + 1)　\(layer.enabled ? (values.isEmpty ? "補正なし" : values) : "無効")")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading) {
                Text("追加の提案").foregroundStyle(.secondary)
                Text(Conversation.summary(reply.changes, raw: store.current.isRaw))
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack {
            Button("適用") { chat.apply(reply, editor: editor, store: store) }.disabled(store.dragging)
            Button("見送る") {
                chat.proposal = nil
                chat.messages.append(.init(text: "提案を見送りました。"))
            }
        }
    }
}
