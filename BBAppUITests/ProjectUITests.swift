import XCTest

/// Проект нового треда: выбирается по тексту и сам выезжает к краю, снимается, берётся из ряда и с экрана «Проекты». Свой шлюз на порту 43011, режим projects.
final class ProjectUITests: GatewayTestCase {
    override var port: Int { 43011 }

    @MainActor func testProjectFollowsTextAndHand() async throws {
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        try await Task.sleep(for: .seconds(2))

        let composer = app.descendants(matching: .any)["composer"].firstMatch
        let header = app.buttons["Треды"].firstMatch.frame.minY
        composer.tap()
        let trip = app.buttons["Eurotrip"]
        XCTAssertTrue(trip.waitForExistence(timeout: 10))
        XCTAssertFalse(trip.isSelected)
        shot("p1-empty")
        composer.typeText("Собери билеты для поездки")
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == true"), object: trip)], timeout: 15)
        try await Task.sleep(for: .seconds(1))
        shot("p2-detected")
        trip.tap()
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "isSelected == false"), object: trip)], timeout: 5)

        // Другой текст, другой проект: он был за краем и выезжает к началу ряда сам.
        try await clear(composer)
        composer.typeText("Собери вопросы к лекции")
        try await expectFirst(app.buttons["Курс"])
        shot("p3-detected-far")
        // Проекта нет среди недавних: он на время встаёт первым.
        try await clear(composer)
        XCTAssertFalse(app.buttons["Диплом"].exists, "в ряду только недавние")
        composer.typeText("Проверь список литературы в дипломе")
        try await expectFirst(app.buttons["Диплом"])
        shot("p3-detected-outside")

        // Выбранное рукой остаётся под пальцем, и текст его больше не меняет.
        let vlog = app.buttons["Влог"]
        try await reveal(vlog, by: 120)
        vlog.tap()
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(vlog.isSelected && !app.buttons["Диплом"].exists)
        composer.typeText(" и собери билеты для поездки")
        try await Task.sleep(for: .seconds(3))
        XCTAssertTrue(vlog.isSelected)
        shot("p4-hand")

        let all = app.buttons["Все проекты"]
        try await reveal(all, by: -200)
        shot("p5-end")
        all.tap()
        XCTAssertTrue(app.navigationBars["Проекты"].waitForExistence(timeout: 10))
        XCTAssertTrue(text("Клиенты").exists && app.buttons["Отчёты"].isHittable, "папки уже раскрыты")
        try await Task.sleep(for: .seconds(1))
        shot("p6-all")
        try await theme("dark")
        shot("p6-all-dark")
        try await theme("light")
        // Ушли, ничего не выбрав: проект прежний, писать можно дальше.
        app.navigationBars.buttons.firstMatch.tap()
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10))
        XCTAssertTrue(vlog.isSelected)

        try await reveal(all, by: -200)
        all.tap()
        let search = app.textFields["project-search"]
        XCTAssertTrue(search.waitForExistence(timeout: 10))
        search.tap()
        search.typeText("отч")
        XCTAssertTrue(app.buttons["podcast iOS"].waitForNonExistence(timeout: 5))
        shot("p7-search")
        let work = app.buttons["Отчёты"]
        work.tap()
        XCTAssertTrue(app.navigationBars["Проекты"].waitForNonExistence(timeout: 10))
        XCTAssertTrue(work.waitForExistence(timeout: 10) && work.isSelected)
        XCTAssertTrue(app.keyboards.firstMatch.waitForExistence(timeout: 10), "после выбора можно писать дальше")
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(work.isHittable)
        XCTAssertEqual(app.buttons["Треды"].firstMatch.frame.minY, header, accuracy: 1, "шапка на месте и после поиска")
        shot("p8-picked")
    }

    /// Подобранный по тексту проект стоит у левого края, рядом с иконкой видно имя.
    @MainActor private func expectFirst(_ tile: XCUIElement) async throws {
        await fulfillment(of: [XCTNSPredicateExpectation(predicate: NSPredicate(format: "exists == true AND isSelected == true"), object: tile)], timeout: 15)
        try await Task.sleep(for: .seconds(1))
        XCTAssertEqual(tile.frame.minX, 20, accuracy: 2)
        XCTAssertGreaterThan(tile.frame.width, 80)
    }

    /// Листает ряд проектов, пока кнопка не окажется на экране целиком.
    @MainActor private func reveal(_ button: XCUIElement, by shift: CGFloat) async throws {
        let width = app.frame.width
        for _ in 0..<6 where button.frame.minX < 0 || button.frame.maxX > width {
            let row = app.coordinate(withNormalizedOffset: .zero).withOffset(CGVector(dx: width / 2, dy: button.frame.midY))
            row.press(forDuration: 0.05, thenDragTo: row.withOffset(CGVector(dx: shift, dy: 0)))
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertTrue(button.isHittable)
    }

    @MainActor private func clear(_ field: XCUIElement) async throws {
        field.typeText(String(repeating: XCUIKeyboardKey.delete.rawValue, count: 45))
        try await Task.sleep(for: .seconds(1))
    }
}
