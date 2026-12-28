import Foundation

/// Строка списка. Состав и порядок повторяют боковую панель bb: закреплённые, «В работе», темы с папками.
nonisolated struct ThreadListRow: Hashable, Identifiable, Sendable {
    enum Art: Hashable, Sendable {
        case glyph(String, color: String?)
        /// Ключ узла, картинка лежит отдельно.
        case logo(key: String)
        case provider(String)
        case dot(color: String?)
    }

    enum Mark: Hashable, Sendable {
        case waiting, working, failed, unread
        case age(Date)
        case none
    }

    enum Kind: Hashable, Sendable {
        case section(title: String, isOpen: Bool)
        case caption(String)
        case thread(ThreadSummary, project: String?, art: Art, mark: Mark)
        case node(title: String, art: Art, count: Int, mark: Mark, isOpen: Bool)
        case fold(title: String, isOpen: Bool)
    }

    /// Ключ строки, он же ключ раскрытия.
    let id: String
    let kind: Kind
    var depth = 0
}

nonisolated struct ThreadTree {
    static let recentLimit = 7
    static let recentDays = 3.0
    static let threadsPerProject = 8

    let threads: [ThreadSummary]
    let projects: [Project]
    let folders: ProjectFolders?
    /// Ключи, которые пользователь переключил: разделы открыты сами, остальное закрыто.
    let toggled: Set<String>
    var now = Date.now

    func rows() -> [ThreadListRow] {
        let active = threads.filter { !$0.isHidden }
        let ids = Set(active.map(\.id))
        var childrenOf: [String: [ThreadSummary]] = [:]
        var roots: [String: [ThreadSummary]] = [:]
        var pinned: [ThreadSummary] = []
        for thread in active {
            if let parent = thread.parentId, ids.contains(parent) { childrenOf[parent, default: []].append(thread) }
            else if thread.isPinned { pinned.append(thread) }
            else { roots[thread.projectId ?? "proj_personal", default: []].append(thread) }
        }
        let builder = Builder(tree: self, childrenOf: childrenOf, roots: roots,
                              projects: Dictionary(projects.map { ($0.id, $0) }, uniquingKeysWith: { $1 }))
        return builder.rows(pinned: pinned.sorted { $0.pinSortKey < $1.pinSortKey })
    }

    private struct Builder {
        let tree: ThreadTree
        let childrenOf: [String: [ThreadSummary]]
        let roots: [String: [ThreadSummary]]
        let projects: [String: Project]

        func rows(pinned: [ThreadSummary]) -> [ThreadListRow] {
            var rows: [ThreadListRow] = []
            if !pinned.isEmpty {
                let isOpen = !tree.toggled.contains("pinned")
                rows.append(.init(id: "pinned", kind: .section(title: "Закреплённые", isOpen: isOpen)))
                if isOpen { rows += pinned.map { row($0, prefix: "p:", project: nil, art: providerArt($0)) } }
            }
            let (origins, order) = origins()
            let recent = order.flatMap { roots[$0] ?? [] }
                .filter { isFresh($0, days: ThreadTree.recentDays) }
                .map { (thread: $0, rank: rank($0), at: lastActivity($0)) }
                .sorted { ($0.rank, $0.at) > ($1.rank, $1.at) }
                .map(\.thread)
            if !recent.isEmpty {
                let isOpen = !tree.toggled.contains("recent")
                rows.append(.init(id: "recent", kind: .section(title: "В работе", isOpen: isOpen)))
                if isOpen {
                    let expanded = tree.toggled.contains("more:recent")
                    for thread in expanded ? recent : Array(recent.prefix(ThreadTree.recentLimit)) {
                        let origin = origins[thread.projectId ?? "proj_personal"]
                        rows.append(row(thread, prefix: "r:", project: origin?.name, art: origin?.art ?? .dot(color: nil)))
                    }
                    if recent.count > ThreadTree.recentLimit {
                        rows.append(more("more:recent", hidden: recent.count - ThreadTree.recentLimit, expanded: expanded, depth: 0))
                    }
                }
            }
            let topics = tree.folders?.children[ProjectFolders.root] ?? tree.projects.map { "project:" + $0.id }
            // Проект, которого ещё нет в раскладке плагина, всё равно должен быть виден.
            let placed = Set(tree.folders.map { $0.children.values.flatMap(\.self) } ?? topics)
            let strays = roots.keys.filter { !placed.contains("project:" + $0) }.sorted()
            var nodes: [ThreadListRow] = []
            for key in topics where !isHidden(key) { append(key, depth: 0, color: nil, to: &nodes) }
            for id in strays where !isHidden("project:" + id) { append("project:" + id, depth: 0, color: nil, to: &nodes) }
            if !nodes.isEmpty { rows.append(.init(id: "topics", kind: .caption("Темы"))) }
            return rows + nodes
        }

        // MARK: Папки и проекты

        private func append(_ key: String, depth: Int, color: String?, to rows: inout [ThreadListRow]) {
            let isFolder = key.hasPrefix("folder:")
            let folder = tree.folders?.folders[key]
            let id = String(key.drop { $0 != ":" }.dropFirst())
            guard isFolder ? folder != nil : (projects[id] != nil || roots[id] != nil) else { return }
            let color = folder?.color ?? color
            let isOpen = tree.toggled.contains(key)
            let fresh = freshRoots(under: key)
            rows.append(.init(id: key, kind: .node(
                title: folder?.name ?? projects[id]?.name ?? "Проект",
                art: art(key, color: color), count: fresh.count,
                mark: isOpen ? .none : mark(of: fresh.flatMap(family)), isOpen: isOpen), depth: depth))
            guard isOpen else { return }
            for child in tree.folders?.children[key] ?? [] where !isHidden(child) {
                append(child, depth: depth + 1, color: color, to: &rows)
            }
            if !isFolder { appendThreads(of: id, depth: depth + 1, to: &rows) }
        }

        private func appendThreads(of project: String, depth: Int, to rows: inout [ThreadListRow]) {
            let all = (roots[project] ?? []).sorted { lastActivity($0) > lastActivity($1) }
            let days = Double(tree.folders?.staleDays ?? 7)
            let fresh = all.filter { days == 0 || isFresh($0, days: days) }
            let key = "more:" + project
            let expanded = tree.toggled.contains(key)
            for thread in expanded ? fresh : Array(fresh.prefix(ThreadTree.threadsPerProject)) { appendFamily(thread, depth: depth, to: &rows) }
            if fresh.count > ThreadTree.threadsPerProject {
                rows.append(more(key, hidden: fresh.count - ThreadTree.threadsPerProject, expanded: expanded, depth: depth))
            }
            let stale = all.filter { !fresh.contains($0) }
            guard !stale.isEmpty else { return }
            let staleKey = "stale:" + project
            let isOpen = tree.toggled.contains(staleKey)
            rows.append(.init(id: staleKey, kind: .fold(title: "Старше \(plural(Int(days), "дня", "дней", "дней")), \(stale.count)", isOpen: isOpen), depth: depth))
            if isOpen { for thread in stale { appendFamily(thread, depth: depth, to: &rows) } }
        }

        private func appendFamily(_ thread: ThreadSummary, depth: Int, to rows: inout [ThreadListRow]) {
            rows.append(row(thread, prefix: "t:", project: nil, art: providerArt(thread), depth: depth, own: true))
            for child in childrenOf[thread.id] ?? [] { appendFamily(child, depth: depth + 1, to: &rows) }
        }

        private func origins() -> ([String: (name: String?, art: ThreadListRow.Art)], [String]) {
            guard let folders = tree.folders else {
                let ids = tree.projects.map(\.id) + roots.keys.filter { projects[$0] == nil }.sorted()
                return (Dictionary(ids.map { ($0, (projects[$0]?.isPersonal == false ? projects[$0]?.name : nil, art("project:" + $0, color: nil))) },
                                   uniquingKeysWith: { $1 }), ids)
            }
            var result: [String: (name: String?, art: ThreadListRow.Art)] = [:]
            var order: [String] = []
            func walk(_ container: String, _ color: String?) {
                for key in folders.children[container] ?? [] where !isHidden(key) {
                    let own = folders.folders[key]?.color ?? color
                    if key.hasPrefix("project:") {
                        let id = String(key.dropFirst("project:".count))
                        guard result[id] == nil else { continue }
                        result[id] = (projects[id]?.isPersonal == false ? projects[id]?.name : nil, art(key, color: own))
                        order.append(id)
                    }
                    walk(key, own)
                }
            }
            walk(ProjectFolders.root, nil)
            for id in roots.keys.sorted() where result[id] == nil && !isHidden("project:" + id) {
                result[id] = (projects[id]?.isPersonal == false ? projects[id]?.name : nil, art("project:" + id, color: nil))
                order.append(id)
            }
            return (result, order)
        }

        private func isHidden(_ key: String) -> Bool { tree.folders?.hidden.contains(key) ?? false }

        private func art(_ key: String, color: String?) -> ThreadListRow.Art {
            .init(node: key, color: color, in: tree.folders)
        }

        // MARK: Треды

        private func row(_ thread: ThreadSummary, prefix: String, project: String?, art: ThreadListRow.Art, depth: Int = 0, own: Bool = false) -> ThreadListRow {
            let mark = mark(of: own ? [thread] : family(thread))
            return .init(id: prefix + thread.id, kind: .thread(thread, project: project, art: art, mark: mark == .none ? .age(lastActivity(thread)) : mark), depth: depth)
        }

        private func more(_ id: String, hidden: Int, expanded: Bool, depth: Int) -> ThreadListRow {
            .init(id: id, kind: .fold(title: expanded ? "Свернуть" : "Ещё \(hidden)", isOpen: expanded), depth: depth)
        }

        private func providerArt(_ thread: ThreadSummary) -> ThreadListRow.Art {
            guard tree.folders?.showsProviderIcons ?? true, let provider = thread.providerId else { return .glyph("message", color: nil) }
            return .provider(provider)
        }

        private func family(_ thread: ThreadSummary) -> [ThreadSummary] { [thread] + (childrenOf[thread.id] ?? []).flatMap(family) }

        private func mark(of threads: [ThreadSummary]) -> ThreadListRow.Mark {
            if threads.contains(where: { $0.activity == .waiting }) { return .waiting }
            if threads.contains(where: { $0.activity == .working }) { return .working }
            if threads.contains(where: { $0.activity == .failed && $0.isUnread }) { return .failed }
            return threads.contains(where: \.isUnread) ? .unread : .none
        }

        private func rank(_ thread: ThreadSummary) -> Int {
            let family = family(thread)
            if family.contains(where: { $0.activity == .waiting }) { return 2 }
            return family.contains { $0.activity == .working } ? 1 : 0
        }

        private func ownActivity(_ thread: ThreadSummary) -> Date { tree.folders?.lastActivity(of: thread) ?? thread.updatedAt }
        private func lastActivity(_ thread: ThreadSummary) -> Date { family(thread).map(ownActivity).max() ?? thread.updatedAt }

        private func isFresh(_ thread: ThreadSummary, days: Double) -> Bool {
            rank(thread) > 0 || tree.now.timeIntervalSince(lastActivity(thread)) <= days * 86_400
        }

        private func freshRoots(under key: String) -> [ThreadSummary] {
            let days = Double(tree.folders?.staleDays ?? 7)
            let own = key.hasPrefix("project:") ? (roots[String(key.dropFirst("project:".count))] ?? []).filter { days == 0 || isFresh($0, days: days) } : []
            return own + (tree.folders?.children[key] ?? []).flatMap(freshRoots)
        }
    }
}
