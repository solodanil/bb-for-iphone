import Foundation
import Testing
@testable import BBApp

private func state(_ text: JSONValue, _ generation: String = "g1", status: String = "ready") -> JSONValue {
    ["threadId": "t", "generationId": .string(generation), "status": .string(status), "suggestion": text]
}

@MainActor struct SuggestionTests {
    @Test func onlyReadyTextIsShown() {
        #expect(Suggestion(state(" Мержи "))?.text == "Мержи")
        #expect(Suggestion(state("  ")) == nil)
        #expect(Suggestion(state(.null, status: "generating")) == nil)
        #expect(Suggestion(state("Мержи", status: "dismissed")) == nil)
    }

    @Test func takenSuggestionDoesNotComeBack() async throws {
        var answer = state("Мержи")
        var dismissed: [String] = []
        let store = SuggestionStore(threadId: "t", source: .init(load: { _ in Suggestion(answer) }, request: { _ in Suggestion(answer) },
                                                                 dismiss: { dismissed.append("\($0) \($1.generation)") }))
        await store.request()
        #expect(store.take() == "Мержи")
        #expect(store.current == nil && store.take() == nil)
        await store.refresh()
        #expect(store.current == nil, "сервер ещё не знает, что подсказку вставили")
        for _ in 0..<200 where dismissed.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(dismissed == ["t g1"])
        answer = state("Выкладывай", "g2")
        await store.refresh()
        #expect(store.current?.text == "Выкладывай")
    }

    @Test func lateAnswerDoesNotReplaceTheNewerOne() async {
        let (gate, open) = AsyncStream<Void>.makeStream()
        let store = SuggestionStore(threadId: "t", source: .init(load: { _ in Suggestion(state("Новая", "g2")) }, request: { _ in
            for await _ in gate { break }
            return Suggestion(state("Старая"))
        }, dismiss: { _, _ in }))
        let slow = Task { await store.request() }
        await Task.yield()
        await store.refresh()
        open.yield()
        await slow.value
        #expect(store.current?.text == "Новая")
    }

    @Test func missingPluginHidesTheSuggestion() async {
        var fails = false
        let store = SuggestionStore(threadId: "t", source: .init(load: { _ in
            if fails { throw APIError.http(status: 404, code: "not_found") }
            return Suggestion(state("Мержи"))
        }, request: { _ in nil }, dismiss: { _, _ in }))
        await store.refresh()
        #expect(store.current != nil)
        fails = true
        await store.refresh()
        #expect(store.current == nil)
    }
}
