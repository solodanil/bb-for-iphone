import Foundation
import Testing
@testable import BBApp

@MainActor
struct TimelineWarmerTests {
    /// Сервер и диск разом: помнит, о чём спросили и что сохранили.
    @MainActor final class FakeServer {
        var windows: [String: TimelineWindow] = [:]
        var deltas: [String: JSONValue] = [:]
        var disk: [String: TimelineWindow] = [:]
        var asked: [String] = []
        var tags: [String?] = []
        var saves = 0
        var open: String?
        var failure: APIError?
        var now = Date(timeIntervalSince1970: 1000)
        var holdsRequests = false
        var gates: [CheckedContinuation<Void, Never>] = []

        func warmer() -> TimelineWarmer {
            TimelineWarmer(source: .init(
                latest: { [unowned self] id, tag in
                    asked.append(id)
                    tags.append(tag)
                    let answer: TimelineAnswer? = if let delta = deltas[id], tag != nil { .delta(delta) } else { windows[id].map(TimelineAnswer.whole) }
                    if holdsRequests { await withCheckedContinuation { gates.append($0) } }
                    if let failure { throw failure }
                    guard let answer else { throw APIError.http(status: 404, code: "thread_not_found") }
                    return answer
                },
                cached: { [unowned self] in disk[$0] },
                save: { [unowned self] in disk[$1] = $0; saves += 1 },
                isOpen: { [unowned self] in open == $0 },
                now: { [unowned self] in now }
            ))
        }

        func release() {
            holdsRequests = false
            gates.forEach { $0.resume() }
            gates = []
        }

        func text(_ id: String) -> String? { disk[id]?.rows.first?.raw["text"]?.string }
    }

    private func thread(_ id: String, at: Int, status: String = "idle", unread: Bool = false, fields: [String: JSONValue] = [:]) -> ThreadSummary {
        let base: [String: JSONValue] = ["id": .string(id), "title": .string(id), "status": .string(status), "updatedAt": .int(at),
                                         "latestAttentionAt": .int(at), "lastReadAt": .int(unread ? 0 : at)]
        return ThreadSummary(.object(base.merging(fields) { $1 }))!
    }

    private func window(_ tag: String, seq: Int, text: String) -> TimelineWindow {
        TimelineWindow(["rows": [["id": "r", "kind": "conversation", "role": "assistant", "text": .string(text), "sourceSeqEnd": .int(seq)]],
                        "maxSeq": .int(seq), "tag": .string(tag), "timelinePage": ["olderCursor": .null]])!
    }

    private func append(_ text: String, after: String, tag: String, seq: Int) -> JSONValue {
        ["maxSeq": .int(seq), "tag": .string(tag), "delta": ["afterTag": .string(after), "upsertRows": [], "fields": [:],
                                                            "patchRows": [["id": "r", "ops": [["append", ["text"], .string(text)]]]]]]
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(4)) }
        #expect(condition())
    }

    private func pause() async throws { try await Task.sleep(for: .milliseconds(30)) }

    @Test func picksAttentionThenRecent() {
        let unread = (1...8).map { thread("u\($0)", at: $0, unread: true) }
        let read = (1...8).map { thread("r\($0)", at: 100 + $0) }
        let others = [thread("child", at: 900, fields: ["parentThreadId": "r1"]), thread("hidden", at: 901, fields: ["visibility": "hidden"])]
        #expect(TimelineWarmer.likely(unread + read + others).map(\.id) == ["u8", "u7", "u6", "u5", "u4", "u3", "r8", "r7", "r6", "r5"])
    }

    @Test func savesAnswerBeforeOpening() async throws {
        let server = FakeServer()
        server.disk["a"] = window("1", seq: 1, text: "раз")
        server.deltas["a"] = append(" два", after: "1", tag: "2", seq: 2)
        server.windows["b"] = window("1", seq: 1, text: "целиком")
        let warmer = server.warmer(), list = [thread("a", at: 5, unread: true), thread("b", at: 4)]
        #expect(!warmer.holds(list[0]))
        warmer.warm(list)
        try await until { list.allSatisfy(warmer.holds) }
        #expect(server.text("a") == "раз два")
        #expect(server.text("b") == "целиком")

        // Ответ продолжился, а мы об этом ещё не спрашивали.
        #expect(!warmer.holds(thread("a", at: 6, unread: true)))
    }

    @Test func asksAgainOnlyAfterChange() async throws {
        let server = FakeServer()
        server.windows["a"] = window("1", seq: 1, text: "раз")
        let warmer = server.warmer()
        warmer.warm([thread("a", at: 5)])
        try await until { warmer.holds(thread("a", at: 5)) }
        warmer.warm([thread("a", at: 5)])
        try await pause()
        #expect(server.asked.count == 1)
        warmer.warm([thread("a", at: 6)])
        try await until { warmer.holds(thread("a", at: 6)) }
        #expect(server.asked.count == 2)
        // Лента та же: диск лишний раз не трогаем.
        #expect(server.saves == 1)
    }

    @Test func unfitChangesAskForWholeWindow() async throws {
        let server = FakeServer()
        server.disk["a"] = window("1", seq: 1, text: "раз")
        server.deltas["a"] = append(" два", after: "z", tag: "2", seq: 2)
        server.windows["a"] = window("2", seq: 2, text: "целиком")
        let warmer = server.warmer()
        warmer.warm([thread("a", at: 5)])
        try await until { warmer.holds(thread("a", at: 5)) }
        #expect(server.text("a") == "целиком")
        #expect(server.tags == ["1", nil])
    }

    @Test func workingThreadWaitsForPause() async throws {
        let server = FakeServer()
        server.windows["a"] = window("1", seq: 1, text: "раз")
        let warmer = server.warmer()
        warmer.warm([thread("a", at: 5, status: "active")])
        try await until { server.saves == 1 }
        try await pause()
        // Пока агент работает, лента уходит вперёд списка: последней её считать нельзя.
        #expect(!warmer.holds(thread("a", at: 5, status: "active")))
        warmer.warm([thread("a", at: 6, status: "active")])
        try await pause()
        #expect(server.asked.count == 1)
        // Закончил: ждать паузу незачем.
        warmer.warm([thread("a", at: 7)])
        try await until { warmer.holds(thread("a", at: 7)) }
        #expect(server.asked.count == 2)
        server.now += TimelineWarmer.pause
        warmer.warm([thread("a", at: 8, status: "active")])
        try await until { server.asked.count == 3 }
        try await pause()
    }

    @Test func failureIsRetriedLater() async throws {
        let server = FakeServer()
        server.windows["a"] = window("1", seq: 1, text: "раз")
        server.failure = .network
        let warmer = server.warmer()
        warmer.warm([thread("a", at: 5)])
        try await until { server.asked.count == 1 }
        try await pause()
        server.failure = nil
        warmer.warm([thread("a", at: 6)])
        try await pause()
        #expect(server.asked.count == 1)
        server.now += TimelineWarmer.pause
        warmer.warm([thread("a", at: 6)])
        try await until { warmer.holds(thread("a", at: 6)) }
    }

    /// Открытый чат сохраняет ленту сам: запоздалый ответ не должен лечь поверх.
    @Test func openThreadIsLeftAlone() async throws {
        let server = FakeServer()
        server.windows["a"] = window("1", seq: 1, text: "раз")
        server.open = "a"
        let warmer = server.warmer()
        warmer.warm([thread("a", at: 5)])
        try await pause()
        #expect(server.asked.isEmpty)

        server.open = nil
        server.holdsRequests = true
        warmer.warm([thread("a", at: 5)])
        try await until { !server.gates.isEmpty }
        server.open = "a"
        server.release()
        try await pause()
        #expect(server.saves == 0)
        #expect(!warmer.holds(thread("a", at: 5)))
    }

    @Test func changeDuringLoadIsNotLost() async throws {
        let server = FakeServer()
        server.windows["a"] = window("1", seq: 1, text: "раз")
        server.holdsRequests = true
        let warmer = server.warmer()
        warmer.warm([thread("a", at: 5)])
        try await until { !server.gates.isEmpty }
        warmer.warm([thread("a", at: 6)])
        server.windows["a"] = window("2", seq: 2, text: "раз два")
        server.release()
        try await until { warmer.holds(thread("a", at: 6)) }
        #expect(server.text("a") == "раз два")
    }

    @Test func stopDropsWhatIsInFlight() async throws {
        let server = FakeServer()
        server.windows["a"] = window("1", seq: 1, text: "раз")
        server.holdsRequests = true
        let warmer = server.warmer()
        warmer.warm([thread("a", at: 5)])
        try await until { !server.gates.isEmpty }
        warmer.stop()
        server.release()
        try await pause()
        #expect(server.saves == 0)
        warmer.warm([thread("a", at: 5)])
        try await until { warmer.holds(thread("a", at: 5)) }
    }
}
