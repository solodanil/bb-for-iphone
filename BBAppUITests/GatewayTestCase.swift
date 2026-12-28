import XCTest

/// Проверка с фиктивным шлюзом BBAppTests/Tools/mock-gateway.mjs. Без запущенного шлюза тест пропускается.
class GatewayTestCase: XCTestCase {
    var port: Int { 42998 }
    private var gateway: String { "http://127.0.0.1:\(port)" }
    private(set) var app: XCUIApplication!

    override func record(_ issue: XCTIssue) {
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: URL(filePath: "/tmp/bbapp-shots/99-failure-\(port).png"))
        super.record(issue)
    }

    override func setUp() async throws {
        continueAfterFailure = false
        do { _ = try await state() } catch { throw XCTSkip("Шлюз не запущен") }
        try await mock("online")
        app = XCUIApplication()
    }

    /// Системный вопрос об уведомлениях закрыл бы экран, поэтому он нужен только тесту самих уведомлений.
    @MainActor func launch(notifies: Bool = false) {
        app.launchArguments = ["-login.address", "http://demo.localhost:\(port)"] + (notifies ? [] : ["-push.enabled", "NO"])
        app.launch()
    }

    @MainActor func signOutIfNeeded() {
        let again = app.buttons["Войти снова"]
        if again.waitForExistence(timeout: 2) { return again.tap() }
        guard app.buttons["Треды"].firstMatch.exists else { return }
        for title in ["Треды", "Ещё", "Настройки", "Отключить телефон", "Отключить"] {
            let button = app.buttons[title].firstMatch
            // Новый шлюз не знает телефон из прошлого прогона и может отключить его в любой момент.
            for _ in 0..<40 where !button.exists && !again.exists { _ = button.waitForExistence(timeout: 0.5) }
            if again.exists { return again.tap() }
            XCTAssertTrue(button.exists, title)
            button.tap()
        }
    }

    /// Сразу после выхода первое нажатие может достаться закрывающемуся листу настроек, поэтому, как и человек, нажимаем ещё раз.
    @MainActor func openCodeEntry() -> XCUIElement {
        let code = app.textFields["pairing-code"]
        for _ in 0..<2 where !code.exists {
            app.buttons["Ввести код вручную"].tap()
            _ = code.waitForExistence(timeout: 10)
        }
        XCTAssertTrue(code.exists, "открылось поле кода")
        return code
    }

    @MainActor func text(_ part: String) -> XCUIElement {
        app.descendants(matching: .any).matching(NSPredicate(format: "label CONTAINS %@", part)).firstMatch
    }

    @MainActor func shot(_ name: String) {
        let data = XCUIScreen.main.screenshot().pngRepresentation
        try? data.write(to: URL(filePath: "/tmp/bbapp-shots/\(name).png"))
    }

    /// XCUIDevice.appearance в симуляторе не срабатывает, тему переключает шлюз через simctl.
    func theme(_ name: String) async throws {
        try await mock("theme-\(name)-\(ProcessInfo.processInfo.environment["SIMULATOR_UDID"] ?? "booted")")
        try await Task.sleep(for: .seconds(2))
    }

    func mock(_ action: String) async throws {
        var request = URLRequest(url: URL(string: "\(gateway)/mock/\(action)")!)
        request.httpMethod = "POST"
        _ = try await URLSession.shared.data(for: request)
    }

    func state() async throws -> [String: Any] {
        let (data, _) = try await URLSession.shared.data(from: URL(string: "\(gateway)/mock/state")!)
        return try JSONSerialization.jsonObject(with: data) as? [String: Any] ?? [:]
    }

    /// Шлюз получил ответ с этим словом.
    func expect(_ part: String) async throws {
        for _ in 0..<40 {
            let answers = try await state()["answers"] ?? []
            if String(decoding: try JSONSerialization.data(withJSONObject: answers, options: .withoutEscapingSlashes), as: UTF8.self).contains(part) { return }
            try await Task.sleep(for: .milliseconds(250))
        }
        XCTFail("Шлюз не получил «\(part)»")
    }
}
