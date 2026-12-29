import Foundation

/// Чем работает агент: сам агент, модель, усилие, скорость и доступ.
nonisolated struct Execution: Hashable, Sendable {
    static let standard = "default", fast = "fast"

    var agent: String
    var model: String
    var effort: String
    var tier: String
    var access: String

    init(agent: String, model: String, effort: String, tier: String = standard, access: String = "auto") {
        self.agent = agent
        self.model = model
        self.effort = effort
        self.tier = tier
        self.access = access
    }

    /// Про тред сервер агента не пишет. Без остальных полей bb берёт среднее усилие и доступ «Авто».
    init?(_ raw: JSONValue, agent: String? = nil) {
        guard let agent = raw["providerId"]?.string ?? agent, let model = raw["model"]?.string else { return nil }
        self.init(agent: agent, model: model, effort: raw["reasoningLevel"]?.string ?? "medium",
                  tier: raw["serviceTier"]?.string ?? Self.standard, access: raw["permissionMode"]?.string ?? "auto")
    }

    static func title(access: String) -> String {
        switch access {
        case "accept-edits": "С вопросами"
        case "auto": "Авто"
        case "full": "Полный"
        default: access
        }
    }

    static func note(access: String) -> String? {
        switch access {
        case "accept-edits": "Без спроса только правит файлы"
        case "auto": "Спросит только о рискованном"
        case "full": "Без ограничений и вопросов"
        default: nil
        }
    }
}

/// То, что человек поменял. Остальное остаётся как в треде или проекте.
nonisolated struct ModelPick: Hashable, Sendable {
    var agent: String?
    var model: String?
    var effort: String?
    var tier: String?
    var access: String?

    init(agent: String? = nil, model: String? = nil, effort: String? = nil, tier: String? = nil, access: String? = nil) {
        self.agent = agent
        self.model = model
        self.effort = effort
        self.tier = tier
        self.access = access
    }

    init(_ execution: Execution) {
        self.init(agent: execution.agent, model: execution.model, effort: execution.effort, tier: execution.tier, access: execution.access)
    }

    init?(_ raw: JSONValue) {
        self.init(agent: raw["providerId"]?.string, model: raw["model"]?.string, effort: raw["reasoningLevel"]?.string,
                  tier: raw["serviceTier"]?.string, access: raw["permissionMode"]?.string)
        if self == ModelPick() { return nil }
    }

    func applied(to base: Execution) -> Execution {
        // У другого агента своя скорость.
        let isSameAgent = agent == nil || agent == base.agent
        return Execution(agent: agent ?? base.agent, model: model ?? base.model, effort: effort ?? base.effort,
                         tier: tier ?? (isSameAgent ? base.tier : Execution.standard), access: access ?? base.access)
    }

    /// Поля запроса к bb.
    var fields: [String: JSONValue] {
        ["providerId": agent, "model": model, "reasoningLevel": effort, "serviceTier": tier, "permissionMode": access].compactMapValues { $0.map(JSONValue.string) }
    }

    /// В начатом треде агента не сменить, и такого поля сервер не ждёт.
    var threadFields: [String: JSONValue] { fields.filter { $0.key != "providerId" } }
}

nonisolated struct AgentInfo: Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let effortNames: [String: String]
    let tiers: [String]
    let access: [String]

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, raw["available"]?.bool != false else { return nil }
        self.id = id
        // «Claude Code» и «Grok Build» узнаются по первому слову.
        name = (raw["displayName"]?.string ?? id).split(separator: " ").first.map(String.init) ?? id
        effortNames = Dictionary((raw["reasoningLevels"]?.array ?? []).compactMap { level in
            level["id"]?.string.map { ($0, level["label"]?.string ?? $0) }
        }) { $1 }
        tiers = (raw["serviceTiers"]?.array ?? []).compactMap { $0["id"]?.string }
        access = (raw["capabilities"]?["permissionModes"]?.array ?? []).compactMap(\.string)
    }
}

nonisolated struct AgentModel: Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let efforts: [String]
    let defaultEffort: String?
    let isDefault: Bool
    /// Пусто, если модель принимает все скорости агента.
    private let tiers: [String]?

    init?(_ raw: JSONValue) {
        guard let id = raw["model"]?.string ?? raw["id"]?.string else { return nil }
        self.id = id
        name = raw["displayName"]?.string ?? id
        efforts = (raw["supportedReasoningEfforts"]?.array ?? []).compactMap { $0["reasoningEffort"]?.string }
        defaultEffort = raw["defaultReasoningEffort"]?.string
        isDefault = raw["isDefault"]?.bool ?? false
        tiers = raw["supportedServiceTiers"]?.array?.compactMap { $0["id"]?.string }
    }

    /// Название без номера версии: «Opus 5.6» и «Opus 5.5» — одна семья.
    var family: String {
        name.split { $0 == " " || $0 == "-" }.filter { $0.first?.isNumber != true }.joined(separator: " ").lowercased()
    }

    func allows(tier: String) -> Bool { tier == Execution.standard || tiers?.contains(tier) ?? true }

    /// Усилие, которое модель умеет: прежнее, если подходит, иначе её обычное.
    func effort(keeping current: String) -> String {
        efforts.isEmpty || efforts.contains(current) ? current : defaultEffort ?? efforts[0]
    }
}

/// Агенты машины и модели одного из них.
nonisolated struct ModelCatalog: Hashable, Sendable {
    private static let accessOrder = ["accept-edits", "auto", "full"]
    private static let mainCount = 4

    let agents: [AgentInfo]
    let models: [AgentModel]
    /// Почему моделей нет.
    let failure: String?
    /// Краткие имена вроде «opus» в списке не показываем, но тред мог начаться с такого.
    private let aliases: [AgentModel]
    private let ceiling: String

    init(_ raw: JSONValue) {
        agents = (raw["providers"]?.array ?? []).compactMap(AgentInfo.init)
        models = (raw["models"]?.array ?? []).compactMap(AgentModel.init)
        aliases = (raw["selectedOnlyModels"]?.array ?? []).compactMap(AgentModel.init)
        ceiling = raw["permissionCeiling"]?.string ?? "full"
        failure = raw["modelLoadError"].map { $0["code"]?.string == "missing_executable" ? "Агент не установлен на компьютере" : "Агент не отдал список моделей" }
    }

    func model(_ id: String) -> AgentModel? { models.first { $0.id == id } ?? aliases.first { $0.id == id } }

    /// Свежая модель каждой семьи и та, что выбрана.
    func main(with selected: String) -> [AgentModel] {
        var seen: Set<String> = []
        let main = Array(models.filter { seen.insert($0.family).inserted }.prefix(Self.mainCount))
        guard let selected = model(selected), !main.contains(selected) else { return main }
        return main + [selected]
    }

    func hasOthers(than shown: [AgentModel]) -> Bool { !Set(models).isSubset(of: shown) }

    func hasFast(_ execution: Execution) -> Bool {
        guard agents.first(where: { $0.id == execution.agent })?.tiers.contains(Execution.fast) == true else { return false }
        return model(execution.model)?.allows(tier: Execution.fast) ?? true
    }

    /// Больше, чем разрешает машина, выбрать нельзя.
    func access(of agent: String) -> [String] {
        let modes = agents.first { $0.id == agent }?.access ?? []
        guard let limit = Self.accessOrder.firstIndex(of: ceiling) else { return modes }
        return modes.filter { (Self.accessOrder.firstIndex(of: $0) ?? 0) <= limit }
    }

    func title(effort: String, of agent: String) -> String {
        switch effort {
        case "none": "Нет"
        case "minimal": "Минимальное"
        case "low": "Низкое"
        case "medium": "Среднее"
        case "high": "Высокое"
        case "xhigh": "Очень высокое"
        case "max": "Максимальное"
        default: agents.first { $0.id == agent }?.effortNames[effort] ?? effort.capitalized
        }
    }
}
