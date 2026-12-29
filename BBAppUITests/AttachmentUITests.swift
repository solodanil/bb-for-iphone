import XCTest

/// Прикрепление фото: меню, сетка и четыре последних снимка по долгому нажатию. Свой шлюз на порту 43052, в галерее симулятора не меньше четырёх фото.
final class AttachmentUITests: GatewayTestCase {
    override var port: Int { 43052 }

    @MainActor func testMenuGridAndRecents() async throws {
        launch()
        signOutIfNeeded()
        openCodeEntry().typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        let field = app.textViews["composer"].exists ? app.textViews["composer"] : app.textFields["composer"]
        field.tap()
        try await Task.sleep(for: .seconds(1))

        // Меню закрывается касанием мимо.
        app.buttons["Прикрепить"].tap()
        XCTAssertTrue(app.buttons["Файлы"].waitForExistence(timeout: 5))
        try await Task.sleep(for: .seconds(1))
        shot("a1-menu")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.8, dy: 0.25)).tap()
        try await gone(app.buttons["Файлы"])

        // Сетка: два снимка по порядку.
        app.buttons["Прикрепить"].tap()
        app.buttons["Фото"].firstMatch.tap()
        let access = XCUIApplication(bundleIdentifier: "com.apple.springboard").buttons["Allow Full Access"].firstMatch
        if access.waitForExistence(timeout: 3) { access.tap() }
        let cells = app.buttons.matching(identifier: "library-photo")
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 20))
        try await Task.sleep(for: .seconds(1))
        cells.element(boundBy: 1).tap()
        cells.element(boundBy: 2).tap()
        shot("a2-grid")
        app.buttons["Добавить 2"].tap()
        try await tiles(2)
        shot("a3-added")

        // Удержать, дотянуть до третьего снимка и отпустить.
        let plus = app.buttons["Прикрепить"]
        let start = plus.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.5))
        start.press(forDuration: 1, thenDragTo: start.withOffset(CGVector(dx: 200, dy: -75)), withVelocity: .slow, thenHoldForDuration: 0.6)
        try await tiles(3)
        shot("a4-dragged")

        // Отпустить на «плюсе»: ряд ждёт касания.
        plus.press(forDuration: 0.8)
        let last = app.buttons["Последнее фото 1"]
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        shot("a5-recents")
        last.tap()
        try await tiles(4)

        // Отпустить мимо: ничего не прикрепилось.
        start.press(forDuration: 0.8, thenDragTo: start.withOffset(CGVector(dx: 150, dy: 120)), withVelocity: .default, thenHoldForDuration: 0.2)
        try await gone(last)
        try await tiles(4)
        shot("a6-cancelled")

        // То же в треде и в тёмной теме.
        try await theme("dark")
        app.buttons["Треды"].firstMatch.tap()
        text("Влог о походе в горы").tap()
        XCTAssertTrue(plus.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(2))
        plus.press(forDuration: 0.8)
        XCTAssertTrue(last.waitForExistence(timeout: 5))
        shot("a7-dark-recents")
        app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.3)).tap()
        try await gone(last)
        plus.tap()
        try await Task.sleep(for: .seconds(1))
        shot("a8-dark-menu")
        app.buttons["Фото"].firstMatch.tap()
        XCTAssertTrue(cells.firstMatch.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        cells.element(boundBy: 0).tap()
        shot("a9-dark-grid")
        try await theme("light")
    }

    @MainActor private func tiles(_ count: Int) async throws {
        let marks = app.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Убрать'"))
        for _ in 0..<40 where marks.count != count { try await Task.sleep(for: .milliseconds(250)) }
        XCTAssertEqual(marks.count, count)
    }

    @MainActor private func gone(_ element: XCUIElement) async throws {
        for _ in 0..<20 where element.exists { try await Task.sleep(for: .milliseconds(250)) }
        XCTAssertFalse(element.exists)
    }
}
