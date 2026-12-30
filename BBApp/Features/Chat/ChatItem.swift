import Foundation

/// То, что видно в чате: сообщения и свёрнутая между ними работа агента.
nonisolated struct ChatItem: Hashable, Identifiable, Sendable {
    enum Content: Hashable, Sendable {
        case user(text: String, files: [RemoteFile], isPending: Bool)
        /// Написал агент другого треда: родитель сабтреду или наоборот.
        case agent(text: String, files: [RemoteFile], sender: String?)
        case assistant(text: String, isFinal: Bool)
        case work(summary: String, steps: [WorkStep])
        /// Законченный ход: всё до последнего ответа убрано под строку «Работал 12 минут».
        case turn(title: String, items: [ChatItem])
        case failure(title: String, detail: String?)
        case note(String)
        case subthread(SubthreadEvent)
    }

    let id: String
    let content: Content
    var edit: MessageEdit?
    /// Когда ответ написан.
    var date: Date?

    /// С этого начинается ход. Сообщение другого агента начинает его так же, как сообщение человека.
    var isUser: Bool {
        switch content {
        case .user, .agent: true
        default: false
        }
    }
    var isAnswer: Bool { if case .assistant = content { true } else { false } }

    /// Сам этот кусок или что-то внутри свёрнутого хода.
    func holds(_ id: String) -> Bool {
        if case .turn(_, let items) = content { self.id == id || items.contains { $0.holds(id) } } else { self.id == id }
    }
}

nonisolated struct ChatFeed: Hashable, Sendable {
    struct Live: Hashable, Sendable {
        let title: String
        let startedAt: Date?
    }

    /// Где лежит сообщение из ссылки.
    struct Place: Hashable, Sendable {
        let item: String
        /// Вопрос, с которого начался его ход: пока ход свёрнут, сообщения не видно.
        let question: String?
    }

    private(set) var items: [ChatItem] = []
    private(set) var live: Live?
    /// После остановки агент больше ничего не написал.
    private(set) var isStopped = false

    init(rows: [TimelineRow], isWorking: Bool, isThinking: Bool = false, project: String = AppModel.personalProject, unfolded: Set<String> = []) {
        var turn: [TimelineRow] = []
        var question: TimelineRow?
        // bb перематывает историю к концу прошлого ответа, а у остановленного ответа такой точки нет.
        var followsStop = false
        func close(isActive: Bool) {
            if let question { items.append(Self.userItem(question, project: project, isEditable: !followsStop)) }
            items += Self.answer(turn, startedAt: question?.moment, isActive: isActive, folds: question.map { !unfolded.contains($0.id) } ?? true)
            turn = []
        }
        for row in Self.flattened(rows) {
            // Служебные вставки bb агенту приходят от лица пользователя, но написал их не он.
            if row.userText != nil, row.raw["initiator"]?.string != "system" {
                if question != nil || !turn.isEmpty { close(isActive: false) }
                question = row
                followsStop = isStopped
                isStopped = false
            } else {
                turn.append(row)
                if row.raw["operationKind"]?.string == "thread-interrupted" { isStopped = true } else if row.kind == "conversation" { isStopped = false }
            }
        }
        let running = turn.last { $0.kind == "work" && $0.raw["status"]?.string == "pending" }.flatMap(WorkStep.init)
        let startedAt = question?.moment ?? turn.first?.moment
        close(isActive: isWorking)
        if isWorking { live = Live(title: running?.title ?? (isThinking ? "Думает" : "Работает"), startedAt: startedAt) }
    }

    private static func userItem(_ row: TimelineRow, project: String, isEditable: Bool) -> ChatItem {
        let attachments = row.raw["attachments"]
        // Полный путь ведёт на машину агента, короткий лежит среди вложений проекта.
        func place(_ path: String) -> RemoteFile.Place { path.hasPrefix("/") ? .thread(row.raw["threadId"]?.string ?? "") : .project(project) }
        func paths(_ key: String) -> [String] { (attachments?[key]?.array ?? []).compactMap(\.string) }
        let details = attachments?["localFileDetails"]?.array ?? []
        let web = paths("imageUrls").compactMap { path in URL(string: path).map { RemoteFile(place: .web($0), path: path, name: $0.lastPathComponent.nonEmpty) } }
        let images = paths("localImagePaths").map { RemoteFile(place: place($0), path: $0) }
        let files = paths("localFilePaths").map { path in
            let detail = details.first { $0["path"]?.string == path }
            return RemoteFile(place: place(path), path: path, name: detail?["name"]?.string, size: detail?["sizeBytes"]?.int)
        }
        let all = (web + images + files).map { $0.mentioned(at: row.moment) }
        if let text = row.agentText {
            return ChatItem(id: row.id, content: .agent(text: text, files: all, sender: row.raw["senderThreadId"]?.string))
        }
        return ChatItem(id: row.id, content: .user(text: row.userText ?? "", files: all,
                                                   isPending: row.raw["turnRequest"]?["status"]?.string == "pending"),
                        edit: isEditable ? row.edit : nil)
    }

    private static func answer(_ rows: [TimelineRow], startedAt: Date?, isActive: Bool, folds: Bool) -> [ChatItem] {
        var items: [ChatItem] = []
        var work: [TimelineRow] = []
        /// Первый шаг группы, даже если он ещё идёт: по нему раскрытую группу узнают, когда он закончится и встанет перед остальными.
        var start: String?
        func flush() {
            defer { (work, start) = ([], nil) }
            let steps = work.compactMap(WorkStep.init)
            guard let start, !steps.isEmpty else { return }
            items.append(ChatItem(id: "work-" + start, content: .work(summary: WorkSummary(work).text, steps: steps)))
        }
        for row in rows {
            switch (row.kind, row.raw["role"]?.string, row.raw["systemKind"]?.string) {
            case ("conversation", "assistant", _):
                guard let text = row.raw["text"]?.string, !text.isEmpty else { continue }
                flush()
                items.append(ChatItem(id: row.id, content: .assistant(text: text, isFinal: false), date: row.moment))
            case ("conversation", _, _):
                let events = row.subthreadEvents
                guard !events.isEmpty else { continue }
                flush()
                for (index, event) in events.enumerated() {
                    items.append(ChatItem(id: index == 0 ? row.id : "\(row.id)-\(index)", content: .subthread(event)))
                }
            case ("system", _, "error"):
                flush()
                items.append(ChatItem(id: row.id, content: .failure(title: "Агент остановился", detail: row.raw["detail"]?.string ?? row.raw["title"]?.string)))
            case ("system", _, _):
                guard let note = note(row) else { continue }
                flush()
                items.append(ChatItem(id: row.id, content: .note(note)))
            case ("turn", _, _):
                // Ход, который сервер сам свернул: шагов в нём нет, известно только время.
                flush()
                items.append(ChatItem(id: row.id, content: .turn(title: worked(from: row.raw["startedAt"]?.date, to: row.raw["completedAt"]?.date), items: [])))
            default:
                start = start ?? row.id
                // Незаконченный шаг виден в живой строке внизу.
                if isActive, row.raw["status"]?.string == "pending" { continue }
                work.append(row)
            }
        }
        flush()
        guard !isActive, let last = items.lastIndex(where: { if case .assistant = $0.content { true } else { false } }),
              case .assistant(let text, _) = items[last].content else { return items }
        items[last] = ChatItem(id: items[last].id, content: .assistant(text: text, isFinal: true), date: items[last].date)
        let body = Array(items[..<last])
        guard folds, body.contains(where: { if case .work = $0.content { true } else { false } }) else { return items }
        let title = worked(from: startedAt ?? rows.first?.moment, to: rows.last?.end)
        return [ChatItem(id: "turn-" + body[0].id, content: .turn(title: title, items: body))] + items[last...]
    }

    /// Заметные события треда; размышления и служебные операции не показываем.
    private static func note(_ row: TimelineRow) -> String? {
        switch row.raw["operationKind"]?.string {
        case "compaction": "Сжал историю, чтобы продолжить"
        case "context-clear": "Контекст очищен"
        case "thread-interrupted": "Остановлено"
        case "warning", "deprecation": row.raw["title"]?.string
        default: nil
        }
    }

    private static func worked(from start: Date?, to end: Date?) -> String {
        guard let start, let end, end > start else { return "Работал" }
        let seconds = Int(end.timeIntervalSince(start).rounded())
        return switch seconds {
        case ..<60: "Работал " + plural(max(1, seconds), "секунду", "секунды", "секунд")
        case ..<3600: "Работал " + plural(seconds / 60, "минуту", "минуты", "минут")
        default: "Работал \(seconds / 3600) ч" + (seconds % 3600 >= 60 ? " \(seconds % 3600 / 60) мин" : "")
        }
    }

    static func place(of message: Int, in rows: [TimelineRow]) -> Place? {
        var question: String?, collapsed: Place?
        for row in flattened(rows) {
            if row.userText != nil, row.raw["initiator"]?.string != "system" { question = row.id }
            if row.raw["messageSeq"]?.int == message { return Place(item: row.id, question: question) }
            // Ход, который свернул сервер: само сообщение внутри, но показать можно только строку хода.
            if row.kind == "turn", row.sourceSeqStart <= message, message <= row.sourceSeqEnd { collapsed = Place(item: row.id, question: question) }
        }
        return collapsed
    }

    private static func flattened(_ rows: [TimelineRow]) -> [TimelineRow] {
        rows.flatMap { row in
            row.kind == "turn" && row.raw["children"] != nil ? flattened(TimelineRow.rows(from: row.raw["children"])) : [row]
        }
    }
}

private nonisolated extension TimelineRow {
    var end: Date? { raw["completedAt"]?.date ?? raw["createdAt"]?.date ?? moment }
}

nonisolated struct WorkStep: Hashable, Identifiable, Sendable {
    let id: String
    let icon: String
    let title: String
    let detail: String?
    /// Команда и конец её вывода, видны по нажатию.
    let command: String?
    let output: String?
    let isFailed: Bool
    /// Картинка, которую агент смотрел.
    let image: RemoteFile?

    init?(_ row: TimelineRow) {
        let raw = row.raw
        let presentation = raw["presentation"]
        guard presentation?["suppress"]?.bool != true else { return nil }
        let label = presentation?["title"]?.string
        let isDone = raw["status"]?.string != "pending"
        let path = raw["path"]?.string.map(Self.fileName) ?? "файл"
        var detail = presentation?["detail"]?.string
        var command: String?
        let icon: String, name: String?
        switch raw["workKind"]?.string {
        case "command":
            (icon, name) = ("ui-terminal", raw["description"]?.string ?? label ?? raw["command"]?.string)
            command = raw["command"]?.string
            detail = nil
        case "tool":
            (icon, name) = ("glyph-wrench", label ?? raw["toolName"]?.string.map(Self.toolName))
        case "file-change":
            let file = (raw["change"]?["movePath"] ?? raw["change"]?["path"])?.string.map(Self.fileName)
            (icon, name) = ("glyph-pencil", file)
            if let stats = raw["change"]?["diffStats"], let added = stats["added"]?.int, let removed = stats["removed"]?.int, added + removed > 0 {
                detail = "+\(added) −\(removed)"
            }
        case "file-read": (icon, name) = ("glyph-file", (isDone ? "Прочитал " : "Читает ") + path)
        case "image-view": (icon, name) = ("glyph-image", (isDone ? "Посмотрел " : "Смотрит ") + path)
        case "image-generation":
            (icon, name) = ("glyph-image", isDone ? "Нарисовал картинку" : "Рисует картинку")
            detail = raw["error"]?.string ?? raw["prompt"]?.string
        case "search": (icon, name) = ("ui-search", (isDone ? "Искал " : "Ищет ") + "«\(raw["query"]?.string ?? "")»")
        case "web-search": (icon, name) = ("ui-globe", (isDone ? "Искал " : "Ищет ") + "«\(raw["queries"]?.array?.first?.string ?? "")»")
        case "web-fetch": (icon, name) = ("ui-globe", (isDone ? "Открыл " : "Открывает ") + (raw["url"]?.string.flatMap { URL(string: $0)?.host() } ?? "страницу"))
        case "delegation":
            (icon, name) = ("ui-agent", label ?? raw["description"]?.string ?? "Помощник")
            detail = Self.took(raw).map { "Закончил за \($0)" }
        case "workflow":
            (icon, name) = ("glyph-workflow", raw["workflowName"]?.string ?? raw["description"]?.string ?? label)
            detail = raw["error"]?.string ?? raw["summary"]?.string
        case "plan-steps":
            let steps = raw["steps"]?.array ?? []
            let done = steps.count { $0["status"]?.string == "completed" }
            (icon, name) = ("ui-tasks", "План: \(done) из \(steps.count)")
            detail = steps.first { $0["status"]?.string != "completed" }?["step"]?.string
        case "approval": (icon, name) = ("glyph-user", label ?? "Спросил разрешение")
        case "question":
            (icon, name) = ("glyph-user", isDone ? "Задал вопрос" : "Ждёт ответа")
            detail = raw["questions"]?.array?.first?["prompt"]?.string
        case "form": (icon, name) = ("glyph-user", raw["title"]?.string ?? label)
        default: (icon, name) = ("glyph-wrench", label ?? raw["title"]?.string ?? raw["description"]?.string ?? "Шаг")
        }
        guard let line = Self.firstLine(name) else { return nil }
        id = row.id
        self.icon = icon
        title = line
        self.detail = Self.firstLine(detail)
        self.command = command
        output = raw["output"]?.string.flatMap { text in
            let lines = text.split(whereSeparator: \.isNewline).suffix(6)
            return lines.isEmpty ? nil : lines.map { String($0.prefix(200)) }.joined(separator: "\n")
        }
        isFailed = raw["status"]?.string == "error"
        image = if raw["workKind"]?.string == "image-view", let path = raw["path"]?.string, path.hasPrefix("/"), let thread = raw["threadId"]?.string {
            RemoteFile(place: .thread(thread), path: path).mentioned(at: row.moment)
        } else { nil }
    }

    private static func firstLine(_ text: String?) -> String? {
        text?.split(whereSeparator: \.isNewline).first.map { String($0.prefix(300)) }
    }

    /// mcp__figma__get_screenshot → «figma: get screenshot».
    private static func toolName(_ raw: String) -> String {
        let parts = raw.components(separatedBy: "__")
        guard parts.first == "mcp", parts.count > 2 else { return raw }
        return parts[1] + ": " + parts[2...].joined(separator: " ").replacingOccurrences(of: "_", with: " ")
    }

    private static func took(_ raw: JSONValue) -> String? {
        guard let start = raw["startedAt"]?.date, let end = raw["completedAt"]?.date, end > start else { return nil }
        let seconds = Int(end.timeIntervalSince(start))
        return seconds < 60 ? plural(max(1, seconds), "секунду", "секунды", "секунд") : plural(seconds / 60, "минуту", "минуты", "минут")
    }

    private static func fileName(_ path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }
}

/// «Выполнил 6 команд, прочитал 3 файла»: порядок такой, в каком началась работа.
nonisolated struct WorkSummary {
    let text: String

    init(_ rows: [TimelineRow]) {
        var order: [Kind] = []
        var counts: [Kind: Int] = [:]
        var paths: [Kind: Set<String>] = [:]
        func note(_ kind: Kind, path: String? = nil) {
            if counts[kind] == nil { order.append(kind); counts[kind] = 0 }
            if let path, !paths[kind, default: []].insert(path).inserted { return }
            counts[kind, default: 0] += 1
        }
        for row in rows {
            let raw = row.raw
            switch raw["workKind"]?.string {
            case "command":
                let intents = (raw["activityIntents"]?.array ?? []).filter { $0["type"]?.string != "unknown" }
                if intents.isEmpty { note(.command) }
                for intent in intents {
                    switch intent["type"]?.string {
                    case "read": note(.read, path: intent["path"]?.string ?? intent["name"]?.string)
                    case "search": note(.search)
                    default: note(.list)
                    }
                }
            case "file-read", "image-view": note(.read, path: raw["path"]?.string)
            case "search": note(.search)
            case "file-change":
                // Провайдеры называют правку по-разному: add, create_file, removed. bb сверяет по корню.
                let name = raw["change"]?["movePath"] == nil ? raw["change"]?["kind"]?.string?.lowercased() ?? "" : ""
                let kind: Kind = if name.contains("add") || name.contains("create") { .create }
                    else if name.contains("delete") || name.contains("remove") { .delete }
                    else { .edit }
                note(kind, path: raw["change"]?["movePath"]?.string ?? raw["change"]?["path"]?.string)
            case "web-search": note(.web)
            case "web-fetch": note(.page, path: raw["url"]?.string)
            case "question", "form": note(.ask)
            case "delegation": note(.delegate)
            case "plan-steps": note(.plan)
            default: note(.tool)
            }
        }
        let line = order.map { $0.phrase(counts[$0] ?? 0) }.joined(separator: ", ")
        text = line.prefix(1).uppercased() + line.dropFirst()
    }

    private enum Kind {
        case command, read, search, list, create, edit, delete, web, page, delegate, plan, ask, tool

        func phrase(_ count: Int) -> String {
            switch self {
            case .command: "выполнил " + some(count, "команду", "команды", "команд")
            case .read: "прочитал " + some(count, "файл", "файла", "файлов")
            case .search: count == 1 ? "искал" : "искал " + plural(count, "раз", "раза", "раз")
            case .list: "посмотрел " + some(count, "папку", "папки", "папок")
            case .create: "создал " + some(count, "файл", "файла", "файлов")
            case .edit: "изменил " + some(count, "файл", "файла", "файлов")
            case .delete: "удалил " + some(count, "файл", "файла", "файлов")
            case .web: count == 1 ? "искал в сети" : "искал в сети " + plural(count, "раз", "раза", "раз")
            case .page: "открыл " + some(count, "страницу", "страницы", "страниц")
            case .ask: "задал " + some(count, "вопрос", "вопроса", "вопросов")
            case .delegate: "поручил " + some(count, "задачу", "задачи", "задач")
            case .plan: "обновил план"
            case .tool: "вызвал " + some(count, "инструмент", "инструмента", "инструментов")
            }
        }

        private func some(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
            count == 1 ? one : plural(count, one, few, many)
        }
    }
}

nonisolated func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
    let word = switch (count % 100, count % 10) {
    case (11...14, _): many
    case (_, 1): one
    case (_, 2...4): few
    default: many
    }
    return "\(count) \(word)"
}
