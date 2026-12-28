import Foundation
import Testing
@testable import BBApp

struct MessageEditTests {
    private func row(_ change: [String: JSONValue] = [:]) -> TimelineRow {
        let fields: [String: JSONValue] = [
            "id": "r", "threadId": "t", "kind": "conversation", "role": "user", "initiator": "user", "text": "Собери", "mentions": [],
            "sourceSeqStart": 12, "sourceSeqEnd": 14, "turnRequest": ["kind": "message", "status": "accepted", "isGrouped": false],
        ]
        return TimelineRow(.object(fields.merging(change) { $1 }))
    }

    @Test func sentMessageKeepsItsFiles() throws {
        let edit = try #require(row(["attachments": [
            "imageUrls": [], "localImagePaths": ["1.jpg"], "localFilePaths": ["2.pdf"],
            "localFileDetails": [["path": "2.pdf", "name": "Смета.pdf", "sizeBytes": 10]],
        ]]).edit)
        #expect(edit.target == .sent(sequence: 12))
        #expect(edit.text == "Собери" && edit.hasFiles)
        #expect(edit.input("Проверь") == [["type": "text", "text": "Проверь", "mentions": []], ["type": "localImage", "path": "1.jpg"],
                                          ["type": "localFile", "path": "2.pdf", "name": "Смета.pdf", "sizeBytes": 10]])
    }

    @Test func onlyOwnAcceptedMessagesAreEditable() {
        #expect(row(["initiator": "agent"]).edit == nil)
        #expect(row(["senderThreadId": "other"]).edit == nil)
        #expect(row(["role": "assistant"]).edit == nil)
        #expect(row(["turnRequest": ["kind": "steer", "status": "accepted", "isGrouped": false]]).edit == nil)
        #expect(row(["turnRequest": ["kind": "message", "status": "pending", "isGrouped": false]]).edit == nil)
        #expect(row(["turnRequest": ["kind": "message", "status": "accepted", "isGrouped": true]]).edit == nil)
        #expect(row(["attachments": ["imageUrls": ["https://example.com/a.png"]]]).edit == nil)
    }

    @Test func messageAfterStoppedAnswerIsNotEditable() {
        let stop = TimelineRow(["id": "stop", "threadId": "t", "kind": "system", "systemKind": "operation", "operationKind": "thread-interrupted",
                                "title": "Stopped manually", "status": "interrupted", "sourceSeqStart": 15, "sourceSeqEnd": 15])
        let answer = TimelineRow(["id": "a", "threadId": "t", "kind": "conversation", "role": "assistant", "text": "Готово", "sourceSeqStart": 20, "sourceSeqEnd": 20])
        let rows = [row(["id": "1"]), stop, row(["id": "2", "sourceSeqStart": 17]), answer, row(["id": "3", "sourceSeqStart": 21])]
        let items = ChatFeed(rows: rows, isWorking: false).items.filter(\.isUser)
        #expect(items.map { $0.edit != nil } == [true, false, true])
    }

    @Test func mentionsFollowTheirText() {
        let content: [JSONValue] = [["type": "text", "text": "👋 @a и @b", "mentions": [["start": 3, "end": 5, "resource": "a"], ["start": 8, "end": 10, "resource": "b"]]]]
        let edit = MessageEdit(threadId: "t", target: .sent(sequence: 1), content: content)
        #expect(edit.input("👋 @a и @b") == content)
        #expect(edit.input("Смотри, @b") == [["type": "text", "text": "Смотри, @b", "mentions": [["start": 8, "end": 10, "resource": "b"]]]])
    }

    @Test func queuedMessageKeepsHiddenPartsAndExplainsItself() throws {
        var calendar = Calendar(identifier: .gregorian)
        calendar.timeZone = .gmt
        let now = Date(timeIntervalSince1970: 1_798_372_800) // 27 декабря 2026, 12:00
        func message(_ change: [String: JSONValue]) throws -> QueuedMessage {
            let fields: [String: JSONValue] = [
                "id": "q", "threadId": "t", "editable": true, "updatedAt": 5, "state": "scheduled",
                "content": [["type": "text", "text": "Служебное", "visibility": "agent-only"], ["type": "text", "text": "Утром"], ["type": "localImage", "path": "1.jpg", "text": ""]],
            ]
            return try #require(QueuedMessage(.object(fields.merging(change) { $1 })))
        }
        let later = try message(["sendAt": .int(1_798_448_400_000)])
        #expect(later.text == "Утром")
        #expect(later.note(now: now, calendar) == "Уйдёт завтра в 9:00")
        #expect(later.edit?.input("Вечером") == [["type": "text", "text": "Служебное", "visibility": "agent-only"], ["type": "text", "text": "Вечером", "mentions": []],
                                                 ["type": "localImage", "path": "1.jpg", "text": ""]])
        #expect(try message([:]).note(now: now, calendar) == nil)
        #expect(try message(["state": "failed_exhausted"]).note(now: now, calendar) == "Не ушло")
        #expect(try message(["editable": false]).edit == nil)
    }
}
