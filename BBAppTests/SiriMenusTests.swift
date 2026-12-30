import Testing
import UIKit
@testable import BBApp

@MainActor struct SiriMenusTests {
    /// Упадёт, если в новой iOS свойство пропадёт: тогда «Спросить Siri» вернётся в меню.
    @Test func sceneHidesAskSiri() throws {
        guard #available(iOS 27, *) else { return }
        let scene = try #require(UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first)
        #expect(SiriMenus.isSupported(by: scene))
        SiriMenus.hide()
        #expect(scene.value(forKey: SiriMenus.key) as? Int == SiriMenus.hidden)
    }
}
