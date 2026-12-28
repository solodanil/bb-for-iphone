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

        func outbox() -> Outbox {
            Outbox(source: .init(
                upload: { _, _ in .null },
                send: { [self] message in
                    #expect(saved.last?.contains { $0.id == message.id } == true, "сначала на диск")
                    sent.append(message.id)
                    return try (results.isEmpty ? .success(.sent(sequence: 10)) : results.removeFirst()).get()
                },
                isDelivered: { [self] _ in checks += 1; return isDelivered },
                save: { [self] in saved.append($0) }, queueChanged: { _ in }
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

    @Test func queuedMessageLeavesTheOutbox() async throws {
        let server = Server()
        server.results = [.success(.queued)]
        let outbox = server.outbox()
        outbox.send("потом", to: "t", afterSequence: 0)
        try await settle { outbox.messages.isEmpty }
    }
}
