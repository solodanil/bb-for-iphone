import Foundation

/// Дерево для выбора проекта: порядок, иконки и цвета как в списке тредов, но без самих тредов.
nonisolated struct ProjectPickerTree {
    static let more = "more"
    static let recentLimit = 4

    struct Row: Hashable, Identifiable, Sendable {
        let id: String
        let title: String
        let art: ThreadListRow.Art
        let depth: Int
        /// Пусто у папки: она только раскрывается.
        let project: String?
        let isOpen: Bool
    }

    /// Папка верхнего уровня со всеми проектами внутри, на какой бы глубине они ни лежали.
    struct Group: Hashable, Identifiable, Sendable {
        let id: String
        /// Пусто, если папок нет и подписывать нечего.
        let title: String?
        var rows: [Row]
    }

    let projects: [Project]
    let folders: ProjectFolders?

    static func key(_ project: String) -> String { "project:" + project }

    /// Поиск оставляет подходящие проекты, целиком подходящие папки и путь к ним, всё раскрыто.
    func rows(opened: Set<String>, query: String = "") -> [Row] {
        let known = Dictionary(projects.map { (Self.key($0.id), $0) }, uniquingKeysWith: { $1 })
        let needle = Self.normalized(query)
        var hidden: [(key: String, color: String?)] = []

        func build(_ key: String, depth: Int, color: String?, inMore: Bool, matched: Bool) -> [Row] {
            let folder = folders?.folders[key], project = known[key]
            guard let title = folder?.name ?? project?.name else { return [] }
            if !inMore, folders?.hidden.contains(key) == true {
                hidden.append((key, color))
                return []
            }
            let color = folder?.color ?? color
            let isHit = matched || needle.isEmpty || Self.normalized(title).contains(needle)
            let inner = (folders?.children[key] ?? []).flatMap { build($0, depth: depth + 1, color: color, inMore: inMore, matched: isHit) }
            // В папке без проектов выбирать нечего.
            if folder != nil ? inner.isEmpty : !isHit && inner.isEmpty { return [] }
            let isOpen = folder == nil || !needle.isEmpty || opened.contains(key)
            return [Row(id: key, title: title, art: .init(node: key, color: color, in: folders), depth: depth, project: project?.id, isOpen: isOpen)] + (isOpen ? inner : [])
        }

        let personal = projects.filter(\.isPersonal).map { Self.key($0.id) }
        let placed = Set(folders.map { $0.children.values.flatMap(\.self) } ?? [])
        // «Без проекта» всегда первым; проект, которого ещё нет в раскладке, встаёт в конец.
        let top = personal + (folders?.children[ProjectFolders.root] ?? []).filter { !personal.contains($0) }
            + projects.map { Self.key($0.id) }.filter { !placed.contains($0) && !personal.contains($0) }
        var rows = top.flatMap { build($0, depth: 0, color: nil, inMore: personal.contains($0), matched: false) }
        let rest = hidden.flatMap { build($0.key, depth: 1, color: $0.color, inMore: true, matched: false) }
        if !rest.isEmpty {
            let isOpen = !needle.isEmpty || opened.contains(Self.more)
            rows.append(Row(id: Self.more, title: "Ещё", art: .glyph("folder", color: nil), depth: 0, project: nil, isOpen: isOpen))
            if isOpen { rows += rest }
        }
        return rows
    }

    /// Все проекты сразу: папки в порядке списка тредов, потом то, что лежит вне папок, в конце скрытое.
    func groups(query: String = "") -> [Group] {
        let personal = Set(projects.filter(\.isPersonal).map(\.id))
        var groups: [Group] = [], loose: [Row] = [], isInFolder = false
        for row in rows(opened: Set(folders?.folders.keys.map(\.self) ?? []).union([Self.more]), query: query) {
            if row.depth == 0 { isInFolder = row.project == nil }
            guard let project = row.project else {
                if row.depth == 0 { groups.append(Group(id: row.id, title: row.title, rows: [])) }
                continue
            }
            if personal.contains(project) { continue }
            if isInFolder { groups[groups.count - 1].rows.append(row) } else { loose.append(row) }
        }
        if !loose.isEmpty {
            let place = groups.firstIndex { $0.id == Self.more } ?? groups.count
            groups.insert(Group(id: "loose", title: groups.isEmpty ? nil : "Без папки", rows: loose), at: place)
        }
        return groups.filter { !$0.rows.isEmpty }
    }

    /// Проекты, где недавно что-то происходило.
    func recent(_ threads: [ThreadSummary], limit: Int = recentLimit) -> [Row] {
        var last: [String: Date] = [:]
        for thread in threads where !thread.isHidden {
            guard let id = thread.projectId else { continue }
            let at = folders?.lastActivity(of: thread) ?? thread.updatedAt
            last[id] = max(last[id] ?? .distantPast, at)
        }
        return projects.filter { !$0.isPersonal && last[$0.id] != nil }
            .sorted { last[$0.id]! > last[$1.id]! }
            .prefix(limit)
            .map { Row(id: "recent:" + $0.id, title: $0.name, art: art(of: $0.id), depth: 0, project: $0.id, isOpen: true) }
    }

    /// Всё, что надо раскрыть, чтобы выбранный проект был виден.
    func path(to project: String) -> Set<String> {
        let chain = chain(Self.key(project))
        let isHidden = chain.contains { folders?.hidden.contains($0) == true }
        return Set(chain.dropFirst()).union(isHidden ? [Self.more] : [])
    }

    /// Проект и папки над ним, ближняя первой.
    private func chain(_ key: String) -> [String] { folders?.chain(key) ?? [key] }

    func art(of project: String) -> ThreadListRow.Art {
        let key = Self.key(project)
        return .init(node: key, color: chain(key).compactMap { folders?.folders[$0]?.color }.first, in: folders)
    }

    /// Что выберет «Готово» на клавиатуре: сначала имя с этого слова, потом любое совпадение.
    static func best(_ rows: [Row], query: String) -> String? {
        let needle = normalized(query), projects = rows.filter { $0.project != nil }
        return (projects.first { normalized($0.title).hasPrefix(needle) } ?? projects.first { normalized($0.title).contains(needle) } ?? projects.first)?.project
    }

    private static func normalized(_ text: String) -> String {
        text.lowercased().replacingOccurrences(of: "ё", with: "е").trimmingCharacters(in: .whitespacesAndNewlines)
    }
}

nonisolated extension ThreadListRow.Art {
    /// Иконка папки или проекта из плагина.
    init(node key: String, color: String?, in folders: ProjectFolders?) {
        if let icon = folders?.icons[key] {
            self = icon.hasPrefix("glyph:") ? .glyph(String(icon.dropFirst("glyph:".count)), color: color) : .logo(key: key)
        } else if key == "project:proj_personal" {
            self = .glyph("message", color: nil)
        } else {
            self = key.hasPrefix("folder:") ? .glyph("folder", color: color) : .dot(color: color)
        }
    }
}
