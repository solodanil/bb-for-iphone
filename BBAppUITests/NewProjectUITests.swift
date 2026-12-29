import XCTest

/// Новый проект с телефона: форма, выбор папки, занятая папка и тред в созданном проекте. Свой шлюз на порту 43031.
final class NewProjectUITests: GatewayTestCase {
    override var port: Int { 43031 }

    @MainActor func testCreatesProjectAndStartsThread() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        try await Task.sleep(for: .seconds(2))
        let composer = app.descendants(matching: .any)["composer"].firstMatch
        composer.tap()

        try await openForm()
        let name = app.textFields["project-name"]
        XCTAssertTrue(text("vps").exists, "впервые предлагаем машину, которая всегда включена")
        XCTAssertTrue(text("Новая в Projects").exists)
        XCTAssertFalse(app.buttons["Создать"].isEnabled)
        name.typeText("Eurotrip")
        XCTAssertTrue(text("В этой папке уже есть проект Eurotrip").waitForExistence(timeout: 5))
        shot("n2-taken")
        app.buttons["Открыть"].tap()
        await expectPicked("Eurotrip")

        try await openForm()
        name.typeText("podcast")
        XCTAssertTrue(text("Папка ~/Projects/podcast уже есть").waitForExistence(timeout: 5))
        name.typeText(" 2")
        XCTAssertTrue(text("Появится папка ~/Projects/podcast 2").waitForExistence(timeout: 5))
        shot("n3-new")
        try await theme("dark")
        shot("n4-new-dark")
        text("Новая в Projects").tap()
        XCTAssertTrue(app.buttons["Создать папку здесь"].waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        shot("n5-folders-dark")
        try await theme("light")
        shot("n6-folders")
        app.buttons["podcast"].tap()
        XCTAssertTrue(app.buttons["ios"].waitForExistence(timeout: 10))
        app.buttons["Создать папку здесь"].firstMatch.tap()
        XCTAssertTrue(text("Появится папка ~/Projects/podcast/podcast 2").waitForExistence(timeout: 10))
        app.buttons["Создать"].tap()
        await expectPicked("podcast 2")
        try await expect("/home/demo/Projects/podcast/podcast 2")
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(app.keyboards.firstMatch.exists, "после создания можно писать дальше")
        shot("n7-picked")

        try await openForm()
        XCTAssertTrue(text("Новая в podcast").waitForExistence(timeout: 10), "место запомнилось")
        app.buttons["Отмена"].tap()
        // Проект без тредов в ряду появляется, только пока выбран, а на экране «Проекты» он есть всегда.
        let created = app.buttons["podcast 2"].firstMatch
        XCTAssertTrue(created.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        // Последний ряд сначала закрыт строкой поиска.
        app.swipeUp()
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(text("Без папки").exists && created.isHittable)
        shot("n8-all")
        created.tap()
        await expectPicked("podcast 2")
        composer.tap()
        composer.typeText("Привет")
        app.buttons["Отправить"].firstMatch.tap()
        try await expect(#""project":"proj_new"#)
    }

    /// Выбранный проект подсвечен в ряду, даже если тредов в нём ещё нет.
    @MainActor private func expectPicked(_ name: String) async {
        let tile = app.buttons[name].firstMatch
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isSelected == true"), object: tile)], timeout: 10)
    }

    @MainActor private func openForm() async throws {
        let all = app.buttons["Все проекты"]
        XCTAssertTrue(all.waitForExistence(timeout: 10))
        for _ in 0..<4 where all.frame.maxX > app.frame.width {
            let row = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: 300, dy: all.frame.midY))
            row.press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: -250, dy: 0)))
            try await Task.sleep(for: .seconds(1))
        }
        all.tap()
        let add = app.buttons["Новый проект"]
        XCTAssertTrue(add.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        shot("n1-list")
        add.tap()
        XCTAssertTrue(app.textFields["project-name"].waitForExistence(timeout: 10))
        XCTAssertTrue(text("Новая в").waitForExistence(timeout: 10))
    }
}
