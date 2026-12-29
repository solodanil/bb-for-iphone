import XCTest

/// Подсказка ответа в поле и её вставка свайпом. Свой шлюз на порту 43023.
/// Перед повтором удалите приложение из симулятора: отправленное в прошлый раз ждёт в очереди, а новый шлюз о нём не знает.
final class SuggestionUITests: GatewayTestCase {
    override var port: Int { 43023 }

    @MainActor func testSwipeInsertsSuggestion() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))

        try await open("Влог о походе в горы")
        XCTAssertTrue(hint.waitForExistence(timeout: 20), "подсказка пришла сигналом")
        try await Task.sleep(for: .seconds(1))
        shot("s1-suggestion")

        // Набранное прячет подсказку, пустое поле возвращает.
        field.tap()
        field.typeText("Н")
        XCTAssertTrue(hint.waitForNonExistence(timeout: 5))
        field.typeText(XCUIKeyboardKey.delete.rawValue)
        XCTAssertTrue(hint.waitForExistence(timeout: 5))

        // Влево и вверх подсказку не вставляют.
        drag(from: 0.8, to: 0.2)
        XCTAssertTrue(hint.exists)

        drag(from: 0.2, to: 0.8)
        XCTAssertTrue(hint.waitForNonExistence(timeout: 5))
        XCTAssertEqual(field.value as? String, "Сделай покороче")
        XCTAssertTrue(app.buttons["Действия с тредом"].isHittable, "список тредов не выехал")
        shot("s2-inserted")
        try await expect("thr_vlog")
        app.buttons["Отправить"].tap()
        try await Task.sleep(for: .seconds(2))
        let received = try await state()["received"] as? [String] ?? []
        XCTAssertEqual(received.last, "Сделай покороче")
        XCTAssertFalse(hint.exists)

        // Длинная подсказка после конца хода.
        try await open("Приложение bb для iPhone")
        XCTAssertFalse(hint.exists, "пока агент работает, подсказывать нечего")
        try await mock("finish")
        XCTAssertTrue(hint.waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(1))
        shot("s3-long")
        try await theme("dark")
        shot("s4-long-dark")
        try await theme("light")
        let before = hint.frame
        drag(from: 0.2, to: 0.8)
        XCTAssertTrue(hint.waitForNonExistence(timeout: 5))
        try await Task.sleep(for: .seconds(1))
        let after = field.frame
        XCTAssertEqual(after.minX, before.minX, accuracy: 1, "при вставке текст не сдвигается")
        XCTAssertEqual(after.minY, before.minY, accuracy: 1)
        XCTAssertEqual(after.height, before.height, accuracy: 1)
        XCTAssertEqual((field.value as? String)?.hasPrefix("Покажи варианты"), true)
        shot("s5-long-inserted")

        // Без подсказки свайп по полю открывает список так же, как свайп по ленте.
        try await open("Ревью открытых PR")
        for (name, height) in [("ленте", 0.35), ("полю", field.frame.midY / app.frame.height)] {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.25, dy: height))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.95, dy: height)), withVelocity: .fast, thenHoldForDuration: 0)
            try await Task.sleep(for: .seconds(1))
            shot("s6-list")
            XCTAssertFalse(app.buttons["Действия с тредом"].isHittable, "свайп по \(name) открывает список")
            app.swipeLeft()
            try await Task.sleep(for: .seconds(1))
        }
    }

    @MainActor private var hint: XCUIElement { app.descendants(matching: .any)["suggestion"].firstMatch }
    @MainActor private var field: XCUIElement { app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"] }

    @MainActor private func drag(from start: CGFloat, to end: CGFloat) {
        let box = field
        box.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
            .press(forDuration: 0.05, thenDragTo: box.coordinate(withNormalizedOffset: CGVector(dx: end, dy: 0.5)))
    }

    @MainActor private func open(_ title: String) async throws {
        app.buttons["Треды"].firstMatch.tap()
        try await Task.sleep(for: .seconds(1))
        let row = text(title)
        XCTAssertTrue(row.waitForExistence(timeout: 20))
        row.tap()
        try await Task.sleep(for: .seconds(2))
    }
}
