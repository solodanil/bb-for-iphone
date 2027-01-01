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
        /// Свои слова к вопросу лежат в черновиках: выход из треда их не стирает.
        var draft: (_ key: String) -> String = { _ in "" }
        var keep: (_ text: String, _ key: String) -> Void = { _, _ in }
        /// На вопрос ответили: ни черновик, ни запись голоса больше не нужны.
        var forget: (_ key: String) -> Void = { _ in }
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
            if let form { for index in form.questions.indices { source.forget(Self.fieldKey(form.interactionId, index)) } }
            form = nil
            input = nil
            if case .form(let fields)? = next?.content, let id = next?.id { input = InputForm(interactionId: id, form: fields) }
            if case .questions(_, let questions)? = next?.content, let id = next?.id { form = QuestionForm(interactionId: id, questions: questions) }
            if let started, started.interaction.id == next?.id, form?.selected.contains(started.option.value) == false { form?.toggle(started.option.value) }
            recall()
        }
        current = next
    }

    // MARK: Вопросы

    func toggle(_ value: String) { form?.toggle(value) }
    func back() { form?.back() }

    /// Ключ поля текущего вопроса: по нему живут черновик и диктовка.
    var fieldKey: String? { form.map { Self.fieldKey($0.interactionId, $0.index) } }

    private static func fieldKey(_ interaction: String, _ index: Int) -> String { "\(DictationTarget.answerPrefix)\(interaction)-\(index)" }

    /// Свои слова к текущему вопросу.
    func comment(_ text: String) {
        guard let form, let fieldKey else { return }
        self.form?.comment(text, at: form.index)
        source.keep(text, fieldKey)
    }

    /// Берёт слова из черновиков: набранные в прошлый раз или надиктованные, пока поля не было на экране.
    func recall() {
        guard let form else { return }
        for index in form.questions.indices {
            if let text = source.draft(Self.fieldKey(form.interactionId, index)).nonEmpty { self.form?.comment(text, at: index) }
        }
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
