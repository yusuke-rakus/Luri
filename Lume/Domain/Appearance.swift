import Foundation
import Observation

package enum AppearanceMode: String, CaseIterable {
    case system = "システムに合わせる", light = "ライト", dark = "ダーク"
}
package enum Palette: String, CaseIterable {
    case system = "システム", graphite = "グラファイト", ocean = "オーシャン", forest = "フォレスト", amber = "アンバー"
}

@MainActor @Observable
package final class Appearance {
    private let defaults: UserDefaults
    package var mode: AppearanceMode { didSet { defaults.set(mode.rawValue, forKey: "appearanceMode") } }
    package var palette: Palette { didSet { defaults.set(palette.rawValue, forKey: "palette") } }

    package init(_ defaults: UserDefaults = .standard) {
        self.defaults = defaults
        mode = AppearanceMode(rawValue: defaults.string(forKey: "appearanceMode") ?? "") ?? .system
        palette = Palette(rawValue: defaults.string(forKey: "palette") ?? "") ?? .system
    }

    package func reset() { mode = .system; palette = .system }
}
