import XCTest

/// Карточки, ссылки и файлы в ответе. Свой шлюз на порту 43005, запущенный с CARDS.
final class CardsUITests: GatewayTestCase {
    override var port: Int { 43005 }

    @MainActor func testCardsLinksAndFiles() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Треды"].firstMatch.tap()
        let row = text("Карточки")
        guard row.waitForExistence(timeout: 20) else { throw XCTSkip("Шлюз запущен без CARDS") }
        row.tap()
        continueAfterFailure = true

        // Форма внизу ответа: выбор попадает в поле ввода.
        XCTAssertTrue(app.webViews.staticTexts["Два вопроса"].waitForExistence(timeout: 40), "карточка нарисована")
        try await Task.sleep(for: .seconds(2))
        shot("k1-bottom")
        app.webViews.descendants(matching: .any)["Только команде"].firstMatch.tap()
        let field = app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"]
        for _ in 0..<20 where !((field.value as? String) ?? "").contains("Только команде") { try await Task.sleep(for: .milliseconds(250)) }
        XCTAssertTrue(((field.value as? String) ?? "").contains("Кому показать? Только команде"), "ответ в черновике")
        shot("k2-answer")

        try await scroll(to: text("Уведомления о вопросах"))
        shot("k3-task")
        // Схема прямо в тексте ответа, без карточки.
        try await scroll(to: app.webViews.images["Схема"].firstMatch)
        try await Task.sleep(for: .seconds(1))
        shot("k3-diagram")
        // Касание открывает схему на весь экран, там её можно приблизить.
        app.webViews.images["Схема"].firstMatch.tap()
        XCTAssertTrue(app.navigationBars["Схема"].waitForExistence(timeout: 10), "схема открылась")
        app.pinch(withScale: 3, velocity: 2)
        try await Task.sleep(for: .seconds(1))
        shot("k3-diagram-zoom")
        app.navigationBars["Схема"].buttons["Закрыть"].tap()
        XCTAssertTrue(app.navigationBars["Схема"].waitForNonExistence(timeout: 10), "вернулись в чат")
        try await scroll(to: app.webViews.staticTexts["Активность по неделям"])
        shot("k4-chart")
        try await theme("dark")
        shot("k5-chart-dark")
        try await scroll(to: app.webViews.images["Схема"].firstMatch)
        try await Task.sleep(for: .seconds(1))
        shot("k5-flow-dark")

        // Ссылка на файл из рабочей папки.
        try await scroll(to: app.links["таблице"])
        app.links["таблице"].tap()
        XCTAssertTrue(app.navigationBars["weekly.md"].waitForExistence(timeout: 15), "файл открылся")
        shot("k6-file")
        app.buttons["Закрыть"].tap()
        try await theme("light")

        // Картинки и просмотр на весь экран.
        let view = app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS 'full size'")).firstMatch
        try await scroll(to: view)
        try await Task.sleep(for: .seconds(2))
        shot("k7-images")
        view.tap()
        XCTAssertTrue(app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'close'")).firstMatch.waitForExistence(timeout: 10), "просмотр открылся")
        try await Task.sleep(for: .seconds(1))
        shot("k8-viewer")
        app.webViews.buttons.matching(NSPredicate(format: "label CONTAINS[c] 'close'")).firstMatch.tap()
        XCTAssertTrue(app.buttons["Треды"].waitForExistence(timeout: 10), "вернулись в чат")

        // Упоминание ведёт в другой тред.
        try await scroll(to: app.links["Идеи для рилсов из секунд года"], isUp: false)
        app.links["Идеи для рилсов из секунд года"].tap()
        XCTAssertTrue(app.staticTexts["Идеи для рилсов из секунд года"].waitForExistence(timeout: 15))
        shot("k9-thread")

        // Задача, открытая из чата, закрывается, когда из неё переходят в тред.
        app.buttons["Треды"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        row.tap()
        let task = app.buttons.matching(NSPredicate(format: "label CONTAINS 'BBI-22'")).firstMatch
        try await scroll(to: task)
        task.tap()
        let taskThread = app.buttons.matching(NSPredicate(format: "label CONTAINS 'Пуши: проверка'")).firstMatch
        XCTAssertTrue(taskThread.waitForExistence(timeout: 20), "задача открылась поверх чата")
        taskThread.tap()
        XCTAssertTrue(app.staticTexts["Идеи для рилсов из секунд года"].waitForExistence(timeout: 15))
        XCTAssertTrue(app.buttons["Поручить агенту"].waitForNonExistence(timeout: 5), "задача закрылась")
        XCTAssertTrue(app.buttons["Действия с тредом"].isHittable, "на экране чат")
        shot("k10-task-thread")
    }

    /// Карточка дорисовывается, когда подъезжает к экрану, поэтому листаем понемногу и ждём, пока высота устоится.
    @MainActor private func scroll(to element: XCUIElement, isUp: Bool = true) async throws {
        let screen = app.frame
        func isVisible() -> Bool { element.exists && (120...(screen.height * 0.72)).contains(element.frame.midY) }
        for step in 0..<40 where !isVisible() {
            // Рывок на медленной машине мог проскочить мимо: тогда возвращаемся.
            let isUp = element.exists ? element.frame.midY < screen.midY : (step < 25) == isUp
            let from = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: isUp ? 0.35 : 0.65))
            let to = app.coordinate(withNormalizedOffset: CGVector(dx: 0.02, dy: isUp ? 0.65 : 0.35))
            from.press(forDuration: 0.05, thenDragTo: to, withVelocity: .slow, thenHoldForDuration: 0.1)
            try await Task.sleep(for: .milliseconds(500))
        }
        XCTAssertTrue(isVisible(), "\(element) на экране")
    }
}
