import XCTest

/// Страницы на месте чата: «Сегодня», «Решения», «Задачи», «Расход». Свой шлюз на порту 43000.
final class PagesUITests: GatewayTestCase {
    override var port: Int { 43000 }

    @MainActor func testPagesFromMenu() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Треды"].firstMatch.tap()

        // Сегодня: отметка обещания, подробности сна и неделя.
        try await show("Сегодня")
        XCTAssertTrue(text("Созвон по макетам").waitForExistence(timeout: 20))
        XCTAssertTrue(button("Деньги").waitForExistence(timeout: 20))
        try await pause()
        shot("60-today")
        button("Отправить смету").tap()
        try await expect("Отправить смету подрядчику")
        app.swipeUp()
        try await pause()
        shot("61-today-below")
        button("Сон").tap()
        XCTAssertTrue(text("Глубокий").waitForExistence(timeout: 10))
        try await pause()
        shot("62-sleep")
        back()
        button("Период").tap()
        app.buttons["Неделя"].tap()
        XCTAssertTrue(text("Неделя вышла ровной").waitForExistence(timeout: 20))
        try await pause()
        shot("63-week")
        button("Период").tap()
        app.buttons["День"].tap()
        list()

        // Решения: вариант со своими словами, тред открывается прямо из карточки.
        try await show("Решения")
        XCTAssertTrue(app.buttons["Ответить"].waitForExistence(timeout: 20))
        try await pause()
        shot("64-decisions")
        button("Только #418").tap()
        let comment = app.descendants(matching: .any)["decision-comment"].firstMatch
        comment.tap()
        comment.typeText("Второй завтра")
        app.swipeUp()
        app.buttons["Ответить"].tap()
        try await expect("Второй завтра")
        XCTAssertTrue(button("Поезд").waitForExistence(timeout: 20), "следующий вопрос раскрылся сам")
        try await pause()
        shot("65-decisions-next")
        button("План поездки").tap()
        XCTAssertTrue(app.buttons["Действия с тредом"].waitForExistence(timeout: 20))
        app.buttons["Треды"].firstMatch.tap()

        // Задачи: статус, новая задача, поручение агенту.
        try await show("Задачи")
        XCTAssertTrue(text("PR #41").waitForExistence(timeout: 20))
        try await pause()
        shot("66-tasks")
        button("Уведомления о вопросах").tap()
        XCTAssertTrue(app.buttons["Поручить агенту"].waitForExistence(timeout: 20))
        XCTAssertTrue(button("Пуши: проверка").waitForExistence(timeout: 20))
        try await pause()
        shot("67-task")
        button("Статус").tap()
        app.buttons["В работе"].firstMatch.tap()
        try await expect("in_progress")
        app.buttons["Поручить агенту"].tap()
        XCTAssertTrue(button("Opus").waitForExistence(timeout: 10))
        try await pause()
        shot("68-delegate")
        button("Opus").tap()
        try await expect("preset_opus")
        XCTAssertTrue(app.buttons["Действия с тредом"].waitForExistence(timeout: 20), "открылся тред агента")
        app.buttons["Треды"].firstMatch.tap()
        try await show("Задачи")
        app.buttons["Новая задача"].tap()
        let title = app.descendants(matching: .any).matching(NSPredicate(format: "placeholderValue == 'Что сделать'")).firstMatch
        XCTAssertTrue(title.waitForExistence(timeout: 10))
        title.typeText("Проверить виджет")
        try await pause()
        shot("69-new-task")
        app.buttons["Создать"].tap()
        try await expect("Проверить виджет")
        XCTAssertTrue(app.buttons["Поручить агенту"].waitForExistence(timeout: 20), "новая задача открылась")

        // Свайп с задачи возвращает к задачам, следующий открывает список, обратный — снова задачи.
        swipeBack()
        XCTAssertTrue(app.buttons["Новая задача"].waitForExistence(timeout: 10))
        try await pause()
        XCTAssertTrue(app.buttons["Новая задача"].isHittable, "после первого свайпа на экране задачи")
        XCTAssertFalse(app.buttons["Поручить агенту"].exists)
        swipeBack()
        try await pause()
        shot("69a-list-over-tasks")
        XCTAssertTrue(app.buttons["Новый тред"].firstMatch.isHittable, "после второго открыт список")
        app.swipeLeft()
        try await pause()
        XCTAssertTrue(app.buttons["Новая задача"].isHittable, "задачи на месте")
        list()

        // Расход и тёмная тема.
        try await show("Расход")
        XCTAssertTrue(text("Сейчас выгоднее").waitForExistence(timeout: 20))
        // Период приложение помнит с прошлого раза.
        button("Период").tap()
        app.buttons["7 дней"].firstMatch.tap()
        XCTAssertTrue(text("$212").waitForExistence(timeout: 20))
        try await pause()
        shot("70-usage")
        app.swipeUp()
        try await pause()
        shot("71-usage-below")
        button("Период").tap()
        app.buttons["30 дней"].tap()
        app.swipeDown()
        try await pause()
        shot("72-usage-month")
        try await theme("dark")
        shot("73-usage-dark")
        swipeBack()
        try await show("Сегодня")
        XCTAssertTrue(text("Созвон по макетам").waitForExistence(timeout: 20))
        try await pause()
        shot("74-today-dark")
        try await theme("light")
    }

    /// «Сегодня», «Решения» и «Задачи» лежат в начале списка, «Расход» в меню.
    @MainActor private func show(_ page: String) async throws {
        let more = app.buttons["Ещё"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        try await pause()
        if page == "Расход" { more.tap() }
        let item = app.buttons[page].firstMatch
        XCTAssertTrue(item.waitForExistence(timeout: 10))
        try await pause()
        item.tap()
    }

    @MainActor private func list() { app.buttons["Треды"].firstMatch.tap() }

    @MainActor private func swipeBack() {
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.05, dy: 0.5)).press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.9, dy: 0.5)))
    }

    @MainActor private func back() { app.navigationBars.buttons.firstMatch.tap() }

    @MainActor private func button(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    private func pause() async throws { try await Task.sleep(for: .seconds(1)) }
}
