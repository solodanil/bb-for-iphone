import Foundation
import Observation

/// Сообщение, которое ещё не видно в ленте с сервера.
nonisolated struct OutgoingMessage: Hashable, Identifiable, Sendable {
    enum State: Hashable, Sendable {
        case sending
        /// Сервер принял, ждём, когда сообщение появится в ленте.
        case accepted(sequence: Int)
        case failed(String)
    }

    /// Он же ключ идемпотентности: по нему сервер узнаёт повтор.
    let id: String
    let threadId: String
    let text: String
    var attachments: [Attachment] = []
    /// Поправка к отклонённому действию: агент должен увидеть её сразу, а не после хода.
    var steers = false
    /// Модель и прочее, если их поменяли перед отправкой.
    var pick: ModelPick?
    /// Что было в ленте при отправке: такое же сообщение позже этой точки и есть наше.
    let afterSequence: Int
    let createdAt: Date
    var firstAttemptAt: Date?
    var state = State.sending

    init(id: String = UUID().uuidString, threadId: String, text: String, attachments: [Attachment] = [], steers: Bool = false,
         pick: ModelPick? = nil, afterSequence: Int, createdAt: Date = .now) {
        self.id = id
        self.threadId = threadId
        self.text = text
        self.attachments = attachments
        self.steers = steers
        self.pick = pick
        self.afterSequence = afterSequence
        self.createdAt = createdAt
    }

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let thread = raw["threadId"]?.string, let text = raw["text"]?.string,
              let sequence = raw["afterSequence"]?.int, let created = raw["createdAt"]?.date else { return nil }
        self.init(id: id, threadId: thread, text: text, attachments: (raw["attachments"]?.array ?? []).compactMap(Attachment.init),
                  steers: raw["steers"]?.bool ?? false, pick: raw["pick"].flatMap(ModelPick.init), afterSequence: sequence, createdAt: created)
        firstAttemptAt = raw["firstAttemptAt"]?.date
        if let sequence = raw["accepted"]?.int { state = .accepted(sequence: sequence) }
        if let reason = raw["failed"]?.string { state = .failed(reason) }
    }

    var json: JSONValue {
        var object: [String: JSONValue] = ["id": .string(id), "threadId": .string(threadId), "text": .string(text), "steers": .bool(steers),
                                           "attachments": .array(attachments.map(\.json)), "afterSequence": .int(afterSequence), "createdAt": Self.milliseconds(createdAt)]
        if let pick { object["pick"] = .object(pick.fields) }
        if let firstAttemptAt { object["firstAttemptAt"] = Self.milliseconds(firstAttemptAt) }
        switch state {
        case .sending: break
        case .accepted(let sequence): object["accepted"] = .int(sequence)
        case .failed(let reason): object["failed"] = .string(reason)
        }
        return .object(object)
    }

    private static func milliseconds(_ date: Date) -> JSONValue { .int(Int(date.timeIntervalSince1970 * 1000)) }
}

nonisolated enum SendResult: Hashable, Sendable {
    case sent(sequence: Int?)
    case queued
}

/// Исходящие сообщения. Каждое сначала ложится на диск, потом уходит; при обрыве повторяется само.
/// Повтор не задваивает сообщение: минуту сервер узнаёт его по ключу, а позже мы сверяемся с лентой.
@Observable
final class Outbox {
    struct Source {
        /// Загружает файл к сообщению и возвращает его адрес на сервере.
        var upload: (Attachment, OutgoingMessage) async throws -> JSONValue
        var send: (OutgoingMessage) async throws -> SendResult
        /// Есть ли сообщение уже в ленте или в очереди на сервере.
        var isDelivered: (OutgoingMessage) async throws -> Bool
        var save: ([OutgoingMessage]) async -> Void
        var queueChanged: (String) -> Void
    }

    /// Сервер помнит ключ 60 секунд, берём с запасом.
    static let replayWindow: TimeInterval = 50

    private(set) var messages: [OutgoingMessage] = []
    @ObservationIgnored private let source: Source
    @ObservationIgnored private let retryDelay: (Int) -> Duration
    @ObservationIgnored private var pumps: [String: Task<Void, Never>] = [:]
    /// Треды, где отправка ждёт связи.
    private(set) var sleeping: Set<String> = []

    init(source: Source, retryDelay: @escaping (Int) -> Duration = { .seconds(min(15, 1 << min($0, 4))) }) {
        self.source = source
        self.retryDelay = retryDelay
    }

    func messages(in thread: String) -> [OutgoingMessage] { messages.filter { $0.threadId == thread } }

    func restore(_ saved: [OutgoingMessage]) {
        let known = Set(messages.map(\.id))
        messages = saved.filter { !known.contains($0.id) } + messages
        for thread in Set(messages.map(\.threadId)) { pump(thread) }
    }

    func send(_ text: String, attachments: [Attachment] = [], steers: Bool = false, pick: ModelPick? = nil, to thread: String, afterSequence: Int) {
        messages.append(OutgoingMessage(threadId: thread, text: text, attachments: attachments, steers: steers, pick: pick, afterSequence: afterSequence))
        pump(thread)
    }

    func retry(_ id: String) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].state = .sending
        pump(messages[index].threadId)
    }

    func discard(_ id: String) {
        remove { $0.id == id }
        persist()
    }

    /// Вместе с сообщением уходят и его файлы на диске.
    private func remove(_ isGone: (OutgoingMessage) -> Bool) {
        let gone = messages.filter(isGone)
        guard !gone.isEmpty else { return }
        messages.removeAll(where: isGone)
        AttachmentFiles.remove(gone.flatMap(\.attachments))
    }

    /// Связь вернулась: не досиживаем паузу.
    func wake() {
        for thread in sleeping {
            pumps[thread]?.cancel()
            pumps[thread] = nil
        }
        sleeping = []
        for thread in Set(messages.map(\.threadId)) { pump(thread) }
    }

    func stop() {
        AttachmentFiles.remove(messages.flatMap(\.attachments))
        pumps.values.forEach { $0.cancel() }
        pumps = [:]
        sleeping = []
        messages = []
    }

    /// Лента дошла до отправленных сообщений: теперь их показывает она.
    func timelineReached(_ sequence: Int, thread: String) {
        let count = messages.count
        remove { message in
            guard message.threadId == thread, case .accepted(let accepted) = message.state else { return false }
            return accepted <= sequence
        }
        if messages.count != count { persist() }
    }

    private func pump(_ thread: String) {
        guard pumps[thread] == nil, next(thread) != nil else { return }
        pumps[thread] = Task { [weak self] in await self?.run(thread) }
    }

    private func next(_ thread: String) -> OutgoingMessage? { messages.first { $0.threadId == thread && $0.state == .sending } }

    private func run(_ thread: String) async {
        var failures = 0
        while let message = next(thread) {
            do {
                await source.save(messages)
                guard !Task.isCancelled else { return }
                for (index, attachment) in message.attachments.enumerated() where attachment.uploaded == nil {
                    let uploaded = try await source.upload(attachment, message)
                    // Пока файл грузился, сообщение могли удалить.
                    guard !Task.isCancelled else { return }
                    update(message.id) { $0.attachments[index].uploaded = uploaded }
                }
                guard let ready = messages.first(where: { $0.id == message.id }) else { continue }
                if let first = ready.firstAttemptAt, Date.now.timeIntervalSince(first) > Self.replayWindow {
                    if try await source.isDelivered(ready) {
                        discard(message.id)
                        source.queueChanged(thread)
                        continue
                    }
                    update(message.id) { $0.firstAttemptAt = .now }
                } else if ready.firstAttemptAt == nil {
                    update(message.id) { $0.firstAttemptAt = .now }
                }
                await source.save(messages)
                guard !Task.isCancelled else { return }
                switch try await source.send(ready) {
                case .sent(let sequence?): update(message.id) { $0.state = .accepted(sequence: sequence) }
                case .sent(nil): remove { $0.id == message.id }
                case .queued:
                    remove { $0.id == message.id }
                    source.queueChanged(thread)
                }
                persist()
                failures = 0
            } catch is CancellationError {
                return
            } catch let error as APIError where !error.isTransient {
                update(message.id) { $0.state = .failed(error.message) }
                persist()
            } catch {
                sleeping.insert(thread)
                try? await Task.sleep(for: retryDelay(failures))
                guard !Task.isCancelled else { return }
                sleeping.remove(thread)
                failures += 1
            }
        }
        pumps[thread] = nil
    }

    private func update(_ id: String, _ change: (inout OutgoingMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }

    private func persist() {
        let messages = messages
        Task { await source.save(messages) }
    }
}
