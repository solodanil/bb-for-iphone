import XCTest

/// Поиск по активным тредам и по архиву. Свой шлюз на порту 43002.
final class SearchUITests: GatewayTestCase {
    override var port: Int { 43002 }

    @MainActor func testSearchReachesArchive() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Треды"].firstMatch.tap()

        // Общий поиск: активные отдельно, архив отдельно, и по названию, и по словам из сообщения.
        app.buttons["Поиск"].firstMatch.tap()
        let field = app.textFields["Поиск"]
        XCTAssertTrue(field.waitForExistence(timeout: 10))
        field.typeText("нарезк")
        XCTAssertTrue(app.staticTexts["В архиве"].waitForExistence(timeout: 10))
        for title in ["Идеи для рилсов", "Нарезка за прошлый год", "Музыка к ролику"] { XCTAssertTrue(text(title).exists, title) }
        XCTAssertTrue(text("Хочу собрать нарезку").waitForExistence(timeout: 5), "видно само сообщение, а не строка от прошлой буквы")
        shot("90-search-archive")
        text("Музыка к ролику").tap()
        XCTAssertTrue(app.buttons["Действия с тредом"].waitForExistence(timeout: 20), "открылся тред из архива")
        XCTAssertTrue(text("Музыка к ролику").exists)
        shot("91-archived-thread")

        // Поиск внутри архива.
        app.buttons["Треды"].firstMatch.tap()
        app.buttons["Ещё"].tap()
        app.buttons["Архив"].tap()
        XCTAssertTrue(text("Архивный тред 3").waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(1))
        shot("92-archive")
        let archive = app.searchFields["Поиск в архиве"]
        XCTAssertTrue(archive.waitForExistence(timeout: 10))
        archive.tap()
        archive.typeText("нарезк")
        XCTAssertTrue(text("Музыка к ролику").waitForExistence(timeout: 10))
        XCTAssertTrue(text("Нарезка за прошлый год").exists)
        XCTAssertFalse(text("Архивный тред 3").exists)
        try await Task.sleep(for: .seconds(1))
        shot("93-archive-search")
        try await theme("dark")
        shot("94-archive-search-dark")
        try await theme("light")
        archive.typeText("щщ")
        XCTAssertTrue(text("Ничего не нашлось").waitForExistence(timeout: 10))
        shot("95-archive-empty")
    }
}
