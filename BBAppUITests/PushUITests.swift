import XCTest

/// Уведомления: разрешение, регистрация, нажатие, прочитанное на другом устройстве и выключатель. Свой шлюз на порту 43006.
/// Вопрос iOS появляется один раз, поэтому перед прогоном приложение нужно удалить из симулятора.
final class PushUITests: PushTestCase {
    override var port: Int { 43006 }

    @MainActor func testNotifications() async throws {
        try await signIn()
        shot("p1-registered")

        // Нажатие на баннер из фона открывает тред.
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(1))
        try await push("turn-finished", "thr_vlog")
        let banner = notification("Влог о походе в горы")
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "баннер")
        shot("p2-banner")
        banner.tap()
        XCTAssertTrue(text("Конец влога").waitForExistence(timeout: 30) || text("Начало влога").exists, "открылся тред")
        shot("p3-opened")

        // Тред уже на экране: баннер не нужен.
        try await push("turn-finished", "thr_vlog")
        XCTAssertFalse(notification("Влог о походе в горы").waitForExistence(timeout: 4), "без баннера об открытом треде")

        // Прочитали на другом устройстве: после захода в приложение уведомление исчезло, непрочитанное осталось.
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(1))
        // Прочитанное кладём последним: оно сверху стопки, а нижние XCTest не видит.
        try await push("turn-finished", "thr_pin")
        try await push("turn-finished", "thr_reels")
        try await Task.sleep(for: .seconds(8))
        openNotificationCenter(expecting: "Идеи для рилсов")
        XCTAssertTrue(notification("Идеи для рилсов").exists)
        shot("p4-center")
        XCUIDevice.shared.press(.home)
        app.activate()
        try await Task.sleep(for: .seconds(5))
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(1))
        openNotificationCenter(expecting: "Координатор")
        shot("p4-cleared")
        XCTAssertTrue(notification("Координатор").exists, "непрочитанное осталось")
        XCTAssertFalse(notification("Идеи для рилсов").exists, "прочитанное убрано")

        // Холодный запуск нажатием.
        app.terminate()
        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(2))
        try await push("turn-finished", "thr_reels")
        XCTAssertTrue(notification("Идеи для рилсов").waitForExistence(timeout: 15))
        notification("Идеи для рилсов").tap()
        XCTAssertTrue(app.wait(for: .runningForeground, timeout: 15))
        XCTAssertTrue(text("Идеи для рилсов").waitForExistence(timeout: 30) && app.buttons["Действия с тредом"].exists, "тред открылся при запуске")
        shot("p5-cold")

        app.buttons["Треды"].firstMatch.tap()
        app.buttons["Ещё"].tap()
        app.buttons["Настройки"].tap()
        let toggle = app.switches["О тредах"]
        XCTAssertTrue(toggle.waitForExistence(timeout: 10))
        try await Task.sleep(for: .seconds(1))
        shot("p6-settings")
        try await theme("dark")
        shot("p7-settings-dark")
        try await theme("light")
        toggle.switches.firstMatch.tap()
        try await expect("pushSubscriptions.remove")
        shot("p8-settings-off")
    }
}

/// Плохая связь: тред из уведомления открывается сразу, не дожидаясь сервера. Свой шлюз на порту 43012, перед прогоном приложение нужно удалить.
final class SlowPushUITests: PushTestCase {
    override var port: Int { 43012 }

    @MainActor func testChatDoesNotWaitForServer() async throws {
        try await mock("slow-0")
        try await signIn()
        app.buttons["Треды"].firstMatch.tap()
        let row = text("Влог о походе в горы")
        XCTAssertTrue(row.waitForExistence(timeout: 15))
        row.tap()
        XCTAssertTrue(text("Конец влога").waitForExistence(timeout: 15))
        // Другой тред на экране, а лента влога уже сохранена.
        app.buttons["Треды"].firstMatch.tap()
        let other = text("Координатор")
        XCTAssertTrue(other.waitForExistence(timeout: 15))
        other.tap()
        try await Task.sleep(for: .seconds(3))

        XCUIDevice.shared.press(.home)
        try await Task.sleep(for: .seconds(1))
        try await mock("slow-8000")
        try await push("turn-finished", "thr_vlog")
        let banner = notification("Влог о походе в горы")
        XCTAssertTrue(banner.waitForExistence(timeout: 15), "баннер")
        banner.tap()
        XCTAssertTrue(text("Конец влога").waitForExistence(timeout: 5), "сохранённая лента видна до ответа сервера")
        shot("p9-slow")
        try await mock("slow-0")
    }
}

/// Общее для проверок уведомлений: вход с разрешением, пуш в симулятор и поиск баннера.
class PushTestCase: GatewayTestCase {
    let system = XCUIApplication(bundleIdentifier: "com.apple.springboard")
    private var device: String { ProcessInfo.processInfo.environment["SIMULATOR_UDID"] ?? "booted" }

    @MainActor func signIn() async throws {
        launch(notifies: true)
        signOutIfNeeded()
        let code = openCodeEntry()
        code.typeText("abcdefgh")
        app.buttons["Подключить"].tap()
        // Иногда XCTest соглашается сам, раньше нас. Главное, что телефон зарегистрировался.
        let allow = system.alerts.buttons.element(boundBy: 1)
        if allow.waitForExistence(timeout: 15) { allow.tap() }
        XCTAssertTrue(app.buttons["Треды"].firstMatch.waitForExistence(timeout: 30))
        try await expect("apns:SoloSystems.BBApp:")
    }

    func push(_ kind: String, _ thread: String) async throws { try await mock("push-\(kind)-\(device)-\(thread)") }

    @MainActor func notification(_ title: String) -> XCUIElement {
        system.descendants(matching: .any).matching(NSPredicate(format: "identifier BEGINSWITH 'NotificationShortLookView' AND label CONTAINS %@", title)).firstMatch
    }

    @MainActor func openNotificationCenter(expecting title: String) {
        for _ in 0..<4 where !notification(title).exists {
            system.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.001))
                .press(forDuration: 0.05, thenDragTo: system.coordinate(withNormalizedOffset: CGVector(dx: 0.2, dy: 0.9)), withVelocity: .fast, thenHoldForDuration: 0.1)
            _ = notification(title).waitForExistence(timeout: 4)
        }
    }
}
