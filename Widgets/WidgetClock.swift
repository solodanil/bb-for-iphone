import Foundation

/// Время в виджете: минуты до события считает телефон, поэтому они идут и без сети.
nonisolated struct WidgetClock: Hashable, Sendable {
    var now: Date
    var timeZone: TimeZone
    /// Далеко вперёд поминутных кадров нет. Там показываем время события: устаревшее «через 6 мин» обмануло бы.
    var countsMinutes = true

    func minutes(to date: Date) -> Int { max(0, Int((date.timeIntervalSince(now) / 60).rounded(.up))) }

    func time(_ date: Date) -> String {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = timeZone
        let parts = calendar.dateComponents([.hour, .minute], from: date)
        return String(format: "%02d:%02d", parts.hour ?? 0, parts.minute ?? 0)
    }

    static func span(_ minutes: Int) -> String {
        guard minutes >= 60 else { return "\(minutes) мин" }
        return minutes.isMultiple(of: 60) ? "\(minutes / 60) ч" : "\(minutes / 60) ч \(minutes % 60) мин"
    }
}

/// Главная цифра виджета, готовая к показу.
nonisolated struct WidgetFigure: Hashable, Sendable {
    var value: String
    var unit: String?
    var note: String?
    var tone: WidgetFace.Tone

    init(_ hero: WidgetFace.Hero, clock: WidgetClock, isSmall: Bool) {
        switch hero {
        case .value(let value, let unit, let note, let tone):
            self.init(value: value, unit: unit, note: note, tone: tone)
        case .until(let date, let then, let tone):
            let minutes = clock.minutes(to: date), time = clock.time(date)
            let next = isSmall ? then.map { "потом \(clock.time($0))" } : nil
            if !clock.countsMinutes {
                self.init(value: time, unit: nil, note: next, tone: tone)
            } else if minutes >= 60 {
                self.init(value: time, unit: nil, note: "через \(WidgetClock.span(minutes))", tone: tone)
            } else {
                self.init(value: minutes == 0 ? "Сейчас" : String(minutes), unit: minutes == 0 ? nil : "мин", note: next.map { "\(time), \($0)" } ?? "в \(time)", tone: tone)
            }
        }
    }

    private init(value: String, unit: String?, note: String?, tone: WidgetFace.Tone) {
        self.value = value
        self.unit = unit
        self.note = note
        self.tone = tone
    }

    var size: Double { value.count <= 3 ? 60 : value.count <= 5 ? 44 : 32 }
}

/// Кадры виджета, которые iOS покажет сама, не запуская приложение.
nonisolated struct WidgetSchedule: Hashable, Sendable {
    struct Frame: Hashable, Sendable {
        var date: Date
        var face: WidgetFace
        var countsMinutes: Bool
    }

    /// Столько вперёд виджет меняется каждую минуту.
    static let precise: TimeInterval = 2 * 3600

    var frames: [Frame]
    /// Когда просить iOS о новых кадрах.
    var next: Date

    init(_ payload: WidgetPayload, from start: Date) {
        let edge = start.addingTimeInterval(Self.precise)
        var dates: Set<Date> = [start]
        dates.formUnion(payload.states.map(\.at).filter { $0 > start })
        let ticks = payload.states.enumerated().contains { index, state in
            let end = index + 1 < payload.states.count ? payload.states[index + 1].at : .distantFuture
            return state.face.countsTime && end > start && state.at < edge
        }
        if ticks {
            // Шаг ровно по минутам на часах: тогда «6 мин» меняется вместе с ними.
            var minute = Date(timeIntervalSince1970: (start.timeIntervalSince1970 / 60).rounded(.down) * 60 + 60)
            while minute < edge {
                dates.insert(minute)
                minute.addTimeInterval(60)
            }
            dates.insert(edge)
        }
        frames = dates.sorted().compactMap { date in
            payload.face(at: date).map { Frame(date: date, face: $0, countsMinutes: date < edge) }
        }
        let due = ticks ? min(payload.refreshAt, edge.addingTimeInterval(-10 * 60)) : payload.refreshAt
        // Чаще раза в 15 минут iOS всё равно не обновит.
        next = max(due, start.addingTimeInterval(15 * 60))
    }
}

nonisolated extension WidgetFace {
    /// Есть ли в виджете время, до которого идёт отсчёт.
    var countsTime: Bool {
        if case .until = hero { return true }
        return rows.contains { if case .until = $0 { true } else { false } }
    }
}
