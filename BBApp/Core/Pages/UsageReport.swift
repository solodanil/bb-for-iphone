import Foundation

/// Лимиты одной подписки.
nonisolated struct UsageLimit: Hashable, Identifiable, Sendable {
    struct Window: Hashable, Sendable {
        let title: String
        /// Сколько процентов уже потрачено.
        let used: Int
        let resetsAt: Date?
        /// Длина окна в секундах, если известна.
        var length: TimeInterval?
        var isLow: Bool { used >= 80 }
    }

    let id: String
    let name: String
    let windows: [Window]
    let hasFailed: Bool
    let provider: String
    /// Цифрам можно верить: хотя бы одна машина их прочитала, аккаунт готов к работе.
    let isHealthy: Bool
    let updatedAt: Date?

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let name = raw["providerName"]?.string else { return nil }
        self.id = id
        self.name = [name, raw["poolAccount"]?["label"]?.string].compactMap(\.self).joined(separator: ", ")
        hasFailed = raw["status"]?.string == "error"
        windows = (raw["windows"]?.array ?? []).compactMap(Window.init)
        provider = raw["providerId"]?.string ?? ""
        let isRead = raw["error"]?.string == nil || (raw["machines"]?.array ?? []).contains {
            $0["status"]?.string == "ok" && $0["error"]?.string == nil && $0["windows"]?.array?.isEmpty == false
        }
        let account = raw["poolAccount"]?["status"]?.string
        isHealthy = raw["status"]?.string == "ok" && !windows.isEmpty && isRead && (account == nil || account == "ready")
        updatedAt = raw["lastUpdatedAt"]?.isoDate
    }

    /// Чем пользоваться сейчас: запас, который иначе сгорит при ближайшем сбросе. Важное выделено звёздочками.
    static func advice(_ limits: [UsageLimit], now: Date = .now, _ calendar: Calendar = .current) -> String? {
        let usable = limits.filter { !$0.hasFailed && !$0.windows.isEmpty }
        let fresh = usable.filter { !$0.windows.contains(where: \.isLow) }
        if fresh.isEmpty {
            let next = usable.flatMap { limit in limit.windows.filter(\.isLow).compactMap { window in window.resetsAt.map { (limit.name, $0) } } }
                .filter { $0.1 > now }.min { $0.1 < $1.1 }
            return next.map { "Лимиты почти кончились. Раньше всех обновится **\($0.0)**, \(reset($0.1, now: now, calendar))." }
        }
        guard usable.count > 1 else { return nil }
        let candidates = fresh.flatMap { limit in limit.windows.compactMap { window -> (name: String, left: Int, date: Date)? in
            guard let date = window.resetsAt, date > now, date.timeIntervalSince(now) <= 86400, window.used <= 50 else { return nil }
            return (limit.name, 100 - window.used, date)
        } }
        guard let best = candidates.min(by: { $0.date < $1.date }) else { return nil }
        return "Сейчас выгоднее **\(best.name)**: осталось **\(best.left)%**, а \(reset(best.date, now: now, calendar)) лимит обновится."
    }

    /// «в 14:20», «в среду», «2 января».
    static func reset(_ date: Date, now: Date = .now, _ calendar: Calendar = .current) -> String {
        if calendar.isDate(date, inSameDayAs: now) || date.timeIntervalSince(now) < 6 * 3600 { return "в \(Ru.clock(date, calendar))" }
        return date.timeIntervalSince(now) < 6 * 86400 ? Ru.onWeekday(date, calendar) : Ru.dayMonth(date, calendar)
    }
}

private nonisolated extension UsageLimit.Window {
    init?(_ raw: JSONValue) {
        guard let used = raw["usedPercent"]?.double else { return nil }
        let label = raw["label"]?.string ?? ""
        let title = switch label {
        case "Current session", "Rolling (5h)": "5 часов"
        case "Weekly limit", "Weekly": "Неделя"
        case "Monthly", "Monthly limit": "Месяц"
        // Отдельный недельный лимит на модель: «Fable, неделя».
        default: raw["kind"]?.string == "weekly" ? "\(label), неделя" : label
        }
        let length: TimeInterval? = switch title {
        case "5 часов": 5 * 3600
        case _ where title == "Неделя" || raw["kind"]?.string == "weekly": 7 * 86400
        default: nil
        }
        self.init(title: title, used: min(100, max(0, Int(used.rounded()))), resetsAt: raw["resetsAt"]?.isoDate, length: length)
    }
}

/// Кружок расхода, как в сайдбаре bb: сверху пять часов, снизу неделя. Правила те же, что в плагине usage-pace.
nonisolated struct UsageRings: Hashable, Sendable {
    struct Ring: Hashable, Sendable {
        let used: Double
        /// Какая доля времени окна прошла: по ней видно, хватит ли лимита до сброса.
        let elapsed: Double?
        /// Потрачено больше, чем прошло времени.
        let isShort: Bool
        var resetsAt: Date?
    }

    static let provider = "claude"
    var session: Ring?
    var week: Ring?

    /// Из нескольких аккаунтов берём тот, что ближе к лимиту. Старые цифры не показываем: дуги остаются пустыми.
    /// С `keepsOld` они остаются до сброса лимита: виджет обновляется редко и сам отмечает, что данные старые.
    init(_ limits: [UsageLimit], loadedAt: Date?, now: Date = .now, keepsOld: Bool = false) {
        guard let loadedAt, keepsOld || now.timeIntervalSince(loadedAt) <= 15 * 60 else { return }
        let accounts = limits.filter { limit in
            limit.provider == Self.provider && limit.isHealthy && (keepsOld || limit.updatedAt.map { now.timeIntervalSince($0) <= 10 * 60 } ?? true)
        }
        let rings = accounts.map { limit in
            let weeks = limit.windows.filter { $0.length == 7 * 86400 }
            return (session: Self.ring(limit.windows.first { $0.length == 5 * 3600 }, now),
                    week: Self.ring(weeks.first { $0.title == "Неделя" } ?? weeks.first, now))
        }
        let closest = rings.max { max($0.session?.used ?? -1, $0.week?.used ?? -1) < max($1.session?.used ?? -1, $1.week?.used ?? -1) }
        session = closest?.session
        week = closest?.week
    }

    private static func ring(_ window: UsageLimit.Window?, _ now: Date) -> Ring? {
        guard let window else { return nil }
        // Лимит уже обновился, прежняя цифра ничего не значит.
        if let reset = window.resetsAt, reset <= now { return nil }
        let used = Double(window.used) / 100
        guard let reset = window.resetsAt, let length = window.length, reset.timeIntervalSince(now) <= length else {
            return Ring(used: used, elapsed: nil, isShort: window.used >= 100, resetsAt: window.resetsAt)
        }
        let elapsed = 1 - reset.timeIntervalSince(now) / length
        // В самом начале окна пара процентов ещё ни о чём не говорит.
        let isEarly = elapsed < 0.05 && window.used <= 10
        return Ring(used: used, elapsed: elapsed, isShort: window.used >= 100 || !isEarly && Double(window.used) > (elapsed * 100).rounded(.up), resetsAt: reset)
    }

    var spoken: String {
        let parts = [("5 часов", session), ("неделя", week)].compactMap { name, ring in ring.map { "\(name) \(Int(($0.used * 100).rounded()))%\($0.isShort ? ", с опережением" : "")" } }
        return parts.isEmpty ? "Нет свежих данных" : parts.joined(separator: ", ")
    }
}

nonisolated struct UsageRecord: Hashable, Sendable {
    let day: String
    let model: String
    let project: String
    let cost: Double

    init?(_ raw: JSONValue) {
        guard let day = raw["day"]?.string, let cost = raw["costUsd"]?.double else { return nil }
        self.day = day
        self.cost = cost
        model = raw["model"]?.string ?? ""
        project = raw["project"]?.string ?? ""
    }
}

/// Токены за период по ценам API.
nonisolated struct UsageReport: Hashable, Sendable {
    struct Day: Hashable, Identifiable, Sendable {
        let id: String
        let date: Date
        let cost: Double
    }

    struct Line: Hashable, Sendable {
        let title: String
        let cost: Double
    }

    static let periods = [7, 30]
    private static let shown = 6

    let days: [Day]
    let models: [Line]
    let projects: [Line]
    var total: Double { days.reduce(0) { $0 + $1.cost } }

    init(_ records: [UsageRecord], days count: Int, today: Date = .now, _ calendar: Calendar = .current) {
        let dates = (0..<count).reversed().compactMap { calendar.date(byAdding: .day, value: -$0, to: today) }
        let keys = Set(dates.map { Ru.key($0, calendar) })
        let records = records.filter { keys.contains($0.day) }
        let costs = Dictionary(records.map { ($0.day, $0.cost) }, uniquingKeysWith: +)
        days = dates.map { let key = Ru.key($0, calendar); return Day(id: key, date: $0, cost: costs[key] ?? 0) }
        models = Self.top(records.map { (Self.modelName($0.model), $0.cost) }, rest: "Остальные")
        projects = Self.top(records.map { (Self.projectName($0.project), $0.cost) }, rest: "Остальные")
    }

    private static func top(_ items: [(String, Double)], rest: String) -> [Line] {
        let lines = Dictionary(items, uniquingKeysWith: +).filter { $0.value > 0 }.map { Line(title: $0.key, cost: $0.value) }
            .sorted { ($0.cost, $1.title) > ($1.cost, $0.title) }
        guard lines.count > shown else { return lines }
        return lines.prefix(shown - 1) + [Line(title: rest, cost: lines.dropFirst(shown - 1).reduce(0) { $0 + $1.cost })]
    }

    /// `claude-opus-5-6` → «Opus 5.6», `gpt-6.2-astra` → «GPT 6.2 Astra».
    static func modelName(_ id: String) -> String {
        var parts = id.split(separator: "-").map(String.init)
        if parts.first == "claude" { parts.removeFirst() }
        var words: [String] = []
        for part in parts {
            // Дата снимка в конце имени ничего не говорит.
            if part.count == 8, Int(part) != nil { continue }
            if Int(part) != nil, let last = words.last, Int(last) != nil { words[words.count - 1] = "\(last).\(part)" } else { words.append(part == "gpt" ? "GPT" : part.capitalizedFirst) }
        }
        return words.joined(separator: " ").nonEmpty ?? "Неизвестная модель"
    }

    /// Папки тредов без проекта bb называет их номерами.
    static func projectName(_ name: String) -> String {
        name.isEmpty || name == "unknown" || name.hasPrefix("thr_") ? "Без проекта" : name
    }
}
