import XCTest

/// Ответы агенту, диктовка и фото. Свой шлюз на порту 42999, поэтому идёт рядом с основным сценарием.
final class QuestionsUITests: GatewayTestCase {
    override var port: Int { 42999 }

    @MainActor func testAnswersVoiceAndPhoto() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()

        // Вопрос с вариантами.
        try await open("Ревью открытых PR")
        XCTAssertTrue(app.buttons["Ответить"].waitForExistence(timeout: 20))
        XCTAssertFalse(app.buttons["Ответить"].isEnabled, "без выбора отвечать нечем")
        option("После релиза").tap()
        try await Task.sleep(for: .seconds(1))
        shot("50-question")
        app.buttons["Ответить"].tap()
        XCTAssertTrue(app.buttons["Ответить"].waitForNonExistence(timeout: 20))
        try await expect("after")

        // Решение плагина: два вопроса подряд, на второй отвечаем своими словами.
        try await open("План поездки")
        XCTAssertTrue(app.buttons["Дальше"].waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(1))
        shot("51-decision")
        app.buttons["Дальше"].tap()
        XCTAssertTrue(app.buttons["Назад"].waitForExistence(timeout: 10))
        XCTAssertFalse(field.exists, "у вопроса своё поле в карточке")
        let comment = app.descendants(matching: .any)["decision-comment"].firstMatch
        comment.tap()
        comment.typeText("Три ночи")
        app.buttons["Ответить"].tap()
        XCTAssertTrue(app.buttons["Назад"].waitForNonExistence(timeout: 20))
        try await expect("Три ночи")

        // Разрешение: отклоняем и сразу объясняем, что сделать иначе.
        try await open("Сборка на симуляторе")
        XCTAssertTrue(app.buttons["Разрешить один раз"].waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(1))
        shot("52-approval")
        try await theme("dark")
        shot("53-approval-dark")
        try await theme("light")
        field.tap()
        field.typeText("Не удаляй папку")
        app.buttons["Отправить"].tap()
        XCTAssertTrue(app.buttons["Разрешить один раз"].waitForNonExistence(timeout: 20))
        try await expect("deny")
        try await expect("Не удаляй папку")

        try await open("План экрана чата")
        XCTAssertTrue(app.buttons["Начинай"].waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(1))
        shot("54-plan")
        app.buttons["Начинай"].tap()
        XCTAssertTrue(app.buttons["Начинай"].waitForNonExistence(timeout: 20))
        try await expect("allow_once")

        // Диктовка: останавливаем, правим, прикладываем фото и отправляем.
        app.buttons["Надиктовать"].tap()
        // На чистом симуляторе система спрашивает доступ к микрофону.
        let allow = XCUIApplication(bundleIdentifier: "com.apple.springboard").alerts.buttons["Allow"]
        if allow.waitForExistence(timeout: 5) { allow.tap() }
        XCTAssertTrue(app.buttons["Остановить запись"].waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(3))
        shot("55-dictation")
        app.buttons["Остановить запись"].tap()
        XCTAssertTrue(field.waitForExistence(timeout: 20))
        let words = NSPredicate(format: "value CONTAINS 'Проверь ещё тёмную тему'")
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: words, object: field)], timeout: 20)
        field.typeText(" и посмотри на снимок: в списке тредов статусы прыгают")
        shot("56-dictated")
        app.buttons["Прикрепить"].tap()
        app.buttons["Фото"].firstMatch.tap()
        let access = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Full Access"].firstMatch
        if access.waitForExistence(timeout: 5) { access.tap() }
        let photo = app.buttons["library-photo"].firstMatch
        XCTAssertTrue(photo.waitForExistence(timeout: 30), "сетка открылась")
        try await Task.sleep(for: .seconds(1))
        photo.tap()
        app.buttons["Добавить 1"].tap()
        XCTAssertTrue(app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Убрать'")).firstMatch.waitForExistence(timeout: 30), "фото прикрепилось")
        try await Task.sleep(for: .seconds(1))
        shot("57-attachment")
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Отправить'")).firstMatch.tap()
        try await Task.sleep(for: .seconds(3))
        shot("58-photo-sent")
        let uploads = try await state()["uploads"] as? [[String: Any]] ?? []
        XCTAssertEqual(uploads.count, 1)
        XCTAssertEqual(uploads.first?["type"] as? String, "image/jpeg")
        let received = try await state()["received"] as? [String] ?? []
        XCTAssertEqual(received.last?.hasPrefix("Проверь ещё тёмную тему и посмотри"), true)
    }

    @MainActor private var field: XCUIElement { app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"] }

    @MainActor private func option(_ title: String) -> XCUIElement {
        app.buttons.matching(NSPredicate(format: "label BEGINSWITH %@", title)).firstMatch
    }

    /// Открывает тред через поиск по списку: длинный список листать дольше.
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
