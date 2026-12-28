import XCTest

/// Вход, список, живая лента, отправка и отзыв доступа. Шлюз на порту 42998.
final class LiveTimelineUITests: GatewayTestCase {
    @MainActor func testLoginLiveTimelineAndRevoke() async throws {
        launch()
        signOutIfNeeded()

        let code = openCodeEntry()
        code.typeText("wrongcod")
        shot("01-code")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(text("Код не подошёл").waitForExistence(timeout: 30))
        shot("02-code-rejected")
        app.buttons["Ввести новый код"].tap()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()

        XCTAssertTrue(text("Ревью открытых PR").waitForExistence(timeout: 30))
        try await Task.sleep(for: .seconds(1))
        shot("10-home")
        app.buttons["Треды"].firstMatch.tap()
        let row = text("Приложение bb для iPhone")
        XCTAssertTrue(row.waitForExistence(timeout: 30))
        try await Task.sleep(for: .seconds(1))
        shot("11-list")
        app.buttons["Ещё"].tap()
        XCTAssertTrue(app.buttons["Архив"].waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        shot("12-menu")
        app.buttons["Настройки"].tap()
        XCTAssertTrue(text("Отключить телефон").waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        shot("13-settings")
        app.swipeDown(velocity: .fast)
        app.buttons["Поиск"].firstMatch.tap()
        let search = app.textFields["Поиск"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.typeText("секунд")
        XCTAssertTrue(text("Идеи для рилсов").waitForExistence(timeout: 10))
        shot("14-search")
        app.buttons["Отмена"].tap()
        row.tap()
        XCTAssertTrue(app.buttons["Треды"].waitForExistence(timeout: 30))
        try await Task.sleep(for: .seconds(1))
        shot("20-chat")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Выполнил 6 команд'")).firstMatch.tap()
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Разобрал видео'")).firstMatch.tap()
        try await Task.sleep(for: .seconds(1))
        shot("21-steps")
        let steps = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Выполнил 6 команд'")).firstMatch
        // Под шапкой нажатие досталось бы кнопке «Треды».
        for _ in 0..<4 where steps.frame.minY < 140 {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.35))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.55)))
        }
        steps.tap()
        XCTAssertTrue(app.buttons["Действия с тредом"].isHittable, "остались в чате")
        try await mock("talk")
        try await expectLive("после входа")

        let older = app.buttons["Показать раньше"]
        for _ in 0..<12 where !(older.exists && older.isHittable) { app.swipeDown(velocity: .fast) }
        // Касание во время прокрутки только останавливает её.
        try await Task.sleep(for: .seconds(2))
        for _ in 0..<8 where !text("Старый ответ").exists {
            older.tap()
            try await Task.sleep(for: .seconds(1))
            for _ in 0..<4 where !older.isHittable { app.swipeDown() }
        }
        XCTAssertTrue(text("Старый ответ").exists)
        shot("045-history")
        XCTAssertTrue(app.buttons["Вниз"].exists)
        app.buttons["Вниз"].tap()

        // Обрыв сокета, протухшая сессия и пропуск, который не покрыть дельтой.
        try await mock("drop")
        try await expectLive("после обрыва")
        let sessions = try await state()["sessionsOpened"] as? Int ?? 0
        try await mock("expire")
        try await expectLive("после протухшей сессии")
        let renewed = try await state()["sessionsOpened"] as? Int ?? 0
        XCTAssertGreaterThan(renewed, sessions)
        try await mock("burst")
        try await expectLive("после пропуска")

        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(4))
        app.activate()
        try await expectLive("после фона")

        try await checkSending()

        app.swipeRight()
        XCTAssertTrue(text("Координатор").waitForExistence(timeout: 30))
        XCTAssertTrue(text("Координатор").isHittable)

        try await mock("offline")
        app.terminate()
        app.launch()
        app.buttons["Треды"].firstMatch.tap()
        XCTAssertTrue(text("Приложение bb для iPhone").waitForExistence(timeout: 30), "кэш списка")
        shot("30-offline-list")
        text("Приложение bb для iPhone").tap()
        XCTAssertTrue(text("показано сохранённое").waitForExistence(timeout: 30), "кэш ленты")
        shot("06-offline-cache")
        try await mock("online")
        try await expectLive("сеть вернулась")

        try await mock("revoke")
        XCTAssertTrue(text("Телефон отключён от bb").waitForExistence(timeout: 60))
        shot("07-revoked")
        app.terminate()
        app.launch()
        XCTAssertTrue(app.buttons["Войти снова"].waitForExistence(timeout: 30))
    }

    /// Вдогонку, стоп, обрыв посреди отправки и новый тред.
    @MainActor private func checkSending() async throws {
        let field = app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"]
        field.tap()
        field.typeText("Потом обнови задачи")
        shot("22-typing")
        app.buttons["Отправить в очередь"].tap()
        XCTAssertTrue(app.buttons["Сейчас"].waitForExistence(timeout: 20), "сообщение встало в очередь")
        shot("23-queue")
        app.buttons["Сейчас"].tap()
        app.buttons["Остановить"].tap()
        XCTAssertTrue(app.buttons["Остановить"].waitForNonExistence(timeout: 20), "агент остановился")
        try await mock("quiet")
        XCTAssertTrue(text("Я бы взял B").waitForExistence(timeout: 20))
        app.swipeDown(velocity: .slow)
        try await Task.sleep(for: .seconds(1))
        shot("24-done")
        try await theme("dark")
        shot("40-dark-chat")
        // По ленте, выше поля: свайп по самому полю вставил бы подсказку.
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.25))
            .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: 0.25)), withVelocity: .fast, thenHoldForDuration: 0)
        try await Task.sleep(for: .seconds(1))
        shot("41-dark-list")
        try await theme("light")
        app.swipeLeft()
        try await Task.sleep(for: .seconds(1))

        // Сервер принял сообщение, а ответ потерялся: повтор не должен его задвоить.
        try await mock("swallow")
        field.tap()
        field.typeText("Бери вариант B")
        app.buttons["Отправить"].tap()
        XCTAssertTrue(app.buttons["Остановить"].waitForExistence(timeout: 30), "агент снова работает")
        try await Task.sleep(for: .seconds(4))
        shot("25-raised")
        let received = try await state()["received"] as? [String] ?? []
        XCTAssertEqual(received.filter { $0 == "Бери вариант B" }.count, 1)
        XCTAssertEqual(app.staticTexts.matching(identifier: "Бери вариант B").count, 1)

        app.buttons["Треды"].firstMatch.tap()
        app.buttons["Новый тред"].tap()
        XCTAssertTrue(text("Можно поручить").waitForExistence(timeout: 10), "открылся новый тред, а не дом")
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "можно сразу писать")
        try await Task.sleep(for: .seconds(1))
        shot("26-new")
        field.typeText("Проверь почту")
        app.buttons["Отправить"].tap()
        XCTAssertTrue(app.buttons["Действия с тредом"].waitForExistence(timeout: 20), "открылся новый тред")
        try await Task.sleep(for: .seconds(1))
        shot("27-created")
        let all = try await state()["received"] as? [String] ?? []
        XCTAssertEqual(all.filter { $0 == "Проверь почту" }.count, 1)
    }

    /// На экране должен появиться текст, которого при вызове на сервере ещё не было.
    @MainActor private func expectLive(_ moment: String) async throws {
        let start = try await state()["tag"] as? Int ?? 0
        let deadline = Date.now.addingTimeInterval(45)
        while Date.now < deadline {
            try await Task.sleep(for: .milliseconds(500))
            let now = try await state()
            guard let tag = now["tag"] as? Int, tag > start + 2, let last = now["last"] as? String else { continue }
            let head = String(last.prefix(6))
            let client = (now["clients"] as? [[String: Any]])?.first
            if client?["tag"] as? String == "tag-\(tag)", client?["watching"] as? Bool == true,
               text(head).exists { return }
        }
        XCTFail("Лента не обновилась: \(moment)")
    }
}
