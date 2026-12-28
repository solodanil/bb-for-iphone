import Foundation
import Observation

/// Что ответил плагин composer-predictions про следующий ответ в треде.
nonisolated struct Suggestion: Hashable, Sendable {
    static let plugin = "composer-predictions"
    static let changed = "prediction-changed"

    let generation: String
    let text: String

    /// Пока подсказка готовится или её нет, показывать нечего.
    init?(_ json: JSONValue) {
        guard json["status"]?.string == "ready", let generation = json["generationId"]?.string,
              let text = json["suggestion"]?.string?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
        self.generation = generation
        self.text = text
    }
}

/// Подсказка ответа в открытом треде. Без плагина на сервере её просто нет, об ошибках не говорим.
@Observable
final class SuggestionStore {
    struct Source {
        /// Готовая подсказка; просить новую этот запрос не будет.
        var load: (String) async throws -> Suggestion?
        /// То же, но если подсказки ещё нет, сервер начнёт её готовить и пришлёт сигнал.
        var request: (String) async throws -> Suggestion?
        var dismiss: (String, Suggestion) async throws -> Void
    }

    let threadId: String
    private(set) var current: Suggestion?

    @ObservationIgnored private let source: Source
    /// Вставленная или устаревшая: сервер ещё может её вернуть, показывать второй раз не надо.
    @ObservationIgnored private var spent: String?
    /// Ответы приходят не по порядку, важен только последний запрос.
    @ObservationIgnored private var sequence = 0

    init(threadId: String, source: Source) {
        self.threadId = threadId
        self.source = source
    }

    func refresh() async { await update(source.load) }
    func request() async { await update(source.request) }

    /// Подсказка уходит в поле как обычный черновик.
    func take() -> String? {
        guard let taken = current else { return nil }
        expire()
        Task { [source, threadId] in try? await source.dismiss(threadId, taken) }
        return taken.text
    }

    /// Разговор пошёл дальше: сервер сам уберёт подсказку, но узнаем мы об этом позже.
    func expire() {
        guard let current else { return }
        spent = current.generation
        self.current = nil
    }

    private func update(_ load: (String) async throws -> Suggestion?) async {
        sequence += 1
        let mine = sequence
        let next = try? await load(threadId)
        guard mine == sequence else { return }
        current = next?.generation == spent ? nil : next
    }
}
