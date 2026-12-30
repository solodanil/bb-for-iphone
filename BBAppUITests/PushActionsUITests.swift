import XCTest

/// Ответы агенту кнопками уведомления. Свой шлюз на порту 43008 с аргументом questions.
/// Кнопки ставит расширение, а оно запускается только от настоящих пушей: шлюзу нужен PUSH_OUTBOX, а файлу отправка через Server/push-relay.
/// Вопрос iOS появляется один раз, поэтому перед прогоном приложение нужно удалить из симулятора.
final class PushActionsUITests: PushTestCase {
    override var port: Int { 43008 }

    @MainActor func testAnswers() async throws {
        try await signIn()
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(1))

        // Варианты вопроса стали кнопками, ответ ушёл, приложение не открылось.
        try await mock("ask-decision-thr_reels")
        try await push("pending-interaction", "thr_reels")
        try await expand("Запускать проверку ночью?")
        XCTAssertTrue(system.buttons["Да"].waitForExistence(timeout: 10))
        XCTAssertTrue(system.buttons["Нет"].exists && system.buttons["Свой ответ"].exists)
        shot("a1-question")
        system.buttons["Да"].tap()
        try await expect(#""choice":1"#)
        XCTAssertNotEqual(app.state, .runningForeground)

        // Команда видна целиком, разрешение разовое. Приложение при этом закрыто.
        app.terminate()
        try await push("pending-interaction", "thr_perm")
        try await expand("xcodebuild -scheme DemoApp build")
        XCTAssertTrue(notification("Разрешить команду?").exists, "видно, на что соглашаемся")
        shot("a2-command")
        system.buttons["Разрешить"].tap()
        try await expect("allow_once")

        // Команда не поместилась: об этом сказано, но разрешить её можно и отсюда.
        try await mock("ask-long-thr_vlog")
        try await push("pending-interaction", "thr_vlog")
        try await expand("Здесь не всё")
        XCTAssertTrue(system.buttons["Отклонить"].waitForExistence(timeout: 10))
        XCTAssertTrue(system.buttons["Разрешить"].exists)
        shot("a3-long")
        // Пока уведомление открыто, ответили с компьютера.
        try await mock("unask-thr_vlog")
        system.buttons["Отклонить"].tap()
        XCTAssertTrue(notification("Агент уже не ждёт этого ответа").waitForExistence(timeout: 20))
        shot("a4-late")

        // Агент закончил: пишем ему дальше.
        try await Task.sleep(for: .seconds(6))
        try await push("turn-finished", "thr_pin")
        try await expand("Агент закончил")
        try await write("Теперь выложи")
        for _ in 0..<40 where try await !received().contains("Теперь выложи") { try await Task.sleep(for: .milliseconds(250)) }
        let sent = try await received()
        XCTAssertEqual(sent.filter { $0 == "Теперь выложи" }.count, 1)

        // Связи нет: сказали об этом, а текст ждёт в поле ввода.
        try await push("turn-finished", "thr_vlog")
        try await expand("Агент закончил")
        try await mock("offline")
        try await write("Проверь ещё раз")
        XCTAssertTrue(notification("Ответ").waitForExistence(timeout: 40))
        shot("a5-failed")
        try await mock("online")
        notification("Ответ").tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        XCTAssertTrue(field("Проверь ещё раз").waitForExistence(timeout: 30), "текст вернулся в поле ввода")
        shot("a6-draft")

        // Тред уже открыт в приложении: текст всё равно появляется, рядом с прежним.
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(6))
        try await push("turn-finished", "thr_vlog")
        try await expand("Агент закончил")
        try await mock("offline")
        try await write("И покороче")
        XCTAssertTrue(notification("Ответ").waitForExistence(timeout: 40))
        try await mock("online")
        app.activate()
        XCTAssertTrue(field("И покороче").waitForExistence(timeout: 15), "открытый чат увидел текст")
        XCTAssertTrue(field("Проверь ещё раз").exists)
        shot("a7-open-chat")
    }

    @MainActor private func field(_ text: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "value CONTAINS %@", text)).firstMatch
    }

    /// Долгое нажатие на баннер раскрывает его целиком вместе с кнопками.
    @MainActor private func expand(_ text: String) async throws {
        let banner = notification(text)
        XCTAssertTrue(banner.waitForExistence(timeout: 20), text)
        banner.press(forDuration: 1.2)
    }

    @MainActor private func write(_ text: String) async throws {
        // Кнопка одна и текстовая: iOS сама сразу открывает поле ввода.
        XCTAssertTrue(system.buttons["Отправить"].waitForExistence(timeout: 10))
        system.typeText(text)
        shot("a0-typing")
        system.buttons["Отправить"].tap()
    }

    private func received() async throws -> [String] { try await state()["received"] as? [String] ?? [] }
}
