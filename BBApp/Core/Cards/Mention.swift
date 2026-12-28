import Foundation

/// Плашка в строке: тред или сообщение в нём, проект, задача, PR. Едет по тексту обычной ссылкой со своей схемой.
nonisolated enum Mention: Hashable, Sendable {
    case thread(String, message: Int?)
    case project(String)
    /// Номер вида BBI-21.
    case task(String, TaskItem.Status?)
    case pull(PullReference, PullSummary.State?)

    static let threadScheme = "bb-thread", projectScheme = "bb-project", taskScheme = "bb-task", pullScheme = "bb-pull"

    init?(_ url: URL) {
        guard let parts = URLComponents(url: url, resolvingAgainstBaseURL: false), !parts.path.isEmpty else { return nil }
        func query(_ name: String) -> String? { parts.queryItems?.first { $0.name == name }?.value }
        switch parts.scheme {
        case Self.threadScheme: self = .thread(parts.path, message: query("msg").flatMap(Int.init))
        case Self.projectScheme: self = .project(parts.path)
        case Self.taskScheme: self = .task(parts.path, query("status").flatMap(TaskItem.Status.init))
        case Self.pullScheme:
            let path = parts.path.split(separator: "/").map(String.init)
            guard path.count == 3, let number = Int(path[2]) else { return nil }
            self = .pull(PullReference(repo: path[0] + "/" + path[1], number: number), query("state").flatMap(PullSummary.State.init))
        default: return nil
        }
    }

    var link: String {
        switch self {
        case .thread(let id, let message): "\(Self.threadScheme):\(id)" + (message.map { "?msg=\($0)" } ?? "")
        case .project(let id): "\(Self.projectScheme):\(id)"
        case .task(let key, let status): "\(Self.taskScheme):\(key)" + (status.map { "?status=\($0.rawValue)" } ?? "")
        case .pull(let pull, let state): "\(Self.pullScheme):\(pull.repo)/\(pull.number)" + (state.map { "?state=\($0.rawValue)" } ?? "")
        }
    }

    /// Серое слово после названия.
    var note: String? {
        switch self {
        case .thread(_, let message): message == nil ? nil : "сообщение"
        case .project, .task: nil
        case .pull(_, let state): state?.title
        }
    }
}

nonisolated struct PullReference: Hashable, Sendable {
    let repo: String
    let number: Int

    init(repo: String, number: Int) {
        self.repo = repo
        self.number = number
    }

    /// Адрес самого PR. Ссылка на файлы или на отдельный комментарий остаётся ссылкой: плашка потеряла бы место.
    init?(_ address: some StringProtocol) {
        guard let match = String(address).wholeMatch(of: /https?:\/\/(?:www\.)?github\.com\/([\w.-]+\/[\w.-]+)\/pull\/([1-9]\d{0,8})\/?/),
              let number = Int(match.output.2) else { return nil }
        self.init(repo: String(match.output.1), number: number)
    }

    var url: URL? { URL(string: "https://github.com/\(repo)/pull/\(number)") }
    /// Пока название не загрузилось.
    var name: String { "\(repo.split(separator: "/").last.map(String.init) ?? repo) #\(number)" }
}

nonisolated struct PullSummary: Hashable, Sendable {
    enum State: String, Hashable, Sendable {
        case open, draft, merged, closed

        var title: String {
            switch self {
            case .open: "открыт"
            case .draft: "черновик"
            case .merged: "слит"
            case .closed: "закрыт"
            }
        }
    }

    let title: String
    let state: State

    init(title: String, state: State) {
        self.title = title
        self.state = state
    }

    init?(_ raw: JSONValue) {
        guard let title = raw["title"]?.string, let state = (raw["state"]?.string?.lowercased()).flatMap(State.init) else { return nil }
        self.init(title: title, state: state)
    }
}

/// Откуда плашки берут названия.
nonisolated struct ChatNames {
    var thread: (String) -> String? = { _ in nil }
    var project: (String) -> String? = { _ in nil }
    var task: (String) -> TaskItem? = { _ in nil }
    var pull: (PullReference) -> PullSummary? = { _ in nil }
    /// В пузыре человека строка короче, и названия тоже.
    var isNarrow = false

    /// Плашка с известными подробностями и её название. Длинное обрезаем, чтобы она не рвалась между строками.
    /// Второй раз в том же сообщении задаче хватает номера.
    func label(_ mention: Mention, isRepeated: Bool = false) -> (mention: Mention, title: String?) {
        switch mention {
        case .thread(let id, let message):
            return (mention, thread(id).map { Self.short($0, message == nil ? wide(28) : isNarrow ? 11 : 22) })
        case .project(let id):
            return (mention, project(id).map { Self.short($0, wide(28)) })
        case .task(let key, _):
            guard let task = task(key) else { return (mention, nil) }
            return (.task(key, task.status), isRepeated ? key : Self.short("\(key) \(task.title)", wide(28)))
        case .pull(let pull, _):
            guard let summary = self.pull(pull) else { return (mention, Self.short(pull.name, wide(28))) }
            return (.pull(pull, summary.state), Self.short("#\(pull.number) \(summary.title)", isNarrow ? 17 : 24))
        }
    }

    private func wide(_ limit: Int) -> Int { isNarrow ? 20 : limit }

    /// Режем по словам, а слово рвём, только когда без него от названия мало что остаётся.
    static func short(_ title: String, _ limit: Int) -> String {
        let line = title.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard line.count > limit else { return line }
        var start = line.prefix(limit - 1)
        if line[start.endIndex] != " ", let space = start.lastIndex(of: " "), line.distance(from: line.startIndex, to: space) * 2 > limit { start = line[..<space] }
        return start.trimmingCharacters(in: .whitespaces.union(CharacterSet(charactersIn: ".,:;-–—"))) + "…"
    }
}
