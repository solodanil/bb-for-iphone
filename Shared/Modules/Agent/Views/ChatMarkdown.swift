import Foundation

/// Помнит последние записи. Когда места нет, забывается только то, к чему давно не обращались.
struct RecentCache<Value> {
    let limit: Int
    private var recent: [String: Value] = [:]
    private var older: [String: Value] = [:]

    init(limit: Int) { self.limit = limit }

    subscript(key: String) -> Value? {
        mutating get {
            if let value = recent[key] { return value }
            guard let value = older[key] else { return nil }
            self[key] = value
            return value
        }
        set {
            if recent.count >= limit, recent[key] == nil {
                older = recent
                recent = [:]
            }
            recent[key] = newValue
        }
    }
}

@MainActor
enum ChatMarkdown {
    struct ListItem {
        let marker: String
        var text: String
        let indentation: Int
    }

    enum Block {
        case paragraph(String)
        case heading(level: Int, text: String)
        case list([ListItem])
        case quote(String)
        case code(language: String, text: String)
        case table(header: [String], rows: [[String]])
        case divider
    }

    private static var inlineCache = RecentCache<AttributedString>(limit: 400)

    static func inline(_ raw: String) -> AttributedString {
        if let cached = inlineCache[raw] { return cached }
        let parsed = (try? AttributedString(
            markdown: raw,
            options: .init(interpretedSyntax: .inlineOnlyPreservingWhitespace)
        )) ?? AttributedString(raw)
        inlineCache[raw] = parsed
        return parsed
    }

    static func blocks(from text: String, isStreaming: Bool = false) -> [Block] {
        let lines = text.components(separatedBy: "\n")
        var blocks: [Block] = []
        var paragraph: [String] = []
        var list: [ListItem] = []
        var quote: [String] = []
        var index = 0

        func flush() {
            if !paragraph.isEmpty { blocks.append(.paragraph(paragraph.joined(separator: " "))) }
            if !list.isEmpty { blocks.append(.list(list)) }
            if !quote.isEmpty { blocks.append(.quote(quote.joined(separator: "\n"))) }
            paragraph.removeAll()
            list.removeAll()
            quote.removeAll()
        }

        while index < lines.count {
            let raw = lines[index]
            let line = raw.trimmingCharacters(in: .whitespacesAndNewlines)
            index += 1
            if isStreaming && index == lines.count && isIncompleteMarker(line) { break }
            if line.isEmpty {
                flush()
            } else if let fence = fence(in: line) {
                flush()
                var code: [String] = []
                while index < lines.count {
                    let row = lines[index]
                    index += 1
                    let trimmed = row.trimmingCharacters(in: .whitespacesAndNewlines)
                    if trimmed.hasPrefix(fence.marker) && trimmed.allSatisfy({ $0 == fence.marker.first }) {
                        break
                    }
                    code.append(row)
                }
                blocks.append(.code(language: fence.language, text: code.joined(separator: "\n")))
            } else if index < lines.count,
                      let header = tableCells(line), let separator = tableCells(lines[index]),
                      separator.count == header.count, separator.allSatisfy(isTableSeparator) {
                flush()
                index += 1
                var rows: [[String]] = []
                while index < lines.count, let cells = tableCells(lines[index]) {
                    rows.append(header.indices.map { cells.indices.contains($0) ? cells[$0] : "" })
                    index += 1
                }
                blocks.append(.table(header: header, rows: rows))
            } else if let heading = heading(in: line) {
                flush()
                blocks.append(heading)
            } else if isDivider(line) {
                flush()
                blocks.append(.divider)
            } else if line.hasPrefix(">") {
                if quote.isEmpty { flush() }
                quote.append(line.dropFirst().trimmingCharacters(in: .whitespaces))
            } else if let item = listItem(in: line, indentation: raw.prefix(while: \.isWhitespace).count) {
                if list.isEmpty { flush() }
                list.append(item)
            } else if !list.isEmpty {
                // Без пустой строки между ними это тот же пункт, просто перенесённый.
                list[list.count - 1].text += " " + line
            } else {
                if paragraph.isEmpty { flush() }
                paragraph.append(line)
            }
        }
        flush()
        return blocks
    }

    private static func fence(in line: String) -> (marker: String, language: String)? {
        guard let first = line.first, first == "`" || first == "~" else { return nil }
        let marker = line.prefix { $0 == first }
        guard marker.count >= 3 else { return nil }
        let language = line.dropFirst(marker.count).trimmingCharacters(in: .whitespaces)
        return (String(marker), language)
    }

    private static func heading(in line: String) -> Block? {
        let prefix = line.prefix { $0 == "#" }
        guard (1...6).contains(prefix.count), line.dropFirst(prefix.count).first?.isWhitespace == true else {
            return nil
        }
        return .heading(level: prefix.count, text: line.dropFirst(prefix.count).trimmingCharacters(in: .whitespaces))
    }

    private static func isDivider(_ line: String) -> Bool {
        let marks = line.filter { !$0.isWhitespace }
        guard marks.count >= 3, let mark = marks.first, ["-", "*", "_"].contains(mark) else { return false }
        return marks.allSatisfy { $0 == mark }
    }

    private static func isIncompleteMarker(_ line: String) -> Bool {
        if ["-", "+", "*", ">", "`", "``"].contains(line) { return true }
        if (1...6).contains(line.count), line.allSatisfy({ $0 == "#" }) { return true }
        guard line.count > 1, let last = line.last, last == "." || last == ")" else { return false }
        return line.dropLast().allSatisfy { $0.isASCII && $0.isNumber }
    }

    private static func listItem(in line: String, indentation: Int) -> ListItem? {
        for marker in ["- ", "• ", "* ", "+ "] where line.hasPrefix(marker) {
            let content = line.dropFirst(marker.count)
            if content.hasPrefix("[ ] ") {
                return .init(marker: "☐", text: String(content.dropFirst(4)), indentation: indentation)
            }
            if content.lowercased().hasPrefix("[x] ") {
                return .init(marker: "☑", text: String(content.dropFirst(4)), indentation: indentation)
            }
            return .init(marker: "•", text: String(content), indentation: indentation)
        }
        let number = line.prefix { $0.isASCII && $0.isNumber }
        let suffix = line.dropFirst(number.count)
        guard !number.isEmpty, let punctuation = suffix.first, punctuation == "." || punctuation == ")",
              suffix.dropFirst().first?.isWhitespace == true else { return nil }
        return .init(marker: String(number) + ".", text: suffix.dropFirst().trimmingCharacters(in: .whitespaces),
                     indentation: indentation)
    }

    private static func tableCells(_ line: String) -> [String]? {
        let trimmed = line.trimmingCharacters(in: .whitespacesAndNewlines)
        var cells: [String] = []
        var cell = ""
        var escaped = false
        var endsWithSeparator = false
        for character in trimmed {
            endsWithSeparator = character == "|" && !escaped
            if endsWithSeparator {
                cells.append(cell)
                cell = ""
            } else {
                if character == "|" && escaped { cell.removeLast() }
                cell.append(character)
            }
            escaped = character == "\\" && !escaped
        }
        guard !cells.isEmpty else { return nil }
        if !endsWithSeparator { cells.append(cell) }
        if trimmed.hasPrefix("|") { cells.removeFirst() }
        return cells.isEmpty ? nil : cells.map { $0.trimmingCharacters(in: .whitespaces) }
    }

    private static func isTableSeparator(_ value: String) -> Bool {
        let dashes = value.trimmingCharacters(in: CharacterSet(charactersIn: ":"))
        return dashes.count >= 3 && dashes.allSatisfy { $0 == "-" }
    }
}
