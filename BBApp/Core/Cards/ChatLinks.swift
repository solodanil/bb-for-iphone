import Foundation

/// Ссылки в сообщениях: голые адреса, упоминания тредов, проектов, задач и PR.
nonisolated enum ChatLinks {
    private static let id = "[2-9a-km-np-z]{10}"
    private static let sequence = "0|[1-9]\\d*"
    private static let before = "(?<![\\p{L}\\p{N}_.+-])"
    private static let after = "(?![\\p{L}\\p{N}_+/\\\\-])(?!\\.[\\p{L}\\p{N}])"

    /// Все виды записи, которые понимает bb: с приставкой, короткий и просто номер треда. Номера задач bb в тексте не узнаёт, это уже наше.
    private static let mention = [
        "\(before)@thread:(?<thread>thr_[a-z0-9]+)(?:#msg=(?<message>\(sequence)))?",
        "\(before)@(?<shortThread>thr_\(id))(?:#msg=(?<shortMessage>\(sequence)))?\(after)",
        "(?<![\\p{L}\\p{N}_.+/\\\\@-])(?<rawThread>thr_\(id))\(after)",
        "\(before)@project:(?<project>proj_[a-z0-9]+)",
        "\(before)@(?<shortProject>proj_(?:personal|\(id)))\(after)",
        "::task\\{[^}\\n]*?key=[\"'](?<cardTask>[A-Z][A-Z0-9]{0,9}-\\d+)[\"'][^}\\n]*\\}",
        "(?<![\\p{L}\\p{N}_.+/\\\\@#=-])(?<task>[A-Z][A-Z0-9]{0,9}-[1-9]\\d{0,5})\(after)",
    ].joined(separator: "|")

    private static let pattern = try! NSRegularExpression(pattern: [
        "(?<code>(`+)[^`](?:.*?[^`])?\\2(?!`))",
        "!?\\[(?:[^\\[\\]]|\\[[^\\]]*\\])*\\]\\([^)\\s]*(?:\\([^)\\s]*\\)[^)\\s]*)*(?:\\s[^)]*)?\\)", // готовая ссылка
        "<(?<bracketed>[^>\\s]+)>",
        "(?<url>https?://[^\\s<>\"`|]+)",
        mention,
    ].joined(separator: "|"))
    private static let whole = try! NSRegularExpression(pattern: "^(?:\(mention))$")

    private enum Piece {
        case text(Substring)
        case url(String)
        /// `source` остаётся в тексте, если о голом номере треда или задачи ничего не известно.
        case mention(Mention, source: Substring, isRaw: Bool)
    }

    private static func mayHaveLinks(_ text: String) -> Bool {
        ["://", "thr_", "proj_"].contains { text.contains($0) } || text.range(of: "[A-Z0-9]-[1-9]", options: .regularExpression) != nil
    }

    /// Делает голые адреса ссылками Markdown, а упоминания плашками. Код и готовые ссылки не трогает.
    static func markdown(_ text: String, names: ChatNames) -> String {
        guard mayHaveLinks(text) else { return text }
        var seen: Set<Mention> = []
        return lines(of: text).map { line, isCode in
            if isCode { return String(line) }
            return pieces(line).map { piece in
                switch piece {
                case .text(let text): return String(text)
                case .url(let url): return "<\(url)>"
                case .mention(let mention, let source, let isRaw):
                    let (mention, title) = names.label(mention, isRepeated: !seen.insert(mention).inserted)
                    guard let title = title ?? (isRaw ? nil : placeholder(mention)) else { return String(source) }
                    return "[\(escaped(title))](\(mention.link))"
                }
            }.joined()
        }.joined(separator: "\n")
    }

    /// Сообщение человека показываем как есть, разметки в нём нет: ссылками становятся только адреса и упоминания.
    static func plain(_ text: String, names: ChatNames) -> AttributedString {
        guard mayHaveLinks(text) else { return AttributedString(text) }
        var seen: Set<Mention> = []
        return pieces(text[...]).reduce(into: AttributedString()) { result, piece in
            switch piece {
            case .text(let text): result += AttributedString(String(text))
            case .url(let url): result += link(url, to: URL(string: url))
            case .mention(let mention, let source, let isRaw):
                let (mention, title) = names.label(mention, isRepeated: !seen.insert(mention).inserted)
                if let title = title ?? (isRaw ? nil : placeholder(mention)) {
                    result += link(title, to: URL(string: mention.link))
                } else {
                    result += AttributedString(String(source))
                }
            }
        }
    }

    /// Что упомянуто в тексте: по этому списку догружаются названия.
    static func mentions(in text: String) -> [Mention] {
        guard mayHaveLinks(text) else { return [] }
        var seen: Set<Mention> = []
        return lines(of: text).flatMap { line, isCode in isCode ? [] : pieces(line) }.compactMap { piece in
            if case .mention(let mention, _, _) = piece, seen.insert(mention).inserted { mention } else { nil }
        }
    }

    private static func placeholder(_ mention: Mention) -> String {
        if case .project = mention { "проект" } else { "тред" }
    }

    /// Строки текста с пометкой, лежат ли они в блоке кода.
    private static func lines(of text: String) -> [(line: Substring, isCode: Bool)] {
        var fence: Substring?
        return text.split(separator: "\n", omittingEmptySubsequences: false).map { line in
            let start = line.drop { $0 == " " }
            let marker = start.prefix { $0 == "`" || $0 == "~" }
            if let open = fence {
                if marker.hasPrefix(open), marker.count == start.count { fence = nil }
                return (line, true)
            }
            if marker.count >= 3, !start.dropFirst(marker.count).contains("`") {
                fence = marker
                return (line, true)
            }
            return (line, false)
        }
    }

    private static func link(_ text: String, to url: URL?) -> AttributedString {
        var link = AttributedString(text)
        link.link = url
        return link
    }

    private static func pieces(_ text: Substring) -> [Piece] {
        let text = String(text)
        var pieces: [Piece] = [], end = text.startIndex
        for match in pattern.matches(in: text, range: NSRange(text.startIndex..., in: text)) {
            guard let whole = Range(match.range, in: text) else { continue }
            func group(_ name: String) -> Substring? { Range(match.range(withName: name), in: text).map { text[$0] } }
            var next: Piece?, upper = whole.upperBound
            if let url = group("url").map(trimmed) {
                next = PullReference(url).map { .mention(.pull($0, nil), source: url, isRaw: false) } ?? .url(String(url))
                upper = url.endIndex
            } else if let address = group("bracketed") {
                next = PullReference(address).map { .mention(.pull($0, nil), source: text[whole], isRaw: false) }
            } else if let code = group("code") {
                // Номера тредов агенты любят брать в кавычки кода.
                next = mention(inCode: code)
            } else {
                next = mention(match, in: text).map { .mention($0.mention, source: text[whole], isRaw: $0.isRaw) }
            }
            guard let next else { continue }
            if end < whole.lowerBound { pieces.append(.text(text[end..<whole.lowerBound])) }
            pieces.append(next)
            end = upper
        }
        if end < text.endIndex { pieces.append(.text(text[end...])) }
        return pieces
    }

    private static func mention(inCode code: Substring) -> Piece? {
        let inner = code.trimmingCharacters(in: CharacterSet(charactersIn: "` "))
        guard let match = whole.firstMatch(in: inner, range: NSRange(inner.startIndex..., in: inner)), let found = mention(match, in: inner) else { return nil }
        return .mention(found.mention, source: code, isRaw: found.isRaw)
    }

    private static func mention(_ match: NSTextCheckingResult, in text: String) -> (mention: Mention, isRaw: Bool)? {
        func group(_ name: String) -> String? { Range(match.range(withName: name), in: text).map { String(text[$0]) } }
        if let id = group("thread") ?? group("shortThread") {
            return (.thread(id, message: (group("message") ?? group("shortMessage")).flatMap(Int.init)), false)
        }
        if let id = group("rawThread") { return (.thread(id, message: nil), true) }
        if let key = group("task") ?? group("cardTask") { return (.task(key, nil), true) }
        return (group("project") ?? group("shortProject")).map { (.project($0), false) }
    }

    /// Точка в конце предложения и скобка вокруг адреса к нему не относятся.
    private static func trimmed(_ url: Substring) -> Substring {
        var url = url
        while let last = url.last {
            if ".,;:!?*_'»”’]}".contains(last) || last == ")" && url.count(where: { $0 == ")" }) > url.count(where: { $0 == "(" }) {
                url.removeLast()
            } else {
                break
            }
        }
        return url
    }

    private static func escaped(_ title: String) -> String {
        title.reduce(into: "") { result, character in
            if "\\`*_[]<>~|".contains(character) { result.append("\\") }
            result.append(character)
        }
    }
}

/// Куда ведёт ссылка из чата.
nonisolated enum ChatLink: Hashable, Sendable {
    case thread(String, message: Int?)
    case project(String)
    case task(String)
    case file(RemoteFile)
    case web(URL)
    /// Почта, телефон и чужие приложения.
    case system(URL)

    init?(_ url: URL, thread: String, environment: String?, server: URL?) {
        switch Mention(url) {
        case .thread(let id, let message):
            self = .thread(id, message: message)
            return
        case .project(let id):
            self = .project(id)
            return
        case .task(let key, _):
            self = .task(key)
            return
        case .pull(let pull, _):
            guard let url = pull.url else { return nil }
            self = .web(url)
            return
        case nil: break
        }
        switch url.scheme?.lowercased() {
        case "http", "https":
            if let host = url.host(), host == server?.host(), let id = Self.thread(in: url.path) { self = .thread(id, message: Self.message(in: url)) } else { self = .web(url) }
        case nil, "file":
            if let id = Self.thread(in: url.path), url.path.hasPrefix("/projects/") || url.path.hasPrefix("/threads/") {
                self = .thread(id, message: Self.message(in: url))
                return
            }
            // Номер строки, «:12» или «#L12», к имени файла не относится.
            let path = url.path(percentEncoded: false).replacing(/:\d+(?::\d+)?(?:-\d+)?$/, with: "")
            guard !path.isEmpty, path != "/" else { return nil }
            if path.hasPrefix("/") {
                self = .file(RemoteFile(place: .thread(thread), path: path))
            } else if let environment {
                self = .file(RemoteFile(place: .workspace(environment), path: path.hasPrefix("./") ? String(path.dropFirst(2)) : path))
            } else {
                return nil
            }
        default:
            self = .system(url)
        }
    }

    private static func thread(in path: String) -> String? {
        path.split(separator: "/").first { $0.wholeMatch(of: /thr_[a-z0-9]+/) != nil }.map(String.init)
    }

    private static func message(in url: URL) -> Int? {
        url.fragment()?.split(separator: "&").first { $0.hasPrefix("msg=") }.flatMap { Int($0.dropFirst(4)) }
    }
}
