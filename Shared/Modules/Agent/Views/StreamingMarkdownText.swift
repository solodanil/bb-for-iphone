import SwiftUI
import Perception

struct StreamingMarkdownText: View {
    let text: String
    var isStreaming = false
    var look = Look.card

    /// `card` рисует код и таблицы карточками с рамкой, `plain` оставляет от таблицы одни линии.
    enum Look { case card, plain }

    var body: some View {
        WithPerceptionTracking { perceivedBody }
    }

    @ViewBuilder private var perceivedBody: some View {
        let blocks = ChatMarkdown.blocks(from: text, isStreaming: isStreaming)
        VStack(alignment: .leading, spacing: look == .plain ? 14 : 12) {
            ForEach(Array(blocks.enumerated()), id: \.offset) { index, block in
                blockView(block, animatesTail: isStreaming && index == blocks.count - 1)
                    .padding(.top, look == .plain && index > 0 && block.isHeading ? 10 : 0)
            }
        }
        .font(.body)
        .foregroundStyle(.primary)
        .frame(maxWidth: .infinity, alignment: .leading)
        .multilineTextAlignment(.leading)
    }

    @ViewBuilder
    private func blockView(_ block: ChatMarkdown.Block, animatesTail: Bool) -> some View {
        switch block {
        case .paragraph(let raw):
            line(raw, animatesTail: animatesTail)
        case .heading(let level, let text):
            line(text, animatesTail: animatesTail, isHeading: true)
                .font(level < 3 ? .title3.weight(.semibold) : .headline)
                .accessibilityAddTraits(.isHeader)
        case .list(let items):
            VStack(alignment: .leading, spacing: 6) {
                ForEach(Array(items.enumerated()), id: \.offset) { index, item in
                    HStack(alignment: .firstTextBaseline, spacing: 10) {
                        Text(item.marker).monospacedDigit().foregroundStyle(.secondary)
                        line(item.text, animatesTail: animatesTail && index == items.count - 1)
                    }
                    .padding(.leading, CGFloat(min(item.indentation, 8)) * 5)
                }
            }
        case .quote(let text):
            line(text, animatesTail: animatesTail)
                .foregroundStyle(.secondary)
                .padding(.leading, 12)
                .overlay(alignment: .leading) {
                    if look == .plain {
                        Capsule().fill(SoloColor.neutral200).frame(width: 4)
                    } else {
                        Capsule().fill(SoloColor.accentBlue.opacity(0.55)).frame(width: 3)
                    }
                }
        case .code(let language, let text):
            if look == .plain { PlainCodeBlock(language: language, text: text) } else { codeBlock(language: language, text: text) }
        case .table(let header, let rows):
            if look == .plain { PlainTable(header: header, rows: rows) } else { table(header: header, rows: rows) }
        case .divider:
            Divider()
        }
    }

    private func line(_ raw: String, animatesTail: Bool, isHeading: Bool = false) -> some View {
        var content = ChatMarkdown.inline(raw)
        if look == .plain {
            // Моноширинные буквы крупнее обычных того же кегля, поэтому код в строке на ступень меньше.
            if !isHeading { content.shrinkCode(to: .subheadline) }
            content = content.dressed
        }
        return ChatMarkdownLine(content: content, animatesTail: animatesTail)
            .lineSpacing(isHeading && look == .plain ? 2 : content.hasMentions ? 7 : 4)
            .fixedSize(horizontal: false, vertical: true)
    }

    private func codeBlock(language: String, text: String) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if !language.isEmpty {
                Text(language).font(.caption.monospaced()).foregroundStyle(.secondary)
            }
            ScrollView(.horizontal) {
                Text(text)
                    .font(.footnote.monospaced())
                    .lineSpacing(3)
                    .fixedSize(horizontal: true, vertical: false)
            }
        }
        .padding(12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(SoloColor.fillQuaternary, in: RoundedRectangle(cornerRadius: 12, style: .continuous))
    }

    private func table(header: [String], rows: [[String]]) -> some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 0, verticalSpacing: 0) {
                tableRow(header)
                    .fontWeight(.semibold)
                    .background(SoloColor.fillTertiary)
                ForEach(rows.indices, id: \.self) { index in
                    Divider()
                    tableRow(rows[index])
                }
            }
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            .overlay {
                RoundedRectangle(cornerRadius: 12).strokeBorder(SoloColor.thoughtsSeparator)
            }
        }
        .font(.subheadline)
    }

    private func tableRow(_ cells: [String]) -> some View {
        GridRow(alignment: .top) {
            ForEach(cells.indices, id: \.self) { index in
                Text(ChatMarkdown.inline(cells[index]))
                    .frame(minWidth: 72, maxWidth: 220, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 12)
                    .padding(.vertical, 9)
            }
        }
    }
}

private extension ChatMarkdown.Block {
    var isHeading: Bool { if case .heading = self { true } else { false } }
}

private extension AttributedString {
    mutating func shrinkCode(to style: Font.TextStyle) {
        let ranges = runs.filter { $0.inlinePresentationIntent?.contains(.code) == true }.map(\.range)
        for range in ranges { self[range].font = .system(style, design: .monospaced) }
    }
}

private struct PlainCodeBlock: View {
    let language: String
    let text: String
    @State private var isCopied = false

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 0) {
                Text(name).font(.footnote).foregroundStyle(.secondary).lineLimit(1)
                Spacer(minLength: 12)
                Button {
                    #if canImport(UIKit)
                    UIPasteboard.general.string = text
                    #endif
                    isCopied = true
                } label: {
                    Image(systemName: isCopied ? "checkmark" : "square.on.square")
                        .font(.footnote)
                        .foregroundStyle(.secondary)
                        .frame(width: 44, height: 42)
                        .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel(isCopied ? "Скопировано" : "Скопировать код")
            }
            .padding(.leading, 16)
            ScrollView(.horizontal) {
                VStack(alignment: .leading, spacing: 3) {
                    ForEach(Array(CodeInk.text(text, language: name).slices(of: 4000).enumerated()), id: \.offset) { Text($1) }
                }
                    .font(.footnote.monospaced())
                    .lineSpacing(3)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.horizontal, 16)
                    .padding(.bottom, 15)
            }
            .scrollIndicators(.hidden)
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(Color.solo(light: 0xF8F8F8, dark: 0x232326), in: shape)
        .overlay { shape.strokeBorder(Color.solo(light: 0xE4E4E6, dark: 0x3A3A3D)) }
        .task(id: isCopied) {
            guard isCopied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            isCopied = false
        }
    }

    /// После языка в ограде бывают ещё параметры.
    private var name: String { language.split(separator: " ").first.map(String.init) ?? "" }
    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 20, style: .continuous) }
}

private struct PlainTable: View {
    let header: [String]
    let rows: [[String]]

    var body: some View {
        ScrollView(.horizontal) {
            Grid(alignment: .leading, horizontalSpacing: 30, verticalSpacing: 0) {
                row(header).fontWeight(.semibold)
                ForEach(rows.indices, id: \.self) { index in
                    line
                    row(rows[index])
                }
                line
            }
        }
        .scrollIndicators(.hidden)
        .font(.subheadline)
    }

    private var line: some View {
        SoloColor.neutral200.frame(height: 1).gridCellUnsizedAxes(.horizontal)
    }

    private func row(_ cells: [String]) -> some View {
        GridRow(alignment: .firstTextBaseline) {
            ForEach(cells.indices, id: \.self) { index in
                MentionText(content: ChatMarkdown.inline(cells[index]).dressed)
                    .frame(maxWidth: 240, alignment: .leading)
                    .fixedSize(horizontal: true, vertical: false)
                    .padding(.vertical, 12)
            }
        }
    }
}

private struct ChatMarkdownLine: View {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let content: AttributedString
    let animatesTail: Bool
    @State private var tailCount: Int
    @State private var tailOpacity: Double

    init(content: AttributedString, animatesTail: Bool) {
        self.content = content
        self.animatesTail = animatesTail
        _tailCount = State(initialValue: animatesTail ? content.characters.count : 0)
        _tailOpacity = State(initialValue: animatesTail ? 0.25 : 1)
    }

    var body: some View {
        WithPerceptionTracking { perceivedBody }
    }

    @ViewBuilder private var perceivedBody: some View {
        let isRevealing = animatesTail && !reduceMotion
        MentionText(content: content, tailCount: isRevealing ? tailCount : 0, tailOpacity: isRevealing ? tailOpacity : 1)
            .onChangeCompat(of: content) { old, new in
                guard animatesTail, !reduceMotion else {
                    tailCount = 0
                    return
                }
                tailCount = max(0, new.characters.count - old.characters.count)
                tailOpacity = 0.25
            }
            .task(id: content) {
                guard animatesTail, !reduceMotion else { return }
                // Даём SwiftUI один кадр на отрисовку нового хвоста перед проявлением.
                do { try await Task.sleep(for: .milliseconds(16)) }
                catch { return }
                withAnimation(.easeOut(duration: 0.14)) { tailOpacity = 1 }
            }
    }
}

#Preview {
    ScrollView {
        StreamingMarkdownText(text: "## Бюджет\n\nГлавное:\n\n- **Еда** в плане\n- Такси дороже плана\n\n> Дальше сверим аренду")
            .padding(20)
    }
}
