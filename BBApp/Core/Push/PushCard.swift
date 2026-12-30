import Foundation

/// Кнопка в уведомлении.
nonisolated enum PushButton: Hashable, Sendable {
    case allow, deny
    case option(value: String, label: String)
    case reply(title: String)

    var id: String {
        switch self {
        case .allow: "allow"
        case .deny: "deny"
        case .option(let value, _): "option." + value
        case .reply: "reply"
        }
    }

    var title: String {
        switch self {
        case .allow: "Разрешить"
        case .deny: "Отклонить"
        case .option(_, let label): label
        case .reply(let title): title
        }
    }
}

/// Уведомление о вопросе агента: то же, что на карточке в чате, но целиком в тексте и кнопках.
nonisolated struct PushCard: Hashable, Sendable {
    static let answer = PushButton.reply(title: "Ответить")
    /// Больше вариантов вместе со своим ответом в уведомление не поместится.
    static let optionLimit = 3
    /// Длиннее уведомление обрезаем. Разрешить команду можно и тогда: так решил владелец, целиком она в треде.
    static let lengthLimit = 500, lineLimit = 12

    var subtitle: String?
    var body: String
    var buttons: [PushButton]

    init(_ interaction: PendingInteraction) {
        switch interaction.content {
        case .approval(let approval):
            subtitle = approval.title
            let text = ([approval.command].compactMap(\.self) + approval.details).joined(separator: "\n")
            let isShort = Self.fits(text), isWhole = isShort && !approval.isPartial
            body = isWhole ? text : (isShort ? text : Self.cut(text)) + "\n\nЗдесь не всё. Откройте тред, чтобы прочитать целиком"
            buttons = approval.decisions.contains(.once) ? [.allow] : []
            if approval.decisions.contains(.deny) { buttons.append(.deny) }
        case .questions(let context, let questions):
            guard questions.count == 1, let question = questions.first else {
                body = questions.first?.title ?? interaction.summary
                buttons = []
                return
            }
            // Подпись кнопки iOS обрезает, поэтому варианты с пояснениями повторяем в тексте.
            let isPlain = question.options.allSatisfy { $0.detail == nil && $0.label.count <= 30 }
            let options = isPlain ? [] : question.options.map { option in
                "• " + [option.label, option.detail.map(question.plain)?.replacingOccurrences(of: "\n", with: ". ")].compactMap(\.self).joined(separator: ": ")
            }
            let text = ([context.map(question.plain), question.title].compactMap(\.self) + options).joined(separator: "\n")
            let isWhole = Self.fits(text)
            body = isWhole ? text : Self.cut(text)
            buttons = []
            guard isWhole, !question.isMultiple, question.options.count <= Self.optionLimit else { return }
            buttons = question.options.map { .option(value: $0.value, label: $0.label) }
            if question.allowsText { buttons.append(question.options.isEmpty ? Self.answer : .reply(title: "Свой ответ")) }
        case .plan(let plan):
            subtitle = "План готов"
            body = plan.title
            buttons = []
        case .form(let form):
            // Поля заполняют в чате: у ключей и условий подключения кнопок в уведомлении быть не может.
            subtitle = form.title
            let text = form.text ?? ""
            body = text.isEmpty ? "Откройте тред, чтобы ответить" : Self.fits(text) ? text : Self.cut(text)
            buttons = []
        case .unsupported(let title):
            body = title
            buttons = []
        }
    }

    private static func fits(_ text: String) -> Bool { text.count <= lengthLimit && text.split(separator: "\n", omittingEmptySubsequences: false).count <= lineLimit }

    private static func cut(_ text: String) -> String {
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false).prefix(lineLimit).joined(separator: "\n")
        return lines.prefix(lengthLimit).trimmingCharacters(in: .whitespacesAndNewlines) + "…"
    }
}

nonisolated extension SharedClient {
    func interactions(thread id: String) async throws -> [PendingInteraction] {
        (try await request("GET", "threads/\(id)/interactions").array ?? []).compactMap(PendingInteraction.init)
    }
}
