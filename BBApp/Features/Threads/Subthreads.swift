import Foundation

/// Всё, что выросло из треда: его сабтреды и сабтреды сабтредов.
nonisolated struct Subthreads: Hashable, Sendable {
    struct Row: Hashable, Identifiable, Sendable {
        let thread: ThreadSummary
        let mark: ThreadListRow.Mark
        let depth: Int
        var id: String { thread.id }
    }

    /// Сначала те, где ждут человека, потом работающие и свежие. Вложенные стоят сразу под своим родителем.
    let rows: [Row]

    init(of id: String, in threads: [ThreadSummary]) {
        let children = Dictionary(grouping: threads.filter { $0.parentId != nil && !$0.isHidden }, by: { $0.parentId ?? "" })
        guard children[id] != nil else {
            rows = []
            return
        }
        // Сервер колец не отдаёт, но список с диска и список из сети могли бы разойтись.
        var seen: Set<String> = [id]
        func family(of parent: String, depth: Int) -> [Row] {
            (children[parent] ?? []).filter { seen.insert($0.id).inserted }
                .map { [Row(thread: $0, mark: .init(of: [$0]), depth: depth)] + family(of: $0.id, depth: depth + 1) }
                .sorted { ($0.map(\.mark.urgency).max() ?? 0, $0[0].thread.updatedAt) > ($1.map(\.mark.urgency).max() ?? 0, $1[0].thread.updatedAt) }
                .flatMap(\.self)
        }
        rows = family(of: id, depth: 0)
    }

    /// Ради кого над полем ввода стоит плашка. О законченных рассказывает сама лента.
    var active: [Row] { rows.filter { $0.mark.urgency > 0 } }

    /// Один живой сабтред называем по имени, несколько считаем.
    var title: String { active.count == 1 ? active[0].thread.title : plural(active.count, "сабтред", "сабтреда", "сабтредов") }

    var mark: ThreadListRow.Mark { active.map(\.mark).max { $0.urgency < $1.urgency } ?? .none }
}

nonisolated extension ThreadListRow.Mark {
    init(of threads: [ThreadSummary]) {
        self = if threads.contains(where: { $0.activity == .waiting }) { .waiting }
            else if threads.contains(where: { $0.activity == .working }) { .working }
            else if threads.contains(where: { $0.activity == .failed && $0.isUnread }) { .failed }
            else if threads.contains(where: \.isUnread) { .unread }
            else { .none }
    }

    fileprivate var urgency: Int {
        switch self {
        case .waiting: 3
        case .failed: 2
        case .working: 1
        case .unread, .age, .none: 0
        }
    }
}
