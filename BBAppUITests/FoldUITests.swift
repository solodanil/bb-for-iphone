import XCTest

/// Длинный ход сворачивается в одну строку, и лента не должна остаться смотреть в пустоту. Свой шлюз на порту 43001: он забивает ленту.
final class FoldUITests: GatewayTestCase {
    override var port: Int { 43001 }

    @MainActor func testLongTurnFoldsInPlace() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Треды"].firstMatch.tap()
        XCTAssertTrue(text("Приложение bb для iPhone").waitForExistence(timeout: 30))
        text("Приложение bb для iPhone").tap()
        XCTAssertTrue(app.buttons["Действия с тредом"].waitForExistence(timeout: 30))
        let field = app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"]

        // История сверху и пропуск на 40 сообщений: лента длинная, и высота невидимой части известна только примерно.
        try await Task.sleep(for: .seconds(1))
        let older = app.buttons["Показать раньше"]
        for _ in 0..<12 where !(older.exists && older.isHittable) { app.swipeDown(velocity: .fast) }
        try await Task.sleep(for: .seconds(2))
        older.tap()
        try await Task.sleep(for: .seconds(2))
        app.swipeDown()
        try await Task.sleep(for: .seconds(1))
        if app.buttons["Вниз"].exists { app.buttons["Вниз"].tap() }
        try await mock("burst")
        try await mock("talk")
        try await Task.sleep(for: .seconds(3))

        // Нечётные проходы: агент закончил сам. Чётные: сообщение ушло посреди хода, потом стоп.
        continueAfterFailure = true
        for pass in 1...4 {
            if pass > 1 {
                field.tap()
                field.typeText("Дальше")
                app.buttons["Отправить"].tap()
                XCTAssertTrue(app.buttons["Остановить"].waitForExistence(timeout: 20), "проход \(pass): агент работает")
            }
            try await mock("long")
            try await mock("long")
            if pass > 1 { app.buttons["Вниз"].firstMatch.waitForExistence(timeout: 3) ? app.buttons["Вниз"].firstMatch.tap() : () }
            try await Task.sleep(for: .seconds(2))
            shot("8\(pass)-a-long")
            if pass.isMultiple(of: 2) {
                field.tap()
                field.typeText("Потом")
                app.buttons["Отправить в очередь"].tap()
                XCTAssertTrue(app.buttons["Сейчас"].waitForExistence(timeout: 20))
                app.buttons["Сейчас"].tap()
                app.buttons["Остановить"].tap()
            }
            try await mock("finish")
            let isVisible = text("Итог \(pass).").waitForExistence(timeout: 6)
            shot("8\(pass)-b-folded")
            XCTAssertTrue(isVisible && text("Итог \(pass).").isHittable, "проход \(pass): ответ виден")
        }
    }
}
