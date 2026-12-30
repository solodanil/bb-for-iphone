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
    /// Агент занят, и сервер поставит сообщение в очередь: его место сразу над полем ввода, а не в ленте.
    var expectsQueue = false
    /// Модель и прочее, если их поменяли перед отправкой.
    var pick: ModelPick?
    /// Что было в ленте при отправке: такое же сообщение позже этой точки и есть наше.
    var afterSequence: Int
    let createdAt: Date
    var firstAttemptAt: Date?
    var state = State.sending

    init(id: String = UUID().uuidString, threadId: String, text: String, attachments: [Attachment] = [], steers: Bool = false,
         expectsQueue: Bool = false, pick: ModelPick? = nil, afterSequence: Int, createdAt: Date = .now) {
        self.id = id
        self.threadId = threadId
        self.text = text
        self.attachments = attachments
        self.steers = steers
        self.expectsQueue = expectsQueue
        self.pick = pick
        self.afterSequence = afterSequence
        self.createdAt = createdAt
    }

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let thread = raw["threadId"]?.string, let text = raw["text"]?.string,
              let sequence = raw["afterSequence"]?.int, let created = raw["createdAt"]?.date else { return nil }
        self.init(id: id, threadId: thread, text: text, attachments: (raw["attachments"]?.array ?? []).compactMap(Attachment.init),
                  steers: raw["steers"]?.bool ?? false,
                  expectsQueue: raw["expectsQueue"]?.bool ?? false, pick: raw["pick"].flatMap(ModelPick.init), afterSequence: sequence, createdAt: created)
        firstAttemptAt = raw["firstAttemptAt"]?.date
        if let sequence = raw["accepted"]?.int { state = .accepted(sequence: sequence) }
        if let reason = raw["failed"]?.string { state = .failed(reason) }
    }

    var json: JSONValue {
        var object: [String: JSONValue] = ["id": .string(id), "threadId": .string(threadId), "text": .string(text), "steers": .bool(steers), "expectsQueue": .bool(expectsQueue),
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

    /// Сообщение уже стоит в ленте с сервера, и рисовать его второй раз не нужно.
    /// Лента приходит по сокету и часто обгоняет ответ на отправку: номера ещё нет, узнаём своё по тексту.
    func isShown(in rows: [TimelineRow], upTo sequence: Int) -> Bool {
        switch state {
        case .failed: false
        case .accepted(let accepted): accepted <= sequence
        case .sending:
            firstAttemptAt != nil && rows.contains { row in
                row.sourceSeqStart > afterSequence && row.userText == text && row.raw["initiator"]?.string != "system"
                    // Лента при отправке могла быть старой копией: такое же давнее сообщение не наше. Минута — на разницу часов.
                    && row.moment.map { $0 > createdAt.addingTimeInterval(-60) } ?? true
            }
        }
    }

    /// Ждёт над полем ввода. Принятое мимо очереди и неудавшееся показывает лента.
    var waitsInQueue: Bool { expectsQueue && state == .sending }

    /// Очередь тоже обгоняет ответ на отправку.
    func isQueued(as row: QueuedMessage) -> Bool {
        state == .sending && firstAttemptAt != nil && row.text == queueText && row.createdAt.map { $0 > createdAt.addingTimeInterval(-60) } ?? true
    }

    /// Так это сообщение подписано в очереди.
    var queueText: String { text.isEmpty ? QueuedMessage.fileOnly : text }

    private static func milliseconds(_ date: Date) -> JSONValue { .int(Int(date.timeIntervalSince1970 * 1000)) }
}

nonisolated enum SendResult: Hashable, Sendable {
    case sent(sequence: Int?)
    /// Вместе со строкой очереди, в которую превратилось сообщение.
    case queued(QueuedMessage?)
}

/// Строка над полем ввода. Имя не меняется, когда сервер принимает сообщение, поэтому строка стоит на месте.
nonisolated struct QueueRow: Hashable, Identifiable, Sendable {
    let id: String
    let message: QueuedMessage
    /// Отправка подтверждена: строку можно менять, убирать и отправлять сейчас.
    let isReady: Bool
    var isOffline = false

    var note: String? { isOffline ? "Уйдёт, когда появится связь" : message.note() }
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
        /// Очередь треда изменилась; если известна новая строка, она приходит вместе с этим.
        var queueChanged: (String, QueuedMessage?) -> Void
        /// Просит у системы время в фоне и возвращает, чем его закончить. Если время отнимут раньше, запрос повторится сам.
        var stayAwake: () -> () -> Void = { return {} }
    }

    /// Сервер помнит ключ 60 секунд, берём с запасом.
    static let replayWindow: TimeInterval = 50

    private(set) var messages: [OutgoingMessage] = []
    @ObservationIgnored private let source: Source
    @ObservationIgnored private let retryDelay: (Int) -> Duration
    @ObservationIgnored private var pumps: [String: Task<Void, Never>] = [:]
    /// Докуда дошла лента каждого треда: ответ на отправку может прийти позже неё.
    @ObservationIgnored private var reached: [String: Int] = [:]
    /// Какой строкой очереди стало сообщение: ключ — имя на сервере, значение — наше.
    @ObservationIgnored private var queuedAs: [String: String] = [:]
    /// Треды, где отправка ждёт связи.
    private(set) var sleeping: Set<String> = []
    /// Пока прежняя очередь не прочитана с диска, ничего не пишем и не отправляем: новое затёрло бы её или обогнало.
    @ObservationIgnored private var isRestored: Bool
    @ObservationIgnored private let waitsForRestore: Bool
    @ObservationIgnored private var saving: Task<Void, Never>?

    init(source: Source, waitsForRestore: Bool = false, retryDelay: @escaping (Int) -> Duration = { .seconds(min(15, 1 << min($0, 4))) }) {
        self.source = source
        self.waitsForRestore = waitsForRestore
        isRestored = !waitsForRestore
        self.retryDelay = retryDelay
    }

    func messages(in thread: String) -> [OutgoingMessage] { messages.filter { $0.threadId == thread } }

    /// Строка очереди, в которую сообщение уже превратилось, хотя ответа на отправку ещё нет.
    func isQueued(_ message: OutgoingMessage, in queue: [QueuedMessage]) -> Bool {
        queue.contains { queuedAs[$0.id] == nil && message.isQueued(as: $0) }
    }

    /// Очередь с сервера и то, что в неё только едет.
    func queueRows(_ queue: [QueuedMessage], with outgoing: [OutgoingMessage]) -> [QueueRow] {
        var rows = queue.map { QueueRow(id: queuedAs[$0.id] ?? $0.id, message: $0, isReady: true) }
        for message in outgoing {
            if let index = rows.firstIndex(where: { queuedAs[$0.message.id] == nil && message.isQueued(as: $0.message) }) {
                rows[index] = QueueRow(id: message.id, message: rows[index].message, isReady: false)
            } else if message.waitsInQueue {
                rows.append(QueueRow(id: message.id, message: QueuedMessage(message), isReady: false, isOffline: sleeping.contains(message.threadId)))
            }
        }
        return rows
    }

    func restore(_ saved: [OutgoingMessage]) {
        let known = Set(messages.map(\.id))
        messages = saved.filter { !known.contains($0.id) } + messages
        isRestored = true
        persist()
        for thread in Set(messages.map(\.threadId)) { pump(thread) }
    }

    /// Возвращает запись на диск: пока она не закончилась, набранное ещё нельзя забывать.
    @discardableResult
    func send(_ text: String, attachments: [Attachment] = [], steers: Bool = false, expectsQueue: Bool = false, pick: ModelPick? = nil,
              to thread: String, afterSequence: Int) -> Task<Void, Never> {
        messages.append(OutgoingMessage(threadId: thread, text: text, attachments: attachments, steers: steers, expectsQueue: expectsQueue, pick: pick, afterSequence: afterSequence))
        // Насос может быть занят предыдущим сообщением или ждать связи, а черновик уже стёрт.
        let saving = persist()
        pump(thread)
        return saving
    }

    func retry(_ id: String) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        messages[index].state = .sending
        // Повторяют из ленты: там сообщение и остаётся.
        messages[index].expectsQueue = false
        persist()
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
        reached = [:]
        queuedAs = [:]
        messages = []
        isRestored = !waitsForRestore
    }

    /// Лента дошла до отправленных сообщений: теперь их показывает она.
    func timelineReached(_ sequence: Int, thread: String) {
        reached[thread] = sequence
        let count = messages.count
        remove { message in
            guard message.threadId == thread, case .accepted(let accepted) = message.state else { return false }
            return accepted <= sequence
        }
        if messages.count != count { persist() }
    }

    private func pump(_ thread: String) {
        guard isRestored, pumps[thread] == nil, next(thread) != nil else { return }
        pumps[thread] = Task { [weak self] in await self?.run(thread) }
    }

    private func next(_ thread: String) -> OutgoingMessage? { messages.first { $0.threadId == thread && $0.state == .sending } }

    private func run(_ thread: String) async {
        var failures = 0
        var finish = source.stayAwake()
        defer { finish() }
        while let message = next(thread) {
            do {
                await persist().value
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
                        source.queueChanged(thread, nil)
                        continue
                    }
                    update(message.id) { $0.firstAttemptAt = .now }
                } else if ready.firstAttemptAt == nil {
                    update(message.id) { $0.firstAttemptAt = .now }
                }
                await persist().value
                guard !Task.isCancelled else { return }
                switch try await source.send(ready) {
                case .sent(let sequence?): accept(message, at: sequence)
                case .sent(nil): remove { $0.id == message.id }
                case .queued(let row):
                    if let row { queuedAs[row.id] = message.id }
                    // Сначала строка с сервера, потом убираем свою: между ними нет пустого кадра.
                    source.queueChanged(thread, row)
                    remove { $0.id == message.id }
                }
                persist()
                failures = 0
            } catch let error as APIError where !error.isTransient {
                update(message.id) { $0.state = .failed(error.message) }
                persist()
            } catch {
                // Отменили сам насос: на его месте уже новый. Отменённый запрос, например при продлении сессии, — обычный обрыв.
                guard !Task.isCancelled else { return }
                sleeping.insert(thread)
                finish()
                try? await Task.sleep(for: retryDelay(failures))
                guard !Task.isCancelled else { return }
                sleeping.remove(thread)
                finish = source.stayAwake()
                failures += 1
            }
        }
        pumps[thread] = nil
    }

    private func accept(_ message: OutgoingMessage, at sequence: Int) {
        // Следующие уйдут позже этого: такой же текст до этой точки не их.
        for index in messages.indices where messages[index].threadId == message.threadId && messages[index].firstAttemptAt == nil {
            messages[index].afterSequence = max(messages[index].afterSequence, sequence)
        }
        if let reached = reached[message.threadId], sequence <= reached {
            remove { $0.id == message.id }
        } else {
            update(message.id) { $0.state = .accepted(sequence: sequence) }
        }
    }

    private func update(_ id: String, _ change: (inout OutgoingMessage) -> Void) {
        guard let index = messages.firstIndex(where: { $0.id == id }) else { return }
        change(&messages[index])
    }

    /// Записи идут по одной и берут свежую очередь: старая копия не ляжет поверх новой.
    @discardableResult
    private func persist() -> Task<Void, Never> {
        let previous = saving
        let next = Task {
            await previous?.value
            guard isRestored else { return }
            await source.save(messages)
        }
        saving = next
        return next
    }
}
