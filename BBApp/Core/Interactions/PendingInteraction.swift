import Foundation

/// То, на чём остановился агент: вопрос, запрос разрешения или план.
nonisolated struct PendingInteraction: Hashable, Identifiable, Sendable {
    struct Option: Hashable, Identifiable, Sendable {
        let value: String
        let label: String
        let detail: String?
        /// Как выглядит вариант.
        var picture: Picture?
        var id: String { value }
    }

    /// Картинка из вопроса плагина «Решения». По одному id содержимое не меняется.
    struct Picture: Hashable, Identifiable, Sendable {
        let id: String
        /// Подпись картинки или название варианта: его читает VoiceOver и показывает просмотр.
        let title: String
        var caption: String?
    }

    struct Question: Hashable, Identifiable, Sendable {
        let id: String
        let prompt: String
        let options: [Option]
        let isMultiple: Bool
        let allowsText: Bool
        let isRequired: Bool
        /// Вариант, который советует агент: он выбран заранее.
        var recommended: String?
        /// Картинки к самому вопросу.
        var pictures: [Picture] = []
        /// Вопрос и пояснения написаны в Markdown. Названия вариантов всегда простой текст.
        var isMarkdown = false

        /// Вопрос без разметки: для одной строки и уведомления.
        var title: String { plain(prompt) }
        /// Картинки вопроса и вариантов по порядку.
        var allPictures: [Picture] { pictures + options.compactMap(\.picture) }

        /// Подсказка в поле своего ответа.
        var fieldHint: String { options.isEmpty ? "Свой ответ" : "Свой ответ или уточнение" }

        func plain(_ text: String) -> String { isMarkdown ? text.withoutMarkdown : text }
    }

    struct Approval: Hashable, Sendable {
        enum Decision: String, Hashable, Sendable { case once = "allow_once", session = "allow_for_session", always, deny }

        let title: String
        /// Команда или вызов инструмента: то, что выполнится, дословно.
        let command: String?
        let details: [String]
        let decisions: [Decision]
        /// Агент скрыл часть параметров, в `details` названо только их число.
        var isPartial = false
        fileprivate var grants: [Decision: JSONValue] = [:]
        /// Готовые ответы, если форму разрешения придумал плагин.
        fileprivate var replies: [Decision: JSONValue] = [:]
    }

    struct Plan: Hashable, Sendable {
        let title: String
        let text: String
        let approval: Approval
    }

    /// Поля, которые просит заполнить плагин: ключи, данные для MCP-сервера, условия подключения.
    struct Form: Hashable, Sendable {
        enum Value: Hashable, Sendable { case text(String), flag(Bool), picked([String]) }

        struct Limits: Hashable, Sendable {
            var min: Double?
            var max: Double?
        }

        struct Field: Hashable, Identifiable, Sendable {
            enum Kind: Hashable, Sendable {
                /// `isDotenv`: значение ляжет в файл .env, а туда помещается не всякая строка.
                case secret(limit: Int, isDotenv: Bool)
                case text(format: String?, Limits)
                case number(isWhole: Bool, Limits)
                case flag
                case choice([Option])
                case choices([Option], Limits)
            }

            let name: String
            let title: String
            var note: String?
            var placeholder: String?
            let kind: Kind
            var isRequired = true
            var initial: Value?
            var id: String { name }
        }

        struct Row: Hashable, Sendable {
            let label: String
            let value: String
            let detail: String?
            let isCode: Bool
        }

        fileprivate enum Reply: Hashable, Sendable {
            /// Значения полей и то, что плагин просит вернуть вместе с ними.
            case values([String: JSONValue])
            case elicitation
            /// Подтверждение: номер условий зависит от выбранных полей.
            case approval(proposal: String, digest: String, choices: [[String: String]])
        }

        let title: String
        var text: String?
        /// Файл, в который запишутся значения.
        var file: String?
        var rows: [Row] = []
        var warnings: [String] = []
        var fields: [Field] = []
        /// Страница, которую просят открыть вместо заполнения полей.
        var link: URL?
        let submit: String
        fileprivate let reply: Reply
    }

    /// Куда уходит ответ: вопросы агента и плагинов сервер принимает по разным адресам.
    enum Route: String, Hashable, Sendable { case resolve, respond }

    enum Content: Hashable, Sendable {
        case questions(context: String?, [Question])
        case approval(Approval)
        case plan(Plan)
        case form(Form)
        /// Форма, которую умеет нарисовать только веб-версия.
        case unsupported(title: String)
    }

    struct Answer: Hashable, Sendable {
        var selected: [String] = []
        var text: String?
    }

    let id: String
    let threadId: String
    let content: Content
    /// Ответ уже отправлен, агент его забирает.
    let isResolving: Bool
    /// Номер решения в плагине «Решения»: ответ на него принимает сам плагин.
    let decisionId: String?
    let route: Route
    /// Ответ «нет», если плагин ждёт его сам. Без него вопрос просто закрываем.
    let refusal: JSONValue?
    /// Форму прислал плагин через сеанс агента: такой ответ сервер ждёт в своей обёртке.
    private let isExtension: Bool

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let thread = raw["threadId"]?.string, let payload = raw["payload"],
              ["pending", "resolving"].contains(raw["status"]?.string ?? "pending") else { return nil }
        self.id = id
        threadId = thread
        isResolving = raw["status"]?.string == "resolving"
        let title = payload["title"]?.string ?? "Агент ждёт ответа"
        let kind = payload["kind"]?.string ?? ""
        let parsed: Parsed?
        switch kind {
        case "user_question":
            let questions = (payload["questions"]?.array ?? []).compactMap(Question.init)
            // Без одного из вопросов сервер ответ не примет, поэтому непонятный вопрос не прячем.
            parsed = questions.isEmpty || questions.count != payload["questions"]?.array?.count ? nil : (.questions(context: nil, questions), nil, nil)
        case "approval":
            parsed = Self.approval(payload).map { ($0, nil, nil) }
        case "plugin":
            let origin = raw["origin"]
            parsed = Self.plugin("\(origin?["pluginId"]?.string ?? "")/\(origin?["rendererId"]?.string ?? "")", payload["data"] ?? [:])
        default:
            parsed = Self.plugin(kind, payload["data"] ?? [:])
        }
        content = parsed?.content ?? .unsupported(title: title)
        decisionId = parsed?.decision
        let route: Route = kind == "plugin" ? .respond : .resolve, isExtension = kind.contains("/")
        self.route = route
        self.isExtension = isExtension
        refusal = parsed?.refusal.map { Self.wrapped($0, route, isExtension: isExtension) }
    }

    /// Одна строка для карточки на главном экране.
    var summary: String {
        switch content {
        case .questions(_, let questions): questions.first?.title ?? "Ждёт вашего ответа"
        case .approval(let approval): approval.command.map { "\(approval.title) \($0)" } ?? approval.title
        case .plan(let plan): plan.title
        case .form(let form): form.summary
        case .unsupported(let title): title
        }
    }

    // MARK: Ответ

    /// Чем отвечать на выбор: тело запроса по адресу `route`.
    func resolution(_ answers: [String: Answer]) -> JSONValue {
        let body = answers.compactMapValues { answer -> JSONValue? in
            guard !answer.selected.isEmpty || answer.text != nil else { return nil }
            var item: [String: JSONValue] = ["selected": .array(answer.selected.map(JSONValue.string))]
            if let text = answer.text { item["freeText"] = .string(text) }
            return .object(item)
        }
        if route == .resolve, !isExtension { return ["kind": "user_answer", "answers": .object(body)] }
        return wrapped(["answers": .object(body)])
    }

    func resolution(_ decision: Approval.Decision) -> JSONValue {
        let approval: Approval? = switch content {
        case .approval(let approval): approval
        case .plan(let plan): plan.approval
        default: nil
        }
        if let reply = approval?.replies[decision] { return wrapped(reply) }
        guard decision != .deny else { return ["decision": "deny"] }
        return ["decision": .string(decision.rawValue), "grantedPermissions": approval?.grants[decision] ?? .null]
    }

    /// Ответ в форме плагина «Решения»: номер варианта с единицы и свои слова.
    func decisionAnswer(_ answers: [String: Answer]) -> JSONValue {
        guard case .questions(_, let questions) = content else { return .null }
        return ["answers": .array(questions.map { question in
            let answer = answers[question.id]
            let choice = answer?.selected.first.flatMap(Int.init)
            return ["choice": choice.map(JSONValue.int) ?? .null, "comment": .string(answer?.text ?? "")]
        })]
    }

    func resolution(_ input: InputForm) -> JSONValue { wrapped(input.answer) }

    private func wrapped(_ value: JSONValue) -> JSONValue { Self.wrapped(value, route, isExtension: isExtension) }

    private static func wrapped(_ value: JSONValue, _ route: Route, isExtension: Bool) -> JSONValue {
        if route == .respond { return ["value": value] }
        return isExtension ? ["kind": "request_answer", "value": value] : value
    }

    // MARK: Разбор форм плагинов

    private typealias Parsed = (content: Content, decision: String?, refusal: JSONValue?)

    private static func plugin(_ name: String, _ data: JSONValue) -> Parsed? {
        switch name {
        case "ask-owner/decision":
            guard let id = data["id"]?.string, let questions = all(data["ask"]?["questions"], { Question(decision: $0, index: $1) }) else { return nil }
            return (.questions(context: data["ask"]?["context"]?.string, questions), id, nil)
        case "ask-user-question/ask-user-question":
            return all(data["questions"], { raw, _ in Question(raw) }).map { (.questions(context: nil, $0), nil, nil) }
        case "provider-codex/async-question":
            return all(data["questions"], { Question(codex: $0, index: $1) }).map { (.questions(context: nil, $0), nil, nil) }
        case "secrets/secret-request":
            return Form(secrets: data).map { (.form($0), nil, nil) }
        case "mcp-gateway/secret":
            return Form(keys: data).map { (.form($0), nil, nil) }
        case "mcp-gateway/approval":
            guard let form = Form(approval: data), let proposal = data["proposalId"] else { return nil }
            return (.form(form), nil, ["decision": "decline", "proposalId": proposal])
        case "mcp-gateway/elicitation", "provider-claude-code/mcp-elicitation", "provider-codex/mcp-elicitation":
            let content: Content? = switch data["kind"]?.string {
            case "computer_use", "tool_approval": access(data)
            default: Form(elicitation: data).map(Content.form)
            }
            // Непонятную форму можно хотя бы отклонить: сервер MCP ждёт именно такой ответ.
            return (content ?? .unsupported(title: data["message"]?.string ?? "MCP-сервер ждёт ответа"), nil, ["action": "decline"])
        default:
            return nil
        }
    }

    /// Все или ничего: ответ без одного из вопросов плагин не примет.
    private static func all<Item>(_ raw: JSONValue?, _ make: (JSONValue, Int) -> Item?) -> [Item]? {
        guard let raw = raw?.array, !raw.isEmpty else { return nil }
        let items = raw.enumerated().compactMap { make($1, $0) }
        return items.count == raw.count ? items : nil
    }

    /// Codex просит вызвать инструмент MCP или поработать в приложении на компьютере.
    private static func access(_ data: JSONValue) -> Content? {
        guard let server = data["serverName"]?.string else { return nil }
        let scopes = Set((data["scopes"]?.array ?? []).compactMap(\.string))
        var decisions: [Approval.Decision] = []
        let title: String, command: String?
        var details = [data["message"]?.string].compactMap(\.self)
        if data["kind"]?.string == "computer_use" {
            title = "Пустить агента в приложение?"
            command = data["app"]?["name"]?.string
            if let warning = data["warning"]?.string { details.insert(warning, at: 0) }
            if data["riskLevel"]?.string == "high" { details.insert("Высокий риск", at: 0) }
            if let id = data["app"]?["id"]?.string { details.append(id) }
        } else {
            title = "Разрешить вызов?"
            command = data["toolName"]?.string ?? server
            if let about = data["toolDescription"]?.string { details.append(about) }
            for item in data["params"]?.array ?? [] { details.append("\(item["label"]?.string ?? ""): \(item["value"]?.string ?? "")") }
            if let hidden = data["omittedParamCount"]?.int, hidden > 0 { details.append("Не показано параметров: \(hidden)") }
            decisions.append(.once)
        }
        details.append("Сервер: \(server)")
        guard let command else { return nil }
        if scopes.contains("session") { decisions.append(.session) }
        if scopes.contains("always") { decisions.append(.always) }
        guard !decisions.isEmpty else { return nil }
        let isPartial = (data["omittedParamCount"]?.int ?? 0) > 0
        return .approval(Approval(title: title, command: command, details: details, decisions: decisions + [.deny], isPartial: isPartial, replies: [
            .once: ["action": "accept"], .session: ["action": "accept", "persist": "session"],
            .always: ["action": "accept", "persist": "always"], .deny: ["action": "decline"],
        ]))
    }

    // MARK: Разбор разрешений

    private static func approval(_ payload: JSONValue) -> Content? {
        guard let subject = payload["subject"] else { return nil }
        let decisions = (payload["availableDecisions"]?.array ?? []).compactMap { $0.string.flatMap(Approval.Decision.init) }
        guard !decisions.isEmpty else { return nil }
        let reason = payload["reason"]?.string
        var title: String, command: String?, details: [String] = []
        var grants: [Approval.Decision: JSONValue] = [:]
        switch subject["kind"]?.string {
        case "command":
            title = "Разрешить команду?"
            command = subject["command"]?.string
            details = [reason, subject["cwd"]?.string].compactMap(\.self)
            if let grant = subject["sessionGrant"] { grants[.session] = grant }
        case "file_change":
            title = "Разрешить правки?"
            details = [reason, subject["writeScope"]?.string.map { "Папка: \($0)" }].compactMap(\.self)
            if let grant = subject["sessionGrant"] { grants[.session] = grant }
        case "permission_grant":
            title = "Дать доступ?"
            details = [reason, subject["toolName"]?.string.map { "Инструмент: \($0)" }].compactMap(\.self) + access(subject["permissions"])
            let granted = self.granted(subject["permissions"])
            grants = [.once: granted, .session: granted]
        case "tool_use":
            title = "Разрешить действие?"
            let presentation = subject["presentation"]
            let headline = presentation?["title"]?.string
            command = headline ?? subject["tool"]?.string
            details = [reason, presentation?["detail"]?.string, headline == nil ? nil : subject["tool"]?.string.map { "Инструмент: \($0)" }].compactMap(\.self)
        case "plan":
            guard let text = subject["plan"]?.string else { return nil }
            let approval = Approval(title: "План", command: nil, details: [], decisions: decisions, grants: [:])
            let (title, body) = split(plan: text)
            return .plan(Plan(title: title, text: body, approval: approval))
        default:
            return nil
        }
        return .approval(Approval(title: title, command: command, details: details, decisions: decisions, grants: grants))
    }

    private static func access(_ permissions: JSONValue?) -> [String] {
        var lines: [String] = []
        if permissions?["network"]?["enabled"]?.bool == true { lines.append("Доступ в сеть") }
        let files = permissions?["fileSystem"]
        lines += (files?["read"]?.array ?? []).compactMap(\.string).map { "Чтение: \($0)" }
        lines += (files?["write"]?.array ?? []).compactMap(\.string).map { "Запись: \($0)" }
        return lines
    }

    /// Веб-версия отдаёт обратно ровно то, что просили, в этой же форме.
    private static func granted(_ permissions: JSONValue?) -> JSONValue {
        let files = permissions?["fileSystem"].map { files -> JSONValue in
            ["read": files["read"] ?? [], "write": files["write"] ?? []]
        }
        let network: JSONValue = permissions?["network"]?["enabled"]?.bool == true ? ["enabled": true] : .null
        return ["network": network, "fileSystem": files ?? .null]
    }

    /// Первый заголовок плана становится заголовком карточки.
    private static func split(plan: String) -> (String, String) {
        let text = plan.trimmingCharacters(in: .whitespacesAndNewlines)
        let first = text.prefix { !$0.isNewline }
        guard first.hasPrefix("#") else { return ("План", text) }
        let title = first.drop { $0 == "#" }.trimmingCharacters(in: .whitespaces)
        guard !title.isEmpty else { return ("План", text) }
        return (title, text.dropFirst(first.count).trimmingCharacters(in: .whitespacesAndNewlines))
    }
}

nonisolated extension PendingInteraction.Question {
    fileprivate init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let prompt = raw["prompt"]?.string else { return nil }
        self.init(id: id, prompt: prompt, options: (raw["options"]?.array ?? []).compactMap { option in
            guard let value = option["value"]?.string, let label = option["label"]?.string else { return nil }
            return .init(value: value, label: label, detail: option["description"]?.string)
        }, isMultiple: raw["multiSelect"]?.bool ?? false, allowsText: raw["allowFreeText"]?.bool ?? false, isRequired: raw["required"]?.bool ?? true)
    }

    /// Вопрос Codex: только текст и подписи вариантов.
    fileprivate init?(codex raw: JSONValue, index: Int) {
        guard let prompt = raw["title"]?.string else { return nil }
        self.init(id: "question-\(index + 1)", prompt: prompt, options: (raw["options"]?.array ?? []).enumerated().compactMap { offset, label in
            label.string.map { .init(value: "option-\(offset + 1)", label: $0, detail: nil) }
        }, isMultiple: false, allowsText: true, isRequired: true)
    }

    /// Вопрос плагина «Решения»: варианты без кодов, совет агента отдельным полем.
    init?(decision raw: JSONValue, index: Int) {
        guard let prompt = raw["question"]?.string else { return nil }
        let recommended = raw["recommended"]?.int
        let why = raw["why"]?.string
        let options = (raw["options"]?.array ?? []).enumerated().map { offset, option in
            let isRecommended = offset + 1 == recommended
            let advice = isRecommended ? why.map { "Советую: \($0)" } ?? "Советую" : nil
            let label = option["label"]?.string ?? "Вариант \(offset + 1)"
            return PendingInteraction.Option(value: String(offset + 1), label: label, detail: [option["detail"]?.string, advice].compactMap(\.self).joined(separator: "\n").nonEmpty,
                                             picture: option["image"]?["id"]?.string.map { .init(id: $0, title: label) })
        }
        let images = raw["images"]?.array ?? []
        let pictures = images.enumerated().compactMap { offset, image in
            let caption = image["caption"]?.string?.nonEmpty
            return image["id"]?.string.map { PendingInteraction.Picture(id: $0, title: caption ?? (images.count == 1 ? "Картинка" : "Картинка \(offset + 1)"), caption: caption) }
        }
        self.init(id: "q\(index)", prompt: prompt, options: options, isMultiple: false, allowsText: true, isRequired: true,
                  recommended: recommended.map(String.init), pictures: pictures, isMarkdown: true)
    }
}

nonisolated extension String {
    /// Текст без разметки Markdown: от ссылки остаётся её название.
    var withoutMarkdown: String {
        (try? AttributedString(markdown: self, options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace))).map { String($0.characters) } ?? self
    }
}

// MARK: Формы

nonisolated extension PendingInteraction.Form {
    /// Команда `bb secret request`: значения плагин сам пишет в файл .env, в чат они не попадают.
    fileprivate init?(secrets data: JSONValue) {
        guard let path = data["destination"]?["path"]?.string, let raw = data["fields"]?.array, !raw.isEmpty else { return nil }
        let fields = raw.compactMap { field in
            field["name"]?.string.map { Field(name: $0, title: $0, note: field["description"]?.string, kind: .secret(limit: 16 * 1024, isDotenv: true)) }
        }
        guard fields.count == raw.count else { return nil }
        self.init(title: fields.count == 1 ? "Нужен ключ" : "Нужны ключи", text: data["purpose"]?.string,
                  file: data["destination"]?["machine"]?.string.map { "\($0): \(path)" } ?? path, fields: fields, submit: "Сохранить", reply: .values([:]))
    }

    /// Ключи для подключения MCP.
    fileprivate init?(keys data: JSONValue) {
        guard let title = data["title"]?.string, let proposal = data["proposalId"], let digest = data["digest"],
              let raw = data["fields"]?.array, !raw.isEmpty else { return nil }
        let fields = raw.compactMap { field in
            field["name"]?.string.map {
                Field(name: $0, title: $0, note: field["description"]?.string, placeholder: field["placeholder"]?.string, kind: .secret(limit: 8192, isDotenv: false))
            }
        }
        guard fields.count == raw.count else { return nil }
        self.init(title: title, text: data["description"]?.string, fields: fields, submit: "Сохранить", reply: .values(["proposalId": proposal, "digest": digest]))
    }

    /// Агент предлагает подключить, изменить или убрать MCP-сервер.
    fileprivate init?(approval data: JSONValue) {
        guard let title = data["title"]?.string, let proposal = data["proposalId"]?.string, let digest = data["digest"]?.string else { return nil }
        let audience = data["audience"]
        let choices = (audience?["choices"]?.array ?? []).map { ($0.object ?? [:]).compactMapValues(\.string) }
        let current = choices.first { $0["digest"] == digest } ?? choices.first
        func field(_ name: String, _ title: String) -> Field {
            let options = (audience?[name]?.array ?? []).compactMap { option in
                option["value"]?.string.map { PendingInteraction.Option(value: $0, label: option["label"]?.string ?? $0, detail: option["detail"]?.string?.nonEmpty) }
            }
            return Field(name: name, title: title, kind: .choice(options), initial: current?[name].map { .picked([$0]) })
        }
        let rows = (data["rows"]?.array ?? []).compactMap { row in
            row["label"]?.string.map { Row(label: $0, value: row["value"]?.string ?? "", detail: row["detail"]?.string?.nonEmpty, isCode: row["mono"]?.bool ?? false) }
        }
        let asked = [data["requestedBy"]?.string, data["reason"]?.string.map { "«\($0)»" }].compactMap(\.self).joined(separator: "\n")
        self.init(title: title, text: asked.nonEmpty, rows: rows, warnings: (data["warnings"]?.array ?? []).compactMap(\.string),
                  fields: audience == nil ? [] : [field("projects", "Проекты"), field("threads", "Треды")],
                  submit: data["approveLabel"]?.string ?? "Разрешить", reply: .approval(proposal: proposal, digest: digest, choices: choices))
    }

    /// Запрос MCP-сервера: форма по схеме или страница, которую надо открыть.
    fileprivate init?(elicitation data: JSONValue) {
        guard let server = data["serverName"]?.string, let message = data["message"]?.string else { return nil }
        switch data["kind"]?.string {
        case "url":
            guard let link = data["url"]?.string.flatMap(URL.init(string:)), ["http", "https"].contains(link.scheme?.lowercased() ?? ""), let host = link.host() else { return nil }
            self.init(title: "\(server) просит открыть страницу", text: message, link: link, submit: "Открыть \(host)", reply: .elicitation)
        case "form":
            let raw = data["fields"]?.array ?? []
            let fields = raw.compactMap(Field.init(schema:))
            guard fields.count == raw.count else { return nil }
            self.init(title: fields.isEmpty ? "\(server) ждёт согласия" : "\(server) просит данные", text: message, fields: fields,
                      submit: fields.isEmpty ? "Согласиться" : "Отправить", reply: .elicitation)
        default:
            return nil
        }
    }

    fileprivate var summary: String {
        let isSecret = fields.first.map { if case .secret = $0.kind { true } else { false } } ?? false
        return isSecret && file != nil ? "\(title): \(fields.map(\.name).joined(separator: ", "))" : title
    }
}

nonisolated extension PendingInteraction.Form.Field {
    fileprivate init?(schema raw: JSONValue) {
        guard let name = raw["name"]?.string else { return nil }
        let initial = raw["defaultValue"]
        let options = (raw["options"]?.array ?? []).compactMap { option in
            option["value"]?.string.map { PendingInteraction.Option(value: $0, label: option["label"]?.string ?? $0, detail: nil) }
        }
        let kind: Kind, value: PendingInteraction.Form.Value?
        switch raw["kind"]?.string {
        case "string":
            kind = .text(format: raw["format"]?.string, .init(min: raw["minLength"]?.double, max: raw["maxLength"]?.double))
            value = initial?.string.map { .text($0) }
        case "number", "integer":
            kind = .number(isWhole: raw["kind"]?.string == "integer", .init(min: raw["minimum"]?.double, max: raw["maximum"]?.double))
            value = (initial?.int.flatMap { Double($0) == initial?.double ? String($0) : nil } ?? initial?.double.map { String($0) }).map { .text($0) }
        case "boolean":
            kind = .flag
            // Обязательный переключатель без значения стоит в «нет», и это тоже ответ.
            value = (initial?.bool ?? (raw["required"]?.bool == true ? false : nil)).map { .flag($0) }
        case "enum":
            kind = .choice(options)
            value = initial?.string.map { .picked([$0]) }
        case "multi_enum":
            kind = .choices(options, .init(min: raw["minItems"]?.double, max: raw["maxItems"]?.double))
            value = initial?.array.map { .picked($0.compactMap(\.string)) }
        default:
            return nil
        }
        self.init(name: name, title: raw["title"]?.string ?? name, note: raw["description"]?.string, kind: kind, isRequired: raw["required"]?.bool ?? false, initial: value)
    }
}

/// Заполненная форма. Живёт только в памяти, пока на неё не ответили: в ней бывают ключи.
nonisolated struct InputForm: Hashable, Sendable {
    typealias Form = PendingInteraction.Form

    let interactionId: String
    let form: Form
    private(set) var values: [String: Form.Value] = [:]
    private(set) var problems: [String: String] = [:]

    init(interactionId: String, form: Form) {
        self.interactionId = interactionId
        self.form = form
        for field in form.fields { values[field.name] = field.initial }
    }

    /// Всё обязательное заполнено, кнопку можно нажимать.
    var isReady: Bool { form.fields.allSatisfy { !$0.isRequired || !isBlank($0) } }

    func text(_ name: String) -> String { if case .text(let text) = values[name] { text } else { "" } }
    func flag(_ name: String) -> Bool { values[name] == .flag(true) }
    func picked(_ name: String) -> [String] { if case .picked(let picked) = values[name] { picked } else { [] } }

    mutating func set(_ value: Form.Value, for name: String) {
        guard values[name] != value else { return }
        values[name] = value
        problems[name] = nil
    }

    mutating func toggle(_ option: String, in field: Form.Field) {
        var picked = picked(field.name)
        if let index = picked.firstIndex(of: option) {
            if case .choice = field.kind, field.isRequired { return }
            picked.remove(at: index)
        } else if case .choices = field.kind {
            picked.append(option)
        } else {
            picked = [option]
        }
        set(.picked(picked), for: field.name)
    }

    /// Проверяет поля так же, как сервер: негодный ответ он молча превратит в отказ.
    mutating func check() -> Bool {
        problems = [:]
        for field in form.fields {
            if isBlank(field) {
                if field.isRequired { problems[field.name] = "Заполните это поле" }
            } else {
                problems[field.name] = problem(field)
            }
        }
        if case .approval(_, _, let choices) = form.reply, !choices.isEmpty, digest == nil { problems["threads"] = "Такого сочетания нет, выберите другое" }
        return problems.isEmpty
    }

    fileprivate var answer: JSONValue {
        let filled = Dictionary(uniqueKeysWithValues: form.fields.compactMap { field in isBlank(field) ? nil : json(field).map { (field.name, $0) } })
        switch form.reply {
        case .values(let extra): return .object(extra.merging(["values": .object(filled)]) { $1 })
        case .elicitation: return form.link == nil ? ["action": "accept", "content": .object(filled)] : ["action": "accept"]
        case .approval(let proposal, _, _): return ["decision": "approve", "proposalId": .string(proposal), "digest": digest.map(JSONValue.string) ?? .null]
        }
    }

    private var digest: String? {
        guard case .approval(_, let digest, let choices) = form.reply else { return nil }
        if choices.isEmpty { return digest }
        return choices.first { $0["projects"] == picked("projects").first && $0["threads"] == picked("threads").first }?["digest"]
    }

    private func isBlank(_ field: Form.Field) -> Bool {
        switch values[field.name] {
        case .text(let text): Self.trimmed(text).isEmpty
        case .picked(let picked): picked.isEmpty
        case .flag: false
        case nil: true
        }
    }

    private func json(_ field: Form.Field) -> JSONValue? {
        switch (field.kind, values[field.name]) {
        // Вместе с ключом из буфера часто приходят пробел или перевод строки.
        case (.secret, .text(let text)): .string(Self.trimmed(text))
        case (.number(let isWhole, _), .text(let text)): isWhole ? Int(Self.trimmed(text)).map(JSONValue.int) : Self.number(text).map(JSONValue.double)
        case (.text(let format, _), .text(let text)): .string(format == nil ? text : Self.trimmed(text))
        case (_, .text): nil
        case (_, .flag(let flag)): .bool(flag)
        case (.choice, .picked(let picked)): picked.first.map(JSONValue.string)
        case (_, .picked(let picked)): .array(picked.map(JSONValue.string))
        case (_, nil): nil
        }
    }

    private func problem(_ field: Form.Field) -> String? {
        let text = text(field.name)
        switch field.kind {
        case .secret(let limit, let isDotenv):
            let secret = Self.trimmed(text)
            if secret.contains(where: { $0.isNewline || $0 == "\0" }) { return "Значение должно быть в одну строку" }
            if secret.utf16.count > limit { return "Слишком длинное значение" }
            return isDotenv && !Self.fitsDotenv(secret) ? "Такое сочетание кавычек не записать в .env" : nil
        case .text(let format, let limits):
            let count = Double(text.unicodeScalars.count)
            if let min = limits.min, count < min { return "Символов нужно не меньше \(Int(min))" }
            if let max = limits.max, count > max { return "Символов нужно не больше \(Int(max))" }
            return Self.fits(Self.trimmed(text), format)
        case .number(let isWhole, let limits):
            guard let number = Self.number(text), !isWhole || Int(Self.trimmed(text)) != nil else { return isWhole ? "Нужно целое число" : "Нужно число" }
            if let min = limits.min, number < min { return "Не меньше \(min.formatted())" }
            if let max = limits.max, number > max { return "Не больше \(max.formatted())" }
            return nil
        case .choices(_, let limits):
            let count = Double(picked(field.name).count)
            if let min = limits.min, count < min { return "Выберите хотя бы \(Int(min))" }
            if let max = limits.max, count > max { return "Выберите не больше \(Int(max))" }
            return nil
        case .flag, .choice: return nil
        }
    }

    private static func trimmed(_ text: String) -> String { text.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// На русской клавиатуре дробь набирают через запятую.
    private static func number(_ text: String) -> Double? {
        Double(trimmed(text).replacingOccurrences(of: ",", with: ".")).flatMap { $0.isFinite ? $0 : nil }
    }

    /// Те же правила, по которым плагин выбирает кавычки для строки в .env.
    private static func fitsDotenv(_ value: String) -> Bool {
        !value.contains("'") || (!value.contains("\"") && !value.contains("\\n") && !value.contains("\\r")) || !value.contains("#")
    }

    private static func fits(_ text: String, _ format: String?) -> String? {
        switch format {
        case "email": text.wholeMatch(of: /[^\s@]+@[^\s@]+\.[^\s@]+/) == nil ? "Нужен адрес почты" : nil
        case "uri": URL(string: text)?.scheme == nil ? "Нужна ссылка целиком, с https://" : nil
        case "date":
            text.wholeMatch(of: /\d{4}-\d{2}-\d{2}/) == nil || (try? Date(text, strategy: .iso8601.year().month().day())) == nil ? "Нужна дата вида 2027-01-31" : nil
        case "date-time": JSONValue.string(text).isoDate == nil ? "Нужны дата и время вида 2027-01-31T18:00:00Z" : nil
        default: nil
        }
    }
}

/// Ответы на вопросы по одному. Живёт отдельно от экрана, чтобы выбор не пропал при прокрутке.
nonisolated struct QuestionForm: Hashable, Sendable {
    let interactionId: String
    let questions: [PendingInteraction.Question]
    private(set) var index = 0
    private var choices: [String: [String]] = [:]
    private var comments: [String: String] = [:]

    init(interactionId: String, questions: [PendingInteraction.Question]) {
        self.interactionId = interactionId
        self.questions = questions
        for question in questions { if let value = question.recommended { choices[question.id] = [value] } }
    }

    var question: PendingInteraction.Question { questions[index] }
    var isLast: Bool { index == questions.count - 1 }
    var selected: [String] { choices[question.id] ?? [] }
    /// Свои слова к текущему вопросу, как набраны.
    var comment: String { comments[question.id] ?? "" }
    var canContinue: Bool { !question.isRequired || answers[question.id] != nil }

    /// Вариант и свои слова уходят вместе. Вопросов без ответа здесь нет.
    var answers: [String: PendingInteraction.Answer] {
        var result: [String: PendingInteraction.Answer] = [:]
        for question in questions {
            let selected = choices[question.id] ?? []
            let text = comments[question.id]?.trimmingCharacters(in: .whitespacesAndNewlines).nonEmpty
            if !selected.isEmpty || text != nil { result[question.id] = .init(selected: selected, text: text) }
        }
        return result
    }

    /// Повторное нажатие снимает выбор: тогда отвечают только своими словами.
    mutating func toggle(_ value: String) {
        var selected = selected
        if let index = selected.firstIndex(of: value) {
            selected.remove(at: index)
        } else if question.isMultiple {
            selected.append(value)
        } else {
            selected = [value]
        }
        choices[question.id] = selected
    }

    mutating func comment(_ text: String, at index: Int) { comments[questions[index].id] = text }

    /// `true`, если вопросы кончились и пора отвечать.
    mutating func advance() -> Bool {
        guard !isLast else { return true }
        index += 1
        return false
    }

    mutating func back() { index = max(0, index - 1) }
}
