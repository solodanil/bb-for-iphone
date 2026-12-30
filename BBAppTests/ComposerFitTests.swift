import Testing
import UIKit
@testable import BBApp

@MainActor struct ComposerFitTests {
    private let font = UIFont.systemFont(ofSize: 17)
    private let width: CGFloat = 362
    private var field: CGFloat { width - ComposerFit.side * 2 }
    private var room: CGFloat { width - ComposerFit.leading - ComposerFit.trailing }

    private func expands(_ text: String, after: Bool = false) -> Bool {
        ComposerFit.needsExpansion(text, width: width, wasExpanded: after, font: font)
    }

    private func measured(_ text: String) -> CGFloat { (text as NSString).size(withAttributes: [.font: font]).width }

    @Test func expandsBeforeTheLineWraps() {
        let sentence = "Слушай, посмотри поле ввода и его высоту"
        let first = sentence.indices.map { String(sentence[...$0]) }.first { expands($0) }
        let text = try! #require(first)
        #expect(measured(text) > room - 5)
        #expect(measured(text.dropLast().trimmingCharacters(in: .whitespaces)) <= room)
    }

    @Test func editingTheLastWordDoesNotCollapse() {
        let text = "Слушай, посмотри поле ввода и его"
        #expect(expands(text))
        #expect(!expands(String(text.dropLast(4))))
        #expect(expands(String(text.dropLast(4)), after: true))
        #expect(!expands("Слушай, посмотри", after: true))
    }

    @Test func newlineAlwaysExpandsAndTrailingSpacesDoNot() {
        #expect(expands("а\n"))
        #expect(!expands("Слушай, посмотри поле" + String(repeating: " ", count: 40)))
        #expect(!expands(""))
        #expect(!ComposerFit.needsExpansion("Черновик", width: 0, wasExpanded: false, font: font))
    }

    @Test func countsLines() {
        #expect(ComposerFit.lines("", width: field, font: font) == 1)
        #expect(ComposerFit.lines("Слушай, посмотри поле ввода и его", width: field, font: font) == 1)
        #expect(ComposerFit.lines("а\n", width: field, font: font) == 2)
        #expect(ComposerFit.lines("а\nб\nв", width: field, font: font) == 3)
        #expect(ComposerFit.lines(String(repeating: "слово ", count: 500), width: field, font: font) == ComposerFit.maxLines)
    }

    /// Высоты самого TextField, снятые в симуляторе.
    @Test(arguments: [(1, 22), (2, 46), (3, 69), (5, 116)] as [(Int, CGFloat)]) func heightMatchesTheField(count: Int, height: CGFloat) {
        let body = UIFont.preferredFont(forTextStyle: .body, compatibleWith: UITraitCollection(preferredContentSizeCategory: .large))
        let text = Array(repeating: "а", count: count).joined(separator: "\n")
        #expect(ComposerFit.maxHeight(text, width: field, font: body) == height)
    }

    /// Курсору нужно место над строкой, но прокрученный текст не должен вылезать из поля.
    @Test func clipsOnlyScrolledText() {
        #expect(!CaretRoom.clips(content: 22, height: 22, line: 20))
        #expect(!CaretRoom.clips(content: 24, height: 22, line: 20))
        #expect(CaretRoom.clips(content: 210, height: 187, line: 20))
    }
}
