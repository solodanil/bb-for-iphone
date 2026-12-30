import Foundation
import Testing
@testable import BBApp

private final class BundleToken {}

/// Эталоны сделаны настоящим кодом bb: см. Tools/generate-fixtures.mjs.
struct TimelineReferenceTests {
    private let scenarios: [JSONValue]

    init() throws {
        let url = try #require(Bundle(for: BundleToken.self).url(forResource: "timeline-scenarios", withExtension: "json"))
        scenarios = try #require(JSONValue(data: Data(contentsOf: url)).array)
    }

    @Test func deltasMatchFullLoad() throws {
        var count = 0
        for scenario in scenarios {
            var window = try #require(TimelineWindow(scenario["initial"] ?? .null))
            for step in scenario["steps"]?.array ?? [] where step["kind"]?.string == "delta" {
                window = try #require(window.applying(step["message"] ?? .null))
                #expect(window.json == step["window"])
                count += 1
            }
        }
        #expect(count > 100)
    }

    @Test func historyMatchesReferenceClient() throws {
        for (index, scenario) in scenarios.enumerated() {
            var loaded = LoadedTimeline(latest: try #require(TimelineWindow(scenario["initial"] ?? .null)))
            for (number, step) in (scenario["steps"]?.array ?? []).enumerated() {
                if step["kind"]?.string == "older" {
                    loaded.prepend(page: try #require(TimelineWindow(step["page"] ?? .null)), requested: try #require(TimelineCursor(step["cursor"])))
                } else {
                    loaded.merge(latest: try #require(TimelineWindow(step["window"] ?? .null)))
                }
                #expect(loaded.rows.map(\.raw) == step["loaded"]?["rows"]?.array, "сценарий \(index), шаг \(number)")
                #expect(loaded.olderCursor == TimelineCursor(step["loaded"]?["olderCursor"]), "сценарий \(index), шаг \(number)")
                #expect(loaded.windowEnd == step["loaded"]?["windowEnd"]?.int)
            }
        }
    }
}

struct TimelineDeltaTests {
    private func window(_ rows: [JSONValue], tag: String = "a", seq: Int = 1) -> TimelineWindow {
        TimelineWindow(["rows": .array(rows), "maxSeq": .int(seq), "tag": .string(tag), "timelinePage": [:]])!
    }

    private func delta(_ body: [String: JSONValue], after: String = "a") -> JSONValue {
        var body = body
        body["afterTag"] = .string(after)
        body["upsertRows"] = body["upsertRows"] ?? []
        body["fields"] = body["fields"] ?? [:]
        return ["maxSeq": 2, "tag": "b", "delta": .object(body)]
    }

    private let row: JSONValue = ["id": "r", "kind": "work", "output": "ab", "list": [1, 2]]

    private func patch(_ ops: JSONValue) -> TimelineWindow? {
        window([row]).applying(delta(["patchRows": [["id": "r", "ops": ops]]]))
    }

    @Test func patchesRow() {
        let next = patch([["append", ["output"], "в"], ["set", ["list", 2], 3], ["set", ["new"], ["a": .null]]])
        #expect(next?.rows.first?.raw == ["id": "r", "kind": "work", "output": "abв", "list": [1, 2, 3], "new": ["a": .null]])
        #expect(next?.tag == "b")
        #expect(next?.maxSeq == 2)
    }

    @Test func rejectsWhatDoesNotFit() {
        #expect(window([row]).applying(delta([:], after: "z")) == nil)
        #expect(patch([["append", ["list"], "x"]]) == nil)
        #expect(patch([["append", ["missing"], "x"]]) == nil)
        #expect(patch([["set", ["list", 5], 1]]) == nil)
        #expect(patch([["set", ["list", -1], 1]]) == nil)
        #expect(patch([["delete", ["list", 0]]]) == nil)
        #expect(patch([["delete", ["missing"]]]) == nil)
        #expect(patch([["set", ["id"], "other"]]) == nil)
        #expect(patch([["set", [], 1]]) == nil)
        #expect(patch([["teleport", ["output"], 1]]) == nil)
        #expect(window([row]).applying(delta(["upsertRows": [["id": "new", "kind": "work"]]])) == nil)
        #expect(window([row]).applying(delta(["rowOrder": [[0, 9]]])) == nil)
        #expect(window([row]).applying(delta(["rowOrder": [[-1, 1]]])) == nil)
        #expect(window([row]).applying(delta(["rowOrder": ["ghost"]])) == nil)
    }

    @Test func numbersCompareLikeJSON() throws {
        #expect(try JSONValue(data: Data("[1.0, true, 1, 0.5, 1797454588300]".utf8)) == [1, true, 1, .double(0.5), 1_797_454_588_300])
    }
}

@MainActor
struct TimelineStoreTests {
    /// Сервер с одной лентой: отдаёт окно целиком и помнит, кто на что подписан.
    @MainActor final class FakeServer {
        var latest: TimelineWindow
        var requests = 0
        var watched: [String?] = []
        var saved: TimelineWindow?
        var cached: TimelineWindow?
        var failure: APIError?
        /// Порции истории, ближняя первой.
        var older: [TimelineWindow] = []
        /// Ответ на запрос с тегом. Без него сервер отдаёт окно целиком.
        var delta: JSONValue?
        var asked: [String?] = []
        var gate: CheckedContinuation<Void, Never>?
        var holdsRequests = false

        init(_ latest: TimelineWindow) { self.latest = latest }

        func store(hasWarmCopy: Bool = false) -> TimelineStore {
            TimelineStore(threadId: "thr", source: .init(
                latest: { [unowned self] _, tag in
                    requests += 1
                    asked.append(tag)
                    let answer: TimelineAnswer = if let delta, tag != nil { .delta(delta) } else { .whole(latest) }
                    if holdsRequests { await withCheckedContinuation { gate = $0 } }
                    if let failure { throw failure }
                    return answer
                },
                older: { [unowned self] _, _ in
                    guard !older.isEmpty else { throw APIError.http(status: 400, code: "invalid_request") }
                    return older.removeFirst()
                },
                watch: { [unowned self] in watched.append($1) },
                unwatch: { _ in },
                noteTag: { _, _ in },
                cached: { [unowned self] _ in cached },
                save: { [unowned self] window, _ in saved = window }
            ), hasWarmCopy: hasWarmCopy)
        }
    }

    private func window(_ tag: String, seq: Int, text: String, older: Bool = false) -> TimelineWindow {
        TimelineWindow(["rows": [["id": "r", "kind": "conversation", "role": "assistant", "text": .string(text), "sourceSeqEnd": .int(seq)]],
                        "maxSeq": .int(seq), "tag": .string(tag),
                        "timelinePage": ["olderCursor": older ? ["anchorSeq": 1, "anchorId": "x"] : .null]])!
    }

    private func append(_ text: String, after: String, tag: String, seq: Int) -> JSONValue {
        ["maxSeq": .int(seq), "tag": .string(tag), "delta": ["afterTag": .string(after), "upsertRows": [], "fields": [:],
                                                            "patchRows": [["id": "r", "ops": [["append", ["text"], .string(text)]]]]]]
    }

    private func until(_ condition: () -> Bool) async throws {
        for _ in 0..<500 where !condition() { try await Task.sleep(for: .milliseconds(4)) }
        #expect(condition())
    }

    private func text(_ store: TimelineStore) -> String? { store.rows.first?.raw["text"]?.string }

    @Test func showsCacheThenServer() async throws {
        let server = FakeServer(window("b", seq: 2, text: "свежее"))
        server.cached = window("a", seq: 1, text: "из кэша")
        server.holdsRequests = true
        let store = server.store()
        await store.open()
        #expect(text(store) == "из кэша")
        #expect(server.watched.first == "a")
        try await until { server.gate != nil }
        server.gate?.resume()
        try await until { text(store) == "свежее" }
        #expect(server.watched.last == "b")
    }

    @Test func keepsCacheWhenOffline() async throws {
        let server = FakeServer(window("a", seq: 1, text: ""))
        server.cached = window("a", seq: 1, text: "из кэша")
        server.failure = .network
        let store = server.store()
        await store.open()
        try await until { store.error == .network }
        #expect(text(store) == "из кэша")
    }

    /// Сервер восстановили из копии: счётчик у него меньше, но правда всё равно у него.
    @Test func serverBeatsNewerCache() async throws {
        let server = FakeServer(window("a", seq: 1, text: "на сервере"))
        server.cached = window("z", seq: 9, text: "из кэша")
        let store = server.store()
        await store.open()
        try await until { text(store) == "на сервере" }
        #expect(server.watched.last == "a")
    }

    /// После фона лента ждёт сервер: до его ответа неизвестно, есть ли в ней новый ответ агента.
    @Test func backgroundMakesFeedStale() async throws {
        let server = FakeServer(window("a", seq: 1, text: "старое"))
        let store = server.store()
        await store.open()
        try await until { store.isFresh }
        store.markStale()
        #expect(!store.isFresh)
        server.latest = window("b", seq: 2, text: "новое")
        store.reload()
        try await until { store.isFresh }
        #expect(text(store) == "новое")
    }

    /// Обновлённая заранее копия уже знает последний ответ: чат встаёт на него, не дожидаясь сервера.
    @Test func warmCopyHasLatestAnswer() async throws {
        for isWarm in [true, false] {
            let server = FakeServer(window("a", seq: 1, text: "раз"))
            server.cached = server.latest
            server.holdsRequests = true
            let store = server.store(hasWarmCopy: isWarm)
            #expect(!store.hasLatestAnswer)
            await store.open()
            #expect(store.hasLatestAnswer == isWarm)
            #expect(!store.isFresh)
            // После сна о последнем ответе снова ничего не известно.
            store.markStale()
            #expect(!store.hasLatestAnswer)
            try await until { server.gate != nil }
            server.gate?.resume()
            // Запрос ещё обращается к серверу: отпускать его рано.
            try await Task.sleep(for: .milliseconds(20))
        }
    }

    @Test func asksOnlyForChanges() async throws {
        let server = FakeServer(window("b", seq: 2, text: "целиком"))
        server.cached = window("a", seq: 1, text: "раз")
        server.delta = append(" два", after: "a", tag: "b", seq: 2)
        let store = server.store()
        await store.open()
        try await until { store.isFresh }
        #expect(text(store) == "раз два")
        #expect(server.asked == ["a"])
        #expect(server.watched.last == "b")

        // Ничего не изменилось: лента снова свежая, хотя окно прежнее.
        store.markStale()
        server.delta = ["maxSeq": 2, "tag": "b", "delta": ["afterTag": "b", "upsertRows": [], "fields": [:]]]
        store.reload()
        try await until { store.isFresh }
        #expect(text(store) == "раз два")
        #expect(server.asked == ["a", "b"])
    }

    @Test func unfitChangesAskForWholeWindow() async throws {
        let server = FakeServer(window("b", seq: 2, text: "целиком"))
        server.cached = window("a", seq: 1, text: "раз")
        server.delta = append(" два", after: "z", tag: "b", seq: 2)
        let store = server.store()
        await store.open()
        try await until { store.isFresh }
        #expect(text(store) == "целиком")
        #expect(server.asked == ["a", nil])
    }

    /// Запрос завис, пока приложение спало: после возвращения новый его не ждёт.
    @Test func hungRequestDoesNotBlockNext() async throws {
        let server = FakeServer(window("a", seq: 1, text: "раз"))
        server.holdsRequests = true
        let store = server.store()
        await store.open()
        try await until { server.gate != nil }
        let hung = server.gate
        store.markStale()
        server.holdsRequests = false
        store.reload()
        try await until { store.isFresh }
        #expect(server.requests == 2)
        server.latest = window("b", seq: 2, text: "раз два")
        hung?.resume()
        try await Task.sleep(for: .milliseconds(20))
        #expect(text(store) == "раз")
    }

    @Test func missedDeltaReloads() async throws {
        let server = FakeServer(window("a", seq: 1, text: "раз"))
        let store = server.store()
        await store.open()
        try await until { text(store) == "раз" }
        store.receive(append(" два", after: "a", tag: "b", seq: 2))
        #expect(text(store) == "раз два")
        server.latest = window("d", seq: 4, text: "раз два три четыре")
        store.receive(append(" четыре", after: "c", tag: "d", seq: 4))
        try await until { text(store) == "раз два три четыре" }
        let requests = server.requests
        store.receive(append(" старое", after: "a", tag: "b", seq: 2))
        try await Task.sleep(for: .milliseconds(20))
        #expect(server.requests == requests)
        #expect(text(store) == "раз два три четыре")
    }

    @Test func slowAnswerDoesNotRollBack() async throws {
        let server = FakeServer(window("a", seq: 1, text: "раз"))
        server.cached = server.latest
        server.holdsRequests = true
        let store = server.store()
        await store.open()
        try await until { server.gate != nil }
        store.receive(append(" два", after: "a", tag: "b", seq: 2))
        server.gate?.resume()
        try await until { server.watched.count == 2 }
        #expect(text(store) == "раз два")
        #expect(server.watched.last == "b")
    }

    @Test func historyLoadsUpToMessage() async throws {
        func page(_ seq: Int, older: Bool) -> TimelineWindow {
            TimelineWindow(["rows": [["id": .string("r\(seq)"), "kind": "conversation", "sourceSeqStart": .int(seq), "sourceSeqEnd": .int(seq)]],
                            "maxSeq": 40, "tag": "a", "timelinePage": ["olderCursor": older ? ["anchorSeq": .int(seq), "anchorId": "x"] : .null]])!
        }
        let server = FakeServer(page(40, older: true))
        server.older = [page(30, older: true), page(20, older: true), page(10, older: false)]
        let store = server.store()
        await store.open()
        try await until { store.hasOlder }
        await store.loadHistory(to: 25)
        #expect(store.rows.map(\.sourceSeqStart) == [20, 30, 40])
        await store.loadHistory(to: 25)
        #expect(server.older.count == 1)
        await store.loadHistory(to: 5)
        #expect(!store.hasOlder)
    }

    @Test func staleCursorRecovers() async throws {
        let server = FakeServer(window("a", seq: 5, text: "раз", older: true))
        let store = server.store()
        await store.open()
        try await until { store.hasOlder }
        server.latest = window("b", seq: 6, text: "раз два")
        await store.loadOlder()
        #expect(text(store) == "раз два")
        #expect(!store.hasOlder)
        #expect(!store.isLoadingOlder)
    }
}
