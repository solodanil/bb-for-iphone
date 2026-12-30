import Foundation
import Testing
@testable import BBApp

@MainActor struct QueueTests {
    /// Как настоящий сервер: пока сообщение отправляется, оно остаётся в очереди.
    final class Server {
        var rows: [JSONValue] = []
        var sent: [String] = []
        var deleted: [String] = []
        var reports: [String] = []
        var sending: () async throws -> Void = {}
        var isOffline = false

        lazy var store = QueueStore(threadId: "t", source: .init(
            load: { [unowned self] _ in
                if isOffline { throw APIError.network }
                return rows.compactMap(QueuedMessage.init)
            },
            send: { [unowned self] in
                sent.append($0.id)
                try await sending()
            },
            delete: { [unowned self] in
                deleted.append($0.id)
                try await sending()
            },
            report: { [unowned self] in reports.append($0) }
        ))
    }

    private static func row(_ id: String = "q", _ change: [String: JSONValue] = [:]) -> JSONValue {
        .object(["id": .string(id), "threadId": "t", "state": "waiting", "waitingOn": ["kind": "thread-busy"],
                 "content": [["type": "text", "text": "Тест"]]].merging(change) { $1 })
    }

    private static let gone = APIError.http(status: 404, code: "invalid_request")

    private func loaded(_ rows: JSONValue...) async throws -> (server: Server, message: QueuedMessage) {
        let server = Server()
        server.rows = rows
        await server.store.load()
        return (server, try #require(server.store.messages.first))
    }

    @Test func messageBeingSentDoesNotComeBackForASecondTap() async throws {
        let (server, message) = try await loaded(Self.row())
        let (gate, open) = AsyncStream<Void>.makeStream()
        server.sending = { for await _ in gate { break } }
        let sending = Task { await server.store.sendNow(message) }
        while server.sent.isEmpty { await Task.yield() }
        server.rows = [Self.row("q", ["state": "claimed"])]
        await server.store.load()
        #expect(server.store.messages.isEmpty, "сервер ещё отдаёт строку, но её уже нажали")
        await server.store.sendNow(message)
        #expect(server.sent == ["q"])
        server.rows = []
        open.yield()
        await sending.value
        #expect(server.store.messages.isEmpty && server.reports.isEmpty)
    }

    @Test func errorIsSilentWhenTheMessageHasLeft() async throws {
        for error in [Self.gone, .network] {
            let (server, message) = try await loaded(Self.row())
            server.sending = { [unowned server] in
                server.rows = []
                throw error
            }
            await server.store.sendNow(message)
            #expect(server.store.messages.isEmpty && server.reports.isEmpty)
        }
    }

    @Test func refusedMessageReturnsWithItsReason() async throws {
        let refusal = APIError.http(status: 409, code: "queued_message_still_waiting")
        let (server, message) = try await loaded(Self.row())
        server.sending = { [unowned server] in
            server.rows = [Self.row("q", ["waitingOn": ["kind": "stopping"]])]
            throw refusal
        }
        await server.store.sendNow(message)
        #expect(server.store.messages.first?.note() == "Уйдёт, когда агент остановится")
        #expect(server.reports.isEmpty, "причина уже на строке")

        // Обычную очередь строка не поясняет, поэтому говорим словами.
        server.sending = { throw refusal }
        server.rows = [Self.row()]
        await server.store.sendNow(message)
        #expect(server.store.messages.map(\.id) == ["q"])
        #expect(server.reports == [refusal.message])
    }

    @Test func offlineTapKeepsTheMessage() async throws {
        let (server, message) = try await loaded(Self.row())
        server.isOffline = true
        server.sending = { throw APIError.network }
        await server.store.sendNow(message)
        #expect(server.store.messages.map(\.id) == ["q"])
        #expect(server.reports == ["Нет сети"])
    }

    @Test func deletingSaysWhenItIsTooLate() async throws {
        let (server, message) = try await loaded(Self.row())
        server.sending = { [unowned server] in
            server.rows = []
            throw Self.gone
        }
        await server.store.delete(message)
        #expect(server.deleted == ["q"])
        #expect(server.reports == ["Сообщение уже ушло агенту"])
    }

    @Test func lateAnswerDoesNotReplaceTheNewerOne() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        var calls = 0
        let store = QueueStore(threadId: "t", source: .init(load: { _ in
            calls += 1
            guard calls == 1 else { return [] }
            for await _ in gate { break }
            return [Self.row()].compactMap(QueuedMessage.init)
        }, send: { _ in }, delete: { _ in }, report: { _ in }))
        let slow = Task { await store.load() }
        while calls == 0 { await Task.yield() }
        await store.load()
        open.yield()
        _ = await slow.value
        #expect(store.messages.isEmpty)
    }

    @Test func burstOfEventsIsReadTwiceAndEndsWithTheLastOne() async throws {
        var calls = 0, rows: [JSONValue] = []
        let store = QueueStore(threadId: "t", source: .init(load: { _ in
            calls += 1
            return rows.compactMap(QueuedMessage.init)
        }, send: { _ in }, delete: { _ in }, report: { _ in }))
        store.refresh()
        while calls == 0 { await Task.yield() }
        rows = [Self.row()]
        for _ in 0..<20 { store.refresh() }
        while store.messages.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        try await Task.sleep(for: QueueStore.pause * 2)
        #expect(store.messages.map(\.id) == ["q"], "о последнем событии не забыли")
        #expect(calls == 2)
    }

    @Test func hungRequestDoesNotHoldTheNextOne() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        var calls = 0
        let store = QueueStore(threadId: "t", source: .init(load: { _ in
            calls += 1
            guard calls == 1 else { return [Self.row()].compactMap(QueuedMessage.init) }
            for await _ in gate { break }
            return []
        }, send: { _ in }, delete: { _ in }, report: { _ in }))
        store.refresh()
        while calls == 0 { await Task.yield() }
        store.refresh()
        while store.messages.isEmpty { try await Task.sleep(for: .milliseconds(20)) }
        #expect(store.messages.map(\.id) == ["q"])
        open.finish()
    }

    @Test func newMessageIsShownBeforeTheListArrives() async throws {
        let (gate, open) = AsyncStream<Void>.makeStream()
        var calls = 0
        let store = QueueStore(threadId: "t", source: .init(load: { _ in
            calls += 1
            for await _ in gate { break }
            return []
        }, send: { _ in }, delete: { _ in }, report: { _ in }))
        let stale = Task { await store.load() }
        while calls == 0 { await Task.yield() }
        let message = try #require(QueuedMessage(Self.row()))
        store.add(message)
        store.add(message)
        open.yield()
        _ = await stale.value
        #expect(store.messages.map(\.id) == ["q"], "список спросили раньше, чем сообщение встало в очередь")
    }

    @Test func rowExplainsWhatHoldsIt() throws {
        func note(_ change: [String: JSONValue]) throws -> String? { try #require(QueuedMessage(Self.row("q", change))).note() }
        #expect(try note([:]) == nil)
        #expect(try note(["waitingOn": .null]) == nil)
        #expect(try note(["waitingOn": ["kind": "interaction"]]) == "Агент ждёт ответа на вопрос")
        #expect(try note(["waitingOn": ["kind": "host-offline", "hostName": "MacBook Air"]]) == "Не на связи: MacBook Air")
        #expect(try note(["waitingOn": ["kind": "новое"]]) == nil)
        #expect(try note(["state": "claimed"]) == "Отправляется")
        #expect(try note(["state": "failed_exhausted", "waitingOn": ["kind": "stopping"]]) == "Не ушло")
    }
}
