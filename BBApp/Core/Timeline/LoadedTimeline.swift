import Foundation

/// Последнее окно вместе с догруженной историей.
/// Порт `timeline-merge.ts` из bb: когда окно сдвигается, прочитанное выше остаётся на экране.
nonisolated struct LoadedTimeline: Hashable, Sendable {
    private(set) var rows: [TimelineRow]
    private(set) var olderCursor: TimelineCursor?
    private(set) var historySnapshot: String?
    private(set) var windowEnd: Int
    private(set) var surfaceKey: String

    init(latest: TimelineWindow) {
        rows = latest.rows
        olderCursor = latest.olderCursor
        historySnapshot = latest.historySnapshot
        windowEnd = latest.maxSeq
        surfaceKey = latest.surfaceKey
    }

    mutating func merge(latest: TimelineWindow) {
        self = merged(with: latest) ?? LoadedTimeline(latest: latest)
    }

    mutating func prepend(page: TimelineWindow, requested cursor: TimelineCursor) {
        // Пока страница грузилась, окно могло смениться: чужую страницу не приклеиваем.
        guard olderCursor == cursor else { return }
        rows = Self.prepending(page.rows, to: rows)
        olderCursor = page.olderCursor
    }

    /// Сервер отверг курсор: берём свежий, а загруженное сохраняем, если история та же.
    mutating func recoverFromStaleCursor(latest: TimelineWindow) {
        guard historySnapshot == latest.historySnapshot else {
            self = LoadedTimeline(latest: latest)
            return
        }
        merge(latest: latest)
        olderCursor = latest.olderCursor
    }

    private func merged(with latest: TimelineWindow) -> LoadedTimeline? {
        let windowStart = latest.olderCursor?.anchorSeq ?? 0
        guard surfaceKey == latest.surfaceKey, latest.maxSeq >= windowEnd, windowStart <= windowEnd + 1 else { return nil }
        let olderEnd = latest.olderRowsSourceSeqEnd
        if let olderEnd, olderEnd > windowEnd { return nil }

        let loadedById = Dictionary(rows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let latestRows = latest.rows.map { row in loadedById[row.id].map { Self.joinChildren(older: $0, loaded: row) } ?? row }
        let latestById = Dictionary(latestRows.map { ($0.id, $0) }, uniquingKeysWith: { first, _ in first })
        let updates = Dictionary(latest.olderRowUpdates.map { ($0.id, $0) }, uniquingKeysWith: { $1 })

        var retained: [TimelineRow] = []
        var sharedIds: [String] = []
        for row in rows {
            if latestById[row.id] != nil {
                sharedIds.append(row.id)
                retained.append(row)
            } else if latest.olderCursor != nil, row.sourceSeqEnd < windowStart
                || (olderEnd.map { row.sourceSeqEnd <= $0 } ?? false) || updates[row.id] != nil {
                retained.append(updates[row.id].map { Self.joinChildren(older: row, loaded: $0) } ?? row)
            }
        }

        var result = self
        if sharedIds.isEmpty {
            guard windowStart > windowEnd else { return nil }
            result.rows = rows.map { row in updates[row.id].map { Self.joinChildren(older: row, loaded: $0) } ?? row } + latestRows
        } else {
            let shared = Set(sharedIds)
            // Общие строки обязаны идти в одном порядке, иначе склейка перемешает ленту.
            guard sharedIds == latestRows.compactMap({ shared.contains($0.id) ? $0.id : nil }) else { return nil }
            var before: [String: [TimelineRow]] = [:]
            var pending: [TimelineRow] = []
            for row in latestRows {
                if shared.contains(row.id) {
                    before[row.id] = pending
                    pending = []
                } else {
                    pending.append(row)
                }
            }
            result.rows = retained.flatMap { row in (before[row.id] ?? []) + [latestById[row.id] ?? row] } + pending
        }

        let dropped = !sharedIds.isEmpty && retained.count < rows.count
        if dropped {
            result.olderCursor = latest.olderCursor
        } else if let current = olderCursor, let next = latest.olderCursor {
            result.olderCursor = next.anchorSeq < current.anchorSeq ? next : current
        } else {
            result.olderCursor = nil
        }
        result.historySnapshot = latest.historySnapshot
        result.windowEnd = latest.maxSeq
        return result
    }

    private static func prepending(_ older: [TimelineRow], to loaded: [TimelineRow]) -> [TimelineRow] {
        var seen = Set<String>()
        let loaded = loaded.filter { seen.insert($0.id).inserted }
        var olderById: [String: TimelineRow] = [:]
        var result: [TimelineRow] = []
        for row in older where olderById[row.id] == nil {
            olderById[row.id] = row
            if !seen.contains(row.id) { result.append(row) }
        }
        return result + loaded.map { row in olderById[row.id].map { joinChildren(older: $0, loaded: row) } ?? row }
    }

    /// Ход или делегирование могут начаться на старой странице и закончиться в окне: детей складываем.
    private static func joinChildren(older: TimelineRow, loaded: TimelineRow) -> TimelineRow {
        guard older.kind == loaded.kind else { return loaded }
        let key: String
        switch loaded.kind {
        case "turn": key = "children"
        case "work" where older.raw["workKind"]?.string == "delegation" && loaded.raw["workKind"]?.string == "delegation": key = "childRows"
        default: return loaded
        }
        guard case .object(var object) = loaded.raw, let children = object[key]?.array,
              let olderChildren = older.raw[key]?.array else { return loaded }
        let joined = prepending(olderChildren.map(TimelineRow.init), to: children.map(TimelineRow.init))
        guard joined.map(\.raw) != children else { return loaded }
        object[key] = .array(joined.map(\.raw))
        return TimelineRow(.object(object))
    }
}
