import Foundation

/// Где в длинном тексте сам вопрос.
nonisolated enum QuestionEmphasis {
    /// Номера букв в предложениях со знаком вопроса. Цитаты пропускаем: в них агент показывает чужой текст или черновик.
    /// Вопросительного знака нет, значит, выделяем первое предложение.
    static func ranges(in text: String) -> [Range<Int>] {
        var questions: [Range<Int>] = [], first: Range<Int>?, start = 0
        for line in text.split(separator: "\n", omittingEmptySubsequences: false) {
            defer { start += line.count + 1 }
            guard !line.drop(while: \.isWhitespace).hasPrefix(">") else { continue }
            let line = String(line)
            line.enumerateSubstrings(in: line.startIndex..., options: .bySentences) { sentence, range, _, _ in
                let indent = sentence?.prefix(while: \.isWhitespace).count ?? 0
                guard let sentence = sentence?.trimmingCharacters(in: .whitespaces), !sentence.isEmpty else { return }
                let lower = start + line.distance(from: line.startIndex, to: range.lowerBound) + indent
                let found = lower..<lower + sentence.count
                if first == nil { first = found }
                if sentence.trimmingCharacters(in: closing).hasSuffix("?") { questions.append(found) }
            }
        }
        return questions.isEmpty ? first.map { [$0] } ?? [] : questions
    }

    private static let closing = CharacterSet(charactersIn: "»”\")]!")
}
