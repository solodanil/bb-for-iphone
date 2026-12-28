import Foundation
import Testing
@testable import BBApp

private var calendar: Calendar {
    var calendar = Calendar(identifier: .gregorian)
    calendar.timeZone = TimeZone(identifier: "Europe/Moscow")!
    return calendar
}

/// Суббота, 26 декабря 2026, 12:00 по Москве.
private let noon = Date(timeIntervalSince1970: 1_798_275_600)

struct RuTests {
    @Test func wordsAndNumbers() {
        #expect(Ru.plural(1, "вариант", "варианта", "вариантов") == "1 вариант")
        #expect(Ru.plural(3, "вариант", "варианта", "вариантов") == "3 варианта")
        #expect(Ru.plural(11, "вариант", "варианта", "вариантов") == "11 вариантов")
        #expect(Ru.number(2140) == "2\u{A0}140")
        #expect(Ru.number(-1_234_567) == "−1\u{A0}234\u{A0}567")
        #expect(Ru.number(212) == "212")
        #expect(Ru.dollars(0.4) == "<$1")
        #expect(Ru.duration(minutes: 460) == "7 ч 40 мин")
        #expect(Ru.duration(minutes: 60) == "1 ч")
    }

    @Test func dates() {
        #expect(Ru.key(noon, calendar) == "2026-12-26")
        #expect(Ru.dayMonth(noon, calendar) == "26 декабря")
        #expect(Ru.weekday(noon, calendar) == "Суббота")
        #expect(Ru.ago(noon.addingTimeInterval(-1200), now: noon, calendar) == "20 минут назад")
        #expect(Ru.ago(noon.addingTimeInterval(-3 * 3600), now: noon, calendar) == "3 часа назад")
        #expect(Ru.ago(noon.addingTimeInterval(-86400), now: noon, calendar) == "вчера")
        #expect(Ru.moment(noon.addingTimeInterval(-86400 * 2), now: noon, calendar) == "24 декабря в 12:00")
        #expect(Ru.day("2026-12-30", calendar).map { Ru.dayMonth($0, calendar) } == "30 декабря")
        #expect(JSONValue.string("2026-12-26T09:00:00.000Z").isoDate == noon)
        #expect(JSONValue.string("2026-12-26T09:00:00Z").isoDate == noon)
    }
}

struct TodayBriefTests {
    private let brief = TodayBrief([
        "brief": ["texts": ["lead": "Тихий день"], "plan": [["icon": "x", "title": "Ужин", "hint": "ехать 40 минут", "start": "19:30"], ["icon": "x", "title": "Почта", "hint": "", "start": "09:00", "end": "11:00"], ["icon": "x", "title": "Весь день", "hint": ""]],
                  "promises": [["who": "Подрядчик", "what": "Отправить  смету", "late": true], ["who": "подрядчик", "what": "отправить смету", "late": false]], "ahead": []],
        "done": ["подрядчик|отправить смету"], "build": ["running": false], "morningHour": 7,
        "channels": ["items": [["title": "Новость", "channel": "Канал", "why": "", "link": "javascript:alert(1)"]]],
        "nights": [["date": "2026-12-26", "start": "2026-12-26T01:10", "end": "2026-12-26T08:50", "minutes": 460, "stages": ["deep": 80, "rem": 100, "light": 280]]],
        "workouts": [["start": "2026-12-25T12:00", "minutes": 52, "title": "Ноги", "sets": 9, "volume": 1000, "exercises": [["name": "Присед", "sets": 3, "best": "60 кг × 8"]]]],
    ])

    @Test func planGoesByTime() {
        #expect(brief.plan.map(\.title) == ["Весь день", "Почта", "Ужин"])
        #expect(brief.plan[1].time == "9:00")
        #expect(brief.plan[1].note == "До 11:00")
        #expect(brief.plan[2].note == "Ехать 40 минут")
        #expect(brief.plan[0].note == nil)
    }

    @Test func promisesKeepPluginKeys() {
        #expect(brief.promises.count == 1, "то же обещание другими буквами не повторяется")
        #expect(brief.done.contains(brief.promises[0].id))
    }

    @Test func onlyWebLinksOpen() { #expect(brief.posts.first?.link == nil) }

    @Test func factsOfYesterday() {
        let sections: [TodaySection.Source: TodaySection] = [
            .food: TodaySection(["status": "ok", "data": ["status": "ok", "kcal": 2140, "goal_kcal": 2300, "protein": 120, "goal_protein": 130, "meals": ["lunch": ["kcal": 900]]]]),
            .finance: TodaySection(["status": "needs_login", "data": .null]),
        ]
        let facts = brief.facts(.day, sections: sections, today: noon, calendar)
        #expect(facts.map(\.title) == ["Сон", "Тренировка", "Еда", "Деньги"])
        #expect(facts.map(\.value) == ["7 ч 40 мин", "52 минуты", "2\u{A0}140 ккал", "Нужен вход в bb"])
        #expect(facts[0].groups.first?.lines.map(\.value) == ["01:10", "08:50"])
        #expect(facts[2].groups.first?.lines.first?.value == "2\u{A0}140 из 2\u{A0}300 ккал")
        #expect(!facts[3].isOpenable)
    }

    @Test func weekIsLastFullOne() {
        #expect(TodayBrief.week(of: noon, calendar).first == "2026-12-14")
        #expect(TodayBrief.week(of: noon.addingTimeInterval(86400), calendar) == ["2026-12-21", "2026-12-22", "2026-12-23", "2026-12-24", "2026-12-25", "2026-12-26", "2026-12-27"])
    }
}

struct DecisionTests {
    private func decision(_ extra: [String: JSONValue] = [:]) throws -> Decision {
        let raw: [String: JSONValue] = ["id": "dec_1", "threadId": "thr_1", "threadTitle": "План поездки", "createdAt": 1, "status": "open", "ask": ["questions": [
            ["question": "На чём едем?", "recommended": 1, "why": "дешевле", "options": [["label": "Поезд"], ["label": "Самолёт"]]],
        ]]]
        return try #require(Decision(.object(raw.merging(extra) { $1 })))
    }

    @Test func hintNamesAdvice() throws { #expect(try decision().hint == "2 варианта, советует «Поезд»") }

    @Test func choiceAndCommentGoTogether() throws {
        var form = DecisionForm(try decision())
        #expect(form.canSend, "совет агента уже выбран")
        form.comments["q0"] = " Утренним "
        #expect(form.body == ["answers": [["choice": 1, "comment": "Утренним"]]])
        form.toggle("1", in: "q0")
        #expect(form.body == ["answers": [["choice": .null, "comment": "Утренним"]]])
        form.comments["q0"] = "  "
        #expect(!form.canSend)
        form.toggle("2", in: "q0")
        #expect(form.body == ["answers": [["choice": 2, "comment": ""]]])
    }

    @Test func outcomes() throws {
        #expect(try decision(["status": "answered", "answer": ["answers": [["choice": 2, "comment": "ночью"]]]]).outcomes == ["Самолёт, ночью"])
        #expect(try decision(["status": "cancelled"]).outcomes == ["Закрыто без ответа"])
        #expect(try decision(["status": "withdrawn"]).outcomes == ["Агент забрал вопрос"])
    }
}

struct TaskBoardTests {
    private let board = TaskBoard(projects: ["projects": [["id": "p", "name": "Приложение"]]], tasks: ["tasks": [
        ["id": "1", "projectId": "p", "key": "A-1", "title": "Делается", "status": "in_progress", "priority": "high"],
        ["id": "2", "projectId": "p", "key": "A-2", "title": "Подзадача", "status": "todo", "priority": "none", "parentTaskId": "1"],
        ["id": "3", "projectId": "p", "key": "A-3", "title": "Важная", "status": "todo", "priority": "high"],
        ["id": "4", "projectId": "q", "key": "B-4", "title": "Готовая", "status": "done", "priority": "none"],
        ["id": "5", "projectId": "q", "key": "B-5", "title": "Осталась от готовой", "status": "todo", "priority": "none", "parentTaskId": "4"],
    ]], meta: ["cards": [["taskId": "1", "activeThreads": [["threadId": "thr_1", "title": "Тред", "liveStatus": "working"]]]]])

    @Test func sectionsKeepOrder() {
        #expect(board.sections().map(\.status) == [.inProgress, .todo])
        #expect(board.sections().last?.tasks.map(\.id) == ["3", "5"], "подзадача закрытой задачи не теряется")
        #expect(board.sections(project: "q").flatMap(\.tasks).map(\.id) == ["5"])
        #expect(board.subtasks(of: board.tasks[0]).map(\.id) == ["2"])
    }

    @Test func noteTellsMainThing() {
        #expect(board.note(on: board.tasks[0], waiting: []) == "A-1, агент работает")
        #expect(board.note(on: board.tasks[0], waiting: ["thr_1"]) == "A-1, агент ждёт ответа")
        #expect(board.note(on: board.tasks[2], waiting: []) == "A-3, важная")
        #expect(board.note(on: board.tasks[4], waiting: []) == "B-5")
    }

    @Test func changes() {
        var task = board.tasks[2]
        TaskChange.due("2026-12-30").apply(to: &task)
        #expect(task.dueDay == "2026-12-30")
        #expect(TaskChange.due(nil).fields == ["dueDate": .null])
    }

    @Test func threadNote() throws {
        let thread = try #require(TaskThread(["threadId": "thr_1", "title": "Проверка", "liveStatus": "completed", "updatedAt": "2026-12-25T15:20:00.000Z"]))
        #expect(thread.note(isWaiting: false, now: noon, calendar) == "Закончил вчера в 18:20")
        #expect(thread.note(isWaiting: true, now: noon, calendar) == "Ждёт ответа")
    }
}

struct UsageTests {
    private func limit(_ name: String, _ session: Int, _ weekly: Int, hours: Double = 1) throws -> UsageLimit {
        let formatter = ISO8601DateFormatter()
        return try #require(UsageLimit(["id": .string(name), "providerName": .string(name), "status": "ok", "windows": [
            ["label": "Current session", "kind": "five-hour", "usedPercent": .int(session), "resetsAt": .string(formatter.string(from: noon.addingTimeInterval(hours * 3600)))],
            ["label": "Weekly limit", "kind": "weekly", "usedPercent": .int(weekly), "resetsAt": .string(formatter.string(from: noon.addingTimeInterval(4 * 86400)))],
        ]]))
    }

    @Test func adviceSpendsWhatBurnsFirst() throws {
        #expect(UsageLimit.advice([try limit("Claude", 86, 41, hours: 2), try limit("Codex", 18, 33)], now: noon, calendar)
            == "Сейчас выгоднее **Codex**: осталось **82%**, а в 13:00 лимит обновится.")
        #expect(UsageLimit.advice([try limit("Claude", 86, 41, hours: 2), try limit("Codex", 90, 33)], now: noon, calendar)
            == "Лимиты почти кончились. Раньше всех обновится **Codex**, в 13:00.")
        #expect(UsageLimit.advice([try limit("Claude", 10, 41)], now: noon, calendar) == nil, "выбирать не из чего")
        #expect(UsageLimit.advice([try limit("Claude", 10, 85), try limit("Codex", 70, 10)], now: noon, calendar) == nil)
    }

    @Test func windows() throws {
        let limit = try limit("Claude", 86, 41)
        #expect(limit.windows.map(\.title) == ["5 часов", "Неделя"])
        #expect(limit.windows.map(\.isLow) == [true, false])
        #expect(UsageLimit.reset(try #require(limit.windows[1].resetsAt), now: noon, calendar) == "в среду")
        #expect(UsageLimit.reset(noon.addingTimeInterval(8 * 86400), now: noon, calendar) == "3 января")
    }

    private func claude(_ session: Int, left hours: Double, week: Int, status: String = "ok") throws -> UsageLimit {
        let formatter = ISO8601DateFormatter()
        return try #require(UsageLimit(["id": "c", "providerId": "claude", "providerName": "Claude", "status": .string(status), "windows": [
            ["label": "Current session", "kind": "five-hour", "usedPercent": .int(session), "resetsAt": .string(formatter.string(from: noon.addingTimeInterval(hours * 3600)))],
            ["label": "Fable", "kind": "weekly", "usedPercent": 99, "resetsAt": .string(formatter.string(from: noon.addingTimeInterval(3.5 * 86400)))],
            ["label": "Weekly limit", "kind": "weekly", "usedPercent": .int(week), "resetsAt": .string(formatter.string(from: noon.addingTimeInterval(3.5 * 86400)))],
        ]]))
    }

    @Test func ringsJudgePace() throws {
        let rings = UsageRings([try claude(86, left: 2.5, week: 41)], loadedAt: noon, now: noon)
        #expect(rings.session == .init(used: 0.86, elapsed: 0.5, isShort: true, resetsAt: noon.addingTimeInterval(2.5 * 3600)))
        #expect(rings.week == .init(used: 0.41, elapsed: 0.5, isShort: false, resetsAt: noon.addingTimeInterval(3.5 * 86400)), "общая неделя, а не лимит модели")
        #expect(UsageRings([try claude(8, left: 4.9, week: 41)], loadedAt: noon, now: noon).session?.isShort == false, "окно только началось")
    }

    @Test func ringsPickClosestAndHideOld() throws {
        let limits = [try claude(10, left: 2, week: 20), try claude(70, left: 2, week: 20), try claude(95, left: 2, week: 20, status: "error")]
        #expect(UsageRings(limits, loadedAt: noon, now: noon).session?.used == 0.7)
        #expect(UsageRings(limits, loadedAt: noon.addingTimeInterval(-3600), now: noon).session == nil, "данные устарели")
        #expect(UsageRings([try claude(70, left: -1, week: 20)], loadedAt: noon, now: noon).session == nil, "лимит уже обновился")
    }

    @Test func reportSumsPeriod() {
        let records = [("2026-12-26", "claude-opus-5-6", "Заметки", 10.0), ("2026-12-26", "claude-opus-5-6", "thr_x", 5), ("2026-12-20", "gpt-6.2-astra", "Заметки", 7), ("2026-12-19", "x", "Старое", 100)]
            .compactMap { UsageRecord(["day": .string($0.0), "model": .string($0.1), "project": .string($0.2), "costUsd": .double($0.3)]) }
        let report = UsageReport(records, days: 7, today: noon, calendar)
        #expect(report.total == 22)
        #expect(report.days.count == 7)
        #expect(report.models.map(\.title) == ["Opus 5.6", "GPT 6.2 Astra"])
        #expect(report.projects.map(\.title) == ["Заметки", "Без проекта"])
    }

    @Test func longListEndsWithRest() {
        let records = (1...9).compactMap { UsageRecord(["day": "2026-12-26", "model": "m", "project": .string("П\($0)"), "costUsd": .int($0)]) }
        let lines = UsageReport(records, days: 7, today: noon, calendar).projects
        #expect(lines.count == 6)
        #expect(lines.last == .init(title: "Остальные", cost: 10))
    }

    @Test func modelNames() {
        #expect(UsageReport.modelName("claude-haiku-5-5") == "Haiku 5.5")
        #expect(UsageReport.modelName("claude-sonnet-4-5-20250929") == "Sonnet 4.5")
        #expect(UsageReport.modelName("codex-auto-review") == "Codex Auto Review")
    }
}
