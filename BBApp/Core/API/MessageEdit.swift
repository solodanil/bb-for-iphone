import Foundation

/// Правка своего сообщения: уже отправленного или того, что ещё ждёт в очереди.
nonisolated struct MessageEdit: Hashable, Sendable {
    enum Target: Hashable, Sendable {
        /// Событие, с которого начался ход. Сервер стирает этот ход и всё после него и запускает агента заново.
        case sent(sequence: Int)
        case queued(id: String, updatedAt: Int)
    }

    let threadId: String
    let target: Target
    /// Содержимое сообщения в формате сервера, вместе с вложениями.
    let content: [JSONValue]
    /// По нему сервер узнаёт повтор, если ответ потерялся. Появляется, когда правку начали.
    var operationId = ""

    var text: String { content.filter(Self.isWritten).compactMap { $0["text"]?.string }.joined(separator: "\n") }
    var hasFiles: Bool { content.contains { $0["type"]?.string != "text" } }
    var queuedId: String? { if case .queued(let id, _) = target { id } else { nil } }

    /// Меняет только написанное человеком: вложения и служебные вставки остаются на местах.
    func input(_ text: String) -> [JSONValue] {
        let new: JSONValue = ["type": "text", "text": .string(text), "mentions": .array(mentions(in: text))]
        guard let place = content.firstIndex(where: Self.isWritten) else { return [new] + content }
        return content.enumerated().compactMap { index, item in index == place ? new : Self.isWritten(item) ? nil : item }
    }

    static func isWritten(_ item: JSONValue) -> Bool { item["type"]?.string == "text" && item["visibility"]?.string != "agent-only" }

    /// Упоминания привязаны к местам в тексте (UTF-16). Уцелевшие сдвигаем, стёртые убираем.
    private func mentions(in text: String) -> [JSONValue] {
        let next = text as NSString
        var from = 0
        return content.filter(Self.isWritten).flatMap { item -> [JSONValue] in
            let old = (item["text"]?.string ?? "") as NSString
            return (item["mentions"]?.array ?? []).sorted { ($0["start"]?.int ?? 0) < ($1["start"]?.int ?? 0) }.compactMap { mention in
                guard var fields = mention.object, let start = mention["start"]?.int, let end = mention["end"]?.int,
                      start >= 0, end > start, end <= old.length else { return nil }
                let label = old.substring(with: NSRange(location: start, length: end - start))
                let place = next.range(of: label, options: .literal, range: NSRange(location: from, length: next.length - from))
                guard place.location != NSNotFound else { return nil }
                from = place.location + place.length
                fields["start"] = .int(place.location)
                fields["end"] = .int(from)
                return .object(fields)
            }
        }
    }
}

nonisolated extension TimelineRow {
    /// Править можно только сообщение, с которого начался ход. Дополнения по ходу и склейки из очереди сервер не меняет.
    var edit: MessageEdit? {
        guard let text = userText, !text.isEmpty, raw["initiator"]?.string == "user", raw["senderThreadId"] == nil,
              let thread = raw["threadId"]?.string, let sequence = raw["sourceSeqStart"]?.int,
              let request = raw["turnRequest"], request["kind"]?.string == "message", request["status"]?.string == "accepted",
              request["isGrouped"]?.bool != true else { return nil }
        let attachments = raw["attachments"]
        func paths(_ key: String) -> [String] { (attachments?[key]?.array ?? []).compactMap(\.string) }
        guard paths("imageUrls").isEmpty else { return nil }
        let details = attachments?["localFileDetails"]?.array ?? []
        let images: [JSONValue] = paths("localImagePaths").map { ["type": "localImage", "path": .string($0)] }
        let files: [JSONValue] = paths("localFilePaths").map { path in
            var file: [String: JSONValue] = ["type": "localFile", "path": .string(path)]
            let detail = details.first { $0["path"]?.string == path }
            for key in ["name", "sizeBytes"] { if let value = detail?[key] { file[key] = value } }
            return .object(file)
        }
        let words: JSONValue = ["type": "text", "text": .string(text), "mentions": raw["mentions"] ?? .array([])]
        return MessageEdit(threadId: thread, target: .sent(sequence: sequence), content: [words] + images + files)
    }
}
