import SwiftUI

/// Экран без открытого треда: день, те, кто ждёт ответа, и проекты над полем. Он же становится новым тредом, когда начинают писать.
struct HomeView: View {
    /// Что над рядом проектов.
    private enum Mode: Hashable { case day, errands, project(String) }

    /// Когда перечитать день: дом снова на виду или наступило завтра.
    private struct Visit: Hashable {
        let day: String
        let isVisible: Bool
    }

    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var scenePhase
    @Environment(\.isCovered) private var isCovered
    @Environment(\.openURL) private var openURL
    @State private var text = ""
    @State private var shelf = ProjectShelf(projects: [])
    @State private var showsAll = false
    @State private var expanded: String?
    @State private var isPicking = false
    /// После экрана проектов вернёмся к сообщению.
    @State private var isChoosing = false
    /// Клавиатура ещё только поднимается.
    @State private var isStarting = false
    @FocusState private var isFocused: Bool
    /// Кнопка «Новый тред» сразу поднимает клавиатуру.
    @Binding var wantsKeyboard: Bool
    let showList: () -> Void
    let search: () -> Void
    let open: (ThreadSummary) -> Void
    let openToday: () -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                GlassIconButton(title: "Треды", icon: "ui-menu", action: showList)
                Spacer()
                GlassIconButton(title: "Поиск", icon: "ui-search", action: search)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            TimelineView(.everyMinute) { context in
                ScrollView {
                    content(context.date)
                        .frame(maxWidth: .infinity, alignment: .leading)
                        .padding(.bottom, 20)
                }
                .scrollBounceBehavior(.basedOnSize)
                .scrollEdgeEffectHidden(true, for: .bottom)
                .scrollDismissesKeyboard(.interactively)
                .task(id: Visit(day: Ru.key(context.date), isVisible: isVisible)) {
                    guard isVisible else { return }
                    arrange()
                    await model.pages.loadBrief(.day)
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth(duration: 0.25), value: mode)
        .contentShape(.rect)
        .onTapGesture {
            isFocused = false
            if isEmpty { model.newThreadProject.reset() }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(spacing: 8) {
                ProjectStrip(shelf: shelf, selected: project, showsMarks: isIdle, answered: settled, pick: pick, showAll: showProjects)
                Composer(key: AppModel.newThreadDraft, placeholder: isWriting ? "Что делаем?" : "Новый тред", text: $text, isFocused: $isFocused, isSending: model.isCreating,
                         place: .project(model.newThreadProject.selected), send: send)
            }
            // Обычное затухание рассчитано на одно поле: под рядом проектов просвечивали бы строки.
            .background {
                VStack(spacing: 0) {
                    LinearGradient(colors: [BBColor.background.opacity(0), BBColor.background], startPoint: .top, endPoint: .bottom).frame(height: 24)
                    BBColor.background
                }
                .padding(.top, -20)
                .ignoresSafeArea()
                .allowsHitTesting(false)
            }
        }
        .background(BBColor.background)
        .onAppear {
            text = model.draft(for: AppModel.newThreadDraft)
            arrange()
            focusIfAsked()
        }
        .onChange(of: wantsKeyboard) { focusIfAsked() }
        .onChange(of: isFocused) { if isFocused { isStarting = false } }
        .onChange(of: text) {
            model.setDraft(text, for: AppModel.newThreadDraft)
            model.errandsChanged(in: text)
            // Во время отправки проект подбирает сама отправка.
            if !model.isCreating { model.newThreadProject.textChanged(text) }
        }
        .onChange(of: model.drafts.revision) { text = model.draft(for: AppModel.newThreadDraft) }
        .onChange(of: isDictating) { if isDictating { model.newThreadProject.prepare() } }
        // Список ещё ехал, когда дом открыли: заполняем ряд, как только стало чем.
        .onChange(of: [model.threads.count, model.projects.count]) { if shelf.projects.isEmpty { arrange() } }
        .navigationDestination(isPresented: $isPicking) {
            ProjectsView { isChoosing = true }
                // Клавиатуру поднимаем, когда экран уже уехал: во время перехода поле остаётся под ней.
                .onDisappear {
                    if isChoosing { write() }
                    isChoosing = false
                }
        }
        .modifier(FreshQuestions())
        .task(id: project) { if project != nil { await model.pages.loadBoard() } }
    }

    // MARK: Состояние

    private var isVisible: Bool { !isCovered && scenePhase != .background }
    private var isDictating: Bool { model.dictation.states[AppModel.newThreadDraft] != nil }
    private var hasFiles: Bool { model.drafts.hasFiles(in: AppModel.newThreadDraft) }

    /// Диктовка и экран проектов прячут клавиатуру, но сообщение всё ещё пишется.
    private var isWriting: Bool { isFocused || isStarting || isChoosing || isDictating || model.isCreating || hasFiles }
    private var isEmpty: Bool { !hasFiles && !isDictating && !model.isCreating && text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }
    private var isIdle: Bool { !isWriting && isEmpty }

    private var project: String? {
        let selected = model.newThreadProject.selected
        return isIdle || selected == ProjectChoice.personal ? nil : selected
    }

    private var mode: Mode { project.map(Mode.project) ?? (isWriting ? .errands : .day) }

    /// Там уже ответили: ждать человека некому, даже если ответ ещё в пути.
    private var settled: Set<String> { model.homeQuestions.answered.union(model.homeQuestions.replies.keys) }

    // MARK: Содержимое

    @ViewBuilder private func content(_ now: Date) -> some View {
        let brief = model.pages.brief(at: now)
        Group {
            switch mode {
            case .day: day(brief, now)
            case .errands: errands(brief, now)
            case .project(let id): project(id, now)
            }
        }
        .transition(.opacity)
    }

    @ViewBuilder private func day(_ brief: TodayBrief?, _ now: Date) -> some View {
        let questions = model.homeQuestions!
        let isLoading = brief == nil && model.pages.errors[.today(.day)] == nil
        let rows = HomeRows(threads: model.threads, answered: questions.answered, replying: Set(questions.replies.keys), brief: brief, isLoading: isLoading, showsAll: showsAll, now: now)
        VStack(alignment: .leading, spacing: 0) {
            if let phrase = rows.phrase {
                PhraseText(phrase: phrase) { errand in
                    if let errand = brief?.errands.first(where: { $0.id == errand }) { take(errand) } else { openToday() }
                }
                .padding(.horizontal, 24)
                .padding(.top, 20)
                .padding(.bottom, 2)
            }
            VStack(alignment: .leading, spacing: 0) {
                ForEach(rows.waiting) { question($0, padding: 11) }
                if rows.hidden > 0 {
                    Button { withAnimation(.smooth(duration: 0.3)) { showsAll = true } } label: {
                        HStack(spacing: 6) {
                            Text(rows.more).font(.bb(.subheadline))
                            Icon("ui-right", size: 16)
                        }
                        .foregroundStyle(BBColor.secondary)
                        .padding(.leading, 60)
                        .frame(maxWidth: .infinity, minHeight: 44, alignment: .leading)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityHint("Показывает остальные")
                }
                ForEach(Array(rows.meetings.enumerated()), id: \.offset) { _, meeting in
                    HomeRow(title: meeting.title, note: meeting.summary, hint: meeting.link == nil ? "Открывает «Сегодня»" : "Открывает звонок") {
                        if let link = meeting.link { openURL(link) } else { openToday() }
                    } mark: { Icon("glyph-clock", size: 20).foregroundStyle(BBColor.secondary) }
                }
                ForEach(rows.threads) { running($0, padding: 11, now) }
            }
            .padding(.top, 16)
        }
    }

    @ViewBuilder private func errands(_ brief: TodayBrief?, _ now: Date) -> some View {
        let errands = model.errands.open(brief?.errands ?? [], field: text, day: Ru.key(now))
        if !errands.isEmpty {
            VStack(alignment: .leading, spacing: 0) {
                Text("Можно поручить").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                    .padding(.horizontal, 24)
                    .padding(.bottom, 2)
                    .accessibilityAddTraits(.isHeader)
                ForEach(errands) { errand in
                    HomeRow(title: errand.title, note: errand.note, hint: "Кладёт текст поручения в поле") { take(errand) }
                        .transition(.opacity)
                }
            }
            .padding(.top, 20)
            .animation(.smooth(duration: 0.25), value: errands)
        }
    }

    private func project(_ id: String, _ now: Date) -> some View {
        let rows = ProjectRows(project: id, threads: model.threads, answered: model.homeQuestions.answered, board: model.pages.board)
        return VStack(alignment: .leading, spacing: 0) {
            ForEach(rows.waiting) { question($0, padding: 9) }
            ForEach(rows.threads) { running($0, padding: 9, now) }
            ForEach(rows.tasks) { task in
                HomeRow(title: task.title, note: [task.key.nonEmpty, "к выполнению"].compactMap(\.self).joined(separator: ", ").capitalizedFirst, hint: "Кладёт текст поручения в поле", padding: 9) {
                    text = ErrandBook.adding(task.assignment, to: text)
                    write()
                } mark: { Circle().stroke(BBColor.tertiary, lineWidth: 1.8).padding(1.9).frame(width: 20, height: 20) }
            }
        }
        .padding(.top, 18)
    }

    private func question(_ thread: ThreadSummary, padding: CGFloat) -> some View {
        QuestionRow(thread: thread, isExpanded: expanded == thread.id, padding: padding, toggle: {
            withAnimation(.smooth(duration: 0.25)) { expanded = expanded == thread.id ? nil : thread.id }
        }, open: { open(thread) })
    }

    private func running(_ thread: ThreadSummary, padding: CGFloat, _ now: Date) -> some View {
        HomeRow(title: thread.title, note: HomeRows.note(on: thread, now: now), hint: "Открывает тред", padding: padding) { open(thread) } mark: {
            if thread.activity == .working { WorkingMark() } else { UnreadMark() }
        }
    }

    // MARK: Действия

    /// Порядок проектов меняется, только когда дом открывают заново.
    private func arrange() {
        if model.draft(for: AppModel.newThreadDraft).isEmpty { forgetProject() }
        shelf = ProjectShelf(projects: ProjectPickerTree(projects: model.projects, folders: model.folders).recent(model.threads, limit: ProjectShelf.size).compactMap(\.project))
    }

    /// Дом показывает, что проект не выбран, значит, и новому делу он не достаётся.
    /// Просто по потере клавиатуры не сбрасываем: её прячет и выбор фото, а проект при этом нужен.
    private func forgetProject() {
        if isIdle { model.newThreadProject.reset() }
    }

    private func pick(_ id: String) {
        if id == project { model.newThreadProject.drop() } else { model.newThreadProject.pick(id) }
        write()
    }

    private func showProjects() {
        forgetProject()
        isChoosing = isWriting
        isFocused = false
        isPicking = true
    }

    private func take(_ errand: TodayBrief.Errand) {
        forgetProject()
        text = model.take(errand, into: text)
        write()
    }

    private func write() {
        isStarting = true
        isFocused = true
        Task {
            // С внешней клавиатурой или при открытом окне фокус может и не прийти.
            try? await Task.sleep(for: .seconds(1))
            isStarting = false
        }
    }

    private func focusIfAsked() {
        guard wantsKeyboard else { return }
        wantsKeyboard = false
        write()
    }

    private func send() {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty || hasFiles, !model.drafts.isPreparing(AppModel.newThreadDraft) else { return }
        let place = model.place
        Task {
            guard let thread = await model.createThread(message) else { return }
            text = model.draft(for: AppModel.newThreadDraft)
            // Пока тред создавался, могли уйти отсюда: тогда он просто появится в списке.
            if model.place == place, !isPicking { open(thread) }
        }
    }
}
