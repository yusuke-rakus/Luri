import SwiftUI
import LURICore

struct AssistantPanel: View {
    let editor: Editor
    let store: EditorStore
    @Bindable var chat: Conversation
    @FocusState private var focused: Bool
    @ViewState private var confirmClear = false
    @ViewState private var pickingReference = false
    @ViewState private var showAgentSteps = false
    private var canSend: Bool {
        editor.resolvedInference != nil && chat.ready && !store.dragging && !chat.busy && chat.proposal == nil &&
        !chat.draft.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
    }

    private var modelIssue: String? {
        if let error = editor.modelError { return error }
        guard !editor.models.isEmpty, editor.resolvedInference == nil else { return nil }
        if editor.inference.selectedModel(in: editor.models) == nil {
            return "選択したモデルは利用できません。選び直してください。"
        }
        return "このモデルでは選択した推論強度を利用できません。選び直してください。"
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        VStack(spacing: 8) {
            HStack {
                Label(store.photo.name, systemImage: "photo").lineLimit(1).truncationMode(.middle)
                Spacer()
                if !chat.ready { ProgressView().controlSize(.small) }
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
                        if !chat.agentSteps.isEmpty {
                            Button {
                                showAgentSteps.toggle()
                            } label: {
                                Label("自動現像の経過", systemImage: showAgentSteps ? "chevron.down" : "chevron.right")
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            .accessibilityValue(showAgentSteps ? "展開済み" : "折りたたみ済み")
                            .id("agent-steps")
                            if showAgentSteps {
                                VStack(alignment: .leading, spacing: 8) {
                                    ForEach(chat.agentSteps) { step in
                                        VStack(alignment: .leading, spacing: 4) {
                                            Text(step.id == 1 ? "初回分析" : "再評価 • \(step.id) 回目").font(.caption.bold())
                                            if !step.summary.isEmpty {
                                                Text(verbatim: step.summary).foregroundStyle(.secondary)
                                                    .accessibilityIdentifier("assistant-summary-\(step.id)")
                                            }
                                            if !step.reason.isEmpty {
                                                Text(verbatim: step.reason)
                                                    .accessibilityIdentifier("assistant-reason-\(step.id)")
                                            }
                                            if !step.next.isEmpty { Text(verbatim: step.next).foregroundStyle(.secondary) }
                                        }
                                    }
                                }
                                .padding(.top, 4)
                                .textSelection(.enabled)
                            }
                        }
                        if let reply = chat.proposal { conflict(reply) }
                        if let error = chat.error {
                            Text(error).foregroundStyle(.secondary)
                            Button("再試行") { editor.send(retry: true) }.disabled(editor.resolvedInference == nil || !chat.ready || store.dragging || chat.busy)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.defaultScrollAnchor(.bottom, for: .initialOffset)
                .onChange(of: chat.messages.count) { proxy.scrollTo("bottom") }
                .onChange(of: chat.agentSteps.count) { proxy.scrollTo("bottom") }
                .onChange(of: showAgentSteps) { _, expanded in
                    if expanded { proxy.scrollTo("agent-steps", anchor: .top) }
                }
                .onChange(of: chat.error) { proxy.scrollTo("bottom") }
                .onChange(of: chat.proposal != nil) { proxy.scrollTo("bottom") }
            }
            if !editor.disclosed {
                Text("送信時に指示・縮小画像・添付した参考画像・有効な補正値・マスクとクロップの設定・必要な明るさの集計を Codex 経由で OpenAI に送ります。新しいスレッドには直近3往復まで添えます。自動現像の分析と再評価は合計最大\(editor.agentLimit)回です。Codex が採用した試作を適用します。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let modelIssue {
                Text(modelIssue).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            composer
        }.padding(.horizontal, 16).padding(.bottom, 12)
        .task { await chat.restore() }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(chat.reference == nil ? "写真の調整を依頼…" : "参考画像に近づける…", text: $chat.draft, axis: .vertical)
                .accessibilityIdentifier("assistant-instruction")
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
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 4)
                .padding(.vertical, 4)

            HStack(spacing: 6) {
                Button("参考画像・リンクを追加", systemImage: "plus") {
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
                ModelControls(editor: editor)
                Button("送信", systemImage: "arrow.up") { editor.send() }
                    .labelStyle(.iconOnly).buttonStyle(.borderedProminent).buttonBorderShape(.circle)
                    .disabled(!canSend).help("送信して自動現像（Return）・改行（⇧Return）")
            }
        }
        .padding(8)
        .background(.background, in: .rect(cornerRadius: 15))
        .overlay(RoundedRectangle(cornerRadius: 15).stroke(.separator))
    }

    @ViewBuilder private func conflict(_ reply: AssistantReply) -> some View {
        Text("送信後に編集されました").fontWeight(.medium)
        HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading) {
                Text("現在の設定").foregroundStyle(.secondary)
                ForEach(Array(store.current.layers.enumerated()), id: \.element.id) { index, layer in
                    let values = Conversation.summary(layer.values, curves: layer.curves, style: layer.style, raw: store.current.isRaw)
                    Text("\(index + 1)　\(layer.enabled ? (values.isEmpty ? "補正なし" : values) : "無効")")
                }
            }.frame(maxWidth: .infinity, alignment: .leading)
            VStack(alignment: .leading) {
                Text("追加の提案").foregroundStyle(.secondary)
                Text(Conversation.summary(reply.changes, curves: reply.curves, style: reply.style, raw: store.current.isRaw))
            }.frame(maxWidth: .infinity, alignment: .leading)
        }
        HStack {
            Button("適用") { chat.apply(reply, editor: editor, store: store) }.disabled(editor.resolvedInference == nil || !chat.ready || store.dragging)
            Button("見送る", action: chat.declineProposal).disabled(!chat.ready)
        }
    }
}

private struct ModelControls: View {
    @Bindable var editor: Editor
    @ViewState private var showingOptions = false
    @ViewState private var choosingModel = false
    @ViewState private var contentHeight: CGFloat = 72
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var model: AssistantModel? {
        editor.inference.selectedModel(in: editor.models)
    }

    private var effortTitle: String {
        if editor.resolvedInference == nil { return "利用不可" }
        if let effort = editor.inference.effort { return effort.capitalized }
        return model?.defaultEffort.capitalized ?? "—"
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        HStack(spacing: 6) {
            if editor.modelError != nil {
                Button("再読み込み") { Task { await editor.loadModels() } }
            } else if editor.models.isEmpty {
                ProgressView()
                Text("モデルを確認中…").foregroundStyle(.secondary)
            } else {
                Button {
                    choosingModel = model == nil
                    contentHeight = targetHeight
                    showingOptions.toggle()
                } label: {
                    HStack(spacing: 6) {
                        Text(model?.name ?? editor.inference.model ?? "モデル")
                            .fontWeight(.medium).truncationMode(.middle)
                        Text("·").foregroundStyle(.tertiary)
                        // Keep the popover anchor stable as the slider changes the label.
                        ZStack(alignment: .leading) {
                            ForEach(model?.efforts ?? [], id: \.self) { effort in
                                Text(effort.capitalized).hidden()
                            }
                            Text(effortTitle)
                        }
                        .foregroundStyle(.secondary)
                        Image(systemName: "chevron.down").font(.caption2).foregroundStyle(.secondary)
                    }
                    .lineLimit(1).padding(.horizontal, 4).padding(.vertical, 3)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .help("モデルと推論強度を選択")
                .accessibilityLabel("モデルと推論強度")
                .accessibilityValue("\(model?.name ?? "利用不可")、\(effortTitle)")
                .popover(isPresented: $showingOptions, arrowEdge: .top) {
                    options
                }
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        .font(.callout).controlSize(.small)
        .onAppear { Task { await editor.loadModels() } }
    }

    private var targetHeight: CGFloat {
        choosingModel ? min(302, 70 + CGFloat(editor.models.count) * 29) : 72
    }

    // The native popover measures its content's layout size. Give it each
    // intermediate height so the window resizes along with the content.
    private func resizePopover(to target: CGFloat) async {
        let start = contentHeight
        guard !reduceMotion, start != target else {
            contentHeight = target
            return
        }
        let clock = ContinuousClock()
        let began = clock.now
        while !Task.isCancelled {
            let elapsed = began.duration(to: clock.now) / Duration.milliseconds(260)
            if elapsed >= 1 {
                contentHeight = target
                return
            }
            let progress = CGFloat(elapsed * elapsed * (3 - 2 * elapsed))
            contentHeight = start + (target - start) * progress
            do { try await Task.sleep(for: .milliseconds(8)) }
            catch { return }
        }
    }

    private var options: some View {
        ZStack {
            if choosingModel {
                modelList
                    .transition(.opacity.combined(with: .move(edge: .trailing)))
            } else {
                strengthControls
                    .transition(.opacity.combined(with: .move(edge: .leading)))
            }
        }
        .animation(reduceMotion ? nil : .easeInOut(duration: 0.2), value: choosingModel)
        .frame(width: 230, height: contentHeight)
        .clipped()
        .padding(12)
        .buttonStyle(.plain)
        .task(id: targetHeight) { await resizePopover(to: targetHeight) }
    }

    private var strengthControls: some View {
        VStack(spacing: 12) {
            VStack(spacing: 2) {
                Text(effortTitle)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.tint)
                Button {
                    choosingModel = true
                } label: {
                    HStack(spacing: 3) {
                        Text(model?.name ?? "モデルを選択").lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.system(size: 9))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 174)
                    .contentShape(Rectangle())
                }
                .help("モデルを選択")
            }
            .frame(maxWidth: .infinity)
            .overlay(alignment: .topTrailing) {
                if editor.inference.effort != nil {
                    Button("推論強度を自動に戻す", systemImage: "arrow.counterclockwise") {
                        editor.inference.effort = nil
                    }
                    .labelStyle(.iconOnly).foregroundStyle(.secondary)
                    .help("自動に戻す（\(model?.defaultEffort.capitalized ?? "—")）")
                }
            }
            if let model {
                EffortTrack(efforts: model.efforts, selection: $editor.inference.effort,
                            defaultEffort: model.defaultEffort)
            }
        }
    }

    private var modelList: some View {
        VStack(alignment: .leading, spacing: 4) {
            Text("モデルを選択").font(.callout).foregroundStyle(.secondary)
                .padding(.horizontal, 4)
            ScrollView {
                VStack(spacing: 0) {
                    modelRow(nil, title: "デフォルト")
                    ForEach(editor.models) { option in
                        modelRow(option.id, title: option.name)
                    }
                }
            }
            .scrollBounceBehavior(.basedOnSize)
        }
    }

    private func modelRow(_ id: String?, title: String) -> some View {
        let selected = editor.inference.model == id
        return Button {
            editor.inference.model = id
            choosingModel = false
        } label: {
            HStack {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).lineLimit(1)
                    if id == nil {
                        Text("おすすめのモデルセット").font(.caption).foregroundStyle(.secondary)
                    }
                }
                Spacer()
                if selected { Image(systemName: "checkmark").font(.callout) }
            }
            .padding(.horizontal, 4)
            .frame(height: id == nil ? 42 : 29)
            .contentShape(Rectangle())
            .controlHover()
        }
        .accessibilityAddTraits(selected ? .isSelected : [])
    }
}

private struct EffortTrack: View {
    let efforts: [String]
    @Binding var selection: String?
    let defaultEffort: String
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var index: Int? { efforts.firstIndex(of: selection ?? defaultEffort) }

    private func select(_ position: Int) {
        guard !efforts.isEmpty else { return }
        let value = efforts[min(max(0, position), efforts.count - 1)]
        if selection != value { selection = value }
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        if !efforts.isEmpty {
            GeometryReader { geometry in
                let radius: CGFloat = 13
                let spacing = (geometry.size.width - 2 * radius) / CGFloat(max(1, efforts.count - 1))
                let center = radius + CGFloat(index ?? 0) * spacing
                ZStack(alignment: .leading) {
                    Capsule().fill(.primary.opacity(0.09))
                    if index != nil {
                        Capsule().fill(.tint).frame(width: center + radius)
                    }
                    ForEach(efforts.indices, id: \.self) { stop in
                        Circle()
                            .fill(stop < (index ?? 0) ? Color.white.opacity(0.5) : Color.primary.opacity(0.2))
                            .frame(width: 4, height: 4)
                            .offset(x: radius - 2 + CGFloat(stop) * spacing)
                    }
                    if index != nil {
                        Circle().fill(.white).frame(width: 26, height: 26)
                            .shadow(color: .black.opacity(0.14), radius: 1.5, y: 1)
                            .offset(x: center - radius)
                    }
                }
                .frame(height: 24)
                .animation(reduceMotion ? nil : .smooth(duration: 0.14), value: index)
                .contentShape(Rectangle())
                .gesture(DragGesture(minimumDistance: 0).onChanged { gesture in
                    guard spacing > 0 else { return }
                    select(Int(((gesture.location.x - radius) / spacing).rounded()))
                })
            }
            .frame(height: 26)
            .focusable().focusEffectDisabled()
            .onKeyPress(.leftArrow) { select((index ?? efforts.count) - 1); return .handled }
            .onKeyPress(.rightArrow) { select((index ?? -1) + 1); return .handled }
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("推論強度")
            .accessibilityValue((selection ?? defaultEffort).capitalized)
            .accessibilityAdjustableAction { direction in
                switch direction {
                case .increment: select((index ?? -1) + 1)
                case .decrement: select((index ?? efforts.count) - 1)
                @unknown default: break
                }
            }
        }
    }
}
