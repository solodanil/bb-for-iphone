import SwiftUI

/// Поля формы плагина в карточке: ключи, строки, числа, переключатели и варианты.
struct FormFields: View {
    typealias Field = PendingInteraction.Form.Field

    let store: InteractionStore
    let input: InputForm
    @FocusState private var focus: String?
    /// Поле сверяется со значением и между отрисовками. `input` к этому времени устаревает, и последние набранные символы пропали бы.
    private var current: InputForm { store.input ?? input }

    var body: some View {
        if !input.form.fields.isEmpty {
            VStack(alignment: .leading, spacing: 18) { ForEach(input.form.fields) { field($0) } }
        }
    }

    private func field(_ field: Field) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            if case .flag = field.kind {
                Toggle(isOn: Binding { current.flag(field.name) } set: { store.set(.flag($0), for: field.name) }) { label(field) }.tint(BBColor.action)
            } else {
                label(field)
            }
            switch field.kind {
            case .flag: EmptyView()
            case .choice(let options): choices(options, field, isMultiple: false)
            case .choices(let options, _): choices(options, field, isMultiple: true)
            case .secret, .text, .number: line(field)
            }
            if let problem = input.problems[field.name] { Text(problem).font(.bb(.footnote)).foregroundStyle(BBColor.failed) }
        }
    }

    private func label(_ field: Field) -> some View {
        VStack(alignment: .leading, spacing: 2) {
            Group {
                if case .secret = field.kind { Text(field.title).font(.bbMono.weight(.medium)) } else { Text(field.title).font(.bb(.body, .medium)) }
            }
            .foregroundStyle(BBColor.text)
            if let note = field.note { Text(note).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary) }
        }
    }

    private func choices(_ options: [PendingInteraction.Option], _ field: Field, isMultiple: Bool) -> some View {
        VStack(spacing: 0) {
            ForEach(options) { option in
                if option != options.first { BBColor.line.frame(height: 1) }
                ChoiceRow(option: option, isSelected: input.picked(field.name).contains(option.value), isMultiple: isMultiple) { store.toggle(option.value, in: field) }
            }
        }
    }

    private func line(_ field: Field) -> some View {
        FormLine(field: field, text: Binding { current.text(field.name) } set: { store.set(.text($0), for: field.name) }, focus: $focus)
            .submitLabel(next(after: field) == nil ? .done : .next)
            .onSubmit { focus = next(after: field) }
    }

    private func next(after field: Field) -> String? {
        let lines = input.form.fields.filter {
            switch $0.kind {
            case .secret, .text, .number: true
            default: false
            }
        }
        guard let index = lines.firstIndex(of: field), index + 1 < lines.count else { return nil }
        return lines[index + 1].name
    }
}

/// Поле в одну строку. Ключ спрятан за точками, пока его не попросят показать.
private struct FormLine: View {
    let field: FormFields.Field
    @Binding var text: String
    let focus: FocusState<String?>.Binding
    @State private var isShown = false
    @Environment(\.scenePhase) private var phase

    var body: some View {
        HStack(spacing: 4) {
            Group {
                // На снимок экрана в переключателе приложений открытый ключ попасть не должен.
                if isSecret, !isShown || phase != .active { SecureField(placeholder, text: $text) } else { TextField(placeholder, text: $text) }
            }
            .font(isSecret ? .bbMono : .bb(.body))
            .foregroundStyle(BBColor.text)
            .focused(focus, equals: field.name)
            .keyboardType(keyboard)
            // Иначе iOS примет ключ за пароль и после отправки предложит сохранить его в «Пароли».
            .textContentType(isSecret ? .oneTimeCode : nil)
            .textInputAutocapitalization(isPlain ? .sentences : .never)
            .autocorrectionDisabled(!isPlain)
            .frame(maxWidth: .infinity, minHeight: 48)
            .accessibilityLabel(field.title)
            .accessibilityIdentifier("field-\(field.name)")
            if isSecret {
                Button(action: reveal) {
                    Icon(isShown ? "glyph-eye-off" : "glyph-eye", size: 20).foregroundStyle(BBColor.secondary).frame(width: 44, height: 48).contentShape(.rect)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(isShown ? "Скрыть" : "Показать") \(field.title)")
            }
        }
        .padding(.leading, 14)
        .padding(.trailing, isSecret ? 2 : 14)
        .background(BBColor.background, in: .rect(cornerRadius: 14, style: .continuous))
        .contentShape(.rect)
        .onTapGesture { focus.wrappedValue = field.name }
    }

    /// Поля разные, и при замене одного другим клавиатура бы закрылась.
    private func reveal() {
        let isFocused = focus.wrappedValue == field.name
        isShown.toggle()
        if isFocused { Task { focus.wrappedValue = field.name } }
    }

    private var isSecret: Bool { if case .secret = field.kind { true } else { false } }
    private var isPlain: Bool { if case .text(nil, _) = field.kind { true } else { false } }

    private var placeholder: String {
        if let placeholder = field.placeholder { return placeholder }
        return switch field.kind {
        case .secret: "Вставьте значение"
        case .text("date", _): "2027-01-31"
        case .text("date-time", _): "2027-01-31T18:00:00Z"
        case .text("uri", _): "https://"
        default: field.isRequired ? "" : "Необязательно"
        }
    }

    private var keyboard: UIKeyboardType {
        switch field.kind {
        case .number(let isWhole, let limits): (limits.min ?? -1) < 0 ? .numbersAndPunctuation : isWhole ? .numberPad : .decimalPad
        case .text("email", _): .emailAddress
        case .text("uri", _): .URL
        case .text("date", _), .text("date-time", _): .numbersAndPunctuation
        case .secret: .asciiCapable
        default: .default
        }
    }
}

/// Условие подключения: название, значение и пояснение.
struct FormRow: View {
    let row: PendingInteraction.Form.Row

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(row.label).font(.bb(.footnote)).foregroundStyle(BBColor.secondary)
            Text(row.value).font(row.isCode ? .bbMono : .bb(.body)).foregroundStyle(BBColor.text).textSelection(.enabled)
            if let detail = row.detail { Text(detail).font(.bb(.footnote)).foregroundStyle(BBColor.secondary) }
        }
        .accessibilityElement(children: .combine)
    }
}

/// Вариант ответа с отметкой: кружок для одного, галочка для нескольких.
struct ChoiceRow: View {
    @Environment(AppModel.self) private var model
    let option: PendingInteraction.Option
    let isSelected: Bool
    let isMultiple: Bool
    var isMarkdown = false
    let toggle: () -> Void

    var body: some View {
        if option.picture == nil, !hasLinks {
            Button(action: toggle) {
                row {
                    title
                    detail
                }
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(isSelected ? .isSelected : [])
        } else {
            // Внутри кнопки ссылки и картинки не нажимаются, поэтому строку выбирает жест: своё нажатие они забирают раньше него.
            row {
                Button(action: toggle) { title.frame(maxWidth: .infinity, alignment: .leading).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                detail
                if let picture = option.picture { PictureView(picture: picture, maxHeight: 260).id(picture.id).padding(.top, 8) }
            }
            .onTapGesture(perform: toggle)
        }
    }

    private func row(@ViewBuilder _ words: () -> some View) -> some View {
        HStack(alignment: .top, spacing: 12) {
            mark
            VStack(alignment: .leading, spacing: 2, content: words)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.vertical, 12)
        .contentShape(.rect)
    }

    private var title: some View { Text(option.label).font(.bb(.body, .medium)).foregroundStyle(BBColor.text) }

    @ViewBuilder private var detail: some View {
        if let detail = option.detail { QuestionText(text: detail, isMarkdown: isMarkdown).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary) }
    }

    private var hasLinks: Bool {
        guard isMarkdown, let detail = option.detail else { return false }
        return QuestionText.marked(detail, names: model.chatNames).runs.contains { $0.link != nil }
    }

    private var mark: some View {
        Group {
            if !isSelected {
                Circle().strokeBorder(BBColor.tertiary, lineWidth: 1.5)
            } else if isMultiple {
                Circle().fill(BBColor.text).overlay { Icon("glyph-check", size: 14).foregroundStyle(BBColor.background) }
            } else {
                Circle().strokeBorder(BBColor.text, lineWidth: 7)
            }
        }
        .frame(width: 22, height: 22)
    }
}
