import Observation
import Testing
@testable import BBApp

@MainActor struct ChatFieldTests {
    @Test func chatHearsOnlyWhetherTheFieldIsEmpty() {
        let field = ChatField()
        final class Count { var value = 0 }
        let count = Count()
        func watch() { withObservationTracking { _ = field.isEmpty } onChange: { MainActor.assumeIsolated { count.value += 1 } } }
        watch()
        field.text = "П"
        #expect(!field.isEmpty && count.value == 1)
        watch()
        field.text = "Привет"
        #expect(count.value == 1, "следующие буквы чат не будят")
        field.text = ""
        #expect(field.isEmpty && count.value == 2)
    }

    @Test func rowIgnoresTheNewClosureOfTheSameEditing() {
        let item = ChatItem(id: "a", content: .assistant(text: "Ответ", isFinal: true))
        func row(_ item: ChatItem, isStreaming: Bool = false, edit: ((MessageEdit) -> Void)? = nil) -> ChatItemView {
            ChatItemView(item: item, isStreaming: isStreaming, edit: edit)
        }
        #expect(row(item, edit: { _ in }) == row(item, edit: { _ in }))
        #expect(row(item, edit: { _ in }) != row(item), "правка стала недоступна, и пункт меню уходит")
        #expect(row(item) != row(item, isStreaming: true))
        #expect(row(item) != row(ChatItem(id: "a", content: .assistant(text: "Ответ длиннее", isFinal: true))))
    }
}
