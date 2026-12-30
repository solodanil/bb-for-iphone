import Foundation

/// Вопрос владельцу из плагина «Решения».
nonisolated struct Decision: Hashable, Identifiable, Sendable {
    let id: String
    let threadId: String
    let threadTitle: String
    let createdAt: Date
    let isOpen: Bool
    let context: String?
    let questions: [PendingInteraction.Question]
    /// Чем кончилось, по строке на вопрос; у открытых пусто.
    let outcomes: [String]

    init?(_ raw: JSONValue) {
        let items = raw["ask"]?["questions"]?.array ?? []
        let questions = items.enumerated().compactMap { PendingInteraction.Question(decision: $1, index: $0) }
        guard let id = raw["id"]?.string, let thread = raw["threadId"]?.string, !questions.isEmpty, questions.count == items.count else { return nil }
        self.id = id
        threadId = thread
        threadTitle = raw["threadTitle"]?.string?.nonEmpty ?? "Тред"
        createdAt = raw["createdAt"]?.date ?? .distantPast
        context = raw["ask"]?["context"]?.string
        self.questions = questions
        let status = raw["status"]?.string
        isOpen = status == "open"
        let answers = raw["answer"]?["answers"]?.array ?? []
        outcomes = switch status {
        case "answered":
            questions.enumerated().map { index, question in
                guard answers.indices.contains(index) else { return "Отвечено" }
                let choice = answers[index]["choice"]?.int.flatMap { question.options.indices.contains($0 - 1) ? question.options[$0 - 1].label : nil }
                return [choice, answers[index]["comment"]?.string?.nonEmpty].compactMap(\.self).joined(separator: ", ").nonEmpty ?? "Отвечено"
            }
        case "withdrawn": questions.map { _ in "Агент забрал вопрос" }
        case "open": []
        default: questions.map { _ in "Закрыто без ответа" }
        }
    }

    /// Вторая строка свёрнутой карточки.
    var hint: String {
        guard questions.count == 1, let question = questions.first else { return Ru.plural(questions.count, "вопрос", "вопроса", "вопросов") }
        let count = Ru.plural(question.options.count, "вариант", "варианта", "вариантов")
        guard let advice = question.options.first(where: { $0.value == question.recommended }) else { return count }
        return "\(count), советует «\(advice.label)»"
    }
}

nonisolated struct DecisionList: Hashable, Sendable {
    var open: [Decision]
    let recent: [Decision]

    init(_ raw: JSONValue) {
        open = (raw["open"]?.array ?? []).compactMap(Decision.init).sorted { $0.createdAt > $1.createdAt }
        recent = (raw["recent"]?.array ?? []).compactMap(Decision.init)
    }

    /// Какой вопрос раскрыт. Пришедший позже его не сворачивает: на него могут уже отвечать.
    func unfolded(_ opened: String?) -> String? { open.contains { $0.id == opened } ? opened : open.first?.id }
}

/// Ответ, который ещё выбирают: на каждый вопрос вариант, свои слова или и то и другое.
nonisolated struct DecisionForm: Hashable, Sendable {
    let questions: [PendingInteraction.Question]
    private(set) var choices: [String: String]
    var comments: [String: String] = [:]

    init(_ decision: Decision) {
        questions = decision.questions
        choices = Dictionary(uniqueKeysWithValues: decision.questions.compactMap { question in question.recommended.map { (question.id, $0) } })
    }

    /// Повторное нажатие снимает выбор: тогда отвечают своими словами.
    mutating func toggle(_ value: String, in question: String) {
        choices[question] = choices[question] == value ? nil : value
    }

    var canSend: Bool { questions.allSatisfy { choices[$0.id] != nil || !comment($0.id).isEmpty } }

    var body: JSONValue {
        ["answers": .array(questions.map { question in
            ["choice": choices[question.id].flatMap(Int.init).map(JSONValue.int) ?? .null, "comment": .string(comment(question.id))]
        })]
    }

    private func comment(_ question: String) -> String { (comments[question] ?? "").trimmingCharacters(in: .whitespacesAndNewlines) }
}
