import SwiftUI

/// Подсветка кода: ключевые слова, числа, строки и комментарии. Те же правила у карточек, в Web/src/ink.ts.
nonisolated enum CodeInk {
    enum Kind: Int, CaseIterable { case comment = 1, string, number, keyword }

    private static let strings = #"("(?:[^"\\\n]|\\.)*"|'(?:[^'\\\n]|\\.)*'|`(?:[^`\\]|\\.)*`)"#
    private static let numbers = #"(?<![\w$])(0x[\da-fA-F_]+|\d[\d_]*(?:\.\d+)?)(?![\w])"#
    private static let keywords = "(?<![\\w$.-])(" + [
        "abstract as async await break case catch class const continue def default defer del do elif else enum except export extends extension",
        "false False final finally fn for from func function guard if impl import in init interface is lambda let match mut new nil None not null",
        "or override package pass private protocol public raise return self static struct super switch this throw throws true True try type",
        "typeof undefined use var void where while with yield",
        "then fi done esac local",
    ].joined(separator: " ").replacingOccurrences(of: " ", with: "|") + ")(?![\\w$-])"
    private static let sqlKeywords = "(?<![\\w$])(" + [
        "select from where join left right inner outer on group by order having limit insert into values update set delete create table",
        "alter drop index and or not null is in as distinct union with case when then else end asc desc",
    ].joined(separator: " ").replacingOccurrences(of: " ", with: "|") + ")(?!\\w)"

    private static let slashed = rule(comment: #"(//[^\n]*|/\*[\s\S]*?\*/)"#)
    private static let hashed = rule(comment: #"((?<![^\s])#[^\n]*)"#)
    private static let dashed = rule(comment: #"(--[^\n]*|/\*[\s\S]*?\*/)"#, keywords: "(?i:\(sqlKeywords))")

    private static func rule(comment: String, keywords: String = CodeInk.keywords) -> NSRegularExpression {
        try! NSRegularExpression(pattern: [comment, strings, numbers, keywords].joined(separator: "|"))
    }

    private static func rule(for language: String) -> NSRegularExpression? {
        switch language.lowercased() {
        case "js", "jsx", "ts", "tsx", "mjs", "cjs", "javascript", "typescript", "json", "json5", "jsonc", "swift", "go", "rust", "rs", "java",
             "kotlin", "kt", "c", "h", "cpp", "c++", "cs", "csharp", "php", "dart", "scala", "css", "scss": slashed
        case "py", "python", "sh", "bash", "zsh", "shell", "yaml", "yml", "toml", "ruby", "rb", "ini", "dockerfile", "makefile": hashed
        case "sql": dashed
        default: nil
        }
    }

    /// Куски кода, которым нужен цвет. У незнакомого языка и у огромных файлов их нет.
    static func marks(in code: String, language: String) -> [(range: Range<String.Index>, kind: Kind)] {
        guard code.utf16.count <= 20_000, let rule = rule(for: language) else { return [] }
        return rule.matches(in: code, range: NSRange(code.startIndex..., in: code)).compactMap { match in
            guard let kind = Kind.allCases.first(where: { match.range(at: $0.rawValue).location != NSNotFound }),
                  let range = Range(match.range(at: kind.rawValue), in: code) else { return nil }
            return (range, kind)
        }
    }
}

extension CodeInk {
    @MainActor static func text(_ code: String, language: String) -> AttributedString {
        var result = AttributedString(), end = code.startIndex
        for mark in marks(in: code, language: language) {
            result += AttributedString(code[end..<mark.range.lowerBound])
            var piece = AttributedString(code[mark.range])
            piece.swiftUI.foregroundColor = color(mark.kind)
            result += piece
            end = mark.range.upperBound
        }
        return result + AttributedString(code[end...])
    }

    @MainActor private static func color(_ kind: Kind) -> Color {
        switch kind {
        case .comment: BBColor.secondary
        case .string: .solo(light: 0xB9382F, dark: 0xFF9D94)
        case .number: .solo(light: 0x2563C9, dark: 0x82B4FF)
        case .keyword: .solo(light: 0x8A3FC7, dark: 0xCFA2FF)
        }
    }
}

extension AttributedString {
    /// Ссылки цветом текста с точечным подчёркиванием, код на серой подложке — как в карточках.
    @MainActor var dressed: AttributedString {
        var result = self
        for run in runs {
            // Упоминания рисует плашками MentionText.
            if let link = run.link, Mention(link) == nil {
                result[run.range].swiftUI.underlineStyle = Text.LineStyle(pattern: .dot, color: BBColor.tertiary)
            }
            if run.inlinePresentationIntent?.contains(.code) == true {
                result[run.range].swiftUI.backgroundColor = BBColor.inlineCode
            }
        }
        return result
    }
}
