import SwiftUI
import LURICore

struct AssistantPanel: View {
    let editor: Editor
    let store: EditorStore
    @Bindable var chat: Conversation
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @FocusState private var focused: Bool
    @ViewState private var confirmClear = false
    @ViewState private var importingReference = false
    @ViewState private var referenceLoad: Task<Void, Never>?
    @ViewState private var referenceError: String?
    @ViewState private var referenceDropTargeted = false
    private var canSend: Bool {
        editor.resolvedInference != nil && chat.ready && !store.dragging && !chat.busy && chat.proposal == nil && referenceLoad == nil &&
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
                                .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
                            }
                            if let result = message.result {
                                HStack(alignment: .top, spacing: 10) {
                                    VStack(alignment: .leading, spacing: 4) {
                                        Text(result.state.rawValue).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                                            .accessibilityIdentifier("assistant-result")
                                        Text(verbatim: message.text).textSelection(.enabled)
                                    }
                                    if let image = chat.referenceImage(result.reference) {
                                        ReferenceThumbnail(reference: image, size: 52)
                                    }
                                }
                            } else {
                                Text(verbatim: message.text)
                                    .textSelection(.enabled)
                                    .padding(.horizontal, message.role == .user ? 10 : 0)
                                    .padding(.vertical, message.role == .user ? 6 : 0)
                                    .background {
                                        if message.role == .user { RoundedRectangle(cornerRadius: 12).fill(.quaternary) }
                                    }
                                    .frame(maxWidth: .infinity, alignment: message.role == .user ? .trailing : .leading)
                            }
                            if let activity = chat.agentActivities[message.id] {
                                let anchor = "agent-\(message.id)"
                                AgentProgressRow(activity: activity) {
                                    proxy.scrollTo(anchor, anchor: .top)
                                }
                                .id(anchor)
                            }
                        }
                        if let reply = chat.proposal { conflict(reply) }
                        if let error = chat.error {
                            if chat.messages.last?.text != error { Text(error).foregroundStyle(.secondary) }
                            Button("再試行") { editor.send(retry: true) }
                                .disabled(editor.resolvedInference == nil || !chat.ready || store.dragging || chat.busy || referenceLoad != nil)
                        }
                        if let followUp = chat.followUp, !chat.busy {
                            HStack {
                                ForEach(followUp.choices.indices, id: \.self) { index in
                                    let choice = followUp.choices[index]
                                    Button {
                                        editor.send(choice: index)
                                    } label: {
                                        HStack(spacing: 4) {
                                            if let image = chat.referenceImage(choice.reference) {
                                                ReferenceThumbnail(reference: image, size: 28).accessibilityHidden(true)
                                            }
                                            Text(choice.title)
                                        }
                                    }
                                    .accessibilityLabel(choice.title)
                                    .disabled(editor.resolvedInference == nil || store.dragging || chat.reference != nil || referenceLoad != nil)
                                }
                                Button("新しい依頼", action: chat.dismissFollowUp)
                            }.font(.caption)
                        }
                        Color.clear.frame(height: 1).id("bottom")
                    }.frame(maxWidth: .infinity, alignment: .leading)
                }.defaultScrollAnchor(.bottom, for: .initialOffset)
                .onChange(of: chat.messages.count) { proxy.scrollTo("bottom") }
                .onChange(of: chat.error) { proxy.scrollTo("bottom") }
                .onChange(of: chat.proposal != nil) { proxy.scrollTo("bottom") }
            }
            if let modelIssue {
                Text(modelIssue).font(.caption).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity, alignment: .leading)
            }
            composer
        }.padding(.horizontal, 16).padding(.bottom, 12)
        .contentShape(Rectangle())
        .dropDestination(for: URL.self, isEnabled: !chat.busy) { urls, _ in
            referenceDropTargeted = false
            if let url = urls.first(where: { $0.isFileURL && !$0.hasDirectoryPath }) { loadReference(url) }
        }
        .onDropSessionUpdated { session in
            if session.phase == .entering {
                let urls = NSPasteboard(name: .drag).readObjects(forClasses: [NSURL.self]) as? [URL] ?? []
                referenceDropTargeted = urls.contains { $0.isFileURL && !$0.hasDirectoryPath }
            } else if session.phase != .active {
                referenceDropTargeted = false
            }
        }
        .overlay {
            if referenceDropTargeted, !chat.busy {
                RoundedRectangle(cornerRadius: 12)
                    .strokeBorder(appearance.accentColor(for: colorScheme), lineWidth: 3)
                    .allowsHitTesting(false)
            }
        }
        .fileImporter(isPresented: $importingReference, allowedContentTypes: [.image]) { result in
            switch result {
            case .success(let url): loadReference(url)
            case .failure: referenceError = ReferenceError.image.localizedDescription
            }
        }
        .onDisappear {
            referenceLoad?.cancel()
            referenceLoad = nil
            referenceDropTargeted = false
        }
        .task { await chat.restore() }
    }

    private func loadReference(_ url: URL) {
        guard url.isFileURL, !chat.busy, editor.store === store else { return }
        referenceLoad?.cancel()
        referenceError = nil
        referenceLoad = Task {
            defer { if !Task.isCancelled { referenceLoad = nil } }
            do {
                let scoped = url.startAccessingSecurityScopedResource()
                defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                let image = try await ReferenceLoader.file(url)
                try Task.checkCancellation()
                guard !chat.busy, editor.store === store else { return }
                chat.reference = image
            } catch {
                guard !Task.isCancelled, editor.store === store else { return }
                referenceError = (error as? ReferenceError ?? .image).localizedDescription
            }
        }
    }

    private var composer: some View {
        VStack(alignment: .leading, spacing: 6) {
            TextField(chat.reference != nil ? "参考画像に近づける…" :
                        chat.followUp != nil ? "質問に回答…" : "写真の調整を依頼、または参考リンクを貼り付け…",
                      text: $chat.draft, axis: .vertical)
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

            if !ReferenceLoader.messageLinks(chat.draft).isEmpty {
                Text("送信するとリンク先に接続し、縮小した画像をCodexに送ります。")
                    .font(.caption).foregroundStyle(.secondary)
            }
            if let referenceError {
                Text(referenceError).font(.caption).foregroundStyle(.secondary)
            }
            HStack(spacing: 6) {
                Button("参考画像ファイルを追加", systemImage: "plus") {
                    focused = false
                    importingReference = true
                }
                .buttonStyle(IconButtonStyle()).labelStyle(.iconOnly).disabled(chat.busy)
                .help("参考画像ファイルを追加")
                if referenceLoad != nil { ProgressView().controlSize(.small) }
                if let reference = chat.reference {
                    ReferenceThumbnail(reference: reference, size: 38)
                    Button("参考画像を外す", systemImage: "xmark.circle.fill") { chat.reference = nil }
                        .buttonStyle(.plain).labelStyle(.iconOnly).help("参考画像を外す")
                }
                ModelControls(editor: editor)
                Button {
                    if chat.busy { chat.stop() }
                    else if canSend { editor.send() }
                } label: {
                    Image(systemName: chat.busy ? "stop.circle.fill" : "arrow.up.circle.fill")
                        .symbolRenderingMode(.monochrome)
                        .font(.system(size: 22))
                        .foregroundStyle(.tint)
                        .frame(width: 24, height: 24)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(chat.busy ? "停止" : "送信")
                .disabled(!chat.busy && !canSend)
                .opacity(chat.busy || canSend ? 1 : 0.4)
                .help(chat.busy ? "自動現像を停止" : "送信して自動現像（Return）・改行（⇧Return）")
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

private struct AgentProgressRow: View {
    let activity: Conversation.AgentActivity
    let onExpand: () -> Void
    @ViewState private var isExpanded = false

    private var title: String { activity.stage?.rawValue ?? "作業内容" }

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                isExpanded.toggle()
            } label: {
                Label {
                    AgentProgressTitle(title: title, isRunning: activity.stage != nil)
                } icon: {
                    Image(systemName: isExpanded ? "chevron.down" : "chevron.right")
                }
                .font(.caption).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel(Text(verbatim: title))
            .accessibilityValue(isExpanded ? "展開済み" : "折りたたみ済み")
            .accessibilityIdentifier("assistant-progress")

            if isExpanded {
                if let reason = activity.referenceReason {
                    Text(verbatim: reason).font(.caption).foregroundStyle(.secondary)
                }
                if let step = activity.steps.last {
                    Text("\(step.id) / \(activity.limit) 回")
                        .font(.caption.monospacedDigit()).foregroundStyle(.secondary)
                }
                ForEach(activity.steps.filter { !$0.summary.isEmpty || !$0.reason.isEmpty }) { step in
                    VStack(alignment: .leading, spacing: 4) {
                        Text(step.id == 1 ? "初回分析" : "再評価 \(step.id - 1) 回目").font(.caption.bold())
                        if !step.summary.isEmpty {
                            Text(verbatim: step.summary).foregroundStyle(.secondary)
                                .accessibilityIdentifier("assistant-summary-\(step.id)")
                        }
                        if !step.reason.isEmpty {
                            Text(verbatim: step.reason)
                                .accessibilityIdentifier("assistant-reason-\(step.id)")
                            Text(verbatim: step.adjustments).foregroundStyle(.secondary)
                        }
                    }
                    .textSelection(.enabled)
                }
            }
        }
        .onChange(of: isExpanded) { _, expanded in
            if expanded { onExpand() }
        }
    }
}

private struct AgentProgressTitle: View {
    let title: String
    let isRunning: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        if isRunning && !reduceMotion {
            TimelineView(.animation(minimumInterval: 1.0 / 30)) { context in
                let duration = 1.8
                let phase = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: duration) / duration
                let center = -0.3 + 1.6 * phase
                let base = Color.secondary.opacity(0.55)
                Text(verbatim: title)
                    .foregroundStyle(LinearGradient(
                        colors: [base, .secondary, base],
                        startPoint: UnitPoint(x: center - 0.3, y: 0.5),
                        endPoint: UnitPoint(x: center + 0.3, y: 0.5)
                    ))
            }
        } else {
            Text(verbatim: title)
        }
    }
}

private struct ModelControls: View {
    @Bindable var editor: Editor
    @ViewState private var showingOptions = false
    @ViewState private var choosingModel = false
    @ViewState private var contentHeight: CGFloat = 76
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
                    HStack(spacing: 4) {
                        Text(model?.name ?? editor.inference.model ?? "モデル")
                            .fontWeight(.medium).truncationMode(.middle)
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
                    .controlHover()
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
        choosingModel ? min(302, 70 + CGFloat(editor.models.count) * 29) : 76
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
            Button {
                choosingModel = true
            } label: {
                VStack(spacing: 2) {
                    Text(effortTitle)
                        .font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(.tint)
                    HStack(spacing: 3) {
                        Text(model?.name ?? "モデルを選択").lineLimit(1).truncationMode(.middle)
                        Image(systemName: "chevron.right").font(.system(size: 9))
                    }
                    .font(.system(size: 12))
                    .foregroundStyle(.secondary)
                    .frame(maxWidth: 174)
                }
                .padding(.horizontal, 6).padding(.vertical, 2)
                .contentShape(Rectangle())
                .controlHover()
            }
            .help("モデルを選択")
            .accessibilityLabel("モデルを選択")
            .accessibilityValue("\(model?.name ?? "利用不可")、\(effortTitle)")
            .accessibilityIdentifier("assistant-model-selection")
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
