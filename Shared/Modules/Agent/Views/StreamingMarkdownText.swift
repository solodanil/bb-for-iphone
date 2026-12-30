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
    /// Во сколько раз текст крупнее обычного.
    @ScaledMetric(relativeTo: .subheadline) private var unit: CGFloat = 1
    @Environment(\.dynamicTypeSize) private var typeSize
    /// До первого замера берём ширину прошлой таблицы: почти всегда она та же, и лента не прыгает.
    @State private var available = Self.lastWidth
    @MainActor private static var lastWidth: CGFloat = 350

    var body: some View {
        let cells = ([header] + rows).map { $0.map { ChatMarkdown.inline($0).dressed } }
        ScrollView(.horizontal) {
            TableGrid(columns: header.count, words: words(cells), available: available, unit: unit) {
                ForEach(cells.indices, id: \.self) { row in
                    ForEach(header.indices, id: \.self) { column in
                        MentionText(content: column < cells[row].count ? cells[row][column] : AttributedString())
                            .fontWeight(row == 0 ? .semibold : nil)
                    }
                    SoloColor.neutral200
                }
            }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .font(.subheadline)
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width in
            guard width > 0 else { return }
            available = width
            Self.lastWidth = width
        }
    }

    /// Ширина самого длинного слова в каждой колонке. Меряем полужирным: в ячейке бывает и такой.
    private func words(_ cells: [[AttributedString]]) -> [CGFloat] {
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        let size = UIFont.preferredFont(forTextStyle: .subheadline, compatibleWith: traits).pointSize
        let font = UIFont.systemFont(ofSize: size, weight: .semibold)
        return header.indices.map { column in
            let words = cells.flatMap { row in column < row.count ? String(row[column].characters).split(whereSeparator: \.isWhitespace) : [] }
            guard let longest = words.max(by: { $0.count < $1.count }) else { return 0 }
            return ceil((String(longest) as NSString).size(withAttributes: [.font: font]).width) + 1
        }
    }
}

/// Ширины колонок таблицы. Те же правила у таблиц в карточках: Web/src/tables.ts, правки нужны в обоих местах.
nonisolated enum TableColumns {
    /// Сначала пробуем уместить таблицу без прокрутки, но чтобы слова не рвались, а текст не вытягивался в столбик.
    /// Не вышло — даём колонкам удобную ширину, и таблица листается вбок.
    /// - Parameters:
    ///   - natural: ширина, при которой ничего не переносится.
    ///   - words: ширина самого длинного слова.
    static func widths(natural: [CGFloat], words: [CGFloat], available: CGFloat, unit: CGFloat = 1) -> [CGFloat] {
        func total(_ widths: [CGFloat]) -> CGFloat { widths.reduce(0, +) }
        guard total(natural) > available else { return natural }
        func widths(lines: CGFloat, _ low: CGFloat, _ high: CGFloat) -> [CGFloat] {
            zip(natural, words).map { natural, word in
                min(natural, max(min(word, 240 * unit), min(max(natural / lines, low * unit), high * unit)))
            }
        }
        // Короткую колонку переносим, только если без этого таблица не помещается.
        let base = [widths(lines: 5, 120, 200), widths(lines: 5, 88, 200)].first { total($0) <= available } ?? widths(lines: 4, 120, 240)
        let spare = available - total(base)
        guard spare > 0 else { return peeking(base, words: words, available: available, unit: unit) }
        // Остаток получают те, кому не хватило, и тем больше, чем больше не хватило.
        let wanted = total(natural) - total(base)
        return zip(base, natural).map { $0 + spare * ($1 - $0) / wanted }
    }

    /// Если край экрана совпал с границей колонок, не видно, что таблица листается: сужаем одну, чтобы выглянула следующая.
    private static func peeking(_ widths: [CGFloat], words: [CGFloat], available: CGFloat, unit: CGFloat) -> [CGFloat] {
        let peek = 36 * unit
        var edge: CGFloat = 0
        for last in widths.indices.dropLast() {
            edge += widths[last]
            let extra = edge - (available - peek)
            if extra <= 0 { continue }
            if extra > peek * 2 { break }
            let slack = (0...last).map { widths[$0] - max(min(words[$0], 240 * unit), 88 * unit) }
            guard let roomy = slack.indices.max(by: { slack[$0] < slack[$1] }), slack[roomy] >= extra else { break }
            var result = widths
            result[roomy] -= extra
            return result
        }
        return widths
    }
}

/// Ячейки идут строками, после каждой строки — линия под ней.
private nonisolated struct TableGrid: Layout {
    let columns: Int
    let words: [CGFloat]
    let available: CGFloat
    let unit: CGFloat
    private static let gap: CGFloat = 20
    private static let inset: CGFloat = 12

    struct Plan {
        var widths: [CGFloat] = []
        var heights: [CGFloat] = []
    }

    func makeCache(subviews: Subviews) -> Plan { plan(subviews) }
    func updateCache(_ cache: inout Plan, subviews: Subviews) { cache = plan(subviews) }

    /// Отступ справа есть у каждой колонки, кроме последней.
    private func gap(_ column: Int) -> CGFloat { column < columns - 1 ? Self.gap : 0 }

    private func plan(_ subviews: Subviews) -> Plan {
        guard columns > 0 else { return Plan() }
        let stride = columns + 1, rows = subviews.count / stride
        let natural = (0..<columns).map { column in
            ((0..<rows).map { subviews[$0 * stride + column].sizeThatFits(.unspecified).width }.max() ?? 0).rounded(.up) + gap(column)
        }
        let widths = TableColumns.widths(natural: natural, words: words.indices.map { words[$0] + gap($0) }, available: available, unit: unit)
        let heights = (0..<rows).map { row in
            (0..<columns).map { column in
                subviews[row * stride + column].sizeThatFits(ProposedViewSize(width: widths[column] - gap(column), height: nil)).height
            }.max() ?? 0
        }
        return Plan(widths: widths, heights: heights)
    }

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan) -> CGSize {
        // Узкая таблица тоже во всю ширину: линии идут до края, как в карточках.
        CGSize(width: max(cache.widths.reduce(0, +), available), height: cache.heights.reduce(0) { $0 + $1 + Self.inset * 2 + 1 })
    }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout Plan) {
        var y = bounds.minY
        for (row, height) in cache.heights.enumerated() {
            var x = bounds.minX
            for (column, width) in cache.widths.enumerated() {
                subviews[row * (columns + 1) + column].place(
                    at: CGPoint(x: x, y: y + Self.inset), proposal: ProposedViewSize(width: width - gap(column), height: height)
                )
                x += width
            }
            y += height + Self.inset * 2
            subviews[row * (columns + 1) + columns].place(at: CGPoint(x: bounds.minX, y: y), proposal: ProposedViewSize(width: bounds.width, height: 1))
            y += 1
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
