import UIKit
import UserNotifications
import Observation
import WidgetKit

/// Уведомления о тредах: разрешение, регистрация телефона в bb и нажатия.
@Observable
final class PushCenter: NSObject {
    enum Access: Hashable { case unknown, allowed, denied }

    struct Source {
        var add: (_ token: String, _ label: String) async throws -> String
        var remove: (_ id: String) async throws -> Void
        /// Тред уже на экране, баннер о нём только помешает.
        var isOnScreen: (_ thread: String) -> Bool
    }

    static let shared = PushCenter()

    private(set) var access = Access.unknown
    private(set) var isEnabled: Bool
    /// Тред из нажатого уведомления. Главный экран откроет его, как только появится.
    var requestedThread: String?
    /// Набранное в уведомлении, что не ушло: вернётся черновиком в поле ввода.
    private(set) var unsent: [String: String]

    @ObservationIgnored var source: Source?
    @ObservationIgnored private let defaults: UserDefaults
    @ObservationIgnored private let replies: PushReplies
    @ObservationIgnored private var token: String?
    @ObservationIgnored private var isRegistering = false
    private static let enabledKey = "push.enabled", idKey = "push.id", unsentKey = "push.unsent"
    /// iOS даёт на ответ в фоне около 30 секунд. Останавливаемся раньше, чтобы успеть сказать о неудаче.
    private static let replyTime: Duration = .seconds(22)

    init(defaults: UserDefaults = .standard, replies: PushReplies = .live) {
        self.defaults = defaults
        self.replies = replies
        unsent = defaults.dictionary(forKey: Self.unsentKey) as? [String: String] ?? [:]
        isEnabled = defaults.object(forKey: Self.enabledKey) == nil || defaults.bool(forKey: Self.enabledKey)
        super.init()
    }

    /// Телефон вошёл в bb, вернулся на экран или снова на связи: спрашиваем разрешение, если ещё не спрашивали, и обновляем регистрацию.
    func refresh() async {
        guard isEnabled, source != nil else { return }
        let granted = (try? await UNUserNotificationCenter.current().requestAuthorization(options: [.alert, .sound])) ?? false
        access = granted ? .allowed : .denied
        // Пока iOS показывала вопрос, могли выйти или выключить уведомления.
        guard granted, isEnabled, source != nil else { return }
        if token == nil { UIApplication.shared.registerForRemoteNotifications() } else { await register() }
    }

    func setEnabled(_ next: Bool) {
        isEnabled = next
        defaults.set(next, forKey: Self.enabledKey)
        Task { if next { await refresh() } else { await unregister() } }
    }

    func received(_ token: Data) async {
        self.token = PushToken.string(token, bundle: Bundle.main.bundleIdentifier ?? "")
        await register()
    }

    /// Не вышло сейчас, повторим при следующей связи с bb. Повторная регистрация того же токена его только обновляет.
    private func register() async {
        guard let token, let source, isEnabled, !isRegistering else { return }
        isRegistering = true
        defer { isRegistering = false }
        guard let id = try? await source.add(token, "\(UIDevice.current.name), приложение bb") else { return }
        defaults.set(id, forKey: Self.idKey)
        // Выключили, пока регистрировались.
        if !isEnabled { await unregister() }
    }

    private func unregister() async {
        disconnect()
        guard let id = defaults.string(forKey: Self.idKey), let source else { return }
        do {
            try await source.remove(id)
            defaults.removeObject(forKey: Self.idKey)
        } catch {}
    }

    /// Вышли из bb. К серверу доступа уже нет, но Apple перестанет принимать пуши на этот телефон, и bb сам его забудет.
    func disconnect() {
        token = nil
        UIApplication.shared.unregisterForRemoteNotifications()
        UNUserNotificationCenter.current().removeAllDeliveredNotifications()
    }

    func signedOut() {
        source = nil
        requestedThread = nil
        _ = takeUnsent()
        defaults.removeObject(forKey: Self.idKey)
        disconnect()
    }

    // MARK: Ответ из уведомления

    /// Приложение может быть закрыто, поэтому ни экрана, ни входа в `AppModel` здесь не ждём.
    func answer(_ reply: PushReply, to message: PushMessage, title: String) async {
        guard let thread = message.threadId else { return }
        let time = UIApplication.shared.beginBackgroundTask()
        defer { UIApplication.shared.endBackgroundTask(time) }
        let sending = Task { [replies] in await replies.send(reply, thread: thread, interaction: message.interactionId) }
        let limit = Task {
            try await Task.sleep(for: Self.replyTime)
            sending.cancel()
        }
        let outcome = await sending.value
        limit.cancel()
        switch outcome {
        case .sent:
            await clear([thread])
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.waiting)
        case .late:
            keep(reply, thread)
            await report("Агент уже не ждёт этого ответа", title: title, thread: thread)
        case .failed(let reason):
            keep(reply, thread)
            await report(reason, title: title, thread: thread)
        }
    }

    private func keep(_ reply: PushReply, _ thread: String) {
        guard let text = reply.text else { return }
        unsent[thread] = [unsent[thread], text].compactMap(\.self).joined(separator: "\n")
        defaults.set(unsent, forKey: Self.unsentKey)
    }

    func takeUnsent() -> [String: String] {
        defer {
            unsent = [:]
            defaults.removeObject(forKey: Self.unsentKey)
        }
        return unsent
    }

    private func report(_ text: String, title: String, thread: String) async {
        let content = UNMutableNotificationContent()
        content.title = title
        content.body = text
        content.sound = .default
        content.threadIdentifier = thread
        content.userInfo = ["kind": PushMessage.unsent, "threadId": thread]
        try? await UNUserNotificationCenter.current().add(UNNotificationRequest(identifier: UUID().uuidString, content: content, trigger: nil))
    }

    /// Убирает из центра уведомлений то, что уже прочитано.
    func clear(_ threads: Set<String>, deliveredBefore date: Date = .distantFuture) async {
        guard !threads.isEmpty else { return }
        await PushSweep.remove { $0.date < date && threads.contains(PushMessage($0.request.content.userInfo).threadId ?? "") }
    }
}

extension PushCenter: UNUserNotificationCenterDelegate {
    func userNotificationCenter(_ center: UNUserNotificationCenter, willPresent notification: UNNotification) async -> UNNotificationPresentationOptions {
        let message = PushMessage(notification.request.content.userInfo)
        if !message.isUnsent, let thread = message.threadId, source?.isOnScreen(thread) == true { return [] }
        return [.banner, .list, .sound]
    }

    func userNotificationCenter(_ center: UNUserNotificationCenter, didReceive response: UNNotificationResponse) async {
        let content = response.notification.request.content
        let message = PushMessage(content.userInfo)
        if response.actionIdentifier == UNNotificationDefaultActionIdentifier {
            requestedThread = message.threadId
        } else if let reply = PushReply(action: response.actionIdentifier, text: (response as? UNTextInputNotificationResponse)?.userText) {
            await answer(reply, to: message, title: content.title)
        }
    }
}

/// SwiftUI не отдаёт токен и тихие пуши, их получает делегат приложения.
final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(_ application: UIApplication, didFinishLaunchingWithOptions options: [UIApplication.LaunchOptionsKey: Any]? = nil) -> Bool {
        // Нажатие, которое запустило приложение, приходит сразу после этого метода.
        UNUserNotificationCenter.current().delegate = PushCenter.shared
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken token: Data) {
        Task { await PushCenter.shared.received(token) }
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable: Any],
                     fetchCompletionHandler done: @escaping (UIBackgroundFetchResult) -> Void) {
        let message = PushMessage(userInfo)
        guard message.isDismissal, let thread = message.threadId else { return done(.noData) }
        Task {
            if message.read.isEmpty { await PushCenter.shared.clear([thread]) } else { await PushSweep.run(message.read) }
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.waiting)
            done(.newData)
        }
    }
}
