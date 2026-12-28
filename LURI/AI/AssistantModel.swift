package struct AssistantModel: Sendable, Identifiable {
    package let id: String
    package let name: String
    package let isDefault: Bool
    package let efforts: [String]
    package let defaultEffort: String

    init?(_ entry: [String: Any]) {
        guard entry["hidden"] as? Bool != true,
              (entry["inputModalities"] as? [String])?.contains("image") == true,
              let id = entry["model"] as? String, !id.isEmpty,
              let defaultEffort = entry["defaultReasoningEffort"] as? String, !defaultEffort.isEmpty,
              let options = entry["supportedReasoningEfforts"] as? [[String: Any]] else { return nil }
        let efforts = options.compactMap { $0["reasoningEffort"] as? String }.filter { !$0.isEmpty && $0 != "persistent" }
        guard efforts.contains(defaultEffort) else { return nil }
        self.id = id
        name = entry["displayName"] as? String ?? id
        isDefault = entry["isDefault"] as? Bool == true
        self.efforts = efforts
        self.defaultEffort = defaultEffort
    }
}

package struct InferenceSettings: Sendable, Equatable {
    package var model: String?
    package var effort: String?

    package init(model: String? = nil, effort: String? = nil) {
        self.model = model
        self.effort = effort
    }

    package func selectedModel(in models: [AssistantModel]) -> AssistantModel? {
        if let model { return models.first { $0.id == model } }
        return models.first(where: \.isDefault) ?? models.first
    }

    package func resolved(in models: [AssistantModel]) -> (model: String, effort: String)? {
        guard let selected = selectedModel(in: models) else { return nil }
        let level = effort ?? selected.defaultEffort
        guard selected.efforts.contains(level) else { return nil }
        return (selected.id, level)
    }
}
