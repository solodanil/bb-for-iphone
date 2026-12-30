import Foundation
import Testing
@testable import BBApp

private let moscow = TimeZone(identifier: "Europe/Moscow")!
/// Суббота, 26 декабря 2026, 12:00 по Москве.
private let noon = Date(timeIntervalSince1970: 1_798_275_600)
private func at(_ minutes: Double) -> Date { noon.addingTimeInterval(minutes * 60) }
private func ms(_ minutes: Double) -> JSONValue { .int(Int(at(minutes).timeIntervalSince1970 * 1000)) }

private func payload(_ states: [WidgetState], refreshIn minutes: Double = 720) -> WidgetPayload {
    WidgetPayload(id: "buses", name: "Маршрутки", timeZone: moscow, states: states, refreshAt: at(minutes), isStale: false)
}

private func bus(_ minutes: Double) -> WidgetFace { WidgetFace(title: "До центра", hero: .until(at(minutes), then: nil, tone: .normal)) }

struct WidgetPayloadTests {
    @Test func readsEverythingThePluginSends() throws {
        let json: JSONValue = ["id": "a", "name": "А", "timeZone": "Europe/Moscow", "refreshAt": ms(60), "isStale": true, "entries": [
            ["at": ms(10), "view": ["title": "Позже", "empty": "Пусто"]],
            ["at": ms(0), "view": [
                "title": "Дела", "shortTitle": "Д", "side": "2", "hero": ["value": "38", "unit": "%", "note": "до вечера", "tone": "danger"],
                "rows": [["until": ms(5)], ["title": "Смета", "value": "3", "tone": "good", "check": ["action": "toggle", "args": ["id": 7], "done": true]], ["мусор": 1]],
                "chart": ["values": [1, .double(2.5), 0], "from": "пн", "highlight": 1], "progress": .double(1.4)
            ]]
        ]]
        let payload = try #require(WidgetPayload(json))
        #expect(payload.states.map(\.at) == [at(0), at(10)], "состояния по порядку")
        #expect(payload.isStale)
        let face = payload.states[0].face
        #expect(face.hero == .value("38", unit: "%", note: "до вечера", tone: .danger))
        #expect(face.rows == [.until(at(5)), .text("Смета", value: "3", tone: .good, check: .init(action: "toggle", args: ["id": 7], isDone: true))])
        #expect(face.chart == .init(values: [1, 2.5, 0], from: "пн", to: nil, highlight: 1))
        #expect(face.progress == 1)
        #expect(payload.face(at: at(-5))?.title == "Дела")
        #expect(payload.face(at: at(11))?.title == "Позже")
    }

    @Test func savedAnswerGetsOld() {
        var saved = payload([WidgetState(at: noon, face: bus(5))], refreshIn: 60)
        #expect(!saved.isOld(at: at(59), isCached: true) && saved.isOld(at: at(60), isCached: true))
        #expect(!saved.isOld(at: at(61), isCached: false), "свежий ответ не бледнеет, даже если iOS обновит виджет позже")
        saved.isStale = true
        #expect(saved.isOld(at: noon, isCached: false), "плагин сам не получил новых данных")
    }

    @Test func rejectsAnswerWithoutStates() {
        #expect(WidgetPayload(["id": "a", "name": "А", "entries": []]) == nil)
        #expect(WidgetInfo.list(["widgets": [["id": "a", "name": "А"], ["id": "b"]]]).map(\.id) == ["a"])
    }
}

struct WidgetClockTests {
    private func figure(_ minutes: Double, then: Double? = nil, isSmall: Bool = false, counts: Bool = true) -> WidgetFigure {
        WidgetFigure(.until(at(minutes), then: then.map(at), tone: .normal), clock: WidgetClock(now: noon, timeZone: moscow, countsMinutes: counts), isSmall: isSmall)
    }

    @Test func countsMinutesDown() {
        #expect(figure(6).value == "6")
        #expect(figure(6).unit == "мин")
        #expect(figure(6).note == "в 12:06")
        #expect(figure(5.2).value == "6")
        #expect(figure(6, then: 14, isSmall: true).note == "12:06, потом 12:14")
        #expect(figure(0).value == "Сейчас")
        #expect(figure(-0.5).unit == nil)
    }

    @Test func farEventsShowTheirTime() {
        #expect(figure(80).value == "13:20")
        #expect(figure(80).note == "через 1 ч 20 мин")
        #expect(figure(120).note == "через 2 ч")
    }

    @Test func withoutMinuteFramesShowsOnlyTime() {
        #expect(figure(6, counts: false).value == "12:06")
        #expect(figure(6, counts: false).note == nil)
        #expect(figure(6, then: 14, isSmall: true, counts: false).note == "потом 12:14")
    }
}

struct WidgetScheduleTests {
    @Test func changesEveryMinuteAndAtEachState() {
        let start = at(0.5)
        let schedule = WidgetSchedule(payload([WidgetState(at: at(0), face: bus(6)), WidgetState(at: at(7), face: bus(300))]), from: start)
        #expect(schedule.frames.first?.date == start)
        #expect(schedule.frames[1].date == at(1), "шаг по минутам на часах")
        #expect(schedule.frames.first { $0.date == at(6) }?.face == bus(6))
        #expect(schedule.frames.first { $0.date == at(7) }?.face == bus(300))
        #expect(schedule.frames.count == 122)
        #expect(schedule.frames.count { $0.countsMinutes } == 121)
        #expect(schedule.frames.last?.countsMinutes == false)
        #expect(schedule.next == at(110.5))
    }

    @Test func laterStatesStayWithoutMinutes() {
        let schedule = WidgetSchedule(payload([WidgetState(at: at(0), face: bus(6)), WidgetState(at: at(400), face: bus(500))]), from: noon)
        #expect(schedule.frames.last == .init(date: at(400), face: bus(500), countsMinutes: false))
    }

    @Test func plainWidgetHasOneFrame() {
        let face = WidgetFace(title: "Лимит", hero: .value("38", unit: "%", note: nil, tone: .normal))
        let schedule = WidgetSchedule(payload([WidgetState(at: at(0), face: face)], refreshIn: 1), from: noon)
        #expect(schedule.frames.count == 1)
        #expect(schedule.next == at(15), "не чаще раза в 15 минут")
    }
}

@Suite(.serialized) struct SharedAccessTests {
    private let store = KeychainStore(service: "SoloSystems.BBApp.tests.update")

    @Test func updateNeverBringsBackAnErasedKey() throws {
        store.clear()
        let device = DeviceCredential(credential: "k", machineId: "m", server: URL(string: "https://demo.getbb.app")!, apex: PairingRequest.defaultApex)
        store.update(StoredAccess(device: device))
        #expect(store.load() == nil)
        try store.save(StoredAccess(device: device))
        let session = ServerSession(name: "a", value: "b", domain: "getbb.app", expiresAt: noon)
        store.update(StoredAccess(device: device, session: session))
        #expect(store.load()?.session == session)
        store.clear()
    }
}
