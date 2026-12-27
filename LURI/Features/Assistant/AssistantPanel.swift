import SwiftUI
import LURICore

struct AssistantPanel: View {
    let editor: Editor
    let store: EditorStore
    @Bindable var chat: Conversation
    @FocusState private var focused: Bool
    @ViewState private var confirmClear = false
    @ViewState private var pickingReference = false
    private var canSend: Bool {
        !store.dragging && !chat.busy && chat.proposal == nil &&
        (chat.reference != nil || !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
    }

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Label(store.photo.name, systemImage: "photo").lineLimit(1).truncationMode(.middle)
                Spacer()
                if chat.busy {
                    ProgressView().controlSize(.small)
                    Text(chat.agentProgress ?? (chat.receiving ? "回答を確認中" : "調整を検討中")).monospacedDigit()
                    Button("停止") { chat.stop() }
                }
                if !chat.messages.isEmpty {
                    Button("会話履歴を削除", systemImage: "trash") { confirmClear = true }
                        .labelStyle(.iconOnly).buttonStyle(IconButtonStyle()).disabled(chat.busy)
                        .help("この写真の会話履歴を削除")
                        .alert("この写真の会話履歴を削除しますか？", isPresented: $confirmClear) {
                            Button("キャンセル", role: .cancel) {}
                            Button("削除", role: .destructive) { chat.clearHistory() }
                        } message: {
                            Text("「\(store.photo.name)」の会話は元に戻せません。写真と現像設定は残ります。")
                        }
                }
                Button("閉じる", systemImage: "xmark") {
                    withAnimation(.snappy(duration: 0.25)) {
                        editor.showAssistant = false
                    }
                }
                    .labelStyle(.iconOnly).buttonStyle(IconButtonStyle())
            }.font(.callout)
            if let error = chat.storageError {
                HStack {
                    Text(error).font(.callout).foregroundStyle(.secondary)
                    if chat.canRetrySave { Button("保存を再試行", action: chat.savePending) }
                }
            }
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 8) {
                        ForEach(chat.messages) { message in
                            if let reference = message.reference {
                                Button {
                                    chat.reference = reference
                                } label: {
                                    ReferenceThumbnail(reference: reference, size: 88)
                                }
                                .buttonStyle(.plain).disabled(chat.busy)
                                .accessibilityLabel("この参考画像を再利用")
                                .help("この参考画像を再利用")
                                .frame(maxWidth: .infinity, alignment: .trailing)
                            }
                            Text(verbatim: message.text)
                                .textSelection(.enabled)
                                .padding(.horizontal, message.role == .user ? 10 : 0)
                                .padding(.vertical, message.role == .user ? 6 : 0)
                                .background {
                                    if message.role == .user { RoundedRectangle(cornerRadius: 12).fill(.quaternary) }
                                }
                                .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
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
            if !editor.disclosed {
                Text("送信時に指示・縮小画像・添付した参考画像・有効な補正値・必要な明るさの集計を Codex 経由で OpenAI に送ります。新しいスレッドには直近3往復まで添えます。自動現像は最大\(editor.agentLimit)回送信して結果を適用します。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            HStack(alignment: .bottom) {
                Button("参考画像・リンクを追加", systemImage: "paperclip") {
                    focused = false
                    pickingReference = true
                }
                .buttonStyle(IconButtonStyle()).labelStyle(.iconOnly).disabled(chat.busy)
                .help("参考画像・リンクを追加")
                .sheet(isPresented: $pickingReference) { ReferencePicker(chat: chat) }
                if let reference = chat.reference {
                    ReferenceThumbnail(reference: reference, size: 38)
                    Button("参考画像を外す", systemImage: "xmark.circle.fill") { chat.reference = nil }
                        .buttonStyle(.plain).labelStyle(.iconOnly).help("参考画像を外す")
                }
                TextField(chat.reference == nil ? "写真の調整を依頼…" : "参考画像に近づける…", text: $chat.draft, axis: .vertical)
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
                Button("自動現像", systemImage: "wand.and.stars") {
                    focused = false
                    editor.send(automatic: true)
                }
                .buttonStyle(.bordered).controlSize(.small)
                .disabled(store.dragging || chat.busy || chat.proposal != nil)
                .help("入力した希望に合わせて最大\(editor.agentLimit)回、縮小画像を送って分析・再評価し、結果を適用します。空欄ならAIにおまかせ。")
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
            Button("見送る", action: chat.declineProposal)
        }
    }
}
