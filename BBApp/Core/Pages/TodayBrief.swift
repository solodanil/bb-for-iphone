import Foundation

/// Страница «Сегодня»: бриф, который собирает агент, сон, тренировки и то, что ждёт в работе.
nonisolated struct TodayBrief: Hashable, Sendable {
    enum Scope: String, CaseIterable, Hashable, Sendable {
        case day, week
        var title: String { self == .day ? "День" : "Неделя" }
    }

    struct PlanItem: Hashable, Sendable {
        /// Вид события, от него цвет на шкале дня.
        enum Kind: String, Hashable, Sendable { case work, call, people, travel, sport, study, fun, place, event }

        let kind: Kind
        let time: String?
        let title: String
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
        /// Имя канала в Telegram, по нему плагин отдаёт аватарку.
        var handle: String? {
            guard let link, link.host() == "t.me", link.pathComponents.count > 2 else { return nil }
            return link.pathComponents[1].wholeMatch(of: /[A-Za-z]\w{3,31}/).map { String($0.output) }
        }
    }

    /// Черновик ответа, который ассистент положил в чат Telegram.
    struct Draft: Hashable, Sendable {
        let name: String
        let reason: String
        let link: URL?
    }

    /// Открытый PR пользователя.
    struct Pull: Hashable, Sendable {
        let title: String
        let repo: String
        let number: Int
        let isDraft: Bool
        let status: String
        let updatedAt: Date?
        let link: URL?

        var note: String { "\(repo) #\(number), \(status)" }
    }

    struct Night: Hashable, Sendable {
        /// День пробуждения.
        let day: String
        let start: String
        let end: String
        /// Отбой и подъём в минутах от полуночи дня пробуждения: отбой до полуночи отрицательный.
        let from: Int, to: Int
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
        let sets: Int
        /// Поднято за тренировку, кг.
        let volume: Int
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
    /// День дайджеста: утром, пока нового нет, плагин отдаёт вчерашний.
    let postsDay: String?
    let drafts: [Draft]
    let pulls: [Pull]
    /// Сколько ещё PR не менялись больше месяца.
    let olderPulls: Int
    /// Сон приходит через P.R.O.; без входа его неоткуда взять.
    let hasSleepSource: Bool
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
        postsDay = raw["channels"]?["date"]?.string
        drafts = (raw["drafts"]?.array ?? []).compactMap(Draft.init)
        pulls = (raw["pulls"]?["items"]?.array ?? []).compactMap(Pull.init)
        olderPulls = raw["pulls"]?["older"]?.int ?? 0
        hasSleepSource = raw["proConnected"]?.bool ?? false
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
        kind = raw["icon"]?.string.flatMap(Kind.init) ?? .event
        time = raw["start"]?.string.map { $0.hasPrefix("0") ? String($0.dropFirst()) : $0 }
        let start = Self.minutes(raw["start"]?.string)
        self.start = start
        // Дедлайн календарь записывает как событие без длительности.
        let finish = Self.minutes(raw["end"]?.string)
        self.end = finish == start ? nil : finish
        hint = raw["hint"]?.string?.nonEmpty
        link = raw["link"]?.string.flatMap(URL.init(string:)).flatMap { $0.scheme?.lowercased() == "https" && $0.host() != nil ? $0 : nil }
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

private nonisolated extension TodayBrief.Draft {
    init?(_ raw: JSONValue) {
        guard let name = raw["name"]?.string else { return nil }
        // Личный чат открывается ссылкой tg://, супергруппа — обычной.
        let link = raw["link"]?.string.flatMap(URL.init(string:)).flatMap { ["tg", "https"].contains($0.scheme?.lowercased()) ? $0 : nil }
        self.init(name: name, reason: raw["why"]?.string ?? "", link: link)
    }
}

private nonisolated extension TodayBrief.Pull {
    init?(_ raw: JSONValue) {
        guard let title = raw["title"]?.string, let number = raw["number"]?.int else { return nil }
        let isDraft = raw["draft"]?.bool ?? false
        let status = if raw["conflict"]?.bool == true { "конфликт с основной веткой" } else if isDraft { "черновик" } else {
            switch raw["checks"]?.string {
            case "failed": "проверки упали"
            case "pending": "проверки идут"
            case "ok": "проверки прошли"
            default: "без проверок"
            }
        }
        self.init(title: title, repo: raw["repo"]?.string?.split(separator: "/").last.map(String.init) ?? "", number: number, isDraft: isDraft, status: status,
                  updatedAt: raw["updatedAt"]?.isoDate, link: raw["url"]?.string.flatMap(URL.init(string:)).flatMap { $0.scheme?.lowercased() == "https" ? $0 : nil })
    }
}

private nonisolated extension TodayBrief.Night {
    init?(_ raw: JSONValue) {
        guard let day = raw["date"]?.string, let minutes = raw["minutes"]?.int, let start = raw["start"]?.string, let end = raw["end"]?.string,
              let from = Self.minutes(start, from: day), let to = Self.minutes(end, from: day), to > from else { return nil }
        let stages = raw["stages"]
        self.init(day: day, start: String(start.suffix(5)), end: String(end.suffix(5)), from: from, to: to, minutes: minutes,
                  deep: stages?["deep"]?.int, rem: stages?["rem"]?.int, light: stages?["light"]?.int)
    }

    private static func minutes(_ stamp: String, from day: String) -> Int? {
        let parts = stamp.suffix(5).split(separator: ":").compactMap { Int($0) }
        guard parts.count == 2 else { return nil }
        return parts[0] * 60 + parts[1] - (stamp.prefix(10) < day ? 24 * 60 : 0)
    }
}

private nonisolated extension TodayBrief.Workout {
    init?(_ raw: JSONValue) {
        guard let start = raw["start"]?.string, let minutes = raw["minutes"]?.int else { return nil }
        self.init(day: String(start.prefix(10)), title: raw["title"]?.string ?? "Тренировка", minutes: minutes, sets: raw["sets"]?.int ?? 0, volume: raw["volume"]?.int ?? 0, exercises: (raw["exercises"]?.array ?? []).compactMap { item in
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
    /// Когда данные получены. При ошибке это время последней удачной загрузки.
    var loadedAt: Date?
    var message: String?

    init(status: Status, data: JSONValue? = nil, loadedAt: Date? = nil, message: String? = nil) {
        self.status = status
        self.data = data
        self.loadedAt = loadedAt
        self.message = message
    }

    init(_ raw: JSONValue) {
        self.init(status: raw["status"]?.string.flatMap(Status.init) ?? .error, data: raw["data"], loadedAt: raw["fetchedAt"]?.date, message: raw["message"]?.string?.nonEmpty)
    }

    /// До плагина не достучались: прошлые данные остаются, но уже не выдают себя за свежие.
    static func failed(_ message: String?, after old: TodaySection?) -> TodaySection {
        if let old, old.status == .needsLogin { return old }
        return TodaySection(status: .error, data: old?.data, loadedAt: old?.loadedAt, message: message)
    }
}
