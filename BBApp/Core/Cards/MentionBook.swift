import Foundation
import Observation

/// Названия для плашек, которых нет под рукой: PR и треды не из списка. Грузит по одному, сначала то, что ниже в ленте.
@Observable
final class MentionBook {
    struct Source {
        var thread: (String) async throws -> String
        var pull: (PullReference) async throws -> PullSummary?
    }

    private(set) var threads: [String: String] = [:]
    private(set) var pulls: [PullReference: PullSummary] = [:]

    /// Открытый PR могут слить, а неудачу стоит повторить.
    private static let lifetime: TimeInterval = 120

    @ObservationIgnored private let source: Source
    @ObservationIgnored private var asked: [Mention: Date] = [:]
    @ObservationIgnored private var waiting: [Mention] = []
    @ObservationIgnored private var worker: Task<Void, Never>?

    init(source: Source) { self.source = source }

    func load(_ mentions: [Mention], now: Date = .now) {
        let next = mentions.filter { mention in
            switch mention {
            case .thread(let id, _) where threads[id] != nil: return false
            case .pull(let pull, _) where pulls[pull]?.state == .merged: return false
            // Задачи берутся со страницы «Задачи», проекты из списка.
            case .project, .task: return false
            default: break
            }
            if let last = asked[mention], now.timeIntervalSince(last) < Self.lifetime { return false }
            asked[mention] = now
            return true
        }
        guard !next.isEmpty else { return }
        waiting += next
        guard worker == nil else { return }
        worker = Task { [weak self] in
            while !Task.isCancelled, let mention = self?.waiting.popLast() { await self?.load(mention) }
            if !Task.isCancelled { self?.worker = nil }
        }
    }

    func clear() {
        worker?.cancel()
        worker = nil
        waiting = []
        asked = [:]
        threads = [:]
        pulls = [:]
    }

    private func load(_ mention: Mention) async {
        switch mention {
        case .thread(let id, _):
            guard threads[id] == nil, let title = try? await source.thread(id), !Task.isCancelled else { return }
            threads[id] = title
        case .pull(let pull, _):
            // Без плагина GitHub или доступа к репозиторию плашка остаётся с номером.
            guard let summary = try? await source.pull(pull), !Task.isCancelled, pulls[pull] != summary else { return }
            pulls[pull] = summary
        case .project, .task: break
        }
    }
}
