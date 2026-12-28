import Foundation
import Testing
@testable import BBApp

private let noon = Date(timeIntervalSince1970: 1_798_455_600)

private func claude(session: Int, left: TimeInterval = 2 * 3600, week: Int = 31, updated: Date = noon) throws -> UsageLimit {
    try #require(UsageLimit(["id": "c", "providerId": "claude", "providerName": "Claude", "status": "ok", "lastUpdatedAt": .string(updated.ISO8601Format()), "windows": [
        ["label": "Current session", "kind": "session", "usedPercent": .int(session), "resetsAt": .string(noon.addingTimeInterval(left).ISO8601Format())],
        ["label": "Weekly limit", "kind": "weekly", "usedPercent": .int(week), "resetsAt": .string(noon.addingTimeInterval(3 * 86400).ISO8601Format())],
    ]]))
}

struct LockWidgetTests {
    private func thread(_ id: String, waits: Bool = true, at: Int, hidden: Bool = false) -> JSONValue {
        ["id": .string(id), "title": .string("Тред " + id), "hasPendingInteraction": .bool(waits), "latestAttentionAt": .int(at), "visibility": hidden ? "hidden" : "visible"]
    }

    @Test func countsWaitingAndShowsTheLatest() {
        let face = WaitingFace([thread("a", at: 1), thread("b", at: 3), thread("c", waits: false, at: 9), thread("d", at: 8, hidden: true)])
        #expect(face.count == 2)
        #expect(face.threadId == "b")
        #expect(face.caption == "ждут ответа")
        #expect(WaitingFace([thread("a", at: 1)]).caption == "ждёт ответа")
        #expect(WaitingFace([]).title == nil)
        #expect(WaitingFace(.array((0..<11).map { thread("\($0)", at: $0) })).caption == "ждут ответа")
    }

    @Test func oldNumbersFadeAndLeaveAfterReset() throws {
        let limits = [try claude(session: 42)]
        let fresh = LimitsFace(limits, loadedAt: noon, at: noon)
        #expect(fresh.number == "42" && !fresh.isOld)
        let later = LimitsFace(limits, loadedAt: noon, at: noon.addingTimeInterval(3600))
        #expect(later.number == "42" && later.isOld)
        let reset = LimitsFace(limits, loadedAt: noon, at: noon.addingTimeInterval(2 * 3600))
        #expect(reset.number == "–", "лимит обновился, старая цифра врёт")
        #expect(reset.rings.week != nil)
        #expect(LimitsFace([], loadedAt: noon, at: noon).number == "–")
    }

    @Test func oldServerDataIsOldEvenIfJustLoaded() throws {
        #expect(LimitsFace([try claude(session: 42, updated: noon.addingTimeInterval(-7200))], loadedAt: noon, at: noon).isOld)
    }

    @Test func timelineCoversResetAndFading() {
        let reset = noon.addingTimeInterval(4000)
        let dates = LockSchedule.limits(from: noon, loadedAt: noon.addingTimeInterval(-100), resets: [reset, noon.addingTimeInterval(-5), noon.addingTimeInterval(86400)])
        #expect(dates.first == noon)
        #expect(dates.contains(reset) && dates.contains(noon.addingTimeInterval(3500)))
        #expect(dates == dates.sorted() && dates.allSatisfy { $0 >= noon })
        #expect(LockSchedule.waiting(from: noon, loadedAt: noon.addingTimeInterval(-4000)) == [noon])
    }

    @Test func linksSurviveTheTrip() {
        for link in [WidgetLink.usage, .thread("thr_a1")] { #expect(WidgetLink(link.url) == link) }
        #expect(WidgetLink(URL(string: "https://usage")!) == nil)
    }
}
