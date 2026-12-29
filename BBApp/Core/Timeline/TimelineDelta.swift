import Foundation

/// Ответ на запрос ленты: окно целиком или только то, что изменилось после известного нам тега.
nonisolated enum TimelineAnswer: Sendable {
    case whole(TimelineWindow)
    case delta(JSONValue)
}

/// Порт `applyThreadTimelineDelta` из bb (packages/server-contract/src/thread-timeline-delta.ts).
/// Возвращает nil, если дельта не ложится на текущее окно: тогда ленту надо запросить целиком.
nonisolated extension TimelineWindow {
    static func isDelta(_ response: JSONValue) -> Bool { response["delta"] != nil }

    func applying(_ response: JSONValue) -> TimelineWindow? {
        guard let delta = response["delta"]?.object, delta["afterTag"]?.string == tag,
              let maxSeq = response["maxSeq"], let newTag = response["tag"],
              let rows = applyRows(delta) else { return nil }

        var fields = fields
        for (key, value) in delta["fields"]?.object ?? [:] {
            switch key {
            case "contextWindowUsage":
                fields[key] = value == .null ? nil : value
            case "timelinePage":
                var page = page.object ?? [:]
                for (key, value) in value.object ?? [:] {
                    page[key] = key == "olderRowUpdates" && value == .null ? nil : value
                }
                fields[key] = .object(page)
            default:
                fields[key] = value
            }
        }
        fields["maxSeq"] = maxSeq
        fields["tag"] = newTag
        return TimelineWindow(rows: rows, fields: fields)
    }

    private func applyRows(_ delta: [String: JSONValue]) -> [TimelineRow]? {
        let upserts = Dictionary(TimelineRow.rows(from: delta["upsertRows"]).map { ($0.id, $0) }, uniquingKeysWith: { $1 })
        var patches: [String: [JSONValue]] = [:]
        for patch in delta["patchRows"]?.array ?? [] {
            guard let id = patch["id"]?.string, let ops = patch["ops"]?.array else { return nil }
            patches[id] = ops
        }

        var appliedUpserts = 0
        var appliedPatches = 0
        func resolve(_ row: TimelineRow) -> TimelineRow? {
            if let next = upserts[row.id] {
                appliedUpserts += 1
                return next
            }
            guard let ops = patches[row.id] else { return row }
            appliedPatches += 1
            return row.patched(with: ops)
        }

        var result: [TimelineRow] = []
        if let order = delta["rowOrder"]?.array {
            for part in order {
                if let id = part.string {
                    guard let row = upserts[id] else { return nil }
                    appliedUpserts += 1
                    result.append(row)
                } else {
                    guard let run = part.array, run.count == 2, let start = run[0].int, let length = run[1].int,
                          start >= 0, length >= 0, start <= rows.count, length <= rows.count - start else { return nil }
                    for row in rows[start..<(start + length)] {
                        guard let next = resolve(row) else { return nil }
                        result.append(next)
                    }
                }
            }
        } else {
            result.reserveCapacity(rows.count)
            for row in rows {
                guard let next = resolve(row) else { return nil }
                result.append(next)
            }
        }
        // Каждая правка обязана примениться ровно один раз, иначе лента разошлась с сервером.
        return appliedUpserts == upserts.count && appliedPatches == patches.count ? result : nil
    }
}

nonisolated extension TimelineRow {
    func patched(with ops: [JSONValue]) -> TimelineRow? {
        var value = raw
        for op in ops {
            guard let next = value.applying(op) else { return nil }
            value = next
        }
        let row = TimelineRow(value)
        return row.id == id && row.kind == kind ? row : nil
    }
}

private nonisolated extension JSONValue {
    enum Edit {
        case append(String)
        case set(JSONValue)
        case delete
    }

    /// Операция: `["append", путь, строка]`, `["set", путь, значение]` или `["delete", путь]`.
    func applying(_ op: JSONValue) -> JSONValue? {
        guard let parts = op.array, parts.count >= 2, let path = parts[1].array, !path.isEmpty else { return nil }
        switch parts[0].string {
        case "append":
            guard parts.count > 2, let tail = parts[2].string else { return nil }
            return edited(at: path[...], .append(tail))
        case "set":
            guard parts.count > 2 else { return nil }
            return edited(at: path[...], .set(parts[2]))
        case "delete":
            return edited(at: path[...], .delete)
        default:
            return nil
        }
    }

    func edited(at path: ArraySlice<JSONValue>, _ edit: Edit) -> JSONValue? {
        guard let key = path.first else { return nil }
        let rest = path.dropFirst()
        switch self {
        case .array(var items):
            guard case .int(let index) = key, index >= 0, index <= items.count else { return nil }
            let current = index < items.count ? items[index] : nil
            let next: JSONValue?
            if rest.isEmpty {
                if case .delete = edit { return nil }
                next = Self.leaf(current, edit)
            } else {
                next = current?.edited(at: rest, edit)
            }
            guard let next else { return nil }
            if index < items.count { items[index] = next } else { items.append(next) }
            return .array(items)
        case .object(var object):
            guard case .string(let name) = key else { return nil }
            let current = object[name]
            if rest.isEmpty, case .delete = edit {
                guard current != nil else { return nil }
                object[name] = nil
                return .object(object)
            }
            guard let next = rest.isEmpty ? Self.leaf(current, edit) : current?.edited(at: rest, edit) else { return nil }
            object[name] = next
            return .object(object)
        default:
            return nil
        }
    }

    static func leaf(_ current: JSONValue?, _ edit: Edit) -> JSONValue? {
        switch edit {
        case .set(let value): value
        case .append(let tail): current?.string.map { .string($0 + tail) }
        case .delete: nil
        }
    }
}
