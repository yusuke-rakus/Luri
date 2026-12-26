import SwiftUI
import LumeCore

extension AppearanceMode {
    var scheme: ColorScheme? {
        switch self { case .system: nil; case .light: .light; case .dark: .dark }
    }
}

extension Palette {
    var accent: Color {
        switch self {
        case .system: .accentColor
        case .graphite: Color(nsColor: .secondaryLabelColor)
        case .ocean: Color(nsColor: .systemBlue)
        case .forest: Color(nsColor: .systemGreen)
        case .amber: Color(nsColor: .systemOrange)
        }
    }
    var selection: Color {
        self == .system ? Color(nsColor: .selectedContentBackgroundColor).opacity(0.24) : accent.opacity(0.23)
    }
}

extension View {
    func theme(_ appearance: Appearance) -> some View {
        preferredColorScheme(appearance.mode.scheme).tint(appearance.palette.accent)
    }
}

struct AppearanceView: View {
    @Bindable var appearance: Appearance
    @ViewState private var sample = 0.6

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            Text("外観モード").font(.headline)
            HStack(spacing: 14) {
                ForEach(AppearanceMode.allCases, id: \.self) { mode in
                    Button { appearance.mode = mode } label: {
                        VStack {
                            Miniature(mode: mode, palette: appearance.palette)
                                .overlay { outline(appearance.mode == mode) }
                            Text(mode.rawValue)
                        }
                    }.buttonStyle(.plain).accessibilityAddTraits(appearance.mode == mode ? .isSelected : [])
                }
            }
            Divider()
            Text("カラーセット").font(.headline)
            HStack {
                ForEach(Palette.allCases, id: \.self) { palette in
                    Button { appearance.palette = palette } label: {
                        VStack(spacing: 8) {
                            Circle()
                                .fill(palette == .system
                                      ? AnyShapeStyle(AngularGradient(colors: [.red, .orange, .yellow, .green, .blue, .purple, .red], center: .center))
                                      : AnyShapeStyle(palette.accent))
                                .frame(width: 38, height: 38)
                                .overlay {
                                    if appearance.palette == palette {
                                        Image(systemName: "checkmark").bold().foregroundStyle(.white).shadow(radius: 2)
                                    }
                                }
                            Text(palette.rawValue)
                        }.frame(maxWidth: .infinity)
                    }.buttonStyle(.plain).accessibilityAddTraits(appearance.palette == palette ? .isSelected : [])
                }
            }
            Divider()
            Text("プレビュー").font(.headline)
            HStack(spacing: 20) {
                Label("フォルダ", systemImage: "folder").padding(9)
                    .background(appearance.palette.selection, in: .rect(cornerRadius: 7))
                Slider(value: $sample).accessibilityLabel("スライダーの見本")
                Text("選択").padding(.horizontal, 18).padding(.vertical, 6)
                    .foregroundStyle(.white).background(appearance.palette.accent, in: Capsule())
            }.padding(14).background(.background, in: .rect(cornerRadius: 12))
            HStack {
                Spacer()
                Button("標準に戻す") { appearance.reset() }
            }
        }.padding(24).frame(width: 540).navigationTitle("外観")
    }

    @ViewBuilder func outline(_ selected: Bool) -> some View {
        if selected {
            RoundedRectangle(cornerRadius: 10).stroke(appearance.palette.accent, lineWidth: 3)
                .overlay(alignment: .bottomTrailing) {
                    Image(systemName: "checkmark.circle.fill").font(.title2)
                        .foregroundStyle(.white, appearance.palette.accent).padding(6)
                }
        }
    }
}

private struct Miniature: View {
    let mode: AppearanceMode
    let palette: Palette
    var body: some View {
        HStack(spacing: 0) {
            if mode != .dark { example.environment(\.colorScheme, .light) }
            if mode != .light { example.environment(\.colorScheme, .dark) }
        }.frame(height: 84).clipShape(.rect(cornerRadius: 10))
            .overlay(RoundedRectangle(cornerRadius: 10).stroke(.quaternary))
    }
    var example: some View {
        VStack(alignment: .leading, spacing: 7) {
            HStack(spacing: 3) {
                ForEach(0..<3) { _ in Circle().fill(.secondary).frame(width: 5, height: 5) }
            }
            RoundedRectangle(cornerRadius: 4).fill(palette.selection).frame(height: 16)
            Capsule().fill(.quaternary).frame(height: 5)
            Capsule().fill(.quaternary).frame(height: 5).padding(.trailing, 15)
        }.padding(10).frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(nsColor: .windowBackgroundColor))
    }
}
