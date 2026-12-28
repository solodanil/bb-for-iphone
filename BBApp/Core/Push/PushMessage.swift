import Foundation

/// То, что посредник кладёт в пуш рядом с текстом. Вопрос, на который отвечают кнопки, дописывает расширение.
nonisolated struct PushMessage: Hashable, Sendable {
    static let interactionKey = "interactionId"
    static let unsent = "reply-failed"

    let kind: String?
    let threadId: String?
    let interactionId: String?
    /// Когда посредник отправил пуш, в миллисекундах.
    let at: Double?
    /// Что прочитали за сутки: тред и время в миллисекундах.
    let read: [String: Double]

    init(_ userInfo: [AnyHashable: Any]) {
        kind = userInfo["kind"] as? String
        threadId = userInfo["threadId"] as? String
        interactionId = userInfo[Self.interactionKey] as? String
        at = userInfo["at"] as? Double
        read = userInfo["read"] as? [String: Double] ?? [:]
    }

    /// Тихий пуш: тред прочитали на другом устройстве, уведомление о нём пора убрать.
    var isDismissal: Bool { kind == "dismiss" }
    /// Уведомление от другого плагина bb: и вопрос ask-owner, и конец работы от quiet-finish приходят с одной пометкой.
    var isFromPlugin: Bool { kind == "message" }
    /// Агент, возможно, остановился на вопросе: точно знает только сервер.
    var mayWait: Bool { kind == "pending-interaction" || isFromPlugin }
    /// Если вопроса нет, агенту можно написать дальше.
    var takesReply: Bool { kind == "turn-finished" || kind == "thread-error" || isFromPlugin }
    /// Своё уведомление о том, что ответ не ушёл.
    var isUnsent: Bool { kind == Self.unsent }
}

/// Плагин хранит токены Expo строкой, а свои мы помечаем: по метке посредник шлёт их прямо в Apple.
nonisolated enum PushToken {
    static func string(_ token: Data, bundle: String) -> String {
        "apns:\(bundle):" + token.map { String(format: "%02x", $0) }.joined()
    }
}
