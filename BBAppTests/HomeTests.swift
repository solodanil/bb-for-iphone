import Foundation
import Testing
@testable import BBApp

private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
    return calendar
}

/// 26 декабря 2026 по Москве.
private func at(_ hour: Int, _ minute: Int = 0) -> Date { calendar.date(from: DateComponents(year: 2026, month: 12, day: 26, hour: hour, minute: minute))! }

private func thread(_ id: String, _ project: String = "p1", _ at: Int = 0, waiting: Bool = false, status: String = "idle", isRead: Bool = true) -> ThreadSummary {
    ThreadSummary(["id": .string(id), "title": .string(id), "projectId": .string(project), "status": .string(status), "hasPendingInteraction": .bool(waiting),
                   "latestAttentionAt": .int(1_000_000 + at), "lastReadAt": .int(isRead ? 9_000_000_000 : 0)])!
}

struct HomeBriefTests {
    private let brief = TodayBrief(["brief": [
        // Агент дописывает новые встречи в конец, порядок в брифе не гарантирован.
        "plan": [["title": "Праздник"], ["title": "Созвон", "start": "15:00", "end": "15:30"], ["title": "Почта", "start": "10:00", "end": "11:00"],
                 ["title": "Ужин", "start": "19:30", "hint": "выезжать в 18:50"], ["title": "Поезд", "start": "23:10", "end": "01:00"]],
        "phrases": ["morning": "До обеда тихо, успеешь [разобрать почту](mail). [Смету](?) ты обещал.", "day": "День", "evening": "", "night": "Нет такой"],
        "errands": [["id": "mail", "title": "Разобрать почту", "hint": "", "text": "Разбери почту"], ["id": "mail", "title": "Повтор", "text": "т"], ["id": "x", "title": "Без текста"], ["id": "ira", "title": "Письмо Ире", "hint": "обещал к вечеру", "text": "Напиши"]],
    ]])

    @Test func phraseFollowsTheClock() {
        #expect(brief.phrase(at: at(11, 59), calendar)?.pieces.count == 5)
        #expect(brief.phrase(at: at(12), calendar)?.pieces.map(\.text) == ["День"])
        #expect(brief.phrase(at: at(17, 59), calendar) != nil)
        #expect(brief.phrase(at: at(18), calendar) == nil, "пустую фразу не показываем")
    }

    @Test func phraseMarksLinks() {
        let pieces = brief.phrase(at: at(9), calendar)?.pieces ?? []
        #expect(pieces.map(\.text) == ["До обеда тихо, успеешь ", "разобрать почту", ". ", "Смету", " ты обещал."])
        #expect(pieces.map(\.isLink) == [false, true, false, true, false])
        #expect(pieces[1].errand == "mail")
        #expect(TodayBrief.Phrase("Обычные [скобки] и (круглые)").pieces.map(\.text) == ["Обычные [скобки] и (круглые)"])
    }

    @Test func errandsNeedText() {
        #expect(brief.errands == [.init(id: "mail", title: "Разобрать почту", note: nil, text: "Разбери почту"), .init(id: "ira", title: "Письмо Ире", note: "Обещал к вечеру", text: "Напиши")])
    }

    @Test func meetingsLeaveWhenOver() {
        #expect(brief.meetings(at: at(9), calendar).map(\.title) == ["Почта", "Созвон"])
        #expect(brief.meetings(at: at(10, 59), calendar).map(\.title) == ["Почта", "Созвон"], "идущая встреча остаётся")
        #expect(brief.meetings(at: at(11), calendar).map(\.title) == ["Созвон", "Ужин"])
        #expect(brief.meetings(at: at(20), calendar).map(\.title) == ["Поезд"])
        #expect(brief.meetings(at: at(23, 50), calendar).map(\.title) == ["Поезд"], "уходит за полночь")
        #expect(brief.meetings(at: at(11), calendar).map(\.summary) == ["15:00, 30 минут", "19:30, выезжать в 18:50"])
        #expect(brief.meetings(at: at(20), calendar).first?.summary == "23:10, 1 ч 50 мин" && brief.meetings(at: at(9), calendar).first?.summary == "10:00, 1 час")
    }

    @Test func deadlineLeavesSoon() {
        let deadline = TodayBrief(["brief": ["plan": [["title": "Сдать отчёт", "start": "15:00", "end": "15:00"]]]])
        #expect(deadline.meetings(at: at(14), calendar).first?.summary == "15:00")
        #expect(deadline.meetings(at: at(15, 29), calendar).count == 1 && deadline.meetings(at: at(15, 30), calendar).isEmpty)
    }

    @Test func callLinkIsOnlyHttps() {
        func link(_ value: JSONValue) -> URL? { TodayBrief(["brief": ["plan": [["title": "Созвон", "start": "15:00", "link": value]]]]).plan.first?.link }
        #expect(link("https://meet.example.com/abc")?.absoluteString == "https://meet.example.com/abc")
        #expect(link("http://meet.example.com") == nil && link("tel:112") == nil && link("https://") == nil && link(1) == nil)
        #expect(brief.plan.allSatisfy { $0.link == nil })
    }

    @Test func oldBriefStillWorks() {
        let old = TodayBrief(["brief": ["texts": ["lead": "Тихий день"], "plan": [["title": "Созвон", "start": "15:00"]], "promises": [], "ahead": []]])
        #expect(old.hasBrief && old.phrases.isEmpty && old.errands.isEmpty && old.phrase(at: at(9), calendar) == nil)
        #expect(old.meetings(at: at(9), calendar).map(\.summary) == ["15:00"])
        let odd = TodayBrief(["brief": ["phrases": "строка", "errands": ["mail": 1]]])
        #expect(odd.phrases.isEmpty && odd.errands.isEmpty)
    }
}

struct HomeRowsTests {
    private let day = TodayBrief(["brief": ["plan": [["title": "Созвон", "start": "15:00"]]]])
    private let crowd = (1...8).map { thread("w\($0)", "p1", $0, waiting: true) } + [thread("run", status: "active"), thread("new", isRead: false), thread("old")]

    @Test func keepsLimits() {
        let rows = HomeRows(threads: crowd, brief: day, now: at(9), calendar)
        #expect(rows.waiting.map(\.id) == ["w8", "w7", "w6"])
        #expect(rows.hidden == 5 && rows.more == "Ещё 5 ждут ответа")
        #expect(rows.meetings.count == 1 && rows.threads.isEmpty)
        #expect(HomeRows(threads: Array(crowd.prefix(4)), brief: day, now: at(9), calendar).more == "Ещё 1 ждёт ответа")
        let all = HomeRows(threads: crowd, brief: day, showsAll: true, now: at(9), calendar)
        #expect(all.waiting.count == 8 && all.hidden == 0)
    }

    @Test func withoutBriefShowsThreads() {
        #expect(HomeRows(threads: crowd, brief: nil, now: at(9), calendar).threads.map(\.id) == ["run", "new"])
        #expect(HomeRows(threads: crowd, brief: nil, isLoading: true, now: at(9), calendar).threads.isEmpty, "бриф ещё может прийти")
        #expect(HomeRows(threads: crowd, brief: day, now: at(21), calendar).threads.map(\.id) == ["run", "new"], "день кончился, показывать больше нечего")
    }

    @Test func answeredLeavesAtOnce() {
        let rows = HomeRows(threads: crowd, answered: ["w8"], brief: day, now: at(9), calendar)
        #expect(rows.waiting.map(\.id) == ["w7", "w6", "w5"] && rows.hidden == 4)
    }

    @Test func chosenAnswerStaysInSight() {
        // Пока шёл отсчёт, пришли вопросы новее: строку с «Отменить» они не вытесняют.
        let rows = HomeRows(threads: crowd, replying: ["w1"], brief: day, now: at(9), calendar)
        #expect(rows.waiting.map(\.id) == ["w8", "w7", "w6", "w1"] && rows.hidden == 4)
    }

    @Test func runningThreadsSayHowLong() {
        // Прошлый ответ был вчера, а работа началась только что: считаем от начала работы.
        let running = thread("r", status: "active").with(["statusChangedAt": .int(90_000_000)])
        func note(_ minutes: Double) -> String { HomeRows.note(on: running, now: Date(timeIntervalSince1970: 90_000 + minutes * 60)) }
        #expect(HomeRows.note(on: thread("r", status: "active")) == "Работает", "без времени начала минут не выдумываем")
        #expect(note(0.5) == "Работает" && note(1) == "Работает 1 минуту" && note(12) == "Работает 12 минут" && note(65) == "Работает 1 ч 5 мин")
        #expect(HomeRows.note(on: thread("n", isRead: false)) == "Готово, можно посмотреть")
    }

    @Test func projectShowsItsThreadsAndTasks() {
        let board = TaskBoard(projects: ["projects": [["id": "tp1", "name": "Заметки", "linkedBbProjectId": "p1"], ["id": "tp2", "name": "Без связи", "linkedBbProjectId": .null]]],
                              tasks: ["tasks": [["id": "a", "projectId": "tp1", "key": "NOTE-109", "title": "Экспорт", "status": "todo"], ["id": "b", "projectId": "tp1", "title": "Идёт", "status": "in_progress"],
                                                ["id": "c", "projectId": "tp2", "title": "Чужая", "status": "todo"]]], meta: nil)
        let threads = [thread("w", waiting: true), thread("r", status: "active"), thread("n", isRead: false), thread("old"), thread("x", "p2", waiting: true)]
        let rows = ProjectRows(project: "p1", threads: threads, board: board)
        #expect(rows.waiting.map(\.id) == ["w"] && rows.threads.map(\.id) == ["r", "n"] && rows.tasks.map(\.id) == ["a"])
        #expect(rows.tasks.first?.assignment == "Сделай задачу NOTE-109 «Экспорт»")
        let empty = ProjectRows(project: "p3", threads: threads, board: nil)
        #expect(empty.waiting.isEmpty && empty.threads.isEmpty && empty.tasks.isEmpty)
    }

    @Test func recentProjectsKeepOrderAndSelectionIsVisible() {
        let projects = (1...14).map { Project(id: "p\($0)", name: "p\($0)") }
        let tree = ProjectPickerTree(projects: projects, folders: nil)
        let threads = projects.enumerated().map { thread("t\($0)", $1.id, $0 * 1000) }
        let shelf = ProjectShelf(projects: tree.recent(threads, limit: ProjectShelf.size).compactMap(\.project))
        #expect(shelf.projects == (3...14).reversed().map { "p\($0)" })
        #expect(tree.recent(threads).map(\.project) == ["p14", "p13", "p12", "p11"], "на старом экране недавних по-прежнему четыре")
        #expect(shelf.shown(selected: nil) == shelf.projects && shelf.shown(selected: "p3") == shelf.projects)
        #expect(shelf.shown(selected: "p1") == ["p1"] + shelf.projects, "проекта нет в ряду, поэтому он встаёт первым")
    }

    @Test func shelfShowsStates() {
        let threads = [thread("a", "p1", waiting: true), thread("b", "p1", status: "active"), thread("c", "p2", status: "active"), thread("d", "p9", waiting: true)]
        let shelf = ProjectShelf(projects: ["p1", "p2", "p3", "p4"])
        #expect(ProjectShelf.mark(of: "p1", in: threads) == .waiting && ProjectShelf.mark(of: "p1", in: threads, answered: ["a"]) == .working)
        #expect(ProjectShelf.mark(of: "p2", in: threads) == .working && ProjectShelf.mark(of: "p3", in: threads) == nil)
        #expect(shelf.rest(in: threads) == .waiting && shelf.rest(in: threads, answered: ["d"]) == nil)
        #expect(ProjectShelf(projects: ["p1", "p9"]).rest(in: threads) == nil)
        #expect(shelf.rest(in: [thread("e", ProjectChoice.personal, waiting: true)]) == nil, "на экране «Проекты» такого треда нет")
    }
}

struct ErrandBookTests {
    private let mail = TodayBrief.Errand(id: "mail", title: "Разобрать почту", note: nil, text: "Разбери почту за выходные и верни сводку")
    private let ira = TodayBrief.Errand(id: "ira", title: "Письмо Ире", note: nil, text: "Подготовь черновик письма для Иры")
    private let olya = TodayBrief.Errand(id: "olya", title: "Письмо Оле", note: nil, text: "Подготовь черновик письма для Оли")

    private func open(_ book: ErrandBook, _ field: String, day: String = "2026-12-28") -> [String] { book.open([mail, ira, olya], field: field, day: day).map(\.id) }

    @Test func textGoesToTheField() {
        #expect(ErrandBook.adding(mail.text, to: "") == mail.text)
        #expect(ErrandBook.adding(mail.text, to: "Сначала кофе\n") == "Сначала кофе\n" + mail.text)
        #expect(ErrandBook.adding(mail.text, to: mail.text + "!") == mail.text + "!", "второй раз то же не добавляем")
    }

    @Test func takenLeavesAndComesBack() {
        var book = ErrandBook()
        #expect(open(book, "") == ["mail", "ira", "olya"])
        book.take(ira)
        #expect(open(book, ira.text) == ["mail", "olya"], "похожее поручение остаётся")
        #expect(open(book, "Подготовь короткий черновик письма для Иры") == ["mail", "olya"], "текст поправили")
        #expect(open(book, "") == ["mail", "ira", "olya"], "стёрли, значит, вернулось")
        #expect(open(book, "Сначала кофе") == ["mail", "ira", "olya"])
    }

    @Test func similarErrandDoesNotStandForErased() {
        var book = ErrandBook()
        book.take(ira)
        let kept = book.settle([mail, ira, olya], field: ira.text + " сегодня")
        let erased = book.settle([mail, ira, olya], field: "")
        #expect(!kept && erased && book.taken.isEmpty)
        book.take(olya)
        #expect(open(book, olya.text) == ["mail", "ira"])
        book.send(olya.text, from: [mail, ira, olya], day: "2026-12-28")
        #expect(book.sent == ["olya"], "письмо Ире не отправляли")
    }

    @Test func sentStaysAwayUntilTomorrow() {
        var book = ErrandBook()
        func send(_ message: String, day: String = "2026-12-28") { book.send(message, from: [mail, ira], day: day) }
        send("Просто сообщение")
        #expect(book.sent.isEmpty)
        book.take(mail)
        send("Передумал, вот другое")
        #expect(book.sent.isEmpty)
        // Черновик с поручением пережил перезапуск, вместе с ним и то, что оно взято.
        book.take(mail)
        book = ErrandBook(stored: book.stored)
        #expect(open(book, mail.text) == ["ira", "olya"])
        send(mail.text)
        #expect(book.sent == ["mail"] && book.taken.isEmpty)
        #expect(open(book, "") == ["ira", "olya"] && open(ErrandBook(stored: book.stored), "") == ["ira", "olya"], "помним и после перезапуска")
        #expect(open(book, "", day: "2026-12-29") == ["mail", "ira", "olya"])
        book.take(ira)
        send(ira.text, day: "2026-12-29")
        #expect(book.sent == ["ira"])
        #expect(ErrandBook(stored: nil).sent.isEmpty && ErrandBook(stored: "").sent.isEmpty)
    }
}

@MainActor struct HomeQuestionsTests {
    final class Server {
        var items: [String: [PendingInteraction]] = [:]
        var sent: [(String, [String: PendingInteraction.Answer])] = []
        var error: APIError?
        var reports: [String] = []
        var awake = 0
        var expire: () -> Void = {}
        var loads = 0
        var latency: Duration = .zero

        func store(delay: Duration) -> HomeQuestions {
            HomeQuestions(source: .init(
                load: {
                    self.loads += 1
                    if self.latency > .zero { try await Task.sleep(for: self.latency) }
                    return self.items[$0] ?? []
                },
                send: { interaction, answers in
                    if let error = self.error { throw error }
                    self.sent.append((interaction.id, answers))
                },
                stayAwake: { expired in
                    self.awake += 1
                    self.expire = expired
                    return { self.awake -= 1 }
                },
                report: { self.reports.append($0) }
            ), delay: delay)
        }
    }

    private func question(_ id: String = "i1", thread: String = "t", options: [JSONValue] = [["value": "now", "label": "Сейчас"], ["value": "later", "label": "После релиза"]], count: Int = 1, multi: Bool = false) -> PendingInteraction {
        PendingInteraction(["id": .string(id), "threadId": .string(thread), "status": "pending", "payload": ["kind": "user_question", "questions": .array((0..<count).map {
            ["id": .string("q\($0)"), "prompt": "Когда мержить?", "multiSelect": .bool(multi), "allowFreeText": true, "options": .array(options)]
        })]])!
    }

    private func settle(_ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(done())
    }

    private func start(_ server: Server, delay: Duration) async throws -> (HomeQuestions, PendingInteraction, PendingInteraction.Option) {
        server.items["t"] = [question()]
        let store = server.store(delay: delay)
        await store.load(["t"])
        let interaction = try #require(store.questions["t"])
        return (store, interaction, try #require(interaction.quickQuestion?.options.last))
    }

    @Test func fiveSecondsIsTheDefault() { #expect(HomeQuestions.delay == .seconds(5)) }

    @Test func onlyOneSimpleQuestionIsQuick() {
        #expect(question().quickQuestion?.id == "q0")
        #expect(question(options: []).quickQuestion == nil && question(count: 2).quickQuestion == nil && question(multi: true).quickQuestion == nil)
    }

    @Test func nothingLeavesBeforeTheDelay() async throws {
        let server = Server()
        let (store, interaction, option) = try await start(server, delay: .milliseconds(200))
        store.answer(option, to: interaction)
        #expect(store.replies["t"]?.option == option && server.sent.isEmpty && server.awake == 1)
        store.answer(try #require(interaction.quickQuestion?.options.first), to: interaction)
        #expect(store.replies["t"]?.option == option, "второй тап ответ не меняет")
        try await Task.sleep(for: .milliseconds(60))
        #expect(server.sent.isEmpty)
        try await settle { store.replies.isEmpty }
        #expect(server.sent.count == 1 && server.sent.first?.0 == "i1" && server.sent.first?.1 == ["q0": .init(selected: ["later"])])
        #expect(store.answered == ["t"] && store.questions.isEmpty)
        try await settle { server.awake == 0 }
        // Сервер ещё отдаёт отвеченный вопрос: второй раз его не показываем.
        await store.load(["t"])
        #expect(store.questions.isEmpty && store.answered == ["t"])
        server.items["t"] = [question("i2")]
        await store.load(["t"])
        #expect(store.questions["t"]?.id == "i2" && store.answered.isEmpty, "новый вопрос того же треда виден")
    }

    @Test func secondQuestionOfTheThreadComesUp() async throws {
        let server = Server()
        let (store, interaction, option) = try await start(server, delay: .milliseconds(10))
        server.items["t"] = [question(), question("i2")]
        store.answer(option, to: interaction)
        try await settle { store.questions["t"]?.id == "i2" }
        #expect(store.answered.isEmpty && store.replies.isEmpty, "тред всё ещё ждёт")
    }

    /// Список обновляется чаще, чем отвечает медленная связь: вопрос всё равно виден, а запросы не копятся.
    @Test func frequentReloadsMergeIntoOne() async throws {
        let server = Server()
        server.items = ["t": [question()]]
        server.latency = .milliseconds(50)
        let store = server.store(delay: .seconds(5))
        let first = Task { await store.load(["t"]) }
        try await settle { server.loads == 1 }
        let others = (0..<5).map { _ in Task { await store.load(["t"]) } }
        await first.value
        for other in others { await other.value }
        #expect(store.questions["t"] != nil)
        #expect(server.loads == 2, "пять просьб во время круга стали одной")
    }

    @Test func undoSendsNothing() async throws {
        let server = Server()
        let (store, interaction, option) = try await start(server, delay: .milliseconds(60))
        store.answer(option, to: interaction)
        #expect(store.undo("t")?.option == option)
        try await Task.sleep(for: .milliseconds(150))
        #expect(server.sent.isEmpty && store.replies.isEmpty && store.answered.isEmpty && store.questions["t"] == interaction)
        #expect(server.awake == 0)
    }

    @Test func systemTakingTheTimeAwayCancels() async throws {
        let server = Server()
        let (store, interaction, option) = try await start(server, delay: .milliseconds(60))
        store.answer(option, to: interaction)
        server.expire()
        try await Task.sleep(for: .milliseconds(150))
        #expect(server.sent.isEmpty && store.replies.isEmpty && server.awake == 0)
    }

    @Test func openingTheThreadKeepsTheChoice() async throws {
        let server = Server()
        let (store, interaction, option) = try await start(server, delay: .milliseconds(60))
        store.answer(option, to: interaction)
        let started = try #require(store.undo("t"))
        func opened(_ items: [PendingInteraction]) async -> InteractionStore {
            let thread = InteractionStore(threadId: "t", started: started, source: .init(load: { _ in items }, resolve: { _, _ in }, answerDecision: { _, _, _ in }, cancel: { _ in }))
            await thread.load()
            return thread
        }
        #expect(await opened([interaction]).form?.selected == ["later"])
        #expect(await opened([question("i2")]).form?.selected == [], "у другого вопроса ничего не отмечаем")
        try await Task.sleep(for: .milliseconds(150))
        #expect(server.sent.isEmpty)
    }

    @Test func answeredElsewhereCancels() async throws {
        let server = Server()
        let (store, interaction, option) = try await start(server, delay: .milliseconds(60))
        store.answer(option, to: interaction)
        server.items["t"] = []
        await store.load(["t"])
        try await Task.sleep(for: .milliseconds(150))
        #expect(server.sent.isEmpty && store.replies.isEmpty && server.reports.isEmpty)
    }

    @Test func failureBringsTheQuestionBack() async throws {
        let server = Server()
        let (store, interaction, option) = try await start(server, delay: .milliseconds(10))
        server.error = .network
        store.answer(option, to: interaction)
        try await settle { store.replies.isEmpty }
        #expect(server.reports.count == 1 && store.questions["t"] == interaction && store.answered.isEmpty)
        // Связь оборвалась, но ответ дошёл: жаловаться не на что.
        server.items["t"] = []
        store.answer(option, to: interaction)
        try await settle { store.replies.isEmpty }
        #expect(server.reports.count == 1 && store.answered == ["t"])
    }

    @Test func signOutForgetsTheAnswer() async throws {
        let server = Server()
        let (store, interaction, option) = try await start(server, delay: .milliseconds(30))
        store.answer(option, to: interaction)
        store.clear()
        try await Task.sleep(for: .milliseconds(100))
        #expect(server.sent.isEmpty && store.questions.isEmpty)
    }
}
