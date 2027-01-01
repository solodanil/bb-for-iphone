import SwiftUI
import UIKit
import Observation
import WidgetKit

/// Связывает вход, сокет, список тредов и открытую ленту.
@Observable
final class AppModel {
    let sessions: SessionKeeper
    private(set) var threads: [ThreadSummary] = []
    private(set) var projects: [Project] = []
    private(set) var folders: ProjectFolders?
    private(set) var logos: [String: UIImage] = [:]
    /// Логотипы агентов, которых нет в самом приложении.
    private(set) var agentLogos: [String: (image: UIImage, logo: AgentLogo)] = [:]
    private(set) var listUpdatedAt: Date?
    /// Сообщения, которые ждут своей очереди в открытом треде.
    private(set) var queue: QueueStore?
    /// Умеет ли агент открытого треда переписывать историю. В списке тредов этого нет.
    private(set) var canEditMessages = false
    /// Оборвавшийся ход открытого треда.
    private(set) var failedTurn: FailedTurn?
    /// Тред, который сейчас просим продолжить.
    private(set) var continuing: String?
    @ObservationIgnored private var detailsAsked = 0
    /// Вопросы ждущих тредов и ответы на них с дома.
    private(set) var homeQuestions: HomeQuestions!
    private(set) var errands = ErrandBook()
    private(set) var listError: APIError?
    private(set) var hasLoadedList = false
    private(set) var timeline: TimelineStore?
    private(set) var realtime: RealtimeClient?
    private(set) var outbox: Outbox!
    private(set) var dictation: Dictation!
    /// Вопросы агента в открытом треде.
    private(set) var interactions: InteractionStore?
    /// Подсказка ответа в открытом треде.
    private(set) var suggestions: SuggestionStore?
    /// Текст и вложения, которые ещё не отправили.
    private(set) var drafts: Drafts!
    private(set) var isCreating = false
    /// Выбор модели под кнопкой «Отправить».
    private(set) var models: ModelStore!
    /// «Сегодня», «Решения», «Задачи», «Расход» и «Виджеты».
    private(set) var pages: PagesModel!
    /// Код и вызовы карточек, которые агент вставляет в ответы.
    @ObservationIgnored private(set) var cards: CardService!
    /// Названия PR и тредов, на которые ссылаются сообщения.
    @ObservationIgnored private(set) var mentions: MentionBook!
    @ObservationIgnored private var tasksAskedAt = Date.distantPast
    private(set) var newThreadProject: ProjectChoice!
    let push: PushCenter
    /// Последнее действие, которое не удалось: показываем один раз и забываем.
    var actionError: String?

    @ObservationIgnored private let cache: DiskCache
    @ObservationIgnored private var api: BBAPI?
    @ObservationIgnored private var device: DeviceCredential?
    @ObservationIgnored private var listRefresh: Task<Void, Never>?
    @ObservationIgnored private var listIsStale = false
    /// Номера загрузок списка: последней начатой и последней законченной.
    @ObservationIgnored private var listLoads = (started: 0, finished: 0)
    @ObservationIgnored private var projectsRefresh = ProjectsRefresh()
    /// Чьи логотипы уже спросили с этого запуска: у агента его может и не быть.
    @ObservationIgnored private var askedLogos: Set<String> = []
    @ObservationIgnored private var logosLoad: Task<Void, Never>?
    @ObservationIgnored private var pendingArchive = PendingArchive()
    @ObservationIgnored private var pendingEdits = PendingEdits<ThreadSummary, [String: JSONValue]> { $0.with($1) }
    @ObservationIgnored private var isActive = false
    /// Когда приложение ушло в фон. С запуска тоже считаем: iOS могла поднять его в фоне ради тихого пуша.
    @ObservationIgnored private var sleptAt: Date? = .now
    /// Держит свежими ленты тредов, которые скорее всего откроют следующими.
    @ObservationIgnored private var warmer: TimelineWarmer?
    @ObservationIgnored private var cachedList: Task<Void, Never>?
    /// Дочитывает очередь и черновики, если с первого раза не вышло.
    @ObservationIgnored private var restoring: Task<Void, Never>?
    @ObservationIgnored private var isRestored = false
    /// Из меню «Поделиться» что-то пришло: экран откроет новый тред.
    var hasShared = false
    /// Файлы готовятся не сразу, и посылка ещё лежит в папке: второй раз её не берём.
    @ObservationIgnored private var takenParcels: Set<String> = []
    /// Растёт, когда человек уходит на другой экран: созданный тред откроется, только если он остался на месте.
    @ObservationIgnored private(set) var place = 0
    @ObservationIgnored private var lostCreation: (project: String, text: String, at: Date, known: Set<String>)?
    @ObservationIgnored private var addedProjects = 0
    static let newThreadDraft = "new"
    private static let errandsKey = "home.errands"
    nonisolated static let personalProject = ProjectChoice.personal

    init(sessions: SessionKeeper = SessionKeeper(), cache: DiskCache = DiskCache(), push: PushCenter = .shared) {
        self.sessions = sessions
        self.push = push
        self.cache = cache
        drafts = Drafts(save: { await cache.save(drafts: $0) }, report: { [weak self] in self?.actionError = $0 })
        dictation = Dictation(transcribe: { [weak self] file in
            guard let self else { throw APIError.signedOut }
            return try await requireAPI().transcribe(file)
        }, deliver: { [weak self] in await self?.deliver($1, from: $0) ?? false }, report: { [weak self] in self?.actionError = $0 })
        pages = PagesModel { [weak self] in
            guard let self else { throw APIError.signedOut }
            return try requireAPI()
        }
        mentions = MentionBook(source: .init(
            thread: { [weak self] in
                guard let self else { throw CancellationError() }
                return try await requireAPI().thread($0).title
            },
            pull: { [weak self] in
                guard let self else { throw CancellationError() }
                return try await requireAPI().pull($0)
            }
        ))
        cards = CardService { [weak self] in
            guard let self else { throw APIError.signedOut }
            return try requireAPI()
        }
        newThreadProject = ProjectChoice(source: .init(
            warm: { [weak self] in try await self?.requireAPI().warmDetection() },
            detect: { [weak self] in try await self?.requireAPI().detectProject($0) ?? .unclear }
        ))
        models = ModelStore(source: .init(
            current: { [weak self] in
                guard let self else { throw CancellationError() }
                return try await requireAPI().execution(at: $0)
            },
            catalog: { [weak self] in
                guard let self else { throw CancellationError() }
                return try await requireAPI().models(of: $1, at: $0)
            }
        ))
        homeQuestions = HomeQuestions(source: .init(
            load: { [weak self] in
                guard let self else { throw APIError.signedOut }
                return try await requireAPI().interactions(thread: $0)
            },
            send: { [weak self] interaction, answers in
                guard let self else { throw APIError.signedOut }
                let api = try requireAPI()
                if let decision = interaction.decisionId {
                    try await api.answerDecision(decision, interaction, with: interaction.decisionAnswer(answers))
                } else {
                    try await api.resolve(interaction, with: interaction.resolution(answers))
                }
                refreshList()
            },
            stayAwake: { BackgroundTime.begin("Ответ с дома", expired: $0) },
            report: { [weak self] in self?.actionError = $0 }
        ))
        errands = ErrandBook(stored: UserDefaults.standard.string(forKey: Self.errandsKey))
        outbox = Outbox(source: .init(
            upload: { [weak self] in try await self?.upload($0, thread: $1.threadId) ?? .null },
            send: { [weak self] message in
                guard let self else { return .queued(nil) }
                let result = try await requireAPI().send(message)
                if message.pick != nil, case .sent = result { Task { await self.models.sent(inThread: message.threadId) } }
                return result
            },
            isDelivered: { [weak self] in try await self?.isDelivered($0) ?? false },
            save: { await cache.save(outbox: $0) },
            queueChanged: { [weak self] thread, message in
                if let message, let queue = self?.queue, queue.threadId == thread { queue.add(message) }
                self?.refreshQueue(thread)
            },
            stayAwake: { BackgroundTime.begin("Отправка сообщения") {} }
        ), waitsForRestore: true)
        accessChanged()
    }

    var openThread: ThreadSummary? { timeline.flatMap { store in threads.first { $0.id == store.threadId } } ?? openedOutsideList }
    /// Тред из поиска или только что созданный: в списке его ещё нет.
    private var openedOutsideList: ThreadSummary?

    /// Родитель открытого сабтреда, если он ещё в списке.
    var openParent: ThreadSummary? { openThread?.parentId.flatMap { id in threads.first { $0.id == id } } }

    func project(of thread: ThreadSummary) -> Project? { projects.first { $0.id == thread.projectId } }

    func accessChanged() {
        guard case .signedIn(let next) = sessions.state else {
            shareAccess(nil)
            closeThread()
            realtime?.stop()
            realtime = nil
            listRefresh?.cancel()
            listRefresh = nil
            warmer?.stop()
            warmer = nil
            api = nil
            device = nil
            push.signedOut()
            return
        }
        guard device != next else { return }
        device = next
        shareAccess(next)
        let api = BBAPI(server: next.server, sessions: sessions)
        self.api = api
        let cache = cache
        warmer?.stop()
        warmer = TimelineWarmer(source: .init(
            latest: { try await api.timeline(thread: $0, after: $1) },
            cached: { await cache.timeline(thread: $0) },
            save: { await cache.save(timeline: $0, thread: $1) },
            isOpen: { [weak self] in self?.timeline?.threadId == $0 }
        ))
        let realtime = RealtimeClient { URLSessionSocket(request: try await api.socketRequest()) }
        realtime.onEvent = { [weak self] in self?.handle($0) }
        realtime.onConnect = { [weak self] in self?.connected() }
        // Запрос списка продлит отвергнутую сессию или обнаружит, что телефон отключили.
        realtime.onConnectFailure = { [weak self] in self?.refreshList() }
        self.realtime = realtime
        push.source = .init(
            add: { try await api.addPushDevice(token: $0, label: $1) },
            remove: { try await api.removePushDevice($0) },
            isOnScreen: { [weak self] thread in
                guard let self else { return false }
                return isActive && isChatVisible && timeline?.threadId == thread
            }
        )
        if isActive {
            realtime.start()
            Task { await push.refresh() }
        }
        self.cachedList?.cancel()
        let cachedList = Task {
            await ProtectedData.wait()
            await restoreUnsent()
            takeShared()
            await loadCachedList()
        }
        self.cachedList = cachedList
        restoring?.cancel()
        restoring = Task {
            await cachedList.value
            while !isRestored, !Task.isCancelled {
                // Телефон успели снова заблокировать.
                try? await Task.sleep(for: .seconds(1))
                await ProtectedData.wait()
                await restoreUnsent()
                takeShared()
            }
        }
        refreshList(withProjects: true)
    }

    /// Очередь и черновики прошлого запуска. Пока они не прочитаны, на диск вместо них ничего не ложится, и файлы вложений не убираются.
    private func restoreUnsent() async {
        guard !isRestored, let saved = try? await cache.unsent(), !isRestored, !Task.isCancelled else { return }
        isRestored = true
        drafts.restore(saved.drafts)
        outbox.restore(saved.outbox)
        takeUnsentReplies()
        let files = outbox.messages.flatMap(\.attachments) + drafts.files.values.flatMap(\.self)
        let pending = drafts.pending.values.flatMap(\.self).map(\.id)
        let used = Set(files.map(\.id)).union(pending)
        Task { await AttachmentFiles.removeAll(except: used) }
    }

    /// Забирает присланное из меню «Поделиться» в черновик нового треда. До входа и чтения старых черновиков оно ждёт в общей папке.
    func takeShared() {
        guard isRestored, isActive, device != nil else { return }
        let parcels = SharedInbox().parcels().filter { takenParcels.insert($0.id).inserted }
        guard !parcels.isEmpty else { return }
        for parcel in parcels { drafts.take(parcel, to: Self.newThreadDraft) }
        hasShared = true
    }

    /// Виджеты и уведомления ходят в bb сами, без приложения.
    private func shareAccess(_ device: DeviceCredential?) {
        if SharedAccess().share(device) { WidgetCenter.shared.reloadAllTimelines() }
    }

    func scenePhaseChanged(_ phase: ScenePhase) {
        switch phase {
        case .active:
            guard !isActive else { return }
            isActive = true
            dropOldConnections()
            sessions.renewIfDue()
            realtime?.resume()
            Task { await push.refresh() }
            takeUnsentReplies()
            takeShared()
            isListOutdated = true
            timeline?.reload()
            refreshList(withProjects: true)
            // Сигнал мог пройти мимо, пока приложение спало.
            if let suggestions { Task { await suggestions.refresh() } }
            outbox.wake()
        case .background:
            isActive = false
            sleptAt = .now
            // Запрос, который застанет сон, задержал бы свежий список.
            listRefresh?.cancel()
            listRefresh = nil
            warmer?.stop()
            dictation.interrupt()
            realtime?.suspend()
            timeline?.flush()
            timeline?.markStale()
            drafts.store()
            // Пока приложение было открыто, могли ответить агенту, а виджеты этого не видели.
            [WidgetKind.waiting, WidgetKind.limits].forEach(WidgetCenter.shared.reloadTimelines)
        default:
            break
        }
    }

    /// Пока приложение спало, соединения могли оборваться молча: запрос по такому висит до тайм-аута. Новое открывается за доли секунды.
    /// Нажатие на уведомление приходит раньше, чем приложение становится активным, поэтому вызываем из обоих мест.
    private func dropOldConnections() {
        guard let slept = sleptAt else { return }
        sleptAt = nil
        if Date.now.timeIntervalSince(slept) > 10 { URLSession.bbConnect.flush {} }
    }

    func signOut() {
        sessions.signOut()
        accessChanged()
        cachedList?.cancel()
        restoring?.cancel()
        isRestored = false
        outbox.stop()
        dictation.clear()
        drafts.clear()
        SharedInbox().clear()
        RemoteFiles.clear()
        pages.clear()
        cards.clear()
        mentions.clear()
        tasksAskedAt = .distantPast
        newThreadProject.reset()
        models.clear()
        NewProjectMemory().clear()
        threads = []
        projects = []
        folders = nil
        logos = [:]
        agentLogos = [:]
        askedLogos = []
        logosLoad?.cancel()
        logosLoad = nil
        homeQuestions.clear()
        errands = ErrandBook()
        UserDefaults.standard.removeObject(forKey: Self.errandsKey)
        listUpdatedAt = nil
        hasLoadedList = false
        Task { await cache.clear() }
    }

    /// Заход в чат: по нему лента решает, встать вниз или на начало непрочитанного ответа.
    struct Visit: Equatable {
        var thread = ""
        var number = 0
        var isUnread = false
        /// О непрочитанном узнали уже после захода, когда обновился список.
        var isLate = false
        /// Номер сообщения, на которое вела ссылка.
        var message: Int?
    }

    private(set) var visit = Visit()
    /// Пока на экране список, ответы открытого треда остаются непрочитанными.
    private(set) var isChatVisible = true
    /// Список с диска или из фона: в открытом треде мог появиться ответ, о котором он не знает.
    private var isListOutdated = true

    func chatVisibilityChanged(_ isVisible: Bool) {
        isChatVisible = isVisible
        if !isVisible { place += 1 }
        guard isVisible, let thread = openThread, thread.isUnread else { return }
        enter(thread)
        markRead(thread)
    }

    private func enter(_ thread: ThreadSummary, isLate: Bool = false, message: Int? = nil) {
        // Если агент ещё работает или ждёт ответа, важнее то, что внизу.
        let hasAnswer = thread.activity == .idle || thread.activity == .failed
        visit = Visit(thread: thread.id, number: visit.number + 1, isUnread: thread.isUnread && hasAnswer, isLate: isLate, message: message)
    }

    func open(_ thread: ThreadSummary, message: Int? = nil) {
        // Ответ с дома ещё можно было отменить: дальше человек решает уже в треде.
        let started = homeQuestions.undo(thread.id)
        place += 1
        enter(thread, message: message)
        guard timeline?.threadId != thread.id else { return markRead(thread) }
        timeline?.close()
        queue = nil
        canEditMessages = false
        failedTurn = nil
        guard let api, let realtime else { return }
        openedOutsideList = thread
        let cache = cache
        let store = TimelineStore(threadId: thread.id, source: .init(
            latest: { try await api.timeline(thread: $0, after: $1) },
            older: { try await api.olderTimeline(thread: $0, before: $1) },
            watch: { [weak realtime] in realtime?.watchTimeline(thread: $0, tag: $1) },
            unwatch: { [weak realtime] in realtime?.unwatchTimeline(thread: $0) },
            noteTag: { [weak realtime] in realtime?.noteTimelineTag(thread: $0, tag: $1) },
            cached: { await cache.timeline(thread: $0) },
            save: { await cache.save(timeline: $0, thread: $1) }
        ), hasWarmCopy: warmer?.holds(thread) == true)
        timeline = store
        interactions = InteractionStore(threadId: thread.id, started: started, source: .init(
            load: { try await api.interactions(thread: $0) },
            resolve: { try await api.resolve($0, with: $1) },
            answerDecision: { try await api.answerDecision($0, $1, with: $2) },
            cancel: { try await api.cancel($0) },
            draft: { [weak self] in self?.draft(for: $0) ?? "" },
            keep: { [weak self] in self?.setDraft($0, for: $1) },
            forget: { [weak self] in
                self?.setDraft("", for: $0)
                self?.dictation.discard($0)
            }
        ))
        interactions?.refresh()
        queue = QueueStore(threadId: thread.id, source: .init(
            load: { try await api.queue(thread: $0) },
            send: { [weak self] in try await api.sendQueuedNow($0, isStarting: self?.isStarting($0.threadId) ?? false) },
            delete: { try await api.deleteQueued($0) },
            report: { [weak self] in self?.actionError = $0 }
        ))
        suggestions = SuggestionStore(threadId: thread.id, source: .init(
            load: { try await api.suggestion(thread: $0) },
            request: { try await api.requestSuggestion(thread: $0) },
            dismiss: { try await api.dismiss($1, thread: $0) }
        ))
        Task { await store.open() }
        queue?.refresh()
        refreshDetails()
        markRead(thread)
    }

    /// Тред из списка. Приложение только запустилось: список с диска вот-вот появится, а сервер ответит позже.
    func listed(_ id: String) async -> ThreadSummary? {
        dropOldConnections()
        await cachedList?.value
        return threads.first { $0.id == id }
    }

    /// Тред со страницы плагина или из уведомления: он может быть и в архиве, тогда его нет в списке.
    func thread(_ id: String) async -> ThreadSummary? {
        if let known = await listed(id) { return known }
        do { return try await requireAPI().thread(id) } catch {
            actionError = Self.isGone(error) ? Self.goneThread : (error as? APIError)?.message
            return nil
        }
    }

    private static let goneThread = "Этого треда больше нет"
    private static func isGone(_ error: Error) -> Bool { error as? APIError == .http(status: 404, code: "thread_not_found") }

    /// Из уведомления тред открывается сразу, по сохранённому списку. О новом ответе тот ещё не знает: спрашиваем сервер, пока грузится лента.
    func refreshOpened(_ id: String) async {
        let entered = visit.number
        do {
            let fresh = try await refreshed(id, requireAPI())
            // Успел обновиться весь список, или человек уже ушёл отсюда.
            guard timeline?.threadId == id, visit.number == entered else { return }
            if let index = threads.firstIndex(where: { $0.id == id }) { threads[index] = fresh } else { openedOutsideList = fresh }
            guard isChatVisible else { return }
            if fresh.isUnread { enter(fresh, isLate: true) }
            markRead(fresh)
        } catch {
            guard Self.isGone(error), timeline?.threadId == id else { return }
            closeThread()
            actionError = Self.goneThread
        }
    }

    /// Треды, в которых агент ждёт ответа.
    var waitingThreads: [ThreadSummary] { threads.filter { $0.activity == .waiting && !$0.isHidden }.sorted { $0.updatedAt > $1.updatedAt } }

    /// Блок «Треды» на «Сегодня»: сначала ждущие ответа, потом непрочитанные. Дочерние видны через своего родителя.
    var attentionThreads: [ThreadSummary] {
        let shown = threads.filter { !$0.isHidden && $0.parentId == nil && ($0.activity == .waiting || $0.isUnread) }.sorted { $0.updatedAt > $1.updatedAt }
        return shown.filter { $0.activity == .waiting } + shown.filter { $0.activity != .waiting }
    }

    func closeThread() {
        place += 1
        timeline?.close()
        timeline = nil
        interactions = nil
        suggestions = nil
        openedOutsideList = nil
        queue = nil
        canEditMessages = false
        failedTurn = nil
    }

    // MARK: Отправка

    func draft(for key: String) -> String { drafts.text(for: key) }
    func setDraft(_ text: String, for key: String) { drafts.set(text, for: key) }

    /// Отправляет набранное в поле открытого треда вместе с вложениями.
    func send(_ text: String, steers: Bool = false) {
        guard let timeline else { return }
        let id = timeline.threadId, files = drafts.files[id] ?? []
        post(text, files, steers: steers, to: id, afterSequence: timeline.window?.maxSeq ?? 0)
        // Поправка к отклонённому уходит с задержкой: в пустом поле за это время могли начать новое сообщение.
        if !steers { drafts.set("", for: id) }
        drafts.forget(files, in: id)
    }

    /// Ответ из карточки. Черновик и вложения в поле к нему не относятся и остаются на месте.
    func sendFromCard(_ text: String) {
        guard let timeline else { return }
        post(text, to: timeline.threadId, afterSequence: timeline.window?.maxSeq ?? 0)
    }

    @discardableResult
    private func post(_ text: String, _ files: [Attachment] = [], steers: Bool = false, to id: String, afterSequence: Int) -> Task<Void, Never> {
        // Пока агент работает или ждёт ответа, сервер ставит обычное сообщение в очередь.
        let activity = known(id)?.activity
        return outbox.send(text, attachments: files, steers: steers, expectsQueue: !steers && (activity == .working || activity == .waiting),
                           pick: steers ? nil : models.pick(forThread: id), to: id, afterSequence: afterSequence)
    }

    /// Тред из списка или открытый мимо него.
    private func known(_ id: String) -> ThreadSummary? { threads.first { $0.id == id } ?? (openedOutsideList?.id == id ? openedOutsideList : nil) }

    func fieldAppeared(_ key: String) {
        dictation.fieldAppeared(key)
        // Текст, который не вышло ни сохранить, ни отправить без экрана.
        if let target = DictationTarget(field: key), let result = dictation.take(key) { drafts.add(result.text, separator: " ", to: target.draft) }
    }

    /// Экран закрыли раньше, чем запись стала текстом. Возвращается, когда текст уже на диске.
    private func deliver(_ result: Dictation.Result, from field: String) async -> Bool {
        guard let target = DictationTarget(field: field) else { return false }
        // На заблокированном телефоне текст не сохранить, а запись на нём лежит надёжно.
        await ProtectedData.wait()
        await cachedList?.value
        guard isRestored else { return false }
        // На вопрос агента отвечают в самом треде: обычным сообщением ответ до него не дойдёт.
        if result.sends, let id = target.thread, known(id)?.activity != .waiting, !drafts.isPreparing(id) {
            let seen = await cache.timeline(thread: id)?.maxSeq ?? 0
            guard isRestored else { return false }
            // Как и кнопка в поле: уходит вместе с набранным раньше и вложениями.
            drafts.add(result.text, separator: " ", to: id)
            let text = drafts.text(for: id), files = drafts.files[id] ?? []
            let saving = post(text, files, to: id, afterSequence: seen)
            drafts.sent(text, files, from: id)
            await saving.value
        } else {
            drafts.add(result.text, separator: " ", to: target.draft)
            await drafts.store().value
        }
        return true
    }

    /// Открывать созданный тред или нет, решает экран: человек мог уже уйти.
    /// Новый тред сервер по ключу не узнаёт, поэтому после обрыва сначала ищем, не создался ли он.
    func createThread(_ text: String) async -> ThreadSummary? {
        guard let api, !isCreating else { return nil }
        isCreating = true
        defer { isCreating = false }
        let files = Set((drafts.files[Self.newThreadDraft] ?? []).map(\.id))
        let project = await newThreadProject.settled(for: text)
        do {
            let attachments = try await uploadDrafts(files, to: project)
            let pick = try await models.pick(forProject: project)
            var created: ThreadSummary?
            if let lost = lostCreation, lost.project == project, lost.text == text {
                for thread in try await api.threads() where !lost.known.contains(thread.id) && thread.projectId == project && thread.createdAt > lost.at.addingTimeInterval(-300) {
                    if try await api.timeline(thread: thread.id).rows.contains(where: { $0.userText == text }) { created = thread }
                }
            } else {
                lostCreation = (project, text, .now, Set(threads.map(\.id)))
            }
            let thread: ThreadSummary = if let created { created } else { try await api.createThread(project: project, text: text, attachments: attachments, pick: pick) }
            lostCreation = nil
            models.created()
            newThreadProject.sent()
            errands.send(text, from: pages.brief(at: .now)?.errands ?? [], day: Ru.key(.now))
            saveErrands()
            // Пока тред создавался, в поле могли дописать: стираем только ушедшее.
            drafts.sent(text, attachments, from: Self.newThreadDraft)
            AttachmentFiles.remove(attachments)
            refreshList()
            return thread
        } catch {
            let error = error as? APIError ?? .invalidResponse
            if !error.isTransient { lostCreation = nil }
            actionError = "\(error.message). Сообщение осталось в поле"
            return nil
        }
    }

    // MARK: Новый проект

    func newProject() -> NewProject {
        NewProject(source: .init(
            machines: { [weak self] in try await self?.requireAPI().machines() ?? [] },
            folder: { [weak self] in
                guard let self else { throw APIError.signedOut }
                return try await requireAPI().folder($1, on: $0)
            },
            makeFolder: { [weak self] in try await self?.requireAPI().makeFolder($0) },
            create: { [weak self] in
                guard let self else { throw APIError.signedOut }
                let project = try await requireAPI().createProject($0, at: $1)
                await add(project)
                return project
            },
            projects: { [weak self] in self?.projects ?? [] }
        ))
    }

    /// Созданный проект виден сразу, не дожидаясь списка с сервера.
    private func add(_ project: Project) async {
        addedProjects += 1
        projects = projects.filter { $0.id != project.id } + [project]
        await cache.save(projects: projects)
        refreshList(withProjects: true)
    }

    // MARK: Файлы

    /// Грузит то, что было в поле при отправке: прикреплённое позже уйдёт со следующим сообщением.
    private func uploadDrafts(_ ids: Set<String>, to project: String) async throws -> [Attachment] {
        let key = Self.newThreadDraft
        for draft in drafts.files[key] ?? [] where ids.contains(draft.id) && draft.uploaded?["sourceProjectId"]?.string != project {
            drafts.uploaded(draft.id, try await upload(draft, project: project), in: key)
        }
        return (drafts.files[key] ?? []).filter { ids.contains($0.id) }
    }

    private func upload(_ attachment: Attachment, thread id: String) async throws -> JSONValue {
        // Список после запуска мог ещё не загрузиться: подождём его, а не потеряем сообщение.
        guard let thread = known(id) else {
            throw hasLoadedList ? APIError.http(status: 404, code: "thread_not_found") : .network
        }
        return try await upload(attachment, project: thread.projectId ?? Self.personalProject)
    }

    private func upload(_ attachment: Attachment, project: String) async throws -> JSONValue {
        guard FileManager.default.fileExists(atPath: attachment.file.path) else { throw APIError.http(status: 400, code: "file_missing") }
        return try await requireAPI().upload(attachment, project: project)
    }

    /// Копия файла из ленты на телефоне: из неё и миниатюра, и просмотр.
    func localCopy(of file: RemoteFile) async throws -> URL {
        if let known = RemoteFiles.known(file), RemoteFiles.isCurrent(known, for: file) { return known }
        return try await freshCopy(of: file)
    }

    /// Картинка из вопроса, готовая для системного просмотра.
    func localCopy(of picture: PendingInteraction.Picture) async throws -> URL {
        let file = try await localCopy(of: RemoteFile(place: .question, path: picture.id))
        guard let url = await RemoteFiles.picture(file, title: picture.title) else { throw PictureGallery.Broken() }
        return url
    }

    /// Файл по ссылке из чата мог измениться, поэтому берём его заново, а сохранённый только без сети.
    func freshCopy(of file: RemoteFile) async throws -> URL {
        do { return try await RemoteFiles.save(try await requireAPI().content(of: file), for: file) } catch let error as APIError where error.isTransient {
            if let known = RemoteFiles.known(file) { return known }
            throw error
        }
    }

    func title(ofThread id: String) -> String? { threads.first { $0.id == id }?.title }

    var chatNames: ChatNames {
        ChatNames(thread: { [self] in title(ofThread: $0) ?? mentions.threads[$0] },
                  project: { [self] id in projects.first { $0.id == id }?.name },
                  task: { [self] key in pages.board?.tasks.first { $0.key == key } },
                  pull: { [self] in mentions.pulls[$0] })
    }

    /// Названия, которых нет под рукой, и свежие статусы задач.
    func loadMentions(_ found: [Mention]) {
        mentions.load(found.filter { if case .thread(let id, _) = $0 { title(ofThread: id) == nil } else { true } })
        let keys = found.compactMap { if case .task(let key, _) = $0 { key } else { nil } }
        guard !keys.isEmpty, pages.board?.knows(anyOf: keys) != false, Date.now.timeIntervalSince(tasksAskedAt) > 120 else { return }
        tasksAskedAt = .now
        Task { await pages.loadBoard() }
    }
    func task(key: String) async throws -> TaskItem? { try await requireAPI().task(key: key) }
    var server: URL? { device?.server }

    private func requireAPI() throws -> BBAPI {
        guard let api else { throw APIError.signedOut }
        return api
    }

    private func isDelivered(_ message: OutgoingMessage) async throws -> Bool {
        let api = try requireAPI()
        if try await api.queue(thread: message.threadId).contains(where: { $0.text == message.queueText }) { return true }
        let window = try await api.timeline(thread: message.threadId)
        return (window.rows + window.pendingSteers).contains { row in
            // Отправленное из закрытого чата знает ленту только по копии с диска: такое же давнее сообщение не наше.
            row.sourceSeqEnd > message.afterSequence && row.userText == message.text && row.moment.map { $0 > message.createdAt.addingTimeInterval(-60) } ?? true
        }
    }

    // MARK: Очередь

    func refreshQueue(_ thread: String) {
        guard queue?.threadId == thread else { return }
        queue?.refresh()
    }

    func sendNow(_ message: QueuedMessage) { Task { [queue] in await queue?.sendNow(message) } }
    func deleteQueued(_ message: QueuedMessage) { Task { [queue] in await queue?.delete(message) } }

    /// Пока ход только запускается, вклиниться в него нельзя.
    private func isStarting(_ id: String) -> Bool {
        guard let thread = openThread, thread.id == id else { return false }
        return ["starting", "provisioning"].contains(thread.raw["runtime"]?["displayStatus"]?.string ?? thread.raw["status"]?.string)
    }

    // MARK: Правка

    private func refreshDetails() {
        guard let api, let id = timeline?.threadId else { return }
        detailsAsked += 1
        let number = detailsAsked
        Task { [weak self] in
            // Ответ на прошлый запрос вернул бы кнопку, которую уже нажали.
            guard let thread = try? await api.thread(id), let self, timeline?.threadId == id, number == detailsAsked else { return }
            canEditMessages = thread.raw["canEditMessages"]?.bool == true
            failedTurn = FailedTurn(thread.raw["failedTurn"])
        }
    }

    enum EditResult { case saved, failed, gone }

    func save(_ edit: MessageEdit, text: String) async -> EditResult {
        do {
            let api = try requireAPI()
            do { try await api.save(edit, text: text) } catch APIError.http(status: 409, _) where edit.queuedId == nil {
                // Правка сама останавливает агента, и его последние события могут её сбить. Повтор с тем же operationId безопасен.
                try await Task.sleep(for: .seconds(1))
                try await api.save(edit, text: text)
            }
            if edit.queuedId == nil, timeline?.threadId == edit.threadId { timeline?.reload() }
            refreshQueue(edit.threadId)
            return .saved
        } catch APIError.http(let status, _) where edit.queuedId != nil && [404, 409].contains(status) {
            return lost(edit)
        } catch APIError.http(status: 409, _) {
            actionError = "Не получилось изменить. Отправьте текст новым сообщением"
        } catch {
            actionError = (error as? APIError)?.message
        }
        return .failed
    }

    /// Держит сообщение в очереди, пока его правят. Возвращает false, если оно успело уйти.
    func hold(_ edit: MessageEdit) async -> Bool {
        guard let id = edit.queuedId, let api else { return true }
        while !Task.isCancelled {
            do { try await api.holdQueued(id, thread: edit.threadId) } catch APIError.http(let status, _) where [404, 409].contains(status) {
                // Правку как раз сохраняют или закрыли: сообщение могло уйти уже с ней.
                if Task.isCancelled { break }
                _ = lost(edit)
                return false
            } catch {}
            try? await Task.sleep(for: .seconds(30))
        }
        Task {
            try? await api.releaseQueued(id, thread: edit.threadId)
            refreshQueue(edit.threadId)
        }
        return true
    }

    private func lost(_ edit: MessageEdit) -> EditResult {
        actionError = "Сообщение уже ушло или изменилось. Правка осталась в поле"
        refreshQueue(edit.threadId)
        return .gone
    }

    // MARK: Продолжение

    static let continueText = "Продолжай"

    func retry(_ turn: FailedTurn) {
        guard let api, let id = timeline?.threadId, continuing == nil else { return }
        continuing = id
        Task {
            do {
                try await api.retry(turn, thread: id)
                if timeline?.threadId == id { failedTurn = nil }
            } catch APIError.http(_, "no_failed_turn"), APIError.http(_, "retry_already_queued") {
                // Уже продолжили с другого устройства.
            } catch {
                actionError = (error as? APIError)?.message
            }
            continuing = nil
            refreshDetails()
            refreshQueue(id)
            refreshList()
        }
    }

    /// После ручной остановки повторять серверу нечего: просим агента сообщением. Черновик и его вложения остаются в поле.
    func sendContinue() {
        guard let timeline else { return }
        outbox.send(Self.continueText, pick: models.pick(forThread: timeline.threadId), to: timeline.threadId, afterSequence: timeline.window?.maxSeq ?? 0)
    }

    // MARK: Действия с тредом

    func stop(_ thread: ThreadSummary) { perform(.stop, on: thread, fields: [:]) }

    func setPinned(_ isPinned: Bool, _ thread: ThreadSummary) {
        perform(isPinned ? .pin : .unpin, on: thread, fields: ["pinnedAt": isPinned ? Self.now : .null])
    }

    func setUnread(_ thread: ThreadSummary) { perform(.unread, on: thread, fields: ["lastReadAt": .null]) }

    func markRead(_ thread: ThreadSummary) {
        guard thread.isUnread else { return }
        // Отметка о прочтении не стоит сообщения об ошибке: список сам вернёт правду.
        perform(.read, on: thread, fields: ["lastReadAt": thread.raw["latestAttentionAt"] ?? Self.now], isQuiet: true)
    }

    func archive(_ thread: ThreadSummary) { Task { await remove(thread) { try await $0.perform(.archive, thread: thread.id) } } }

    func hasSubthreads(_ thread: ThreadSummary) async -> Bool? {
        do { return try await requireAPI().hasSubthreads(thread.id) } catch {
            actionError = (error as? APIError)?.message
            return nil
        }
    }

    func delete(_ thread: ThreadSummary, withSubthreads: Bool) {
        let ids = PendingArchive.family(of: thread.id, in: threads)
        Task {
            let isDeleted = await remove(thread) { try await $0.delete(thread: thread.id, withSubthreads: withSubthreads) }
            // Открытого треда больше нет: на его месте дом.
            if isDeleted, let open = timeline?.threadId, ids.contains(open) { closeThread() }
        }
    }

    /// Убирает тред с сабтредами из списка сразу, а если сервер отказал, возвращает.
    @discardableResult private func remove(_ thread: ThreadSummary, _ call: (BBAPI) async throws -> Void) async -> Bool {
        guard let api else { return false }
        let ids = PendingArchive.family(of: thread.id, in: threads)
        let removed = threads.filter { ids.contains($0.id) }
        pendingArchive.begin(ids)
        withAnimation(.smooth(duration: 0.25)) { threads.removeAll { ids.contains($0.id) } }
        defer { refreshList() }
        do {
            try await call(api)
            pendingArchive.confirm(ids)
            return true
        } catch {
            pendingArchive.forget(ids)
            // Не вышло — строка возвращается, даже если сети нет и список не перечитать.
            let shown = Set(threads.map(\.id))
            withAnimation(.smooth(duration: 0.25)) { threads += removed.filter { !shown.contains($0.id) } }
            actionError = (error as? APIError)?.message
            return false
        }
    }

    func rename(_ thread: ThreadSummary, to title: String) {
        let title = title.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !title.isEmpty, title != thread.title else { return }
        change(thread, ["title": .string(title)]) { try await $0.update(thread: thread.id, ["title": .string(title)]) }
    }

    func regenerateTitle(_ thread: ThreadSummary) {
        change(thread, ["title": "Придумываю название…"]) { try await $0.regenerateTitle(thread: thread.id) }
    }

    func setParentNotifications(_ value: ThreadSummary.ParentNotifications, _ thread: ThreadSummary) {
        let fields: [String: JSONValue] = ["parentNotifications": .string(value.rawValue)]
        change(thread, fields) { try await $0.update(thread: thread.id, fields) }
    }

    /// Показывает новые поля сразу, а если сервер отказал, возвращает прежние.
    private func change(_ thread: ThreadSummary, _ fields: [String: JSONValue], isQuiet: Bool = false, _ call: @escaping (BBAPI) async throws -> Void) {
        guard let api else { return }
        let shown = known(thread.id) ?? thread
        let edit = pendingEdits.begin(fields, on: shown)
        show(shown.with(fields))
        Task {
            do {
                try await call(api)
                pendingEdits.save(edit)
            } catch {
                if isQuiet {
                    pendingEdits.forget([edit])
                } else {
                    if let old = pendingEdits.cancel(edit) { show(old) }
                    actionError = (error as? APIError)?.message
                }
            }
            // Тред из поиска или архива в общий список не попадает.
            if !isQuiet, openedOutsideList?.id == thread.id, let fresh = try? await refreshed(thread.id, api), openedOutsideList?.id == thread.id { openedOutsideList = fresh }
            refreshList()
        }
    }

    private func show(_ thread: ThreadSummary) {
        if let index = threads.firstIndex(where: { $0.id == thread.id }) { threads[index] = thread }
        if openedOutsideList?.id == thread.id { openedOutsideList = thread }
    }

    /// Свежий тред с сервера вместе с правками, которых тот ещё не знает.
    private func refreshed(_ id: String, _ api: BBAPI) async throws -> ThreadSummary {
        let saved = pendingEdits.saved
        let fresh = try await api.thread(id)
        pendingEdits.learn([fresh])
        return pendingEdits.shown(fresh, knowing: saved)
    }

    func unarchive(_ thread: ThreadSummary) async throws {
        try await requireAPI().perform(.unarchive, thread: thread.id)
        pendingArchive.forget([thread.id])
        refreshDetails()
        refreshList()
    }

    func archivedThreads() async throws -> [ThreadSummary] { try await requireAPI().threads(archived: true) }
    func search(_ query: String) async throws -> SearchResults { try await requireAPI().search(query) }

    private static var now: JSONValue { .int(Int(Date.now.timeIntervalSince1970 * 1000)) }

    private func perform(_ action: BBAPI.ThreadAction, on thread: ThreadSummary, fields: [String: JSONValue], isQuiet: Bool = false) {
        change(thread, fields, isQuiet: isQuiet) { try await $0.perform(action, thread: thread.id) }
    }

    /// Вопросы ждущих тредов для дома и «Сегодня».
    func loadQuestions() async {
        guard api != nil else { return }
        await homeQuestions.load(waitingThreads.map(\.id))
    }

    /// Кладёт готовый текст в поле нового треда: к написанному добавляет с новой строки.
    func take(_ errand: TodayBrief.Errand, into field: String) -> String {
        errands.take(errand)
        saveErrands()
        return ErrandBook.adding(errand.text, to: field)
    }

    /// Стёртое поручение больше не взято: похожее на него в поле его не заменяет.
    func errandsChanged(in field: String) {
        guard let known = pages.brief(at: .now)?.errands, errands.settle(known, field: field) else { return }
        saveErrands()
    }

    private func saveErrands() { UserDefaults.standard.set(errands.stored, forKey: Self.errandsKey) }

    /// Проекты, папки и иконки перечитываются по просьбе, а без неё изредка.
    func refreshList(withProjects: Bool = false) {
        if withProjects { projectsRefresh.need() }
        guard let api else { return }
        guard listRefresh == nil else {
            listIsStale = true
            return
        }
        listRefresh = Task { [weak self] in
            await self?.loadList(api)
            // События о тредах идут пачками, список достаточно перечитать раз в секунду.
            try? await Task.sleep(for: .seconds(1))
            guard !Task.isCancelled, let self else { return }
            listRefresh = nil
            if listIsStale {
                listIsStale = false
                refreshList()
            }
        }
    }

    /// Список потянули: кружок крутится, пока не закончится загрузка, начатая уже после этого.
    func reloadList() async {
        let target = listLoads.started + 1
        refreshList(withProjects: true)
        while listLoads.finished < target, listRefresh != nil, !Task.isCancelled { try? await Task.sleep(for: .milliseconds(50)) }
    }

    private func loadList(_ api: BBAPI) async {
        listLoads.started += 1
        let number = listLoads.started
        defer { listLoads.finished = max(listLoads.finished, number) }
        let added = addedProjects, knownFolders = folders, asksProjects = projectsRefresh.begin(at: .now)
        var hasProjects = !asksProjects
        defer { if !hasProjects { projectsRefresh.failed(at: .now) } }
        do {
            async let nextProjects = asksProjects ? try? api.projects() : nil
            async let nextFolders = asksProjects ? try? api.folders(known: knownFolders) : nil
            let asked = Date.now
            let archived = pendingArchive.confirmed, saved = pendingEdits.saved
            let loaded = try await api.threads()
            guard !Task.isCancelled else { return }
            pendingArchive.forget(archived)
            let changed = await ThreadSummary.changes(in: loaded.filter { !pendingArchive.hides($0.id) }, since: threads)
            guard !Task.isCancelled else { return }
            pendingEdits.forget(saved)
            pendingEdits.learn(loaded)
            // Пока сравнивали, тред могли смахнуть или изменить.
            let next = (changed ?? loaded).filter { !pendingArchive.hides($0.id) }.map { pendingEdits.shown($0) }
            let shown = openThread
            if changed != nil { threads = next }
            if failedTurn != nil || next.contains(where: { $0.id == timeline?.threadId && $0.activity == .failed }) { refreshDetails() }
            listError = nil
            hasLoadedList = true
            listUpdatedAt = .now
            if let timeline, let thread = next.first(where: { $0.id == timeline.threadId }), isActive, isChatVisible {
                // Этот ответ уже показали и отметили, просто список запросили раньше отметки.
                let isSeen = shown.map { $0.id == thread.id && !$0.isUnread && $0.updatedAt >= thread.updatedAt } ?? false
                if isListOutdated, thread.isUnread, !isSeen { enter(thread, isLate: true) }
                markRead(thread)
            }
            isListOutdated = false
            if isActive { warmer?.warm(next) }
            await push.clear(Set(next.filter { !$0.isUnread }.map(\.id)), deliveredBefore: asked)
            loadAgentLogos(api)
            await cache.save(threads: next)
            // Список, который запросили до создания проекта, о нём не знает.
            let projects = await nextProjects, answer = await nextFolders
            guard !Task.isCancelled else { return }
            if asksProjects { hasProjects = projects != nil && answer?.isWhole == true }
            if let projects, added == addedProjects, projects != self.projects {
                self.projects = projects
                await cache.save(projects: projects)
            }
            if let folders = answer?.value, folders != self.folders {
                show(folders)
                await cache.save(folders: folders)
            }
        } catch let error as APIError {
            listError = error
        } catch {}
    }

    private func show(_ next: ProjectFolders) {
        if next.icons != folders?.icons { logos = next.icons.compactMapValues { Self.logo($0) } }
        folders = next
    }

    private static func logo(_ icon: String) -> UIImage? { ProjectFolders.picture(icon).flatMap(IconPicture.image) }

    /// Сохранённые с прошлого раза логотипы тоже перечитываем: их могли сменить.
    private func loadAgentLogos(_ api: BBAPI) {
        let new = Set(threads.compactMap(\.providerId)).subtracting(askedLogos).filter { UIImage(named: "provider-" + $0) == nil }
        guard !new.isEmpty, logosLoad == nil else { return }
        askedLogos.formUnion(new)
        logosLoad = Task { [weak self] in
            let loaded = try? await api.agentLogos(new)
            guard !Task.isCancelled, let self else { return }
            logosLoad = nil
            guard let loaded else {
                askedLogos.subtract(new)
                return
            }
            show(loaded)
            await cache.save(agentLogos: agentLogos.values.map { $0.logo })
        }
    }

    private func show(_ next: [AgentLogo]) {
        for logo in next where agentLogos[logo.id]?.logo != logo {
            if let image = IconPicture.image(logo.data) { agentLogos[logo.id] = (image, logo) }
        }
    }

    private func loadCachedList() async {
        let projects = await cache.projects(), folders = await cache.folders(), cached = await cache.threads()
        let savedLogos = await cache.agentLogos()
        guard !Task.isCancelled else { return }
        if self.projects.isEmpty, let projects { self.projects = projects }
        if self.folders == nil, let folders { show(folders) }
        show(savedLogos.filter { agentLogos[$0.id] == nil })
        guard !hasLoadedList, let cached else { return }
        threads = cached
        listUpdatedAt = await cache.threadsDate()
    }

    /// Набранное в уведомлении не ушло: возвращаем его в поле ввода, рядом с тем, что там уже было.
    func takeUnsentReplies() {
        guard isActive, isRestored, !push.unsent.isEmpty else { return }
        for (thread, text) in push.takeUnsent() { drafts.add(text, separator: "\n", to: thread) }
        drafts.store()
    }

    private func connected() {
        refreshList(withProjects: true)
        Task { await push.refresh() }
        outbox.wake()
        dictation.wake()
        interactions?.refresh()
        refreshDetails()
        if timeline?.window == nil || timeline?.error != nil { timeline?.reload() }
    }

    private func handle(_ event: RealtimeEvent) {
        switch event {
        case .timeline(let id, let payload):
            guard timeline?.threadId == id else { return }
            timeline?.receive(payload)
        case .threadsChanged, .projectsChanged:
            refreshList(withProjects: event == .projectsChanged)
            if let timeline { refreshQueue(timeline.threadId) }
            interactions?.refresh()
        case .plugin(ProjectFolders.plugin, _, _):
            refreshList(withProjects: true)
        case .plugin("today", "changed", _):
            Task { await pages.refreshToday() }
        case .plugin(let id, let channel, let payload):
            guard id == Suggestion.plugin, channel == Suggestion.changed, let suggestions, payload["threadId"]?.string == suggestions.threadId else { return }
            Task { await suggestions.refresh() }
        }
    }
}

/// Немного времени в фоне, чтобы начатое успело закончиться.
private final class BackgroundTime {
    private var id = UIBackgroundTaskIdentifier.invalid

    /// Возвращает, чем закончить. `expired` вызывается, если система отнимает время раньше.
    static func begin(_ name: String, expired: @escaping () -> Void) -> () -> Void {
        let time = BackgroundTime()
        time.id = UIApplication.shared.beginBackgroundTask(withName: name) {
            expired()
            time.end()
        }
        return { time.end() }
    }

    private func end() {
        guard id != .invalid else { return }
        UIApplication.shared.endBackgroundTask(id)
        id = .invalid
    }
}
