import SwiftUI

struct DecisionsView: View {
    @Environment(AppModel.self) private var model
    /// Раскрыт один вопрос; сначала это самый свежий.
    @State private var opened: String?
    let open: (String) -> Void

    var body: some View {
        let list = model.pages.decisions
        PageScroll(isReady: list != nil, error: model.pages.errors[.decisions], reload: { _ in await model.pages.loadDecisions() }) {
            if let list {
                if list.open.isEmpty { Text("Все вопросы решены").font(.bb(.body)).foregroundStyle(BBColor.secondary) }
                let current = list.unfolded(opened)
                ForEach(list.open) { decision in
                    VStack(alignment: .leading, spacing: 8) {
                        Button { open(decision.threadId) } label: {
                            HStack(spacing: 4) {
                                Text("\(decision.threadTitle), \(Ru.ago(decision.createdAt))").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).lineLimit(1)
                                RowArrow()
                            }
                            .contentShape(.rect)
                        }
                        .buttonStyle(.plain)
                        .accessibilityHint("Открыть тред")
                        if decision.id == current {
                            DecisionCard(decision: decision)
                        } else {
                            Button { withAnimation(.smooth(duration: 0.25)) { opened = decision.id } } label: {
                                HStack(spacing: 10) {
                                    TwoLines(title: decision.questions[0].title, note: decision.hint)
                                    Icon("ui-down", size: 16).foregroundStyle(BBColor.tertiary)
                                }
                                .pageCard()
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                if !list.recent.isEmpty {
                    PageGroup(title: "Недавние") {
                        PageRows(items: list.recent) { decision in
                            Button { open(decision.threadId) } label: {
                                VStack(alignment: .leading, spacing: 10) {
                                    ForEach(Array(zip(decision.questions, decision.outcomes).enumerated()), id: \.offset) { TwoLines(title: $1.0.title, note: $1.1) }
                                }
                                .padding(.vertical, 11)
                                .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .pageHeader { PageTitle(text: "Решения") }
        .onChange(of: list?.open.map(\.id), initial: true) { opened = list?.unfolded(opened) }
        // Агент спросил или забрал вопрос, пока страница открыта.
        .onChange(of: model.waitingThreads.map(\.id)) { Task { await model.pages.loadDecisions() } }
    }
}

private struct DecisionCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.chatRoutes) private var routes
    @State private var gallery = PictureGallery()
    @State private var opener = ChatLinkOpener()
    let decision: Decision

    private var form: DecisionForm { model.pages.form(for: decision) }
    private var isSending: Bool { model.pages.sending.contains(decision.id) }

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            if let context = decision.context { QuestionText(text: context, isMarkdown: true).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).textSelection(.enabled) }
            ForEach(decision.questions) { question in
                if question != decision.questions.first { BBColor.line.frame(height: 1) }
                QuestionText(text: question.prompt, isMarkdown: question.isMarkdown).font(.bb(.title3, .semibold)).foregroundStyle(BBColor.text)
                    .fixedSize(horizontal: false, vertical: true)
                    .accessibilityAddTraits(.isHeader)
                QuestionPictures(pictures: question.pictures)
                VStack(spacing: 0) { PageRows(items: question.options) { option($0, question) } }
                CommentField(key: "decision-\(decision.id)-\(question.id)", text: comment(question))
            }
            MainButton(title: "Ответить", isBusy: isSending) { Task { await model.pages.answer(decision) } }.disabled(!form.canSend)
        }
        .pageCard()
        .disabled(isSending)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("decision")
        .showsPictures(decision.questions.flatMap(\.allPictures), in: gallery)
        // Те же ссылки, что в чате: тред и файл открываются в приложении, остальное в браузере.
        .environment(\.openURL, OpenURLAction { url in
            guard let link = ChatLink(url, thread: decision.threadId, environment: nil, server: model.server) else { return .discarded }
            opener.open(link, model, routes)
            return .handled
        })
        .opensChatLinks(opener)
    }

    private func option(_ option: PendingInteraction.Option, _ question: PendingInteraction.Question) -> some View {
        ChoiceRow(option: option, isSelected: form.choices[question.id] == option.value, isMultiple: false, isMarkdown: question.isMarkdown) {
            var next = form
            next.toggle(option.value, in: question.id)
            model.pages.forms[decision.id] = next
        }
    }

    private func comment(_ question: PendingInteraction.Question) -> Binding<String> {
        Binding { form.comments[question.id] ?? "" } set: { text in
            var next = form
            next.comments[question.id] = text
            model.pages.forms[decision.id] = next
        }
    }
}

/// Свои слова к ответу: текстом или голосом.
private struct CommentField: View {
    @Environment(AppModel.self) private var model
    let key: String
    @Binding var text: String

    var body: some View {
        Group {
            if let state = model.dictation.states[key] {
                DictationBar(state: state, levels: model.dictation.levels, finish: { model.dictation.finish(key, sends: $0) },
                             retry: { model.dictation.retry(key) }, discard: { model.dictation.discard(key) })
            } else {
                HStack(alignment: .bottom, spacing: 10) {
                    TextField("Свой ответ или уточнение", text: $text, axis: .vertical).lineLimit(1...6).font(.bb(.body))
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
    }
}
