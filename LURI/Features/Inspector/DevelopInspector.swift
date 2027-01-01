import SwiftUI
import UniformTypeIdentifiers
import LURICore

struct DevelopInspector: View {
    let editor: Editor
    @Environment(Appearance.self) private var appearance
    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var layers = true
    @ViewState private var light = false
    @ViewState private var color = false
    @ViewState private var detail = false
    @ViewState private var mixer = false
    @ViewState private var curves = false
    @ViewState private var grading = false
    @ViewState private var zone = GradeZone.shadow
    @ViewState private var vignette = false
    @ViewState private var sharpening = false
    @ViewState private var denoising = false
    @ViewState private var lens = false
    @ViewState private var film = false
    @ViewState private var mixerComponent = MixerComponent.hue
    @ViewState private var mono = false
    @ViewState private var calibration = false
    @ViewState private var glow = false
    @ViewState private var look = false
    @ViewState private var geometry = false
    @ViewState private var readingCube = false
    @ViewState private var landscape = false
    @ViewState private var portrait = false
    @ViewState private var relight = false
    @ViewState private var atmosphere = false
    @ViewState private var info = false

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if let store = editor.store {
                    HistogramView(editor: editor)
                    Button(action: editor.beginCrop) {
                        Label("クロップ", systemImage: "crop")
                            .foregroundStyle(.primary)
                            .frame(maxWidth: .infinity, alignment: .leading)
                    }
                    .buttonStyle(IconButtonStyle())
                    .disabled(!editor.canCrop)
                    .help("トリミング（R）")
                    Divider()
                    DisclosureGroup(isExpanded: $layers) {
                        LayerList(editor: editor, store: store)
                    } label: {
                        HStack {
                            Button {
                                withAnimation { layers.toggle() }
                            } label: {
                                Text("レイヤー").fontWeight(.semibold)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                                    .contentShape(Rectangle())
                            }.buttonStyle(.plain)
                            Button("レイヤーを追加", systemImage: "plus") { editor.edit(.add) }
                                .labelStyle(.iconOnly).buttonStyle(IconButtonStyle()).help("レイヤーを追加")
                        }
                    }
                    adjustmentSections(store)
                    Divider()
                }
                if editor.library.selected != nil {
                    DisclosureGroup(isExpanded: $info) { PhotoInfo(editor: editor) } label: {
                        Button {
                            withAnimation { info.toggle() }
                        } label: {
                            Text("写真情報").fontWeight(.semibold)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }.buttonStyle(.plain)
                    }
                }
            }.padding(14)
        }.background(appearance.resolvedBackgroundColor(for: colorScheme))
    }

    private func adjustmentSection<Content: View>(_ title: String, @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 8) {
                Text(title)
                    .font(.caption.weight(.semibold))
                    .foregroundStyle(.secondary)
                    .accessibilityAddTraits(.isHeader)
                Rectangle().fill(Color(nsColor: .separatorColor)).frame(height: 1).accessibilityHidden(true)
            }
            content()
                .padding(.leading, 8)
        }
        .padding(.top, 3)
    }

    @ViewBuilder private func adjustmentSections(_ store: EditorStore) -> some View {
        let layer = store.current.layers[store.index]
        adjustmentSection("基本補正") {
            adjustments("ライト", [.exposure, .contrast, .highlights, .shadows, .whites, .blacks, .midtones, .gamma], store, $light)
            adjustments("カラー", [.temperature, .tint, .saturation, .vibrance, .hue, .castRemoval], store, $color)
            adjustments("質感", [.texture, .clarity, .dehaze, .structure, .softness], store, $detail)
        }
        adjustmentSection("色調・トーン") {
            adjustments("トーンカーブ", Adjustment.regions, store, $curves, extraEdit: !layer.curves.isEmpty, reset: .resetCurves(layer.id)) {
                CurveEditor(editor: editor, store: store)
            }
            adjustments("カラーミキサー", mixerComponent.keys, store, $mixer, categoryKeys: MixerComponent.allCases.flatMap(\.keys)) {
                Picker("調整項目", selection: $mixerComponent) {
                    ForEach(MixerComponent.allCases, id: \.self) { component in
                        Text(component.title).tag(component)
                    }
                }
                .labelsHidden().pickerStyle(.segmented)
            }
            adjustments("カラーグレーディング", zone.keys + [.gradeBlend, .gradeBalance], store, $grading, categoryKeys: GradeZone.allCases.flatMap(\.keys) + [.gradeBlend, .gradeBalance]) {
                Picker("領域", selection: $zone) {
                    ForEach(GradeZone.allCases, id: \.self) { target in
                        Text(target.rawValue).tag(target)
                    }
                }
                GradingWheel(editor: editor, store: store, zone: zone)
            }
            adjustments("キャリブレーション", Adjustment.calibration, store, $calibration)
        }
        adjustmentSection("ディテール・補正") {
            adjustments("シャープネス", Adjustment.sharpening, store, $sharpening)
            adjustments("ノイズ除去", Adjustment.denoising, store, $denoising)
            adjustments("レンズ補正", Adjustment.lens.filter { $0 != .lensProfile }, store, $lens, categoryKeys: Adjustment.lens) {
                if editor.frame?.alternateLensImage != nil {
                    Picker("レンズプロファイル", selection: Binding(
                        get: { store.current.value(.lensProfile, at: store.index) },
                        set: { editor.edit(.set(store.selected, .lensProfile, $0, .relative)) }
                    )) {
                        Text("指定なし").tag(0.0)
                        Text("自動補正").tag(1.0)
                        Text("オフ").tag(-1.0)
                    }
                    Text(editor.frame?.metadata.baseline?.lensEnabled == true
                         ? "RAW の初期設定はオン" : "RAW の初期設定はオフ")
                        .font(.caption).foregroundStyle(.secondary)
                } else {
                    Text("対応プロファイルなし・手動補正のみ")
                        .font(.caption).foregroundStyle(.secondary)
                }
            }
            adjustments("ジオメトリ", Adjustment.geometry, store, $geometry)
        }
        adjustmentSection("被写体別補正") {
            adjustments("ポートレート", Adjustment.portrait, store, $portrait) {
                if let frame = editor.frame { DetectionStatus(frame: frame, portrait: true) }
            }
            adjustments("風景", Adjustment.landscape, store, $landscape) {
                if let frame = editor.frame { DetectionStatus(frame: frame, portrait: false) }
            }
        }
        adjustmentSection("光・空気感") {
            adjustments("リライト", Adjustment.relight, store, $relight) {
                Text("奥行きで前景と背景の境界を移動します。").font(.caption).foregroundStyle(.secondary)
            }
            adjustments("大気・光の演出", Adjustment.atmosphere, store, $atmosphere) {
                Text("光源は変形・クロップ前の左上が原点です。光芒を上げて位置や本数を調整します。").font(.caption).foregroundStyle(.secondary)
            }
            adjustments("グロー", Adjustment.glow, store, $glow)
        }
        adjustmentSection("スタイル・効果") {
            adjustments("LUT・ルック", Array(Adjustment.look.dropFirst()), store, $look, categoryKeys: Adjustment.look, extraEdit: layer.cube != nil) {
                Picker("LUT", selection: Binding(
                    get: { store.current.value(.lut, at: store.index) },
                    set: { editor.edit(.set(store.selected, .lut, $0, .relative)) }
                )) {
                    Text("なし").tag(0.0)
                    Text("暖色").tag(1.0)
                    Text("寒色").tag(2.0)
                    if let cube = store.current.layers[store.index].cube {
                        Text(verbatim: cube.name).tag(3.0)
                    }
                }
                Button(readingCube ? "読み込み中…" : ".cube を読み込む…") {
                    importCube(store)
                }.disabled(readingCube)
            }
            adjustments("モノクロ", Array(Adjustment.mono.dropFirst()), store, $mono, categoryKeys: Adjustment.mono) {
                Toggle("モノクロ変換", isOn: Binding(
                    get: { store.current.value(.monoMode, at: store.index) == 1 },
                    set: { editor.edit(.set(store.selected, .monoMode, $0 ? 1 : 0, .relative)) }
                ))
            }
            adjustments("フィルム", Adjustment.film, store, $film)
            adjustments("ビネット", Adjustment.vignette, store, $vignette)
        }
    }

    private func importCube(_ store: EditorStore) {
        let panel = NSOpenPanel()
        panel.allowedContentTypes = [UTType(filenameExtension: "cube") ?? .data]
        guard panel.runModal() == .OK, let url = panel.url else { return }
        let id = store.selected
        readingCube = true
        Task {
            defer { readingCube = false }
            do {
                let cube = try await ColorCube.read(url)
                guard editor.store === store, store.selected == id else { return }
                editor.edit(.importCube(id, cube))
            } catch {
                editor.notice = "LUT を読み込めません。32 MB 以下、各辺2〜65の3D .cube を選んでください。"
            }
        }
    }

    private func adjustments<Header: View>(_ title: String, _ keys: [Adjustment], _ store: EditorStore,
                             _ expanded: Binding<Bool>, categoryKeys: [Adjustment]? = nil, extraEdit: Bool = false, reset: Edit? = nil,
                             @ViewBuilder header: @escaping () -> Header = { EmptyView() }) -> some View {
        let layer = store.current.layers[store.index]
        let allKeys = categoryKeys ?? keys
        let edited = extraEdit || allKeys.contains { layer.values[$0] != nil }
        let showDot = edited && !expanded.wrappedValue
        return DisclosureGroup(isExpanded: expanded) {
            VStack(spacing: 9) {
                header()
                ForEach(keys, id: \.self) { key in
                    AdjustmentControl(editor: editor, store: store, key: key)
                }
            }
            .id(store.selected)
            .disabled(!store.current.layers[store.index].enabled)
            .padding(.top, 6)
        } label: {
            HStack(spacing: 4) {
                Button {
                    withAnimation { expanded.wrappedValue.toggle() }
                } label: {
                    HStack(spacing: 6) {
                        Text(title).fontWeight(.semibold)
                        if showDot {
                            Circle().fill(appearance.accentColor(for: colorScheme).opacity(0.7))
                                .frame(width: 4, height: 4)
                                .accessibilityHidden(true)
                        }
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(Rectangle())
                }.buttonStyle(.plain)
                .accessibilityIdentifier("category-" + title)
                .accessibilityLabel(showDot ? title + "、編集済み" : title)
                if edited {
                    Button(title + "をリセット", systemImage: "arrow.counterclockwise") {
                        editor.edit(reset ?? .resetCategory(layer.id, allKeys))
                    }
                    .labelStyle(.iconOnly)
                    .buttonStyle(IconButtonStyle())
                    .help(title + "をリセット")
                    .disabled(!layer.enabled)
                }
            }
            .frame(minHeight: 24)
        }
    }
}

private struct DetectionStatus: View {
    let frame: Frame
    let portrait: Bool
    @ViewState private var missing: [String]?

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        VStack(alignment: .leading, spacing: 3) {
            if let missing {
                if !missing.isEmpty {
                    Text("未検出（補正なし） " + missing.joined(separator: "、"))
                }
                Text(portrait ? "背景ぼかしには人物の検出が必要です。" : "色と位置から推定します。マスクで範囲を絞れます。")
            } else {
                Text("補正範囲を確認中…")
            }
        }
        .font(.caption).foregroundStyle(.secondary)
        .task(id: frame.analysisID) {
            missing = nil
            let result = await frame.missingTargets(portrait: portrait)
            if !Task.isCancelled { missing = result }
        }
    }
}
