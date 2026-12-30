import Foundation

/// Что виджет показывает: смысл без раскладки. Раскладку рисует `WidgetCard`.
/// Схема живёт в плагине bb-plugin-widgets, lib/schema.ts.
nonisolated struct WidgetFace: Hashable, Sendable {
    enum Tone: String, Sendable { case normal, attention, good, danger }

    enum Hero: Hashable, Sendable {
        /// Время, до которого считаем минуты, и следующее за ним.
        case until(Date, then: Date?, tone: Tone)
        case value(String, unit: String?, note: String?, tone: Tone)
    }

    struct Check: Hashable, Sendable {
        var action: String
        var args: JSONValue
        var isDone: Bool
    }

    enum Row: Hashable, Sendable {
        case until(Date)
        case text(String, value: String?, tone: Tone, check: Check?)
    }

    struct Chart: Hashable, Sendable {
        var values: [Double]
        var from: String?
        var to: String?
        var highlight: Int?
    }

    var title: String
    var shortTitle: String?
    var side: String?
    var hero: Hero?
    var rows: [Row] = []
    var chart: Chart?
    var progress: Double?
    var empty: String?
}

/// Состояние виджета, которое наступает в `at`.
nonisolated struct WidgetState: Hashable, Sendable {
    var at: Date
    var face: WidgetFace
}

nonisolated struct WidgetPayload: Hashable, Sendable {
    var id: String
    var name: String
    var timeZone: TimeZone
    var states: [WidgetState]
    var refreshAt: Date
    /// Свежие данные получить не вышло, показаны прошлые.
    var isStale: Bool

    /// Верить показанному уже нельзя. Сохранённый ответ стареет, когда приходит время его обновить.
    func isOld(at date: Date, isCached: Bool) -> Bool { isStale || isCached && date >= refreshAt }

    func face(at date: Date) -> WidgetFace? { (states.last { $0.at <= date } ?? states.first)?.face }
}

/// Виджет в списке.
nonisolated struct WidgetInfo: Hashable, Identifiable, Sendable {
    var id: String
    var name: String
    var description: String
}

// MARK: Разбор ответа плагина

nonisolated extension WidgetInfo {
    init?(_ json: JSONValue) {
        guard let id = json["id"]?.string, let name = json["name"]?.string else { return nil }
        self.init(id: id, name: name, description: json["description"]?.string ?? "")
    }

    static func list(_ json: JSONValue) -> [WidgetInfo] { (json["widgets"]?.array ?? []).compactMap(WidgetInfo.init) }
}

nonisolated extension WidgetPayload {
    init?(_ json: JSONValue) {
        guard let id = json["id"]?.string, let name = json["name"]?.string else { return nil }
        let states = (json["entries"]?.array ?? []).compactMap(WidgetState.init).sorted { $0.at < $1.at }
        guard !states.isEmpty else { return nil }
        self.init(id: id, name: name, timeZone: json["timeZone"]?.string.flatMap { TimeZone(identifier: $0) } ?? .current, states: states,
                  refreshAt: json["refreshAt"]?.date ?? .now.addingTimeInterval(3600), isStale: json["isStale"]?.bool ?? false)
    }
}

nonisolated extension WidgetState {
    init?(_ json: JSONValue) {
        guard let at = json["at"]?.date, let face = json["view"].flatMap(WidgetFace.init) else { return nil }
        self.init(at: at, face: face)
    }
}

nonisolated extension WidgetFace {
    init?(_ json: JSONValue) {
        guard let title = json["title"]?.string else { return nil }
        self.init(title: title, shortTitle: json["shortTitle"]?.string, side: json["side"]?.string, hero: json["hero"].flatMap(Hero.init),
                  rows: (json["rows"]?.array ?? []).compactMap(Row.init), chart: json["chart"].flatMap(Chart.init),
                  progress: json["progress"]?.double.map { min(1, max(0, $0)) }, empty: json["empty"]?.string)
    }
}

nonisolated extension WidgetFace.Tone {
    init(_ json: JSONValue?) { self = json?.string.flatMap(Self.init(rawValue:)) ?? .normal }
}

nonisolated extension WidgetFace.Hero {
    init?(_ json: JSONValue) {
        let tone = WidgetFace.Tone(json["tone"])
        if let until = json["until"]?.date {
            self = .until(until, then: json["then"]?.date, tone: tone)
        } else if let value = json["value"]?.string {
            self = .value(value, unit: json["unit"]?.string, note: json["note"]?.string, tone: tone)
        } else {
            return nil
        }
    }
}

nonisolated extension WidgetFace.Row {
    init?(_ json: JSONValue) {
        if let until = json["until"]?.date {
            self = .until(until)
        } else if let title = json["title"]?.string {
            let check = json["check"].flatMap { check in
                check["action"]?.string.map { WidgetFace.Check(action: $0, args: check["args"] ?? [:], isDone: check["done"]?.bool ?? false) }
            }
            self = .text(title, value: json["value"]?.string, tone: WidgetFace.Tone(json["tone"]), check: check)
        } else {
            return nil
        }
    }
}

nonisolated extension WidgetFace.Chart {
    init?(_ json: JSONValue) {
        let values = (json["values"]?.array ?? []).compactMap(\.double).map { max(0, $0) }
        guard values.count > 1 else { return nil }
        self.init(values: values, from: json["from"]?.string, to: json["to"]?.string, highlight: json["highlight"]?.int)
    }
}
