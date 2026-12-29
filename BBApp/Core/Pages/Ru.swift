import Foundation

/// Числа, сроки и даты так, как их пишут в русском тексте.
nonisolated enum Ru {
    static let locale = Locale(identifier: "ru_RU")

    static func plural(_ count: Int, _ one: String, _ few: String, _ many: String) -> String {
        let tens = abs(count) % 100, ones = abs(count) % 10
        let word = (11...14).contains(tens) ? many : ones == 1 ? one : (2...4).contains(ones) ? few : many
        return "\(number(count)) \(word)"
    }

    /// Разряды через неразрывный пробел: «2 140».
    static func number(_ value: Int) -> String {
        let digits = Array(String(abs(value)))
        let grouped = digits.enumerated().map { index, digit in
            index > 0 && (digits.count - index).isMultiple(of: 3) ? "\u{A0}\(digit)" : String(digit)
        }
        return (value < 0 ? "−" : "") + grouped.joined()
    }

    static func number(_ value: Double) -> String { number(Int(value.rounded())) }

    static func rubles(_ value: Double) -> String { number(value) + "\u{A0}₽" }

    static func dollars(_ value: Double) -> String {
        value > 0 && value < 1 ? "<$1" : "$" + number(Int(value.rounded()))
    }

    static func duration(minutes: Int) -> String {
        let hours = minutes / 60, rest = minutes % 60
        guard hours > 0 else { return "\(rest) мин" }
        return rest == 0 ? "\(hours) ч" : "\(hours) ч \(rest) мин"
    }

    // MARK: Даты

    static func clock(_ date: Date, _ calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func dayMonth(_ date: Date, _ calendar: Calendar = .current) -> String { format("d MMMM", date, calendar) }
    static func month(_ date: Date, _ calendar: Calendar = .current) -> String { format("LLLL", date, calendar) }
    static func weekday(_ date: Date, _ calendar: Calendar = .current) -> String { format("EEEE", date, calendar).capitalizedFirst }
    static func shortWeekday(_ date: Date, _ calendar: Calendar = .current) -> String {
        ["Вс", "Пн", "Вт", "Ср", "Чт", "Пт", "Сб"][calendar.component(.weekday, from: date) - 1]
    }

    /// «в среду»: день недели, когда что-то случится.
    static func onWeekday(_ date: Date, _ calendar: Calendar = .current) -> String {
        ["в воскресенье", "в понедельник", "во вторник", "в среду", "в четверг", "в пятницу", "в субботу"][calendar.component(.weekday, from: date) - 1]
    }

    static func ago(_ date: Date, now: Date = .now, _ calendar: Calendar = .current) -> String {
        let minutes = Int(now.timeIntervalSince(date) / 60)
        if minutes < 1 { return "только что" }
        if minutes < 60 { return plural(minutes, "минуту", "минуты", "минут") + " назад" }
        if calendar.isDate(date, inSameDayAs: now) { return plural(minutes / 60, "час", "часа", "часов") + " назад" }
        return isYesterday(date, now, calendar) ? "вчера" : dayMonth(date, calendar)
    }

    /// «сегодня в 18:20», «вчера в 18:20», «завтра в 9:00», «24 декабря в 18:20».
    static func moment(_ date: Date, now: Date = .now, _ calendar: Calendar = .current) -> String {
        let day = calendar.isDate(date, inSameDayAs: now) ? "сегодня" : isYesterday(date, now, calendar) ? "вчера"
            : isYesterday(now, date, calendar) ? "завтра" : dayMonth(date, calendar)
        return "\(day) в \(clock(date, calendar))"
    }

    /// День без времени, как его пишут плагины: 2026-12-26.
    static func day(_ key: String, _ calendar: Calendar = .current) -> Date? {
        let parts = key.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        return calendar.date(from: DateComponents(year: parts[0], month: parts[1], day: parts[2]))
    }

    static func key(_ date: Date, _ calendar: Calendar = .current) -> String {
        let parts = calendar.dateComponents([.year, .month, .day], from: date)
        return String(format: "%04d-%02d-%02d", parts.year ?? 0, parts.month ?? 0, parts.day ?? 0)
    }

    /// День на столько дней позже или раньше, в том же виде.
    static func shift(_ key: String, by days: Int, _ calendar: Calendar = .current) -> String {
        day(key, calendar).flatMap { calendar.date(byAdding: .day, value: days, to: $0) }.map { Ru.key($0, calendar) } ?? key
    }

    private static func isYesterday(_ date: Date, _ now: Date, _ calendar: Calendar) -> Bool {
        calendar.date(byAdding: .day, value: -1, to: now).map { calendar.isDate(date, inSameDayAs: $0) } ?? false
    }

    private static func format(_ pattern: String, _ date: Date, _ calendar: Calendar) -> String {
        let formatter = DateFormatter()
        formatter.locale = locale
        formatter.calendar = calendar
        formatter.timeZone = calendar.timeZone
        formatter.dateFormat = pattern
        return formatter.string(from: date)
    }
}

nonisolated extension String {
    var capitalizedFirst: String { prefix(1).uppercased() + dropFirst() }
}
