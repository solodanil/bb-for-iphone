import Foundation

// Что показывают карточки «Сегодня». Правила те же, что у страницы плагина в вебе: цифры на обеих должны совпадать.

/// План дня: события на весь день и шкала с остальными.
nonisolated struct DayPlan: Hashable, Sendable {
    struct Event: Hashable, Sendable {
        let item: TodayBrief.PlanItem
        /// Минуты от полуночи.
        let from: Int, to: Int
        /// Пересекающиеся события лежат на разных дорожках.
        let lane: Int
    }

    static let end = 24 * 60

    let allDay: [TodayBrief.PlanItem]
    let events: [Event]
    let lanes: Int
    /// С какой минуты начинается шкала: с восьми утра или раньше, если так начинается день.
    let start: Int

    init(_ plan: [TodayBrief.PlanItem]) {
        allDay = plan.filter { $0.start == nil }
        var ends: [Int] = []
        events = plan.compactMap { item in item.start.map { (item, $0) } }.sorted { $0.1 < $1.1 }.map { item, from in
            // Без конца считаем час, событие за полночь обрываем полуночью.
            let to = item.end.map { $0 > from ? $0 : Self.end } ?? min(from + 60, Self.end)
            let lane = ends.firstIndex { $0 <= from } ?? ends.count
            if lane == ends.count { ends.append(to) } else { ends[lane] = to }
            return Event(item: item, from: from, to: to, lane: lane)
        }
        lanes = max(1, ends.count)
        start = min(8 * 60, events.map { $0.from / 60 * 60 }.min() ?? 8 * 60)
    }

    /// «Идёт сейчас, до 11:00», «Через 2 ч, ехать 40 минут». Отсчёт только у ближайшего события.
    func note(of event: Event, at minute: Int) -> String? {
        let next = events.first { $0.from > minute }
        let when = event.from <= minute && event.to > minute ? "идёт сейчас" : event == next ? "через \(Ru.duration(minutes: event.from - minute))" : nil
        let end = event.item.end.map { "до \(Self.clock($0))" }
        return [when, end, event.item.hint].compactMap(\.self).joined(separator: ", ").capitalizedFirst.nonEmpty
    }

    private static func clock(_ minute: Int) -> String { String(format: "%d:%02d", minute / 60, minute % 60) }
}

/// Сон за ночь или за неделю.
nonisolated struct SleepReport: Hashable, Sendable {
    struct Bar: Hashable, Sendable {
        let day: String
        let night: TodayBrief.Night?
        /// Ночь, о которой карточка, а в неделе — ночь, когда цель выполнена.
        let isStrong: Bool
    }

    struct Stage: Hashable, Sendable {
        let title: String
        /// Доля фазы от нуля до единицы.
        let share: Double
    }

    /// Семь с половиной часов.
    static let goal = 450

    let title: String
    let value: String
    let caption: String
    var aside: String?
    let bars: [Bar]
    var stages: [Stage] = []

    /// Границы шкалы и её подписи, в минутах от полуночи.
    var scale: (from: Int, to: Int, ticks: [Int]) {
        let nights = bars.compactMap(\.night)
        let from = Int((Double(nights.map(\.from).min() ?? 0) / 60).rounded(.down)) * 60
        let to = max(from + 60, Int((Double(nights.map(\.to).max() ?? 0) / 60).rounded(.up)) * 60)
        let step = to - from > 12 * 60 ? 240 : to - from > 6 * 60 ? 120 : 60
        return (from, to, Array(stride(from: from, through: to, by: step)))
    }

    /// Ночь перед `today`. Пока сегодняшней нет, показываем вчерашнюю.
    init?(day today: String, _ nights: [TodayBrief.Night], _ calendar: Calendar = .current) {
        guard let night = [today, Ru.shift(today, by: -1, calendar)].lazy.compactMap({ day in nights.first { $0.day == day } }).first else { return nil }
        let since = Ru.shift(night.day, by: -14, calendar)
        let before = nights.filter { $0.day < night.day && $0.day >= since }
        title = night.day == today ? "Сон" : "Сон вчера"
        value = Ru.duration(minutes: night.minutes)
        caption = "\(night.start)–\(night.end)" + (before.count < 3 ? "" : ", обычно \(Ru.duration(minutes: Self.average(before.map(\.minutes))))")
        bars = (-6...0).map { Ru.shift(night.day, by: $0, calendar) }.map { day in
            Bar(day: day, night: nights.first { $0.day == day }, isStrong: day == night.day)
        }
        let parts = [("глубокий", night.deep), ("быстрый", night.rem), ("лёгкий", night.light)].map { ($0, Double($1 ?? 0)) }
        let total = parts.map(\.1).reduce(0, +)
        if night.deep != nil, total > 0 { stages = parts.map { Stage(title: $0, share: $1 / total) } }
    }

    init?(week: [String], _ nights: [TodayBrief.Night]) {
        let slept = week.compactMap { day in nights.first { $0.day == day } }
        guard !slept.isEmpty else { return nil }
        let bedtime = (Self.average(slept.map(\.from)) + 24 * 60) % (24 * 60)
        title = "Сон"
        value = Ru.duration(minutes: Self.average(slept.map(\.minutes)))
        caption = "в среднем, отбой около \(String(format: "%02d:%02d", bedtime / 60, bedtime % 60)), цель выполнена \(slept.count { $0.minutes >= Self.goal }) из \(slept.count)"
        aside = slept.count < week.count ? "записано \(slept.count) из \(week.count)" : nil
        bars = week.map { day in
            let night = nights.first { $0.day == day }
            return Bar(day: day, night: night, isStrong: (night?.minutes ?? 0) >= Self.goal)
        }
    }

    private static func average(_ values: [Int]) -> Int { Int((Double(values.reduce(0, +)) / Double(values.count)).rounded()) }
}

/// Последняя тренировка.
nonisolated struct WorkoutReport: Hashable, Sendable {
    static let limit = 6

    let title: String
    let value: String
    let caption: String
    let exercises: [TodayBrief.Workout.Exercise]

    /// Только сегодняшняя или вчерашняя: более старая дню уже не интересна.
    init?(day today: String, _ workouts: [TodayBrief.Workout], _ calendar: Calendar = .current) {
        guard let last = workouts.last, last.day >= Ru.shift(today, by: -1, calendar) else { return nil }
        let before = workouts.dropLast().map(\.volume).filter { $0 > 0 }.suffix(10)
        let usual = before.count < 3 ? "" : ", обычно \(Ru.number(Int((Double(before.reduce(0, +)) / Double(before.count)).rounded()))) кг"
        title = last.day == today ? "Тренировка сегодня" : "Тренировка вчера"
        value = "\(Ru.number(last.volume)) кг"
        caption = "\(Ru.plural(last.sets, "подход", "подхода", "подходов")) за \(Ru.duration(minutes: last.minutes))\(usual)"
        exercises = Array(last.exercises.prefix(Self.limit))
    }
}

/// Тренировки за месяц, в котором кончается неделя брифа.
nonisolated struct WorkoutMonth: Hashable, Sendable {
    static let goal = 10

    let title: String
    let count: Int
    let weekCount: Int
    /// Дни месяца; `nil` занимает место до первого числа, неделя начинается с понедельника.
    let cells: [Int?]
    let trained: Set<Int>

    init?(week: [String], _ workouts: [TodayBrief.Workout], _ calendar: Calendar = .current) {
        guard let last = week.last, let date = Ru.day(last, calendar), let first = Ru.day("\(last.prefix(7))-01", calendar),
              let length = calendar.range(of: .day, in: .month, for: date)?.count else { return nil }
        // Неделя могла начаться в прошлом месяце: его дни в клетки не попадают, но за неделю считаются.
        let all = Set(workouts.map(\.day)), days = all.filter { $0.hasPrefix(last.prefix(7)) }
        weekCount = all.intersection(week).count
        guard !days.isEmpty || weekCount > 0 else { return nil }
        title = "Тренировки, \(Ru.month(date, calendar))"
        count = days.count
        trained = Set(days.compactMap { Int($0.suffix(2)) })
        let empty = [Int?](repeating: nil, count: (calendar.component(.weekday, from: first) + 5) % 7)
        cells = empty + (1...length).map(Optional.some)
    }
}

/// День в Yazio.
nonisolated struct FoodDay: Hashable, Sendable {
    enum Status: String, Hashable, Sendable { case missing, partial, skipped, ok, over, under }

    enum Meal: String, CaseIterable, Hashable, Sendable {
        case breakfast, lunch, snack, dinner
        var title: String {
            switch self {
            case .breakfast: "Завтрак"
            case .lunch: "Обед"
            case .snack: "Перекус"
            case .dinner: "Ужин"
            }
        }
    }

    /// Из-за чего калории вышли за цель.
    struct Cause: Hashable, Sendable {
        struct Item: Hashable, Sendable {
            let name: String
            let amount: String?
            let kcal: Double
        }

        let meal: Meal
        let kcal: Double
        let goal: Double
        let items: [Item]
        let weekAverage: Double?
        let isWeekInCorridor: Bool
    }

    let day: String
    let status: Status
    let kcal: Double, goalKcal: Double
    let protein: Double, goalProtein: Double
    let isProteinMet: Bool
    let fat: Double, carb: Double
    let extras: FoodExtras
    let meals: [Meal: Double]
    let cause: Cause?

    init(_ raw: JSONValue) {
        func number(_ key: String) -> Double { raw[key]?.double ?? 0 }
        day = raw["date"]?.string ?? ""
        status = raw["status"]?.string.flatMap(Status.init) ?? .missing
        kcal = number("kcal")
        goalKcal = number("goal_kcal")
        protein = number("protein")
        goalProtein = number("goal_protein")
        isProteinMet = raw["protein_met"]?.bool ?? false
        fat = number("fat")
        carb = number("carb")
        extras = FoodExtras(fiber: raw["fiber_g"]?.double, goalFiber: number("goal_fiber_g"), isFiberEstimated: raw["fiber_estimated"]?.bool ?? false,
                            produce: raw["produce_g"]?.double, goalProduce: number("goal_produce_g"), steps: raw["steps"]?.double, goalSteps: raw["goal_steps"]?.double, stepsTitle: "Шаги")
        meals = Meal.allCases.reduce(into: [:]) { result, meal in
            if let kcal = raw["meals"]?[meal.rawValue]?["kcal"]?.double, kcal > 0 { result[meal] = kcal }
        }
        cause = status == .over ? raw["over_cause"].flatMap(Cause.init) : nil
    }

    var isCounted: Bool { [.ok, .over, .under].contains(status) }
    var isMuted: Bool { status == .partial || status == .skipped }
    /// Записан перекус или ничего: шкалы вышли бы пустыми.
    var isBarelyLogged: Bool { status == .missing || status == .partial && kcal < goalKcal * 0.2 }

    var footnote: String {
        switch status {
        case .partial: return "День записан не полностью, в средние не идёт"
        case .skipped: return "День исключён из статистики"
        default: break
        }
        if let cause, let average = cause.weekAverage {
            let place = cause.isWeekInCorridor ? "Неделя пока в коридоре" : average > goalKcal ? "Неделя выше коридора" : "Неделя ниже коридора"
            return "\(place): в среднем \(Ru.number(average)) ккал"
        }
        return "Жиры \(Ru.number(fat)) г, углеводы \(Ru.number(carb)) г"
    }

    /// Запасной разбор, если агент ничего не написал.
    var summary: String? {
        if isBarelyLogged || status == .skipped { return nil }
        if status == .partial { return "Вчера записано не всё, поэтому выводов по еде нет." }
        let kcal = status == .over ? "Калории вышли за цель" : status == .under ? "Калорий меньше цели" : "Калории в цели"
        return "\(kcal), \(isProteinMet ? "белок добран" : "белка не хватило")."
    }

    /// Коридор Yazio: от 90% цели до цели + 100 ккал.
    static func corridor(_ goal: Double) -> ClosedRange<Double> { goal * 0.9...goal + 100 }
}

private nonisolated extension FoodDay.Cause {
    init?(_ raw: JSONValue) {
        guard let meal = raw["meal"]?.string.flatMap(FoodDay.Meal.init) else { return nil }
        self.init(meal: meal, kcal: raw["meal_kcal"]?.double ?? 0, goal: raw["meal_goal_kcal"]?.double ?? 0, items: (raw["top_items"]?.array ?? []).compactMap { item in
            guard let name = item["name"]?.string else { return nil }
            let unit = item["unit"]?.string == "ml" ? "мл" : "г"
            return .init(name: name, amount: item["grams"]?.double.map { "\(Ru.number($0)) \(unit)" }, kcal: item["kcal"]?.double ?? 0)
        }, weekAverage: raw["week_avg_kcal"]?.double, isWeekInCorridor: raw["week_in_corridor"]?.bool ?? false)
    }
}

/// Клетчатка, овощи с фруктами и шаги: за день или в среднем.
nonisolated struct FoodExtras: Hashable, Sendable {
    struct Line: Hashable, Sendable {
        let title: String
        let value: String
        let goal: String
        let share: Double
    }

    let fiber: Double?, goalFiber: Double
    let isFiberEstimated: Bool
    let produce: Double?, goalProduce: Double
    let steps: Double?, goalSteps: Double?
    let stepsTitle: String

    var food: [Line] {
        [line("Клетчатка", fiber, goalFiber, unit: " г", prefix: isFiberEstimated ? "≈ " : ""), line("Овощи и фрукты", produce, goalProduce, unit: " г")]
    }

    var walk: Line? {
        guard let steps, steps > 0, let goalSteps, goalSteps > 0 else { return nil }
        return line(stepsTitle, steps, goalSteps)
    }

    private func line(_ title: String, _ value: Double?, _ goal: Double, unit: String = "", prefix: String = "") -> Line {
        Line(title: title, value: prefix + (value.map { Ru.number($0) } ?? "—"), goal: "из \(Ru.number(goal))\(unit)", share: min(max((value ?? 0) / (goal > 0 ? goal : 1), 0), 1))
    }
}

/// Неделя в Yazio.
nonisolated struct FoodWeek: Hashable, Sendable {
    let days: [FoodDay]
    let loggedDays: Int
    let kcal: Double?, goalKcal: Double?
    let protein: Double?, goalProtein: Double?
    let fat: Double?, carb: Double?
    let extras: FoodExtras

    init(_ raw: JSONValue) {
        let average = raw["averages"], steps = raw["steps"]
        days = (raw["days"]?.array ?? []).map(FoodDay.init)
        loggedDays = average?["logged_days"]?.int ?? 0
        kcal = average?["avg_kcal"]?.double
        goalKcal = average?["goal_kcal"]?.double
        protein = average?["avg_protein"]?.double
        goalProtein = average?["goal_protein"]?.double
        fat = average?["avg_fat"]?.double
        carb = average?["avg_carb"]?.double
        let walked = steps?["days_with_steps"]?.int ?? 0
        extras = FoodExtras(fiber: average?["avg_fiber_g"]?.double, goalFiber: raw["goal_fiber_g"]?.double ?? 0, isFiberEstimated: average?["fiber_estimated"]?.bool ?? false,
                            produce: average?["avg_produce_g"]?.double, goalProduce: raw["goal_produce_g"]?.double ?? 0,
                            steps: steps?["avg_steps"]?.double, goalSteps: steps?["goal_steps"]?.double,
                            stepsTitle: walked < days.count ? "Шаги, в среднем за \(Ru.plural(walked, "день", "дня", "дней"))" : "Шаги, в среднем")
    }

    var isOver: Bool {
        guard let kcal, let goalKcal else { return false }
        return kcal > FoodDay.corridor(goalKcal).upperBound
    }

    var footnote: String {
        let prefix = loggedDays < days.count ? "По \(Ru.plural(loggedDays, "дню", "дням", "дням")) из \(days.count)" : "В среднем"
        return "\(prefix): жиры \(fat.map { Ru.number($0) } ?? "—") г, углеводы \(carb.map { Ru.number($0) } ?? "—") г"
    }

    var summary: String? {
        let counted = days.filter(\.isCounted)
        guard !counted.isEmpty else { return nil }
        let over = counted.count { $0.status == .over }
        let kcal = over == 0 ? "Ни одного дня сверх цели" : "Сверх цели \(Ru.plural(over, "день", "дня", "дней"))"
        return "\(kcal), белок добран в \(counted.count(where: \.isProteinMet)) из \(counted.count)."
    }

    /// Верх шкалы калорий: круглые тысячи, чтобы цель не упиралась в край.
    var scale: Double { (max((goalKcal ?? 0) * 1.25, days.map(\.kcal).max() ?? 0, 1) / 1000).rounded(.up) * 1000 }
}

/// Траты за день или неделю из SoloFinance.
nonisolated struct MoneyReport: Hashable, Sendable {
    enum Tone: String, Hashable, Sendable { case muted, good, bad, accent }

    struct Bar: Hashable, Sendable {
        let title: String
        let value: Double
        let isCurrent: Bool
    }

    struct Row: Hashable, Sendable {
        let name: String
        let value: String
        let hint: String?
        let valueHint: String?
        let tone: Tone
        let isIncome: Bool
        /// Имя рисунка из ресурсов приложения.
        let icon: String
    }

    struct Budget: Hashable, Sendable {
        /// `left`: сколько ещё можно. `pace`: идёт ли месяц в темпе.
        let isPace: Bool
        let title: String
        let left: Double
        let perDay: Double?
        /// Доли от лимита и от месяца.
        let used: Double
        let pace: Double

        var isPaced: Bool { pace > 0 && pace < 1 }
        var percent: Int { Int((used * 100).rounded()) }
        var progress: String { isPaced ? "\(percent)% при \(Int((pace * 100).rounded()))% месяца" : "\(percent)%" }
    }

    let scope: TodayBrief.Scope
    let spent: Double
    let usual: Double?
    /// Обычные траты за один день: пунктир на графике.
    let usualDay: Double?
    let change: Int?
    let days: [Bar]
    let rows: [Row]
    let rest: String?
    let budget: Budget?

    init?(_ raw: JSONValue, _ scope: TodayBrief.Scope) {
        guard let spent = raw["spent"]?.double else { return nil }
        self.scope = scope
        self.spent = spent
        usual = raw["usual"]?.double
        usualDay = raw[scope == .day ? "usual" : "usual_day"]?.double
        change = scope == .week ? raw["delta_pct"]?.double.map { Int($0.rounded()) }.flatMap { $0 == 0 ? nil : $0 } : nil
        days = (raw["days"]?.array ?? []).map { Bar(title: $0["label"]?.string ?? "", value: $0["value"]?.double ?? 0, isCurrent: $0["current"]?.bool ?? false) }
        rows = (raw["rows"]?.array ?? []).compactMap(Row.init)
        let count = raw["rest_count"]?.int ?? 0
        rest = count > 0 ? "Ещё \(Ru.plural(count, "операция", "операции", "операций")) на \(Ru.rubles(raw["rest_amount"]?.double ?? 0))" : nil
        budget = raw["budget"].flatMap(Budget.init)
    }

    var caption: String {
        guard let usual else { return "потрачено" }
        return scope == .day ? "потрачено, обычно \(Ru.rubles(usual)) в день" : "потрачено, обычная неделя \(Ru.rubles(usual))"
    }

    /// Запасной разбор, если агент ничего не написал.
    var summary: String? {
        guard let usual, usual > 0 else { return nil }
        let what = scope == .day ? "День" : "Неделя", ratio = spent / usual
        // Ноль чаще значит, что траты не записали, чем что их не было: экономным такой день не называем.
        let size = spent == 0 ? nil : ratio > 1.25 ? "дороже обычного" : ratio < 0.75 ? "дешевле обычного" : "на обычном уровне"
        guard let budget, budget.isPaced else { return size.map { "\(what) \($0)." } }
        let pace = budget.used > budget.pace ? "идёт быстрее месяца" : "идёт не быстрее месяца"
        return size.map { "\(what) \($0), бюджет \(pace)." } ?? "Бюджет месяца \(pace)."
    }
}

private nonisolated extension MoneyReport.Row {
    init?(_ raw: JSONValue) {
        guard let name = raw["name"]?.string, let amount = raw["amount"]?.double else { return nil }
        let isIncome = raw["positive"]?.bool ?? false
        let sign = raw["negative"]?.bool == true ? "−" : isIncome ? "+" : ""
        self.init(name: name, value: sign + Ru.rubles(abs(amount)), hint: raw["hint"]?.string?.nonEmpty, valueHint: raw["amount_hint"]?.string?.nonEmpty,
                  tone: raw["amount_hint_tone"]?.string.flatMap(MoneyReport.Tone.init) ?? .muted, isIncome: isIncome, icon: Self.icon(raw["icon"]?.string, raw["category"]?.string ?? ""))
    }

    private static func icon(_ kind: String?, _ category: String) -> String {
        switch kind {
        case "income": "ui-arrow-down"
        case "unknown": "glyph-question"
        case "account": "glyph-card"
        default: icons.first { words, _ in words.contains { category.localizedCaseInsensitiveContains($0) } }?.1 ?? "glyph-receipt"
        }
    }

    /// Порядок важен: побеждает первое совпадение, как в вебе.
    private static let icons: [([String], String)] = [
        (["продукт", "супермаркет", "еда"], "glyph-cart"),
        (["кофе"], "glyph-coffee"),
        (["кафе", "ресторан", "доставк"], "glyph-utensils"),
        (["такси", "авто", "машин", "бензин", "парков"], "glyph-car"),
        (["транспорт", "метро", "автобус"], "glyph-bus"),
        (["маркетплейс", "покупк", "озон", "wildberries"], "glyph-package"),
        (["дом", "жиль", "аренд", "ипотек", "коммунал", "жкх"], "glyph-home"),
        (["здоров", "аптек", "медиц", "врач"], "glyph-heart"),
        (["одежд", "обув"], "glyph-shirt"),
        (["связь", "телефон", "интернет"], "glyph-smartphone"),
        (["музык", "spotify"], "glyph-music"),
        (["видео", "плюс", "кинопоиск", "youtube", "подписк", "развлеч", "кино"], "glyph-film"),
        (["путешеств", "отпуск", "отел", "билет"], "glyph-plane"),
        (["образован", "курс", "учёб", "учеб"], "glyph-graduation"),
        (["подар"], "glyph-gift"),
        (["красот", "уход"], "glyph-sparkles"),
        (["зарплат", "доход", "кэшбэк"], "glyph-wallet"),
    ]
}

private nonisolated extension MoneyReport.Budget {
    init?(_ raw: JSONValue) {
        guard let limit = raw["limit"]?.double, let spent = raw["spent"]?.double else { return nil }
        self.init(isPace: raw["mode"]?.string == "pace", title: raw["label"]?.string ?? "Бюджет месяца", left: raw["left"]?.double ?? limit - spent, perDay: raw["per_day"]?.double,
                  used: limit > 0 ? spent / limit : 0, pace: raw["pace"]?.double ?? 0)
    }
}
