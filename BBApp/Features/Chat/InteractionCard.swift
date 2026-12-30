import SwiftUI

/// Карточка в конце ленты: вопрос агента, запрос разрешения, план или форма плагина.
struct InteractionCard: View {
    @Environment(AppModel.self) private var model
    let store: InteractionStore
    let interaction: PendingInteraction
    /// «Доработать» и «Свой ответ» поднимают клавиатуру: пояснение пишется в общем поле.
    let write: () -> Void
    @State private var gallery = PictureGallery()

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            switch interaction.content {
            case .questions(let context, _):
                if let form = store.form { questions(form, context: context) }
            case .approval(let approval): self.approval(approval)
            case .plan(let plan): self.plan(plan)
            case .form(let form):
                if let input = store.input { self.form(form, input) }
            case .unsupported(let title):
                heading(title)
                Text("Эту форму рисует плагин, в приложении её пока нет. Ответить можно в веб-версии.").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                VStack(spacing: 8) {
                    if let page { button("Открыть в браузере", .main) { visit(page) } }
                    button("Закрыть без ответа", .second) { await store.cancel() }
                }
            }
            if let error = store.error { Text(error).font(.bb(.subheadline)).foregroundStyle(BBColor.failed) }
        }
        .padding(18)
        .frame(maxWidth: .infinity, alignment: .leading)
        .background(BBColor.block, in: .rect(cornerRadius: 26, style: .continuous))
        .disabled(store.isSending)
        .opacity(store.isSending ? 0.6 : 1)
        .animation(.smooth(duration: 0.2), value: store.isSending)
        .accessibilityElement(children: .contain)
        .accessibilityIdentifier("interaction")
        .showsPictures(pictures, in: gallery)
    }

    // MARK: Вопрос

    /// Картинки всех вопросов карточки: листаются они вместе.
    private var pictures: [PendingInteraction.Picture] {
        if case .questions(_, let questions) = interaction.content { questions.flatMap(\.allPictures) } else { [] }
    }

    @ViewBuilder private func questions(_ form: QuestionForm, context: String?) -> some View {
        let question = form.question
        if form.index == 0, let context { QuestionText(text: context, isMarkdown: question.isMarkdown).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).textSelection(.enabled) }
        QuestionText(text: question.prompt, isMarkdown: question.isMarkdown).font(.bb(.title3, .semibold)).foregroundStyle(BBColor.text).accessibilityAddTraits(.isHeader)
        QuestionPictures(pictures: question.pictures).id("\(question.id)-pictures")
        if !question.options.isEmpty {
            VStack(spacing: 0) {
                ForEach(question.options) { option in
                    if option != question.options.first { BBColor.line.frame(height: 1) }
                    ChoiceRow(option: option, isSelected: form.selected.contains(option.value), isMultiple: question.isMultiple, isMarkdown: question.isMarkdown) { store.toggle(option.value) }
                }
            }
            .id(question.id)
        }
        if let own = form.answers[question.id]?.text { Text("Свой ответ: \(own)").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary) }
        HStack(spacing: 8) {
            if form.index > 0 { button("Назад", .second) { store.back() } }
            if question.options.isEmpty, !form.canContinue {
                button("Написать ответ", .main) { write() }
            } else {
                button(form.isLast ? "Ответить" : "Дальше", .main) { await store.advance() }.disabled(!form.canContinue).opacity(form.canContinue ? 1 : 0.35)
            }
        }
        if form.questions.count > 1 {
            Text("Вопрос \(form.index + 1) из \(form.questions.count)").font(.bb(.subheadline)).foregroundStyle(BBColor.tertiary).frame(maxWidth: .infinity)
        }
    }

    // MARK: Разрешение и план

    @ViewBuilder private func approval(_ approval: PendingInteraction.Approval) -> some View {
        heading(approval.title)
        if let command = approval.command {
            // Длинную команду видно целиком: разрешать можно только то, что прочитал.
            Text(command).font(.bbMono).lineSpacing(3).foregroundStyle(BBColor.text)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BBColor.background, in: .rect(cornerRadius: 14, style: .continuous))
        }
        if !approval.details.isEmpty {
            Text(approval.details.joined(separator: "\n")).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).textSelection(.enabled)
        }
        VStack(spacing: 8) {
            let allowed = [PendingInteraction.Approval.Decision.once, .session, .always].filter(approval.decisions.contains)
            ForEach(allowed, id: \.self) { decision in
                button(Self.title(of: decision), decision == allowed.first ? .main : .second) { await store.decide(decision) }
            }
            if approval.decisions.contains(.deny) { button("Отклонить", .deny) { await store.decide(.deny) } }
        }
    }

    @ViewBuilder private func plan(_ plan: PendingInteraction.Plan) -> some View {
        heading(plan.title)
        StreamingMarkdownText(text: plan.text, look: .plain).foregroundStyle(BBColor.text).textSelection(.enabled)
        HStack(spacing: 8) {
            if plan.approval.decisions.contains(.deny) { button("Доработать", .second) { write() } }
            if let decision = plan.approval.decisions.first(where: { $0 != .deny }) { button("Начинай", .main) { await store.decide(decision) } }
        }
    }

    private static func title(of decision: PendingInteraction.Approval.Decision) -> String {
        switch decision {
        case .once: "Разрешить один раз"
        case .session: "Разрешить до конца сессии"
        case .always: "Разрешать всегда"
        case .deny: "Отклонить"
        }
    }

    // MARK: Форма плагина

    @ViewBuilder private func form(_ form: PendingInteraction.Form, _ input: InputForm) -> some View {
        heading(form.title)
        if let text = form.text { Text(text).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).textSelection(.enabled) }
        if !form.rows.isEmpty {
            VStack(alignment: .leading, spacing: 10) { ForEach(Array(form.rows.enumerated()), id: \.offset) { FormRow(row: $1) } }
        }
        if let link = form.link { Text(link.absoluteString).font(.bbMono).foregroundStyle(BBColor.secondary).textSelection(.enabled) }
        ForEach(form.warnings, id: \.self) { Text($0).font(.bb(.subheadline)).foregroundStyle(BBColor.failed) }
        FormFields(store: store, input: input)
        if let file = form.file {
            Text("Запишется сразу в файл, минуя чат: \(Text(file).font(.bbMono))").font(.bb(.footnote)).foregroundStyle(BBColor.secondary).textSelection(.enabled)
        }
        VStack(spacing: 8) {
            button(form.submit, .main) {
                if let link = form.link { visit(link) }
                await store.submit()
            }
            .disabled(!input.isReady).opacity(input.isReady ? 1 : 0.35)
            button("Отклонить", .deny) { await store.cancel() }
        }
    }

    /// Мимо ссылок чата: те открыли бы свой тред в самом приложении.
    private func visit(_ page: URL) { UIApplication.shared.open(page, options: [:], completionHandler: nil) }

    /// Этот же тред в веб-версии.
    private var page: URL? {
        guard let thread = model.openThread, thread.id == interaction.threadId, let project = thread.projectId else { return nil }
        return model.server?.appending(path: "projects/\(project)/threads/\(thread.id)")
    }

    private func heading(_ text: String) -> some View {
        Text(text).font(.bb(.title3, .semibold)).foregroundStyle(BBColor.text).accessibilityAddTraits(.isHeader)
    }

    private enum Look { case main, second, deny }

    private func button(_ title: String, _ look: Look, action: @escaping () async -> Void) -> some View {
        Button { Task { await action() } } label: {
            Text(title).font(.bb(.body, .semibold))
                .foregroundStyle(look == .main ? BBColor.background : look == .deny ? BBColor.failed : BBColor.text)
                .frame(maxWidth: .infinity, minHeight: look == .deny ? 36 : 48)
                .background(look == .main ? BBColor.text : look == .second ? BBColor.bubble : .clear, in: .capsule)
                .contentShape(.capsule)
        }
        .buttonStyle(.plain)
    }
}
