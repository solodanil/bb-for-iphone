import XCTest

/// Поле ввода растёт вместе с текстом и не подпрыгивает. Свой шлюз на порту 43042.
final class ComposerUITests: GatewayTestCase {
    override var port: Int { 43042 }

    @MainActor func testGrowsWithoutJumping() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))

        let field = app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"]
        field.tap()
        let line = field.frame.height
        field.typeText("Слушай, посмотри поле ")

        // По букве: лишняя строка держалась до следующего нажатия, и поле на нём падало.
        var last = field.frame
        var expanded = false
        for letter in "ввода и его высоту" {
            field.typeText(String(letter))
            let frame = field.frame
            XCTAssertLessThanOrEqual(frame.minY, last.minY + 1, "поле опустилось на «\(letter)»")
            if frame.width > last.width + 20 {
                expanded = true
                XCTAssertEqual(frame.height, line, accuracy: 1, "раскрылось на одну строку")
            }
            last = frame
        }
        XCTAssertTrue(expanded, "длинный текст раскрывает поле")
        shot("k1-expanded")

        // Правка последнего слова не сжимает поле.
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 10))
        XCTAssertEqual(field.frame.width, last.width, accuracy: 1)

        field.typeText("\n")
        XCTAssertGreaterThan(field.frame.height, line * 1.8)
        shot("k2-newline")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 60))
        XCTAssertEqual(field.frame.height, line, accuracy: 1)
        XCTAssertLessThan(field.frame.width, last.width - 20, "пустое поле сжалось")
    }
}
