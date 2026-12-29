import SwiftUI
import LURICore

struct ReferenceThumbnail: View {
    let reference: ReferenceImage
    let size: CGFloat

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        if let image = NSImage(data: reference.jpeg) {
            Image(nsImage: image).resizable().scaledToFit()
                .frame(maxWidth: size, maxHeight: size)
                .clipShape(.rect(cornerRadius: 5))
                .accessibilityLabel("参考画像")
        }
    }
}

struct ReferencePicker: View {
    @Bindable var chat: Conversation
    @Environment(\.dismiss) private var dismiss
    @ViewState private var address = ""
    @ViewState private var importing = false
    @ViewState private var candidates: [URL] = []
    @ViewState private var preview: ReferenceImage?
    @ViewState private var error: String?
    @ViewState private var loading: Task<Void, Never>?

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack {
                Text("参考画像を追加").font(.title2.bold())
                Spacer()
                Button("ファイルを選ぶ…", systemImage: "photo") { importing = true }
            }
            HStack {
                TextField("画像またはWebページのURL（https://…）", text: $address)
                    .textFieldStyle(.roundedBorder)
                    .onSubmit { openLink() }
                    .onChange(of: address) { reset() }
                Button("読み込む", action: openLink)
                    .disabled(address.isEmpty || loading != nil)
            }
            Text("リンクの読み込み時は指定先に接続します。ページ内の画像は選択したものだけ取得します。")
                .font(.caption).foregroundStyle(.secondary)
            if !candidates.isEmpty {
                Text("参考にする画像を選択").font(.headline)
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 4) {
                        ForEach(candidates, id: \.self) { url in
                            Button {
                                load(url, imageOnly: true)
                            } label: {
                                HStack {
                                    Image(systemName: "photo")
                                    Text(url.lastPathComponent).lineLimit(1).truncationMode(.middle)
                                    Spacer()
                                    Text(url.host ?? "").foregroundStyle(.secondary).lineLimit(1)
                                    Image(systemName: "chevron.right")
                                }.padding(6).contentShape(Rectangle())
                            }.buttonStyle(.plain).controlHover().help(url.absoluteString)
                        }
                    }
                }.frame(height: 112)
            }
            ZStack {
                RoundedRectangle(cornerRadius: 10).fill(.quaternary.opacity(0.55))
                if loading != nil {
                    ProgressView("読み込み中…")
                } else if let preview {
                    ReferenceThumbnail(reference: preview, size: 280).padding(8)
                } else {
                    Text(error ?? "ここに画像ファイルをドロップ")
                        .foregroundStyle(.secondary).padding()
                }
            }
            .frame(height: 160)
            .dropDestination(for: URL.self) { urls, _ in
                if let url = urls.first, url.isFileURL { load(url) }
            }
            Text("送信すると縮小画像をAIに送り、この写真の会話履歴に保存します。")
                .font(.callout).foregroundStyle(.secondary)
            HStack {
                Spacer()
                Button("キャンセル") { dismiss() }.keyboardShortcut(.cancelAction)
                Button("添付") {
                    guard let preview else { return }
                    chat.reference = preview
                    dismiss()
                }.buttonStyle(.borderedProminent).disabled(preview == nil || loading != nil)
            }
        }
        .padding(22).frame(width: 510)
        .fileImporter(isPresented: $importing, allowedContentTypes: [.image]) { result in
            if case .success(let url) = result { load(url) }
        }
        .onDisappear { loading?.cancel() }
    }

    private func reset() {
        loading?.cancel()
        loading = nil
        preview = nil
        candidates = []
        error = nil
    }

    private func openLink() {
        guard let url = URL(string: address.trimmingCharacters(in: .whitespacesAndNewlines)),
              ReferenceLoader.allowed(url) else {
            reset()
            error = ReferenceError.link.localizedDescription
            return
        }
        load(url)
    }

    private func load(_ url: URL, imageOnly: Bool = false) {
        loading?.cancel()
        if !imageOnly { candidates = [] }
        preview = nil
        error = nil
        loading = Task {
            defer { if !Task.isCancelled { loading = nil } }
            do {
                let result: ReferenceResult
                if url.isFileURL {
                    let scoped = url.startAccessingSecurityScopedResource()
                    defer { if scoped { url.stopAccessingSecurityScopedResource() } }
                    result = .image(try await ReferenceLoader.file(url))
                } else {
                    result = try await ReferenceLoader.link(url, imageOnly: imageOnly)
                }
                try Task.checkCancellation()
                switch result {
                case .page(let urls): candidates = urls
                case .image(let image): preview = image
                }
            } catch {
                guard !Task.isCancelled else { return }
                self.error = (error as? ReferenceError ?? (url.isFileURL ? .image : .response)).localizedDescription
            }
        }
    }
}
