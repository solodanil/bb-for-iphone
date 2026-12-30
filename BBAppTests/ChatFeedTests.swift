import Foundation
import Testing
@testable import BBApp

struct ChatFeedTests {
    private func row(_ id: String, _ fields: [String: JSONValue]) -> TimelineRow { TimelineRow(.object(fields.merging(["id": .string(id)]) { $1 })) }

    private func step(_ id: String, _ status: String) -> TimelineRow { row(id, ["kind": "work", "workKind": "command", "status": .string(status), "command": "ls"]) }

    private func reply(_ id: String, at: Int = 0) -> TimelineRow {
        row(id, ["kind": "conversation", "role": "assistant", "text": "Текст", "createdAt": .int(at)])
    }

    @Test func stepsKeepTheirGroupWhenTheFirstOneEnds() {
        func ids(_ rows: [TimelineRow]) -> [String] { ChatFeed(rows: rows, isWorking: true).items.map(\.id) }
        #expect(ids([step("1", "pending")]).isEmpty, "идущий шаг виден только внизу")
        let before = ids([step("1", "pending"), step("2", "completed")])
        #expect(before == ids([step("1", "completed"), step("2", "completed")]) && before.count == 1)
        // Текст начинает новую группу.
        #expect(ids([step("1", "pending"), reply("2"), step("3", "completed")]) == ["2", "work-3"])
    }

    @MainActor @Test func wrappedLineStaysInItsListItem() {
        func shape(_ text: String) -> [String] {
            ChatMarkdown.blocks(from: text).map { block in
                switch block {
                case .list(let items): items.map { "\($0.marker) \($0.text)" }.joined(separator: "|")
                case .paragraph(let text): text
                default: "?"
                }
            }
        }
        #expect(shape("1. Первый\n   пункт\n2. Второй\nпункт") == ["1. Первый пункт|2. Второй пункт"])
        #expect(shape("- Пункт\n\nАбзац\nдальше") == ["• Пункт", "Абзац дальше"], "после пустой строки идёт новый абзац")
        #expect(shape("Абзац\n- Пункт") == ["Абзац", "• Пункт"])
    }

    @Test func answerKnowsWhenItWasWritten() {
        let feed = ChatFeed(rows: [reply("1", at: 5000)], isWorking: false)
        #expect(feed.items.last?.date == Date(timeIntervalSince1970: 5))
        let look = row("2", ["kind": "work", "workKind": "image-view", "status": "completed", "path": "/a.png", "threadId": "t", "startedAt": 7000])
        #expect(WorkStep(look)?.image?.date == Date(timeIntervalSince1970: 7))
    }
}
