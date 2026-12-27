import Foundation
import Observation

package enum AppearanceMode: String, CaseIterable {
    case system = "システムに合わせる", light = "ライト", dark = "ダーク"
}

package struct ThemeColor: Codable, Equatable, Sendable {
    package var red: Double
    package var green: Double
    package var blue: Double

    package init(red: Double, green: Double, blue: Double) {
        self.red = min(1, max(0, red))
        self.green = min(1, max(0, green))
        self.blue = min(1, max(0, blue))
    }

    package init?(hex: String) {
        let trimmed = hex.trimmingCharacters(in: .whitespacesAndNewlines)
        let raw = trimmed.hasPrefix("#") ? String(trimmed.dropFirst()) : trimmed
        guard raw.count == 6, let value = UInt32(raw, radix: 16) else { return nil }
        self.red = Double((value >> 16) & 0xFF) / 255.0
        self.green = Double((value >> 8) & 0xFF) / 255.0
        self.blue = Double(value & 0xFF) / 255.0
    }

    package var hex: String {
        let r = Int((red * 255).rounded())
        let g = Int((green * 255).rounded())
        let b = Int((blue * 255).rounded())
        return String(format: "#%02X%02X%02X", r, g, b)
    }
}

package struct ThemeColors: Codable, Equatable, Sendable {
    package var accent: ThemeColor
    package var background: ThemeColor
    package var foreground: ThemeColor

    package init(accent: ThemeColor, background: ThemeColor, foreground: ThemeColor) {
        self.accent = accent
        self.background = background
        self.foreground = foreground
    }
}

package struct ColorOverrides: Codable, Equatable, Sendable {
    package var accent: ThemeColor?
    package var background: ThemeColor?
    package var foreground: ThemeColor?

    package init(accent: ThemeColor? = nil, background: ThemeColor? = nil, foreground: ThemeColor? = nil) {
        self.accent = accent
        self.background = background
        self.foreground = foreground
    }

    package var isEmpty: Bool { accent == nil && background == nil && foreground == nil }
}

package enum AppearanceTheme: String, CaseIterable, Identifiable, Codable, Sendable {
    case system = "システム"
    case paper = "ペーパー"
    case graphite = "グラファイト"
    case ocean = "オーシャン"
    case forest = "フォレスト"
    case amber = "アンバー"

    package var id: String { rawValue }

    package func colors(isDark: Bool) -> ThemeColors {
        switch (self, isDark) {
        case (.system, false):
            ThemeColors(accent: ThemeColor(hex: "#007AFF")!, background: ThemeColor(hex: "#F5F5F5")!, foreground: ThemeColor(hex: "#1D1D1F")!)
        case (.system, true):
            ThemeColors(accent: ThemeColor(hex: "#0A84FF")!, background: ThemeColor(hex: "#1E1E1E")!, foreground: ThemeColor(hex: "#F5F5F7")!)
        case (.paper, false):
            ThemeColors(accent: ThemeColor(hex: "#CC7D5E")!, background: ThemeColor(hex: "#F9F9F7")!, foreground: ThemeColor(hex: "#2D2D2B")!)
        case (.paper, true):
            ThemeColors(accent: ThemeColor(hex: "#D98C6C")!, background: ThemeColor(hex: "#1C1B19")!, foreground: ThemeColor(hex: "#ECEBE6")!)
        case (.graphite, false):
            ThemeColors(accent: ThemeColor(hex: "#6E6E73")!, background: ThemeColor(hex: "#F5F5F7")!, foreground: ThemeColor(hex: "#1D1D1F")!)
        case (.graphite, true):
            ThemeColors(accent: ThemeColor(hex: "#98989D")!, background: ThemeColor(hex: "#1E1E1E")!, foreground: ThemeColor(hex: "#F5F5F7")!)
        case (.ocean, false):
            ThemeColors(accent: ThemeColor(hex: "#2563EB")!, background: ThemeColor(hex: "#F3F6FA")!, foreground: ThemeColor(hex: "#1B2636")!)
        case (.ocean, true):
            ThemeColors(accent: ThemeColor(hex: "#60A5FA")!, background: ThemeColor(hex: "#131A24")!, foreground: ThemeColor(hex: "#E6EDF5")!)
        case (.forest, false):
            ThemeColors(accent: ThemeColor(hex: "#2E7D4F")!, background: ThemeColor(hex: "#F4F7F4")!, foreground: ThemeColor(hex: "#1E2A22")!)
        case (.forest, true):
            ThemeColors(accent: ThemeColor(hex: "#52B77A")!, background: ThemeColor(hex: "#141C17")!, foreground: ThemeColor(hex: "#E4EDE6")!)
        case (.amber, false):
            ThemeColors(accent: ThemeColor(hex: "#D97706")!, background: ThemeColor(hex: "#FAF6F0")!, foreground: ThemeColor(hex: "#2E2418")!)
        case (.amber, true):
            ThemeColors(accent: ThemeColor(hex: "#F59E0B")!, background: ThemeColor(hex: "#1E1913")!, foreground: ThemeColor(hex: "#F3EAE0")!)
        }
    }
}

@MainActor @Observable
package final class Appearance {
    private let defaults: UserDefaults
    package var mode: AppearanceMode {
        didSet { defaults.set(mode.rawValue, forKey: "appearanceMode") }
    }
    package var theme: AppearanceTheme {
        didSet { defaults.set(theme.rawValue, forKey: "appearanceTheme") }
    }
    package var lightOverrides: ColorOverrides {
        didSet { saveOverrides(lightOverrides, key: "appearanceLightOverrides") }
    }
    package var darkOverrides: ColorOverrides {
        didSet { saveOverrides(darkOverrides, key: "appearanceDarkOverrides") }
    }

    package init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = AppearanceMode(rawValue: defaults.string(forKey: "appearanceMode") ?? "") ?? .system
        theme = AppearanceTheme(rawValue: defaults.string(forKey: "appearanceTheme") ?? "") ?? .system
        lightOverrides = Self.loadOverrides(defaults, key: "appearanceLightOverrides")
        darkOverrides = Self.loadOverrides(defaults, key: "appearanceDarkOverrides")
    }

    package var isCustom: Bool {
        !lightOverrides.isEmpty || !darkOverrides.isEmpty
    }

    package func selectTheme(_ newTheme: AppearanceTheme) {
        theme = newTheme
        lightOverrides = ColorOverrides()
        darkOverrides = ColorOverrides()
    }

    package func overrides(isDark: Bool) -> ColorOverrides {
        isDark ? darkOverrides : lightOverrides
    }

    package func colors(isDark: Bool) -> ThemeColors {
        let base = theme.colors(isDark: isDark)
        let custom = overrides(isDark: isDark)
        return ThemeColors(
            accent: custom.accent ?? base.accent,
            background: custom.background ?? base.background,
            foreground: custom.foreground ?? base.foreground
        )
    }

    package func setAccent(_ color: ThemeColor?, isDark: Bool) {
        if isDark { darkOverrides.accent = color } else { lightOverrides.accent = color }
    }

    package func setBackground(_ color: ThemeColor?, isDark: Bool) {
        if isDark { darkOverrides.background = color } else { lightOverrides.background = color }
    }

    package func setForeground(_ color: ThemeColor?, isDark: Bool) {
        if isDark { darkOverrides.foreground = color } else { lightOverrides.foreground = color }
    }

    package func usesSystemAccent(isDark: Bool) -> Bool {
        theme == .system && overrides(isDark: isDark).accent == nil
    }

    package func usesSystemBackground(isDark: Bool) -> Bool {
        theme == .system && overrides(isDark: isDark).background == nil
    }

    package func usesSystemForeground(isDark: Bool) -> Bool {
        theme == .system && overrides(isDark: isDark).foreground == nil
    }

    package func reset() {
        mode = .system
        theme = .system
        lightOverrides = ColorOverrides()
        darkOverrides = ColorOverrides()
    }

    private func saveOverrides(_ overrides: ColorOverrides, key: String) {
        if overrides.isEmpty {
            defaults.removeObject(forKey: key)
        } else if let data = try? JSONEncoder().encode(overrides) {
            defaults.set(data, forKey: key)
        }
    }

    private static func loadOverrides(_ defaults: UserDefaults, key: String) -> ColorOverrides {
        guard let data = defaults.data(forKey: key),
              let decoded = try? JSONDecoder().decode(ColorOverrides.self, from: data) else {
            return ColorOverrides()
        }
        return decoded
    }
}
