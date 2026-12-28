import Foundation
import Observation

nonisolated enum TimelineTarget {
    static let segmentLimit = 8

    static func json(thread id: String) -> JSONValue {
        ["kind": "thread-timeline", "threadId": .string(id), "segmentLimit": .int(segmentLimit), "deferContent": true]
    }

    /// Ключ, под которым сервер ждёт тег в `timelineTags`.
    static func key(thread id: String) -> String { "thread-timeline:\(id):\(segmentLimit):deferred" }
}

nonisolated enum RealtimeEvent: Hashable, Sendable {
    /// nil означает «перечитай ленту сам».
    case timeline(thread: String, payload: JSONValue?)
    case threadsChanged
    case projectsChanged
    case plugin(id: String, channel: String, payload: JSONValue)
}

nonisolated protocol RealtimeSocket: Sendable {
    func send(_ text: String) async throws
    func receive() async throws -> Data
    func close()
}

nonisolated struct URLSessionSocket: RealtimeSocket {
    let task: URLSessionWebSocketTask

    init(request: URLRequest, session: URLSession = .bbConnect) {
        task = session.webSocketTask(with: request)
        // По умолчанию предел 1 МБ, а окно ленты с диффами бывает больше.
        task.maximumMessageSize = 64 * 1024 * 1024
        task.resume()
    }

    func send(_ text: String) async throws { try await task.send(.string(text)) }

    func receive() async throws -> Data {
        switch try await task.receive() {
        case .string(let text): Data(text.utf8)
        case .data(let data): data
        @unknown default: Data()
        }
    }

    func close() { task.cancel(with: .goingAway, reason: nil) }
}

/// Одно соединение `/ws` на приложение: подписки, пинг, переподключение с нарастающей паузой.
@Observable
final class RealtimeClient {
    struct Timing {
        var ping: Duration = .seconds(25)
        var pong: Duration = .seconds(5)
        /// После возврата в приложение мёртвый сокет надо заметить быстро.
        var resumePong: Duration = .milliseconds(1500)
        var firstRetry: Duration = .milliseconds(400)
        var maxRetry: Duration = .seconds(30)
    }

    private(set) var isConnected = false
    @ObservationIgnored var onEvent: (RealtimeEvent) -> Void = { _ in }
    /// Соединение поднялось: события могли пройти мимо, список пора перечитать.
    @ObservationIgnored var onConnect: () -> Void = {}
    /// Шлюз не пустил или сети нет. Рукопожатие не говорит почему, это выяснит обычный запрос.
    @ObservationIgnored var onConnectFailure: () -> Void = {}

    @ObservationIgnored private let connect: () async throws -> RealtimeSocket
    @ObservationIgnored private let timing: Timing
    @ObservationIgnored private var socket: RealtimeSocket?
    @ObservationIgnored private var loop: Task<Void, Never>?
    @ObservationIgnored private var heartbeat: Task<Void, Never>?
    @ObservationIgnored private var pongDeadline: Task<Void, Never>?
    @ObservationIgnored private var retrySleep: Task<Void, Never>?
    /// Тред и тег окна, которое у нас уже есть.
    @ObservationIgnored private var timelines: [String: String?] = [:]

    init(timing: Timing = Timing(), connect: @escaping () async throws -> RealtimeSocket) {
        self.timing = timing
        self.connect = connect
    }

    func start() {
        guard loop == nil else { return }
        loop = Task { [weak self] in await self?.run() }
    }

    func stop() {
        loop?.cancel()
        loop = nil
        retrySleep?.cancel()
        disconnect()
    }

    /// Вернулись в приложение: проверяем сокет или сразу пробуем поднять новый.
    func resume() {
        start()
        if socket != nil, isConnected {
            send(["type": "visibility", "visible": true])
            ping(deadline: timing.resumePong)
        } else {
            retrySleep?.cancel()
        }
    }

    /// В фоне сервер не должен слать ленту: iOS всё равно остановит приложение.
    func suspend() { send(["type": "visibility", "visible": false]) }

    /// С тегом сервер сразу пришлёт то, что изменилось; без тега ждёт, пока мы загрузим окно.
    func watchTimeline(thread id: String, tag: String?) {
        timelines[id] = .some(tag)
        send(subscription(to: [TimelineTarget.json(thread: id)], threads: [id]))
    }

    func unwatchTimeline(thread id: String) {
        guard timelines.removeValue(forKey: id) != nil else { return }
        send(["type": "unsubscribe", "target": TimelineTarget.json(thread: id)])
    }

    /// Окно продвинулось: после обрыва продолжим с этого тега.
    func noteTimelineTag(thread id: String, tag: String) {
        if timelines[id] != nil { timelines[id] = .some(tag) }
    }

    private func run() async {
        var delay = timing.firstRetry
        while !Task.isCancelled {
            do {
                let socket = try await connect()
                guard !Task.isCancelled else { return socket.close() }
                self.socket = socket
                let sent = timelines
                let ids = sent.keys.sorted()
                let targets: [JSONValue] = [["kind": "thread-list"], ["kind": "project-list"]] + ids.map(TimelineTarget.json(thread:))
                // Отправка завершается только после рукопожатия, поэтому она же проверяет соединение.
                try await socket.send(Self.text(subscription(to: targets, threads: ids)))
                guard !Task.isCancelled else { return }
                isConnected = true
                delay = timing.firstRetry
                // Тред могли открыть, пока шло рукопожатие: тогда подписка ушла без него.
                let late = timelines.filter { sent[$0.key] != $0.value }.keys.sorted()
                if !late.isEmpty { send(subscription(to: late.map(TimelineTarget.json(thread:)), threads: late)) }
                startHeartbeat()
                onConnect()
                while !Task.isCancelled {
                    let data = try await socket.receive()
                    guard !Task.isCancelled else { return }
                    await handle(data)
                }
            } catch {
                // Причина не важна: и обрыв, и отказ шлюза лечатся новой попыткой с новой сессией.
            }
            guard !Task.isCancelled else { return }
            if !isConnected { onConnectFailure() }
            disconnect()
            let pause = delay
            let sleep = Task { _ = try? await Task.sleep(for: pause) }
            retrySleep = sleep
            await sleep.value
            delay = min(delay * 2, timing.maxRetry)
        }
    }

    private func handle(_ data: Data) async {
        guard let message = await Self.parse(data) else {
            // Повреждённое сообщение могло быть дельтой: надёжнее перечитать открытые ленты.
            for id in timelines.keys { onEvent(.timeline(thread: id, payload: nil)) }
            return
        }
        switch message["type"]?.string {
        case "pong":
            pongDeadline?.cancel()
            pongDeadline = nil
        case "thread-timeline":
            guard let id = message["target"]?["threadId"]?.string, timelines[id] != nil else { return }
            onEvent(.timeline(thread: id, payload: message["timeline"]))
        case "changed":
            switch message["entity"]?.string {
            case "thread": onEvent(.threadsChanged)
            case "project": onEvent(.projectsChanged)
            default: break
            }
        case "plugin-signal":
            guard let id = message["pluginId"]?.string, let channel = message["channel"]?.string else { return }
            onEvent(.plugin(id: id, channel: channel, payload: message["payload"] ?? .null))
        default:
            break
        }
    }

    private func subscription(to targets: [JSONValue], threads ids: [String]) -> JSONValue {
        let tags = ids.map { id in (TimelineTarget.key(thread: id), (timelines[id] ?? nil).map(JSONValue.string) ?? .null) }
        return ["type": "subscribe", "targets": .array(targets),
                "timelineTags": .object(Dictionary(tags, uniquingKeysWith: { $1 }))]
    }

    private func startHeartbeat() {
        heartbeat?.cancel()
        heartbeat = Task { [weak self, timing] in
            while !Task.isCancelled {
                try? await Task.sleep(for: timing.ping)
                guard !Task.isCancelled else { return }
                self?.ping(deadline: timing.pong)
            }
        }
    }

    private func ping(deadline: Duration) {
        guard let socket, isConnected else { return }
        send(["type": "ping"])
        pongDeadline?.cancel()
        pongDeadline = Task {
            try? await Task.sleep(for: deadline)
            guard !Task.isCancelled else { return }
            // Закрытие уронит receive(), и цикл переподключится.
            socket.close()
        }
    }

    private func disconnect() {
        heartbeat?.cancel()
        pongDeadline?.cancel()
        pongDeadline = nil
        socket?.close()
        socket = nil
        isConnected = false
    }

    private func send(_ message: JSONValue) {
        guard let socket, isConnected, let text = try? Self.text(message) else { return }
        Task { try? await socket.send(text) }
    }

    private static func text(_ message: JSONValue) throws -> String { String(decoding: try message.data(), as: UTF8.self) }
    @concurrent private nonisolated static func parse(_ data: Data) async -> JSONValue? { try? JSONValue(data: data) }
}
