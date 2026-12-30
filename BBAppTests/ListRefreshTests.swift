import Foundation
import Testing
@testable import BBApp

struct ListRefreshTests {
    private let start = Date(timeIntervalSince1970: 1000)

    private func thread(_ id: String, _ fields: [String: JSONValue] = [:]) -> ThreadSummary {
        ThreadSummary(.object((["id": .string(id), "title": .string(id)] as [String: JSONValue]).merging(fields) { $1 }))!
    }

    @Test func projectsAreAskedOnceInAWhile() {
        var refresh = ProjectsRefresh()
        let asked = [0, 1, ProjectsRefresh.pause].map { refresh.begin(at: start + $0) }
        #expect(asked == [true, false, true], "после запуска сразу, а события о тредах проектов не касаются")
    }

    @Test func eventDuringTheRequestIsNotLost() {
        var refresh = ProjectsRefresh()
        _ = refresh.begin(at: start)
        refresh.need()
        let asked = [1, 2].map { refresh.begin(at: start + $0) }
        #expect(asked == [true, false], "ответ, который уже ехал, про это событие мог не знать")
    }

    @Test func failureIsRetriedSoonButNotEverySecond() {
        var refresh = ProjectsRefresh()
        _ = refresh.begin(at: start)
        refresh.failed(at: start)
        let asked = [1, ProjectsRefresh.retry].map { refresh.begin(at: start + $0) }
        #expect(asked == [false, true])
        refresh.need()
        refresh.failed(at: start + 11)
        let again = refresh.begin(at: start + 11)
        #expect(again, "неудача не отменяет просьбу")
    }

    @Test func sameListChangesNothing() async {
        let known = [thread("a"), thread("b")]
        #expect(await ThreadSummary.changes(in: [thread("a"), thread("b")], since: known) == nil)
        #expect(await ThreadSummary.changes(in: [], since: []) == nil)
    }

    @Test func everyDifferenceIsNoticed() async {
        let known = [thread("a"), thread("b")]
        let lists = [
            [thread("a"), thread("b", ["status": "active"])], [thread("b"), thread("a")], [thread("a")],
            [thread("a"), thread("b"), thread("c")], [thread("a"), thread("c")], [],
        ]
        for next in lists { #expect(await ThreadSummary.changes(in: next, since: known) == next) }
    }
}
