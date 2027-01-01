import Foundation
import Testing
@testable import BBApp

private func interaction(_ payload: JSONValue, id: String = "i", origin: JSONValue = .null, status: String = "pending") throws -> PendingInteraction {
    try #require(PendingInteraction(["id": .string(id), "threadId": "t", "status": .string(status), "payload": payload, "origin": origin]))
}

private let choice: JSONValue = ["kind": "user_question", "questions": [
    ["id": "when", "prompt": "Когда?", "multiSelect": false, "allowFreeText": true, "required": true,
     "options": [["value": "now", "label": "Сейчас", "description": "Сразу"], ["value": "later", "label": "Потом"]]],
    ["id": "what", "prompt": "Что?", "multiSelect": true, "allowFreeText": false, "required": false,
     "options": [["value": "a", "label": "A"], ["value": "b", "label": "B"]]],
]]

private let decision: JSONValue = ["kind": "plugin", "title": "Решение", "data": ["id": "dec_1", "ask": [
    "context": "Оба чистые", "questions": [
        ["question": "Мержить сейчас?", "recommended": 2, "why": "PR меняет вход", "options": [["label": "Да"], ["label": "Нет", "detail": "После релиза"]]],
    ],
]]]
private let owner: JSONValue = ["kind": "plugin", "pluginId": "ask-owner", "rendererId": "decision"]

struct PendingInteractionTests {
    @Test func answersQuestionsInServerFormat() throws {
        let item = try interaction(choice)
        guard case .questions(_, let questions) = item.content else { Issue.record("не вопрос"); return }
        var form = QuestionForm(interactionId: item.id, questions: questions)
        #expect(!form.canContinue, "без выбора дальше нельзя")
        form.toggle("now")
        form.toggle("later")
        #expect(form.selected == ["later"])
        let isDone = form.advance()
        #expect(!isDone)
        #expect(form.canContinue, "второй вопрос необязательный")
        #expect(item.resolution(form.answers) == ["kind": "user_answer", "answers": ["when": ["selected": ["later"]]]])
        form.toggle("a"); form.toggle("b"); form.toggle("a")
        let isLast = form.advance()
        #expect(isLast)
        #expect(item.resolution(form.answers) == ["kind": "user_answer", "answers": ["when": ["selected": ["later"]], "what": ["selected": ["b"]]]])
        form.back()
        form.comment(" в пятницу ", at: 0)
        #expect(item.resolution(form.answers)["answers"]?["when"] == ["selected": ["later"], "freeText": "в пятницу"], "слова дополняют выбор")
        form.toggle("later")
        #expect(item.resolution(form.answers)["answers"]?["when"] == ["selected": [], "freeText": "в пятницу"])
        #expect(form.canContinue)
        form.comment("  ", at: 0)
        #expect(!form.canContinue, "пробелы не ответ")
    }

    @Test func ownerDecisionKeepsAdviceAndAnswersByNumber() throws {
        let item = try interaction(decision, origin: owner)
        guard case .questions(let context, let questions) = item.content else { Issue.record("не вопрос"); return }
        #expect(context == "Оба чистые" && item.decisionId == "dec_1" && item.summary == "Мержить сейчас?")
        #expect(questions[0].options[1].detail == "После релиза\nСоветую: PR меняет вход")
        var form = QuestionForm(interactionId: item.id, questions: questions)
        #expect(form.selected == ["2"])
        #expect(item.decisionAnswer(form.answers) == ["answers": [["choice": 2, "comment": ""]]])
        form.comment("только 418", at: 0)
        #expect(item.decisionAnswer(form.answers) == ["answers": [["choice": 2, "comment": "только 418"]]])
        form.toggle("2")
        #expect(item.decisionAnswer(form.answers) == ["answers": [["choice": .null, "comment": "только 418"]]])
    }

    @Test func ownerDecisionCarriesPicturesAndLinks() throws {
        let item = try interaction(["kind": "plugin", "title": "Решение", "data": ["id": "dec_1", "ask": [
            "context": "Сравнил [экраны](https://figma.com/a)", "questions": [[
                "question": "Какой из [макетов](https://figma.com/b) берём?", "recommended": 1, "why": "он **короче**",
                "images": [["id": "img_1", "caption": "Главная"], ["id": "img_2"], ["caption": "без id"]],
                "options": [["label": "Список", "image": ["id": "img_3"]], ["label": "[Карточки]"]],
            ]],
        ]]], origin: owner)
        guard case .questions(let context, let questions) = item.content, let question = questions.first else { Issue.record("не вопрос"); return }
        #expect(context == "Сравнил [экраны](https://figma.com/a)" && question.isMarkdown)
        #expect(question.pictures == [.init(id: "img_1", title: "Главная", caption: "Главная"), .init(id: "img_2", title: "Картинка 2")])
        #expect(question.options.map(\.picture) == [.init(id: "img_3", title: "Список"), nil])
        #expect(question.allPictures.map(\.id) == ["img_1", "img_2", "img_3"])
        #expect(item.summary == "Какой из макетов берём?" && question.prompt.contains("https://figma.com/b"))
        #expect(question.options[1].label == "[Карточки]", "название варианта не размечено")
    }

    @Test func onlyOwnerDecisionsAreMarkdown() throws {
        let item = try interaction(["kind": "user_question", "questions": [["id": "q", "prompt": "Удалить **/*.log?", "options": []]]])
        guard case .questions(_, let questions) = item.content else { Issue.record("не вопрос"); return }
        #expect(!questions[0].isMarkdown && item.summary == "Удалить **/*.log?")
        let old = try interaction(decision, origin: owner)
        guard case .questions(_, let plain) = old.content else { Issue.record("не вопрос"); return }
        #expect(plain[0].allPictures.isEmpty)
    }

    @Test(arguments: [("[Figma](https://figma.com/x_(1)) и `код`", "Figma и код"), ("**Важно:** да\n- нет", "Важно: да\n- нет"), ("snake_case_name, 2 * 3", "snake_case_name, 2 * 3")])
    func markdownBecomesPlain(_ text: String, _ plain: String) { #expect(text.withoutMarkdown == plain) }

    @Test(arguments: [
        ("Какой доступ дать? Сейчас ключ может всё.", ["Какой доступ дать?"]),
        ("PR готов. Тесты прошли.\n\nВлить его?", ["Влить его?"]),
        ("Отправить Маше?\n\n> Когда ты будешь?\n> Жду", ["Отправить Маше?"]),
        ("Выбери цвет. Их три.", ["Выбери цвет."]),
        ("", []),
    ])
    func emphasizesTheQuestionItself(_ text: String, _ expected: [String]) {
        let letters = Array(text)
        #expect(QuestionEmphasis.ranges(in: text).map { String(letters[$0]) } == expected)
    }

    @Test func unknownFormsAreShownButNotGuessed() throws {
        for item in [try interaction(decision, origin: ["kind": "plugin", "pluginId": "other", "rendererId": "decision"]),
                     try interaction(["kind": "x/y", "title": "Форма", "data": [:]]),
                     try interaction(["kind": "approval", "subject": ["kind": "new"], "availableDecisions": ["deny"]])] {
            guard case .unsupported = item.content else { Issue.record("\(item)"); continue }
        }
        #expect(PendingInteraction(["id": "i", "threadId": "t", "status": "resolved", "payload": choice]) == nil)
    }

    @Test func approvalReturnsExactlyTheRequestedGrant() throws {
        let grant: JSONValue = ["network": .null, "fileSystem": ["read": [], "write": ["/tmp"]]]
        let command = try interaction(["kind": "approval", "reason": .null, "availableDecisions": ["allow_once", "allow_for_session", "deny"],
                                       "subject": ["kind": "command", "itemId": "1", "command": "rm -rf build", "cwd": "~/app", "actions": [], "sessionGrant": grant]])
        guard case .approval(let approval) = command.content else { Issue.record("не разрешение"); return }
        #expect(approval.command == "rm -rf build" && approval.details == ["~/app"] && approval.decisions == [.once, .session, .deny])
        #expect(command.resolution(.once) == ["decision": "allow_once", "grantedPermissions": .null])
        #expect(command.resolution(.session) == ["decision": "allow_for_session", "grantedPermissions": grant])
        #expect(command.resolution(.deny) == ["decision": "deny"])

        let access = try interaction(["kind": "approval", "reason": "Нужен пакет", "availableDecisions": ["allow_once"],
                                      "subject": ["kind": "permission_grant", "itemId": "1", "toolName": "Bash",
                                                  "permissions": ["network": ["enabled": true], "fileSystem": ["read": ["/etc"], "write": []]]]])
        guard case .approval(let wide) = access.content else { Issue.record("не доступ"); return }
        #expect(wide.details == ["Нужен пакет", "Инструмент: Bash", "Доступ в сеть", "Чтение: /etc"])
        #expect(access.resolution(.once)["grantedPermissions"] == ["network": ["enabled": true], "fileSystem": ["read": ["/etc"], "write": []]])
    }

    @Test func planTitleComesFromItsHeading() throws {
        let item = try interaction(["kind": "approval", "reason": .null, "availableDecisions": ["allow_once", "deny"],
                                    "subject": ["kind": "plan", "itemId": "1", "planFilePath": .null, "plan": "# План: лента\n\n1. Строки\n2. Проверка"]])
        guard case .plan(let plan) = item.content else { Issue.record("не план"); return }
        #expect(plan.title == "План: лента" && plan.text == "1. Строки\n2. Проверка")
    }
}

private func plugin(_ id: String, _ renderer: String, _ data: JSONValue) throws -> PendingInteraction {
    try interaction(["kind": "plugin", "title": "Add secrets", "data": data], origin: ["kind": "plugin", "pluginId": .string(id), "rendererId": .string(renderer)])
}

private let secrets: JSONValue = ["purpose": "Карты", "destination": ["kind": "dotenv", "path": "/tmp/.env"],
                                  "fields": [["name": "A_KEY", "description": "Ключ A"], ["name": "B_KEY", "description": .null]]]

struct PluginFormTests {
    private func input(_ item: PendingInteraction) throws -> InputForm {
        guard case .form(let form) = item.content else { throw APIError.invalidResponse }
        return InputForm(interactionId: item.id, form: form)
    }

    @Test func secretsGoStraightToThePlugin() throws {
        let item = try plugin("secrets", "secret-request", secrets)
        #expect(item.route == .respond && item.refusal == nil && item.summary == "Нужны ключи: A_KEY, B_KEY")
        var input = try input(item)
        #expect(input.form.text == "Карты" && input.form.file == "/tmp/.env" && input.form.fields.map(\.note) == ["Ключ A", nil])
        input.set(.text(" sk-1\n"), for: "A_KEY")
        #expect(!input.isReady, "второй ключ пустой")
        input.set(.text("it's \"#1\""), for: "B_KEY")
        #expect(input.isReady)
        var isRight = input.check()
        #expect(!isRight && Array(input.problems.keys) == ["B_KEY"], "такие кавычки в .env не записать")
        input.set(.text("b=2"), for: "B_KEY")
        isRight = input.check()
        #expect(isRight)
        #expect(item.resolution(input) == ["value": ["values": ["A_KEY": "sk-1", "B_KEY": "b=2"]]])
    }

    @Test func pluginQuestionsUseTheUsualCard() throws {
        let asked = try plugin("ask-user-question", "ask-user-question", ["questions": [
            ["id": "question-1", "prompt": "Какой?", "shortLabel": "Выбор", "multiSelect": false, "allowFreeText": true, "options": [["value": "option-1", "label": "Первый"]]],
        ]])
        let codex = try plugin("provider-codex", "async-question", ["questions": [["title": "Какой?", "options": ["Первый"]]]])
        for item in [asked, codex] {
            guard case .questions(_, let questions) = item.content else { Issue.record("не вопрос"); continue }
            var form = QuestionForm(interactionId: item.id, questions: questions)
            form.toggle("option-1")
            #expect(item.route == .respond && item.decisionId == nil)
            #expect(item.resolution(form.answers) == ["value": ["answers": ["question-1": ["selected": ["option-1"]]]]])
        }
    }

    @Test func serverFormIsCheckedBeforeSending() throws {
        let item = try interaction(["kind": "provider-claude-code/mcp-elicitation", "title": "Форма", "data": ["kind": "form", "serverName": "travel", "message": "Бронь", "fields": [
            ["name": "guests", "title": "Гости", "description": .null, "required": true, "kind": "integer", "defaultValue": .null, "minimum": 1, "maximum": 4],
            ["name": "price", "title": "Цена", "description": .null, "required": true, "kind": "number", "defaultValue": .null, "minimum": .null, "maximum": .null],
            ["name": "email", "title": "Почта", "description": .null, "required": false, "kind": "string", "defaultValue": .null, "minLength": .null, "maxLength": .null, "format": "email"],
            ["name": "quiet", "title": "Тихий", "description": .null, "required": true, "kind": "boolean", "defaultValue": .null],
            ["name": "room", "title": "Номер", "description": .null, "required": true, "kind": "enum", "defaultValue": "std", "options": [["value": "std", "label": "Обычный"], ["value": "lux", "label": "Люкс"]]],
            ["name": "extras", "title": "Ещё", "description": .null, "required": false, "kind": "multi_enum", "defaultValue": .null, "minItems": .null, "maxItems": 1, "options": [["value": "a", "label": "A"], ["value": "b", "label": "B"]]],
        ]]])
        var input = try input(item)
        #expect(item.route == .resolve && !input.isReady)
        input.set(.text("5"), for: "guests")
        input.set(.text("1,5"), for: "price")
        input.set(.text("почта"), for: "email")
        for option in ["a", "b"] { input.toggle(option, in: input.form.fields[5]) }
        var isRight = input.check()
        #expect(!isRight && Set(input.problems.keys) == ["guests", "email", "extras"])
        input.set(.text("2"), for: "guests")
        input.set(.text(""), for: "email")
        input.toggle("a", in: input.form.fields[5])
        input.toggle("lux", in: input.form.fields[4])
        isRight = input.check()
        #expect(isRight, "\(input.problems)")
        #expect(item.resolution(input) == ["kind": "request_answer", "value": ["action": "accept", "content":
            ["guests": 2, "price": .double(1.5), "quiet": false, "room": "lux", "extras": ["b"]]]])
        #expect(item.refusal == ["kind": "request_answer", "value": ["action": "decline"]])
    }

    @Test func serverLinkOpensOnlyWebPages() throws {
        func link(_ url: String) throws -> PendingInteraction {
            try plugin("mcp-gateway", "elicitation", ["kind": "url", "serverName": "pay", "message": "Подтвердите", "url": .string(url), "elicitationId": "1"])
        }
        let item = try link("https://pay.example/ok")
        let input = try input(item)
        #expect(input.form.submit == "Открыть pay.example" && input.isReady)
        #expect(item.resolution(input) == ["value": ["action": "accept"]])
        guard case .unsupported = try link("javascript:alert(1)").content else { Issue.record("чужая схема"); return }
        #expect(item.refusal == ["value": ["action": "decline"]])
    }

    @Test func connectionApprovalReturnsTheChosenAudience() throws {
        func options(_ values: [String]) -> JSONValue { .array(values.map { ["value": .string($0), "label": .string($0), "detail": ""] }) }
        let item = try plugin("mcp-gateway", "approval", [
            "proposalId": "p", "digest": "d1", "title": "Подключить", "rows": [["label": "Адрес", "value": "x", "mono": true, "detail": .null]], "warnings": ["Осторожно"],
            "requestedBy": "Агент", "reason": .null, "approveLabel": "Да", "destructive": false,
            "audience": ["projects": options(["all", "project"]), "threads": options(["every", "thread"]),
                         "choices": [["projects": "all", "threads": "every", "digest": "d1"], ["projects": "project", "threads": "every", "digest": "d2"]]],
        ])
        var input = try input(item)
        #expect(item.resolution(input) == ["value": ["decision": "approve", "proposalId": "p", "digest": "d1"]])
        input.toggle("project", in: input.form.fields[0])
        #expect(item.resolution(input)["value"]?["digest"] == "d2")
        input.toggle("thread", in: input.form.fields[1])
        let isRight = input.check()
        #expect(!isRight, "такого сочетания не предлагали")
        #expect(item.refusal == ["value": ["decision": "decline", "proposalId": "p"]])
    }

    @Test func codexToolCallIsAnApproval() throws {
        let item = try interaction(["kind": "provider-codex/mcp-elicitation", "title": "t", "data": ["kind": "tool_approval", "serverName": "sheets", "message": "Записать?",
            "toolName": "append", "toolDescription": .null, "params": [["name": "s", "label": "Лист", "value": "Декабрь"]], "omittedParamCount": 2, "scopes": ["always"]]])
        guard case .approval(let approval) = item.content else { Issue.record("не разрешение"); return }
        #expect(approval.command == "append" && approval.decisions == [.once, .always, .deny])
        #expect(approval.details == ["Записать?", "Лист: Декабрь", "Не показано параметров: 2", "Сервер: sheets"])
        #expect(item.resolution(.always) == ["kind": "request_answer", "value": ["action": "accept", "persist": "always"]])
        #expect(item.resolution(.deny) == ["kind": "request_answer", "value": ["action": "decline"]])
    }
}

@MainActor struct InteractionStoreTests {
    final class Server {
        var items: [PendingInteraction] = []
        var failure: APIError?
        /// Ответ дошёл, а подтверждение потерялось.
        var losesReply = false
        var resolved: [JSONValue] = []
        var decisions: [JSONValue] = []

        func store() -> InteractionStore {
            InteractionStore(threadId: "t", source: .init(
                load: { [self] _ in items },
                resolve: { [self] item, body in try accept(item) { resolved.append(body) } },
                answerDecision: { [self] _, item, body in try accept(item) { decisions.append(body) } },
                cancel: { [self] item in try accept(item) {} }
            ))
        }

        private func accept(_ item: PendingInteraction, _ note: () -> Void) throws {
            if let failure, !losesReply { throw failure }
            note()
            items.removeAll { $0.id == item.id }
            if let failure { throw failure }
        }
    }

    @Test func answersAndMovesToTheNextOne() async throws {
        let server = Server()
        server.items = [try interaction(decision, id: "1", origin: owner), try interaction(choice, id: "2")]
        let store = server.store()
        await store.load()
        await store.advance()
        #expect(server.decisions == [["answers": [["choice": 2, "comment": ""]]]])
        #expect(store.current?.id == "2" && store.form?.selected == [])
        await store.advance()
        #expect(store.form?.index == 0, "без ответа не идём дальше")
    }

    @Test func failedAnswerKeepsTheChoice() async throws {
        let server = Server()
        server.items = [try interaction(decision, origin: owner)]
        server.failure = .network
        let store = server.store()
        await store.load()
        store.toggle("2")
        store.comment("только 418")
        await store.advance()
        #expect(store.current != nil && store.error == "Нет сети, ответ не ушёл" && !store.isSending)
        await store.load()
        server.failure = nil
        await store.advance()
        #expect(server.decisions == [["answers": [["choice": .null, "comment": "только 418"]]]] && store.current == nil)
    }

    @Test func lostConfirmationDoesNotAskAgainAndDoesNotActOnBehalf() async throws {
        let server = Server()
        server.items = [try interaction(["kind": "approval", "reason": .null, "availableDecisions": ["allow_once", "deny"],
                                         "subject": ["kind": "command", "itemId": "1", "command": "ls", "cwd": .null, "actions": [], "sessionGrant": .null]])]
        server.failure = .network
        server.losesReply = true
        let store = server.store()
        await store.load()
        #expect(await store.decide(.deny) == false)
        #expect(store.current == nil && store.error == nil && server.resolved.count == 1)
    }

    @Test func ownWordsSurviveLeavingTheThreadUntilAnswered() async throws {
        let server = Server()
        server.items = [try interaction(decision, origin: owner)]
        var drafts: [String: String] = [:]
        func open() -> InteractionStore {
            InteractionStore(threadId: "t", source: .init(
                load: { _ in server.items }, resolve: { _, _ in }, answerDecision: { _, _, body in server.decisions.append(body); server.items = [] }, cancel: { _ in },
                draft: { drafts[$0] ?? "" }, keep: { drafts[$1] = $0 }, forget: { drafts[$0] = nil }
            ))
        }
        let left = open()
        await left.load()
        left.comment("после обеда")
        let store = open()
        await store.load()
        #expect(store.form?.comment == "после обеда")
        drafts[try #require(store.fieldKey)] = "после обеда, в два"
        store.recall()
        await store.advance()
        #expect(server.decisions == [["answers": [["choice": 2, "comment": "после обеда, в два"]]]] && drafts.isEmpty)
    }

    @Test func refreshKeepsTheChoiceOfTheSameQuestion() async throws {
        let server = Server()
        server.items = [try interaction(choice)]
        let store = server.store()
        await store.load()
        store.toggle("now")
        await store.load()
        #expect(store.form?.selected == ["now"])
    }

    @Test func secretsAreForgottenOnceSent() async throws {
        let server = Server()
        server.items = [try plugin("secrets", "secret-request", secrets)]
        server.failure = .network
        let store = server.store()
        await store.load()
        for name in ["A_KEY", "B_KEY"] { store.set(.text("x"), for: name) }
        await store.load()
        #expect(await store.submit() == false)
        #expect(store.input?.text("A_KEY") == "x", "без сети введённое остаётся")
        server.failure = nil
        #expect(await store.submit())
        #expect(store.input == nil && store.current == nil)
        #expect(server.resolved == [["value": ["values": ["A_KEY": "x", "B_KEY": "x"]]]])
    }
}
