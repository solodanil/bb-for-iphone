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

    /// Палец в набранном тексте двигает курсор, а не открывает список тредов.
    @MainActor func testDraggingInTextKeepsChat() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))

        let field = app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"]
        field.tap()
        field.typeText("Слушай, посмотри поле")
        let place = field.frame
        let from = field.coordinate(withNormalizedOffset: CGVector(dx: 0.1, dy: 0.5))
        let to = field.coordinate(withNormalizedOffset: CGVector(dx: 1, dy: 0.5))
        for hold in [0.05, 0.7] {
            from.press(forDuration: hold, thenDragTo: to)
            // Список, открываясь, прячет клавиатуру.
            XCTAssertFalse(app.keyboards.firstMatch.waitForNonExistence(timeout: 1), "свайп открыл список")
            XCTAssertEqual(field.frame.minX, place.minX, accuracy: 1)
        }
    }
}
