enum UpdatePolicy {
    enum Action: Equatable { case create, replace, refuse }

    static func action(exists: Bool, isMatchingBundle: Bool, running: Bool,
                       expected: String?, current: String) -> Action {
        guard !running, expected == nil || expected == current else { return .refuse }
        if !exists { return .create }
        return isMatchingBundle ? .replace : .refuse
    }
}
