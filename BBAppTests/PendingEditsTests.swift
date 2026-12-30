import Foundation
import Testing
@testable import BBApp

struct PendingEditsTests {
    private func thread(_ fields: [String: JSONValue] = [:]) -> ThreadSummary {
        ThreadSummary(.object((["id": "a", "title": "Старое"] as [String: JSONValue]).merging(fields) { $1 }))!
    }

    private var edits: PendingEdits<ThreadSummary, [String: JSONValue]> { PendingEdits { $0.with($1) } }

    @Test func oldAnswerDoesNotRollBack() {
        var edits = edits
        let pin = edits.begin(["pinnedAt": 1], on: thread())
        #expect(edits.shown(thread()).isPinned, "сервер ещё не ответил")
        let known = edits.saved
        edits.save(pin)
        // Этот список запросили до ответа: о закреплении он не знает.
        edits.forget(known)
        #expect(edits.shown(thread()).isPinned)
        edits.forget(edits.saved)
        #expect(!edits.shown(thread()).isPinned, "а этот уже знает, и правда за ним")
    }

    @Test func refusalReturnsWhatServerHas() {
        var edits = edits
        let rename = edits.begin(["title": "Новое"], on: thread())
        let pin = edits.begin(["pinnedAt": 1], on: thread(["title": "Новое"]))
        edits.learn([thread(["title": "С компьютера"])])
        let old = edits.cancel(rename)
        #expect(old?.title == "С компьютера" && old?.isPinned == true, "вторая правка в силе")
        #expect(edits.cancel(pin)?.isPinned == false)
        #expect(edits.cancel(pin) == nil)
    }

    @Test func lastEditOfTheFieldWins() {
        var edits = edits
        let first = edits.begin(["title": "Раз"], on: thread())
        let second = edits.begin(["title": "Два"], on: thread(["title": "Раз"]))
        #expect(edits.shown(thread()).title == "Два")
        #expect(edits.cancel(first)?.title == "Два", "отказ первой вторую не трогает")
        #expect(edits.cancel(second)?.title == "Старое")
    }

    @Test func answerKnowsWhatWasSavedBeforeIt() {
        var edits = edits
        let first = edits.begin(["title": "Раз"], on: thread())
        edits.save(first)
        let known = edits.saved
        _ = edits.begin(["pinnedAt": 1], on: thread(["title": "Раз"]))
        let shown = edits.shown(thread(["title": "Поправил сервер"]), knowing: known)
        #expect(shown.title == "Поправил сервер" && shown.isPinned)
    }

    @Test func newAnswerInReadThreadIsStillUnread() {
        var edits = edits
        _ = edits.begin(["lastReadAt": 100], on: thread(["latestAttentionAt": 100, "lastReadAt": 0]))
        #expect(!edits.shown(thread(["latestAttentionAt": 100, "lastReadAt": 0])).isUnread)
        #expect(edits.shown(thread(["latestAttentionAt": 200, "lastReadAt": 0])).isUnread)
    }
}
