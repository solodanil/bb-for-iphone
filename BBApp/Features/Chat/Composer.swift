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
    var queue: [QueueRow] = []
    var isWorking = false
    var isSending = false
    var allowsFiles = true
    var allowsText = true
    /// Подсказка ответа: серым текстом в пустом поле, вставляется свайпом вправо.
    var suggestion: String?
    var takeSuggestion: () -> Bool = { false }
    /// Вместо нового сообщения в поле правят старое.
    var editing: MessageEdit?
    /// Чью модель выбирают удержанием «Отправить». Без неё удержания нет.
    var place: ModelStore.Place?
    let send: () -> Void
    var stop: () -> Void = {}
    var sendNow: (QueuedMessage) -> Void = { _ in }
    var delete: (QueuedMessage) -> Void = { _ in }
    var edit: (MessageEdit) -> Void = { _ in }
    var cancelEditing: () -> Void = {}

    @State private var picker: Picker?
    @State private var photos: [PhotosPickerItem] = []
    @State private var stage = AttachmentStage()
    @State private var tilesPosition = ScrollPosition(edge: .leading)
    /// Сетка фото прячет клавиатуру, потом её надо вернуть.
    @State private var returnsFocus = false
    /// Палец ушёл с «плюса»: если отпустить его мимо снимков, ряд закроется.
    @State private var hasLeftPlus = false
    /// Буфер спрашиваем при открытии меню, а не на каждую букву.
    @State private var pasteTitle: String?
    @Environment(\.isCovered) private var isCovered
    @State private var width: CGFloat = 0
    /// Поле уже раскрыто под текст.
    @State private var wasExpanded = false
    /// Насколько палец дотянул подсказку до вставки.
    @State private var pull: CGFloat = 0
    @State private var modelStage = ModelStage()
    /// Низ поля на экране: от него панель считает место.
    @State private var bottom: CGFloat = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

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
        .onChange(of: model.dictation.results[key]) { takeDictation() }
        .onAppear { model.fieldAppeared(key) }
        .onDisappear { model.dictation.fieldDisappeared(key) }
        // В том же поле начали или закончили правку.
        .onChange(of: key) { old, new in
            model.dictation.fieldDisappeared(old)
            model.fieldAppeared(new)
        }
    }

    private var field: some View {
        VStack(spacing: 0) {
            Group {
                ForEach(queue) { row in
                    queued(row)
                    BBColor.line.frame(height: 1).padding(.horizontal, 14)
                }
                if let editing {
                    banner(editing)
                    BBColor.line.frame(height: 1).padding(.horizontal, 14)
                }
                if !files.isEmpty { tiles }
            }
            .modifier(Receding(isOn: isChoosing))
            // Поле и кнопки остаются на одном месте в дереве: иначе при раскрытии пропала бы клавиатура, а кнопки мигали бы.
            ZStack(alignment: .bottom) {
                input.modifier(Receding(isOn: isChoosing))
                HStack(spacing: 0) {
                    plus.frame(width: ComposerFit.leading)
                    Spacer(minLength: 0)
                    actions.animation(nil, value: canSend).padding(.trailing, isExpanded ? 12 : hasCircle ? 9 : 14)
                        .modifier(Receding(isOn: isChoosing))
                }
                .frame(height: 52)
                // Микрофон проявляется на своём месте, а не догоняет растущую рамку.
                .geometryGroup()
            }
            .gesture(CaretDragGuard(isEditing: isFocused.wrappedValue && !text.isEmpty))
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { width = $0 }
        // Пока рамка растёт, новая строка выезжает из-под её края.
        .clipShape(.rect(cornerRadius: radius, style: .continuous))
        .contentShape(.rect(cornerRadius: radius))
        .onTapGesture { isFocused.wrappedValue = true }
        .bbGlass(in: .rect(cornerRadius: radius, style: .continuous), isInteractive: false)
        .animation(Self.growth, value: form)
        // Поверх обрезанного поля: меню и снимки выходят за его края.
        .overlayPreferenceValue(TileAnchors.self, alignment: .bottomLeading) { anchors in
            AttachmentStageView(stage: stage, anchors: anchors, actions: menu, limit: max(0, Self.maxPhotos - files.count), attach: take) {
                stage.close()
                picker = .photos
            }
        }
        .onAppear(perform: PhotoLibrary.shared.prepare)
        .onChange(of: text) { stage.close() }
        .onChange(of: isCovered) { stage.close() }
        .onChange(of: allowsFiles) { if !allowsFiles { stage.close() } }
        .onChange(of: stage.step) { old, _ in
            if old == .photos, returnsFocus {
                returnsFocus = false
                guard picker == nil else { return }
                // Клавиатура поднимает поле вместе со сценой, и снимки в полёте подбросило бы. Сначала пусть сядут.
                let wait = stage.inFlight.isEmpty ? 0 : 340
                Task {
                    try? await Task.sleep(for: .milliseconds(wait))
                    isFocused.wrappedValue = true
                }
            }
        }
        .sensoryFeedback(.impact(weight: .medium), trigger: stage.isOpen) { _, isOpen in isOpen }
        .sensoryFeedback(.selection, trigger: stage.aimed) { _, aimed in aimed != nil }
        .sensoryFeedback(.impact(weight: .light), trigger: stage.inFlight.count) { $1 > $0 }
        .onGeometryChange(for: CGFloat.self) { $0.frame(in: .global).maxY } action: { bottom = $0 }
        // Поверх обрезанного поля: панель выходит за его края.
        .overlay(alignment: .bottomTrailing) { modelPanel }
        .sensoryFeedback(.impact(weight: .medium), trigger: modelStage.isOpen) { _, isOpen in isOpen }
        .sensoryFeedback(.selection, trigger: modelStage.aimed) { _, aimed in aimed != nil }
        .onChange(of: text) { modelStage.close() }
        .onChange(of: isCovered) { modelStage.close() }
        .onChange(of: canChoose) { if !canChoose { modelStage.close() } }
        // К удержанию список моделей уже готов.
        .task(id: canChoose ? place : nil) { if canChoose, let place { await model.models.load(place) } }
        .onChange(of: needsExpansion, initial: true) { wasExpanded = needsExpansion }
        .photosPicker(isPresented: shows(.photos), selection: $photos, maxSelectionCount: Self.maxPhotos, matching: .images)
        .onChange(of: photos) { _, items in
            guard !items.isEmpty else { return }
            photos = []
            attach(items.map { item in
                PendingFile { try await AttachmentFiles.addImage(try await item.loadTransferable(type: Data.self) ?? Data(), id: $0) }
            })
        }
        .fileImporter(isPresented: shows(.files), allowedContentTypes: [.item], allowsMultipleSelection: true) { result in
            guard let urls = try? result.get() else { return }
            attach(urls.map { url in
                PendingFile(name: url.lastPathComponent, isImage: UTType(filenameExtension: url.pathExtension)?.conforms(to: .image) == true) {
                    try await AttachmentFiles.addFile(url, id: $0)
                }
            })
        }
        .fullScreenCover(isPresented: shows(.camera)) {
            CameraPicker { image in
                guard let image else { return }
                attach([Self.picture(image)])
            }
            .ignoresSafeArea()
        }
    }

    /// Своего предела у bb нет. Этот — чтобы не поставить в загрузку всю галерею.
    private static let maxPhotos = 50

    private struct DraftFile: Identifiable {
        let id: String
        var attachment: Attachment?
        var pending: PendingFile?
        var name: String { attachment?.name ?? pending?.name ?? "" }
    }

    private var attachments: [Attachment] { model.drafts.files[key] ?? [] }
    private var pending: [PendingFile] { model.drafts.pending[key] ?? [] }
    private var files: [DraftFile] { attachments.map { DraftFile(id: $0.id, attachment: $0) } + pending.map { DraftFile(id: $0.id, pending: $0) } }
    private var ghost: String? { text.isEmpty ? suggestion : nil }
    private var needsExpansion: Bool { ComposerFit.needsExpansion(ghost ?? text, width: width, wasExpanded: ghost == nil && wasExpanded) }
    private var isExpanded: Bool { !files.isEmpty || needsExpansion }
    private var radius: CGFloat { isExpanded ? 28 : 26 }
    /// Без последнего файла сообщение не уходит: ждём, пока он будет готов.
    private var canSend: Bool { pending.isEmpty && hasContent }
    private var hasContent: Bool { !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty || !files.isEmpty }

    /// Волна доходит до конца строки, и только потом подсказка становится текстом.
    private func insertSuggestion() {
        withAnimation(.easeOut(duration: 0.18)) { pull = 1 } completion: {
            pull = 0
            // Подсказка могла устареть, пока шла волна.
            _ = takeSuggestion()
        }
    }

    private var form: Form { Form(text: text, isExpanded: isExpanded, ghost: ghost, rows: queue.map(\.id) + files.map(\.id), editing: editing) }

    /// Всё, от чего зависит высота поля. Меняется вместе с ней в одном проходе, поэтому рамка, текст и кнопки едут одним движением.
    private struct Form: Equatable {
        let text: String
        let isExpanded: Bool
        let ghost: String?
        let rows: [String]
        let editing: MessageEdit?
    }

    // MARK: Модель

    private var canChoose: Bool { place != nil && editing == nil && canSend && !isSending }

    @ViewBuilder private var modelPanel: some View {
        if modelStage.isOpen, let place {
            // Касание мимо закрывает, как у системного меню.
            Color.clear
                .contentShape(.rect)
                .frame(width: 2400, height: 4000)
                .onTapGesture { modelStage.close() }
                .accessibilityHidden(true)
                .frame(width: 0, height: 0)
            ModelPanel(store: model.models, place: place, stage: modelStage, room: bottom - Self.panelGap - Self.topInset - 8)
                .offset(y: -Self.panelGap)
                .transition(reduceMotion ? .opacity : .scale(scale: 0.4, anchor: UnitPoint(x: 0.92, y: 1)).combined(with: .opacity))
        }
    }

    /// От низа поля до панели: ряд кнопок и просвет.
    private static let panelGap: CGFloat = 54

    private static var topInset: CGFloat {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first?.safeAreaInsets.top ?? 0
    }

    /// Нажать — отправить, удержать — выбрать модель.
    @ViewBuilder private var sendButton: some View {
        let title = isWorking ? "Отправить в очередь" : "Отправить"
        if canChoose {
            circleLabel("ui-up")
                .scaleEffect(modelStage.isOpen ? 1.08 : 1)
                .onTapGesture(perform: submit)
                .gesture(SendHold(began: modelStage.open, moved: modelStage.aim, ended: modelStage.release))
                .accessibilityElement()
                .accessibilityLabel(title)
                .accessibilityValue(modelName)
                .accessibilityAddTraits(.isButton)
                .accessibilityAction(.default, submit)
                .accessibilityAction(named: "Выбрать модель", modelStage.open)
        } else {
            circle("ui-up", title: title, action: send)
        }
    }

    private var modelName: String {
        guard let place, let now = model.models.execution(at: place) else { return "" }
        return model.models.catalog(at: place)?.model(now.model)?.name ?? now.model
    }

    private func submit() {
        modelStage.close()
        send()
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
                .background { PasteCatcher(isEnabled: allowsFiles) { attach($0) }.accessibilityHidden(true) }
                .animation(nil, value: form)
                .accessibilityIdentifier("composer")
                .background { CaretRoom().accessibilityHidden(true) }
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

    /// Нажать — меню, удержать — четыре последних снимка: палец тянется к нужному и отпускает.
    private var plus: some View {
        Icon("ui-plus")
            .rotationEffect(.degrees(isChoosing ? 45 : 0))
            .animation(.spring(duration: 0.34, bounce: 0.2), value: isChoosing)
            .foregroundStyle(allowsFiles ? BBColor.text : BBColor.tertiary)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .contentShape(.rect)
            .onTapGesture { if allowsFiles, !stage.isOpen { openMenu() } }
            .gesture(PlusHold(isEnabled: allowsFiles, began: openRecents, moved: aim, ended: release))
            .accessibilityElement()
            .accessibilityLabel(isChoosing ? "Закрыть" : "Прикрепить")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if stage.isOpen { stage.close() } else if allowsFiles { openMenu() } }
            .accessibilityAction(named: "Последние фото") { if allowsFiles { openRecents() } }
            .disabled(!allowsFiles)
    }

    private var isChoosing: Bool { stage.step == .recents }

    private var menu: [AttachmentMenu.Item] {
        var items = [AttachmentMenu.Item(title: "Фото", icon: "glyph-image", action: openPhotos)]
        if UIImagePickerController.isSourceTypeAvailable(.camera) { items.append(.init(title: "Камера", icon: "glyph-camera") { choose(.camera) }) }
        items.append(.init(title: "Файлы", icon: "glyph-file") { choose(.files) })
        if let pasteTitle {
            items.append(.init(title: pasteTitle, icon: "ui-copy") {
                stage.close()
                paste()
            })
        }
        return items
    }

    private func openMenu() {
        // Сами данные не трогаем: на них система спросила бы разрешение.
        let types = (UIPasteboard.general.types(forItemSet: nil) ?? []).compactMap { PastedFile.type(in: $0) }
        pasteTitle = types.isEmpty ? nil : types.allSatisfy { UTType($0)?.conforms(to: .image) == true } ? "Вставить картинку" : "Вставить файл"
        stage.show(.menu)
    }

    private func choose(_ kind: Picker) {
        stage.close()
        picker = kind
    }

    /// Без доступа к снимкам остаётся системная галерея.
    private func openPhotos() {
        Task {
            guard await PhotoLibrary.shared.open() else { return choose(.photos) }
            returnsFocus = isFocused.wrappedValue
            isFocused.wrappedValue = false
            stage.show(.photos, with: returnsFocus ? AttachmentStage.keyboard : nil)
        }
    }

    private func openRecents() {
        hasLeftPlus = false
        let library = PhotoLibrary.shared
        if PhotoLibrary.isUndecided {
            Task { if await library.open(), !library.recent.isEmpty { stage.fan(library.recent) } }
        } else if library.recent.isEmpty || files.count >= Self.maxPhotos {
            openMenu()
        } else {
            stage.fan(library.recent)
        }
    }

    private func aim(_ point: CGPoint) {
        guard isChoosing else { return }
        if !CGRect(x: 0, y: 0, width: ComposerFit.leading, height: StageLayout.bar).insetBy(dx: -8, dy: -8).contains(point) { hasLeftPlus = true }
        let row = stage.fliers.filter { if case .row = $0.spot { !$0.isFading } else { false } }
        // Низ кнопки совпадает с низом сцены.
        let index = StageLayout(width: width).aimed(at: CGPoint(x: point.x, y: point.y + StageLayout.height - StageLayout.bar), count: row.count)
        let id = index.map { row[$0].id }
        if stage.aimed != id { stage.aimed = id }
    }

    private func release(isCancelled: Bool) {
        guard isChoosing else { return }
        if !isCancelled, let flier = stage.fliers.first(where: { $0.id == stage.aimed }) { return take([flier]) }
        // Отпустили на «плюсе»: ряд остаётся, снимок можно выбрать касанием.
        if isCancelled || hasLeftPlus { stage.close() }
    }

    private func take(_ fliers: [AttachmentStage.Flier]) {
        for flier in fliers where !stage.fliers.contains(where: { $0.id == flier.id }) { stage.fliers.append(flier) }
        attach(fliers.map { flier in
            PendingFile(id: flier.id, preview: flier.image) { try await AttachmentFiles.addImage(try await PhotoLibrary.data(flier.asset), id: $0) }
        })
        stage.land(Set(fliers.map(\.id)))
    }

    private var tiles: some View {
        let inFlight = stage.inFlight
        return ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(files) { file in
                    LocalAttachmentTile(attachment: file.attachment, pending: file.pending)
                        .anchorPreference(key: TileAnchors.self, value: .bounds) { [file.id: $0] }
                        // Снимок ещё летит сюда поверх поля.
                        .opacity(inFlight.contains(file.id) ? 0 : 1)
                        .animation(nil, value: inFlight)
                        .overlay(alignment: .topTrailing) {
                            Button { remove(file) } label: {
                                Icon("ui-plus", size: 14).rotationEffect(.degrees(45))
                                    .foregroundStyle(BBColor.background)
                                    .frame(width: 22, height: 22)
                                    .background(BBColor.text, in: .circle)
                                    .padding(5)
                                    .contentShape(.rect)
                            }
                            .buttonStyle(.plain)
                            .opacity(inFlight.contains(file.id) ? 0 : 1)
                            .animation(.easeOut(duration: 0.15), value: inFlight)
                            .accessibilityLabel("Убрать \(file.name)")
                        }
                }
            }
            .padding(.horizontal, 12)
        }
        .scrollIndicators(.hidden)
        .scrollPosition($tilesPosition)
        .onChange(of: files.count) { old, new in if new > old { withAnimation(Self.growth) { tilesPosition.scrollTo(edge: .trailing) } } }
        .padding(.top, 12)
    }

    private func remove(_ file: DraftFile) {
        if let attachment = file.attachment { model.drafts.detach(attachment, from: key) } else { model.drafts.drop(file.id, from: key) }
    }

    private func shows(_ kind: Picker) -> Binding<Bool> {
        Binding { picker == kind } set: { if !$0, picker == kind { picker = nil } }
    }

    private func attach(_ files: [PendingFile]) { model.drafts.attach(files, to: key) }

    private static func picture(_ image: UIImage) -> PendingFile {
        PendingFile(preview: image) { try await AttachmentFiles.addImage(image.jpegData(compressionQuality: 0.95) ?? Data(), id: $0) }
    }

    private func paste() {
        attach(UIPasteboard.general.itemProviders.compactMap(PastedFile.pending))
    }

    // MARK: Кнопки

    private var showsMic: Bool { isExpanded || !canSend }
    private var hasCircle: Bool { hasContent || isWorking || isSending }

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
                    sendButton
                }
            } else if hasContent {
                circle("ui-up", title: "Вложение готовится", action: {}).opacity(0.35).disabled(true)
            } else if isWorking {
                circle("ui-stop", title: "Остановить", action: stop)
            }
        }
    }

    private func circle(_ icon: String, title: String, action: @escaping () -> Void) -> some View {
        Button(action: action) { circleLabel(icon) }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
    }

    private func circleLabel(_ icon: String) -> some View {
        Icon(icon, size: icon == "ui-up" ? 22 : 24)
            .foregroundStyle(BBColor.background)
            .frame(width: 34, height: 34)
            .background(BBColor.text, in: .circle)
            .contentShape(.circle)
    }

    private func queued(_ row: QueueRow) -> some View {
        let message = row.message
        let canEdit = message.edit != nil && editing == nil && row.isReady
        return HStack(spacing: 10) {
            Button { if let target = message.edit { edit(target) } } label: {
                HStack(spacing: 10) {
                    Icon("glyph-clock", size: 22).foregroundStyle(BBColor.secondary)
                    VStack(alignment: .leading, spacing: 1) {
                        Text(message.text).foregroundStyle(BBColor.text)
                        if let note = row.note { Text(note).font(.bb(.footnote)).foregroundStyle(BBColor.secondary) }
                    }
                    .lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .frame(minHeight: 56)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .allowsHitTesting(canEdit)
            .accessibilityHint(message.edit == nil ? "" : "Изменить")
            if !message.isSending, !row.isOffline {
                Button { sendNow(message) } label: {
                    Text("Сейчас").font(.bb(.subheadline, .semibold)).foregroundStyle(BBColor.text).frame(minHeight: 56).contentShape(.rect)
                }
                .buttonStyle(.plain)
                // Пока сообщение едет на сервер, кнопка уже на месте, но отправлять ещё нечего.
                .allowsHitTesting(row.isReady)
                .accessibilityHidden(!row.isReady)
            }
        }
        .font(.bb(.subheadline))
        .padding(.horizontal, 14)
        .frame(minHeight: 56)
        .contentShape(.rect)
        .contextMenu {
            if canEdit, let target = message.edit { Button { edit(target) } label: { Label("Изменить", image: "glyph-pencil") } }
            if !message.isSending, row.isReady { Button("Убрать из очереди", role: .destructive) { delete(message) } }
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
        if result.sends, pending.isEmpty { send() } else { isFocused.wrappedValue = true }
    }
}

/// Пока над полем выбирают снимок, само поле размыто. Касания ему не запрещаем: TextField в ответ прячет клавиатуру.
private struct Receding: ViewModifier {
    let isOn: Bool

    func body(content: Content) -> some View {
        content
            .blur(radius: isOn ? 9 : 0)
            .opacity(isOn ? 0.35 : 1)
            .animation(.smooth(duration: 0.25), value: isOn)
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
