/// Правки, которые человек уже видит, а сервер ещё нет. Лежат поверх каждого ответа, пока не придёт запрошенный после сохранения:
/// старый список, который ещё ехал, их не откатывает.
nonisolated struct PendingEdits<Item: Identifiable, Edit> where Item.ID == String {
    private struct Entry {
        let number: Int
        let item: String
        let edit: Edit
        var isSaved = false
    }

    private var entries: [Entry] = []
    /// Как правленое выглядит на сервере.
    private var known: [String: Item] = [:]
    private var last = 0
    private let apply: (Item, Edit) -> Item

    init(apply: @escaping (Item, Edit) -> Item) { self.apply = apply }

    /// Сохранённые к этой минуте: ответ на запрос, который уходит сейчас, о них знает.
    var saved: Set<Int> { Set(entries.filter { $0.isSaved }.map(\.number)) }

    /// `item` — каким его видно сейчас. Возвращает номер правки.
    mutating func begin(_ edit: Edit, on item: Item) -> Int {
        last += 1
        if known[item.id] == nil { known[item.id] = item }
        entries.append(Entry(number: last, item: item.id, edit: edit))
        return last
    }

    mutating func save(_ number: Int) {
        if let index = entries.firstIndex(where: { $0.number == number }) { entries[index].isSaved = true }
    }

    mutating func forget(_ numbers: Set<Int>) {
        entries.removeAll { numbers.contains($0.number) }
        let left = Set(entries.map(\.item))
        known = known.filter { left.contains($0.key) }
    }

    /// Сервер отказал. Возвращает то, что показать вместо правки: остальные при этом в силе.
    mutating func cancel(_ number: Int) -> Item? {
        guard let entry = entries.first(where: { $0.number == number }), let server = known[entry.item] else { return nil }
        forget([number])
        return shown(server)
    }

    /// Пришло с сервера.
    mutating func learn(_ items: [Item]) {
        guard !known.isEmpty else { return }
        for item in items where known[item.id] != nil { known[item.id] = item }
    }

    /// `known` — номера правок, о которых этот ответ уже знает.
    func shown(_ item: Item, knowing known: Set<Int> = []) -> Item {
        entries.reduce(item) { $1.item == item.id && !known.contains($1.number) ? apply($0, $1.edit) : $0 }
    }
}
