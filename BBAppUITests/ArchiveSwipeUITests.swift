import XCTest

/// Смахивание треда в архив. Список лежит внутри листалки «список и чат», и она не должна забирать свайп вправо себе.
/// Свой шлюз на порту 43025.
final class ArchiveSwipeUITests: GatewayTestCase {
    override var port: Int { 43025 }

    /// Скорость, откуда по ширине строки, на сколько вбок и на сколько вниз.
    private let long: [(speed: Double, start: Double, dx: Double, dy: Double)] = [
        (300, 0.1, 270, 0), (900, 0.1, 270, 0), (2000, 0.1, 270, 0), (900, 0.3, 250, 30), (2000, 0.3, 250, 30), (900, 0.1, 270, -40),
    ]

    @MainActor func testLongSwipeArchives() async throws {
        try await openList()
        continueAfterFailure = true
        for (index, swipe) in long.enumerated() {
            drag(swipe.speed, from: swipe.start, dx: swipe.dx, dy: swipe.dy)
            let isGone = row.waitForNonExistence(timeout: 2)
            shot("w1-long-\(index)")
            XCTAssertTrue(isGone, "длинный свайп \(swipe)")
            guard isGone else { try await closeButton(); continue }
            let archived = try await state()["archived"] as? [String] ?? []
            XCTAssertTrue(archived.contains("thr_reels"))
            try await mock("restore")
            XCTAssertTrue(row.waitForExistence(timeout: 5))
        }
    }

    @MainActor func testShortSwipeShowsButton() async throws {
        try await openList()
        continueAfterFailure = true
        for (index, speed) in [150.0, 500, 1200].enumerated() {
            drag(speed, from: 0.2, dx: 100, dy: 0)
            let isShown = button.waitForExistence(timeout: 2)
            shot("w2-short-\(index)")
            XCTAssertTrue(isShown, "короткий свайп \(speed)")
            XCTAssertTrue(row.exists)
            try await closeButton()
        }
        drag(500, from: 0.2, dx: 100, dy: 0)
        guard button.waitForExistence(timeout: 2) else { return }
        button.tap()
        XCTAssertTrue(row.waitForNonExistence(timeout: 3))
        try await mock("restore")
        XCTAssertTrue(row.waitForExistence(timeout: 5))

        // Влево по-прежнему открывается чат, вверх список прокручивается, нажатие открывает тред.
        app.swipeUp()
        app.swipeDown()
        app.swipeLeft()
        try await Task.sleep(for: .seconds(1))
        XCTAssertFalse(row.isHittable, "свайп влево убирает список")
        app.buttons["Треды"].firstMatch.tap()
        try await Task.sleep(for: .seconds(1))
        row.tap()
        XCTAssertTrue(app.buttons["Действия с тредом"].waitForExistence(timeout: 5))
    }

    @MainActor private var row: XCUIElement { text("Идеи для рилсов") }
    @MainActor private var button: XCUIElement { app.buttons["В архив"].firstMatch }

    @MainActor private func openList() async throws {
        try await mock("restore")
        launch()
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        app.buttons["Треды"].firstMatch.tap()
        XCTAssertTrue(row.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
    }

    @MainActor private func drag(_ speed: Double, from start: Double, dx: Double, dy: Double) {
        let from = row.coordinate(withNormalizedOffset: CGVector(dx: start, dy: 0.5))
        from.press(forDuration: 0.02, thenDragTo: from.withOffset(CGVector(dx: dx, dy: dy)), withVelocity: XCUIGestureVelocity(speed), thenHoldForDuration: 0)
    }

    /// Прокрутка закрывает открытую кнопку.
    @MainActor private func closeButton() async throws {
        app.swipeUp(velocity: .slow)
        app.swipeDown(velocity: .slow)
        try await Task.sleep(for: .milliseconds(500))
    }
}
