import Foundation
import Observation

/// Вопросы открытого треда и ответы на них.
@Observable
final class InteractionStore {
    struct Source {
        var load: (String) async throws -> [PendingInteraction]
        var resolve: (PendingInteraction, JSONValue) async throws -> Void
        var answerDecision: (String, PendingInteraction, JSONValue) async throws -> Void
        var cancel: (PendingInteraction) async throws -> Void
    }

    let threadId: String
    private(set) var current: PendingInteraction?
    private(set) var form: QuestionForm?
    /// Поля формы плагина. На диск и в черновики не попадают: в них бывают ключи.
    private(set) var input: InputForm?
    private(set) var isSending = false
    private(set) var error: String?

    @ObservationIgnored private let source: Source
    /// Ответ, который начали с дома и не отправили: его вариант уже отмечен.
    @ObservationIgnored private let started: HomeQuestions.Reply?
    /// Уже отвеченные: сервер ещё может вернуть их в списке, показывать второй раз не надо.
    @ObservationIgnored private var settled: Set<String> = []
    @ObservationIgnored private var refreshing: Task<Void, Never>?
    @ObservationIgnored private var isStale = false

    init(threadId: String, started: HomeQuestions.Reply? = nil, source: Source) {
        self.threadId = threadId
        self.started = started
        self.source = source
    }

    func refresh() {
        guard refreshing == nil else {
            isStale = true
            return
        }
        refreshing = Task { [weak self] in
            await self?.load()
            guard let self else { return }
            refreshing = nil
            if isStale {
                isStale = false
                refresh()
            }
        }
    }

    func load() async {
        guard let items = try? await source.load(threadId) else { return }
        show(items.first { !settled.contains($0.id) && !$0.isResolving })
    }

    private func show(_ next: PendingInteraction?) {
        guard next != current else { return }
        // Тот же вопрос пришёл ещё раз: выбранное не сбрасываем.
        if next?.id != current?.id {
            error = nil
            form = nil
            input = nil
            if case .form(let fields)? = next?.content, let id = next?.id { input = InputForm(interactionId: id, form: fields) }
            if case .questions(_, let questions)? = next?.content, let id = next?.id { form = QuestionForm(interactionId: id, questions: questions) }
            if let started, started.interaction.id == next?.id { form?.toggle(started.option.value) }
        }
        current = next
    }

    // MARK: Вопросы

    func toggle(_ value: String) { form?.toggle(value) }
    func back() { form?.back() }

    /// Можно ли ответить своими словами.
    var acceptsText: Bool { form?.question.allowsText ?? true }

    /// Свои слова из поля ввода на текущий вопрос.
    func write(_ text: String) async {
        form?.write(text)
        await advance()
    }

    func advance() async {
        guard let current, var form, form.canContinue, !isSending else { return }
        let isDone = form.advance()
        self.form = form
        guard isDone else { return }
        await settle(current) { [source] in
            if let decision = current.decisionId {
                try await source.answerDecision(decision, current, current.decisionAnswer(form.answers))
            } else {
                try await source.resolve(current, current.resolution(form.answers))
            }
        }
    }

    // MARK: Формы

    func set(_ value: PendingInteraction.Form.Value, for name: String) { input?.set(value, for: name) }
    func toggle(_ option: String, in field: PendingInteraction.Form.Field) { input?.toggle(option, in: field) }

    /// `false`, если форма заполнена с ошибкой или ответ не ушёл.
    @discardableResult
    func submit() async -> Bool {
        guard let current, var input, !isSending else { return false }
        let isRight = input.check()
        self.input = input
        guard isRight else { return false }
        return await settle(current) { [source] in try await source.resolve(current, current.resolution(input)) }
    }

    // MARK: Разрешения

    @discardableResult
    func decide(_ decision: PendingInteraction.Approval.Decision) async -> Bool {
        guard let current, !isSending else { return false }
        return await settle(current) { [source] in try await source.resolve(current, current.resolution(decision)) }
    }

    func cancel() async {
        guard let current, !isSending else { return }
        await settle(current) { [source] in
            if let refusal = current.refusal { try await source.resolve(current, refusal) } else { try await source.cancel(current) }
        }
    }

    @discardableResult
    private func settle(_ interaction: PendingInteraction, _ answer: () async throws -> Void) async -> Bool {
        isSending = true
        error = nil
        defer { isSending = false }
        do {
            try await answer()
        } catch let failure as APIError {
            // Ответ мог дойти, хотя связь оборвалась, или на вопрос уже ответили с компьютера.
            let items = try? await source.load(threadId)
            if let items, !items.contains(where: { $0.id == interaction.id && !$0.isResolving }) {
                settled.insert(interaction.id)
                show(items.first { !settled.contains($0.id) && !$0.isResolving })
                // Свою ли это волю исполнили, неизвестно, поэтому продолжать за человека не будем.
                return false
            }
            error = "\(failure.message), ответ не ушёл"
            return false
        } catch {
            self.error = "Ответ не ушёл"
            return false
        }
        settled.insert(interaction.id)
        show(nil)
        await load()
        return true
    }
}
