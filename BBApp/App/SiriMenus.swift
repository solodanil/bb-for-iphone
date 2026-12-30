import UIKit

/// iOS 27 сама добавляет «Спросить Siri» в контекстные меню и меню выделенного текста. Открытого способа отказаться у Apple нет,
/// поэтому просим об этом сцену её внутренним свойством: его наследует всё, что в ней показано. Если свойство уберут, пункт просто вернётся.
enum SiriMenus {
    static let key = "preferredIntelligentAssistantVisibility"
    static let hidden = 2

    static func isSupported(by scene: UIWindowScene) -> Bool {
        scene.responds(to: Selector(("_setPreferredIntelligentAssistantVisibility:"))) && scene.responds(to: Selector(("_preferredIntelligentAssistantVisibility")))
    }

    static func hide() {
        for case let scene as UIWindowScene in UIApplication.shared.connectedScenes where isSupported(by: scene) {
            scene.setValue(hidden, forKey: key)
        }
    }
}
