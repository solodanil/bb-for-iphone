import PhotosUI
import SwiftUI
import UniformTypeIdentifiers

/// Поле ввода из макета: стеклянная капсула 52. С вложениями или длинным текстом раскрывается,
/// кнопки уходят вниз; во время диктовки на её месте волна и две круглые кнопки.
struct Composer: View {
    @Environment(AppModel.self) private var model
    /// Тред или новый тред: по нему хранятся черновик, вложения и запись.
    let key: String
    let placeholder: String
    @Binding var text: String
    var isFocused: FocusState<Bool>.Binding
    var queue: [QueuedMessage] = []
    var isWorking = false
    var isSending = false
    var allowsFiles = true
    var allowsText = true
    /// Подсказка ответа: серым текстом в пустом поле, вставляется свайпом вправо.
    var suggestion: String?
    var takeSuggestion: () -> Bool = { false }
    /// Вместо нового сообщения в поле правят старое.
    var editing: MessageEdit?
    let send: () -> Void
    var stop: () -> Void = {}
    var sendNow: (QueuedMessage) -> Void = { _ in }
    var delete: (QueuedMessage) -> Void = { _ in }
    var edit: (MessageEdit) -> Void = { _ in }
    var cancelEditing: () -> Void = {}

    @State private var picker: Picker?
    @State private var photos: [PhotosPickerItem] = []
    @State private var width: CGFloat = 0
    /// Поле уже раскрыто под текст.
    @State private var wasExpanded = false
    /// Насколько палец дотянул подсказку до вставки.
    @State private var pull: CGFloat = 0

    private enum Picker { case photos, files, camera }

    /// С ней меняется и сам текст, поэтому лента и кнопка проекта над полем едут вместе с ним.
    private static let growth = Animation.smooth(duration: 0.2)

    var body: some View {
        Group {
            if let state = model.dictation.states[key] {
                DictationBar(state: state, levels: model.dictation.levels, finish: { model.dictation.finish(key, sends: $0) },
                             retry: { model.dictation.retry(key) }, discard: { model.dictation.discard(key) })
            } else {
                field
            }
        }
        .padding(.horizontal, 20)
        .padding(.bottom, 6)
        .onChange(of: model.dictation.results[key], initial: true) { takeDictation() }
    }

    private var field: some View {
        VStack(spacing: 0) {
            ForEach(queue) { message in
                queued(message)
                BBColor.line.frame(height: 1).padding(.horizontal, 14)
            }
            if let editing {
                banner(editing)
                BBColor.line.frame(height: 1).padding(.horizontal, 14)
            }
            if !attachments.isEmpty { tiles }
            // Поле и кнопки остаются на одном месте в дереве: иначе при раскрытии пропала бы клавиатура, а кнопки мигали бы.
            ZStack(alignment: .bottom) {
                input
                HStack(spacing: 0) {
                    plus.frame(width: ComposerFit.leading)
                    Spacer(minLength: 0)
                    actions.animation(nil, value: canSend).padding(.trailing, isExpanded ? 12 : hasCircle ? 9 : 14)
                }
                .frame(height: 52)
                // Микрофон проявляется на своём месте, а не догоняет растущую рамку.
                .geometryGroup()
            }
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // Пока рамка растёт, новая строка выезжает из-под её края.
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .contentShape(.rect(cornerRadius: radius))
        .onTapGesture { isFocused.wrappedValue = true }
        .bbGlass(in: .rect(cornerRadius: radius, style: .continuous), isInteractive: false)
        .animation(Self.growth, value: form)
        .onChange(of: needsExpansion, initial: true) { wasExpanded = needsExpansion }
        .photosPicker(isPresented: shows(.photos), selection: $photos, maxSelectionCount: 10, matching: .images)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            attach(items.map { item in
                { try await AttachmentFiles.addImage(try await item.loadTransferable(type: Data.self) ?? Data()) }
            })
        }
        .fileImporter(isPresented: shows(.files), allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard let urls = try? result.get() else { return }
            attach(urls.map { url in { try await AttachmentFiles.addFile(url) } })
        }
        .fullScreenCover(isPresented: shows(.camera)) {
            CameraPicker { image in
                guard let image else { return }
                attach([{ try await AttachmentFiles.addImage(image.jpegData(compressionQuality: 0.95) ?? Data()) }])
            }
            .ignoresSafeArea()
        }
    }

    private var attachments: [Attachment] { model.draftAttachments[key] ?? [] }
    private var ghost: String? { text.isEmpty ? suggestion : nil }
    private var needsExpansion: Bool { ComposerFit.needsExpansion(ghost ?? text, width: width, wasExpanded: ghost == nil && wasExpanded) }
    private var isExpanded: Bool { !attachments.isEmpty || needsExpansion }
    private var radius: CGFloat { isExpanded ? 28 : 26 }
    private var canSend: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !attachments.isEmpty }

    /// Волна доходит до конца строки, и только потом подсказка становится текстом.
    private func insertSuggestion() {
        withAnimation(.easeOut(duration: 0.18)) { pull = 1 } completion: {
            pull = 0
            // Подсказка могла устареть, пока шла волна.
            _ = takeSuggestion()
        }
    }

    private var form: Form { Form(text: text, isExpanded: isExpanded, ghost: ghost, rows: queue.map(\.id) + attachments.map(\.id), editing: editing) }

    /// Всё, от чего зависит высота поля. Меняется вместе с ней в одном проходе, поэтому рамка, текст и кнопки едут одним движением.
    private struct Form: Equatable {
        let text: String
        let isExpanded: Bool
        let ghost: String?
        let rows: [String]
        let editing: MessageEdit?
    }

    // MARK: Текст

    private var inputInsets: EdgeInsets {
        if isExpanded { return EdgeInsets(top: 12, leading: ComposerFit.side, bottom: 53, trailing: ComposerFit.side) }
        let buttons: CGFloat = hasCircle ? showsMic ? 87 : ComposerFit.trailing : 48
        return EdgeInsets(top: 15, leading: ComposerFit.leading, bottom: 15, trailing: buttons)
    }

    /// До первой раскладки неизвестна.
    private var inputWidth: CGFloat? { width > 0 ? max(0, width - inputInsets.leading - inputInsets.trailing) : nil }

    private var input: some View {
        ZStack(alignment: .topLeading) {
            TextField(placeholder, text: $text.animation(Self.growth), prompt: Text(ghost == nil ? placeholder : "").foregroundStyle(BBColor.tertiary), axis: .vertical)
                .foregroundStyle(BBColor.text)
                .focused(isFocused)
                .disabled(!allowsText)
                .animation(nil, value: form)
                .accessibilityIdentifier("composer")
            // Подсказка стоит ровно там, где потом окажется текст, поэтому при вставке ничего не сдвигается.
            if let ghost {
                GhostText(text: ghost, progress: pull)
                    .animation(nil, value: form)
                    .id(ghost)
                    .allowsHitTesting(false)
                    .accessibilityLabel("Подсказка: \(ghost)")
                    .accessibilityHint("Вставить в поле")
                    .accessibilityAddTraits(.isButton)
                    .accessibilityAction(.default, insertSuggestion)
                    .accessibilityIdentifier("suggestion")
                    .transition(.asymmetric(insertion: .opacity, removal: .identity))
            }
        }
        .font(.bb(.body))
        .lineLimit(1...ComposerFit.maxLines)
        .frame(maxHeight: ComposerFit.maxHeight(ghost ?? (text.isEmpty ? placeholder : text), width: inputWidth), alignment: .topLeading)
        // Размер текста меняется сразу, а едет только его место. Промежуточная ширина переносила бы слова туда и обратно,
        // а промежуточная высота заставляла бы поле прокручиваться к курсору.
        .frame(width: inputWidth, alignment: .leading)
        .fixedSize(horizontal: false, vertical: true)
        .geometryGroup()
        .frame(maxWidth: .infinity, alignment: .topLeading)
        .padding(inputInsets)
        .contentShape(.rect)
        .gesture(SuggestionSwipe(isEnabled: ghost != nil, progress: $pull, accept: insertSuggestion))
        .sensoryFeedback(.impact(weight: .light), trigger: pull >= 1) { _, isReady in isReady }
    }

    // MARK: Вложения

    private var plus: some View {
        Menu {
            if UIImagePickerController.isSourceTypeAvailable(.camera) { Button { picker = .camera } label: { Label("Камера", image: "glyph-camera") } }
            Button { picker = .photos } label: { Label("Галерея", image: "glyph-image") }
            Button { picker = .files } label: { Label("Файлы", image: "glyph-file") }
            if UIPasteboard.general.hasImages { Button(action: paste) { Label("Вставить картинку", image: "ui-copy") } }
        } label: {
            Icon("ui-plus").foregroundStyle(allowsFiles ? BBColor.text : BBColor.tertiary).frame(maxWidth: .infinity, maxHeight: .infinity).contentShape(.rect)
        }
        .menuOrder(.fixed)
        .disabled(!allowsFiles)
        .accessibilityLabel("Прикрепить")
    }

    private var tiles: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(attachments) { attachment in
                    LocalAttachmentTile(attachment: attachment)
                        .overlay(alignment: .topTrailing) {
                            Button { model.detach(attachment, from: key) } label: {
                                Icon("ui-plus", size: 14).rotationEffect(.degrees(45))
                                    .foregroundStyle(BBColor.background)
                                    .frame(width: 22, height: 22)
                                    .background(BBColor.text, in: .circle)
                                    .padding(5)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .accessibilityLabel("Убрать \(attachment.name)")
                        }
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden)
        .padding(.top, 12)
    }

    private func shows(_ kind: Picker) -> Binding<Bool> {
        Binding { picker == kind } set: { if !$0, picker == kind { picker = nil } }
    }

    private func attach(_ steps: [() async throws -> Attachment]) { model.attach(to: key, steps) }

    private func paste() {
        let images = UIPasteboard.general.images ?? []
        attach(images.map { image in { try await AttachmentFiles.addImage(image.jpegData(compressionQuality: 0.95) ?? Data()) } })
    }

    // MARK: Кнопки

    private var showsMic: Bool { isExpanded || !canSend }
    private var hasCircle: Bool { canSend || isWorking || isSending }

    private var actions: some View {
        HStack(spacing: 10) {
            if showsMic {
                Button {
                    isFocused.wrappedValue = false
                    Task { await model.dictation.start(key) }
                } label: { Icon("ui-mic").foregroundStyle(allowsText ? BBColor.text : BBColor.tertiary).frame(height: 34).contentShape(.rect) }
                    .buttonStyle(.plain)
                    .disabled(!allowsText || isSending)
                    .accessibilityLabel("Надиктовать")
            }
            if isSending {
                WorkingMark().frame(width: 34, height: 34)
            } else if canSend {
                if let editing {
                    circle(editing.queuedId == nil ? "ui-up" : "glyph-check", title: editing.queuedId == nil ? "Отправить заново" : "Сохранить", action: send)
                } else {
                    circle("ui-up", title: isWorking ? "Отправить в очередь" : "Отправить", action: send)
                }
            } else if isWorking {
                circle("ui-stop", title: "Остановить", action: stop)
            }
        }
    }

    private func circle(_ icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Icon(icon, size: icon == "ui-up" ? 22 : 24)
                .foregroundStyle(BBColor.background)
                .frame(width: 34, height: 34)
                .background(BBColor.text, in: .circle)
                .contentShape(.circle)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }

    private func queued(_ message: QueuedMessage) -> some View {
        HStack(spacing: 10) {
            Button { if let target = message.edit { edit(target) } } label: {
                HStack(spacing: 10) {
                    Icon("glyph-clock", size: 22).foregroundStyle(BBColor.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(message.text).foregroundStyle(BBColor.text)
                        if let note = message.note() { Text(note).font(.bb(.footnote)).foregroundStyle(BBColor.secondary) }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 56)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .allowsHitTesting(message.edit != nil && editing == nil)
            .accessibilityHint(message.edit == nil ? "" : "Изменить")
            if !message.isSending {
                Button { sendNow(message) } label: {
                    Text("Сейчас").font(.bb(.subheadline, .semibold)).foregroundStyle(BBColor.text).frame(minHeight: 56).contentShape(.rect)
                }
                .buttonStyle(.plain)
            }
        }
        .font(.bb(.subheadline))
        .padding(.horizontal, 14)
        .frame(minHeight: 56)
        .contentShape(.rect)
        .contextMenu {
            if let target = message.edit, editing == nil { Button { edit(target) } label: { Label("Изменить", image: "glyph-pencil") } }
            if !message.isSending { Button("Убрать из очереди", role: .destructive) { delete(message) } }
        }
    }

    private func banner(_ editing: MessageEdit) -> some View {
        HStack(spacing: 10) {
            Icon("glyph-pencil", size: 22).foregroundStyle(BBColor.secondary)
            VStack(alignment: .leading, spacing: 1) {
                Text(editing.queuedId == nil ? "Изменить сообщение" : "Изменить в очереди").foregroundStyle(BBColor.text)
                if let note = Self.note(editing) { Text(note).font(.bb(.footnote)).foregroundStyle(BBColor.secondary).fixedSize(horizontal: false, vertical: true) }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            Button(action: cancelEditing) {
                Icon("ui-plus", size: 22).rotationEffect(.degrees(45)).foregroundStyle(BBColor.text).frame(width: 34, height: 44).contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(isSending)
            .accessibilityLabel("Не менять")
        }
        .font(.bb(.subheadline))
        .padding(.leading, 14)
        .padding(.trailing, 8)
        .padding(.vertical, 6)
        .frame(minHeight: 56)
    }

    private static func note(_ editing: MessageEdit) -> String? {
        if editing.queuedId == nil { return "Всё после него сотрётся, агент ответит заново" }
        return editing.hasFiles ? "Вложения останутся" : nil
    }

    /// Надиктованное дописывается к тому, что уже набрано.
    private func takeDictation() {
        guard let result = model.dictation.take(key) else { return }
        text = [text.trimmingCharacters(in: .whitespacesAndNewlines), result.text].filter { !$0.isEmpty }.joined(separator: " ")
        if result.sends { send() } else { isFocused.wrappedValue = true }
    }
}

/// Серая подсказка, которая темнеет слева направо вслед за пальцем.
/// Это тоже поле ввода: у Text другая высота строки, и на вставке длинный текст подпрыгивал бы.
private struct GhostText: View {
    let text: String
    let progress: CGFloat

    private static let edge: CGFloat = 60

    var body: some View {
        line(BBColor.tertiary)
            .overlay(alignment: .topLeading) {
                line(BBColor.text)
                    .mask {
                        GeometryReader { geometry in
                            let width = geometry.size.width + Self.edge
                            HStack(spacing: 0) {
                                Color.black
                                LinearGradient(colors: [.black, .clear], startPoint: .leading, endPoint: .trailing).frame(width: Self.edge)
                            }
                            .frame(width: width)
                            .offset(x: (progress - 1) * width)
                        }
                    }
            }
            .accessibilityElement(children: .ignore)
    }

    private func line(_ color: Color) -> some View {
        TextField("", text: .constant(text), axis: .vertical).foregroundStyle(color)
    }
}

/// Волна с двумя кнопками: остановить, чтобы поправить текст, или отправить сразу.
struct DictationBar: View {
    let state: Dictation.State
    let levels: [CGFloat]
    let finish: (_ sends: Bool) -> Void
    let retry: () -> Void
    let discard: () -> Void

    var body: some View {
        HStack(spacing: 8) {
            HStack(spacing: 12) { content }
                .padding(.horizontal, 18)
                .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
                .bbGlass(in: .capsule)
            switch state {
            case .recording:
                circle("ui-stop", title: "Остановить запись", isMain: false) { finish(false) }
                circle("ui-up", title: "Отправить надиктованное", isMain: true) { finish(true) }
            case .transcribing:
                EmptyView()
            case .failed:
                Button(action: discard) {
                    Icon("ui-plus", size: 26).rotationEffect(.degrees(45)).foregroundStyle(BBColor.text).frame(width: 52, height: 52).contentShape(.circle).bbGlass(in: .circle)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("Удалить запись")
                circle("ui-retry", title: "Распознать ещё раз", isMain: true, action: retry)
            }
        }
        .font(.bb(.body))
        .foregroundStyle(BBColor.text)
    }

    @ViewBuilder private var content: some View {
        switch state {
        case .recording(let since):
            Text(timerInterval: since...Date.distantFuture, countsDown: false).font(.bb(.body, .medium)).monospacedDigit().fixedSize()
            HStack(spacing: 2.9) {
                ForEach(0..<Dictation.barCount, id: \.self) { index in
                    let level = index + levels.count >= Dictation.barCount ? levels[index + levels.count - Dictation.barCount] : 0
                    Capsule().frame(width: 2.5, height: 4 + 22 * level)
                }
            }
            .frame(height: 26)
            .animation(.linear(duration: 0.08), value: levels)
            .accessibilityHidden(true)
        case .transcribing:
            WorkingMark()
            Text("Распознаю").foregroundStyle(BBColor.secondary)
        case .failed(let reason):
            Text(reason).lineLimit(2).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
        }
    }

    private func circle(_ icon: String, title: String, isMain: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            let mark = Icon(icon, size: 26).foregroundStyle(isMain ? BBColor.background : BBColor.text).frame(width: 52, height: 52).contentShape(.circle)
            if isMain { mark.background(BBColor.text, in: .circle) } else { mark.bbGlass(in: .circle) }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
    }
}

/// Системная камера: своей для одного снимка не нужно.
private struct CameraPicker: UIViewControllerRepresentable {
    let done: (UIImage?) -> Void
    @Environment(\.dismiss) private var dismiss

    func makeUIViewController(context: Context) -> UIImagePickerController {
        let picker = UIImagePickerController()
        picker.sourceType = .camera
        picker.delegate = context.coordinator
        return picker
    }

    func updateUIViewController(_ controller: UIImagePickerController, context: Context) {}

    func makeCoordinator() -> Coordinator {
        Coordinator { image in
            done(image)
            dismiss()
        }
    }

    final class Coordinator: NSObject, UIImagePickerControllerDelegate, UINavigationControllerDelegate {
        let done: (UIImage?) -> Void
        init(done: @escaping (UIImage?) -> Void) { self.done = done }
        func imagePickerController(_ picker: UIImagePickerController, didFinishPickingMediaWithInfo info: [UIImagePickerController.InfoKey: Any]) { done(info[.originalImage] as? UIImage) }
        func imagePickerControllerDidCancel(_ picker: UIImagePickerController) { done(nil) }
    }
}
