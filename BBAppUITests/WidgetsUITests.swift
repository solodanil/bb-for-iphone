import XCTest

/// Страница «Виджеты» и сам виджет на экране «Домой». Свой шлюз на порту 43032.
final class WidgetsUITests: GatewayTestCase {
    override var port: Int { 43032 }

    @MainActor private func signIn() {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
    }

    /// Расширение само берёт вход из общей группы Keychain и рисует виджет с данными шлюза.
    @MainActor func testHomeScreen() async throws {
        signIn()
        let home = XCUIApplication(bundleIdentifier: "com.apple.springboard")
        XCUIDevice.shared.press(.home)
        try await pause()
        home.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.72)).press(forDuration: 2)
        tap(["Изменить", "Edit"], in: home)
        tap(["Добавить виджет", "Add Widget"], in: home)
        let search = home.searchFields.firstMatch
        XCTAssertTrue(search.waitForExistence(timeout: 15))
        search.tap()
        search.typeText("bb")
        try await pause()
        shot("83-gallery-search")
        home.cells.matching(NSPredicate(format: "label BEGINSWITH 'bb'")).firstMatch.tap()
        try await pause()
        shot("84-gallery")
        home.swipeLeft()
        try await pause()
        home.buttons.matching(NSPredicate(format: "label CONTAINS 'Add Widget' OR label CONTAINS 'Добавить виджет'")).firstMatch.tap()
        try await pause()
        tap(["Готово", "Done"], in: home)
        try await Task.sleep(for: .seconds(4))
        shot("85-home")
        // «73» есть только у шлюза, в образце из галереи стоит 12к.
        XCTAssertTrue(label("73", in: home).waitForExistence(timeout: 20), "на экране данные шлюза, а не образец")
        // Другой виджет выбирают в настройках самого виджета.
        label("73", in: home).press(forDuration: 1.5)
        tap(["Изменить виджет", "Edit Widget"], in: home)
        let field = home.buttons.matching(NSPredicate(format: "label BEGINSWITH 'Показывать' OR label BEGINSWITH 'Маршрутки'")).firstMatch
        XCTAssertTrue(field.waitForExistence(timeout: 60))
        shot("87-choose")
        field.tap()
        XCTAssertTrue(label("Дела", in: home).waitForExistence(timeout: 20))
        shot("88-choices")
        label("Дела", in: home).tap()
        try await pause()
        XCUIDevice.shared.press(.home)
        XCTAssertTrue(label("Забрать пропуск", in: home).waitForExistence(timeout: 20))
        home.buttons["Отметить"].firstMatch.tap()
        try await expect("Забрать пропуск")
        try await Task.sleep(for: .seconds(2))
        shot("89-home-checked")
    }

    @MainActor private func label(_ part: String, in home: XCUIApplication) -> XCUIElement {
        home.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    @MainActor private func tap(_ titles: [String], in home: XCUIApplication) {
        let button = home.buttons.matching(NSPredicate(format: "label IN %@", titles)).firstMatch
        XCTAssertTrue(button.waitForExistence(timeout: 10), titles[0])
        button.tap()
    }

    @MainActor func testWidgets() async throws {
        signIn()
        try await openPage()
        XCTAssertTrue(text("До центра").waitForExistence(timeout: 20))
        XCTAssertTrue(text("Забрать пропуск").waitForExistence(timeout: 20))
        try await pause()
        shot("80-widgets")
        try await theme("dark")
        shot("81-widgets-dark")
        try await theme("light")

        app.buttons["Отметить"].firstMatch.tap()
        try await expect("Забрать пропуск")

        // Правка: над полем видно, что меняют, запрос уходит с id виджета.
        app.buttons["Действия с виджетом Маршрутки"].tap()
        app.buttons["Изменить"].tap()
        XCTAssertTrue(text("Меняем «Маршрутки»").waitForExistence(timeout: 10))
        app.descendants(matching: .any)["composer"].firstMatch.typeText("Добавь 73")
        try await pause()
        shot("82-widget-change")
        app.buttons["Отправить"].tap()
        try await expect("Добавь 73")
        XCTAssertTrue(app.buttons["Действия с тредом"].waitForExistence(timeout: 20), "открылся тред агента")

        try await openPage()
        app.buttons["Действия с виджетом Дела"].tap()
        app.buttons["Удалить"].firstMatch.tap()
        XCTAssertTrue(app.staticTexts["Удалить виджет «Дела»?"].waitForExistence(timeout: 10))
        app.buttons["Удалить"].firstMatch.tap()
        try await expect("\"removed\":\"plan\"")
        XCTAssertFalse(text("Забрать пропуск").waitForExistence(timeout: 2))
    }

    @MainActor private func openPage() async throws {
        app.buttons["Треды"].firstMatch.tap()
        let more = app.buttons["Ещё"].firstMatch
        XCTAssertTrue(more.waitForExistence(timeout: 20))
        try await pause()
        more.tap()
        app.buttons["Виджеты"].firstMatch.tap()
    }

    private func pause() async throws { try await Task.sleep(for: .milliseconds(900)) }
}
