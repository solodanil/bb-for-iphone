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
        "channels": ["date": "2026-12-26", "items": [["title": "Новость", "channel": "Канал", "why": "", "link": "javascript:alert(1)"], ["title": "Пост", "channel": "Канал", "why": "", "link": "https://t.me/channel_name/12"]]],
        "drafts": [["name": "Маша", "why": "спросила про дачу", "link": "tg://user?id=1"], ["name": "Чат", "why": "", "link": "file:///etc/passwd"]],
        "pulls": ["older": 2, "items": [["repo": "demo/app", "number": 41, "title": "Экран", "url": "https://example.com/41", "draft": false, "updatedAt": "2026-12-26T07:00:00Z", "checks": "ok", "conflict": true]]],
        "nights": [["date": "2026-12-26", "start": "2026-12-26T01:10", "end": "2026-12-26T08:50", "minutes": 460, "stages": ["deep": 80, "rem": 100, "light": 280]]],
        "workouts": [["start": "2026-12-25T12:00", "minutes": 52, "title": "Ноги", "sets": 9, "volume": 1000, "exercises": [["name": "Присед", "sets": 3, "best": "60 кг × 8"]]]],
    ])

    @Test func planGoesByTime() {
        #expect(brief.plan.map(\.title) == ["Весь день", "Почта", "Ужин"])
        #expect(brief.plan[1].time == "9:00")
        let plan = DayPlan(brief.plan)
        #expect(plan.allDay.map(\.title) == ["Весь день"])
        #expect(plan.start == 480)
        #expect(plan.note(of: plan.events[0], at: 600) == "Идёт сейчас, до 11:00")
        #expect(plan.note(of: plan.events[0], at: 700) == "До 11:00")
        #expect(plan.note(of: plan.events[1], at: 600) == "Через 9 ч 30 мин, ехать 40 минут")
        #expect(plan.note(of: plan.events[1], at: 1300) == "Ехать 40 минут")
    }

    @Test func crossingEventsTakeLanes() {
        let events: JSONValue = [["icon": "work", "title": "А", "start": "07:30", "end": "10:00"], ["icon": "call", "title": "Б", "start": "09:00", "end": "09:30"],
                                 ["icon": "?", "title": "В", "start": "09:30"], ["icon": "travel", "title": "Поезд", "start": "23:30", "end": "01:00"]]
        let plan = DayPlan(TodayBrief(["brief": ["plan": events]]).plan)
        #expect(plan.events.map(\.lane) == [0, 1, 1, 0])
        #expect(plan.lanes == 2)
        #expect(plan.start == 420)
        #expect(plan.events[2].to == 630, "без конца считаем час")
        #expect(plan.events[3].to == 1440, "за полночь шкала не идёт")
        #expect(plan.events.map(\.item.kind) == [.work, .call, .event, .travel])
    }

    @Test func promisesKeepPluginKeys() {
        #expect(brief.promises.count == 1, "то же обещание другими буквами не повторяется")
        #expect(brief.done.contains(brief.promises[0].id))
    }

    @Test func onlyKnownLinksOpen() {
        #expect(brief.posts.first?.link == nil)
        #expect(brief.posts.map(\.handle) == [nil, "channel_name"])
        #expect(brief.drafts.map { $0.link?.scheme } == ["tg", nil])
    }

    @Test func pullsSayWhatBlocksThem() {
        #expect(brief.pulls.first?.note == "app #41, конфликт с основной веткой")
        #expect(brief.olderPulls == 2)
    }

    private func night(_ day: String, from: String, to: String, _ minutes: Int) -> JSONValue {
        ["date": .string(day), "start": .string(from), "end": .string(to), "minutes": .int(minutes)]
    }

    @Test func sleepOfTheNight() throws {
        let report = try #require(SleepReport(day: "2026-12-26", brief.nights, calendar))
        #expect(report.title == "Сон")
        #expect(report.value == "7 ч 40 мин")
        #expect(report.caption == "01:10–08:50", "обычного сна по одной ночи не знаем")
        #expect(report.bars.map(\.day).first == "2026-12-20")
        #expect(report.bars.last?.isStrong == true)
        #expect(report.stages.map(\.title) == ["глубокий", "быстрый", "лёгкий"])
        #expect(report.scale.from == 60 && report.scale.to == 540)
        #expect(SleepReport(day: "2026-12-27", brief.nights, calendar)?.title == "Сон вчера")
        #expect(SleepReport(day: "2026-12-28", brief.nights, calendar) == nil)
    }

    @Test func sleepOfTheWeek() throws {
        let nights = TodayBrief(["nights": [night("2026-12-21", from: "2026-12-20T23:30", to: "2026-12-21T07:30", 470), night("2026-12-22", from: "2026-12-22T00:30", to: "2026-12-22T07:00", 380)]]).nights
        #expect(nights.map(\.from) == [-30, 30], "отбой до полуночи отрицательный")
        let week = TodayBrief.week(of: noon.addingTimeInterval(86400), calendar)
        let report = try #require(SleepReport(week: week, nights))
        #expect(report.value == "7 ч 5 мин")
        #expect(report.caption == "в среднем, отбой около 00:00, цель выполнена 1 из 2")
        #expect(report.aside == "записано 2 из 7")
        #expect(report.scale.from == -60)
    }

    @Test func workouts() throws {
        let report = try #require(WorkoutReport(day: "2026-12-26", brief.workouts, calendar))
        #expect(report.title == "Тренировка вчера")
        #expect(report.value == "1\u{A0}000 кг")
        #expect(report.caption == "9 подходов за 52 мин")
        #expect(WorkoutReport(day: "2026-12-27", brief.workouts, calendar) == nil)
        let month = try #require(WorkoutMonth(week: TodayBrief.week(of: noon.addingTimeInterval(86400), calendar), brief.workouts, calendar))
        #expect(month.title == "Тренировки, декабрь")
        #expect(month.count == 1 && month.weekCount == 1)
        #expect(month.trained == [25])
        #expect(month.cells.count == 32 && month.cells[1] == 1, "1 декабря 2026 — вторник")
    }

    @Test func failedSectionKeepsWhatItHad() {
        let old = TodaySection(["status": "ok", "data": ["kcal": 1800], "fetchedAt": 1_798_275_600_000])
        let failed = TodaySection.failed("Нет связи", after: old)
        #expect(failed.status == .error && failed.data == old.data && failed.loadedAt == noon && failed.message == "Нет связи")
        #expect(TodaySection.failed("Нет связи", after: nil) == TodaySection(status: .error, message: "Нет связи"))
        let login = TodaySection(status: .needsLogin)
        #expect(TodaySection.failed("Нет связи", after: login) == login, "просьба войти важнее")
    }

    @Test func weekAcrossMonthsCountsBothOfThem() throws {
        func workouts(_ days: String...) -> [TodayBrief.Workout] { TodayBrief(["workouts": .array(days.map { ["start": .string($0 + "T12:00"), "minutes": 50] })]).workouts }
        // Воскресенье, 3 января 2027.
        let week = TodayBrief.week(of: noon.addingTimeInterval(8 * 86400), calendar)
        #expect(week.first == "2026-12-28" && week.last == "2027-01-03")
        let month = try #require(WorkoutMonth(week: week, workouts("2026-12-20", "2026-12-29", "2026-12-30", "2027-01-02"), calendar))
        #expect(month.title == "Тренировки, январь" && month.count == 1 && month.weekCount == 3 && month.trained == [2])
        let empty = try #require(WorkoutMonth(week: week, workouts("2026-12-29"), calendar))
        #expect(empty.count == 0 && empty.weekCount == 1, "в новом месяце тренировок ещё не было")
        #expect(WorkoutMonth(week: week, workouts("2026-12-20"), calendar) == nil)
    }

    @Test func weekIsLastFullOne() {
        #expect(TodayBrief.week(of: noon, calendar).first == "2026-12-14")
        #expect(TodayBrief.week(of: noon.addingTimeInterval(86400), calendar) == ["2026-12-21", "2026-12-22", "2026-12-23", "2026-12-24", "2026-12-25", "2026-12-26", "2026-12-27"])
    }
}

struct TodayReportTests {
    private let day: [String: JSONValue] = ["date": "2026-12-25", "status": "ok", "kcal": 2140, "goal_kcal": 2300, "protein": 132, "goal_protein": 130, "protein_met": true, "fat": 74, "carb": 231,
                                            "fiber_g": 24, "goal_fiber_g": 30, "produce_g": 200, "goal_produce_g": 400, "steps": 0, "goal_steps": 10000]

    private func food(_ extra: [String: JSONValue] = [:]) -> FoodDay { FoodDay(.object(day.merging(extra) { $1 })) }

    @Test func foodInGoal() {
        #expect(food().summary == "Калории в цели, белок добран.")
        #expect(food().footnote == "Жиры 74 г, углеводы 231 г")
        #expect(food().extras.food.map(\.goal) == ["из 30 г", "из 400 г"])
        #expect(food().extras.walk == nil, "без шагов строку не показываем")
    }

    @Test func foodOverGoal() {
        let over = food(["status": "over", "kcal": 3000, "over_cause": ["meal": "dinner", "meal_kcal": 1400, "meal_goal_kcal": 600, "week_avg_kcal": 2350, "week_in_corridor": true,
                                                                              "top_items": [["name": "Пицца", "kcal": 900, "grams": 350, "unit": "g"]]]])
        #expect(over.cause?.items.first?.amount == "350 г")
        #expect(over.footnote == "Неделя пока в коридоре: в среднем 2\u{A0}350 ккал")
    }

    @Test func foodBarelyLogged() {
        #expect(food(["status": "partial", "kcal": 300]).isBarelyLogged)
        #expect(!food(["status": "partial", "kcal": 1200]).isBarelyLogged)
        #expect(food(["status": "missing"]).summary == nil)
    }

    @Test func foodWeek() {
        let week = FoodWeek(["days": [.object(day), .object(day.merging(["status": "over", "protein_met": false]) { $1 }), .object(day.merging(["status": "missing"]) { $1 })],
                             "averages": ["logged_days": 2, "avg_kcal": 2450, "goal_kcal": 2300, "avg_fat": 70, "avg_carb": 200], "steps": ["days_with_steps": 1]])
        #expect(week.summary == "Сверх цели 1 день, белок добран в 1 из 2.")
        #expect(week.isOver)
        #expect(week.footnote == "По 2 дням из 3: жиры 70 г, углеводы 200 г")
        #expect(week.scale == 3000)
    }

    @Test func moneyOfTheDay() throws {
        let money = try #require(MoneyReport(["spent": 6865, "usual": .double(1571.5), "days": [["label": "вт", "value": 100, "current": true]], "rest_count": 2, "rest_amount": 300,
                                              "rows": [["name": "Наушники", "amount": 5500, "negative": true, "category": "Маркетплейсы"], ["name": "Возврат", "amount": 10, "positive": true, "icon": "income"]],
                                              "budget": ["mode": "left", "label": "Можно ещё", "spent": 800, "limit": 1000, "left": 200, "pace": .double(0.9), "per_day": 50]], .day))
        #expect(money.rows.map(\.value) == ["−5\u{A0}500\u{A0}₽", "+10\u{A0}₽"])
        #expect(money.rows.map(\.icon) == ["glyph-package", "ui-arrow-down"])
        #expect(money.rest == "Ещё 2 операции на 300\u{A0}₽")
        #expect(money.summary == "День дороже обычного, бюджет идёт не быстрее месяца.")
        #expect(money.budget?.progress == "80% при 90% месяца")
        #expect(MoneyReport([:], .day) == nil)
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

    @Test func newQuestionDoesNotFoldTheOpenOne() {
        func list(_ ids: [String]) -> DecisionList {
            DecisionList(["open": .array(ids.enumerated().map { index, id in
                ["id": .string(id), "threadId": "t", "createdAt": .int(100 - index), "status": "open", "ask": ["questions": [["question": "Как?", "options": [["label": "Так"]]]]]]
            })])
        }
        let opened = list(["b", "a"]).unfolded(nil)
        #expect(opened == "b", "сначала самый свежий")
        #expect(list(["c", "b", "a"]).unfolded(opened) == "b")
        #expect(list(["c", "a"]).unfolded(opened) == "c", "на раскрытый ответили")
        #expect(list([]).unfolded(opened) == nil)
    }

    @Test func picturesAndPlainTitle() throws {
        let item = try decision(["ask": ["context": "По [макету](https://figma.com/a)", "questions": [
            ["question": "Берём [этот](https://figma.com/b)?", "images": [["id": "img_1"]], "options": [["label": "Да", "image": ["id": "img_2"]], ["label": "Нет"]]],
        ]]])
        #expect(item.questions[0].title == "Берём этот?")
        #expect(item.questions[0].allPictures == [.init(id: "img_1", title: "Картинка"), .init(id: "img_2", title: "Да")])
        #expect(try decision().questions[0].allPictures.isEmpty, "старые вопросы приходят без картинок")
    }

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
        #expect(TaskChange.due("2026-12-30").applied(to: board.tasks[2]).dueDay == "2026-12-30")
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
