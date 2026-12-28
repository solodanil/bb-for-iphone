import SwiftUI

/// Строка дома, которая вся ведёт в одно место.
struct HomeRow<Mark: View>: View {
    let title: String
    let note: String?
    let hint: String
    var padding: CGFloat = 11
    let action: () -> Void
    @ViewBuilder let mark: Mark

    var body: some View {
        Button(action: action) {
            HStack(alignment: .top, spacing: 14) {
                if Mark.self != EmptyView.self { mark.frame(width: 22, height: 22).accessibilityHidden(true) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.bb(.body, .medium)).foregroundStyle(BBColor.text).lineLimit(1)
                    if let note { Text(note).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).lineLimit(1) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
            }
            .padding(.vertical, padding)
            .padding(.horizontal, 24)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .accessibilityHint(hint)
    }
}

extension HomeRow where Mark == EmptyView {
    init(title: String, note: String?, hint: String, padding: CGFloat = 11, action: @escaping () -> Void) {
        self.init(title: title, note: note, hint: hint, padding: padding, action: action) { EmptyView() }
    }
}

/// Тред, который ждёт ответа. Строка раскрывает вопрос с вариантами, название открывает тред.
struct QuestionRow: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dynamicTypeSize) private var typeSize
    let thread: ThreadSummary
    let isExpanded: Bool
    let padding: CGFloat
    let toggle: () -> Void
    let open: () -> Void

    var body: some View {
        let interaction = model.homeQuestions.questions[thread.id]
        let reply = model.homeQuestions.replies[thread.id]
        let question = reply == nil ? interaction?.quickQuestion : nil
        HStack(alignment: .top, spacing: 14) {
            Group { if reply == nil { WaitingMark() } else { WorkingMark() } }.frame(width: 22, height: 22).accessibilityHidden(true)
            VStack(alignment: .leading, spacing: 2) {
                Button(action: open) {
                    Text(thread.title).font(.bb(.body, .medium)).foregroundStyle(BBColor.text).lineLimit(1)
                        .padding(.vertical, 6).contentShape(.rect).padding(.vertical, -6)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Открывает тред")
                if let reply {
                    note("Ответ: \(reply.option.label)", isWhole: false)
                } else {
                    Button(action: question == nil ? open : toggle) { note(interaction?.summary ?? "Ждёт вашего ответа", isWhole: isExpanded && question != nil) }
                        .buttonStyle(.plain)
                        .accessibilityHint(question == nil ? "Открывает тред" : isExpanded ? "Скрывает варианты ответа" : "Показывает варианты ответа")
                }
                if isExpanded, let interaction, let question { options(question, interaction).padding(.top, 10).transition(.opacity) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            if let reply, !reply.isSent {
                Button { withAnimation(.smooth(duration: 0.25)) { _ = model.homeQuestions.undo(thread.id) } } label: {
                    Text("Отменить").font(.bb(.subheadline, .medium)).foregroundStyle(BBColor.text)
                        .frame(minHeight: 44).contentShape(.rect)
                        // Кнопка выше двух строк текста, но сдвигать соседние строки не должна.
                        .padding(.top, -2).padding(.bottom, -6)
                }
                .buttonStyle(.plain)
                .accessibilityHint("Ответ ещё не ушёл")
                .transition(.opacity)
            }
        }
        .padding(.vertical, padding)
        .padding(.horizontal, 24)
        .contentShape(.rect)
        .onTapGesture { if question != nil { toggle() } else { open() } }
        .sensoryFeedback(.selection, trigger: reply?.option)
        .animation(.smooth(duration: 0.25), value: reply)
    }

    private func note(_ text: String, isWhole: Bool) -> some View {
        Text(text).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
            .lineLimit(isWhole ? nil : 1)
            .multilineTextAlignment(.leading)
            .fixedSize(horizontal: false, vertical: true)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
    }

    /// Короткие варианты стоят в ряд, длинные друг под другом: обрезанный вариант выбирать нельзя.
    @ViewBuilder private func options(_ question: PendingInteraction.Question, _ interaction: PendingInteraction) -> some View {
        let longest = question.options.map(\.label.count).max() ?? 0
        let fitsRow = !typeSize.isAccessibilitySize && (question.options.count == 2 && longest <= 14 || question.options.count == 3 && longest <= 8 || question.options.count == 1)
        let layout = fitsRow ? AnyLayout(HStackLayout(spacing: 8)) : AnyLayout(VStackLayout(spacing: 8))
        layout {
            ForEach(question.options) { option in
                Button { model.homeQuestions.answer(option, to: interaction) } label: {
                    Text(option.label).font(.bb(.subheadline, .medium)).foregroundStyle(BBColor.text)
                        .multilineTextAlignment(.center)
                        .padding(.horizontal, 14).padding(.vertical, 10)
                        .frame(maxWidth: .infinity, minHeight: 44)
                        .background(BBColor.bubble, in: .rect(cornerRadius: 22, style: .continuous))
                        .contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
    }
}

/// Фраза дня: чёрные слова нажимаются.
struct PhraseText: View {
    let phrase: TodayBrief.Phrase
    let tap: (String?) -> Void

    var body: some View {
        Text(line).font(.bb(.body)).foregroundStyle(BBColor.secondary).tint(BBColor.text)
            .fixedSize(horizontal: false, vertical: true)
            .environment(\.openURL, OpenURLAction { url in
                let index = Int(url.lastPathComponent) ?? -1
                tap(phrase.pieces.indices.contains(index) ? phrase.pieces[index].errand : nil)
                return .handled
            })
    }

    private var line: AttributedString {
        phrase.pieces.enumerated().reduce(into: AttributedString()) { line, item in
            var piece = AttributedString(item.element.text)
            if item.element.isLink {
                piece.link = URL(string: "phrase:/\(item.offset)")
                piece.foregroundColor = BBColor.text
                piece.font = .bb(.body, .medium)
            }
            line += piece
        }
    }
}

/// Держит вопросы ждущих тредов свежими, пока экран видно. Новый вопрос в том же треде
/// строку списка не меняет, поэтому перечитываем вслед за каждым обновлением списка.
struct FreshQuestions: ViewModifier {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isCovered) private var isCovered

    func body(content: Content) -> some View {
        content.onChange(of: isCovered || scenePhase == .background ? nil : model.listUpdatedAt, initial: true) { _, updated in
            if updated != nil { Task { await model.loadQuestions() } }
        }
    }
}
