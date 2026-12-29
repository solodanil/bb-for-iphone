import Foundation

/// Строка ленты: исходный JSON (его правят дельты) и поля, нужные для порядка и склейки.
nonisolated struct TimelineRow: Hashable, Identifiable, Sendable {
    let raw: JSONValue
    let id: String
    let kind: String
    let sourceSeqStart: Int
    let sourceSeqEnd: Int

    init(_ raw: JSONValue) {
        self.raw = raw
        id = raw["id"]?.string ?? ""
        kind = raw["kind"]?.string ?? ""
        sourceSeqEnd = raw["sourceSeqEnd"]?.int ?? 0
        sourceSeqStart = raw["sourceSeqStart"]?.int ?? sourceSeqEnd
    }

    /// Текст, который написал человек; у остальных строк его нет.
    var userText: String? {
        guard kind == "conversation", raw["role"]?.string == "user" else { return nil }
        return raw["text"]?.string
    }

    var moment: Date? { raw["startedAt"]?.date ?? raw["createdAt"]?.date }

    static func rows(from value: JSONValue?) -> [TimelineRow] {
        (value?.array ?? []).map(TimelineRow.init)
    }
}

nonisolated struct TimelineCursor: Hashable, Sendable {
    let anchorSeq: Int
    let anchorId: String

    init(anchorSeq: Int, anchorId: String) {
        self.anchorSeq = anchorSeq
        self.anchorId = anchorId
    }

    init?(_ value: JSONValue?) {
        guard let seq = value?["anchorSeq"]?.int, let id = value?["anchorId"]?.string else { return nil }
        self.init(anchorSeq: seq, anchorId: id)
    }
}

/// Последнее окно ленты в том виде, в каком его отдаёт сервер.
/// `fields` хранит всё, кроме строк: новые поля сервера проходят насквозь.
nonisolated struct TimelineWindow: Hashable, Sendable {
    var rows: [TimelineRow]
    var fields: [String: JSONValue]

    init(rows: [TimelineRow], fields: [String: JSONValue]) {
        self.rows = rows
        self.fields = fields
    }

    init?(_ value: JSONValue) {
        guard var object = value.object, case .array(let rows)? = object["rows"],
              object["maxSeq"]?.int != nil, object["tag"]?.string != nil else { return nil }
        object["rows"] = nil
        self.init(rows: rows.map(TimelineRow.init), fields: object)
    }

    var json: JSONValue {
        var object = fields
        object["rows"] = .array(rows.map(\.raw))
        return .object(object)
    }

    var maxSeq: Int { fields["maxSeq"]?.int ?? 0 }
    var tag: String { fields["tag"]?.string ?? "" }
    var page: JSONValue { fields["timelinePage"] ?? [:] }
    var olderCursor: TimelineCursor? { TimelineCursor(page["olderCursor"]) }
    var historySnapshot: String? { page["historySnapshot"]?.string }
    var olderRowsSourceSeqEnd: Int? { page["olderRowsSourceSeqEnd"]?.int }
    var olderRowUpdates: [TimelineRow] { TimelineRow.rows(from: page["olderRowUpdates"]) }
    var pendingSteers: [TimelineRow] { TimelineRow.rows(from: fields["pendingSteers"]) }
    var isThinking: Bool { fields["activeThinking"].map { $0 != .null } ?? false }

    /// При смене режима показа или очистке контекста старые страницы к окну уже не подходят.
    var surfaceKey: String {
        "\(fields["completedTurnDisplay"]?.string ?? ""):\(fields["contextBoundarySeq"]?.int.map(String.init) ?? "")"
    }
}
