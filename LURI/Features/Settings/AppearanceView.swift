import SwiftUI
import AppKit
import LURICore

extension ThemeColor {
    var swiftUIColor: Color {
        Color(red: red, green: green, blue: blue)
    }

    init(color: Color) {
        let nsColor = NSColor(color).usingColorSpace(.sRGB) ?? NSColor(color)
        var r: CGFloat = 0
        var g: CGFloat = 0
        var b: CGFloat = 0
        var a: CGFloat = 0
        nsColor.getRed(&r, green: &g, blue: &b, alpha: &a)
        self.init(red: Double(r), green: Double(g), blue: Double(b))
    }
}

extension Appearance {
    func resolvedIsDark(for systemScheme: ColorScheme) -> Bool {
        switch mode {
        case .system: systemScheme == .dark
        case .light: false
        case .dark: true
        }
    }

    func accentColor(for systemScheme: ColorScheme) -> Color {
        let dark = resolvedIsDark(for: systemScheme)
        if usesSystemAccent(isDark: dark) {
            return .accentColor
        }
        return colors(isDark: dark).accent.swiftUIColor
    }

    func selectionColor(for systemScheme: ColorScheme) -> Color {
        let dark = resolvedIsDark(for: systemScheme)
        if usesSystemAccent(isDark: dark) {
            return Color(nsColor: .selectedContentBackgroundColor).opacity(0.24)
        }
        return colors(isDark: dark).accent.swiftUIColor.opacity(0.23)
    }

    func backgroundColor(for systemScheme: ColorScheme) -> Color? {
        let dark = resolvedIsDark(for: systemScheme)
        guard !usesSystemBackground(isDark: dark) else { return nil }
        return colors(isDark: dark).background.swiftUIColor
    }

    func resolvedBackgroundColor(for systemScheme: ColorScheme) -> Color {
        backgroundColor(for: systemScheme) ?? Color(nsColor: .windowBackgroundColor)
    }

    func foregroundColor(for systemScheme: ColorScheme) -> Color? {
        let dark = resolvedIsDark(for: systemScheme)
        guard !usesSystemForeground(isDark: dark) else { return nil }
        return colors(isDark: dark).foreground.swiftUIColor
    }
}

private struct ThemeModifier: ViewModifier {
    let appearance: Appearance
    @Environment(\.colorScheme) private var colorScheme

    func body(content: Content) -> some View {
        let accent = appearance.accentColor(for: colorScheme)
        let foreground = appearance.foregroundColor(for: colorScheme)
        content
            .tint(accent)
            .foregroundStyle(foreground ?? .primary)
    }
}

extension View {
    func theme(_ appearance: Appearance) -> some View {
        modifier(ThemeModifier(appearance: appearance))
    }
}

private enum SettingsCategory: String, CaseIterable, Identifiable {
    case appearance = "外観"
    case agent = "AI 自動現像"
    var id: String { rawValue }
    var icon: String { self == .appearance ? "sun.max" : "wand.and.stars" }
}

struct SettingsView: View {
    @Bindable var appearance: Appearance
    @Binding var assistantEnabled: Bool
    @Binding var agentLimit: Int
    let onClose: () -> Void

    @Environment(\.colorScheme) private var colorScheme
    @ViewState private var search = ""
    @ViewState private var category: SettingsCategory = .appearance

    private var filteredCategories: [SettingsCategory] {
        let query = search.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !query.isEmpty else { return SettingsCategory.allCases }
        return SettingsCategory.allCases.filter { $0.rawValue.localizedCaseInsensitiveContains(query) }
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        let isDark = appearance.resolvedIsDark(for: colorScheme)
        let activeColors = appearance.colors(isDark: isDark)
        let bg = appearance.resolvedBackgroundColor(for: colorScheme)
        let accent = appearance.accentColor(for: colorScheme)
        let selection = appearance.selectionColor(for: colorScheme)

        NavigationSplitView {
            sidebar(selection: selection)
                .navigationSplitViewColumnWidth(224)
                .background(bg.opacity(0.96))
        } detail: {
            Group {
                switch category {
                case .appearance: detail(isDark: isDark, activeColors: activeColors, accent: accent, bg: bg)
                case .agent: agentSettings(isDark: isDark, bg: bg)
                }
            }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(bg)
        }
        .sidebarToggleStyle()
        .onExitCommand { onClose() }
    }

    private func sidebar(selection: Color) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            Button(action: onClose) {
                Label("アプリに戻る", systemImage: "arrow.left")
                    .font(.body)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.vertical, 6)
                    .padding(.horizontal, 8)
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .controlHover()
            .help("アプリに戻る（Esc）")

            HStack(spacing: 6) {
                Image(systemName: "magnifyingglass")
                    .foregroundStyle(.secondary)
                    .font(.callout)
                TextField("検索", text: $search)
                    .textFieldStyle(.plain)
                    .font(.callout)
                if !search.isEmpty {
                    Button {
                        search = ""
                    } label: {
                        Image(systemName: "xmark.circle.fill")
                            .foregroundStyle(.secondary)
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.horizontal, 8)
            .padding(.vertical, 6)
            .background(.quaternary.opacity(0.6), in: .rect(cornerRadius: 8))

            Text("アプリ")
                .font(.caption.weight(.medium))
                .foregroundStyle(.secondary)
                .padding(.horizontal, 8)
                .padding(.top, 4)

            VStack(spacing: 2) {
                ForEach(filteredCategories) { item in
                    Button {
                        category = item
                    } label: {
                        Label(item.rawValue, systemImage: item.icon)
                            .frame(maxWidth: .infinity, alignment: .leading)
                            .padding(.horizontal, 8)
                            .padding(.vertical, 7)
                            .background(category == item ? selection : .clear, in: .rect(cornerRadius: 7))
                            .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }

            Spacer()
        }
        .padding(12)
    }

    private func agentSettings(isDark: Bool, bg: Color) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("AI 自動現像").font(.title2.bold())
                settingRow(title: "Codex に接続",
                           subtitle: "オンにすると、AI現像を開いたときにモデル一覧を取得します。オフにすると実行中のAI現像を停止します。") {
                    Toggle("Codex に接続", isOn: $assistantEnabled)
                        .labelsHidden()
                        .toggleStyle(.switch)
                        .accessibilityIdentifier("assistant-connection")
                }
                .background(cardBackground(isDark: isDark, base: bg), in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.5)) }
                settingRow(title: "分析・再評価の上限", subtitle: "初回の分析を含む合計回数です。標準は\(DevelopmentAgent.defaultLimit)回で、終了は Codex が判断します。") {
                    Picker("分析・再評価の上限", selection: $agentLimit) {
                        ForEach(DevelopmentAgent.limits, id: \.self) { count in
                            Text("\(count)回").tag(count)
                        }
                    }.labelsHidden().fixedSize()
                        .accessibilityIdentifier("assistant-review-limit")
                }
                .background(cardBackground(isDark: isDark, base: bg), in: .rect(cornerRadius: 12))
                .overlay { RoundedRectangle(cornerRadius: 12).strokeBorder(.separator.opacity(0.5)) }
                Text("次の自動現像から適用されます。各回で縮小画像と現像値などを送信するため、回数が多いほど処理時間とAIの利用量が増えます。")
                    .font(.callout).foregroundStyle(.secondary)
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, 40).padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
    }

    private func detail(isDark: Bool, activeColors: ThemeColors, accent: Color, bg: Color) -> some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("外観")
                        .font(.title2.bold())
                    Text("アプリの色と外観を選択できます")
                        .font(.callout)
                        .foregroundStyle(.secondary)
                }

                VStack(alignment: .leading, spacing: 10) {
                    Text("表示スタイル")
                        .font(.subheadline.weight(.medium))

                    VStack(spacing: 0) {
                        settingRow(
                            title: "カラーモード",
                            subtitle: "ライトまたはダークの配色を使用するか、システム設定を使用します"
                        ) {
                            HStack(spacing: 10) {
                                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                                    Button {
                                        appearance.mode = mode
                                    } label: {
                                        Miniature(mode: mode, accent: accent, selection: appearance.selectionColor(for: colorScheme))
                                            .overlay {
                                                if appearance.mode == mode {
                                                    RoundedRectangle(cornerRadius: 8)
                                                        .strokeBorder(accent, lineWidth: 2)
                                                }
                                            }
                                    }
                                    .buttonStyle(.plain)
                                    .accessibilityLabel(mode.rawValue)
                                    .accessibilityAddTraits(appearance.mode == mode ? .isSelected : [])
                                }
                            }
                        }

                        Divider().padding(.horizontal, 16)

                        settingRow(
                            title: "テーマ",
                            subtitle: "プリセットを選択してから、色を調整します"
                        ) {
                            ThemePicker(appearance: appearance, isDark: isDark)
                        }

                        Divider().padding(.horizontal, 16)

                        settingRow(
                            title: "アクセント",
                            subtitle: "ハイライトと選択中のコントロールの色を設定します"
                        ) {
                            HexColorControl(
                                rgb: activeColors.accent,
                                onChange: { appearance.setAccent($0, isDark: isDark) }
                            )
                        }

                        Divider().padding(.horizontal, 16)

                        settingRow(
                            title: "背景",
                            subtitle: "アプリのコンテンツの背景色を設定します"
                        ) {
                            HexColorControl(
                                rgb: activeColors.background,
                                onChange: { appearance.setBackground($0, isDark: isDark) }
                            )
                        }

                        Divider().padding(.horizontal, 16)

                        settingRow(
                            title: "前景",
                            subtitle: "メインの文字色を選択します"
                        ) {
                            HexColorControl(
                                rgb: activeColors.foreground,
                                onChange: { appearance.setForeground($0, isDark: isDark) }
                            )
                        }
                    }
                    .background(cardBackground(isDark: isDark, base: bg), in: .rect(cornerRadius: 12))
                    .overlay {
                        RoundedRectangle(cornerRadius: 12)
                            .strokeBorder(.separator.opacity(0.5), lineWidth: 1)
                    }
                }

                HStack {
                    Spacer()
                    Button("デフォルトにリセット") {
                        appearance.reset()
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.secondary)
                    .font(.callout)
                }
            }
            .frame(maxWidth: 640, alignment: .leading)
            .padding(.horizontal, 40)
            .padding(.vertical, 32)
            .frame(maxWidth: .infinity)
        }
    }

    private func cardBackground(isDark: Bool, base: Color) -> Color {
        isDark ? Color.white.opacity(0.04) : Color.white.opacity(0.6)
    }

    private func settingRow<Control: View>(
        title: String,
        subtitle: String,
        @ViewBuilder control: () -> Control
    ) -> some View {
        HStack(alignment: .center, spacing: 16) {
            VStack(alignment: .leading, spacing: 3) {
                Text(title)
                    .font(.body.weight(.medium))
                Text(subtitle)
                    .font(.caption)
                    .foregroundStyle(.secondary)
            }
            Spacer(minLength: 16)
            control()
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 14)
    }
}

private struct ThemePicker: View {
    let appearance: Appearance
    let isDark: Bool
    @ViewState private var isPresented = false
    @ViewState private var highlighted: AppearanceTheme?
    @FocusState private var focused: Bool

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        Button {
            highlighted = nil
            isPresented = true
        } label: {
            HStack(spacing: 8) {
                preview(for: appearance.theme)
                Text(appearance.theme.rawValue)
            }
            .frame(minWidth: 80)
            .padding(.horizontal, 10)
            .padding(.vertical, 4)
            .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 7))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel("テーマ")
        .accessibilityValue(appearance.theme.rawValue)
        .popover(isPresented: $isPresented, arrowEdge: .bottom) {
            VStack(spacing: 0) {
                ForEach(AppearanceTheme.allCases) { theme in
                    option(theme)
                }
            }
            .padding(6)
            .frame(width: 240)
            .focusable().focused($focused).focusEffectDisabled()
            .onAppear { focused = true }
            .onKeyPress(keys: [.upArrow, .downArrow]) { event in
                let themes = AppearanceTheme.allCases
                let index = themes.firstIndex(of: highlighted ?? appearance.theme) ?? 0
                let step = event.key == .upArrow ? -1 : 1
                highlighted = themes[(index + step + themes.count) % themes.count]
                return .handled
            }
            .onKeyPress(keys: [.return, .space]) { _ in
                select(highlighted ?? appearance.theme)
                return .handled
            }
            .onExitCommand { isPresented = false }
        }
    }

    private func option(_ theme: AppearanceTheme) -> some View {
        let selected = appearance.theme == theme && !appearance.isCustom

        return Button {
            select(theme)
        } label: {
            HStack(spacing: 9) {
                preview(for: theme)
                Text(theme.rawValue)
                Spacer()
                if selected {
                    Image(systemName: "checkmark").accessibilityHidden(true)
                }
            }
            .foregroundStyle(.primary)
            .padding(.horizontal, 10)
            .frame(height: 34)
            .background(highlighted == theme ? Color.primary.opacity(0.07) : .clear, in: .rect(cornerRadius: 10))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(selected ? .isSelected : [])
        .onHover { inside in
            if inside { highlighted = theme }
            else if highlighted == theme { highlighted = nil }
        }
    }

    private func preview(for theme: AppearanceTheme) -> some View {
        let colors = theme.colors(isDark: isDark)
        let accent = theme == .system ? Color(nsColor: .controlAccentColor) : colors.accent.swiftUIColor
        let background = theme == .system ? Color(nsColor: .windowBackgroundColor) : colors.background.swiftUIColor

        return Text("Aa")
            .font(.system(size: 12, weight: .medium))
            .foregroundStyle(accent)
            .frame(width: 24, height: 24)
            .background(background, in: Circle())
            .overlay(Circle().strokeBorder(.separator.opacity(0.6)))
            .accessibilityHidden(true)
    }

    private func select(_ theme: AppearanceTheme) {
        appearance.selectTheme(theme)
        isPresented = false
    }
}

private struct HexColorControl: View {
    let rgb: ThemeColor
    let onChange: (ThemeColor) -> Void

    @ViewState private var hexText: String
    @FocusState private var focused: Bool

    init(rgb: ThemeColor, onChange: @escaping (ThemeColor) -> Void) {
        self.rgb = rgb
        self.onChange = onChange
        self._hexText = ViewState(initialValue: rgb.hex)
    }

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        HStack(spacing: 16) {
            ColorPicker("", selection: Binding(
                get: { rgb.swiftUIColor },
                set: { newColor in
                    let converted = ThemeColor(color: newColor)
                    hexText = converted.hex
                    onChange(converted)
                }
            ), supportsOpacity: false)
            .labelsHidden()
            .fixedSize()
            .frame(height: 24)

            TextField("#000000", text: $hexText)
                .textFieldStyle(.plain)
                .font(.system(.callout, design: .monospaced))
                .frame(width: 60)
                .focused($focused)
                .onSubmit { commitHex() }
                .onChange(of: focused) { _, isFocused in
                    if !isFocused { commitHex() }
                }
                .onChange(of: rgb) { _, newValue in hexText = newValue.hex }
        }
        .padding(.horizontal, 10)
        .padding(.vertical, 5)
        .background(.quaternary.opacity(0.45), in: .rect(cornerRadius: 8))
        .overlay {
            RoundedRectangle(cornerRadius: 8)
                .strokeBorder(.separator.opacity(0.4), lineWidth: 1)
        }
    }

    private func commitHex() {
        if let parsed = ThemeColor(hex: hexText) {
            hexText = parsed.hex
            if parsed.hex != rgb.hex { onChange(parsed) }
        } else {
            hexText = rgb.hex
        }
    }
}

private struct Miniature: View {
    let mode: AppearanceMode
    let accent: Color
    let selection: Color

    #if DEBUG
    @ObservedObject private var injection = HotReload.shared
    #endif

    var body: some View {
        HStack(spacing: 0) {
            if mode != .dark { example.environment(\.colorScheme, .light) }
            if mode != .light { example.environment(\.colorScheme, .dark) }
        }
        .frame(width: 72, height: 48)
        .clipShape(.rect(cornerRadius: 8))
        .overlay(RoundedRectangle(cornerRadius: 8).strokeBorder(.quaternary))
    }

    private var example: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack(spacing: 2) {
                ForEach(0..<3, id: \.self) { _ in
                    Circle().fill(.secondary.opacity(0.6)).frame(width: 3.5, height: 3.5)
                }
            }
            RoundedRectangle(cornerRadius: 2.5).fill(selection).frame(height: 10)
            Capsule().fill(accent.opacity(0.85)).frame(height: 3.5)
            Capsule().fill(.quaternary).frame(height: 3.5).padding(.trailing, 8)
        }
        .padding(6)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(nsColor: .windowBackgroundColor))
    }
}
