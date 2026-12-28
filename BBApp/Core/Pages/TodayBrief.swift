import Foundation

/// Страница «Сегодня»: бриф, который собирает агент, и вчерашние факты.
nonisolated struct TodayBrief: Hashable, Sendable {
    enum Scope: String, CaseIterable, Hashable, Sendable {
        case day, week
        var title: String { self == .day ? "День" : "Неделя" }
    }

    struct PlanItem: Hashable, Sendable {
        let time: String?
        let title: String
        let note: String?
        /// Начало и конец в минутах от полуночи; конец раньше начала значит, что событие уходит за полночь.
        var start: Int?
        var end: Int?
        var hint: String?
        /// Ссылка на звонок, если она была в календаре.
        var link: URL?

        /// Вторая строка на доме: «15:00, 30 минут» или «19:30, выезжать в 18:50».
        var summary: String {
            let length = start.flatMap { start in end.map { $0 > start ? $0 - start : $0 + 24 * 60 - start } }
            let detail = hint ?? length.map { $0 < 60 ? Ru.plural($0, "минута", "минуты", "минут") : $0.isMultiple(of: 60) ? Ru.plural($0 / 60, "час", "часа", "часов") : Ru.duration(minutes: $0) }
            return [time, detail].compactMap(\.self).joined(separator: ", ")
        }
    }

    /// Время суток, под которое написана фраза дня.
    enum DayPart: String, CaseIterable, Hashable, Sendable {
        case morning, day, evening

        init(hour: Int) { self = hour < 12 ? .morning : hour < 18 ? .day : .evening }
    }

    /// Фраза дня. Нажимаемые слова размечены как ссылка: «успеешь [разобрать почту](mail)», в скобках поручение.
    struct Phrase: Hashable, Sendable {
        struct Piece: Hashable, Sendable {
            let text: String
            var isLink = false
            var errand: String?
        }

        let pieces: [Piece]

        init(_ text: String) {
            var pieces: [Piece] = [], start = text.startIndex
            for match in text.matches(of: /\[([^\[\]]+)\]\(([^()]*)\)/) {
                if start < match.range.lowerBound { pieces.append(.init(text: String(text[start..<match.range.lowerBound]))) }
                pieces.append(.init(text: String(match.output.1), isLink: true, errand: String(match.output.2).nonEmpty))
                start = match.range.upperBound
            }
            if start < text.endIndex { pieces.append(.init(text: String(text[start...]))) }
            self.pieces = pieces
        }
    }

    /// То, что можно поручить агенту: готовый текст ложится в поле ввода.
    struct Errand: Hashable, Identifiable, Sendable {
        let id: String
        let title: String
        let note: String?
        let text: String
    }

    struct Promise: Hashable, Identifiable, Sendable {
        let who: String
        let what: String
        let isLate: Bool
        /// Тот же ключ считает плагин: кому и что, без регистра и лишних пробелов.
        var id: String { "\(who)|\(what)".lowercased().split(whereSeparator: \.isWhitespace).joined(separator: " ") }
    }

    struct Upcoming: Hashable, Sendable {
        let day: String
        let title: String
        let note: String?
    }

    struct Post: Hashable, Sendable {
        let title: String
        let channel: String
        let link: URL?
    }

    struct Night: Hashable, Sendable {
        let day: String
        let start: String
        let end: String
        let minutes: Int
        /// Минуты по фазам, если часы их записали.
        let deep: Int?, rem: Int?, light: Int?
    }

    struct Workout: Hashable, Sendable {
        struct Exercise: Hashable, Sendable {
            let name: String
            let sets: Int
            let best: String
        }

        let day: String
        let title: String
        let minutes: Int
        let exercises: [Exercise]
    }

    let hasBrief: Bool
    let texts: [String: String]
    let plan: [PlanItem]
    let promises: [Promise]
    let ahead: [Upcoming]
    let phrases: [DayPart: Phrase]
    let errands: [Errand]
    let posts: [Post]
    let nights: [Night]
    let workouts: [Workout]
    var done: Set<String>
    let isBuilding: Bool
    let buildError: String?
    let morningHour: Int

    init(_ raw: JSONValue) {
        let brief = raw["brief"]
        hasBrief = brief != nil
        texts = (brief?["texts"]?.object ?? [:]).compactMapValues(\.string)
        let events = brief?["plan"]?.array ?? []
        // События на весь день идут первыми, остальные по времени.
        plan = (events.filter { $0["start"] == nil } + events.filter { $0["start"] != nil }.sorted { ($0["start"]?.string ?? "") < ($1["start"]?.string ?? "") })
            .compactMap(PlanItem.init)
        var known: Set<String> = []
        promises = (brief?["promises"]?.array ?? []).compactMap(Promise.init).filter { known.insert($0.id).inserted }
        ahead = (brief?["ahead"]?.array ?? []).compactMap(Upcoming.init)
        // Старый бриф этих полей не знает: тогда на доме просто нет фразы и поручений.
        phrases = (brief?["phrases"]?.object ?? [:]).reduce(into: [:]) { result, item in
            if let part = DayPart(rawValue: item.key), let text = item.value.string?.nonEmpty { result[part] = Phrase(text) }
        }
        var errandIds: Set<String> = []
        errands = (brief?["errands"]?.array ?? []).compactMap(Errand.init).filter { errandIds.insert($0.id).inserted }
        posts = (raw["channels"]?["items"]?.array ?? []).compactMap(Post.init)
        nights = (raw["nights"]?.array ?? []).compactMap(Night.init)
        workouts = (raw["workouts"]?.array ?? []).compactMap(Workout.init)
        done = Set((raw["done"]?.array ?? []).compactMap(\.string))
        isBuilding = raw["build"]?["running"]?.bool ?? false
        buildError = raw["build"]?["error"]?.string
        morningHour = raw["morningHour"]?.int ?? 7
    }

    func phrase(at now: Date = .now, _ calendar: Calendar = .current) -> Phrase? {
        phrases[DayPart(hour: calendar.component(.hour, from: now))]
    }

    /// Ближайшие встречи сегодняшнего дня. Идущая остаётся до конца; у встречи без конца считаем полчаса.
    func meetings(at now: Date = .now, limit: Int = 2, _ calendar: Calendar = .current) -> [PlanItem] {
        let parts = calendar.dateComponents([.hour, .minute], from: now)
        let minute = (parts.hour ?? 0) * 60 + (parts.minute ?? 0)
        return Array(plan.filter { item in
            guard let start = item.start else { return false }
            let end = item.end.map { $0 > start ? $0 : 24 * 60 } ?? start + 30
            return end > minute
        }.prefix(limit))
    }

    /// Неделя брифа: в воскресенье текущая, в остальные дни прошлая.
    static func week(of today: Date, _ calendar: Calendar = .current) -> [String] {
        let weekday = (calendar.component(.weekday, from: today) + 5) % 7
        let shift = weekday == 6 ? -6 : -weekday - 7
        return (0..<7).compactMap { calendar.date(byAdding: .day, value: shift + $0, to: today).map { Ru.key($0, calendar) } }
    }
}

private nonisolated extension TodayBrief.PlanItem {
    init?(_ raw: JSONValue) {
        guard let title = raw["title"]?.string else { return nil }
        self.title = title
        time = raw["start"]?.string.map { $0.hasPrefix("0") ? String($0.dropFirst()) : $0 }
        let start = Self.minutes(raw["start"]?.string)
        self.start = start
        // Дедлайн календарь записывает как событие без длительности.
        let finish = Self.minutes(raw["end"]?.string)
        self.end = finish == start ? nil : finish
        hint = raw["hint"]?.string?.nonEmpty
        link = raw["link"]?.string.flatMap(URL.init(string:)).flatMap { $0.scheme?.lowercased() == "https" && $0.host() != nil ? $0 : nil }
        let end = raw["end"]?.string.map { "до \($0)" }
        note = [end, raw["hint"]?.string?.nonEmpty].compactMap(\.self).joined(separator: ", ").capitalizedFirst.nonEmpty
    }

    private static func minutes(_ clock: String?) -> Int? {
        let parts = (clock ?? "").split(separator: ":").compactMap { Int($0) }
        return parts.count == 2 ? parts[0] * 60 + parts[1] : nil
    }
}

private nonisolated extension TodayBrief.Errand {
    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string?.nonEmpty, let title = raw["title"]?.string?.nonEmpty, let text = raw["text"]?.string?.nonEmpty else { return nil }
        self.init(id: id, title: title, note: raw["hint"]?.string?.nonEmpty?.capitalizedFirst, text: text)
    }
}

private nonisolated extension TodayBrief.Promise {
    init?(_ raw: JSONValue) {
        guard let what = raw["what"]?.string else { return nil }
        self.init(who: raw["who"]?.string ?? "", what: what, isLate: raw["late"]?.bool ?? false)
    }
}

private nonisolated extension TodayBrief.Upcoming {
    init?(_ raw: JSONValue) {
        guard let day = raw["date"]?.string, let title = raw["title"]?.string else { return nil }
        self.init(day: day, title: title, note: raw["hint"]?.string?.nonEmpty)
    }
}

private nonisolated extension TodayBrief.Post {
    init?(_ raw: JSONValue) {
        guard let title = raw["title"]?.string else { return nil }
        // Ссылку прислал канал, поэтому открываем только обычный веб.
        let link = raw["link"]?.string.flatMap(URL.init(string:)).flatMap { ["http", "https"].contains($0.scheme?.lowercased()) ? $0 : nil }
        self.init(title: title, channel: raw["channel"]?.string ?? "", link: link)
    }
}

private nonisolated extension TodayBrief.Night {
    init?(_ raw: JSONValue) {
        guard let day = raw["date"]?.string, let minutes = raw["minutes"]?.int else { return nil }
        let stages = raw["stages"]
        self.init(day: day, start: String((raw["start"]?.string ?? "").suffix(5)), end: String((raw["end"]?.string ?? "").suffix(5)), minutes: minutes,
                  deep: stages?["deep"]?.int, rem: stages?["rem"]?.int, light: stages?["light"]?.int)
    }
}

private nonisolated extension TodayBrief.Workout {
    init?(_ raw: JSONValue) {
        guard let start = raw["start"]?.string, let minutes = raw["minutes"]?.int else { return nil }
        self.init(day: String(start.prefix(10)), title: raw["title"]?.string ?? "Тренировка", minutes: minutes, exercises: (raw["exercises"]?.array ?? []).compactMap { item in
            item["name"]?.string.map { .init(name: $0, sets: item["sets"]?.int ?? 0, best: item["best"]?.string ?? "") }
        })
    }
}

/// Еда или деньги: их плагин спрашивает у других сервисов, поэтому они приходят отдельно и могут не прийти.
nonisolated struct TodaySection: Hashable, Sendable {
    enum Source: String, CaseIterable, Hashable, Sendable { case food, finance }
    enum Status: String, Hashable, Sendable { case ok, error, needsLogin = "needs_login" }

    let status: Status
    let data: JSONValue?

    init(status: Status, data: JSONValue? = nil) {
        self.status = status
        self.data = data
    }

    init(_ raw: JSONValue) {
        self.init(status: raw["status"]?.string.flatMap(Status.init) ?? .error, data: raw["data"])
    }
}

/// Строка блока «Вчера» и экран, который за ней открывается.
nonisolated struct DayFact: Hashable, Identifiable, Sendable {
    struct Line: Hashable, Sendable {
        let title: String
        let value: String
    }

    struct Group: Hashable, Sendable {
        let title: String?
        let lines: [Line]
    }

    let id: String
    let title: String
    let value: String
    var text: String?
    var groups: [Group] = []
    var isOpenable: Bool { !groups.isEmpty || text != nil }
}

nonisolated extension TodayBrief {
    func facts(_ scope: Scope, sections: [TodaySection.Source: TodaySection], today: Date = .now, _ calendar: Calendar = .current) -> [DayFact] {
        let days = scope == .week ? Self.week(of: today, calendar) : [calendar.date(byAdding: .day, value: -1, to: today).map { Ru.key($0, calendar) } ?? ""]
        return [
            scope == .day ? sleep(on: Ru.key(today, calendar)) : sleep(in: days, calendar),
            training(in: days, calendar),
            sections[.food].flatMap { food($0, scope, calendar) },
            sections[.finance].flatMap { money($0) },
        ].compactMap(\.self)
    }

    private func sleep(on day: String) -> DayFact? {
        guard let night = nights.first(where: { $0.day == day }) else { return nil }
        let stages = [("Глубокий", night.deep), ("Быстрый", night.rem), ("Лёгкий", night.light)].compactMap { title, minutes in
            minutes.map { DayFact.Line(title: title, value: Ru.duration(minutes: $0)) }
        }
        return DayFact(id: "sleep", title: "Сон", value: Ru.duration(minutes: night.minutes), text: texts["sleep"], groups: [
            .init(title: nil, lines: [.init(title: "Уснул", value: night.start), .init(title: "Проснулся", value: night.end)]),
            .init(title: "Фазы", lines: stages),
        ].filter { !$0.lines.isEmpty })
    }

    private func sleep(in days: [String], _ calendar: Calendar) -> DayFact? {
        let nights = nights.filter { days.contains($0.day) }.sorted { $0.day < $1.day }
        guard !nights.isEmpty else { return nil }
        let average = nights.map(\.minutes).reduce(0, +) / nights.count
        return DayFact(id: "sleep", title: "Сон", value: "\(Ru.duration(minutes: average)) в среднем", text: texts["sleep"], groups: [
            .init(title: "По ночам", lines: nights.map { .init(title: Self.weekday($0.day, calendar), value: Ru.duration(minutes: $0.minutes)) }),
        ])
    }

    private func training(in days: [String], _ calendar: Calendar) -> DayFact? {
        let workouts = workouts.filter { days.contains($0.day) }.sorted { $0.day < $1.day }
        guard let first = workouts.first else { return nil }
        let minutes = workouts.map(\.minutes).reduce(0, +)
        let value = workouts.count == 1 ? Ru.plural(first.minutes, "минута", "минуты", "минут") : Ru.plural(workouts.count, "тренировка", "тренировки", "тренировок")
        return DayFact(id: "workout", title: "Тренировка", value: value, text: texts["workout"], groups: workouts.map { workout in
            let title = days.count == 1 ? workout.title : "\(workout.title), \(Self.weekday(workout.day, calendar).lowercased())"
            return .init(title: title, lines: workout.exercises.map { .init(title: $0.name, value: $0.best.nonEmpty ?? Ru.plural($0.sets, "подход", "подхода", "подходов")) })
        } + (workouts.count > 1 ? [.init(title: nil, lines: [.init(title: "Всего", value: Ru.duration(minutes: minutes))])] : []))
    }

    private func food(_ section: TodaySection, _ scope: Scope, _ calendar: Calendar) -> DayFact? {
        guard section.status == .ok, let data = section.data else { return Self.missing("food", "Еда", section.status) }
        let text = texts["food"]
        if scope == .week {
            let average = data["averages"]
            guard let kcal = average?["avg_kcal"]?.int else { return DayFact(id: "food", title: "Еда", value: "Не записана") }
            return DayFact(id: "food", title: "Еда", value: "\(Ru.number(kcal)) ккал в день", text: text, groups: [
                .init(title: "В среднем за день", lines: [Self.line("Калории", average, "avg_kcal", "goal_kcal", "ккал"), Self.line("Белки", average, "avg_protein", "goal_protein", "г"),
                                                          Self.line("Жиры", average, "avg_fat", nil, "г"), Self.line("Углеводы", average, "avg_carb", nil, "г")].compactMap(\.self)),
                .init(title: "По дням", lines: (data["days"]?.array ?? []).compactMap { day in
                    guard let key = day["date"]?.string else { return nil }
                    return .init(title: Self.weekday(key, calendar), value: day["status"]?.string == "missing" ? "не записан" : "\(Ru.number(day["kcal"]?.int ?? 0)) ккал")
                }),
            ].filter { !$0.lines.isEmpty })
        }
        guard let kcal = data["kcal"]?.int, kcal > 0, data["status"]?.string != "missing" else { return DayFact(id: "food", title: "Еда", value: "Не записана") }
        let meals = [("Завтрак", "breakfast"), ("Обед", "lunch"), ("Перекусы", "snack"), ("Ужин", "dinner")].compactMap { title, key -> DayFact.Line? in
            guard let kcal = data["meals"]?[key]?["kcal"]?.int, kcal > 0 else { return nil }
            return .init(title: title, value: "\(Ru.number(kcal)) ккал")
        }
        return DayFact(id: "food", title: "Еда", value: "\(Ru.number(kcal)) ккал", text: text, groups: [
            .init(title: nil, lines: [Self.line("Калории", data, "kcal", "goal_kcal", "ккал"), Self.line("Белки", data, "protein", "goal_protein", "г"),
                                      Self.line("Жиры", data, "fat", nil, "г"), Self.line("Углеводы", data, "carb", nil, "г"),
                                      Self.line("Клетчатка", data, "fiber_g", "goal_fiber_g", "г")].compactMap(\.self)),
            .init(title: "По приёмам", lines: meals),
        ].filter { !$0.lines.isEmpty })
    }

    private func money(_ section: TodaySection) -> DayFact? {
        guard section.status == .ok, let data = section.data, let spent = data["spent"]?.double else { return Self.missing("finance", "Деньги", section.status) }
        var lines = [DayFact.Line(title: "Потрачено", value: Ru.rubles(spent))]
        if let usual = data["usual"]?.double { lines.append(.init(title: "Обычно", value: Ru.rubles(usual))) }
        let rows = (data["rows"]?.array ?? []).compactMap { row -> DayFact.Line? in
            guard let name = row["name"]?.string, let amount = row["amount"]?.double else { return nil }
            return .init(title: name, value: Ru.rubles(abs(amount)))
        }
        var budget: [DayFact.Line] = []
        if let limit = data["budget"]?["limit"]?.double, limit > 0 {
            budget = [.init(title: "Лимит", value: Ru.rubles(limit))]
            if let left = data["budget"]?["left"]?.double { budget.append(.init(title: left < 0 ? "Перерасход" : "Осталось", value: Ru.rubles(abs(left)))) }
        }
        return DayFact(id: "finance", title: "Деньги", value: Ru.rubles(spent), text: texts["finance"], groups: [
            .init(title: nil, lines: lines), .init(title: "Траты", lines: rows), .init(title: "Бюджет месяца", lines: budget),
        ].filter { !$0.lines.isEmpty })
    }

    private static func missing(_ id: String, _ title: String, _ status: TodaySection.Status) -> DayFact {
        DayFact(id: id, title: title, value: status == .needsLogin ? "Нужен вход в bb" : "Не загрузилось")
    }

    private static func line(_ title: String, _ data: JSONValue?, _ key: String, _ goal: String?, _ unit: String) -> DayFact.Line? {
        guard let value = data?[key]?.double else { return nil }
        let target = goal.flatMap { data?[$0]?.double }.map { " из \(Ru.number(Int($0.rounded())))" } ?? ""
        return .init(title: title, value: "\(Ru.number(Int(value.rounded())))\(target) \(unit)")
    }

    private static func weekday(_ key: String, _ calendar: Calendar) -> String { Ru.day(key, calendar).map { Ru.weekday($0, calendar) } ?? key }
}
