import XCTest

/// Проект нового треда: подсвечивается по тексту, снимается и выбирается из списка. Свой шлюз на порту 43011.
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

        XCTAssertFalse(app.buttons["Диплом"].exists, "в ряду только недавние")
        app.buttons["Все проекты"].tap()
        XCTAssertTrue(text("Недавние").waitForExistence(timeout: 10))
        XCTAssertTrue(app.buttons["Без проекта"].exists, "можно выбрать «Без проекта»")
        try await Task.sleep(for: .seconds(1))
        shot("p3-picker")
        try await theme("dark")
        shot("p4-picker-dark")
        try await theme("light")
        // Первый свайп может только поднять лист, поэтому листаем, пока папка не появится.
        for _ in 0..<4 where !app.buttons["Клиенты"].exists || !app.buttons["Клиенты"].isHittable {
            app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.85))
                .press(forDuration: 0.05, thenDragTo: app.coordinate(withNormalizedOffset: CGVector(dx: 0.5, dy: 0.45)))
            try await Task.sleep(for: .seconds(1))
        }
        XCTAssertTrue(app.buttons["Клиенты"].waitForExistence(timeout: 5))
        app.buttons["Клиенты"].tap()
        XCTAssertTrue(app.buttons["Отчёты"].waitForExistence(timeout: 5))
        shot("p5-folder")
        let search = app.searchFields["Найти проект"]
        search.tap()
        search.typeText("дипл")
        XCTAssertTrue(app.buttons["Диплом"].waitForExistence(timeout: 5))
        shot("p6-search")
        app.buttons["Диплом"].tap()
        XCTAssertTrue(app.buttons["Диплом"].waitForExistence(timeout: 10), "выбранный встал в ряд")
        XCTAssertTrue(app.buttons["Диплом"].isSelected)
        XCTAssertTrue(app.buttons["Все проекты"].exists)
        try await Task.sleep(for: .seconds(1))
        XCTAssertTrue(app.keyboards.firstMatch.exists, "после выбора можно писать дальше")
        shot("p7-picked")
    }
}
