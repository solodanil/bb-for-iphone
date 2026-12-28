import Foundation

/// Кусок ответа, который рисует страница карточек: интерфейс от агента, его приложение или HTML-страница.
nonisolated enum CardBlock: Hashable, Sendable {
    enum Status: String, Hashable, Sendable { case streaming, closed, unclosed }

    /// Блок ```ui, ```app, ```inline-vis или ```mermaid; index считает блоки того же языка в сообщении.
    case fence(language: String, code: String, index: Int, status: Status)
    /// Строка вида ::ui{id="…"}.
    case directive(name: String, attributes: [String: String], source: String)

    var needsPlugin: Bool {
        switch self {
        case .fence(let language, _, _, _): language != "inline-vis" && language != "mermaid"
        case .directive(let name, _, _): name != "inline-vis"
        }
    }

    /// Отличает карточку от соседних в том же сообщении и не меняется, пока ответ дописывается.
    var key: String {
        switch self {
        case .fence(let language, _, let index, _): "\(language)-\(index)"
        case .directive(_, _, let source): source
        }
    }

    var json: JSONValue {
        switch self {
        case .fence(let language, let code, let index, let status):
            ["kind": "fence", "language": .string(language), "code": .string(code), "index": .int(index), "status": .string(status.rawValue)]
        case .directive(let name, let attributes, let source):
            ["kind": "directive", "name": .string(name), "attributes": .object(attributes.mapValues { .string($0) }), "source": .string(source)]
        }
    }
}

/// Ответ агента по кускам: картинки, карточки и задачи стоят отдельно от текста.
nonisolated enum AnswerPart: Hashable, Sendable {
    case text(String)
    case image(RemoteFile)
    case card(CardBlock)
    case task(key: String, title: String?)
    case note(String)

    /// То, что имеет смысл скопировать или прочитать вслух: без кода карточек.
    static func plainText(of text: String, thread: String) -> String {
        guard text.contains("::") || text.contains("```") || text.contains("~~~") else { return text }
        let parts = parts(of: text, thread: thread, splitsImages: false)
        guard parts.count != 1 || parts.first != .text(text) else { return text }
        return parts.compactMap { if case .text(let words) = $0 { words } else { nil } }.joined(separator: "\n\n")
    }

    static func parts(of text: String, thread: String, isStreaming: Bool = false, splitsImages: Bool = true) -> [AnswerPart] {
        guard text.contains("![") || text.contains("::") || text.contains("```") || text.contains("~~~") else { return [.text(text)] }
        var parts: [AnswerPart] = []
        var words = ""
        var counts: [String: Int] = [:]
        func flush() {
            let ready = words.trimmingCharacters(in: .whitespacesAndNewlines)
            if !ready.isEmpty { parts.append(.text(ready)) }
            words = ""
        }
        let lines = text.split(separator: "\n", omittingEmptySubsequences: false)
        var index = 0
        while index < lines.count {
            let line = lines[index]
            index += 1
            if let fence = Fence(line) {
                let isCard = ["ui", "app", "inline-vis", "mermaid"].contains(fence.language)
                var code: [Substring] = [], isClosed = false
                while index < lines.count, !isClosed {
                    isClosed = fence.isClosed(by: lines[index])
                    if !isClosed || !isCard { code.append(lines[index]) }
                    index += 1
                }
                if isCard {
                    flush()
                    let number = counts[fence.language, default: 0]
                    counts[fence.language] = number + 1
                    parts.append(.card(.fence(language: fence.language, code: code.joined(separator: "\n"), index: number,
                                              status: isClosed ? .closed : isStreaming ? .streaming : .unclosed)))
                } else {
                    words += ([line] + code).joined(separator: "\n") + "\n"
                }
                continue
            }
            if let part = directive(line) {
                flush()
                parts.append(part)
                continue
            }
            // Недописанную директиву в конце растущего ответа не показываем: через миг она станет карточкой.
            if isStreaming, index == lines.count, line.trimmingCharacters(in: .whitespaces).hasPrefix("::") { continue }
            var rest = line[...]
            while splitsImages, let match = rest.firstMatch(of: /!\[([^\]]*)\]\(<?([^)>\s]+(?: [^)>"]+)*)>?(?:\s+"[^"]*")?\)/) {
                guard let file = file(String(match.output.2), thread: thread) else { break }
                words += rest[..<match.range.lowerBound]
                flush()
                parts.append(.image(file))
                rest = rest[match.range.upperBound...]
            }
            words += rest + "\n"
        }
        flush()
        return parts
    }

    /// Относительный путь без папки агента не открыть, такая картинка остаётся текстом.
    private static func file(_ path: String, thread: String) -> RemoteFile? {
        if path.hasPrefix("https://"), let url = URL(string: path) { return RemoteFile(place: .web(url), path: path, name: url.lastPathComponent.nonEmpty) }
        let plain = path.removingPercentEncoding ?? path
        return plain.hasPrefix("/") ? RemoteFile(place: .thread(thread), path: plain) : nil
    }

    private static func directive(_ line: Substring) -> AnswerPart? {
        guard line.contains("::"), let match = line.wholeMatch(of: /\s{0,3}(::([a-z][a-z0-9-]*)\{(.*)\})\s*/) else { return nil }
        var attributes: [String: String] = [:]
        for pair in String(match.output.3).matches(of: /([A-Za-z][\w-]*)=(?:"([^"]*)"|'([^']*)'|([^\s"'}]+))/) {
            attributes[String(pair.output.1)] = String(pair.output.2 ?? pair.output.3 ?? pair.output.4 ?? "")
        }
        switch String(match.output.2) {
        case "ui", "inline-vis":
            return .card(.directive(name: String(match.output.2), attributes: attributes, source: String(match.output.1)))
        case "task":
            return (attributes["key"] ?? attributes["id"]).map { .task(key: $0, title: attributes["title"]?.nonEmpty) }
        case "browser-preview", "browser-automation-preview":
            return .note("Браузер агента виден в bb на компьютере")
        case "workflow-preview":
            return .note("Ход воркфлоу виден в bb на компьютере")
        default:
            return nil
        }
    }

    private struct Fence {
        let marker: Substring
        let language: String

        init?(_ line: Substring) {
            let line = line.drop { $0 == " " }
            guard let first = line.first, first == "`" || first == "~" else { return nil }
            marker = line.prefix { $0 == first }
            let info = line.dropFirst(marker.count)
            guard marker.count >= 3, first == "~" || !info.contains("`") else { return nil }
            language = info.split(whereSeparator: \.isWhitespace).first.map(String.init) ?? ""
        }

        func isClosed(by line: Substring) -> Bool {
            let line = line.trimmingCharacters(in: .whitespaces)
            return line.count >= marker.count && line.allSatisfy { $0 == marker.first }
        }
    }
}
