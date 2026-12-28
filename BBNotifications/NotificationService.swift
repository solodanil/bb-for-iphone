import UserNotifications
import WidgetKit

/// Успевает до показа уведомления спросить у bb, чего ждёт агент, поставить нужные кнопки и иконку проекта.
/// Не вышло или не успели: уведомление придёт таким, каким его прислал посредник, без кнопок.
nonisolated final class NotificationService: UNNotificationServiceExtension {
    private let lock = NSLock()
    private var deliver: ((UNNotificationContent) -> Void)?
    private var original: UNNotificationContent?
    private var work: Task<Void, Never>?

    override func didReceive(_ request: UNNotificationRequest, withContentHandler deliver: @escaping (UNNotificationContent) -> Void) {
        let content = request.content
        lock.withLock {
            self.deliver = deliver
            original = content
        }
        work = Task { [weak self] in
            // Кто-то начал или перестал ждать: виджет на экране блокировки должен это показать.
            WidgetCenter.shared.reloadTimelines(ofKind: WidgetKind.waiting)
            async let sweep: Void = PushSweep.run(PushMessage(content.userInfo).read)
            let ready = await Self.prepare(content)
            await sweep
            self?.finish(ready ?? content)
        }
    }

    override func serviceExtensionTimeWillExpire() {
        work?.cancel()
        if let original = lock.withLock({ original }) { finish(original) }
    }

    private func finish(_ content: UNNotificationContent) {
        let deliver = lock.withLock {
            defer { self.deliver = nil }
            return self.deliver
        }
        deliver?(content)
    }

    private static func prepare(_ content: UNNotificationContent) async -> UNNotificationContent? {
        let message = PushMessage(content.userInfo)
        guard let thread = message.threadId else { return nil }
        async let avatar = PushAvatar.load(thread: thread)
        let answerable = await addButtons(to: content, message, thread: thread) ?? content
        guard let avatar = await avatar else { return answerable }
        return PushAvatar.dress(answerable, thread: thread, avatar: avatar)
    }

    private static func addButtons(to content: UNNotificationContent, _ message: PushMessage, thread: String) async -> UNNotificationContent? {
        guard let result = content.mutableCopy() as? UNMutableNotificationContent else { return nil }
        // Первым ждёт тот же вопрос, о котором написал посредник.
        guard let interaction = await question(message, thread: thread) else {
            guard message.takesReply else { return nil }
            result.categoryIdentifier = await PushCategories.register([PushCard.answer], for: nil)
            return result
        }
        let card = PushCard(interaction)
        result.subtitle = card.subtitle ?? ""
        result.body = card.body
        result.userInfo[PushMessage.interactionKey] = interaction.id
        if !card.buttons.isEmpty {
            result.categoryIdentifier = await PushCategories.register(card.buttons, for: card.buttons.contains { if case .option = $0 { true } else { false } } ? interaction.id : nil)
        }
        return result
    }

    private static func question(_ message: PushMessage, thread: String) async -> PendingInteraction? {
        guard message.mayWait else { return nil }
        func first() async -> PendingInteraction? {
            try? await SharedClient(timeout: 10).interactions(thread: thread).first { !$0.isResolving }
        }
        if let found = await first() { return found }
        // ask-owner сначала шлёт пуш и только потом показывает вопрос в треде.
        guard message.isFromPlugin, (try? await Task.sleep(for: .seconds(1))) != nil else { return nil }
        return await first()
    }
}
