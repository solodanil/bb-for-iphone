import SwiftUI

/// За чем следит лента. Место меняют только палец, заход в чат и кнопки, а не пришедшие данные.
@Observable
final class FeedHold {
    enum Mode: Equatable { case bottom, answer(String), free }

    var mode = Mode.bottom
    @ObservationIgnored fileprivate weak var scroll: UIScrollView?

    /// Выше экрана что-то выросло: сдвигаем ленту на столько же, и строки остаются под глазами. Инерция пальца при этом не сбивается.
    func compensate(_ growth: CGFloat) {
        guard mode == .free, let scroll else { return }
        scroll.contentOffset.y += growth
    }
}

/// Находит UIScrollView, в котором лежит лента: SwiftUI сдвигать её на ходу не умеет.
private struct FeedScrollFinder: UIViewRepresentable {
    let hold: FeedHold

    final class Probe: UIView {
        var found: (UIScrollView) -> Void = { _ in }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            var view = superview
            while let next = view, !(next is UIScrollView) { view = next.superview }
            if window != nil, let scroll = view as? UIScrollView { found(scroll) }
        }
    }

    func makeUIView(context: Context) -> Probe {
        let probe = Probe()
        probe.isUserInteractionEnabled = false
        probe.found = { [hold] in hold.scroll = $0 }
        return probe
    }

    func updateUIView(_ probe: Probe, context: Context) {}
}

/// Картинка или карточка сначала стоит заглушкой, а потом вырастает.
private struct GrowsAboveScreen: ViewModifier {
    @Environment(FeedHold.self) private var hold: FeedHold?

    private nonisolated struct Place: Equatable {
        let top: CGFloat
        let height: CGFloat
    }

    func body(content: Content) -> some View {
        content.onGeometryChange(for: Place.self) {
            Place(top: $0.frame(in: .scrollView(axis: .vertical)).minY, height: $0.size.height)
        } action: { old, new in
            if old.height > 0, old.height != new.height, old.top < 0 { hold?.compensate(new.height - old.height) }
        }
    }
}

/// Набранное лежит отдельно от чата: чат читает только то, пусто ли поле, и на каждую букву лента не пересобирается.
@Observable
final class ChatField {
    var text = "" { didSet { if text.isEmpty != isEmpty { isEmpty = text.isEmpty } } }
    private(set) var isEmpty = true
}

/// Привязка к тексту создаётся здесь: созданная в самом чате, она перерисовывала бы и его.
private struct ChatComposer: View {
    let field: ChatField
    let composer: (Binding<String>) -> Composer

    var body: some View {
        @Bindable var field = field
        composer($field.text)
    }
}

private struct FieldWatcher: ViewModifier {
    let field: ChatField
    let changed: () -> Void

    func body(content: Content) -> some View { content.onChange(of: field.text) { changed() } }
}

extension View {
    func growsAboveScreen() -> some View { modifier(GrowsAboveScreen()) }
}

struct ChatView: View {
    @Environment(AppModel.self) private var model
    let store: TimelineStore
    let showList: () -> Void

    @State private var field = ChatField()
    @State private var desk = CardDesk()
    @State private var opener = ChatLinkOpener()
    @Environment(\.chatRoutes) private var routes
    @State private var hold = FeedHold()
    @State private var touchesBottom = true
    /// Сами едем вниз с анимацией: поправки прервали бы её.
    @State private var isGoingDown = false
    /// Ленту держит палец или везёт анимация: поправки ждут.
    @State private var isMoving = false
    /// Вопросы, на которые агент отвечал при нас. Пока человек читает выше, их шаги не сворачиваем: текст уехал бы из-под глаз.
    @State private var unfolded: Set<String> = []
    /// Сколько порций истории уже учтено в месте ленты.
    @State private var placedPages = 0
    /// Последний заход, для которого лента уже встала на место.
    @State private var settledVisit = 0
    @State private var viewport: CGFloat = 0
    /// После отправки вопрос встаёт наверх, под ним остаётся место для ответа.
    @State private var raisesQuestion = false
    /// Пока правят старое сообщение, черновик нового ждёт на диске.
    @State private var editing: MessageEdit?
    @State private var isSaving = false
    @State private var showsSubthreads = false
    /// Новый вопрос едет от поля ввода к верху экрана. Якорь снизу в это время выключен: он перебросил бы ленту мгновенно.
    @State private var isRaising = false
    /// Последнее отправленное отсюда: в ленте сервера оно проявляется с той же прозрачности, что была при отправке.
    @State private var sentText: String?
    @FocusState private var isFocused: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    /// Не для `body`: чтение отсюда подписало бы ленту на каждую букву.
    private var text: String {
        get { field.text }
        nonmutating set { field.text = newValue }
    }

    var body: some View {
        // Не ScrollPosition: он помнит последнюю цель, и повторная прокрутка к ней ничего не делает.
        ScrollViewReader { proxy in feedView(proxy) }
    }

    private var feed: ChatFeed {
        ChatFeed(rows: store.rows, isWorking: isWorking, isThinking: store.window?.isThinking == true,
                 project: model.openThread?.projectId ?? AppModel.personalProject, unfolded: hold.mode == .bottom ? [] : unfolded)
    }

    /// Отправленное, которого в ленте с сервера ещё нет.
    private var unseen: [OutgoingMessage] {
        let messages = model.outbox.messages(in: store.threadId)
        guard !messages.isEmpty, let sequence = store.window?.maxSeq else { return messages }
        let rows = store.rows
        return messages.filter { !$0.isShown(in: rows, upTo: sequence) }
    }

    /// Из него в ленте то, что не стоит в очереди над полем.
    private var outgoing: [OutgoingMessage] {
        unseen.filter { !$0.waitsInQueue && !model.outbox.isQueued($0, in: model.queue?.messages ?? []) }
    }

    private func liveQuestion(_ feed: ChatFeed) -> String? { isWorking ? feed.items.last(where: \.isUser)?.id : nil }

    @ViewBuilder private func feedView(_ proxy: ScrollViewProxy) -> some View {
        let feed = feed
        let outgoing = outgoing
        // Вопрос, поднятый к верху экрана, и всё после него лежат отдельно: им нужна высота в целый экран.
        let tail = raisesQuestion && !outgoing.isEmpty ? feed.items.count : feed.items.lastIndex(where: \.isUser) ?? 0
        ScrollView {
            // Не LazyVStack: он угадывает высоту невидимого, и когда длинный ход сворачивается в строку, экран остаётся в пустоте.
            // Законченные ходы свёрнуты, а история приходит порциями, поэтому рисовать всё сразу недорого.
            VStack(alignment: .leading, spacing: 18) {
                if store.hasOlder {
                    Button(store.isLoadingOlder ? "Загружаю…" : "Показать раньше") { Task { await store.loadOlder() } }
                        .font(.bb(.subheadline))
                        .foregroundStyle(BBColor.secondary)
                        .buttonStyle(.plain)
                        .disabled(store.isLoadingOlder)
                        .frame(maxWidth: .infinity, minHeight: 44)
                }
                ForEach(feed.items[..<tail]) { row($0, feed, proxy) }
                VStack(alignment: .leading, spacing: 18) {
                    ForEach(feed.items[tail...]) { row($0, feed, proxy, isJustSent: outgoing.isEmpty && isSent($0)) }
                    if let live = feed.live, outgoing.isEmpty || !raisesQuestion { LiveRow(live: live) }
                    if let interactions = model.interactions, let question {
                        InteractionCard(store: interactions, interaction: question) { isFocused = true }
                    }
                    if let next = continuation(feed, outgoing) {
                        ContinueButton(title: next.title, isBusy: model.continuing == store.threadId) { resume(next, proxy) }
                    }
                    ForEach(outgoing) { OutgoingView(message: $0, isWaiting: model.outbox.sleeping.contains(store.threadId)) }
                }
                .frame(maxWidth: .infinity, minHeight: raisesQuestion ? viewport : 0, alignment: .topLeading)
            }
            .padding(.horizontal, 20)
            .padding(.top, 12)
            .padding(.bottom, 24)
            .background { FeedScrollFinder(hold: hold) }
            .id(Self.wholeFeed)
        }
        .environment(hold)
        .defaultScrollAnchor(.bottom, for: .initialOffset)
        // Внизу лента едет за ответом, выше остаётся на месте.
        .defaultScrollAnchor(hold.mode == .bottom && !isRaising ? .bottom : .top, for: .sizeChanges)
        .defaultScrollAnchor(.top, for: .alignment)
        .scrollDismissesKeyboard(.interactively)
        .onScrollGeometryChange(for: Bool.self, of: Self.isNearBottom) { touchesBottom = $1 }
        .onScrollPhaseChange { old, phase, context in
            isMoving = phase != .idle
            touchesBottom = Self.isNearBottom(context.geometry)
            switch phase {
            case .interacting:
                hold.mode = .free
                isGoingDown = false
                isRaising = false
                settledVisit = model.visit.number
            case .idle where old == .animating:
                if Self.distanceToBottom(context.geometry) > 1 {
                    // Без нашей просьбы ленту двигает система, например касание строки состояния.
                    if !isGoingDown { hold.mode = .free } else if hold.mode == .bottom { goDown(proxy) }
                }
                isGoingDown = false
                isRaising = false
            case .idle where old == .tracking:
                // Пока палец лежал, лента могла дорасти.
                if hold.mode == .bottom, !raisesQuestion, Self.distanceToBottom(context.geometry) > 1 { goDown(proxy) }
            case .idle:
                // Долистал до конца: снова едем за ответом. Простое касание ничего не меняет.
                if Self.distanceToBottom(context.geometry) < 24 { hold.mode = .bottom }
            default: break
            }
        }
        // Лента дорастает уже после открытия: копия с диска, ответ сервера, картинки.
        .onScrollGeometryChange(for: CGFloat.self, of: Self.distanceToBottom) { _, distance in
            if distance > 1, hold.mode == .bottom, !raisesQuestion, !isMoving, !isGoingDown { goDown(proxy) }
        }
        // История встаёт сверху: возвращаем прежнее расстояние до низа, и строки на экране не двигаются.
        .onScrollGeometryChange(for: Extent.self, of: Extent.init) { old, new in
            guard placedPages != store.olderPages, old.height != new.height else { return }
            placedPages = store.olderPages
            guard hold.mode != .bottom, new.range > 0 else { return }
            // Доля t совмещает точку t ленты с точкой t экрана: 0 — самый верх, 1 — самый низ.
            proxy.scrollTo(Self.wholeFeed, anchor: UnitPoint(x: 0.5, y: min(1, max(0, 1 - old.distance / new.range))))
        }
        .onChange(of: store.olderPages) { _, pages in
            Task {
                // Порция могла не изменить высоту: следующий рост ленты уже не про историю.
                try? await Task.sleep(for: .milliseconds(200))
                placedPages = max(placedPages, pages)
            }
        }
        .onChange(of: liveQuestion(feed), initial: true) { _, question in
            if let question { unfolded.insert(question) } else if hold.mode == .bottom { unfolded = [] }
        }
        // Внизу сворачивать можно: низ остаётся на месте.
        .onChange(of: hold.mode) { _, mode in
            if mode == .bottom { foldFinished() }
        }
        .onChange(of: model.visit, initial: true) { settle(proxy) }
        .onChange(of: store.isFresh) { settle(proxy) }
        .onChange(of: store.hasLatestAnswer) { settle(proxy) }
        // containerSize уже без шапки и поля ввода; 36 — отступы ленты сверху и снизу.
        .onScrollGeometryChange(for: CGFloat.self) { max(0, $0.containerSize.height - 36) } action: { viewport = $1 }
        .overlay { if feed.items.isEmpty, outgoing.isEmpty { placeholder } }
        .scrollEdgeEffectHidden(true, for: .bottom)
        // Системная шапка с ровным размытием. Мягкое (.soft) почти не размывает низ шапки, и текст ленты спорит с названием.
        .scrollEdgeEffectStyle(.hard, for: .top)
        .safeAreaBar(edge: .top, spacing: 0) { header }
        .safeAreaInset(edge: .bottom, spacing: 0) { footer(proxy).fade(.bottom) }
        .background(BBColor.background)
        .onAppear {
            text = model.draft(for: store.threadId)
            desk.write = { if editing == nil { text = $0 } }
            desk.focus = { isFocused = true }
            desk.send = { model.sendFromCard($0) }
            desk.open = { opener.open($0, model, routes) }
        }
        // Не initial: пустое поле стёрло бы черновик раньше, чем onAppear его прочитает.
        .modifier(FieldWatcher(field: field) {
            // Во время правки в поле чужой текст: ни черновику, ни карточкам он не нужен.
            guard editing == nil else { return }
            model.setDraft(text, for: store.threadId)
            desk.draftChanged(text)
        })
        .onChange(of: model.drafts.revision) {
            if editing == nil { text = model.draft(for: store.threadId) }
        }
        // Человек ответил, возможно, с компьютера: карточки проверят, не на них ли.
        .onChange(of: feed.items.last(where: \.isUser)?.id) { desk.conversationChanged() }
        .environment(desk)
        .environment(\.openURL, OpenURLAction { url in
            guard let link = ChatLink(url, thread: store.threadId, environment: model.openThread?.raw["environmentId"]?.string, server: model.server) else { return .discarded }
            opener.open(link, model, routes)
            return .handled
        })
        .opensChatLinks(opener)
        .sheet(isPresented: $showsSubthreads) { SubthreadsSheet(threadId: store.threadId) { routes.thread($0, nil) } }
        // Каждый заход, конец хода и новое соединение: готовую подсказку сервер отдаст ещё раз, а не соберёт заново.
        .task(id: canSuggest && model.realtime?.isConnected == true) {
            if canSuggest, model.realtime?.isConnected == true { await model.suggestions?.request() }
        }
        .task(id: editing) {
            guard let edit = editing, edit.queuedId != nil else { return }
            if await !model.hold(edit), editing == edit, !isSaving { keepAsDraft() }
        }
        .onChange(of: store.window?.maxSeq, initial: true) { _, sequence in
            if let sequence { model.outbox.timelineReached(sequence, thread: store.threadId) }
        }
    }

    private func row(_ item: ChatItem, _ feed: ChatFeed, _ proxy: ScrollViewProxy, isJustSent: Bool = false) -> some View {
        let isPinned = hold.mode == .answer(item.id)
        return VStack(alignment: .leading, spacing: 0) {
            // Метка для прокрутки к началу сообщения стоит чуть выше него: иначе первая строка попадает в размытие под шапкой.
            Color.clear.frame(height: Self.startGap).id(Self.start(of: item.id)).accessibilityHidden(true)
                // Выше догрузилась картинка или свернулся ход: возвращаем начало на место.
                .onGeometryChange(for: CGFloat.self) { isPinned ? $0.frame(in: .scrollView).minY.rounded() : 0 } action: { _ in
                    if hold.mode == .answer(item.id), !isMoving { proxy.scrollTo(Self.start(of: item.id), anchor: .top) }
                }
            ChatItemView(item: item, isStreaming: isStreaming(item, feed), edit: editSent, isJustSent: isJustSent).equatable()
        }
        .padding(.top, -Self.startGap)
    }

    /// Прочитанный чат открывается внизу, непрочитанный на начале последнего ответа.
    private func settle(_ proxy: ScrollViewProxy) {
        let visit = model.visit
        guard visit.thread == store.threadId, settledVisit != visit.number else { return }
        // О новом ответе узнали, когда человек уже читает: место не трогаем.
        if visit.isLate, hold.mode == .free { return settledVisit = visit.number }
        if let message = visit.message, store.isFresh, let place = ChatFeed.place(of: message, in: store.rows) {
            settledVisit = visit.number
            raisesQuestion = false
            return show(place, proxy)
        }
        hold.mode = .bottom
        foldFinished()
        raisesQuestion = false
        goDown(proxy)
        if let message = visit.message {
            // Копия с диска может не знать этого сообщения.
            if store.isFresh { reveal(message, visit, proxy) }
            return
        }
        guard visit.isUnread else { return settledVisit = visit.number }
        // В старой копии с диска нового ответа ещё нет, ждём сервер внизу.
        guard store.hasLatestAnswer else { return }
        settledVisit = visit.number
        // Метки начала есть только после последнего вопроса. Нет там ответа, значит, важнее низ.
        let items = feed.items
        let tail = items[(items.lastIndex(where: \.isUser) ?? 0)...]
        guard let answer = tail.last(where: \.isAnswer) else { return }
        hold.mode = .answer(answer.id)
        Task {
            // Один кадр на раскладку ответа. Короткий ответ целиком помещается внизу: дальше конца лента не уедет.
            try? await Task.sleep(for: .milliseconds(30))
            if hold.mode == .answer(answer.id) { proxy.scrollTo(Self.start(of: answer.id), anchor: .top) }
        }
    }

    /// Ссылка вела к сообщению, а его ещё нет в ленте: догружаем до него историю.
    private func reveal(_ message: Int, _ visit: AppModel.Visit, _ proxy: ScrollViewProxy) {
        settledVisit = visit.number
        Task {
            await store.loadHistory(to: message)
            // Пока грузилось, человек начал листать, ушёл или написал сам.
            guard model.visit == visit, hold.mode == .bottom, !raisesQuestion else { return }
            guard let place = ChatFeed.place(of: message, in: store.rows) else {
                return model.actionError = "Сообщения больше нет: его убрали правкой или очисткой истории"
            }
            show(place, proxy)
        }
    }

    /// Разворачивает ход с нужным сообщением и ставит его к верху экрана.
    private func show(_ place: ChatFeed.Place, _ proxy: ScrollViewProxy) {
        if let question = place.question { unfolded.insert(question) }
        hold.mode = .answer(place.item)
        Task {
            // Один кадр на раскладку развёрнутого хода.
            try? await Task.sleep(for: .milliseconds(30))
            guard hold.mode == .answer(place.item) else { return }
            // Служебной вставки в ленте не видно: показываем вопрос, после которого она пришла.
            guard let item = feed.items.first(where: { $0.holds(place.item) })?.id ?? place.question else { return }
            hold.mode = .answer(item)
            proxy.scrollTo(Self.start(of: item), anchor: .top)
        }
    }

    private func foldFinished() { unfolded = liveQuestion(feed).map { [$0] } ?? [] }

    private func goDown(_ proxy: ScrollViewProxy) { proxy.scrollTo(Self.wholeFeed, anchor: .bottom) }

    private func goDownSmoothly(_ proxy: ScrollViewProxy, _ animation: Animation? = .smooth(duration: 0.35)) {
        hold.mode = .bottom
        // Уже внизу: анимации не будет, и ждать её конца нельзя.
        isGoingDown = !touchesBottom && animation != nil
        withAnimation(animation) { goDown(proxy) }
        Task {
            // Если анимации не случилось, поправки всё равно нужно вернуть.
            try? await Task.sleep(for: .seconds(1))
            isGoingDown = false
            isRaising = false
        }
    }

    /// Высота ленты, путь прокрутки от верха до низа и сколько до низа осталось.
    private nonisolated struct Extent: Equatable {
        let height: CGFloat
        let range: CGFloat
        let distance: CGFloat

        init(_ geometry: ScrollGeometry) {
            height = geometry.contentSize.height
            range = height + geometry.contentInsets.top + geometry.contentInsets.bottom - geometry.visibleRect.height
            distance = height + geometry.contentInsets.bottom - geometry.visibleRect.maxY
        }
    }

    private static let wholeFeed = "whole-feed"

    private func isSent(_ item: ChatItem) -> Bool {
        if let sentText, case .user(let text, _, _) = item.content { text == sentText } else { false }
    }

    private static func start(of id: String) -> String { "start-" + id }

    private static let startGap: CGFloat = 18

    private var isWorking: Bool {
        question == nil && (model.openThread?.activity == .working || model.openThread?.activity == .waiting && store.window?.isThinking == true)
    }

    private var question: PendingInteraction? { model.interactions?.threadId == store.threadId ? model.interactions?.current : nil }

    /// Пока агент ждёт разрешения или правок к плану, bb не принимает обычных сообщений: поле отвечает на сам запрос.
    private var hint: String {
        switch question?.content {
        case .approval: "Объяснить, что сделать иначе"
        case .plan: "Что поправить в плане"
        case .form, .unsupported: "Агент ждёт ответа"
        case .questions, nil: isWorking ? "Дополнить" : "Ответить"
        }
    }

    /// Подсказка уместна, только когда ход за человеком и он ещё ничего не начал писать.
    private var canSuggest: Bool {
        field.isEmpty && editing == nil && !isWorking && question == nil && model.queue?.messages.isEmpty != false && model.outbox.messages(in: store.threadId).isEmpty
            && !model.drafts.hasFiles(in: store.threadId)
    }

    private func takeSuggestion() -> Bool {
        guard canSuggest, let next = model.suggestions?.take() else { return false }
        text = next
        return true
    }

    private var isAnswering: Bool { if case .questions = question?.content { true } else { false } }
    /// У вопроса своё поле в карточке, второе под ним путало бы. Начатая правка и запись голоса остаются на экране.
    private var showsComposer: Bool { !isAnswering || editing != nil || model.dictation.states[store.threadId] != nil }
    /// Форму заполняют в самой карточке: ключ, набранный в общем поле, ушёл бы агенту в чат.
    private var isBlocked: Bool {
        switch question?.content {
        case .form, .unsupported: true
        default: false
        }
    }

    private func isStreaming(_ item: ChatItem, _ feed: ChatFeed) -> Bool { feed.live != nil && item.id == feed.items.last?.id }

    private var header: some View {
        HStack(spacing: 12) {
            GlassIconButton(title: "Треды", icon: "ui-menu", action: showList)
            if let parent = model.openParent {
                Button { routes.thread(parent.id, nil) } label: {
                    heading {
                        HStack(spacing: 2) {
                            Icon("ui-back", size: 14)
                            Text(parent.title)
                        }
                    }
                }
                .buttonStyle(.plain)
                .accessibilityLabel("\(model.openThread?.title ?? ""), сабтред треда \(parent.title)")
                .accessibilityHint("Открывает родительский тред")
                .accessibilityIdentifier("parent-thread")
            } else {
                heading { if let project = model.openThread.flatMap(model.project) { Text(project.name) } }
                    .accessibilityElement(children: .combine)
                    .accessibilityAddTraits(.isHeader)
            }
            Menu {
                if let thread = model.openThread {
                    SubthreadsMenuItem(threadId: thread.id, showsAll: $showsSubthreads)
                    ThreadActions(thread: thread) {
                        showList()
                        model.closeThread()
                    }
                }
            } label: { GlassIcon(icon: "ui-dots") }
                .buttonStyle(.plain)
                .menuOrder(.fixed)
                .accessibilityLabel("Действия с тредом")
        }
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
    }

    /// Название треда и строка под ним: проект, а у сабтреда родитель.
    private func heading(@ViewBuilder _ note: () -> some View) -> some View {
        VStack(spacing: 0) {
            Text(model.openThread?.title ?? "").font(.bb(.body, .semibold)).foregroundStyle(BBColor.text)
            note().font(.bb(.footnote)).foregroundStyle(BBColor.secondary)
        }
        .lineLimit(1)
        .frame(maxWidth: .infinity, minHeight: 44)
        .contentShape(.rect)
    }

    private func footer(_ proxy: ScrollViewProxy) -> some View {
        VStack(spacing: 10) {
            if store.window != nil, let error = store.error {
                Text("\(error.message), показано сохранённое").font(.bb(.footnote)).foregroundStyle(BBColor.secondary)
            }
            // Без сабтредов плашка не должна оставлять просвет, поэтому отступ у неё свой.
            VStack(spacing: 0) {
                SubthreadsPill(threadId: store.threadId, showsAll: $showsSubthreads)
                if showsComposer { composer(proxy) }
            }
        }
        // Кнопка лежит поверх ленты и не меняет её отступ, иначе сама же и сдвигала бы низ. Меню прикрепления и панель модели её накрывают.
        .background(alignment: .top) {
            if showsDown {
                GlassIconButton(title: "Вниз", icon: "ui-arrow-down") {
                    goDownSmoothly(proxy)
                }
                .offset(y: -56)
                .transition(.opacity.combined(with: .scale(scale: 0.8)))
            }
        }
        .animation(.smooth(duration: 0.2), value: showsDown)
    }

    /// У правки свой ключ: вложения и диктовка нового сообщения к ней не относятся.
    private func composer(_ proxy: ScrollViewProxy) -> some View {
        let isEditing = editing != nil
        let isBusy = isSaving || (question != nil && model.interactions?.isSending == true)
        let queue = model.outbox.queueRows(model.queue?.messages ?? [], with: unseen).filter { $0.message.id != editing?.queuedId }
        let placeholder = isEditing ? "Сообщение" : hint, showsWork = isWorking && !isEditing
        let allowsFiles = !isEditing && !isAnswering && !isBlocked, allowsText = !isSaving && (isEditing || !isBlocked)
        let suggestion = canSuggest ? model.suggestions?.current?.text : nil, edited = editing, place = isEditing ? nil : modelPlace
        return ChatComposer(field: field) { text in
            Composer(key: isEditing ? store.threadId + DictationTarget.editSuffix : store.threadId, placeholder: placeholder,
                     text: text, isFocused: $isFocused, queue: queue, isWorking: showsWork, isSending: isBusy,
                     allowsFiles: allowsFiles, allowsText: allowsText,
                     suggestion: suggestion, takeSuggestion: takeSuggestion, editing: edited,
                     place: place, send: { send(proxy) }, stop: { if let thread = model.openThread { model.stop(thread) } },
                     sendNow: model.sendNow, delete: model.deleteQueued, edit: startEditing, cancelEditing: stopEditing)
        }
    }

    /// Ответ на вопрос агента идёт в тот же ход: модель ему не выбирают.
    private var modelPlace: ModelStore.Place? {
        guard question == nil, let thread = model.openThread, let agent = thread.providerId else { return nil }
        return .thread(thread.id, agent: agent, environment: thread.raw["environmentId"]?.string)
    }

    // MARK: Правка

    /// Пока агент ждёт ответа, сервер историю не меняет.
    private var editSent: ((MessageEdit) -> Void)? {
        guard model.canEditMessages, question == nil, editing == nil else { return nil }
        return { startEditing($0) }
    }

    private func startEditing(_ edit: MessageEdit) {
        guard editing == nil else { return }
        var edit = edit
        edit.operationId = UUID().uuidString
        editing = edit
        text = edit.text
        isFocused = true
    }

    private func stopEditing() {
        editing = nil
        text = model.draft(for: store.threadId)
    }

    /// Править уже нечего, но написанное не теряем.
    private func keepAsDraft() {
        let draft = [model.draft(for: store.threadId), text].filter { !$0.isEmpty }.joined(separator: "\n\n")
        editing = nil
        text = draft
        model.setDraft(draft, for: store.threadId)
    }

    private func save(_ edit: MessageEdit, _ message: String, _ proxy: ScrollViewProxy) {
        guard !message.isEmpty, !isSaving else { return }
        // Отправленное без изменений переспрашивает агента, а в очереди менять нечего.
        if edit.queuedId != nil, message == edit.text { return stopEditing() }
        isSaving = true
        Task {
            let result = await model.save(edit, text: message)
            isSaving = false
            guard editing == edit else { return }
            switch result {
            case .failed: break
            case .gone: keepAsDraft()
            case .saved:
                stopEditing()
                guard edit.queuedId == nil else { return }
                isFocused = false
                raisesQuestion = true
                scrollToQuestion(proxy)
            }
        }
    }

    // MARK: Продолжение

    private enum Continuation {
        case failed(FailedTurn), stopped

        var title: String { if case .failed(let turn) = self { turn.action } else { "Продолжить" } }
    }

    private func continuation(_ feed: ChatFeed, _ outgoing: [OutgoingMessage]) -> Continuation? {
        guard let thread = model.openThread, thread.raw["archivedAt"] == nil, question == nil, editing == nil, outgoing.isEmpty else { return nil }
        return switch thread.activity {
        case .failed: model.failedTurn.flatMap { $0.isQueued ? nil : .failed($0) }
        case .idle: feed.isStopped ? .stopped : nil
        case .working, .waiting: nil
        }
    }

    private func resume(_ next: Continuation, _ proxy: ScrollViewProxy) {
        model.suggestions?.expire()
        // Повтор идёт на прежней модели. Если после лимита выбрали другую, её передаст только сообщение.
        if case .failed(let turn) = next, !turn.isAccepted || model.models.pick(forThread: store.threadId) == nil {
            model.retry(turn)
            return goDownSmoothly(proxy)
        }
        raise(AppModel.continueText)
        model.sendContinue()
        scrollToQuestion(proxy)
    }

    private var showsDown: Bool { !touchesBottom && hold.mode != .bottom }

    private func send(_ proxy: ScrollViewProxy) {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        if let editing { return save(editing, message, proxy) }
        guard !message.isEmpty || model.drafts.hasFiles(in: store.threadId), !model.drafts.isPreparing(store.threadId) else { return }
        // Вопросу отвечают в карточке, а набранное здесь подождёт в черновике.
        guard !isAnswering else { return }
        if question != nil, let interactions = model.interactions { return answer(message, interactions) }
        desk.submitted()
        model.suggestions?.expire()
        raise(message)
        text = ""
        model.send(message)
        scrollToQuestion(proxy)
    }

    private func raise(_ message: String) {
        raisesQuestion = !isWorking
        isRaising = raisesQuestion && !reduceMotion
        sentText = message
    }

    /// Разрешение или план отклоняем, а текст уходит следом как поправка.
    private func answer(_ message: String, _ interactions: InteractionStore) {
        guard !interactions.isSending else { return }
        text = ""
        Task {
            if await interactions.decide(.deny) {
                model.send(message, steers: true)
            } else if text.isEmpty {
                text = message
            }
        }
    }

    /// visibleRect захватывает место под полем ввода, поэтому нижний отступ добавляем и к содержимому.
    private nonisolated static func isNearBottom(_ geometry: ScrollGeometry) -> Bool {
        geometry.visibleRect.maxY >= geometry.contentSize.height + geometry.contentInsets.bottom - 60
    }

    private nonisolated static func distanceToBottom(_ geometry: ScrollGeometry) -> CGFloat {
        (geometry.contentSize.height + geometry.contentInsets.bottom - geometry.visibleRect.maxY).rounded()
    }

    private func scrollToQuestion(_ proxy: ScrollViewProxy) {
        hold.mode = .bottom
        Task {
            // Один кадр на раскладку нового сообщения, потом прокрутка к нему.
            try? await Task.sleep(for: .milliseconds(30))
            goDownSmoothly(proxy, reduceMotion ? nil : .smooth(duration: 0.45))
        }
    }

    @ViewBuilder private var placeholder: some View {
        if let error = store.error {
            VStack(spacing: 16) {
                Text(error.message).font(.bb(.body)).foregroundStyle(BBColor.secondary)
                Button("Повторить") { store.reload() }.font(.bb(.body, .semibold)).foregroundStyle(BBColor.text)
            }
        } else if store.window == nil {
            WorkingMark()
        }
    }
}

private struct LiveRow: View {
    let live: ChatFeed.Live
    @State private var isShown = false

    var body: some View {
        HStack(spacing: 10) {
            WorkingMark()
            Text(live.title).foregroundStyle(BBColor.secondary).lineLimit(1).frame(maxWidth: .infinity, alignment: .leading)
            if let start = live.startedAt {
                Text(timerInterval: start...Date.distantFuture, countsDown: false).monospacedDigit().foregroundStyle(BBColor.tertiary)
                    .multilineTextAlignment(.trailing).fixedSize()
            }
        }
        .font(.bb(.subheadline))
        .accessibilityElement(children: .combine)
        .opacity(isShown ? 1 : 0)
        .onAppear { withAnimation(.smooth(duration: 0.3)) { isShown = true } }
    }
}

/// Агент остановился сам или его остановили: одно нажатие вместо «продолжай» в поле ввода.
private struct ContinueButton: View {
    let title: String
    let isBusy: Bool
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title).font(.bb(.body, .semibold)).foregroundStyle(BBColor.background)
                .padding(.horizontal, 22)
                .frame(minHeight: 48)
                .background(BBColor.text, in: .capsule)
                .contentShape(.capsule)
                .opacity(isBusy ? 0.6 : 1)
        }
        .buttonStyle(.plain)
        .disabled(isBusy)
    }
}

private struct OutgoingView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let message: OutgoingMessage
    let isWaiting: Bool
    @State private var isShown: Bool

    init(message: OutgoingMessage, isWaiting: Bool) {
        self.message = message
        self.isWaiting = isWaiting
        // Поднимается только новое сообщение. Застрявшее без связи при открытии чата уже стоит на месте.
        _isShown = State(initialValue: Date.now.timeIntervalSince(message.createdAt) > 1)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            Group {
                if !message.attachments.isEmpty {
                    ScrollView(.horizontal) { HStack(spacing: 8) { ForEach(message.attachments) { LocalAttachmentTile(attachment: $0) } } }
                        .scrollIndicators(.hidden)
                        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
                        .defaultScrollAnchor(.trailing)
                }
                if !message.text.isEmpty { UserBubble(text: message.text) }
            }
            .opacity(isFailed ? 1 : 0.6)
            if case .failed(let reason) = message.state {
                HStack(spacing: 14) {
                    Text("\(reason), сообщение не ушло").foregroundStyle(BBColor.failed)
                    Button("Повторить") { model.outbox.retry(message.id) }.foregroundStyle(BBColor.text)
                    Button("Удалить") { model.outbox.discard(message.id) }.foregroundStyle(BBColor.secondary)
                }
                .buttonStyle(.plain)
                .font(.bb(.footnote))
            } else if isWaiting {
                Text("Уйдёт, когда появится связь").font(.bb(.footnote)).foregroundStyle(BBColor.secondary)
            }
        }
        .frame(maxWidth: .infinity, alignment: .trailing)
        // Пузырь отрывается от поля ввода: чуть подрастает из правого нижнего угла и проявляется.
        .scaleEffect(isShown || reduceMotion ? 1 : 0.92, anchor: .bottomTrailing)
        .offset(y: isShown || reduceMotion ? 0 : 20)
        .opacity(isShown ? 1 : 0)
        .onAppear { withAnimation(.smooth(duration: 0.35)) { isShown = true } }
    }

    private var isFailed: Bool { if case .failed = message.state { true } else { false } }
}

struct UserBubble: View {
    @Environment(AppModel.self) private var model
    let text: String
    var edit: (() -> Void)?

    var body: some View {
        var names = model.chatNames
        names.isNarrow = true
        let content = ChatLinks.plain(text, names: names).dressed
        let leading = content.hasMentions ? 7 : BBLeading.prose
        return VStack(alignment: .leading, spacing: leading) {
            ForEach(Array(content.slices(of: 700, longest: 2000).enumerated()), id: \.offset) { MentionText(content: $1) }
        }
            .environment(\.mentionFill, BBColor.background)
            .loadsMentions(in: text)
            .tint(BBColor.text)
            .font(.bb(.body)).lineSpacing(leading)
            .foregroundStyle(BBColor.text)
            .padding(.horizontal, 16)
            .padding(.vertical, 11)
            .background(BBColor.bubble, in: .rect(cornerRadius: 22, style: .continuous))
            .contentShape(.contextMenuPreview, .rect(cornerRadius: 22, style: .continuous))
            .contextMenu {
                Button { UIPasteboard.general.string = text } label: { Label("Скопировать", image: "ui-copy") }
                if let edit { Button(action: edit) { Label("Изменить", image: "glyph-pencil") } }
            }
            .padding(.leading, 66)
    }
}

private struct UserMessage: View {
    let text: String
    let files: [RemoteFile]
    let isPending: Bool
    let edit: (() -> Void)?
    @State private var isSettled: Bool

    init(text: String, files: [RemoteFile], isPending: Bool, isJustSent: Bool, edit: (() -> Void)?) {
        self.text = text
        self.files = files
        self.isPending = isPending
        self.edit = edit
        _isSettled = State(initialValue: !isJustSent)
    }

    var body: some View {
        VStack(alignment: .trailing, spacing: 6) {
            if !files.isEmpty { MessageFiles(files: files) }
            if !text.isEmpty { UserBubble(text: text, edit: edit) }
        }
        .opacity(isPending || !isSettled ? 0.6 : 1)
        .animation(.smooth(duration: 0.3), value: isPending)
        .frame(maxWidth: .infinity, alignment: .trailing)
        .onAppear { withAnimation(.smooth(duration: 0.3)) { isSettled = true } }
    }
}

struct ChatItemView: View {
    @Environment(AppModel.self) private var model
    let item: ChatItem
    let isStreaming: Bool
    var edit: ((MessageEdit) -> Void)?
    var isJustSent = false

    var body: some View {
        switch item.content {
        case .user(let text, let files, let isPending):
            UserMessage(text: text, files: files, isPending: isPending, isJustSent: isJustSent,
                        edit: item.edit.flatMap { target in edit.map { edit in { edit(target) } } })
        case .agent(let text, let files, let sender):
            AgentMessageView(text: text, files: files, sender: sender)
        case .subthread(let event):
            SubthreadEventView(event: event)
        case .assistant(let text, let isFinal):
            VStack(alignment: .leading, spacing: 16) {
                let thread = model.timeline?.threadId ?? ""
                let parts = AnswerPart.parts(of: text, thread: thread, isStreaming: isStreaming)
                ForEach(Array(parts.enumerated()), id: \.offset) { index, part in
                    switch part {
                    case .text(let text):
                        StreamingMarkdownText(text: ChatLinks.markdown(text, names: model.chatNames), isStreaming: isStreaming && index == parts.count - 1, look: .plain)
                            .loadsMentions(in: text)
                            .foregroundStyle(BBColor.text)
                            .tint(BBColor.text)
                            .textSelection(.enabled)
                    case .image(let file): AnswerImage(file: file.mentioned(at: item.date))
                    case .card(let block): CardView(block: block, message: item.id)
                    case .task(let key, let title): TaskCard(key: key, title: title)
                    case .note(let note): Text(note).font(.bb(.subheadline)).foregroundStyle(BBColor.tertiary)
                    }
                }
                let words = isFinal ? AnswerPart.plainText(of: text, thread: thread) : ""
                if !words.isEmpty { AnswerActions(text: words) }
            }
        case .work(let summary, let steps):
            WorkView(summary: summary, steps: steps)
        case .turn(let title, let items):
            TurnView(title: title, items: items)
        case .failure(let title, let detail):
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 10) {
                    FailedMark(size: 22)
                    Text(title).font(.bb(.body, .semibold)).foregroundStyle(BBColor.text)
                }
                if let detail { Text(detail).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).lineLimit(8).textSelection(.enabled) }
            }
            .padding(18)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BBColor.block, in: .rect(cornerRadius: 26, style: .continuous))
        case .note(let text):
            Text(text).font(.bb(.subheadline)).foregroundStyle(BBColor.tertiary)
        }
    }
}

extension ChatItemView: Equatable {
    /// Замыкание правки каждый раз новое, хотя делает то же самое. Из-за него ответ разбирался бы заново при любом обновлении чата.
    static func == (old: Self, new: Self) -> Bool {
        old.item == new.item && old.isStreaming == new.isStreaming && old.isJustSent == new.isJustSent && (old.edit == nil) == (new.edit == nil)
    }
}

private struct AnswerActions: View {
    let text: String
    @State private var isCopied = false

    var body: some View {
        HStack(spacing: 0) {
            Button {
                UIPasteboard.general.string = text
                isCopied = true
            } label: { isCopied ? icon("glyph-check") : icon("ui-copy") }
                .accessibilityLabel(isCopied ? "Скопировано" : "Скопировать ответ")
            ShareLink(item: text) { icon("ui-share") }.accessibilityLabel("Поделиться")
        }
        .buttonStyle(.plain)
        .foregroundStyle(BBColor.secondary)
        .padding(.leading, -10)
        .padding(.vertical, -8)
        .task(id: isCopied) {
            guard isCopied, (try? await Task.sleep(for: .seconds(2))) != nil else { return }
            isCopied = false
        }
    }

    private func icon(_ name: String) -> some View { Icon(name, size: 20).frame(width: 40, height: 36).contentShape(.rect) }
}

private struct TurnView: View {
    let title: String
    let items: [ChatItem]
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 18) {
            DisclosureLine(title: title, isExpanded: $isExpanded).disabled(items.isEmpty)
            if isExpanded { ForEach(items) { ChatItemView(item: $0, isStreaming: false) } }
        }
    }
}

private struct DisclosureLine: View {
    let title: String
    @Binding var isExpanded: Bool
    @Environment(FeedHold.self) private var hold: FeedHold?
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Button {
            // Раскрытое растёт вниз, нажатая строка остаётся под пальцем.
            hold?.mode = .free
            withAnimation(.smooth(duration: 0.25)) { isExpanded.toggle() }
        } label: {
            HStack(spacing: 4) {
                Text(title).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).lineLimit(2).multilineTextAlignment(.leading)
                if isEnabled { Icon("ui-right", size: 16).foregroundStyle(BBColor.tertiary).rotationEffect(.degrees(isExpanded ? 90 : 0)) }
            }
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .padding(.vertical, -9)
        .accessibilityHint(isExpanded ? "Свернуть шаги" : "Показать шаги")
    }
}

private struct WorkView: View {
    let summary: String
    let steps: [WorkStep]
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            DisclosureLine(title: summary, isExpanded: $isExpanded)
            if isExpanded { ForEach(steps) { StepView(step: $0) } }
        }
    }
}

private struct StepView: View {
    let step: WorkStep
    @State private var isExpanded = false
    @Environment(FeedHold.self) private var hold: FeedHold?

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button {
                hold?.mode = .free
                withAnimation(.smooth(duration: 0.25)) { isExpanded.toggle() }
            } label: {
                HStack(alignment: .top, spacing: 12) {
                    Icon(step.icon, size: 20).frame(width: 22, height: 22)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(step.title).font(.bb(.subheadline)).lineLimit(isExpanded ? nil : 1)
                        if let detail = step.detail { Text(detail).font(.bb(.footnote)).foregroundStyle(BBColor.tertiary).lineLimit(isExpanded ? nil : 2) }
                    }
                }
                .foregroundStyle(step.isFailed ? BBColor.failed : BBColor.secondary)
                .multilineTextAlignment(.leading)
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(step.command == nil && step.detail == nil && step.image == nil)
            if isExpanded, let image = step.image { AnswerImage(file: image).padding(.leading, 34) }
            if isExpanded, let command = step.command {
                VStack(alignment: .leading, spacing: 6) {
                    Text(command).foregroundStyle(BBColor.text).lineLimit(14)
                    if let output = step.output { Text(output).foregroundStyle(BBColor.secondary) }
                }
                .font(.bbMono).lineSpacing(3)
                .textSelection(.enabled)
                .padding(.horizontal, 14)
                .padding(.vertical, 12)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(BBColor.block, in: .rect(cornerRadius: 16, style: .continuous))
                .padding(.leading, 34)
            }
        }
    }
}
