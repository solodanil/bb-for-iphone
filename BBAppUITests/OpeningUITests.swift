import XCTest

/// Где стоит лента при заходе в чат. Свой шлюз на порту 43003.
final class OpeningUITests: GatewayTestCase {
    override var port: Int { 43003 }

    @MainActor func testChatOpensWhereReadingStarts() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Треды"].firstMatch.tap()
        continueAfterFailure = true

        // Всё прочитано: самый низ.
        try await open("Приложение bb для iPhone")
        shot("a1-read-bottom")
        XCTAssertTrue(isOnScreen("Рисует список тредов"), "прочитанный чат внизу")
        XCTAssertFalse(app.buttons["Вниз"].exists)

        // Есть длинный непрочитанный ответ: его начало.
        try await list()
        try await open("Влог о походе в горы")
        shot("a2-unread-start")
        XCTAssertTrue(isOnScreen("Начало влога"), "видно начало непрочитанного")
        XCTAssertFalse(isOnScreen("Конец влога"))
        XCTAssertTrue(app.buttons["Вниз"].exists, "ниже есть продолжение")

        // Второй раз он уже прочитан: низ.
        try await list()
        try await open("Влог о походе в горы")
        shot("a3-read-again")
        XCTAssertTrue(isOnScreen("Конец влога"), "прочитанный чат внизу")

        // Ответ в открытом треде пришёл, пока на экране список. Шлюз считает тред прочитанным ещё пять секунд.
        try await list()
        try await open("Приложение bb для iPhone")
        try await list()
        try await Task.sleep(for: .seconds(6))
        try await mock("report")
        try await Task.sleep(for: .seconds(2))
        shot("a4-list-unread")
        app.swipeLeft()
        try await Task.sleep(for: .seconds(2))
        shot("a5-unread-live")
        XCTAssertTrue(isOnScreen("Начало отчёта"), "видно начало нового ответа")
        XCTAssertFalse(isOnScreen("Конец отчёта"))
    }
}

/// Лента не прыгает, пока её не трогают. Свой шлюз на порту 43004.
final class FeedPlaceUITests: GatewayTestCase {
    override var port: Int { 43004 }

    /// Раскрытие шагов, история сверху и ответ, пришедший в фоне: лента не прыгает.
    @MainActor func testFeedKeepsItsPlace() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Треды"].firstMatch.tap()
        try await open("Приложение bb для iPhone")
        continueAfterFailure = true

        // Лента стоит внизу: раскрытая строка не должна уехать из-под пальца.
        let work = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Выполнил 6 команд'")).firstMatch
        let before = work.frame.minY
        work.tap()
        try await Task.sleep(for: .seconds(1))
        shot("b1-expanded")
        XCTAssertEqual(work.frame.minY, before, accuracy: 3, "раскрытая строка на месте")
        work.tap()
        try await Task.sleep(for: .seconds(1))

        let older = app.buttons["Показать раньше"]
        for _ in 0..<12 where !(older.exists && older.isHittable) { app.swipeDown(velocity: .fast) }
        try await Task.sleep(for: .seconds(2))
        // Первое сообщение под кнопкой: после загрузки истории оно остаётся на той же высоте.
        let anchor = app.staticTexts.allElementsBoundByIndex.filter { $0.isHittable && $0.frame.minY > older.frame.maxY && $0.label.count > 12 }.first
        let label = try XCTUnwrap(anchor?.label)
        let place = try XCTUnwrap(anchor?.frame.minY)
        shot("b2-before-history")
        older.tap()
        try await Task.sleep(for: .seconds(2))
        shot("b3-after-history")
        XCTAssertEqual(app.staticTexts[label].firstMatch.frame.minY, place, accuracy: 3, "история не сдвинула «\(label)»")

        // Ответ пришёл, пока приложение свёрнуто.
        XCTAssertTrue(app.buttons["Вниз"].exists)
        if app.buttons["Вниз"].exists { app.buttons["Вниз"].tap() }
        // Шлюз считает открытый тред прочитанным ещё пять секунд.
        try await Task.sleep(for: .seconds(6))
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(2))
        try await mock("report")
        try await Task.sleep(for: .seconds(1))
        app.activate()
        try await Task.sleep(for: .seconds(5))
        shot("b4-back-from-background")
        XCTAssertTrue(isOnScreen("Начало отчёта"), "после фона видно начало нового ответа")
        XCTAssertFalse(isOnScreen("Конец отчёта"))

        // Отправили снизу: лента едет за длинным ответом.
        app.buttons["Вниз"].tap()
        try await Task.sleep(for: .seconds(1))
        let field = app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"]
        field.tap()
        field.typeText("Дальше")
        app.buttons["Отправить"].tap()
        XCTAssertTrue(app.buttons["Остановить"].waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(1))
        try await mock("report")
        try await Task.sleep(for: .seconds(2))
        shot("b5-follows-answer")
        XCTAssertFalse(app.buttons["Вниз"].exists, "лента идёт за ответом")

        // Агент закончил, пока человек читает его шаги выше: они не сворачиваются из-под глаз.
        field.tap()
        field.typeText("Ещё")
        app.buttons["Отправить"].tap()
        XCTAssertTrue(app.buttons["Остановить"].waitForExistence(timeout: 20))
        try await mock("long")
        try await Task.sleep(for: .seconds(2))
        app.swipeDown()
        try await Task.sleep(for: .seconds(2))
        let step = app.staticTexts.allElementsBoundByIndex.filter { $0.isHittable && $0.label.hasPrefix("Длинный ответ") }.first
        // Подпись длиннее 128 знаков XCTest в запросе не принимает.
        let stepLabel = try XCTUnwrap(step?.label.split(separator: ".").first.map { "\($0)." })
        let stepPlace = try XCTUnwrap(step?.frame.minY)
        shot("b6-reading-steps")
        try await mock("finish")
        try await Task.sleep(for: .seconds(3))
        shot("b7-finished-above")
        let kept = app.staticTexts.matching(NSPredicate(format: "label BEGINSWITH %@", stepLabel)).firstMatch
        XCTAssertTrue(kept.exists, "шаги остались")
        if kept.exists { XCTAssertEqual(kept.frame.minY, stepPlace, accuracy: 3, "конец хода не сдвинул «\(stepLabel)»") }
        app.buttons["Вниз"].tap()
        try await Task.sleep(for: .seconds(2))
        shot("b8-folded-at-bottom")
        XCTAssertFalse(kept.exists, "внизу ход свернулся")
        XCTAssertFalse(app.buttons["Вниз"].exists)
    }
}

private extension GatewayTestCase {
    @MainActor func list() async throws {
        app.buttons["Треды"].firstMatch.tap()
        try await Task.sleep(for: .seconds(1))
    }

    @MainActor func open(_ title: String) async throws {
        XCTAssertTrue(text(title).waitForExistence(timeout: 20))
        text(title).tap()
        try await Task.sleep(for: .seconds(2))
    }

    @MainActor func isOnScreen(_ part: String) -> Bool {
        let item = app.descendants(matching: .staticText).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
        let page = app.frame.insetBy(dx: 0, dy: 100)
        return item.exists && page.intersects(item.frame)
    }
}
