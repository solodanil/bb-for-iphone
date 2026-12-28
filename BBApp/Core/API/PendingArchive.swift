/// Треды, которые уже смахнули, а сервер их ещё не убрал. Список, запрошенный до ответа сервера, не должен вернуть их на экран.
nonisolated struct PendingArchive: Sendable {
    /// true — сервер подтвердил, осталось дождаться списка, запрошенного после этого.
    private var isConfirmed: [String: Bool] = [:]

    var confirmed: Set<String> { Set(isConfirmed.filter(\.value).keys) }

    mutating func begin(_ ids: Set<String>) { for id in ids { isConfirmed[id] = false } }
    mutating func confirm(_ ids: Set<String>) { for id in ids where isConfirmed[id] != nil { isConfirmed[id] = true } }
    mutating func forget(_ ids: Set<String>) { for id in ids { isConfirmed[id] = nil } }
    func hides(_ id: String) -> Bool { isConfirmed[id] != nil }

    /// Сервер архивирует тред вместе с дочерними.
    static func family(of id: String, in threads: [ThreadSummary]) -> Set<String> {
        let children = Dictionary(grouping: threads.filter { $0.parentId != nil }, by: { $0.parentId! })
        var family: Set<String> = [], queue = [id]
        while let next = queue.popLast() {
            if family.insert(next).inserted { queue += (children[next] ?? []).map(\.id) }
        }
        return family
    }
}
