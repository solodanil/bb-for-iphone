import SwiftUI

extension EnvironmentValues {
    /// Подложка плашки: в пузыре человека обычная серая слилась бы с ним.
    @Entry var mentionFill = BBColor.inlineCode
}

/// Строка текста, в которой упоминания стоят плашками: значок, название и серое слово после него.
/// Плашка — это сам текст со ссылкой, поэтому нажатие, перенос строк и VoiceOver работают как у обычной ссылки.
struct MentionText: View {
    @Environment(AppModel.self) private var model: AppModel?
    @Environment(\.mentionFill) private var fill
    /// Ширина рядом с основным текстом, растёт вместе с ним.
    @ScaledMetric(relativeTo: .body) private var point: CGFloat = 1
    let content: AttributedString
    /// Последние буквы дописываемого ответа, они проявляются.
    var tailCount = 0
    var tailOpacity = 1.0

    var body: some View {
        if tailCount > 0 || content.hasMentions {
            text.textRenderer(MentionRenderer(fill: fill, opacity: tailOpacity))
        } else {
            Text(content)
        }
    }

    private var text: Text {
        let tail = content.index(content.endIndex, offsetByCharacters: -min(tailCount, content.characters.count))
        var result: Text?, count = 0
        func add(_ piece: Text) { result = result.map { Text("\($0)\(piece)") } ?? piece }
        for (link, range) in content.runs[\.link] {
            if let link, let mention = Mention(link) {
                count += 1
                add(pill(mention, link, content[range], number: count, isTail: range.upperBound > tail))
            } else {
                // Хвост может начаться посреди куска.
                let middle = min(max(tail, range.lowerBound), range.upperBound)
                if range.lowerBound < middle { add(Text(AttributedString(content[range.lowerBound..<middle]))) }
                if middle < range.upperBound { add(Text(AttributedString(content[middle..<range.upperBound])).customAttribute(TailAttribute())) }
            }
        }
        return result ?? Text(content)
    }

    /// Место под значок и края держат неразрывные пробелы, растянутые кернингом: пустого места в тексте иначе не оставить.
    private func pill(_ mention: Mention, _ link: URL, _ title: AttributedSubstring, number: Int, isTail: Bool) -> Text {
        func space(_ width: CGFloat) -> AttributedString {
            var space = AttributedString("\u{A0}")
            space.swiftUI.kern = width * point
            return space
        }
        var name = AttributedString(Self.unbroken(String(title.characters)))
        if let run = title.runs.first { name.mergeAttributes(run.attributes) }
        name.swiftUI.underlineStyle = nil
        if let note = mention.note {
            var word = AttributedString("\u{A0}" + note)
            word.swiftUI.foregroundColor = BBColor.secondary
            name += word
        }
        name += space(2)
        name.link = link
        var lead = space(21)
        lead.link = link
        func mark(_ text: AttributedString, _ icon: MentionAttribute.Icon?) -> Text {
            let piece = Text(text).customAttribute(MentionAttribute(number: number, icon: icon))
            return isTail ? piece.customAttribute(TailAttribute()) : piece
        }
        return Text("\(mark(lead, icon(mention)))\(mark(name, nil))")
    }

    /// Пробелы неразрывные, а после дефиса и косой черты стоит склейка.
    private static func unbroken(_ title: String) -> String {
        title.reduce(into: "") { result, character in
            result.append(character == " " ? "\u{A0}" : character)
            if "-–—/…?!".contains(character) { result.append("\u{2060}") }
        }
    }

    private func icon(_ mention: Mention) -> MentionAttribute.Icon {
        switch mention {
        case .thread: return .glyph("glyph-message", BBColor.secondary)
        case .task(_, let status): return .status(status ?? .todo, ink: BBColor.text, faint: BBColor.tertiary)
        case .pull(_, let state):
            return switch state {
            case .open: .glyph("glyph-pull-open", .solo(light: 0x1F883D, dark: 0x4FC36B))
            case .merged: .glyph("glyph-pull-merged", .solo(light: 0x8250DF, dark: 0xB392F0))
            case .closed: .glyph("glyph-pull-closed", BBColor.failed)
            case .draft: .glyph("glyph-pull-draft", BBColor.secondary)
            case nil: .glyph("glyph-pull-open", BBColor.secondary)
            }
        case .project(let id):
            guard let model else { return .glyph("glyph-folder", BBColor.secondary) }
            switch ProjectPickerTree(projects: model.projects, folders: model.folders).art(of: id) {
            case .glyph(let name, let color): return .glyph(UIImage(named: "glyph-" + name) == nil ? "glyph-folder" : "glyph-" + name, BBColor.folder(color))
            case .logo(let key): return model.logos[key].map { .picture($0, ink: BBColor.text) } ?? .glyph("glyph-folder", BBColor.secondary)
            case .provider: return .glyph("glyph-folder", BBColor.secondary)
            case .dot(let color): return .dot(BBColor.folder(color))
            }
        }
    }
}

extension AttributedString {
    /// С плашками строкам нужно чуть больше воздуха, иначе подложки соседних строк слипаются.
    var hasMentions: Bool { runs[\.link].contains { link, _ in link.flatMap(Mention.init) != nil } }
}

nonisolated extension AttributedString {
    /// Куски для отдельных Text. Один слой не бывает выше 16384 пикселей: текст длиннее этого iOS не рисует вовсе, остаётся пустое место.
    /// Режем по переводам строк, сам перевод на стыке пропадает. Абзац длиннее `longest` делим по пробелу, но не внутри ссылки.
    func slices(of size: Int, longest: Int = .max) -> [AttributedString] {
        // Короткая строка занимает столько же места, сколько полная.
        let lineWeight = 25
        var slices: [AttributedString] = []
        var start = startIndex, weight = 0, previous: Character?
        for index in characters.indices {
            let character = characters[index], next = characters.index(after: index)
            weight += character.isNewline ? lineWeight : 1
            // Пустая строка остаётся в начале следующего куска: в конце её высота ненадёжна.
            let isLineEnd = character.isNewline && previous?.isNewline == false && weight >= size
            let isForced = character == " " && weight >= longest && runs[index].link == nil
            if isLineEnd || isForced, next < endIndex {
                slices.append(AttributedString(self[start..<index]))
                (start, weight) = (next, 0)
            }
            previous = character
        }
        return slices + [AttributedString(self[start...])]
    }
}

private nonisolated struct TailAttribute: TextAttribute {}

private nonisolated struct MentionAttribute: TextAttribute {
    enum Icon: Hashable, Sendable {
        case glyph(String, Color)
        /// Чернила нужны только знаку без своих цветов.
        case picture(UIImage, ink: Color)
        case dot(Color)
        /// Те же кольца, что у TaskStatusMark на странице задач.
        case status(TaskItem.Status, ink: Color, faint: Color)
    }

    /// Номер плашки в строке: куски с одним номером лежат на общей подложке.
    let number: Int
    /// Есть только у первого куска.
    let icon: Icon?
}

/// Рисует подложку и значок под буквами плашек и проявляет хвост ответа.
private nonisolated struct MentionRenderer: TextRenderer {
    let fill: Color
    var opacity: Double

    var animatableData: Double {
        get { opacity }
        set { opacity = newValue }
    }

    /// Подложка чуть выше строки.
    private static let bleed: CGFloat = 1.5
    var displayPadding: EdgeInsets { EdgeInsets(top: Self.bleed, leading: 0, bottom: Self.bleed, trailing: 0) }

    func draw(layout: Text.Layout, in context: inout GraphicsContext) {
        for line in layout {
            var boxes: [(number: Int, rect: CGRect, isTail: Bool)] = []
            for run in line {
                guard let mention = run[MentionAttribute.self] else { continue }
                let rect = run.typographicBounds.rect
                if let last = boxes.last, last.number == mention.number {
                    boxes[boxes.count - 1].rect = last.rect.union(rect)
                } else {
                    boxes.append((mention.number, rect, run[TailAttribute.self] != nil))
                }
            }
            for box in boxes {
                let rect = box.rect.insetBy(dx: 0, dy: -Self.bleed)
                ink(context, box.isTail).fill(Path(roundedRect: rect, cornerRadius: rect.height * 0.3, style: .continuous), with: .color(fill))
            }
            for run in line {
                let context = ink(context, run[TailAttribute.self] != nil)
                context.draw(run)
                if let icon = run[MentionAttribute.self]?.icon { draw(icon, in: run.typographicBounds.rect, context) }
            }
        }
    }

    private func ink(_ context: GraphicsContext, _ isTail: Bool) -> GraphicsContext {
        var ink = context
        if isTail { ink.opacity *= opacity }
        return ink
    }

    private func draw(_ icon: MentionAttribute.Icon, in box: CGRect, _ context: GraphicsContext) {
        let side = box.height * 0.74
        let rect = CGRect(x: box.minX + side * 0.4, y: box.midY - side / 2, width: side, height: side)
        switch icon {
        case .glyph(let name, let color):
            stencil(Image(name), color, in: rect, context)
        case .picture(let image, let ink) where image.isTemplate:
            stencil(Image(uiImage: image), ink, in: rect, context)
        case .picture(let image, _):
            var context = context
            context.clip(to: Path(roundedRect: rect, cornerRadius: side / 4, style: .continuous))
            context.draw(Image(uiImage: image), in: rect)
        case .status(let status, let ink, let faint): draw(status, ink: ink, faint: faint, in: rect.insetBy(dx: side * 0.03, dy: side * 0.03), context)
        case .dot(let color):
            context.fill(Path(ellipseIn: rect.insetBy(dx: side * 0.24, dy: side * 0.24)), with: .color(color))
        }
    }
}

private nonisolated extension MentionRenderer {
    /// Свой цвет шаблонной картинке в TextRenderer не задать, поэтому красим её поверх.
    func stencil(_ image: Image, _ color: Color, in rect: CGRect, _ context: GraphicsContext) {
        context.drawLayer { layer in
            layer.draw(image, in: rect)
            layer.blendMode = .sourceAtop
            layer.fill(Path(rect), with: .color(color))
        }
    }

    func draw(_ status: TaskItem.Status, ink: Color, faint: Color, in rect: CGRect, _ context: GraphicsContext) {
        let side = rect.width, width = side * 0.09, center = CGPoint(x: rect.midX, y: rect.midY)
        let ring = Path(ellipseIn: rect.insetBy(dx: width / 2, dy: width / 2))
        func at(_ x: CGFloat, _ y: CGFloat) -> CGPoint { CGPoint(x: rect.minX + x * side, y: rect.minY + y * side) }
        func pie(_ part: Double) {
            context.stroke(ring, with: .color(ink), lineWidth: width)
            var slice = Path()
            slice.move(to: center)
            slice.addArc(center: center, radius: side * 0.275, startAngle: .degrees(-90), endAngle: .degrees(360 * part - 90), clockwise: false)
            context.fill(slice, with: .color(ink))
        }
        func line(_ points: [CGPoint], _ color: Color) {
            var path = Path()
            path.addLines(points)
            context.stroke(path, with: .color(color), style: StrokeStyle(lineWidth: width * 1.15, lineCap: .round, lineJoin: .round))
        }
        switch status {
        case .backlog: context.stroke(ring, with: .color(faint), style: StrokeStyle(lineWidth: width, dash: [side * 0.13, side * 0.13]))
        case .todo: context.stroke(ring, with: .color(faint), lineWidth: width)
        case .inProgress: pie(0.5)
        case .inReview: pie(0.75)
        case .done:
            context.fill(Path(ellipseIn: rect), with: .color(ink))
            line([at(0.3, 0.52), at(0.44, 0.66), at(0.7, 0.36)], fill)
        case .canceled:
            context.stroke(ring, with: .color(faint), lineWidth: width)
            line([at(0.35, 0.35), at(0.65, 0.65)], faint)
            line([at(0.65, 0.35), at(0.35, 0.65)], faint)
        }
    }
}

extension View {
    /// Догружает названия PR, тредов и задач, упомянутых в тексте.
    func loadsMentions(in text: String) -> some View { modifier(MentionLoading(text: text)) }
}

private struct MentionLoading: ViewModifier {
    @Environment(AppModel.self) private var model
    let text: String

    func body(content: Content) -> some View {
        let found = ChatLinks.mentions(in: text)
        content.task(id: found) { model.loadMentions(found) }
    }
}
