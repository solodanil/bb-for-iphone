import XCTest

/// Дом и новый тред: ответ с отменой, фраза дня, поручения, проекты. Свой шлюз на порту 43027, режим questions.
final class HomeUITests: GatewayTestCase {
    override var port: Int { 43027 }

    @MainActor func testAnswersFromHome() async throws {
        try await signIn()
        XCTAssertTrue(app.links["разобрать почту"].waitForExistence(timeout: 20), "фраза дня")
        XCTAssertTrue(note("Мержить #418").waitForExistence(timeout: 20))
        try await pause()
        shot("h1-home")
        try await theme("dark")
        shot("h1-home-dark")
        try await theme("light")

        XCTAssertFalse(app.buttons["План экрана чата"].exists)
        app.buttons["Ещё 1 ждёт ответа"].tap()
        XCTAssertTrue(app.buttons["План экрана чата"].waitForExistence(timeout: 5), "остальные раскрылись на месте")

        note("Мержить #418").tap()
        XCTAssertTrue(app.buttons["Только #418"].waitForExistence(timeout: 5))
        try await pause()
        shot("h2-question")
        app.buttons["После релиза"].tap()
        XCTAssertTrue(app.buttons["Отменить"].waitForExistence(timeout: 5))
        shot("h3-reply")
        app.buttons["Отменить"].tap()
        XCTAssertTrue(app.buttons["После релиза"].waitForExistence(timeout: 5), "после отмены можно выбрать другое")
        try await Task.sleep(for: .seconds(6))
        try await expectNoAnswers("отменённый ответ не ушёл")

        // Открыли тред, пока шёл отсчёт: ничего не отправилось, вариант уже отмечен.
        app.buttons["Сейчас"].tap()
        XCTAssertTrue(app.buttons["Отменить"].waitForExistence(timeout: 5))
        app.buttons["Ревью открытых PR"].tap()
        XCTAssertTrue(app.buttons["Ответить"].waitForExistence(timeout: 20))
        XCTAssertTrue(app.buttons["Ответить"].isEnabled, "вариант отмечен")
        try await Task.sleep(for: .seconds(6))
        try await expectNoAnswers("из открытого треда ответ сам не уходит")
        shot("h4-opened")

        // Свернули приложение: ответ уходит вовремя.
        try await home()
        note("Мержить #418").tap()
        XCTAssertTrue(app.buttons["После релиза"].waitForExistence(timeout: 5))
        app.buttons["После релиза"].tap()
        XCTAssertTrue(app.buttons["Отменить"].waitForExistence(timeout: 5))
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(1))
        try await expectNoAnswers("пять секунд ещё не прошли")
        try await expect("after")
        app.activate()
        XCTAssertTrue(app.buttons["Ревью открытых PR"].waitForNonExistence(timeout: 20), "ответили, значит, больше не ждёт")

        // Вопрос из двух частей с дома не решить: открывается тред.
        note("Едем поездом").tap()
        XCTAssertTrue(app.buttons["Дальше"].waitForExistence(timeout: 20))
    }

    @MainActor func testStartsThreadFromHome() async throws {
        try await signIn()
        XCTAssertTrue(app.links["разобрать почту"].waitForExistence(timeout: 20))

        // Проект с дома, его треды и задачи; повторный тап снимает выбор.
        let notes = app.buttons["notes-app"]
        notes.tap()
        XCTAssertTrue(text("Экспорт заметок в PDF").waitForExistence(timeout: 20))
        XCTAssertTrue(notes.isSelected)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        try await pause()
        shot("h5-project")
        try await theme("dark")
        shot("h5-project-dark")
        try await theme("light")
        note("Экспорт заметок в PDF").tap()
        try await expectField("Сделай задачу NOTE-109 «Экспорт заметок в PDF»")
        notes.tap()
        XCTAssertTrue(text("Можно поручить").waitForExistence(timeout: 5))
        XCTAssertFalse(notes.isSelected)
        shot("h6-errands")

        // Поручение встаёт с новой строки и уходит из списка, а стёртое возвращается.
        note("Написать письмо со сметой").tap()
        try await expectField("PDF»\nНапиши черновик письма")
        XCTAssertTrue(note("Написать письмо со сметой").waitForNonExistence(timeout: 5))
        try await pause()
        shot("h7-taken")
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 100))
        XCTAssertTrue(note("Написать письмо со сметой").waitForExistence(timeout: 10))

        // Нажимаемые слова фразы кладут поручение, отправленное до завтра не показываем.
        try await home()
        // Проект выбрали и передумали: поручению с дома он не достаётся.
        notes.tap()
        XCTAssertTrue(text("Экспорт заметок в PDF").waitForExistence(timeout: 10))
        try await home()
        app.links["разобрать почту"].tap()
        try await expectField("Разбери мою почту")
        XCTAssertFalse(notes.isSelected)
        XCTAssertTrue(app.buttons["Отправить"].waitForExistence(timeout: 5))
        app.buttons["Отправить"].tap()
        XCTAssertTrue(app.buttons["Действия с тредом"].waitForExistence(timeout: 20))
        let received = try await state()["received"] as? [String] ?? []
        XCTAssertEqual(received.filter { $0.hasPrefix("Разбери мою почту") }.count, 1)
        app.buttons["Треды"].firstMatch.tap()
        app.buttons["Новый тред"].tap()
        XCTAssertTrue(note("Подготовить к созвону").waitForExistence(timeout: 10))
        XCTAssertFalse(note("Разобрать почту").exists)

        // Слова без поручения открывают «Сегодня».
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(app.links["Смету подрядчику"].waitForExistence(timeout: 10))
        app.links["Смету подрядчику"].tap()
        XCTAssertTrue(text("Ты обещал").waitForExistence(timeout: 20))
    }

    @MainActor func testWithoutPhrases() async throws {
        // Брифа нет: вместо дня те, кто ждёт, работает или закончил.
        try await signIn(brief: "none")
        XCTAssertTrue(note("Перемотка записи").waitForExistence(timeout: 20))
        XCTAssertTrue(text("Работает").exists)
        XCTAssertFalse(note("Созвон").exists || app.links.firstMatch.exists)
        try await pause()
        shot("h8-no-brief")

        // Старый бриф: фразы и поручений нет, остальное на месте.
        try await mock("brief-old")
        app.terminate()
        app.launch()
        XCTAssertTrue(note("Едем поездом").waitForExistence(timeout: 30))
        try await pause()
        XCTAssertFalse(app.links.firstMatch.exists)
        shot("h9-old-brief")
        app.descendants(matching: .any)["composer"].firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        XCTAssertFalse(text("Можно поручить").exists)
        XCTAssertTrue(app.buttons["notes-app"].isHittable)
    }

    /// Старый экран включается в настройках. Автовыбор проекта работает на обоих, черновик при переключении остаётся.
    @MainActor func testSwitchesToOldHome() async throws {
        try await signIn()
        try await choose("Старый")
        XCTAssertTrue(text("Добр").waitForExistence(timeout: 10), "приветствие")
        XCTAssertFalse(app.buttons["Все проекты"].exists)
        try await pause()
        shot("h10-old-home")
        field.tap()
        XCTAssertTrue(app.buttons["Проект: Без проекта"].waitForExistence(timeout: 10))
        field.typeText("Собери билеты для поездки")
        XCTAssertTrue(app.buttons["Проект: Eurotrip"].waitForExistence(timeout: 15), "проект подобрался по тексту")
        XCTAssertTrue(app.buttons["Вернуть прежний проект"].exists)
        try await pause()
        shot("h11-old-writing")

        try await choose("Новый")
        try await expectField("Собери билеты")
        let trip = app.buttons["Eurotrip"].firstMatch
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isSelected == true"), object: trip)], timeout: 10)
        XCTAssertFalse(app.buttons["Проект: Eurotrip"].exists)
        field.tap()
        app.buttons["Отправить"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Действия с тредом"].waitForExistence(timeout: 20))
    }

    @MainActor private func choose(_ style: String) async throws {
        app.buttons["Треды"].firstMatch.tap()
        XCTAssertTrue(app.buttons["Ещё"].waitForExistence(timeout: 10))
        try await pause()
        app.buttons["Ещё"].tap()
        XCTAssertTrue(app.buttons["Настройки"].waitForExistence(timeout: 10))
        app.buttons["Настройки"].tap()
        let row = note("Главный экран")
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        try await pause()
        shot("h12-settings-\(style == "Новый" ? "new" : "old")")
        row.tap()
        XCTAssertTrue(app.buttons[style].waitForExistence(timeout: 10))
        app.buttons[style].tap()
        XCTAssertTrue(app.buttons["Главный экран, \(style)"].waitForExistence(timeout: 10))
        try await pause()
        app.swipeDown(velocity: .fast)
        try await pause()
        app.swipeLeft()
        try await pause()
    }

    /// Дом без клавиатуры и без текста в поле.
    @MainActor private func home() async throws {
        if app.buttons["Действия с тредом"].exists {
            app.buttons["Треды"].firstMatch.tap()
            app.buttons["Новый тред"].tap()
        }
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        try await pause()
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.12)).tap()
        XCTAssertTrue(app.links["разобрать почту"].waitForExistence(timeout: 10))
        try await pause()
    }

    @MainActor private func signIn(brief: String = "new") async throws {
        try await mock("brief-\(brief)")
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
    }

    @MainActor private var field: XCUIElement { app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"] }

    /// Строка, чья подпись начинается с этих слов.
    @MainActor private func note(_ start: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", start)).firstMatch
    }

    @MainActor private func expectField(_ part: String) async throws {
        let has = XCTNSPredicateExpectation(predicate: NSPredicate(format: "value CONTAINS %@", part), object: field)
        await fulfillment(of: [has], timeout: 10)
    }

    private func expectNoAnswers(_ message: String) async throws {
        let answers = try await state()["answers"] as? [[String: Any]] ?? []
        XCTAssertTrue(answers.allSatisfy { $0["threadId"] == nil }, message)
    }

    private func pause() async throws { try await Task.sleep(for: .seconds(1)) }
}
