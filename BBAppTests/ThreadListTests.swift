import Foundation
import Testing
@testable import BBApp

struct ThreadTreeTests {
    private let now = Date(timeIntervalSince1970: 1_797_454_588)

    private func thread(_ id: String, project: String = "p1", hoursAgo: Double = 1, _ fields: [String: JSONValue] = [:]) -> ThreadSummary {
        let at = JSONValue.int(Int((now.timeIntervalSince1970 - hoursAgo * 3600) * 1000))
        return ThreadSummary(.object((["id": .string(id), "title": .string(id), "projectId": .string(project), "status": "idle",
                                       "latestAttentionAt": at, "lastReadAt": at, "providerId": "claude-code"] as [String: JSONValue]).merging(fields) { $1 }))!
    }

    private var folders: ProjectFolders {
        ProjectFolders(["layout": ["folders": [["id": "f", "name": "Папка", "color": "green"]],
                                   "children": ["root": ["project:proj_personal", "folder:f"], "folder:f": ["project:p1"], "project:p1": ["project:p2"]],
                                   "hidden": [], "prefs": ["staleDays": 7, "showProviderIcons": true]],
                        "icons": ["project:p1": "glyph:plane", "folder:f": "data:image/png;base64,AAAA"],
                        "activity": ["imported": ["at": .int(Int((now.timeIntervalSince1970 - 30 * 86_400) * 1000)), "seen": .int(Int(now.timeIntervalSince1970 * 1000))]]])!
    }

    private let projects = [Project(id: "proj_personal", name: "personal", isPersonal: true), Project(id: "p1", name: "Поездка"), Project(id: "p2", name: "Вложенный")]

    private func rows(_ threads: [ThreadSummary], toggled: Set<String> = [], folders: ProjectFolders? = nil) -> [ThreadListRow] {
        ThreadTree(threads: threads, projects: projects, folders: folders ?? self.folders, toggled: toggled, now: now).rows()
    }

    @Test func archiveTakesChildrenAndSurvivesStaleList() {
        let threads = [thread("a"), thread("b", ["parentThreadId": "a"]), thread("c", ["parentThreadId": "b"]), thread("d")]
        let family = PendingArchive.family(of: "a", in: threads)
        #expect(family == ["a", "b", "c"])

        var pending = PendingArchive()
        pending.begin(family)
        #expect(pending.confirmed.isEmpty)
        // Список запросили до ответа сервера: смахнутое в нём ещё есть, и показывать его нельзя.
        let before = pending.confirmed
        pending.confirm(family)
        pending.forget(before)
        #expect(pending.hides("b"))
        pending.forget(pending.confirmed)
        #expect(!pending.hides("a"))
    }

    @Test func threadKnowsItsLinkAndWhatParentHears() throws {
        let child = thread("thr_a", ["parentThreadId": "p", "parentNotifications": "stuck"])
        #expect(child.parentNotifications == .stuck)
        #expect(child.with(["parentNotifications": "off"]).parentNotifications == .off)
        #expect(thread("b", ["parentNotifications": "новое"]).parentNotifications == nil)
        let link = child.link(on: URL(string: "https://bee.getbb.app")!)
        #expect(link.absoluteString == "https://bee.getbb.app/threads/thr_a")
        #expect(ChatLink(link, thread: "t", environment: nil, server: URL(string: "https://bee.getbb.app")) == .thread("thr_a", message: nil))
    }

    @Test func recentPutsWaitingThenWorkingThenNewest() {
        let rows = rows([
            thread("свежий", hoursAgo: 0.1), thread("работает", hoursAgo: 5, ["status": "active"]), thread("ждёт", hoursAgo: 9, ["hasPendingInteraction": true]),
            thread("старый", hoursAgo: 24 * 5), thread("imported", hoursAgo: 0.2), thread("закреп", ["pinnedAt": 1]), thread("скрытый", ["visibility": "hidden"])
        ])
        #expect(rows.map(\.id) == ["pinned", "p:закреп", "recent", "r:ждёт", "r:работает", "r:свежий", "topics", "project:proj_personal", "folder:f"])
        guard case .thread(_, let project, let art, let mark) = rows[3].kind else { Issue.record("не тред"); return }
        #expect(project == "Поездка" && art == .glyph("plane", color: "green") && mark == .waiting)
        guard case .node(let title, let logo, let count, let sum, false) = rows[8].kind else { Issue.record("не папка"); return }
        #expect(title == "Папка" && logo == .logo(key: "folder:f") && count == 4 && sum == .waiting)
    }

    @Test func openedNodesShowProjectsThreadsAndStale() {
        let threads = [thread("a"), thread("дитя", ["parentThreadId": "a"]), thread("старый", hoursAgo: 24 * 9), thread("b", project: "p2")]
        let rows = rows(threads, toggled: ["recent", "folder:f", "project:p1"])
        #expect(rows.map(\.id) == ["recent", "topics", "project:proj_personal", "folder:f", "project:p1", "project:p2", "t:a", "t:дитя", "stale:p1"])
        #expect(rows.map(\.depth) == [0, 0, 0, 0, 1, 2, 2, 3, 2])
    }

    @Test func everyThreadIsEitherFreshOrStale() {
        // Ждущий ответа не устаревает, сколько бы ни ждал.
        let threads = (0..<12).map { thread("t\($0)", hoursAgo: Double($0) * 24, $0 == 11 ? ["hasPendingInteraction": true] : [:]) }
        let rows = rows(threads, toggled: ["recent", "folder:f", "project:p1", "more:p1", "stale:p1"])
        let ids = rows.map(\.id).filter { $0.contains("p1") || $0.hasPrefix("t:") }
        #expect(ids == ["project:p1", "t:t0", "t:t1", "t:t2", "t:t3", "t:t4", "t:t5", "t:t6", "t:t7", "t:t11", "more:p1", "stale:p1", "t:t8", "t:t9", "t:t10"])
        #expect(rows.contains { $0.kind == .fold(title: "Старше 7 дней, 3", isOpen: true) })
    }

    @Test func subthreadsPutUrgentFirstAndKeepNesting() {
        let family = Subthreads(of: "a", in: [
            thread("a"), thread("готов", hoursAgo: 0.1, ["parentThreadId": "a", "lastReadAt": 0]), thread("работает", hoursAgo: 3, ["parentThreadId": "a", "status": "active"]),
            thread("тихий", hoursAgo: 5, ["parentThreadId": "a"]), thread("внук", hoursAgo: 6, ["parentThreadId": "тихий", "hasPendingInteraction": true]),
            thread("скрытый", ["parentThreadId": "a", "visibility": "hidden"]), thread("чужой")
        ])
        #expect(family.rows.map(\.id) == ["тихий", "внук", "работает", "готов"])
        #expect(family.rows.map(\.depth) == [0, 1, 0, 0])
        #expect(family.rows.map(\.mark) == [.none, .waiting, .working, .unread])
        #expect(family.active.map(\.id) == ["внук", "работает"] && family.title == "2 сабтреда" && family.mark == .waiting)
    }

    @Test func subthreadsNameTheOnlyActiveOneAndSurviveLoops() {
        let one = Subthreads(of: "a", in: [thread("a"), thread("b", ["parentThreadId": "a", "status": "active"]), thread("c", ["parentThreadId": "a"])])
        #expect(one.title == "b" && one.mark == .working && one.rows.count == 2)
        #expect(Subthreads(of: "a", in: [thread("a", ["parentThreadId": "b"]), thread("b", ["parentThreadId": "a"])]).rows.map(\.id) == ["b"])
        let none = Subthreads(of: "b", in: [thread("a")])
        #expect(none.rows.isEmpty && none.active.isEmpty && none.mark == .none)
    }

    @Test func longListsFold() {
        let threads = (0..<12).map { thread("t\($0)", hoursAgo: Double($0)) }
        #expect(rows(threads).contains { $0.kind == .fold(title: "Ещё 5", isOpen: false) })
        #expect(rows(threads, toggled: ["more:recent"]).count { $0.id.hasPrefix("r:") } == 12)
    }

    @Test func worksWithoutPluginAndKeepsUnknownProjects() {
        let tree = ThreadTree(threads: [thread("a"), thread("b", project: "новый", hoursAgo: 2)], projects: projects, folders: nil, toggled: [], now: now).rows()
        #expect(tree.map(\.id) == ["recent", "r:a", "r:b", "topics", "project:proj_personal", "project:p1", "project:p2", "project:новый"])
        let placed = rows([thread("b", project: "новый")]).map(\.id)
        #expect(placed == ["recent", "r:b", "topics", "project:proj_personal", "folder:f", "project:новый"])
    }

    @Test func fiveHundredThreadsStayFast() {
        var threads: [ThreadSummary] = []
        for index in 0..<600 {
            let fields: [String: JSONValue] = index % 9 == 1 ? ["parentThreadId": .string("t\(index / 2)")] : [:]
            threads.append(thread("t\(index)", project: index % 2 == 0 ? "p1" : "p2", hoursAgo: Double(index) / 4, fields))
        }
        let time = ContinuousClock().measure { _ = rows(threads, toggled: ["folder:f", "project:p1", "project:p2"]) }
        #expect(time < .milliseconds(120), "\(time)")
    }

    @Test func collectiveCounts() {
        #expect([0, 1, 2, 3, 8, 21].map { OldHomeView.people($0, "ждёт", "ждут") } == [nil, "один ждёт", "двое ждут", "трое ждут", "8 ждут", "21 ждёт"])
    }
}

@MainActor struct OutboxTests {
    final class Server {
        var results: [Result<SendResult, APIError>] = []
        var sent: [String] = []
        var saved: [[OutgoingMessage]] = []
        var checks = 0
        var isDelivered = false
        var queued: [QueuedMessage] = []

        func outbox() -> Outbox {
            Outbox(source: .init(
                upload: { _, _ in .null },
                send: { [self] message in
                    #expect(saved.last?.contains { $0.id == message.id } == true, "сначала на диск")
                    sent.append(message.id)
                    return try (results.isEmpty ? .success(.sent(sequence: 10)) : results.removeFirst()).get()
                },
                isDelivered: { [self] _ in checks += 1; return isDelivered },
                save: { [self] in saved.append($0) }, queueChanged: { [self] in if let row = $1 { queued.append(row) } }
            ), retryDelay: { _ in .milliseconds(5) })
        }
    }

    private func settle(_ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(done())
    }

    @Test func retriesWithTheSameKeyAndLeavesWhenTimelineCatchesUp() async throws {
        let server = Server()
        server.results = [.failure(.network), .failure(.serverOffline), .success(.sent(sequence: 10))]
        let outbox = server.outbox()
        outbox.send("привет", to: "t", afterSequence: 3)
        try await settle { outbox.messages.first?.state == .accepted(sequence: 10) }
        #expect(server.sent.count == 3 && Set(server.sent).count == 1 && server.checks == 0)
        outbox.timelineReached(9, thread: "t")
        #expect(outbox.messages.count == 1)
        outbox.timelineReached(10, thread: "t")
        #expect(outbox.messages.isEmpty)
    }

    @Test func afterReplayWindowChecksBeforeSendingAgain() async throws {
        for delivered in [true, false] {
            let server = Server()
            server.isDelivered = delivered
            let outbox = server.outbox()
            var old = OutgoingMessage(threadId: "t", text: "привет", afterSequence: 3)
            old.firstAttemptAt = Date.now.addingTimeInterval(-600)
            server.saved = [[old]]
            outbox.restore([try #require(OutgoingMessage(old.json))])
            try await settle { outbox.messages.first?.state != .sending }
            #expect(server.checks == 1 && server.sent.count == (delivered ? 0 : 1))
        }
    }

    @Test func refusalWaitsForThePerson() async throws {
        let server = Server()
        server.results = [.failure(.http(status: 400, code: "invalid_request"))]
        let outbox = server.outbox()
        outbox.send("раз", to: "t", afterSequence: 0)
        outbox.send("два", to: "t", afterSequence: 0)
        try await settle { outbox.messages.last?.state == .accepted(sequence: 10) }
        let first = try #require(outbox.messages.first)
        guard case .failed = first.state else { Issue.record("отказ потерялся"); return }
        outbox.retry(first.id)
        try await settle { outbox.messages.first?.state == .accepted(sequence: 10) }
    }

    @Test func timelineAheadOfTheAnswerLeavesNoDuplicate() async throws {
        let server = Server()
        let outbox = server.outbox()
        // Лента по сокету пришла раньше ответа на отправку и больше не меняется.
        outbox.timelineReached(10, thread: "t")
        outbox.send("привет", to: "t", afterSequence: 3)
        try await settle { outbox.messages.isEmpty }
        #expect(server.sent.count == 1)
        // Чужой тред тут ни при чём.
        outbox.send("привет", to: "other", afterSequence: 3)
        try await settle { outbox.messages.first?.state == .accepted(sequence: 10) }
    }

    @Test func sameTextSentTwiceIsNotTakenForTheFirst() async throws {
        let server = Server()
        server.results = [.success(.sent(sequence: 10)), .failure(.http(status: 400, code: "invalid_request"))]
        let outbox = server.outbox()
        outbox.send("да", to: "t", afterSequence: 3)
        outbox.send("да", to: "t", afterSequence: 3)
        try await settle { if case .failed = outbox.messages.last?.state { true } else { false } }
        #expect(outbox.messages.map(\.afterSequence) == [3, 10])
    }

    @Test func messageBehindABusyPumpIsSavedAtOnce() async throws {
        var saved: [String] = []
        let (gate, open) = AsyncStream<Void>.makeStream()
        let outbox = Outbox(source: .init(
            upload: { _, _ in .null },
            send: { _ in
                for await _ in gate { break }
                return .sent(sequence: nil)
            },
            isDelivered: { _ in false }, save: { saved = $0.map(\.text) }, queueChanged: { _, _ in }
        ))
        outbox.send("раз", to: "t", afterSequence: 0)
        try await settle { outbox.messages.first?.firstAttemptAt != nil }
        await outbox.send("два", to: "t", afterSequence: 0).value
        #expect(saved == ["раз", "два"])
        open.finish()
        try await settle { outbox.messages.isEmpty && saved.isEmpty }
    }

    @Test func cancelledRequestIsRepeated() async throws {
        var attempts = 0, awake = 0, slept: [Int] = []
        let outbox = Outbox(source: .init(
            upload: { _, _ in .null },
            send: { _ in
                attempts += 1
                if attempts == 1 { throw CancellationError() }
                return .sent(sequence: nil)
            },
            isDelivered: { _ in false }, save: { _ in }, queueChanged: { _, _ in },
            stayAwake: {
                awake += 1
                var isOver = false
                return {
                    if !isOver { awake -= 1 }
                    isOver = true
                }
            }
        ), retryDelay: { _ in
            slept.append(attempts)
            return .milliseconds(20)
        })
        outbox.send("привет", to: "t", afterSequence: 0)
        try await settle { outbox.sleeping == ["t"] }
        #expect(awake == 0, "пока ждём связи, время в фоне не держим")
        try await settle { outbox.messages.isEmpty && awake == 0 }
        #expect(attempts == 2 && slept == [1])
    }

    /// Связь вернулась, пока насос спал: старый не должен занять место нового.
    @Test func wakeStartsOverWithoutSecondCopy() async throws {
        let server = Server()
        server.results = [.failure(.network)]
        var delay = Duration.seconds(60)
        let outbox = Outbox(source: .init(
            upload: { _, _ in .null },
            send: { message in
                server.sent.append(message.id)
                return try (server.results.isEmpty ? .success(.sent(sequence: nil)) : server.results.removeFirst()).get()
            },
            isDelivered: { _ in false }, save: { _ in }, queueChanged: { _, _ in }
        ), retryDelay: { _ in delay })
        outbox.send("раз", to: "t", afterSequence: 0)
        try await settle { outbox.sleeping == ["t"] }
        delay = .milliseconds(5)
        outbox.wake()
        try await settle { outbox.messages.isEmpty }
        outbox.send("два", to: "t", afterSequence: 0)
        try await settle { outbox.messages.isEmpty }
        #expect(server.sent.count == 3)
    }

    /// Телефон заблокирован, прежняя очередь ещё не прочитана.
    @Test func nothingIsWrittenBeforeTheOldQueueIsRead() async throws {
        var saved: [[String]] = [], sent: [String] = []
        let outbox = Outbox(source: .init(
            upload: { _, _ in .null },
            send: { message in
                sent.append(message.text)
                return .sent(sequence: nil)
            },
            isDelivered: { _ in false }, save: { saved.append($0.map(\.text)) }, queueChanged: { _, _ in }
        ), waitsForRestore: true)
        await outbox.send("новое", to: "t", afterSequence: 0).value
        #expect(saved.isEmpty && sent.isEmpty)
        outbox.restore([OutgoingMessage(threadId: "t", text: "старое", afterSequence: 0)])
        try await settle { outbox.messages.isEmpty }
        #expect(saved.first == ["старое", "новое"] && sent == ["старое", "новое"])
    }

    @Test func recognizesItselfInTheTimeline() {
        let now = Date(timeIntervalSince1970: 1_800_000_000)
        func row(_ text: String, seq: Int, after seconds: Double = 1, initiator: String = "user") -> TimelineRow {
            TimelineRow(["id": .string("row-\(seq)"), "kind": "conversation", "role": "user", "text": .string(text), "initiator": .string(initiator),
                         "sourceSeqStart": .int(seq), "sourceSeqEnd": .int(seq), "createdAt": .int(Int((now.timeIntervalSince1970 + seconds) * 1000))])
        }
        var message = OutgoingMessage(threadId: "t", text: "да", afterSequence: 5, createdAt: now)
        #expect(!message.isShown(in: [row("да", seq: 6)], upTo: 6), "ещё не уходило")
        message.firstAttemptAt = now
        #expect(message.isShown(in: [row("да", seq: 6)], upTo: 6))
        #expect(!message.isShown(in: [row("да", seq: 5)], upTo: 6), "было в ленте до отправки")
        #expect(!message.isShown(in: [row("нет", seq: 6)], upTo: 6))
        #expect(!message.isShown(in: [row("да", seq: 6, after: -3600)], upTo: 6), "давнее, которого не было в копии с диска")
        #expect(!message.isShown(in: [row("да", seq: 6, initiator: "system")], upTo: 6), "служебного в чате не видно")
        message.state = .accepted(sequence: 7)
        #expect(!message.isShown(in: [], upTo: 6) && message.isShown(in: [], upTo: 7))
        message.state = .failed("Отказ")
        #expect(!message.isShown(in: [row("да", seq: 6)], upTo: 9), "отказ виден всегда")
    }

    @Test func queuedMessageLeavesTheOutbox() async throws {
        let server = Server()
        server.results = [.success(.queued(nil))]
        let outbox = server.outbox()
        outbox.send("потом", to: "t", afterSequence: 0)
        try await settle { outbox.messages.isEmpty }
    }

    private func queueRow(_ id: String, _ text: String, at date: Date = .now) throws -> QueuedMessage {
        try #require(QueuedMessage(["id": .string(id), "threadId": "t", "state": "waiting", "createdAt": .int(Int(date.timeIntervalSince1970 * 1000)),
                                    "content": [["type": "text", "text": .string(text)]]]))
    }

    @Test func messageToBusyAgentKeepsItsRowAboveTheField() async throws {
        let server = Server()
        let row = try queueRow("q1", "потом")
        server.results = [.success(.queued(row))]
        let outbox = server.outbox()
        outbox.send("потом", expectsQueue: true, to: "t", afterSequence: 0)
        let message = try #require(outbox.messages.first)
        #expect(message.waitsInQueue && OutgoingMessage(message.json)?.expectsQueue == true)
        let before = outbox.queueRows([], with: outbox.messages)
        #expect(before.map(\.id) == [message.id] && before.first?.message.text == "потом" && before.first?.isReady == false)
        try await settle { outbox.messages.isEmpty }
        #expect(server.queued == [row])
        let after = outbox.queueRows(server.queued, with: [])
        #expect(after.map(\.id) == [message.id] && after.first?.message.id == "q1" && after.first?.isReady == true, "та же строка, а не новая")
    }

    @Test func queueAheadOfTheAnswerShowsOneRow() throws {
        let outbox = Server().outbox()
        var message = OutgoingMessage(threadId: "t", text: "да", expectsQueue: true, afterSequence: 0)
        message.firstAttemptAt = .now
        let row = try queueRow("q1", "да")
        #expect(outbox.queueRows([row], with: [message]).map(\.id) == [message.id])
        // Давно запланированное с тем же текстом — другое сообщение.
        let old = try queueRow("q0", "да", at: .now.addingTimeInterval(-3600))
        #expect(outbox.queueRows([old], with: [message]).map(\.id) == ["q0", message.id])
        // Агент казался свободным, но сервер поставил в очередь: пузырю в ленте больше не место.
        message.expectsQueue = false
        #expect(outbox.isQueued(message, in: [row]) && !outbox.isQueued(message, in: [old]))
        #expect(outbox.queueRows([], with: [message]).isEmpty)
    }

    @Test func messageDeliveredPastTheQueueMovesToTheFeed() {
        var message = OutgoingMessage(threadId: "t", text: "да", expectsQueue: true, afterSequence: 0)
        message.state = .accepted(sequence: 4)
        #expect(!message.waitsInQueue)
        message.state = .failed("Отказ")
        #expect(!message.waitsInQueue, "кнопки «Повторить» и «Удалить» есть только в ленте")
    }
}
