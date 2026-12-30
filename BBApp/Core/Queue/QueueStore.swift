import Foundation
import Observation

/// Очередь открытого треда: сообщения, которые ждут, пока агент их возьмёт.
@Observable
final class QueueStore {
    struct Source {
        var load: (String) async throws -> [QueuedMessage]
        var send: (QueuedMessage) async throws -> Void
        var delete: (QueuedMessage) async throws -> Void
        var report: (String) -> Void
    }

    let threadId: String
    private var loaded: [QueuedMessage] = []
    /// Уже нажатые. Пока сервер отправляет сообщение, он ещё отдаёт его в очереди: вернувшуюся строку нажали бы второй раз.
    private var leaving: Set<String> = []
    @ObservationIgnored private let source: Source
    /// Очередь перечитывают по каждому событию, и ответы приходят не по порядку: старый не должен перебить новый.
    @ObservationIgnored private var asked = 0
    @ObservationIgnored private var shown = 0
    static let pause = Duration.milliseconds(300)
    @ObservationIgnored private var pausing: Task<Void, Never>?
    @ObservationIgnored private var isStale = false

    init(threadId: String, source: Source) {
        self.threadId = threadId
        self.source = source
    }

    var messages: [QueuedMessage] { loaded.filter { !leaving.contains($0.id) } }

    /// Сервер только что поставил сообщение в очередь: показываем сразу, не дожидаясь списка.
    func add(_ message: QueuedMessage) {
        // Списки, которые спросили раньше, про него могут не знать.
        shown = asked
        if !loaded.contains(where: { $0.id == message.id }) { loaded.append(message) }
    }

    /// События идут пачками: первое перечитывает очередь сразу, остальные вместе после паузы.
    /// Ответа пауза не ждёт, иначе зависший запрос задержал бы следующие.
    func refresh() {
        guard pausing == nil else {
            isStale = true
            return
        }
        Task { await load() }
        pausing = Task { [weak self] in
            try? await Task.sleep(for: Self.pause)
            guard let self else { return }
            pausing = nil
            if isStale {
                isStale = false
                refresh()
            }
        }
    }

    @discardableResult
    func load() async -> [QueuedMessage]? {
        asked += 1
        let number = asked
        guard let next = try? await source.load(threadId) else { return nil }
        if number > shown {
            shown = number
            if next != loaded { loaded = next }
        }
        return next
    }

    /// Ошибка ещё не значит, что сообщение не ушло: решает то, осталось ли оно в очереди.
    func sendNow(_ message: QueuedMessage) async {
        await leave(message, source.send) { error, left in
            guard let left else { return nil }
            // Причину уже показывает сама строка.
            return left.waiting == nil && !left.isSending ? error.message : nil
        }
    }

    func delete(_ message: QueuedMessage) async {
        await leave(message, source.delete) { error, left in left == nil ? "Сообщение уже ушло агенту" : error.message }
    }

    private func leave(_ message: QueuedMessage, _ action: (QueuedMessage) async throws -> Void,
                       complaint: (_ error: APIError, _ left: QueuedMessage?) -> String?) async {
        guard leaving.insert(message.id).inserted else { return }
        defer { leaving.remove(message.id) }
        do {
            try await action(message)
            // Всё, что спросили до ответа, уже устарело.
            shown = asked
            if await load() == nil { loaded.removeAll { $0.id == message.id } }
        } catch {
            let error = error as? APIError ?? .network
            guard let rest = await load() else { return source.report(error.message) }
            if let text = complaint(error, rest.first { $0.id == message.id }) { source.report(text) }
        }
    }
}
