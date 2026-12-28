import XCTest

/// Нажатия на виджеты экрана блокировки. Свой шлюз на порту 43010 с аргументом questions.
final class LockWidgetUITests: PushTestCase {
    override var port: Int { 43010 }

    @MainActor func testLinks() async throws {
        try await signIn()

        app.open(try XCTUnwrap(URL(string: "bb-widget://usage")))
        XCTAssertTrue(app.staticTexts["Расход"].firstMatch.waitForExistence(timeout: 15))
        shot("w1-usage")

        // Приложение закрыто: нажатие запускает его и сразу открывает тред.
        app.terminate()
        app.open(try XCTUnwrap(URL(string: "bb-widget://thread/thr_perm")))
        XCTAssertTrue(app.buttons["Разрешить один раз"].firstMatch.waitForExistence(timeout: 30))
        shot("w2-thread")
    }
}
