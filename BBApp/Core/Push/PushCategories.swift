import UserNotifications

/// Кнопки iOS берёт не из самого уведомления, а из зарегистрированной категории. Подписи у вопросов свои,
/// поэтому категорию под вопрос заводим перед показом.
nonisolated enum PushCategories {
    /// Лишние убираем не сразу: уведомление с только что заведённой категорией может быть ещё в пути.
    private static let limit = 40

    /// Возвращает имя категории, которое нужно поставить уведомлению.
    static func register(_ buttons: [PushButton], for interaction: String?) async -> String {
        let center = UNUserNotificationCenter.current()
        let id = ([interaction] + buttons.map(\.id)).compactMap(\.self).joined(separator: ".")
        let category = UNNotificationCategory(identifier: id, actions: buttons.map(action), intentIdentifiers: [])
        // Набор общий: если рядом пришло ещё одно уведомление, наша запись могла потеряться.
        for _ in 0..<3 {
            let known = await center.notificationCategories()
            if known.contains(where: { $0.identifier == id }) { break }
            var kept = known
            if known.count > limit {
                // Категории прежних вопросов нужны, пока их уведомления не убраны.
                let used = Set(await center.deliveredNotifications().map(\.request.content.categoryIdentifier))
                kept = known.filter { used.contains($0.identifier) }
            }
            center.setNotificationCategories(kept.union([category]))
        }
        return id
    }

    private static func action(_ button: PushButton) -> UNNotificationAction {
        // Разблокировки не просим: отвечать можно прямо с экрана блокировки.
        if case .reply = button {
            return UNTextInputNotificationAction(identifier: button.id, title: button.title, options: [], textInputButtonTitle: "Отправить", textInputPlaceholder: "Ответ агенту")
        }
        return UNNotificationAction(identifier: button.id, title: button.title, options: button == .deny ? .destructive : [])
    }
}
