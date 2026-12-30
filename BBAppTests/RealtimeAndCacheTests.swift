import Foundation
import Testing
@testable import BBApp

nonisolated final class FakeSocket: RealtimeSocket, @unchecked Sendable {
    private let lock = NSLock()
    private var log: [JSONValue] = []
    private let stream: AsyncStream<Data>
    private let continuation: AsyncStream<Data>.Continuation
    let answersPing: Bool

    init(answersPing: Bool = true) {
        self.answersPing = answersPing
        (stream, continuation) = AsyncStream.makeStream()
    }

    var sent: [JSONValue] { lock.withLock { log } }
    func push(_ message: JSONValue) { continuation.yield(try! message.data()) }
    func pushRaw(_ text: String) { continuation.yield(Data(text.utf8)) }

    func send(_ text: String) async throws {
        let message = try JSONValue(data: Data(text.utf8))
        lock.withLock { log.append(message) }
        if answersPing, message["type"]?.string == "ping" { push(["type": "pong"]) }
    }

    func receive() async throws -> Data {
        for await data in stream { return data }
        throw URLError(.networkConnectionLost)
    }

    func close() { continuation.finish() }
}

@MainActor
struct RealtimeTests {
    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(4)) }
        #expect(condition())
    }

    private let fast = RealtimeClient.Timing(ping: .milliseconds(30), pong: .milliseconds(30), resumePong: .milliseconds(20),
                                             firstRetry: .milliseconds(5), maxRetry: .milliseconds(20))

    @Test func resubscribesWithLastTag() async throws {
        var sockets: [FakeSocket] = []
        let client = RealtimeClient(timing: fast) {
            let socket = FakeSocket()
            sockets.append(socket)
            return socket
        }
        var events: [RealtimeEvent] = []
        client.onEvent = { events.append($0) }
        client.watchTimeline(thread: "t", tag: "a")
        client.start()
        try await until { client.isConnected }
        let key = "thread-timeline:t:8:deferred"
        #expect(sockets[0].sent.first?["timelineTags"]?[key] == "a")
        #expect(sockets[0].sent.first?["targets"]?.array?.contains(["kind": "thread-list"]) == true)

        sockets[0].push(["type": "thread-timeline", "target": ["kind": "thread-timeline", "threadId": "t"], "timeline": .null])
        sockets[0].push(["type": "из-будущего"])
        sockets[0].push(["type": "changed", "entity": "thread", "changes": ["updated"]])
        sockets[0].push(["type": "plugin-signal", "pluginId": "p", "channel": "c", "payload": ["threadId": "t"]])
        try await until { events.count == 3 }
        #expect(events == [.timeline(thread: "t", payload: nil), .threadsChanged, .plugin(id: "p", channel: "c", payload: ["threadId": "t"])])

        client.noteTimelineTag(thread: "t", tag: "b")
        sockets[0].close()
        try await until { sockets.count == 2 && client.isConnected }
        #expect(sockets[1].sent.first?["timelineTags"]?[key] == "b")
        client.stop()
        #expect(!client.isConnected)
    }

    @Test func deadSocketReconnects() async throws {
        var sockets: [FakeSocket] = []
        let client = RealtimeClient(timing: fast) {
            let socket = FakeSocket(answersPing: !sockets.isEmpty)
            sockets.append(socket)
            return socket
        }
        client.start()
        try await until { sockets.count == 2 && client.isConnected }
        try await Task.sleep(for: .milliseconds(150))
        #expect(sockets.count == 2)
        client.stop()
    }

    @Test func refusedHandshakeIsReported() async throws {
        var attempts = 0
        let client = RealtimeClient(timing: fast) {
            attempts += 1
            if attempts < 3 { throw URLError(.badServerResponse) }
            return FakeSocket()
        }
        var failures = 0
        client.onConnectFailure = { failures += 1 }
        client.start()
        try await until { client.isConnected }
        #expect(failures == 2)
        client.stop()
    }

    @Test func brokenMessageAsksForReload() async throws {
        let socket = FakeSocket()
        let client = RealtimeClient { socket }
        var events: [RealtimeEvent] = []
        client.onEvent = { events.append($0) }
        client.watchTimeline(thread: "t", tag: nil)
        client.start()
        try await until { client.isConnected }
        socket.pushRaw("{оборвано")
        try await until { events == [.timeline(thread: "t", payload: nil)] }
        client.stop()
    }
}

struct DiskCacheTests {
    private func window(_ tag: String) -> TimelineWindow {
        TimelineWindow(["rows": [["id": "r", "kind": "work", "n": .double(0.5)]], "maxSeq": 1, "tag": .string(tag)])!
    }

    @Test func roundTripAndLimit() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = DiskCache(root: root)
        #expect(await cache.timeline(thread: "thr_1") == nil)
        for index in 0..<(DiskCache.maxTimelines + 3) { await cache.save(timeline: window("t\(index)"), thread: "thr_\(index)") }
        let last = DiskCache.maxTimelines + 2
        #expect(await cache.timeline(thread: "thr_\(last)") == window("t\(last)"))
        #expect(try FileManager.default.contentsOfDirectory(atPath: root.path).count == DiskCache.maxTimelines)

        try Data("мусор".utf8).write(to: root.appending(path: "timeline-thr_\(last).json"))
        #expect(await cache.timeline(thread: "thr_\(last)") == nil)
        await cache.clear()
        #expect(!FileManager.default.fileExists(atPath: root.path))
    }

    @Test func draftsComeBackWithTheirFiles() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let source = URL.temporaryDirectory.appending(path: UUID().uuidString + ".md")
        try Data("привет".utf8).write(to: source)
        let kept = try await AttachmentFiles.addFile(source)
        defer { AttachmentFiles.remove([kept]) }
        let lost = Attachment(name: "b.md", mimeType: "text/markdown", size: 1)
        let cache = DiskCache(root: root)
        #expect(try await cache.unsent().drafts == Drafts.Saved())
        await cache.save(drafts: Drafts.Saved(texts: ["t": "текст"], files: ["t": [kept, lost], "u": [lost]]))
        await cache.save(outbox: [OutgoingMessage(threadId: "t", text: "в пути", afterSequence: 1)])
        let saved = try await cache.unsent()
        #expect(saved.drafts == Drafts.Saved(texts: ["t": "текст"], files: ["t": [kept]]), "без файла на диске вложения нет")
        #expect(saved.outbox.map(\.text) == ["в пути"])
    }

    /// Прошлая версия хранила только текст.
    @Test func oldDraftsAreStillRead() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true)
        try Data(#"{"version":2,"value":{"new":"Собери"}}"#.utf8).write(to: root.appending(path: "drafts.json"))
        #expect(try await DiskCache(root: root).unsent().drafts == Drafts.Saved(texts: ["new": "Собери"]))
    }

    @Test func unreadableIsNotEmpty() async throws {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        // Папку, как и файл на заблокированном телефоне, видно, но не прочитать.
        try FileManager.default.createDirectory(at: root.appending(path: "drafts.json"), withIntermediateDirectories: true)
        let cache = DiskCache(root: root)
        await #expect(throws: (any Error).self) { try await cache.unsent() }
    }
}

struct ChatItemTests {
    private func row(_ id: String, _ fields: [String: JSONValue]) -> TimelineRow {
        TimelineRow(.object(fields.merging(["id": .string(id)]) { $1 }))
    }

    private func user(_ id: String, _ text: String, at: Int = 0) -> TimelineRow {
        row(id, ["kind": "conversation", "role": "user", "text": .string(text), "initiator": "user", "startedAt": .int(at)])
    }

    private func reply(_ id: String, _ text: String, at: Int = 0) -> TimelineRow {
        row(id, ["kind": "conversation", "role": "assistant", "text": .string(text), "createdAt": .int(at)])
    }

    @Test func activeTurnShowsWorkAndLiveStep() {
        let feed = ChatFeed(rows: [
            user("1", "Привет", at: 5000),
            row("2", ["kind": "work", "workKind": "command", "status": "completed", "command": "ls"]),
            row("3", ["kind": "system", "systemKind": "operation", "operationKind": "reasoning", "title": "Думал"]),
            row("4", ["kind": "work", "workKind": "file-read", "status": "completed", "path": "/a/b.swift"]),
            row("5", ["kind": "work", "workKind": "file-read", "status": "completed", "path": "/a/b.swift"]),
            reply("7", "Смотрю дальше"),
            row("8", ["kind": "work", "workKind": "command", "status": "pending", "command": "make\nall", "description": "Собирает"])
        ], isWorking: true)
        #expect(feed.items.count == 3)
        guard case .work(let summary, let steps) = feed.items[1].content else { Issue.record("нет работы"); return }
        #expect(summary == "Выполнил команду, прочитал файл")
        #expect(steps.map(\.title) == ["ls", "Прочитал b.swift", "Прочитал b.swift"])
        #expect(feed.live == .init(title: "Собирает", startedAt: Date(timeIntervalSince1970: 5)))
    }

    @Test func feedKnowsThatTheAgentWasStopped() {
        let stop = row("3", ["kind": "system", "systemKind": "operation", "operationKind": "thread-interrupted", "title": "Stopped manually"])
        func isStopped(_ rows: [TimelineRow]) -> Bool { ChatFeed(rows: rows, isWorking: false).isStopped }
        #expect(!isStopped([user("1", "Собери"), reply("2", "Начинаю")]))
        #expect(isStopped([user("1", "Собери"), reply("2", "Начинаю"), stop]))
        #expect(!isStopped([user("1", "Собери"), stop, user("4", "Продолжай")]))
        #expect(!isStopped([user("1", "Собери"), stop, reply("4", "Готово")]))
    }

    @Test func messageFromLinkHasPlace() {
        func message(_ id: String, _ role: String, _ seq: Int, initiator: String = "user") -> JSONValue {
            ["id": .string(id), "kind": "conversation", "role": .string(role), "text": "т", "initiator": .string(initiator), "messageSeq": .int(seq)]
        }
        let rows = [message("1", "user", 3), ["id": "2", "kind": "turn", "sourceSeqStart": 4, "sourceSeqEnd": 9], message("3", "assistant", 10),
                    message("4", "user", 12), ["id": "5", "kind": "turn", "children": [message("6", "assistant", 14), message("7", "user", 15, initiator: "system")]]]
            .map(TimelineRow.init)
        #expect(ChatFeed.place(of: 3, in: rows) == .init(item: "1", question: "1"))
        #expect(ChatFeed.place(of: 7, in: rows) == .init(item: "2", question: "1"))
        #expect(ChatFeed.place(of: 14, in: rows) == .init(item: "6", question: "4"))
        #expect(ChatFeed.place(of: 15, in: rows) == .init(item: "7", question: "4"))
        #expect(ChatFeed.place(of: 11, in: rows) == nil)
    }

    private func system(_ id: String, _ kind: String, _ subject: JSONValue) -> TimelineRow {
        row(id, ["kind": "conversation", "role": "user", "text": "[bb system]", "initiator": "system", "systemMessageKind": .string(kind), "systemMessageSubject": subject])
    }

    @Test func subthreadOutcomesAreShown() {
        let feed = ChatFeed(rows: [
            user("1", "Проверь"), reply("2", "Отдал на ревью"),
            system("3", "child-completed", ["kind": "thread", "threadId": "thr_a", "threadName": "Ревью"]),
            system("4", "tool-result-delivered", ["kind": "tool-call", "toolName": "ask_owner"]),
            system("5", "child-outcome-batch", ["kind": "thread-batch", "count": 2, "outcomes": [["threadId": "thr_a", "status": "failed"], ["threadId": "thr_b", "status": "interrupted"]]]),
            reply("6", "Готово")
        ], isWorking: false)
        #expect(feed.items.map(\.id) == ["1", "2", "3", "5", "5-1", "6"])
        #expect(feed.items[2].content == .subthread(.init(thread: "thr_a", name: "Ревью", outcome: .completed)))
        #expect(feed.items[4].content == .subthread(.init(thread: "thr_b", name: nil, outcome: .interrupted)))
    }

    @Test func agentMessageIsNotTakenForThePerson() {
        let feed = ChatFeed(rows: [
            user("1", "Проверь"), reply("2", "Готово"),
            row("3", ["kind": "conversation", "role": "user", "initiator": "agent", "senderThreadId": "thr_p", "text": "[bb message from thread:thr_p]\n\nВторой круг"]),
            reply("4", "Замечаний нет")
        ], isWorking: false)
        #expect(feed.items.map(\.id) == ["1", "2", "3", "4"])
        #expect(feed.items[2].content == .agent(text: "Второй круг", files: [], sender: "thr_p"))
        #expect(feed.items[2].isUser && feed.items[2].edit == nil)
    }

    @Test func finishedTurnFoldsUnderItsDuration() {
        let feed = ChatFeed(rows: [
            user("1", "Собери", at: 0), reply("2", "Начинаю", at: 1000),
            row("3", ["kind": "work", "workKind": "command", "status": "completed", "command": "make"]),
            reply("4", "Готово", at: 720_000),
            user("5", "Спасибо", at: 800_000), reply("6", "Пожалуйста", at: 801_000)
        ], isWorking: false)
        #expect(feed.live == nil)
        guard feed.items.count == 5, case .turn("Работал 12 минут", let inner) = feed.items[1].content else { Issue.record("ход не свернулся"); return }
        #expect(inner.count == 2)
        #expect(feed.items[2].content == .assistant(text: "Готово", isFinal: true))
        // Без работы сворачивать нечего.
        #expect(feed.items[4].content == .assistant(text: "Пожалуйста", isFinal: true))
    }

    /// Ход закончился, пока человек читал его выше: шаги остаются на экране, но ответ уже с кнопками.
    @Test func unfoldedTurnKeepsItsSteps() {
        let rows = [
            user("1", "Собери", at: 0), reply("2", "Начинаю", at: 1000),
            row("3", ["kind": "work", "workKind": "command", "status": "completed", "command": "make"]),
            reply("4", "Готово", at: 720_000)
        ]
        let live = ChatFeed(rows: Array(rows.dropLast()), isWorking: true)
        let feed = ChatFeed(rows: rows, isWorking: false, unfolded: ["1"])
        #expect(feed.items.dropLast().map(\.id) == live.items.map(\.id))
        #expect(feed.items.last?.content == .assistant(text: "Готово", isFinal: true))
        #expect(ChatFeed(rows: rows, isWorking: false).items.count == 3)
    }

    @Test func everyWorkKindHasATitle() {
        let kinds = ["command", "tool", "file-change", "web-search", "web-fetch", "image-view", "image-generation", "file-read", "search",
                     "plan-steps", "extension", "approval", "question", "form", "delegation", "workflow", "hologram"]
        for kind in kinds {
            let step = WorkStep(row(kind, ["kind": "work", "workKind": .string(kind), "status": "completed", "title": "Форма", "command": "ls", "toolName": "mcp__figma__get_file",
                                           "change": ["path": "/a/b.swift"], "description": "Описание"]))
            #expect(step?.title.isEmpty == false, "\(kind)")
        }
        #expect(WorkStep(row("t", ["workKind": "tool", "toolName": "mcp__figma__get_file"]))?.title == "figma: get file")
    }

    @Test(arguments: [(1, "1 файл"), (3, "3 файла"), (5, "5 файлов"), (11, "11 файлов"), (21, "21 файл"), (112, "112 файлов")])
    func pluralForms(count: Int, expected: String) { #expect(plural(count, "файл", "файла", "файлов") == expected) }

    @MainActor @Test func threadAgeIsShort() {
        let now = Date(timeIntervalSince1970: 1_797_454_588)
        func age(_ minutes: Double) -> String { shortAge(since: now.addingTimeInterval(-minutes * 60), now: now) }
        #expect([age(-1), age(5), age(125), age(60 * 50)] == ["сейчас", "5 мин", "2 ч", "2 дн"])
    }
}
