import Foundation

/// Что из поручений брифа уже взяли в поле, а что отправили сегодня.
nonisolated struct ErrandBook: Hashable, Sendable {
    private(set) var taken: Set<String> = []
    private(set) var sent: Set<String> = []
    private(set) var day = ""

    init() {}

    /// Черновик переживает перезапуск, поэтому и взятое помним вместе с отправленным: «2026-12-28 отправленные|взятые».
    init(stored: String?) {
        let parts = (stored ?? "").split(separator: "|", omittingEmptySubsequences: false).map { $0.split(separator: " ").map(String.init) }
        day = parts.first?.first ?? ""
        sent = Set(parts.first?.dropFirst() ?? [])
        taken = Set(parts.count > 1 ? parts[1] : [])
    }

    var stored: String { ([day] + sent.sorted()).joined(separator: " ") + "|" + taken.sorted().joined(separator: " ") }

    mutating func take(_ errand: TodayBrief.Errand) { taken.insert(errand.id) }

    /// Взятое возвращается в список, если его текст стёрли из поля.
    func open(_ errands: [TodayBrief.Errand], field: String, day: String) -> [TodayBrief.Errand] {
        errands.filter { errand in
            !(day == self.day && sent.contains(errand.id)) && !(taken.contains(errand.id) && Self.isLeft(errand.text, in: field))
        }
    }

    /// Забывает взятое, текст которого стёрли. Возвращает true, если что-то забыли.
    mutating func settle(_ errands: [TodayBrief.Errand], field: String) -> Bool {
        let gone = errands.filter { taken.contains($0.id) && !Self.isLeft($0.text, in: field) }
        taken.subtract(gone.map(\.id))
        return !gone.isEmpty
    }

    /// Поручения, ушедшие с сообщением, до завтра не предлагаем.
    mutating func send(_ message: String, from errands: [TodayBrief.Errand], day: String) {
        let gone = errands.filter { taken.contains($0.id) && Self.isLeft($0.text, in: message) }.map(\.id)
        taken = []
        guard !gone.isEmpty else { return }
        if self.day != day { (self.day, sent) = (day, []) }
        sent.formUnion(gone)
    }

    static func adding(_ text: String, to field: String) -> String {
        guard !field.contains(text) else { return field }
        let own = field.trimmingCharacters(in: .whitespacesAndNewlines)
        return own.isEmpty ? text : own + "\n" + text
    }

    /// Текст поправили — он ещё в поле. Осталось меньше половины слов — его стёрли.
    static func isLeft(_ text: String, in field: String) -> Bool {
        let wanted = words(text)
        guard !wanted.isEmpty else { return field.contains(text) }
        return wanted.intersection(words(field)).count * 2 >= wanted.count
    }

    private static func words(_ text: String) -> Set<String> {
        Set(text.lowercased().split { !$0.isLetter && !$0.isNumber }.filter { $0.count > 2 }.map(String.init))
    }
}
