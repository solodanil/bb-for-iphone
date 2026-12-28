import XCTest

/// Формы плагинов: ключи для .env, поля MCP-сервера, подключение MCP и вызов инструмента. Шлюз запускают с аргументами `43052 forms`.
final class FormsUITests: GatewayTestCase {
    override var port: Int { 43052 }

    @MainActor func testFillsPluginForms() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()

        try await open("Ключи для карт")
        let save = app.buttons["Сохранить"]
        XCTAssertTrue(save.waitForExistence(timeout: 20))
        XCTAssertFalse(save.isEnabled, "без ключей сохранять нечего")
        try await Task.sleep(for: .seconds(1))
        shot("70-secrets")
        let first = app.secureTextFields["field-GEOCODER_API_KEY"]
        first.tap()
        first.typeText("geo-123")
        app.buttons["Показать GEOCODER_API_KEY"].tap()
        XCTAssertEqual(app.textFields["field-GEOCODER_API_KEY"].value as? String, "geo-123")
        try await Task.sleep(for: .seconds(1))
        shot("71-secrets-typing")
        // Кнопка клавиатуры ведёт к следующему ключу.
        app.textFields["field-GEOCODER_API_KEY"].typeText("\n")
        app.secureTextFields["field-PLACES_API_KEY"].typeText("places-456\n")
        try await theme("dark")
        shot("72-secrets-dark")
        try await theme("light")
        save.tap()
        XCTAssertTrue(save.waitForNonExistence(timeout: 20))
        try await expect("\"GEOCODER_API_KEY\":\"geo-123\"")
        try await expect("\"PLACES_API_KEY\":\"places-456\"")
        // Окно «Сохранить пароль?» закрывает приложение целиком и перехватывает касания.
        try await Task.sleep(for: .seconds(2))
        shot("72-secrets-sent")
        XCTAssertTrue(app.buttons["Треды"].firstMatch.isHittable, "iOS не должна предлагать сохранить ключ как пароль")

        try await open("Бронь через MCP")
        let send = app.buttons["Отправить"].firstMatch
        let guests = app.textFields["field-guests"]
        XCTAssertTrue(guests.waitForExistence(timeout: 20))
        guests.tap()
        guests.typeText("9")
        let email = app.textFields["field-email"]
        email.tap()
        email.typeText("me@example.com\n")
        option("Люкс").tap()
        try await Task.sleep(for: .seconds(1))
        shot("73-mcp-form")
        send.tap()
        XCTAssertTrue(text("Не больше 6").waitForExistence(timeout: 5), "ошибку видно до отправки")
        guests.tap()
        guests.typeText(XCUIKeyboardKey.delete.rawValue + "2")
        send.tap()
        XCTAssertTrue(guests.waitForNonExistence(timeout: 20))
        try await expect("\"room\":\"lux\"")
        try await expect("\"guests\":2")

        try await open("Подключить Linear")
        XCTAssertTrue(app.buttons["Подключить"].waitForExistence(timeout: 20))
        option("Только этот проект").tap()
        try await Task.sleep(for: .seconds(1))
        shot("74-mcp-connect")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Подключить"].waitForNonExistence(timeout: 20))
        try await expect("project-every")

        try await open("Отчёт через Codex")
        XCTAssertTrue(app.buttons["Разрешать всегда"].waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(1))
        shot("75-tool")
        app.buttons["Отклонить"].tap()
        XCTAssertTrue(app.buttons["Отклонить"].waitForNonExistence(timeout: 20))
        try await expect("decline")
    }

    @MainActor private func option(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    @MainActor private func open(_ title: String) async throws {
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Треды"].firstMatch.tap()
        app.buttons["Поиск"].firstMatch.tap()
        let search = app.textFields["Поиск"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.typeText(title)
        let row = app.buttons.matching(NSPredicate(format: "label CONTAINS %@", title)).firstMatch
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        XCTAssertTrue(app.buttons["Действия с тредом"].waitForExistence(timeout: 20))
    }
}
