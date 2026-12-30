import Foundation

nonisolated enum APIError: Error, Hashable, Sendable {
    case network
    /// Компьютер с bb выключен или не в сети: шлюз отвечает 503.
    case serverOffline
    case signedOut
    case http(status: Int, code: String?)
    case invalidResponse
}

/// Плагин отказал и объяснил почему: «Это не выгрузка тренировок из Hevy».
nonisolated struct PluginRefusal: Error { let message: String }

nonisolated extension PluginRefusal {
    /// Почему bb не запустил агента. Сервер пишет по-английски и с кодом: «HTTP 409: This project checkout has no usable git branch.»
    init(delegation raw: String) {
        let reason = raw.replacing(/^HTTP \d+:\s/, with: "")
        message = switch reason {
        case "This project checkout has no usable git branch.": "В папке проекта нет git-репозитория с коммитами, поэтому агенту не создать рабочую копию"
        case "This project checkout could not be inspected.": "Не получилось проверить папку проекта на компьютере"
        default: "Агент не запустился: \(reason)"
        }
    }
}

/// Сервисы, в которые входят со страницы «Сегодня».
nonisolated enum TodayService: String, Sendable { case finance, pro }

/// Чтение API bb через шлюз. Каждый запрос несёт cookie сессии; отказ один раз лечится продлением.
final class BBAPI {
    let server: URL
    private let sessions: SessionKeeper
    private let urlSession: URLSession

    init(server: URL, sessions: SessionKeeper, urlSession: URLSession = .bbConnect) {
        self.server = server
        self.sessions = sessions
        self.urlSession = urlSession
    }

    func threads(archived: Bool = false, limit: Int = 1000) async throws -> [ThreadSummary] {
        let json = try await get("threads", ["archived": String(archived), "limit": String(limit)])
        guard let items = json.array else { throw APIError.invalidResponse }
        return await Self.summaries(items)
    }

    @concurrent private nonisolated static func summaries(_ items: [JSONValue]) async -> [ThreadSummary] { items.compactMap(ThreadSummary.init) }

    func thread(_ id: String) async throws -> ThreadSummary {
        guard let thread = ThreadSummary(try await get("threads/\(id)")) else { throw APIError.invalidResponse }
        return thread
    }

    func projects() async throws -> [Project] {
        // Без includePersonal сервер не отдаёт «Без проекта».
        (try await get("projects", ["includePersonal": "true"]).array ?? []).compactMap(Project.init)
    }

    // MARK: Новый проект
    // Машину сервер ждёт до 30 секунд и сам говорит, что она не ответила.

    func machines() async throws -> [Machine] {
        (try await get("hosts").array ?? []).compactMap(Machine.init)
    }

    func folder(_ path: String?, on machine: String) async throws -> RemoteFolder {
        let json = try await request("GET", "hosts/\(machine)/directory", query: path.map { ["path": $0] } ?? [:], timeout: 45, accepts: .codes)
        guard let folder = RemoteFolder(json) else { throw APIError.invalidResponse }
        return folder
    }

    func makeFolder(_ target: ProjectSource) async throws {
        _ = try await request("POST", "files/mkdir", body: .json(["hostId": .string(target.machine), "path": .string(target.path)]), timeout: 45, accepts: .codes)
    }

    /// Если папка уже занята, сервер молча отдаёт её прежний проект.
    func createProject(_ name: String, at source: ProjectSource) async throws -> Project {
        let json = try await request("POST", "projects", body: .json([
            "name": .string(name), "source": ["type": "local_path", "hostId": .string(source.machine), "path": .string(source.path)],
        ]), timeout: 45, accepts: .codes)
        guard let project = Project(json) else { throw APIError.invalidResponse }
        return project
    }

    /// Раскладка, иконки и настоящие даты из плагина «Папки проектов». Без плагина список обходится проектами.
    /// Если не пришли иконки или даты, остаются прежние, а `isWhole` говорит, что спросить нужно ещё раз.
    func folders(known: ProjectFolders?) async throws -> (value: ProjectFolders?, isWhole: Bool) {
        async let layout = rpc(ProjectFolders.plugin, "layout_get")
        async let nextIcons = try? rpc(ProjectFolders.plugin, "icons_get")
        async let nextActivity = try? rpc(ProjectFolders.plugin, "activity_get")
        let icons = await nextIcons, activity = await nextActivity
        let raw: JSONValue = ["layout": try await layout, "icons": icons ?? known?.raw["icons"] ?? [:], "activity": activity ?? known?.raw["activity"] ?? [:]]
        return (await Self.folders(raw), icons != nil && activity != nil)
    }

    @concurrent private nonisolated static func folders(_ raw: JSONValue) async -> ProjectFolders? { ProjectFolders(raw) }

    func warmDetection() async throws { _ = try await rpc(ProjectFolders.plugin, "detect_warm") }

    /// К какому проекту относится текст нового треда. Отвечает быстрая модель на сервере.
    func detectProject(_ text: String) async throws -> ProjectDetection {
        ProjectDetection(try await rpc(ProjectFolders.plugin, "detect", ["text": .string(text)]))
    }

    /// Логотипы этих агентов. Чей не загрузился, останется с обычным значком.
    func agentLogos(_ ids: Set<String>) async throws -> [AgentLogo] {
        var logos: [AgentLogo] = []
        for agent in try await get("system/providers").array ?? [] {
            guard let id = agent["id"]?.string, ids.contains(id), agent["logoUrl"]?.string != nil,
                  let picture = try? await data("system/providers/\(id)/logo"), let logo = AgentLogo(agent: agent, data: picture) else { continue }
            logos.append(logo)
        }
        return logos
    }

    func search(_ query: String) async throws -> SearchResults {
        // Больше 50 на группу сервер не отдаёт.
        SearchResults(try await get("threads/search", ["query": query, "limitPerGroup": "50"]))
    }

    // MARK: Вопросы агента

    /// То, на чём остановился агент, старшее первым.
    func interactions(thread id: String) async throws -> [PendingInteraction] {
        (try await get("threads/\(id)/interactions").array ?? []).compactMap(PendingInteraction.init)
    }

    func resolve(_ interaction: PendingInteraction, with resolution: JSONValue) async throws {
        _ = try await post("\(Self.path(interaction))/\(interaction.route.rawValue)", resolution)
    }

    /// Ответ на вопрос плагина «Решения». Плагин принимает его только от владельца, поэтому запрос идёт
    /// с адресом сервера в Origin, как со страницы самого bb; потом закрываем карточку в треде.
    func answerDecision(_ id: String, _ interaction: PendingInteraction, with answer: JSONValue) async throws {
        let body: JSONValue = ["id": .string(id), "answer": answer, "card": true]
        let json = try await request("POST", "plugins/ask-owner/http/answer", body: .json(body), headers: ["Origin": origin])
        guard json["ok"]?.bool == true else { throw APIError.invalidResponse }
        // Плагин мог закрыть карточку сам, тогда отвечать уже некому.
        _ = try? await post("\(Self.path(interaction))/respond", ["value": answer])
    }

    /// Ответ со страницы «Решения»: карточку в треде плагин закроет сам.
    func answer(_ decision: Decision, with answer: JSONValue) async throws {
        let json = try await request("POST", "plugins/ask-owner/http/answer", body: .json(["id": .string(decision.id), "answer": answer]), headers: ["Origin": origin])
        guard json["ok"]?.bool == true else { throw APIError.invalidResponse }
    }

    func cancel(_ interaction: PendingInteraction) async throws {
        _ = try await request("POST", "\(Self.path(interaction))/cancel")
    }

    private static func path(_ interaction: PendingInteraction) -> String { "threads/\(interaction.threadId)/interactions/\(interaction.id)" }

    private var origin: String { ServerAddress.header(server) }

    // MARK: Страницы плагинов

    func today(_ scope: TodayBrief.Scope, day: String) async throws -> TodayBrief {
        TodayBrief(try await rpc("today", "overview", ["scope": .string(scope.rawValue), "today": .string(day), "zone": .string(TimeZone.current.identifier)]))
    }

    /// Еду и деньги плагин сам спрашивает у других сервисов, это бывает долго.
    func today(_ source: TodaySection.Source, _ scope: TodayBrief.Scope, day: String, isFresh: Bool) async throws -> TodaySection {
        TodaySection(try await rpc("today", "section", ["source": .string(source.rawValue), "scope": .string(scope.rawValue), "today": .string(day), "force": .bool(isFresh)], timeout: 60))
    }

    func mark(_ promise: TodayBrief.Promise, done: Bool) async throws -> Set<String> {
        let json = try await rpc("today", "promiseDone", ["who": .string(promise.who), "what": .string(promise.what), "done": .bool(done)])
        return Set((json["done"]?.array ?? []).compactMap(\.string))
    }

    /// Забирает сон из P.R.O. сейчас и возвращает, сколько ночей пришло.
    func syncSleep() async throws -> Int { try await explained("today", "syncSleep", [:])["count"]?.int ?? 0 }

    func importWorkouts(_ csv: String) async throws { _ = try await explained("today", "importHealth", ["kind": "workouts", "text": .string(csv)]) }

    /// Адрес входа в сервис. После входа он вернёт браузер на страницу bb.
    func connect(_ service: TodayService) async throws -> URL {
        var origin = URLComponents()
        (origin.scheme, origin.host, origin.port) = (server.scheme, server.host(), server.port)
        let json = try await explained("today", "connect", ["service": .string(service.rawValue), "origin": .string(origin.string ?? "")])
        guard let url = json["url"]?.string.flatMap(URL.init(string:)), url.scheme?.lowercased() == "https" else { throw APIError.invalidResponse }
        return url
    }

    /// Аватарка канала из дайджеста.
    func channelAvatar(_ handle: String) async throws -> Data { try await data("plugins/today/http/avatar", ["channel": handle]) }

    func buildBrief(_ scope: TodayBrief.Scope) async throws { _ = try await rpc("today", "build", ["scope": .string(scope.rawValue)]) }

    func decisions() async throws -> DecisionList { DecisionList(try await rpc("ask-owner", "list")) }

    func taskBoard() async throws -> TaskBoard {
        async let projects = rpc("tasks", "listProjects", [:])
        async let tasks = rpc("tasks", "listAllTasks", ["sort": "manual"])
        async let meta = try? rpc("tasks", "listTaskCardMeta", [:])
        return try await TaskBoard(projects: projects, tasks: tasks, meta: meta)
    }

    func threads(of task: TaskItem) async throws -> [TaskThread] {
        (try await rpc("tasks", "listTaskThreads", ["taskId": .string(task.id)])["taskThreads"]?.array ?? []).compactMap(TaskThread.init)
    }

    /// Номер последнего открытого PR задачи.
    func pull(of task: TaskItem) async throws -> Int? {
        (try await rpc("tasks", "listTaskPullRequests", ["taskId": .string(task.id)])["pullRequests"]?.array ?? [])
            .filter { ["open", "draft"].contains($0["state"]?.string ?? "") }.compactMap { $0["number"]?.int }.max()
    }

    func taskPresets() async throws -> [TaskPreset] { (try await rpc("tasks", "listPresets")["presets"]?.array ?? []).compactMap(TaskPreset.init) }

    func update(_ task: TaskItem, _ change: TaskChange) async throws -> TaskItem {
        try Self.task(try await rpc("tasks", "updateTask", .object(change.fields.merging(["taskId": .string(task.id), "authorName": "You"]) { $1 })))
    }

    func createTask(_ title: String, text: String, project: String) async throws -> TaskItem {
        try Self.task(try await rpc("tasks", "createTask", ["projectId": .string(project), "title": .string(title), "description": .string(text), "status": "todo"]))
    }

    /// Запускает агента и возвращает тред, в котором он работает.
    func delegate(_ task: TaskItem, to preset: TaskPreset) async throws -> String {
        do {
            let json = try await explained("tasks", "delegate", ["taskId": .string(task.id), "presetId": .string(preset.id)])
            guard let thread = json["threadId"]?.string else { throw APIError.invalidResponse }
            return thread
        } catch let refusal as PluginRefusal {
            throw PluginRefusal(delegation: refusal.message)
        }
    }

    private static func task(_ json: JSONValue) throws -> TaskItem {
        guard json["ok"]?.bool == true, let task = json["task"].flatMap(TaskItem.init) else { throw APIError.invalidResponse }
        return task
    }

    func usageLimits() async throws -> [UsageLimit] {
        (try await rpc("usage-pace", "providerLimits", timeout: 60)["limits"]?.array ?? []).compactMap(UsageLimit.init)
    }

    /// Записей тысячи, разбираем их вне главного потока.
    func usageRecords() async throws -> [UsageRecord] { await Self.records(try await rpc("usage-pace", "dashboard", timeout: 60)) }
    @concurrent private nonisolated static func records(_ json: JSONValue) async -> [UsageRecord] { (json["records"]?.array ?? []).compactMap(UsageRecord.init) }

    // MARK: Виджеты

    func widgets() async throws -> [WidgetInfo] { WidgetInfo.list(try await rpc("widgets", "list")) }

    /// Плагин запускает код виджета, а тот может ждать чужие сайты.
    func widget(_ id: String, isFresh: Bool = false) async throws -> WidgetPayload {
        try Self.payload(try await rpc("widgets", "render", ["id": .string(id), "force": .bool(isFresh)], timeout: 60))
    }

    func act(on widget: String, _ mark: WidgetFace.Check) async throws -> WidgetPayload {
        try Self.payload(try await rpc("widgets", "act", ["id": .string(widget), "action": .string(mark.action), "args": mark.args], timeout: 60))
    }

    /// Поручает агенту новый виджет или правку готового и возвращает тред.
    func makeWidget(_ text: String, id: String?) async throws -> String {
        var input: [String: JSONValue] = ["text": .string(text)]
        input["id"] = id.map(JSONValue.string)
        guard let thread = try await rpc("widgets", "make", .object(input), timeout: 60)["threadId"]?.string else { throw APIError.invalidResponse }
        return thread
    }

    func removeWidget(_ id: String) async throws { _ = try await rpc("widgets", "remove", ["id": .string(id)]) }

    private static func payload(_ json: JSONValue) throws -> WidgetPayload {
        guard let payload = WidgetPayload(json) else { throw APIError.invalidResponse }
        return payload
    }

    // MARK: Отправка

    /// В архивный тред bb не пишет. Раз человек туда ответил, тред ему снова нужен: возвращаем и отправляем ещё раз.
    /// Ключ тот же: отказов сервер по нему не помнит.
    func send(_ message: OutgoingMessage) async throws -> SendResult {
        do { return try await deliver(message) } catch APIError.http(_, "archived") {
            try await perform(.unarchive, thread: message.threadId)
            return try await deliver(message)
        }
    }

    private func deliver(_ message: OutgoingMessage) async throws -> SendResult {
        let body: [String: JSONValue] = ["input": Self.input(message.text, message.attachments), "mode": .string(message.steers ? "steer-if-active" : "queue-if-active")]
        let json = try await post("threads/\(message.threadId)/send", .object(body.merging(message.pick?.threadFields ?? [:]) { $1 }), idempotencyKey: message.id)
        return json["delivery"]?.string == "queued" ? .queued(json["queuedMessage"].flatMap(QueuedMessage.init)) : .sent(sequence: json["messageSequence"]?.int)
    }

    func createThread(project: String, text: String, attachments: [Attachment] = [], pick: ModelPick? = nil) async throws -> ThreadSummary {
        let body: [String: JSONValue] = ["projectId": .string(project), "origin": "app", "input": Self.input(text, attachments), "environment": ["type": "project-default"]]
        let json = try await post("threads", .object(body.merging(pick?.fields ?? [:]) { $1 }))
        guard let thread = ThreadSummary(json) else { throw APIError.invalidResponse }
        return thread
    }

    func queue(thread id: String) async throws -> [QueuedMessage] {
        (try await get("threads/\(id)/queued-messages").array ?? []).compactMap(QueuedMessage.init)
    }

    /// `auto` отправляет сразу, даже если у сообщения назначено время, а если не вышло, говорит почему.
    /// Пока ход только запускается, вклиниться в него нельзя: `steer` дождётся начала.
    func sendQueuedNow(_ message: QueuedMessage, isStarting: Bool) async throws {
        _ = try await post("threads/\(message.threadId)/queued-messages/\(message.id)/send", ["mode": isStarting ? "steer" : "auto"])
    }

    func save(_ edit: MessageEdit, text: String) async throws {
        let input = JSONValue.array(edit.input(text))
        switch edit.target {
        case .sent(let sequence):
            // Сервер сначала останавливает агента и ждёт его до минуты.
            _ = try await request("POST", "threads/\(edit.threadId)/edit-message",
                                  body: .json(["operationId": .string(edit.operationId), "expectedRequestSequence": .int(sequence), "input": input]), timeout: 120)
        case .queued(let id, let updatedAt):
            _ = try await request("PATCH", "threads/\(edit.threadId)/queued-messages/\(id)", body: .json(["expectedUpdatedAt": .int(updatedAt), "input": input]))
        }
    }

    /// Пока сообщение правят, оно не должно уйти само. Удержание живёт две минуты, его нужно продлевать.
    func holdQueued(_ id: String, thread: String) async throws { _ = try await request("POST", "threads/\(thread)/queued-messages/\(id)/edit-hold") }
    func releaseQueued(_ id: String, thread: String) async throws { _ = try await request("DELETE", "threads/\(thread)/queued-messages/\(id)/edit-hold") }

    func deleteQueued(_ message: QueuedMessage) async throws {
        _ = try await request("DELETE", "threads/\(message.threadId)/queued-messages/\(message.id)")
    }

    enum ThreadAction: String { case stop, read, unread, pin, unpin, unarchive, archive = "archive-all" }

    /// Сервер продолжает именно этот ход, поэтому второе нажатие лишнего не запустит.
    func retry(_ turn: FailedTurn, thread id: String) async throws {
        _ = try await request("POST", "threads/\(id)/retry", body: .json(["turnRequestId": .string(turn.id)]), timeout: 60)
    }

    func perform(_ action: ThreadAction, thread id: String) async throws {
        _ = try await request("POST", "threads/\(id)/\(action.rawValue)")
    }

    func update(thread id: String, _ fields: [String: JSONValue]) async throws {
        _ = try await request("PATCH", "threads/\(id)", body: .json(.object(fields)))
    }

    /// Название придумывает модель, поэтому ответ приходит через несколько секунд.
    func regenerateTitle(thread id: String) async throws { _ = try await request("POST", "threads/\(id)/title/regenerate", timeout: 90) }

    /// Считает и сабтреды из архива: в списке их нет, а удалятся они тоже.
    func hasSubthreads(_ id: String) async throws -> Bool {
        guard let count = try await get("threads/\(id)/child-summary")["nonDeletedChildCount"]?.int else { throw APIError.invalidResponse }
        return count > 0
    }

    /// `withSubthreads` — человек видел, что сабтреды удалятся вместе с тредом. Без этого сервер откажет.
    func delete(thread id: String, withSubthreads: Bool) async throws {
        _ = try await request("DELETE", "threads/\(id)", body: .json(["childThreadsConfirmed": .bool(withSubthreads)]))
    }

    private static func input(_ text: String, _ attachments: [Attachment]) -> JSONValue {
        let words: [JSONValue] = text.isEmpty ? [] : [["type": "text", "text": .string(text), "mentions": []]]
        return .array(words + attachments.compactMap(\.uploaded))
    }

    // MARK: Модели

    /// Чем ответит агент, если ничего не менять.
    func execution(at place: ModelStore.Place) async throws -> Execution {
        let raw: JSONValue
        var agent: String?
        switch place {
        case .thread(let id, let own, _):
            agent = own
            raw = try await get("threads/\(id)/default-execution-options")
        case .project(let id):
            let remembered = try await get("projects/\(id)/default-execution-options")
            // В проекте ещё не было тредов: bb сам подбирает агента и модель.
            raw = remembered == .null ? try await get("projects/\(id)/new-thread-execution") : remembered
        }
        guard let execution = Execution(raw, agent: agent) else { throw APIError.invalidResponse }
        return execution
    }

    func models(of agent: String, at place: ModelStore.Place) async throws -> ModelCatalog {
        let path = "system/execution-options"
        switch place {
        case .project(let id): return ModelCatalog(try await get(path, ["providerId": agent, "projectId": id]))
        case .thread(_, _, let environment?):
            // Рабочей папки треда может уже не быть, а модели от неё почти не зависят.
            do { return ModelCatalog(try await get(path, ["providerId": agent, "environmentId": environment])) } catch APIError.http {}
        case .thread: break
        }
        return ModelCatalog(try await get(path, ["providerId": agent]))
    }

    // MARK: Файлы и голос

    /// Загружает файл в проект и возвращает то, что кладётся в сообщение.
    func upload(_ attachment: Attachment, project: String) async throws -> JSONValue {
        let file = Multipart(name: attachment.name, type: attachment.mimeType, file: attachment.file)
        let json = try await request("POST", "projects/\(project)/attachments", body: .file(file), timeout: 60)
        guard let type = json["type"]?.string, let path = json["path"]?.string else { throw APIError.invalidResponse }
        var item: [String: JSONValue] = ["type": .string(type), "path": .string(path), "sourceProjectId": .string(json["sourceProjectId"]?.string ?? project)]
        if type == "localFile" {
            for key in ["name", "sizeBytes", "mimeType"] { if let value = json[key] { item[key] = value } }
        }
        return .object(item)
    }

    func transcribe(_ recording: URL) async throws -> String {
        let json = try await request("POST", "system/voice-transcription", body: .file(Multipart(name: "recording.m4a", type: "audio/mp4", file: recording)), timeout: 90)
        guard let text = json["text"]?.string else { throw APIError.invalidResponse }
        return text.trimmingCharacters(in: .whitespacesAndNewlines)
    }

    /// Содержимое файла из ленты: вложения проекта или картинки с машины агента.
    func content(of file: RemoteFile) async throws -> Data {
        switch file.place {
        case .web(let url):
            // Чужому сайту cookie от bb не отдаём.
            let data: Data, response: URLResponse
            do { (data, response) = try await urlSession.data(from: url) } catch {
                if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
                throw APIError.network
            }
            // Страница ошибки легла бы в кэш вместо картинки.
            if let status = (response as? HTTPURLResponse)?.statusCode, !(200..<300).contains(status) { throw APIError.http(status: status, code: "site") }
            return data
        case .project(let project): return try await data("projects/\(project)/attachments/content", ["path": file.path])
        case .thread(let thread): return try await page("threads/\(thread)/host-files/\(file.path.drop { $0 == "/" })", file)
        case .storage(let thread): return try await page("threads/\(thread)/thread-storage/files/\(file.path)", file)
        case .question: return try await data("plugins/ask-owner/http/image", ["id": file.path], timeout: 60)
        case .workspace(let environment): return try await page("environments/\(environment)/files/\(file.path)", file)
        }
    }

    /// Файл .html не отличить от страницы входа, которой шлюз встречает без сессии. Поэтому сначала проверяем саму сессию.
    private func page(_ path: String, _ file: RemoteFile) async throws -> Data {
        let isHTML = ["html", "htm"].contains((file.name as NSString).pathExtension.lowercased())
        if isHTML { _ = try await get("projects") }
        return try await data(path, timeout: 60, accepts: isHTML ? .html : .content)
    }

    // MARK: Карточки в ответах

    /// Собранный плагин, который рисует карточки. Без него на сервере их не показать.
    func cardPlugin() async throws -> CardPlugin? {
        (try await get("plugins")["plugins"]?.array ?? []).first { $0["id"]?.string == CardPlugin.id }.flatMap(CardPlugin.init)
    }

    /// Файл плагина по адресу из списка плагинов, вида /api/v1/plugin-app-assets/….
    func asset(_ path: String) async throws -> Data {
        guard path.hasPrefix("/api/v1/") else { throw APIError.invalidResponse }
        return try await data(String(path.dropFirst("/api/v1/".count)), timeout: 60)
    }

    /// Вызов из карточки. Ответ уходит в неё нетронутым, вместе с текстом ошибки плагина.
    func cardRPC(_ plugin: String, _ method: String, input: String) async throws -> Data {
        try await data("plugins/\(plugin)/rpc/\(method)", method: "POST", body: .json(try JSONValue(data: Data(input.utf8))), timeout: 90, accepts: .failures)
    }

    func threadData(_ id: String) async throws -> Data { try await data("threads/\(id)", ["include": "environment"]) }
    func storageData(_ id: String) async throws -> Data { try await data("threads/\(id)/thread-storage/location") }
    func outlineData(_ id: String) async throws -> Data { try await data("threads/\(id)/conversation-outline") }

    func task(key: String) async throws -> TaskItem? {
        try await rpc("tasks", "getTaskByKey", ["taskKey": .string(key)])["task"].flatMap(TaskItem.init)
    }

    func pull(_ pull: PullReference) async throws -> PullSummary? {
        try await rpc("github", "getPull", ["repo": .string(pull.repo), "number": .int(pull.number)], timeout: 40)["pull"].flatMap(PullSummary.init)
    }

    /// Чего ждём от ответа, кроме обычного JSON или файла.
    private enum Accepts {
        case content, html, failures
        /// Ошибку самой машины, вроде «нет такой папки», сервер отдаёт как 502 с кодом. Её не путаем с выключенным компьютером.
        case codes
    }

    // MARK: Уведомления

    func addPushDevice(token: String, label: String) async throws -> String {
        let json = try await rpc("push-notifications", "pushSubscriptions.add", ["expoPushToken": .string(token), "platform": "ios", "deviceLabel": .string(label)])
        guard let id = json["id"]?.string else { throw APIError.invalidResponse }
        return id
    }

    func removePushDevice(_ id: String) async throws {
        _ = try await rpc("push-notifications", "pushSubscriptions.remove", ["id": .string(id)])
    }

    private func rpc(_ plugin: String, _ method: String, _ input: JSONValue = .null, timeout: TimeInterval = 20) async throws -> JSONValue {
        let json = try await request("POST", "plugins/\(plugin)/rpc/\(method)", body: .json(input), timeout: timeout)
        guard json["ok"]?.bool == true, let result = json["result"] else { throw APIError.invalidResponse }
        return result
    }

    /// Вызов, в отказе которого важны слова самого плагина.
    private func explained(_ plugin: String, _ method: String, _ input: JSONValue) async throws -> JSONValue {
        let data = try await data("plugins/\(plugin)/rpc/\(method)", method: "POST", body: .json(input), timeout: 60, accepts: .failures)
        guard let json = try? await Self.parse(data) else { throw APIError.invalidResponse }
        if json["ok"]?.bool == true, let result = json["result"] { return result }
        guard let message = json["error"]?["message"]?.string else { throw APIError.invalidResponse }
        throw PluginRefusal(message: message)
    }

    func suggestion(thread id: String) async throws -> Suggestion? { Suggestion(try await rpc(Suggestion.plugin, "get", ["threadId": .string(id)])) }
    func requestSuggestion(thread id: String) async throws -> Suggestion? { Suggestion(try await rpc(Suggestion.plugin, "ensure", ["threadId": .string(id)])) }

    func dismiss(_ suggestion: Suggestion, thread id: String) async throws {
        _ = try await rpc(Suggestion.plugin, "dismiss", ["threadId": .string(id), "generationId": .string(suggestion.generation)])
    }

    func timeline(thread id: String) async throws -> TimelineWindow {
        try await window(id, ["segmentLimit": String(TimelineTarget.segmentLimit)])
    }

    /// Окно ленты весит сотни килобайт, а изменения после известного тега обычно в сто раз меньше.
    func timeline(thread id: String, after tag: String?) async throws -> TimelineAnswer {
        guard let tag else { return .whole(try await timeline(thread: id)) }
        let json = try await get("threads/\(id)/timeline", ["segmentLimit": String(TimelineTarget.segmentLimit), "deferContent": "true", "afterTag": tag])
        if TimelineWindow.isDelta(json) { return .delta(json) }
        guard let window = await Self.parseWindow(json) else { throw APIError.invalidResponse }
        return .whole(window)
    }

    func olderTimeline(thread id: String, before cursor: TimelineCursor) async throws -> TimelineWindow {
        try await window(id, ["beforeAnchorSeq": String(cursor.anchorSeq), "beforeAnchorId": cursor.anchorId])
    }

    func socketRequest() async throws -> URLRequest {
        guard var parts = URLComponents(url: server, resolvingAgainstBaseURL: false) else { throw APIError.invalidResponse }
        parts.scheme = parts.scheme == "http" ? "ws" : "wss"
        parts.path = "/ws"
        guard let url = parts.url else { throw APIError.invalidResponse }
        var request = URLRequest(url: url)
        request.setValue(try await currentSession().header, forHTTPHeaderField: "Cookie")
        return request
    }

    private func window(_ id: String, _ query: [String: String]) async throws -> TimelineWindow {
        let json = try await get("threads/\(id)/timeline", query.merging(["deferContent": "true"]) { $1 })
        guard let window = await Self.parseWindow(json) else { throw APIError.invalidResponse }
        return window
    }

    @concurrent private nonisolated static func parseWindow(_ json: JSONValue) async -> TimelineWindow? { TimelineWindow(json) }
    @concurrent private nonisolated static func parse(_ data: Data) async throws -> JSONValue { try JSONValue(data: data) }

    private func get(_ path: String, _ query: [String: String] = [:]) async throws -> JSONValue {
        try await request("GET", path, query: query)
    }

    private func post(_ path: String, _ body: JSONValue, idempotencyKey: String? = nil) async throws -> JSONValue {
        try await request("POST", path, body: .json(body), headers: idempotencyKey.map { ["Idempotency-Key": $0] } ?? [:])
    }

    private enum Body {
        case json(JSONValue)
        case file(Multipart)
    }

    private func request(_ method: String, _ path: String, query: [String: String] = [:], body: Body? = nil,
                         headers: [String: String] = [:], timeout: TimeInterval = 20, accepts: Accepts = .content) async throws -> JSONValue {
        let data = try await data(path, query, method: method, body: body, headers: headers, timeout: timeout, accepts: accepts)
        do { return try await Self.parse(data) } catch { throw APIError.invalidResponse }
    }

    private func data(_ path: String, _ query: [String: String] = [:], method: String = "GET", body: Body? = nil,
                      headers: [String: String] = [:], timeout: TimeInterval = 20, accepts: Accepts = .content) async throws -> Data {
        var url = server.appending(path: "api/v1/\(path)")
        if !query.isEmpty { url.append(queryItems: query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if method != "GET" { request.setValue("application/json", forHTTPHeaderField: "Content-Type") }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        switch body {
        case .json(let json): request.httpBody = try json.data()
        case .file(let form):
            request.setValue(form.contentType, forHTTPHeaderField: "Content-Type")
            request.httpBody = try await form.data()
        case nil: break
        }
        let session = try await currentSession()
        do {
            return try await load(request, session, accepts)
        } catch APIError.signedOut {
            do {
                return try await load(request, try await sessions.session(replacing: session), accepts)
            } catch let error as ConnectError {
                throw Self.map(error)
            }
        }
    }

    private func currentSession() async throws -> ServerSession {
        do { return try await sessions.session() } catch let error as ConnectError { throw Self.map(error) }
    }

    private func load(_ request: URLRequest, _ session: ServerSession, _ accepts: Accepts) async throws -> Data {
        var request = request
        request.setValue(session.header, forHTTPHeaderField: "Cookie")
        let data: Data
        let response: URLResponse
        do {
            (data, response) = try await urlSession.data(for: request)
        } catch {
            if error is CancellationError || (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw APIError.network
        }
        guard let http = response as? HTTPURLResponse else { throw APIError.invalidResponse }
        let isHTML = http.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/html") ?? false
        switch http.statusCode {
        case 200..<300 where !isHTML || accepts == .html: return data
        // Без сессии шлюз отвечает страницей входа, а не ошибкой JSON.
        case 200..<400, 401, 403: throw APIError.signedOut
        case 502, 503, 504:
            if accepts == .codes, let code = Self.code(data) { throw APIError.http(status: http.statusCode, code: code) }
            throw APIError.serverOffline
        case _ where accepts == .failures && data.first == UInt8(ascii: "{"): return data
        default: throw APIError.http(status: http.statusCode, code: Self.code(data))
        }
    }

    /// Код thread_not_writable общий для архивного, удалённого и останавливающегося треда, поэтому вместо него берём причину.
    private static func code(_ data: Data) -> String? {
        guard let json = try? JSONValue(data: data), let code = json["code"]?.string else { return nil }
        return code == "thread_not_writable" ? json["details"]?["reason"]?.string ?? code : code
    }

    private static func map(_ error: ConnectError) -> APIError {
        switch error {
        case .revoked, .codeRejected, .machineLimit: .signedOut
        case .network: .network
        case .invalidResponse: .invalidResponse
        }
    }
}

nonisolated extension APIError {
    /// Сервер отверг курсор истории: он относится к уже ушедшему снимку.
    var isStaleCursor: Bool { self == .http(status: 400, code: "invalid_request") }

    /// Запрос мог и дойти, и не дойти: его стоит повторить, когда связь вернётся.
    var isTransient: Bool {
        switch self {
        case .network, .serverOffline, .signedOut, .invalidResponse: true
        case .http(let status, _): status == 429
        }
    }

    var message: String {
        switch self {
        case .network: "Нет сети"
        case .serverOffline: "Компьютер с bb не на связи"
        case .signedOut: "Нужно войти снова"
        case .http(_, "not_configured"): "В bb не настроено распознавание речи"
        case .http(_, "queued_message_still_waiting"): "Сейчас агента не прервать. Сообщение уйдёт, когда он закончит"
        case .http(_, "awaiting_user_interaction"): "Сначала ответьте на вопрос агента"
        case .http(_, "site"): "Сайт не отдал файл"
        case .http, .invalidResponse: "bb ответил ошибкой"
        }
    }
}

nonisolated struct QueuedMessage: Hashable, Identifiable, Sendable {
    static let fileOnly = "Вложение"

    let id: String
    let threadId: String
    let text: String
    let sendAt: Date?
    let createdAt: Date?
    let state: String
    private let waitingOn: JSONValue?
    /// Пусто, если сообщение уже отправляется или его написал не человек.
    let edit: MessageEdit?

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let thread = raw["threadId"]?.string else { return nil }
        self.id = id
        threadId = thread
        let content = raw["content"]?.array ?? []
        let words = content.filter(MessageEdit.isWritten).compactMap { $0["text"]?.string }.filter { !$0.isEmpty }
        text = words.isEmpty ? Self.fileOnly : words.joined(separator: "\n")
        sendAt = raw["sendAt"]?.date
        createdAt = raw["createdAt"]?.date
        state = raw["state"]?.string ?? "queued"
        waitingOn = raw["waitingOn"]
        edit = if raw["editable"]?.bool == true, let updatedAt = raw["updatedAt"]?.int {
            MessageEdit(threadId: thread, target: .queued(id: id, updatedAt: updatedAt), content: content)
        } else { nil }
    }

    /// Ещё едет на сервер, но в очереди уже видно.
    init(_ outgoing: OutgoingMessage) {
        id = outgoing.id
        threadId = outgoing.threadId
        text = outgoing.queueText
        sendAt = nil
        createdAt = outgoing.createdAt
        state = "queued"
        waitingOn = nil
        edit = nil
    }

    /// Сервер уже передаёт его агенту: ни отправить, ни убрать нельзя.
    var isSending: Bool { state == "claimed" }

    /// Что мешает отправить прямо сейчас, если дело не в самом ходе агента.
    var waiting: String? {
        switch waitingOn?["kind"]?.string {
        case "interaction": "Агент ждёт ответа на вопрос"
        case "turn-starting": "Уйдёт, когда агент начнёт ход"
        case "stopping": "Уйдёт, когда агент остановится"
        case "provisioning": "Уйдёт, когда тред подготовится"
        case "host-offline": "Не на связи: \(waitingOn?["hostName"]?.string ?? "компьютер")"
        case "app-update": "bb обновляется"
        case "plugin": "Задержал плагин \(waitingOn?["pluginId"]?.string ?? "bb")"
        case "superseded": "Само не уйдёт: есть сообщение новее"
        default: nil
        }
    }

    /// Почему сообщение ещё здесь. Обычную очередь за ходом агента не поясняем.
    func note(now: Date = .now, _ calendar: Calendar = .current) -> String? {
        switch state {
        case "failed_retrying": return "Не ушло, bb попробует ещё раз"
        case "failed_exhausted": return "Не ушло"
        case "claimed": return "Отправляется"
        default: break
        }
        if let waiting { return waiting }
        guard let sendAt, sendAt > now else { return nil }
        return "Уйдёт " + Ru.moment(sendAt, now: now, calendar)
    }
}

/// bb ищет сразу везде, но архив отдаёт отдельной группой.
nonisolated struct SearchResults: Hashable, Sendable {
    var active: [SearchHit] = []
    var archived: [SearchHit] = []

    init() {}

    init(_ raw: JSONValue) {
        func hits(_ group: String) -> [SearchHit] { (raw[group]?["results"]?.array ?? []).compactMap(SearchHit.init) }
        active = hits("active")
        archived = hits("archived")
    }
}

nonisolated struct SearchHit: Hashable, Identifiable, Sendable {
    let thread: ThreadSummary
    let snippet: String?
    var id: String { thread.id }

    init(thread: ThreadSummary, snippet: String? = nil) {
        self.thread = thread
        self.snippet = snippet
    }

    init?(_ raw: JSONValue) {
        guard let thread = raw["thread"].flatMap(ThreadSummary.init) else { return nil }
        let match = raw["matches"]?.array?.first { !($0["sourceKind"]?.string?.contains("title") ?? false) }
        self.init(thread: thread, snippet: match?["text"]?.string)
    }
}
