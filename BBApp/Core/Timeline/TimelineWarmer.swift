import Foundation

/// Заранее обновляет сохранённые ленты тредов, которые скорее всего откроют: чат открывается сразу с последним сообщением.
/// Ленту, которую давно не просили, сервер собирает до полутора секунд, а изменения после известного тега отдаёт за миллисекунды.
final class TimelineWarmer {
    struct Source {
        var latest: (_ thread: String, _ after: String?) async throws -> TimelineAnswer
        var cached: (String) async -> TimelineWindow?
        var save: (TimelineWindow, String) async -> Void
        /// Открытую ленту ведёт её собственный TimelineStore.
        var isOpen: (String) -> Bool
        var now: () -> Date = { .now }
    }

    private struct Copy {
        let changedAt: Date
        let askedAt: Date
        let isReady: Bool
    }

    static let limit = 10
    /// Непрочитанных бывает много: оставляем место и тем, что идут прямо сейчас.
    static let attentionLimit = 6
    /// Работающий агент меняет ленту без остановки, а неудачный запрос незачем повторять на каждое событие.
    static let pause: TimeInterval = 60

    private let source: Source
    private var copies: [String: Copy] = [:]
    private var wanted: [ThreadSummary] = []
    private var loading: Set<String> = []
    private var work: Task<Void, Never>?

    init(source: Source) { self.source = source }

    /// Пришёл свежий список: догоняем те треды, что изменились с прошлого раза.
    func warm(_ threads: [ThreadSummary]) {
        wanted = Self.likely(threads).filter(isDue)
        guard work == nil, !wanted.isEmpty else { return }
        work = Task {
            // Два запроса сразу: список догоняется быстро, а открытому чату остаются свободные соединения.
            async let first: Void = drain()
            async let second: Void = drain()
            _ = await (first, second)
            if !Task.isCancelled { work = nil }
        }
    }

    func stop() {
        work?.cancel()
        work = nil
        wanted = []
        loading = []
    }

    /// Сохранённая лента не старше того, что о треде знает список: последний ответ в ней уже есть.
    func holds(_ thread: ThreadSummary) -> Bool {
        guard thread.activity != .working, let copy = copies[thread.id] else { return false }
        return copy.isReady && copy.changedAt == thread.changedAt
    }

    /// Сначала ждущие и непрочитанные, потом недавние. Сабтреды открывают редко, из родителя.
    static func likely(_ threads: [ThreadSummary]) -> [ThreadSummary] {
        let recent = threads.filter { !$0.isHidden && $0.parentId == nil }.sorted { $0.changedAt > $1.changedAt }
        let attention = recent.filter { $0.activity == .waiting || $0.isUnread }.prefix(attentionLimit)
        let ids = Set(attention.map(\.id))
        return Array((attention + recent.filter { !ids.contains($0.id) }).prefix(limit))
    }

    private func isDue(_ thread: ThreadSummary) -> Bool {
        guard !source.isOpen(thread.id) else { return false }
        guard let copy = copies[thread.id] else { return true }
        if thread.activity == .working || !copy.isReady { return source.now().timeIntervalSince(copy.askedAt) >= Self.pause }
        return copy.changedAt != thread.changedAt
    }

    private func drain() async {
        // Тред, который изменился, пока грузился, остаётся в очереди и дождётся конца своей загрузки.
        while !Task.isCancelled, let index = wanted.firstIndex(where: { !loading.contains($0.id) }) {
            let thread = wanted.remove(at: index)
            guard isDue(thread) else { continue }
            loading.insert(thread.id)
            let askedAt = source.now()
            let isReady = await load(thread.id)
            guard !Task.isCancelled else { return }
            loading.remove(thread.id)
            // Пока ждали ответ, тред могли открыть: запомненное о нём не трогаем.
            if !source.isOpen(thread.id) { copies[thread.id] = Copy(changedAt: thread.changedAt, askedAt: askedAt, isReady: isReady) }
        }
    }

    private func load(_ id: String) async -> Bool {
        let known = await source.cached(id)
        do {
            var next: TimelineWindow?
            switch try await source.latest(id, known?.tag.nonEmpty) {
            case .whole(let window): next = window
            case .delta(let delta):
                next = await Self.apply(delta, to: known)
                // Дельта не легла на нашу копию: берём окно целиком.
                if next == nil, case .whole(let window) = try await source.latest(id, nil) { next = window }
            }
            // У открытого треда на диске уже своя лента, новее.
            guard let next, !Task.isCancelled, !source.isOpen(id) else { return false }
            if next.tag != known?.tag { await source.save(next, id) }
            return true
        } catch { return false }
    }

    @concurrent private nonisolated static func apply(_ delta: JSONValue, to window: TimelineWindow?) async -> TimelineWindow? { window?.applying(delta) }
}
