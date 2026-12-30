import Foundation

/// Ход, который оборвался с ошибкой, например из-за лимита. Сервер отдаёт его только вместе с самим тредом, в списке его нет.
nonisolated struct FailedTurn: Hashable, Sendable {
    let id: String
    /// Агент успел получить сообщение: ход продолжится. Иначе сообщение уйдёт заново.
    let isAccepted: Bool
    /// Повтор уже ждёт своего времени.
    let isQueued: Bool

    init?(_ raw: JSONValue?) {
        guard let raw, let id = raw["turnRequestId"]?.string else { return nil }
        self.id = id
        isAccepted = raw["inputAccepted"]?.bool == true
        isQueued = raw["retryQueued"]?.bool == true
    }

    var action: String { isAccepted ? "Продолжить" : "Отправить ещё раз" }
}

nonisolated struct ThreadSummary: Hashable, Identifiable, Sendable {
    enum Activity: Hashable, Sendable { case idle, working, waiting, failed }
    /// О чём сабтред сообщает родителю: обо всём, только если застрял, ни о чём.
    enum ParentNotifications: String, CaseIterable, Sendable { case auto, stuck, off }

    let raw: JSONValue
    let id: String
    let title: String
    let projectId: String?
    let parentId: String?
    let providerId: String?
    let activity: Activity
    let isUnread: Bool
    let isPinned: Bool
    let isHidden: Bool
    let pinSortKey: String
    let createdAt: Date
    let updatedAt: Date

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string else { return nil }
        self.raw = raw
        self.id = id
        let name = raw["title"]?.string ?? raw["titleFallback"]?.string ?? ""
        title = name.isEmpty ? "Без названия" : name
        projectId = raw["projectId"]?.string
        parentId = raw["parentThreadId"]?.string
        providerId = raw["providerId"]?.string
        isPinned = raw["pinnedAt"] != nil
        isHidden = raw["visibility"]?.string == "hidden"
        pinSortKey = raw["pinSortKey"]?.string ?? ""
        createdAt = raw["createdAt"]?.date ?? .distantPast
        updatedAt = raw["latestAttentionAt"]?.date ?? raw["updatedAt"]?.date ?? .distantPast

        let status = raw["runtime"]?["displayStatus"]?.string ?? raw["status"]?.string ?? "idle"
        if raw["hasPendingInteraction"]?.bool == true {
            activity = .waiting
        } else {
            activity = switch status {
            case "active", "starting", "pending", "provisioning", "stopping", "waiting-for-host": .working
            case "error": .failed
            default: .idle
            }
        }
        isUnread = if let attention = raw["latestAttentionAt"]?.date {
            attention > (raw["lastReadAt"]?.date ?? .distantPast)
        } else { false }
    }

    /// Когда в треде последний раз что-то поменялось. `updatedAt` говорит только о том, на что стоит посмотреть.
    var changedAt: Date { raw["updatedAt"]?.date ?? updatedAt }

    /// `nil` — сервер прислал значение, которого мы не знаем.
    var parentNotifications: ParentNotifications? { raw["parentNotifications"]?.string.flatMap(ParentNotifications.init) }

    /// Как «Copy link» на вебе: сервер сам откроет тред в его проекте.
    func link(on server: URL) -> URL { server.appending(path: "threads/\(id)") }

    /// Новый список, в котором неизменившиеся треды остались прежними: сравнить их потом почти ничего не стоит.
    /// `nil`, если не изменилось ничего.
    @concurrent static func changes(in next: [ThreadSummary], since known: [ThreadSummary]) async -> [ThreadSummary]? {
        let old = Dictionary(known.map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        var isChanged = next.map(\.id) != known.map(\.id)
        let merged = next.map { thread in
            if let same = old[thread.id], same == thread { return same }
            isChanged = true
            return thread
        }
        return isChanged ? merged : nil
    }

    /// Меняет поля сразу, не дожидаясь, пока сервер пришлёт новый список.
    func with(_ fields: [String: JSONValue]) -> ThreadSummary {
        guard let object = raw.object else { return self }
        return ThreadSummary(.object(object.merging(fields) { $1 })) ?? self
    }
}
