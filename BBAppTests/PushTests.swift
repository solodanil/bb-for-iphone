import Foundation
import Testing
import UIKit
import UserNotifications
@testable import BBApp

struct PushTests {
    @Test func tokenIsMarkedForTheRelay() {
        #expect(PushToken.string(Data([0x00, 0xAB, 0x0F]), bundle: "SoloSystems.BBApp") == "apns:SoloSystems.BBApp:00ab0f")
    }

    @Test func readsThreadFromPayload() {
        let finished = PushMessage(["aps": ["alert": ["title": "Тред"]], "kind": "turn-finished", "threadId": "thr_1"])
        #expect(finished.threadId == "thr_1")
        #expect(!finished.isDismissal)
        #expect(PushMessage(["kind": "dismiss", "threadId": "thr_1", "aps": ["content-available": 1]]).isDismissal)
        #expect(PushMessage(["kind": "message"]).threadId == nil)
    }

    /// Вопросы ask-owner и конец работы от quiet-finish приходят с одной пометкой, поэтому расширение спрашивает сервер.
    @Test(arguments: [("message", true, true), ("pending-interaction", true, false), ("turn-finished", false, true), ("dismiss", false, false)])
    func looksForQuestionBeforeReply(_ kind: String, _ mayWait: Bool, _ takesReply: Bool) {
        let message = PushMessage(["kind": kind, "threadId": "thr_1"])
        #expect(message.mayWait == mayWait)
        #expect(message.takesReply == takesReply)
    }

    @Test func readElsewhereIsSweptButNewerStays() throws {
        let json = Data(#"{"aps":{"content-available":1},"kind":"dismiss","threadId":"thr_1","at":2000,"read":{"thr_1":2000}}"#.utf8)
        let read = PushMessage(try #require(JSONSerialization.jsonObject(with: json) as? [String: Any])).read
        #expect(read == ["thr_1": 2000])
        func isRead(_ thread: String, at: Double?, delivered: Double = 9) -> Bool {
            var info: [String: Any] = ["kind": "turn-finished", "threadId": thread]
            info["at"] = at
            return PushSweep.isRead(PushMessage(info), delivered: Date(timeIntervalSince1970: delivered), read)
        }
        #expect(isRead("thr_1", at: 1000), "пришло поздно, но отправлено до прочтения")
        #expect(!isRead("thr_1", at: 3000), "агент закончил ещё раз уже после прочтения")
        #expect(!isRead("thr_2", at: 1000))
        #expect(isRead("thr_1", at: nil, delivered: 1))
        #expect(!isRead("thr_1", at: nil, delivered: 3))
    }

    @MainActor @Test func switchIsRemembered() throws {
        let name = "push-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        #expect(PushCenter(defaults: defaults).isEnabled, "по умолчанию включены")
        PushCenter(defaults: defaults).setEnabled(false)
        #expect(!PushCenter(defaults: defaults).isEnabled)
    }
}

private func interaction(_ payload: JSONValue, id: String = "i", origin: JSONValue = .null, status: String = "pending") throws -> PendingInteraction {
    try #require(PendingInteraction(["id": .string(id), "threadId": "t", "status": .string(status), "payload": payload, "origin": origin]))
}

private func command(_ text: String, decisions: JSONValue = ["allow_once", "allow_for_session", "deny"]) -> JSONValue {
    ["kind": "approval", "availableDecisions": decisions, "subject": ["kind": "command", "command": .string(text), "cwd": "~/app"]]
}

private func question(_ labels: [String], isMultiple: Bool = false, allowsText: Bool = true) -> JSONValue {
    ["id": "q", "prompt": "Когда?", "multiSelect": .bool(isMultiple), "allowFreeText": .bool(allowsText), "required": true,
     "options": .array(labels.map { ["value": .string("v-" + $0), "label": .string($0)] })]
}

private func asking(_ questions: JSONValue...) -> JSONValue { ["kind": "user_question", "questions": .array(questions)] }

private let owner: JSONValue = ["kind": "plugin", "pluginId": "ask-owner", "rendererId": "decision"]
private let decision: JSONValue = ["kind": "plugin", "title": "Решение", "data": ["id": "dec_1", "ask": [
    "context": "Оба чистые", "questions": [["question": "Мержить сейчас?", "recommended": 2, "why": "PR меняет вход", "options": [["label": "Да"], ["label": "Нет", "detail": "После релиза"]]]],
]]]

struct PushCardTests {
    @Test func showsTheWholeCommand() throws {
        let card = PushCard(try interaction(command("cd build &&\nrm -rf .")))
        #expect(card.body == "cd build &&\nrm -rf .\n~/app")
        #expect(card.subtitle == "Разрешить команду?")
        #expect(card.buttons == [.allow, .deny])
    }

    @Test(arguments: [String(repeating: "a", count: 600), Array(repeating: "ls", count: 20).joined(separator: "\n")])
    func longCommandCanBeAllowedButSaysItIsCut(_ text: String) throws {
        let card = PushCard(try interaction(command(text)))
        #expect(card.buttons == [.allow, .deny])
        #expect(card.body.contains("Здесь не всё"))
    }

    @Test func offersOnlyWhatTheServerAccepts() throws {
        #expect(PushCard(try interaction(command("ls", decisions: ["allow_for_session", "deny"]))).buttons == [.deny], "разрешение из уведомления всегда разовое")
    }

    @Test func optionsBecomeButtons() throws {
        let card = PushCard(try interaction(asking(question(["Сейчас", "Потом"]))))
        #expect(card.body == "Когда?")
        #expect(card.buttons == [.option(value: "v-Сейчас", label: "Сейчас"), .option(value: "v-Потом", label: "Потом"), .reply(title: "Свой ответ")])
        #expect(PushCard(try interaction(asking(question(["Да"], allowsText: false)))).buttons == [.option(value: "v-Да", label: "Да")])
        #expect(PushCard(try interaction(asking(question([])))).buttons == [PushCard.answer])
    }

    @Test func explainsOptionsInText() throws {
        let card = PushCard(try interaction(decision, origin: owner))
        #expect(card.body == "Оба чистые\nМержить сейчас?\n• Да\n• Нет: После релиза. Советую: PR меняет вход")
        #expect(card.buttons.map(\.title) == ["Да", "Нет", "Свой ответ"])
    }

    @Test func linksInDecisionsBecomePlainText() throws {
        let card = PushCard(try interaction(["kind": "plugin", "title": "Решение", "data": ["id": "dec_1", "ask": [
            "context": "Смотри [Figma](https://figma.com/a)", "questions": [["question": "Берём [макет](https://figma.com/b)?", "recommended": 1, "why": "есть [разбор](https://a.b)", "options": [["label": "Да"], ["label": "Нет"]]]],
        ]]], origin: owner))
        #expect(card.body == "Смотри Figma\nБерём макет?\n• Да: Советую: есть разбор\n• Нет")
    }

    @Test func complexQuestionsOpenTheApp() throws {
        #expect(PushCard(try interaction(asking(question(["1", "2", "3", "4"])))).buttons.isEmpty)
        #expect(PushCard(try interaction(asking(question(["1", "2"], isMultiple: true)))).buttons.isEmpty)
        #expect(PushCard(try interaction(asking(question(["1"]), question(["2"])))).buttons.isEmpty)
        let plan = PushCard(try interaction(["kind": "approval", "availableDecisions": ["allow_once", "deny"], "subject": ["kind": "plan", "plan": "# Лента\n\nШаги"]]))
        #expect(plan.buttons.isEmpty)
        #expect(plan.body == "Лента")
    }

    @Test func formsAreFilledInTheApp() throws {
        let secrets: JSONValue = ["kind": "plugin", "title": "Add secrets", "data": [
            "purpose": "Ключи для карт", "destination": ["kind": "dotenv", "path": "/app/.env"], "fields": [["name": "MAPS_KEY"]],
        ]]
        let card = PushCard(try interaction(secrets, origin: ["kind": "plugin", "pluginId": "secrets", "rendererId": "secret-request"]))
        #expect(card.subtitle == "Нужен ключ")
        #expect(card.body == "Ключи для карт")
        #expect(card.buttons.isEmpty)
    }

    @Test(arguments: [0, 2]) func hiddenParametersCanBeAllowedButAreMentioned(_ hidden: Int) throws {
        let card = PushCard(try interaction(["kind": "provider-codex/mcp-elicitation", "title": "sheets", "data": [
            "kind": "tool_approval", "serverName": "sheets", "message": "Записать?", "toolName": "append_rows", "omittedParamCount": .int(hidden),
        ]]))
        #expect(card.buttons == [.allow, .deny])
        #expect(card.body.contains("Здесь не всё") == (hidden > 0))
    }
}

struct PushRepliesTests {
    private actor Server {
        var pending: [PendingInteraction]
        var log: [String] = []
        var failures: [SharedClient.Failure]
        /// Ответ дошёл, хотя связь оборвалась.
        let swallows: Bool

        init(_ pending: [PendingInteraction] = [], failures: [SharedClient.Failure] = [], swallows: Bool = false) {
            self.pending = pending
            self.failures = failures
            self.swallows = swallows
        }

        func accept(_ entry: String, _ id: String? = nil) throws {
            log.append(entry)
            if failures.isEmpty || swallows { pending.removeAll { $0.id == id } }
            if !failures.isEmpty { throw failures.removeFirst() }
        }
    }

    private func replies(_ server: Server) -> PushReplies {
        PushReplies(source: .init(
            load: { _ in await server.pending },
            resolve: { try await server.accept("resolve \(String(decoding: try $1.data(), as: UTF8.self))", $0.id) },
            answerDecision: { try await server.accept("decision \($0) \(String(decoding: try $2.data(), as: UTF8.self))", $1.id) },
            send: { text, thread, key in try await server.accept("send \(thread) \(text) \(key)") }
        ))
    }

    @Test func readsActions() {
        #expect(PushReply(action: PushButton.option(value: "a.b", label: "").id, text: nil) == .option("a.b"))
        #expect(PushReply(action: "reply", text: "  да \n") == .text("да"))
        #expect(PushReply(action: "reply", text: " ") == nil)
        #expect(PushReply(action: "com.apple.UNNotificationDismissActionIdentifier", text: nil) == nil)
    }

    @Test func allowsOnce() async throws {
        let server = Server([try interaction(command("ls"))])
        #expect(await replies(server).send(.allow, thread: "t", interaction: "i") == .sent)
        #expect(await server.log.count == 1)
        #expect(await server.log[0].contains("allow_once"))
    }

    @Test func oldButtonNeverAnswersTheNextQuestion() async throws {
        let server = Server([try interaction(command("rm -rf /"), id: "next")])
        #expect(await replies(server).send(.allow, thread: "t", interaction: "old") == .late)
        #expect(await server.log.isEmpty)
    }

    @Test func secondTapWhileResolvingIsLate() async throws {
        let server = Server([try interaction(command("ls"), status: "resolving")])
        #expect(await replies(server).send(.allow, thread: "t", interaction: "i") == .late)
        #expect(await server.log.isEmpty)
    }

    @Test func answersDecisionByNumber() async throws {
        let server = Server([try interaction(decision, origin: owner)])
        #expect(await replies(server).send(.option("2"), thread: "t", interaction: "i") == .sent)
        #expect(await server.log == [#"decision dec_1 {"answers":[{"choice":2,"comment":""}]}"#] || server.log == [#"decision dec_1 {"answers":[{"comment":"","choice":2}]}"#])
    }

    /// Вопросы агента и плагинов сервер принимает по разным адресам и в разной обёртке.
    @Test func answersGoWhereTheServerWaits() throws {
        let plugin: JSONValue = ["kind": "plugin", "title": "Вопрос", "data": ["questions": [question(["Да"])]]]
        let asked = try interaction(plugin, origin: ["kind": "plugin", "pluginId": "ask-user-question", "rendererId": "ask-user-question"])
        #expect(PushReplies.Source.path(asked, asked.route) == "threads/t/interactions/i/respond")
        #expect(PushReplies.answer(.option("v-Да"), to: asked) == ["value": ["answers": ["q": ["selected": ["v-Да"]]]]])
        let usual = try interaction(command("ls"))
        #expect(PushReplies.Source.path(usual, usual.route) == "threads/t/interactions/i/resolve")
    }

    @Test func rejectsForeignOption() throws {
        let item = try interaction(asking(question(["Да"], allowsText: false)))
        #expect(PushReplies.answer(.option("v-Нет"), to: item) == nil)
        #expect(PushReplies.answer(.text("своё"), to: item) == nil)
        #expect(PushReplies.answer(.allow, to: item) == nil)
        #expect(PushReplies.answer(.option("v-Да"), to: item) == ["kind": "user_answer", "answers": ["q": ["selected": ["v-Да"]]]])
    }

    @Test func brokenConnectionIsNotRepeatedForAnswers() async throws {
        let failed = Server([try interaction(command("ls"))], failures: [.network])
        let outcome = await replies(failed).send(.allow, thread: "t", interaction: "i")
        guard case .failed(let text) = outcome else { Issue.record("\(outcome)"); return }
        #expect(text.contains("мог не дойти"))
        #expect(await failed.log.count == 1)
        let swallowed = Server([try interaction(command("ls"))], failures: [.network], swallows: true)
        #expect(await replies(swallowed).send(.allow, thread: "t", interaction: "i") == .late)
    }

    @Test func messageIsRepeatedWithTheSameKey() async {
        let server = Server(failures: [.network])
        #expect(await replies(server).send(.text("дальше"), thread: "t", interaction: nil) == .sent)
        let log = await server.log
        #expect(log.count == 2 && log[0] == log[1])
        let busy = Server(failures: [.http(status: 409, code: "awaiting_user_interaction")])
        #expect(await replies(busy).send(.text("дальше"), thread: "t", interaction: nil) == .failed("Ответ не ушёл: сначала агент ждёт ответа на вопрос"))
    }

    @MainActor @Test func unsentTextIsKept() async throws {
        let name = "push-tests-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: name))
        defer { defaults.removePersistentDomain(forName: name) }
        let server = Server(failures: [.signedOut, .signedOut])
        let center = PushCenter(defaults: defaults, replies: replies(server))
        let message = PushMessage(["kind": "turn-finished", "threadId": "t"])
        await center.answer(.text("раз"), to: message, title: "Тред")
        await center.answer(.text("два"), to: message, title: "Тред")
        #expect(PushCenter(defaults: defaults).unsent == ["t": "раз\nдва"], "переживает закрытие приложения")
        #expect(center.takeUnsent() == ["t": "раз\nдва"])
        #expect(PushCenter(defaults: defaults).unsent.isEmpty)
    }
}

struct PushAvatarTests {
    private func folders(_ icons: JSONValue) throws -> ProjectFolders {
        try #require(ProjectFolders(["icons": icons, "layout": [
            "folders": [["id": "work", "name": "Работа", "color": "violet"], ["id": "ios", "name": "iOS"]],
            "children": ["root": ["folder:work", "project:solo"], "folder:work": ["folder:ios"], "folder:ios": ["project:app"]],
        ]]))
    }

    private func picture(_ draw: (CGContext) -> Void) -> UIImage {
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        return UIGraphicsImageRenderer(size: CGSize(width: 64, height: 64), format: format).image { draw($0.cgContext) }
    }

    @Test func takesOwnIconThenTheFolders() throws {
        let logo = Data([1, 2, 3])
        #expect(PushAvatar.art(of: "app", in: try folders(["project:app": .string("data:image/png;base64," + logo.base64EncodedString()), "folder:ios": "glyph:code"])) == .logo(logo))
        #expect(PushAvatar.art(of: "app", in: try folders(["folder:ios": "glyph:code"])) == .glyph("code", color: "violet"))
        #expect(PushAvatar.art(of: "app", in: try folders(["folder:work": "glyph:home"])) == .glyph("home", color: "violet"))
        #expect(PushAvatar.art(of: "solo", in: try folders(["folder:work": "glyph:home"])) == nil, "чужую папку не берём")
    }

    @Test func onlySolidLogosFillTheCircle() {
        let rounded = picture { $0.addPath(CGPath(roundedRect: CGRect(x: 0, y: 0, width: 64, height: 64), cornerWidth: 14, cornerHeight: 14, transform: nil)); $0.fillPath() }
        #expect(PushAvatar.fillsCircle(rounded), "скруглённые углы за кругом")
        #expect(!PushAvatar.fillsCircle(picture { $0.fillEllipse(in: CGRect(x: 12, y: 4, width: 40, height: 56)) }))
    }

    @Test func drawsEveryKind() throws {
        let logo = try #require(picture { $0.fill(CGRect(x: 0, y: 0, width: 64, height: 64)) }.pngData())
        let svg = Data(#"<svg xmlns="http://www.w3.org/2000/svg" viewBox="0 0 24 24"><path fill="currentColor" d="M2 2h20v20z"/></svg>"#.utf8)
        for art in [PushAvatar.Art.logo(logo), .logo(svg), .glyph("plane", color: nil), .glyph("нет такой", color: "blue")] {
            #expect(UIImage(data: try #require(PushAvatar.draw(art)))?.size.width == 120)
        }
        #expect(PushAvatar.draw(.logo(Data([1]))) == nil)
    }

    @Test func buttonsSurviveTheAvatar() throws {
        let content = UNMutableNotificationContent()
        content.title = "Тред"
        content.subtitle = "Разрешить команду?"
        content.body = "make"
        content.categoryIdentifier = "allow.deny"
        content.threadIdentifier = "thr_1"
        content.userInfo = ["threadId": "thr_1", PushMessage.interactionKey: "i"]
        let dressed = PushAvatar.dress(content, thread: "thr_1", avatar: try #require(PushAvatar.draw(.glyph("plane", color: nil))))
        #expect(dressed.categoryIdentifier == "allow.deny")
        #expect(dressed.threadIdentifier == "thr_1")
        #expect(PushMessage(dressed.userInfo).interactionId == "i")
        #expect(dressed.body == "Разрешить команду?\nmake" && dressed.title == "Тред", "подзаголовок у сообщений iOS не показывает")
    }
}
