import XCTest

/// Правка сообщений и отправка запланированного. Свой шлюз на порту 43024.
final class EditingUITests: GatewayTestCase {
    override var port: Int { 43024 }

    @MainActor func testEditsQueuedAndSentMessages() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Треды"].firstMatch.tap()
        XCTAssertTrue(text("Приложение bb для iPhone").waitForExistence(timeout: 20))
        text("Приложение bb для iPhone").tap()

        // Правка в очереди. Набранный черновик после неё возвращается.
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        field.tap()
        field.typeText("Обнови задачи")
        app.buttons["Отправить в очередь"].tap()
        XCTAssertTrue(app.buttons["Сейчас"].waitForExistence(timeout: 20))
        field.typeText("Черновик")
        queued("Обнови задачи").tap()
        XCTAssertTrue(app.buttons["Сохранить"].waitForExistence(timeout: 10))
        try await expect("\"hold\":\"POST\"")
        field.typeText(" и позови")
        shot("e1-edit-queued")
        app.buttons["Сохранить"].tap()
        XCTAssertTrue(queued("Обнови задачи и позови").waitForExistence(timeout: 20))
        XCTAssertEqual(field.value as? String, "Черновик")
        try await expect("\"saved\":\"Обнови задачи и позови\"")
        try await expect("\"hold\":\"DELETE\"")

        // Запланированное уходит сразу.
        try await mock("schedule")
        XCTAssertTrue(queued("Проверь сборку утром").waitForExistence(timeout: 20))
        XCTAssertTrue(queued("Уйдёт завтра в").exists)
        shot("e2-scheduled")
        app.buttons.matching(identifier: "Сейчас").element(boundBy: 1).tap()
        XCTAssertTrue(queued("Проверь сборку утром").waitForNonExistence(timeout: 20))
        // Сервер отправляет секунду и всё это время держит сообщение в очереди.
        try await Task.sleep(for: .milliseconds(500))
        XCTAssertFalse(queued("Проверь сборку утром").exists, "нажатая строка не возвращается")
        try await expect("\"sentNow\":\"Проверь сборку утром\"")

        // Правка отправленного: отмена ничего не меняет, отправка стирает всё после него.
        let bubble = app.staticTexts["Проверь сборку утром"]
        XCTAssertTrue(bubble.waitForExistence(timeout: 20))
        try await startEditing(bubble)
        shot("e3-edit-sent")
        app.buttons["Не менять"].tap()
        XCTAssertEqual(field.value as? String, "Черновик")
        try await startEditing(bubble)
        field.typeText(" и вечером")
        try await theme("dark")
        shot("e4-edit-sent-dark")
        try await theme("light")
        app.buttons["Отправить заново"].tap()
        XCTAssertTrue(app.staticTexts["Проверь сборку утром и вечером"].waitForExistence(timeout: 20))
        XCTAssertTrue(bubble.waitForNonExistence(timeout: 10))
        try await expect("\"edited\":\"Проверь сборку утром и вечером\"")
        XCTAssertEqual(field.value as? String, "Черновик")
        try await Task.sleep(for: .seconds(1))
        shot("e5-resent")
    }

    @MainActor private var field: XCUIElement { app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"] }

    @MainActor private func queued(_ part: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    @MainActor private func startEditing(_ bubble: XCUIElement) async throws {
        try await Task.sleep(for: .seconds(1))
        bubble.press(forDuration: 1)
        XCTAssertTrue(app.buttons["Изменить"].waitForExistence(timeout: 10))
        // Касание во время раскрытия меню система пропускает.
        try await Task.sleep(for: .seconds(1))
        app.buttons["Изменить"].tap()
        XCTAssertTrue(app.buttons["Отправить заново"].waitForExistence(timeout: 10))
    }
}
