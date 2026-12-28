import Foundation
import Observation

/// Вопросы ждущих тредов на доме и ответы на них в один тап.
/// Ответ уходит не сразу: пока идёт отсчёт, его можно отменить, и сервер о нём ещё не знает.
@Observable
final class HomeQuestions {
    struct Source {
        var load: (String) async throws -> [PendingInteraction]
        var send: (PendingInteraction, [String: PendingInteraction.Answer]) async throws -> Void
        /// Просит систему не усыплять приложение, пока ответ не ушёл. Возвращает, чем закончить.
        var stayAwake: (_ expired: @escaping () -> Void) -> () -> Void = { _ in {} }
        var report: (String) -> Void = { _ in }
    }

    struct Reply: Hashable, Sendable {
        let interaction: PendingInteraction
        let option: PendingInteraction.Option
        /// Отсчёт кончился, запрос уже в пути: отменять поздно.
        var isSent = false
    }

    nonisolated static let delay: Duration = .seconds(5)

    private(set) var questions: [String: PendingInteraction] = [:]
    /// Ответы, которые ждут отправки или уже едут, по тредам.
    private(set) var replies: [String: Reply] = [:]
    /// Треды, где на всё ответили, а список ещё считает их ждущими.
    private(set) var answered: Set<String> = []

    @ObservationIgnored private var settled: Set<String> = []
    @ObservationIgnored private var tasks: [String: Task<Void, Never>] = [:]
    /// Перечитывать просят часто, поэтому круг всегда один, а просьбы во время него сливаются в следующий.
    @ObservationIgnored private var loading: Task<Void, Never>?
    @ObservationIgnored private var wanted: [String]?
    @ObservationIgnored private let source: Source
    @ObservationIgnored private let delay: Duration

    init(source: Source, delay: Duration = HomeQuestions.delay) {
        self.source = source
        self.delay = delay
    }

    /// Перечитывает вопросы этих тредов, остальные забывает: там уже никто не ждёт.
    func load(_ threads: [String]) async {
        wanted = threads
        if loading == nil {
            loading = Task { [weak self] in
                while !Task.isCancelled, let threads = self?.wanted {
                    self?.wanted = nil
                    await self?.read(threads)
                }
                if !Task.isCancelled { self?.loading = nil }
            }
        }
        await loading?.value
    }

    private func read(_ threads: [String]) async {
        let wanted = Set(threads)
        questions = questions.filter { wanted.contains($0.key) }
        answered.formIntersection(wanted)
        for thread in replies.keys where !wanted.contains(thread) { undo(thread) }
        await withTaskGroup(of: (String, [PendingInteraction]?).self) { group in
            for thread in threads { group.addTask { [source] in (thread, try? await source.load(thread)) } }
            for await (thread, items) in group {
                guard !Task.isCancelled, let items else { continue }
                show(items, in: thread)
            }
        }
    }

    private func show(_ items: [PendingInteraction], in thread: String) {
        let next = items.first { !settled.contains($0.id) && !$0.isResolving }
        if questions[thread] != next { questions[thread] = next }
        if next != nil { answered.remove(thread) } else if items.contains(where: { settled.contains($0.id) }) { answered.insert(thread) }
        // На вопрос успели ответить с компьютера: отправлять свой ответ уже некому.
        if let reply = replies[thread], !reply.isSent, !items.contains(where: { $0.id == reply.interaction.id && !$0.isResolving }) { undo(thread) }
    }

    func answer(_ option: PendingInteraction.Option, to interaction: PendingInteraction) {
        let thread = interaction.threadId
        guard replies[thread] == nil, interaction.quickQuestion?.options.contains(option) == true else { return }
        replies[thread] = Reply(interaction: interaction, option: option)
        let finish = source.stayAwake { [weak self] in self?.undo(thread) }
        tasks[thread] = Task { [weak self, delay] in
            try? await Task.sleep(for: delay)
            if !Task.isCancelled { await self?.send(thread) }
            finish()
        }
    }

    /// Отменяет ответ, если он ещё не ушёл, и возвращает выбранный вариант.
    @discardableResult
    func undo(_ thread: String) -> Reply? {
        guard let reply = replies[thread], !reply.isSent else { return nil }
        tasks.removeValue(forKey: thread)?.cancel()
        replies[thread] = nil
        return reply
    }

    func clear() {
        tasks.values.forEach { $0.cancel() }
        tasks = [:]
        loading?.cancel()
        loading = nil
        wanted = nil
        replies = [:]
        questions = [:]
        answered = []
        settled = []
    }

    private func send(_ thread: String) async {
        guard let reply = replies[thread], let question = reply.interaction.quickQuestion else { return }
        replies[thread]?.isSent = true
        var failure: String?
        do {
            try await source.send(reply.interaction, [question.id: .init(selected: [reply.option.value])])
        } catch {
            // Ответ мог дойти, хотя связь оборвалась, или на вопрос уже ответили с компьютера.
            let items = try? await source.load(thread)
            if items?.contains(where: { $0.id == reply.interaction.id && !$0.isResolving }) ?? true {
                failure = "\((error as? APIError)?.message ?? "Ошибка"), ответ не ушёл"
            }
        }
        // Пока запрос шёл, из bb могли выйти.
        guard replies[thread]?.interaction.id == reply.interaction.id else { return }
        tasks[thread] = nil
        replies[thread] = nil
        if let failure { return source.report(failure) }
        settled.insert(reply.interaction.id)
        questions[thread] = nil
        answered.insert(thread)
        // Агент мог задать сразу несколько вопросов: тогда тред всё ещё ждёт.
        if let items = try? await source.load(thread), answered.contains(thread) { show(items, in: thread) }
    }
}

nonisolated extension PendingInteraction {
    /// Вопрос, на который можно ответить одним нажатием. На остальное отвечают в треде.
    var quickQuestion: Question? {
        guard case .questions(_, let questions) = content, questions.count == 1, let question = questions.first,
              !question.options.isEmpty, !question.isMultiple else { return nil }
        return question
    }
}
