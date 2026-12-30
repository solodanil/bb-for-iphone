import Foundation

/// Задача из плагина «Задачи».
nonisolated struct TaskItem: Hashable, Identifiable, Sendable {
    enum Status: String, CaseIterable, Hashable, Sendable {
        case inProgress = "in_progress", inReview = "in_review", todo, backlog, done, canceled

        var title: String {
            switch self {
            case .inProgress: "В работе"
            case .inReview: "На проверке"
            case .todo: "К выполнению"
            case .backlog: "Отложено"
            case .done: "Готово"
            case .canceled: "Отменено"
            }
        }

        var isClosed: Bool { self == .done || self == .canceled }
    }

    enum Priority: String, CaseIterable, Hashable, Sendable {
        case urgent, high, medium, low, none

        var title: String {
            switch self {
            case .urgent: "Срочная"
            case .high: "Высокая"
            case .medium: "Средняя"
            case .low: "Низкая"
            case .none: "Не задана"
            }
        }
    }

    let id: String
    let projectId: String
    let key: String
    let title: String
    let text: String
    let parentId: String?
    var status: Status
    var priority: Priority
    /// День вида 2026-12-30.
    var dueDay: String?

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let project = raw["projectId"]?.string, let title = raw["title"]?.string else { return nil }
        self.id = id
        projectId = project
        self.title = title
        key = raw["key"]?.string ?? ""
        text = (raw["description"]?.string ?? "").trimmingCharacters(in: .whitespacesAndNewlines)
        parentId = raw["parentTaskId"]?.string
        status = raw["status"]?.string.flatMap(Status.init) ?? .todo
        priority = raw["priority"]?.string.flatMap(Priority.init) ?? .none
        dueDay = raw["dueDate"]?.string
    }

    /// Готовое поручение для нового треда.
    var assignment: String { ["Сделай задачу", key.nonEmpty, "«\(title)»"].compactMap(\.self).joined(separator: " ") }
}

nonisolated struct TaskProject: Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    /// Проект bb, к которому привязаны задачи.
    let bbProject: String?

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let name = raw["name"]?.string else { return nil }
        self.id = id
        self.name = name
        bbProject = raw["linkedBbProjectId"]?.string
    }
}

/// Тред, в котором агент делает задачу.
nonisolated struct TaskThread: Hashable, Identifiable, Sendable {
    enum Live: String, Hashable, Sendable { case starting, working, idle, completed, failed }

    let id: String
    let title: String
    let live: Live
    let updatedAt: Date?

    init?(_ raw: JSONValue) {
        guard let id = raw["threadId"]?.string else { return nil }
        self.id = id
        title = raw["title"]?.string?.nonEmpty ?? raw["presetName"]?.string ?? "Тред"
        live = raw["liveStatus"]?.string.flatMap(Live.init) ?? .idle
        updatedAt = raw["updatedAt"]?.isoDate
    }

    var isWorking: Bool { live == .working || live == .starting }

    func note(isWaiting: Bool, now: Date = .now, _ calendar: Calendar = .current) -> String {
        if isWaiting { return "Ждёт ответа" }
        if isWorking { return "Работает" }
        let when = updatedAt.map { " " + Ru.moment($0, now: now, calendar) } ?? ""
        return live == .failed ? "Остановился с ошибкой" + when : "Закончил" + when
    }
}

/// Кому можно поручить задачу: сохранённый в bb набор из модели и настроек.
nonisolated struct TaskPreset: Hashable, Identifiable, Sendable {
    let id: String
    let name: String

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let name = raw["name"]?.string else { return nil }
        self.id = id
        self.name = name
    }
}

nonisolated struct TaskBoard: Hashable, Sendable {
    struct Section: Hashable, Identifiable, Sendable {
        let status: TaskItem.Status
        let tasks: [TaskItem]
        var id: String { status.rawValue }
    }

    var projects: [TaskProject]
    var tasks: [TaskItem]
    /// Работающие треды по задачам.
    var threads: [String: [TaskThread]]
    /// Номера открытых PR по задачам.
    var pulls: [String: Int] = [:]

    init(projects: JSONValue, tasks: JSONValue, meta: JSONValue?) {
        self.projects = (projects["projects"]?.array ?? []).compactMap(TaskProject.init)
        self.tasks = (tasks["tasks"]?.array ?? []).compactMap(TaskItem.init)
        threads = Dictionary((meta?["cards"]?.array ?? []).compactMap { card in
            card["taskId"]?.string.map { ($0, (card["activeThreads"]?.array ?? []).compactMap(TaskThread.init)) }
        }, uniquingKeysWith: +)
    }

    subscript(id: String) -> TaskItem? { tasks.first { $0.id == id } }

    /// «UTF-8» и «GPT-5» похожи на номера задач, но проектов с такими буквами нет.
    func knows(anyOf keys: [String]) -> Bool {
        let prefixes = Set(tasks.compactMap { $0.key.split(separator: "-").first })
        return keys.contains { $0.split(separator: "-").first.map(prefixes.contains) == true }
    }

    func project(of task: TaskItem) -> TaskProject? { projects.first { $0.id == task.projectId } }
    func subtasks(of task: TaskItem) -> [TaskItem] { tasks.filter { $0.parentId == task.id } }

    /// Открытые задачи по разделам. Подзадача живёт внутри своей задачи, пока та открыта.
    func sections(project: String? = nil) -> [Section] {
        let open = tasks.filter { !$0.status.isClosed && (project == nil || $0.projectId == project) }
        let ids = Set(open.map(\.id))
        let top = open.filter { task in task.parentId.map { !ids.contains($0) } ?? true }
        return TaskItem.Status.allCases.compactMap { status in
            let tasks = top.filter { $0.status == status }
            return tasks.isEmpty ? nil : Section(status: status, tasks: tasks)
        }
    }

    /// Задачи к выполнению, привязанные к проекту bb.
    func todo(in bbProject: String) -> [TaskItem] {
        projects.filter { $0.bbProject == bbProject }.flatMap { project in sections(project: project.id).first { $0.status == .todo }?.tasks ?? [] }
    }

    enum Agent: Hashable, Sendable { case working, waiting }

    func agent(on task: TaskItem, waiting: Set<String>) -> Agent? {
        let threads = threads[task.id] ?? []
        if threads.contains(where: { waiting.contains($0.id) }) { return .waiting }
        return threads.contains(where: \.isWorking) ? .working : nil
    }

    /// Вторая строка: номер и одно самое важное о задаче.
    func note(on task: TaskItem, waiting: Set<String>) -> String {
        let fact: String? = switch agent(on: task, waiting: waiting) {
        case .waiting: "агент ждёт ответа"
        case .working: "агент работает"
        case nil: pulls[task.id].map { "PR #\($0)" } ?? (task.priority == .urgent ? "срочная" : task.priority == .high ? "важная" : nil)
        }
        return [task.key.nonEmpty, fact].compactMap(\.self).joined(separator: ", ")
    }
}

/// Правка задачи: одно поле за раз.
nonisolated enum TaskChange: Hashable, Sendable {
    case status(TaskItem.Status)
    case priority(TaskItem.Priority)
    case due(String?)

    var fields: [String: JSONValue] {
        switch self {
        case .status(let status): ["status": .string(status.rawValue)]
        case .priority(let priority): ["priority": .string(priority.rawValue)]
        case .due(let day): ["dueDate": day.map(JSONValue.string) ?? .null]
        }
    }

    func applied(to task: TaskItem) -> TaskItem {
        var task = task
        switch self {
        case .status(let status): task.status = status
        case .priority(let priority): task.priority = priority
        case .due(let day): task.dueDay = day
        }
        return task
    }
}
