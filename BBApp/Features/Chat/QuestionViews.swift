import QuickLook
import SwiftUI

/// Текст вопроса или пояснение. В Markdown нажимаются ссылки, как в ответах агента.
struct QuestionText: View {
    @Environment(AppModel.self) private var model
    let text: String
    let isMarkdown: Bool

    var body: some View {
        if isMarkdown { MentionText(content: Self.marked(text, names: model.chatNames)).tint(BBColor.text) } else { Text(text) }
    }

    static func marked(_ text: String, names: ChatNames) -> AttributedString { ChatMarkdown.inline(ChatLinks.markdown(text, names: names)).dressed }
}

/// Вопрос в карточке. Агенты часто пишут в него и предысторию, поэтому размер обычный, а полужирным только сам вопрос.
struct QuestionHeading: View {
    @Environment(AppModel.self) private var model
    let question: PendingInteraction.Question

    var body: some View {
        MentionText(content: content).tint(BBColor.text)
            .font(.bb(.body)).foregroundStyle(BBColor.text)
            .fixedSize(horizontal: false, vertical: true)
            .accessibilityAddTraits(.isHeader)
    }

    private var content: AttributedString {
        var content = question.isMarkdown ? QuestionText.marked(question.prompt, names: model.chatNames) : AttributedString(question.prompt)
        for range in QuestionEmphasis.ranges(in: String(content.characters)) {
            let start = content.index(content.startIndex, offsetByCharacters: range.lowerBound)
            let end = content.index(start, offsetByCharacters: range.count)
            // Код остаётся моноширинным: свой шрифт поверх разметки его бы заменил.
            for run in content[start..<end].runs where run.inlinePresentationIntent?.contains(.code) != true {
                content[run.range].swiftUI.font = .bb(.body, .semibold)
            }
        }
        return content
    }
}

/// Вводная к вопросу: две строки, остальное по нажатию.
struct QuestionContext: View {
    let text: String
    let isMarkdown: Bool
    @State private var isOpen = false
    @State private var shown: CGFloat = 0
    @State private var full: CGFloat = 0

    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            words
                .lineLimit(isOpen ? nil : 2)
                .fixedSize(horizontal: false, vertical: true)
                .textSelection(.enabled)
                .onGeometryChange(for: CGFloat.self, of: \.size.height) { shown = $0 }
                .background(alignment: .top) {
                    words.fixedSize(horizontal: false, vertical: true).hidden().accessibilityHidden(true)
                        .onGeometryChange(for: CGFloat.self, of: \.size.height) { full = $0 }
                }
            if !isOpen, full > shown + 1 {
                Button { withAnimation(.smooth(duration: 0.25)) { isOpen = true } } label: {
                    Text("Показать целиком").font(.bb(.subheadline, .medium)).foregroundStyle(BBColor.text).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var words: some View { QuestionText(text: text, isMarkdown: isMarkdown).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary) }
}

/// Свои слова к ответу: текстом или голосом.
struct AnswerField: View {
    @Environment(AppModel.self) private var model
    let key: String
    let placeholder: String
    @Binding var text: String

    var body: some View {
        Group {
            if let state = model.dictation.states[key] {
                DictationBar(state: state, levels: model.dictation.levels, finish: { model.dictation.finish(key, sends: $0) },
                             retry: { model.dictation.retry(key) }, discard: { model.dictation.discard(key) })
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    TextField(placeholder, text: $text, axis: .vertical).lineLimit(1...6).font(.bb(.body))
                        .padding(.vertical, 13)
                        .accessibilityIdentifier("decision-comment")
                    Button { Task { await model.dictation.start(key) } } label: { Icon("ui-mic").foregroundStyle(BBColor.text).frame(width: 30, height: 48).contentShape(.rect) }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Надиктовать")
                }
                .padding(.leading, 16)
                .padding(.trailing, 9)
                .background(BBColor.background, in: .rect(cornerRadius: 24, style: .continuous))
            }
        }
        .onChange(of: model.dictation.results[key], initial: true) {
            guard let result = model.dictation.take(key) else { return }
            text = [text.trimmingCharacters(in: .whitespacesAndNewlines), result.text].filter { !$0.isEmpty }.joined(separator: " ")
        }
        .onAppear { model.fieldAppeared(key) }
        .onDisappear { model.dictation.fieldDisappeared(key) }
    }
}

/// Картинки под текстом вопроса: одна во всю ширину, несколько в ряд.
struct QuestionPictures: View {
    let pictures: [PendingInteraction.Picture]

    var body: some View {
        if pictures.count == 1 {
            PictureView(picture: pictures[0], maxHeight: 360).id(pictures[0].id)
        } else if !pictures.isEmpty {
            ScrollView(.horizontal) {
                HStack(alignment: .top, spacing: 10) { ForEach(pictures) { PictureView(picture: $0, maxHeight: 260, isInRow: true) } }
            }
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            // Ряд доходит до краёв карточки, у неё такой же отступ.
            .contentMargins(.horizontal, 18, for: .scrollContent)
            .padding(.horizontal, -18)
        }
    }
}

/// Картинка вопроса или варианта. Нажатие открывает её на весь экран, а если она не загрузилась, загружает ещё раз.
struct PictureView: View {
    @Environment(AppModel.self) private var model
    @Environment(PictureGallery.self) private var gallery
    let picture: PendingInteraction.Picture
    let maxHeight: CGFloat
    var isInRow = false
    @State private var image: CGImage?

    private var phase: PictureGallery.Phase { gallery.phases[picture.id] ?? .loading }

    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            Button(action: tap) {
                content
                    .overlay { if gallery.opening == picture.id { WorkingMark().padding(12).background(BBColor.block, in: .circle) } }
                    .clipShape(shape)
                    .overlay { shape.strokeBorder(BBColor.line) }
                    .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(picture.title)
            .accessibilityValue(state)
            .accessibilityHint(problem == nil ? image == nil ? "" : "Открыть на весь экран" : "Загрузить ещё раз")
            .accessibilityAddTraits(.isImage)
            if let caption = picture.caption {
                // VoiceOver уже прочитал её вместе с картинкой.
                Text(caption).font(.bb(.footnote)).foregroundStyle(BBColor.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityHidden(true)
            }
        }
        .frame(width: isInRow ? max(size.width, 150) : nil, alignment: .leading)
        .growsAboveScreen()
        .task(id: phase) {
            guard case .ready(let url) = phase, image == nil else { return }
            let ready = await RemoteFiles.thumbnail(url, maxSide: 1200)
            guard !Task.isCancelled else { return }
            if let ready { image = ready } else { gallery.fail(picture) }
        }
    }

    @ViewBuilder private var content: some View {
        if let image {
            let drawing = Image(decorative: image, scale: 1).resizable().scaledToFit()
            if isInRow { drawing.frame(width: size.width, height: size.height) } else { drawing.frame(maxHeight: maxHeight) }
        } else {
            BBColor.background
                .frame(width: isInRow ? size.width : nil, height: isInRow ? size.height : 200)
                .overlay {
                    if let problem {
                        VStack(spacing: 6) {
                            Text(problem).font(.bb(.footnote)).foregroundStyle(BBColor.secondary)
                            Text("Повторить").font(.bb(.subheadline, .semibold)).foregroundStyle(BBColor.text)
                        }
                        .multilineTextAlignment(.center)
                        .padding(10)
                    } else {
                        WorkingMark()
                    }
                }
        }
    }

    /// Размер в ряду: высота общая, но слишком широкая картинка становится ниже.
    private var size: CGSize {
        guard let image, image.width > 0, image.height > 0 else { return CGSize(width: 180, height: maxHeight) }
        let scale = min(280 / CGFloat(image.width), maxHeight / CGFloat(image.height))
        return CGSize(width: CGFloat(image.width) * scale, height: CGFloat(image.height) * scale)
    }

    private var shape: RoundedRectangle { RoundedRectangle(cornerRadius: 14, style: .continuous) }
    private var problem: String? { if case .failed(let problem) = phase { problem } else { nil } }
    private var state: String { problem ?? (image == nil ? "Загружается" : "") }

    /// Пока картинка загружается, нажатие ничего не делает, но и варианту не достаётся.
    private func tap() {
        Task {
            switch phase {
            case .loading: break
            case .ready: await gallery.open(picture)
            case .failed: await gallery.load(picture, from: model.localCopy(of:))
            }
        }
    }
}

extension View {
    /// Загружает картинки карточки и показывает их в системном просмотре.
    func showsPictures(_ pictures: [PendingInteraction.Picture], in gallery: PictureGallery) -> some View { modifier(PicturePreview(pictures: pictures, gallery: gallery)) }
}

private struct PicturePreview: ViewModifier {
    @Environment(AppModel.self) private var model
    let pictures: [PendingInteraction.Picture]
    @Bindable var gallery: PictureGallery

    func body(content: Content) -> some View {
        content
            .environment(gallery)
            .task(id: pictures) { await gallery.show(pictures, from: model.localCopy(of:)) }
            .quickLookPreview($gallery.page, in: gallery.pages)
    }
}
