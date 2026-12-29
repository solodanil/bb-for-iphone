import XCTest

/// Модель выбирают удержанием «Отправить». Свой шлюз на порту 43061.
final class ModelUITests: GatewayTestCase {
    override var port: Int { 43061 }

    private var field: XCUIElement { app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"] }
    private var panel: XCUIElement { app.descendants(matching: .any)["model-panel"].firstMatch }
    private func button(_ part: String) -> XCUIElement { app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", part)).firstMatch }

    @MainActor private func start() {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
    }

    @MainActor private func hold() {
        app.buttons["Отправить"].firstMatch.press(forDuration: 0.7)
        XCTAssertTrue(panel.waitForExistence(timeout: 5), "панель открылась")
        XCTAssertTrue(button("Opus 5.6").waitForExistence(timeout: 5), "модели загрузились")
    }

    @MainActor private func received() async throws -> [String] { try await state()["received"] as? [String] ?? [] }

    @MainActor func testNewThread() async throws {
        start()
        try await theme("light")
        field.tap()
        field.typeText("Собери сводку за неделю")
        let before = try await received().count
        hold()
        XCTAssertTrue(button("Доступ").isHittable, "всё поместилось над клавиатурой")
        sleep(1)
        shot("m1-new-light")
        let after = try await received().count
        XCTAssertEqual(before, after, "удержание ничего не отправляет")

        button("Codex").tap()
        XCTAssertTrue(button("GPT-6.2-Sol").waitForExistence(timeout: 5))
        shot("m2-codex")
        button("Grok").tap()
        XCTAssertTrue(text("Агент не установлен").waitForExistence(timeout: 5))
        shot("m3-grok")
        button("Codex").tap()
        button("GPT-6.2-Sol").tap()
        XCTAssertTrue(button("GPT-6.2-Sol").isSelected)
        button("Доступ").tap()
        XCTAssertTrue(button("Полный").waitForExistence(timeout: 5))
        sleep(1)
        shot("m4-access")
        button("Полный").tap()
        XCTAssertTrue(button("Доступ").waitForExistence(timeout: 5))

        // Касание мимо закрывает и ничего не нажимает под собой.
        app.coordinate(withNormalizedOffset: .init(dx: 0.1, dy: 0.2)).tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))
        XCTAssertTrue(app.buttons["Отправить"].firstMatch.exists)

        app.buttons["Отправить"].firstMatch.tap()
        try await expect("\"model\":\"gpt-6.2-sol\"")
        try await expect("\"permissionMode\":\"full\"")
        try await expect("\"providerId\":\"codex\"")
    }

    @MainActor func testChat() async throws {
        start()
        app.buttons["Треды"].firstMatch.tap()
        let row = text("Влог о походе в горы")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        row.tap()
        XCTAssertTrue(app.buttons["Отправить"].firstMatch.waitForNonExistence(timeout: 5))
        sleep(1)
        field.tap()
        field.typeText("Добавь ещё три")
        try await theme("light")
        hold()
        XCTAssertFalse(button("Codex").exists, "агента в начатом треде не сменить")
        sleep(1)
        shot("m5-chat-light")
        app.descendants(matching: .any)["effort"].firstMatch.coordinate(withNormalizedOffset: .init(dx: 0.08, dy: 0.75)).tap()
        XCTAssertEqual(app.descendants(matching: .any)["effort"].firstMatch.value as? String, "Низкое")
        button("Быстрый режим").tap()
        try await theme("dark")
        shot("m6-chat-dark")
        button("Другие модели").tap()
        XCTAssertTrue(button("Opus 5.5").waitForExistence(timeout: 5))
        sleep(1)
        shot("m7-others-dark")
        button("Назад").tap()
        let target = button("Sonnet 5.6")
        XCTAssertTrue(target.waitForExistence(timeout: 5))
        sleep(1)
        // Место запоминаем числом: пока панель закрыта, строки нет.
        let end = app.coordinate(withNormalizedOffset: .zero).withOffset(.init(dx: target.frame.midX, dy: target.frame.midY))
        app.coordinate(withNormalizedOffset: .init(dx: 0.05, dy: 0.2)).tap()
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5))

        // Одним движением: удержать, довести до модели, отпустить.
        app.buttons["Отправить"].firstMatch.coordinate(withNormalizedOffset: .init(dx: 0.5, dy: 0.5))
            .press(forDuration: 0.8, thenDragTo: end, withVelocity: .slow, thenHoldForDuration: 0.3)
        XCTAssertTrue(panel.waitForNonExistence(timeout: 5), "выбор закрыл панель")
        app.buttons["Отправить"].firstMatch.tap()
        try await expect("\"model\":\"claude-sonnet-5-6\"")
        try await expect("\"reasoningLevel\":\"low\"")
        try await expect("\"serviceTier\":\"fast\"")
        try await theme("light")
    }
}
