import Foundation
import Observation
import UIKit
import WidgetKit

/// Данные страниц из меню. Живут, пока открыто приложение: повторный заход показывает прошлое сразу
/// и обновляет его, а на диск личные данные не попадают.
@Observable
final class PagesModel {
    enum Part: Hashable { case today(TodayBrief.Scope), decisions, tasks, limits, records, widgets }

    private(set) var briefs: [TodayBrief.Scope: TodayBrief] = [:]
    private(set) var sections: [TodayBrief.Scope: [TodaySection.Source: TodaySection]] = [:]
    /// Аватарки каналов из дайджеста, по имени канала.
    private(set) var channelAvatars: [String: UIImage] = [:]
    private(set) var decisions: DecisionList?
    private(set) var board: TaskBoard?
    private(set) var taskThreads: [String: [TaskThread]] = [:]
    private(set) var presets: [TaskPreset] = []
    private(set) var limits: [UsageLimit]?
    private(set) var limitsLoadedAt: Date?
    private(set) var records: [UsageRecord]?
    private(set) var widgets: [WidgetInfo]?
    private(set) var widgetPayloads: [String: WidgetPayload] = [:]
    /// Виджеты, которые не собрались: на месте карточки причина.
    private(set) var brokenWidgets: Set<String> = []
    private(set) var errors: [Part: APIError] = [:]
    private(set) var sending: Set<String> = []
    var forms: [String: DecisionForm] = [:]
    var actionError: String?

    @ObservationIgnored private let api: () throws -> BBAPI
    /// После выхода поздний ответ прошлого сервера не показываем.
    @ObservationIgnored private var generation = 0
    /// Отметки, которые ещё едут на сервер: обновление страницы их не откатывает.
    @ObservationIgnored private var pendingPromises: [String: Bool] = [:]
    @ObservationIgnored private var promiseDay = ""

    init(api: @escaping () throws -> BBAPI) { self.api = api }

    func clear() {
        generation += 1
        briefs = [:]
        sections = [:]
        channelAvatars = [:]
        decisions = nil
        board = nil
        taskThreads = [:]
        presets = []
        limits = nil
        limitsLoadedAt = nil
        records = nil
        widgets = nil
        widgetPayloads = [:]
        brokenWidgets = []
        errors = [:]
        forms = [:]
        sending = []
        pendingPromises = [:]
    }

    private func load<Value>(_ part: Part, _ request: (BBAPI) async throws -> Value, _ show: (Value) -> Void) async {
        let current = generation
        do {
            let value = try await request(try api())
            guard current == generation, !Task.isCancelled else { return }
            errors[part] = nil
            show(value)
        } catch let error as APIError {
            if current == generation, !Task.isCancelled { errors[part] = error }
        } catch {}
    }

    // MARK: Сегодня

    /// Бриф на сегодня. После полуночи прошлый уже не годится, даже если новый ещё не загрузился.
    func brief(at now: Date) -> TodayBrief? { promiseDay == Ru.key(now) ? briefs[.day] : nil }

    /// Наступил новый день: вчерашний бриф под сегодняшней датой не показываем.
    private func startDay() -> String {
        let day = Ru.key(.now)
        if promiseDay != day {
            promiseDay = day
            briefs = [:]
            sections = [:]
        }
        return day
    }

    /// Только бриф, без еды и денег: дому они не нужны, а ответа других сервисов ждать долго.
    func loadBrief(_ scope: TodayBrief.Scope) async {
        let day = startDay()
        await load(.today(scope)) { try await $0.today(scope, day: day) } _: { next in
            briefs[scope] = next
            for (key, isDone) in pendingPromises { apply(key, isDone) }
        }
    }

    func loadToday(_ scope: TodayBrief.Scope, isFresh: Bool = false) async {
        let day = startDay()
        async let food: Void = loadSection(.food, scope, day, isFresh)
        async let finance: Void = loadSection(.finance, scope, day, isFresh)
        await loadBrief(scope)
        _ = await (food, finance)
    }

    /// Плагин что-то поменял: пришёл сон, собрался бриф, отметили обещание. Перечитываем то, что уже открывали.
    func refreshToday() async {
        for scope in TodayBrief.Scope.allCases where briefs[scope] != nil {
            // Дому хватает брифа, еду и деньги обновляем только для открытой страницы.
            if sections[scope] == nil { await loadBrief(scope) } else { await loadToday(scope) }
        }
    }

    func reload(_ source: TodaySection.Source, _ scope: TodayBrief.Scope) async { await loadSection(source, scope, startDay(), true) }

    func loadChannelAvatar(_ handle: String) async {
        guard channelAvatars[handle] == nil, let api = try? api() else { return }
        let current = generation
        guard let data = try? await api.channelAvatar(handle), let image = UIImage(data: data), current == generation else { return }
        channelAvatars[handle] = image
    }

    /// Адрес, по которому входят в сервис.
    func connect(_ service: TodayService) async -> URL? {
        var url: URL?
        await act("connect-\(service.rawValue)") { url = try await $0.connect(service) }
        return url
    }

    func syncSleep(_ scope: TodayBrief.Scope) async {
        var count = 0
        guard await act("sleep", { count = try await $0.syncSleep() }) else { return }
        if count == 0 { actionError = "P.R.O. пока не прислал сон: открой его на айфоне" }
        await loadBrief(scope)
    }

    func importWorkouts(_ file: URL, _ scope: TodayBrief.Scope) async {
        // Файл выбран в «Файлах»: вне песочницы его дают читать только между этими вызовами.
        let isScoped = file.startAccessingSecurityScopedResource()
        let text = try? String(contentsOf: file, encoding: .utf8)
        if isScoped { file.stopAccessingSecurityScopedResource() }
        guard let text else { return actionError = "Файл не прочитался" }
        if await act("workouts", { try await $0.importWorkouts(text) }) { await loadBrief(scope) }
    }

    private func loadSection(_ source: TodaySection.Source, _ scope: TodayBrief.Scope, _ day: String, _ isFresh: Bool) async {
        let current = generation
        let next = (try? await api().today(source, scope, day: day, isFresh: isFresh))
        guard current == generation, day == promiseDay, !Task.isCancelled else { return }
        if let next { sections[scope, default: [:]][source] = next } else if sections[scope]?[source] == nil { sections[scope, default: [:]][source] = TodaySection(status: .error) }
    }

    func mark(_ promise: TodayBrief.Promise, done: Bool) async {
        guard let api = try? api() else { return }
        pendingPromises[promise.id] = done
        apply(promise.id, done)
        do {
            let next = try await api.mark(promise, done: done)
            // Пока ответ шёл, отметку могли переключить обратно.
            guard pendingPromises[promise.id] == done else { return }
            pendingPromises[promise.id] = nil
            for scope in briefs.keys { briefs[scope]?.done = next }
            for (key, isDone) in pendingPromises { apply(key, isDone) }
        } catch {
            guard pendingPromises[promise.id] == done else { return }
            pendingPromises[promise.id] = nil
            apply(promise.id, !done)
            actionError = "\((error as? APIError)?.message ?? "Ошибка"). Отметка не сохранилась"
        }
    }

    private func apply(_ key: String, _ isDone: Bool) {
        for scope in briefs.keys { if isDone { briefs[scope]?.done.insert(key) } else { briefs[scope]?.done.remove(key) } }
    }

    func buildBrief(_ scope: TodayBrief.Scope) async {
        await act("build") { try await $0.buildBrief(scope) }
        await loadToday(scope)
    }

    // MARK: Решения

    func loadDecisions() async {
        await load(.decisions) { try await $0.decisions() } _: { next in
            decisions = next
            let open = Set(next.open.map(\.id))
            forms = forms.filter { open.contains($0.key) }
        }
    }

    func form(for decision: Decision) -> DecisionForm { forms[decision.id] ?? DecisionForm(decision) }

    func answer(_ decision: Decision) async {
        let form = form(for: decision)
        guard form.canSend else { return }
        let isSent = await act(decision.id) { try await $0.answer(decision, with: form.body) }
        if isSent { decisions?.open.removeAll { $0.id == decision.id } }
        await loadDecisions()
    }

    // MARK: Задачи

    func loadBoard() async {
        await load(.tasks) { try await $0.taskBoard() } _: { next in
            let pulls = board?.pulls ?? [:]
            board = next
            board?.pulls = pulls
        }
    }

    func loadTasks() async {
        await loadBoard()
        // Номера PR плагин отдаёт только по одной задаче, поэтому они догоняют список.
        guard let api = try? api(), let review = board?.tasks.filter({ $0.status == .inReview }).prefix(20) else { return }
        let current = generation
        await withTaskGroup(of: (String, Int?).self) { group in
            for task in review { group.addTask { (task.id, (try? await api.pull(of: task)) ?? nil) } }
            var pulls: [String: Int] = [:]
            for await (id, number) in group { pulls[id] = number }
            if current == generation, !Task.isCancelled { board?.pulls = pulls }
        }
    }

    func loadTask(_ task: TaskItem) async {
        guard let api = try? api() else { return }
        async let next = try? api.threads(of: task)
        async let nextPresets = try? api.taskPresets()
        let current = generation
        let (threads, presets) = await (next, nextPresets)
        guard current == generation, !Task.isCancelled else { return }
        if let threads { taskThreads[task.id] = threads }
        if let presets { self.presets = presets }
    }

    func change(_ task: TaskItem, _ change: TaskChange) async {
        guard let index = board?.tasks.firstIndex(where: { $0.id == task.id }), let before = board?.tasks[index] else { return }
        if var next = board?.tasks[index] {
            change.apply(to: &next)
            board?.tasks[index] = next
        }
        var saved: TaskItem?
        await act("task-\(task.id)-\(change.fields.keys.first ?? "")") { saved = try await $0.update(task, change) }
        // Список за это время могли перечитать, поэтому место ищем заново.
        guard let index = board?.tasks.firstIndex(where: { $0.id == task.id }) else { return }
        board?.tasks[index] = saved ?? before
    }

    func createTask(_ title: String, text: String, project: String) async -> TaskItem? {
        var created: TaskItem?
        await act("new-task") { created = try await $0.createTask(title, text: text, project: project) }
        if let created { board?.tasks.append(created) }
        return created
    }

    /// Возвращает тред, в котором агент взялся за задачу.
    func delegate(_ task: TaskItem, to preset: TaskPreset) async -> String? {
        var thread: String?
        await act("delegate") { thread = try await $0.delegate(task, to: preset) }
        return thread
    }

    // MARK: Расход

    func loadUsage() async {
        async let limits: Void = loadLimits()
        async let records: Void = load(.records) { try await $0.usageRecords() } _: { self.records = $0 }
        _ = await (limits, records)
    }

    /// Лимиты для кружка в списке: без записей расхода, их тысячи. Свежее `maxAge` секунд заново не просим.
    func loadLimits(maxAge: TimeInterval = 0) async {
        if let limitsLoadedAt, Date.now.timeIntervalSince(limitsLoadedAt) < maxAge { return }
        await load(.limits) { try await $0.usageLimits() } _: {
            limits = $0
            limitsLoadedAt = .now
        }
    }

    // MARK: Виджеты

    func loadWidgets(isFresh: Bool = false) async {
        await load(.widgets) { try await $0.widgets() } _: { widgets = $0 }
        guard errors[.widgets] == nil, let api = try? api(), let ids = widgets?.map(\.id) else { return }
        let current = generation
        await withTaskGroup(of: (String, WidgetPayload?).self) { group in
            for id in ids { group.addTask { (id, try? await api.widget(id, isFresh: isFresh)) } }
            for await (id, payload) in group {
                guard current == generation, !Task.isCancelled else { continue }
                if let payload { widgetPayloads[id] = payload }
                if payload == nil, widgetPayloads[id] == nil { brokenWidgets.insert(id) } else { brokenWidgets.remove(id) }
            }
        }
        // Пока приложение открыто, такое обновление не тратит лимит iOS.
        if current == generation, !Task.isCancelled { WidgetCenter.shared.reloadAllTimelines() }
    }

    /// Возвращает тред, в котором агент делает или правит виджет.
    func makeWidget(_ text: String, changing widget: WidgetInfo?) async -> String? {
        var thread: String?
        await act("make-widget") { thread = try await $0.makeWidget(text, id: widget?.id) }
        return thread
    }

    func removeWidget(_ widget: WidgetInfo) async {
        guard await act("widget-\(widget.id)", { try await $0.removeWidget(widget.id) }) else { return }
        widgets?.removeAll { $0.id == widget.id }
        widgetPayloads[widget.id] = nil
        WidgetCenter.shared.reloadAllTimelines()
    }

    func check(_ mark: WidgetFace.Check, in widget: WidgetInfo) async {
        let current = generation
        await act("widget-\(widget.id)") {
            let next = try await $0.act(on: widget.id, mark)
            if current == generation { widgetPayloads[widget.id] = next }
        }
        WidgetCenter.shared.reloadAllTimelines()
    }

    // MARK: Действия

    /// Одно действие с ключом за раз: второе нажатие ничего не отправит дважды.
    @discardableResult private func act(_ key: String, _ action: (BBAPI) async throws -> Void) async -> Bool {
        guard sending.insert(key).inserted else { return false }
        defer { sending.remove(key) }
        do {
            try await action(try api())
            return true
        } catch {
            if !(error is CancellationError) { actionError = (error as? PluginRefusal)?.message ?? (error as? APIError)?.message ?? "Не получилось" }
            return false
        }
    }
}
