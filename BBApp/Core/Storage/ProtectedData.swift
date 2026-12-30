import UIKit

/// Кэш, черновики и очередь зашифрованы, пока телефон заблокирован, а тихий пуш поднимает приложение и тогда.
enum ProtectedData {
    /// На активном экране телефон точно разблокирован, даже если система ещё не успела об этом сказать.
    static var isAvailable: Bool { UIApplication.shared.isProtectedDataAvailable || UIApplication.shared.applicationState == .active }

    /// Возвращается сразу, если файлы уже читаются.
    static func wait(_ center: NotificationCenter = .default, isAvailable check: (() -> Bool)? = nil) async {
        let isAvailable = check ?? { Self.isAvailable }
        guard !isAvailable() else { return }
        let (unlocks, unlocked) = AsyncStream<Void>.makeStream()
        let watches = [UIApplication.protectedDataDidBecomeAvailableNotification, UIApplication.didBecomeActiveNotification].map { name in
            center.addObserver(forName: name, object: nil, queue: nil) { _ in unlocked.yield() }
        }
        defer { watches.forEach { center.removeObserver($0) } }
        // Разблокировать могли между проверкой и подпиской.
        guard !isAvailable() else { return }
        for await _ in unlocks { break }
    }
}
