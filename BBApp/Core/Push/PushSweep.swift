import Foundation
import UserNotifications

/// Убирает уведомления о тредах, которые прочитали на другом устройстве.
/// iOS доставляет не каждый тихий пуш, поэтому список прочитанного едет в каждом пуше, и его разбирает и приложение, и расширение.
nonisolated enum PushSweep {
    static func run(_ read: [String: Double]) async {
        guard !read.isEmpty else { return }
        await remove { isRead(PushMessage($0.request.content.userInfo), delivered: $0.date, read) }
    }

    static func remove(where isStale: (UNNotification) -> Bool) async {
        let center = UNUserNotificationCenter.current()
        let stale = await center.deliveredNotifications().filter(isStale).map(\.request.identifier)
        guard !stale.isEmpty else { return }
        center.removeDeliveredNotifications(withIdentifiers: stale)
        // Удаление ничего не возвращает. Ответ на следующий запрос значит, что система его уже приняла и процесс можно усыплять.
        _ = await center.deliveredNotifications()
    }

    /// Уведомление новее прочтения остаётся. Время отправки и прочтения ставит посредник, у старых пушей есть только время доставки.
    static func isRead(_ message: PushMessage, delivered: Date, _ read: [String: Double]) -> Bool {
        guard let thread = message.threadId, let readAt = read[thread] else { return false }
        return (message.at ?? delivered.timeIntervalSince1970 * 1000) <= readAt
    }
}
