import Foundation

/// Ряд проектов над полем ввода: недавние и «Все» в конце.
nonisolated struct ProjectShelf: Hashable, Sendable {
    enum Mark: Hashable, Sendable { case waiting, working }

    /// Среди двенадцати недавних нужный проект есть почти всегда, а ряд ещё быстро пролистать до конца.
    static let size = 12

    /// Порядок запоминают, когда дом открывают: иначе иконка уезжала бы из-под пальца.
    let projects: [String]

    init(projects: [String]) { self.projects = Array(projects.prefix(Self.size)) }

    /// Выбранный проект всегда на виду: если его нет в ряду, он на время встаёт первым.
    func shown(selected: String?) -> [String] {
        guard let selected, !projects.contains(selected) else { return projects }
        return [selected] + projects
    }

    static func mark(of project: String, in threads: [ThreadSummary], answered: Set<String> = []) -> Mark? {
        let live = threads.filter { !$0.isHidden && $0.projectId == project }
        if live.contains(where: { $0.activity == .waiting && !answered.contains($0.id) }) { return .waiting }
        return live.contains { $0.activity == .working || $0.activity == .waiting } ? .working : nil
    }

    /// На «Все» видно только то, что ждёт человека, а в ряд не попало. Треды без проекта там не найти, их показывает сам дом.
    func rest(in threads: [ThreadSummary], answered: Set<String> = []) -> Mark? {
        threads.contains { $0.activity == .waiting && !$0.isHidden && !answered.contains($0.id) && $0.projectId.map { $0 != ProjectChoice.personal && !projects.contains($0) } == true } ? .waiting : nil
    }
}

/// Строки дома под фразой.
nonisolated struct HomeRows: Hashable, Sendable {
    static let waitingLimit = 3
    static let meetingLimit = 2
    static let threadLimit = 4

    let waiting: [ThreadSummary]
    /// Сколько ещё ждут, но не показаны.
    let hidden: Int
    let meetings: [TodayBrief.PlanItem]
    /// Работающие и готовые треды: они занимают место брифа, когда его нет.
    let threads: [ThreadSummary]
    let phrase: TodayBrief.Phrase?

    /// `replying`: ответ выбран, но ещё не ушёл. Такая строка не прячется, иначе его не отменить.
    /// `answered`: там уже ответили, просто список этого ещё не знает. `isLoading`: бриф ещё едет, поэтому заменять его тредами рано.
    init(threads all: [ThreadSummary], answered: Set<String> = [], replying: Set<String> = [], brief: TodayBrief?, isLoading: Bool = false, showsAll: Bool = false, now: Date = .now, _ calendar: Calendar = .current) {
        let live = Self.live(all, answered)
        let waiting = live.filter { $0.activity == .waiting }
        self.waiting = waiting.enumerated().filter { showsAll || $0 < Self.waitingLimit || replying.contains($1.id) }.map(\.element)
        hidden = waiting.count - self.waiting.count
        phrase = brief?.phrase(at: now, calendar)
        meetings = brief?.meetings(at: now, limit: Self.meetingLimit, calendar) ?? []
        let hasDay = phrase != nil || !meetings.isEmpty
        threads = hasDay || isLoading ? [] : Array(Self.running(live).prefix(Self.threadLimit))
    }

    fileprivate static func live(_ threads: [ThreadSummary], _ answered: Set<String>) -> [ThreadSummary] {
        threads.filter { !$0.isHidden && !answered.contains($0.id) }.sorted { $0.updatedAt > $1.updatedAt }
    }

    /// Сначала те, кто работает, потом готовые, но ещё не прочитанные.
    fileprivate static func running(_ live: [ThreadSummary]) -> [ThreadSummary] {
        live.filter { $0.activity == .working } + live.filter { $0.activity == .idle && $0.isUnread }
    }

    static func note(on thread: ThreadSummary, now: Date = .now) -> String {
        guard thread.activity == .working else { return "Готово, можно посмотреть" }
        // `updatedAt` помнит прошлый ответ, а не начало этой работы.
        guard let start = thread.raw["statusChangedAt"]?.double else { return "Работает" }
        let minutes = Int(now.timeIntervalSince1970 - start / 1000) / 60
        guard minutes > 0 else { return "Работает" }
        return "Работает " + (minutes < 60 ? Ru.plural(minutes, "минуту", "минуты", "минут") : Ru.duration(minutes: minutes))
    }

    var more: String { "Ещё \(hidden) \(hidden % 10 == 1 && hidden % 100 != 11 ? "ждёт" : "ждут") ответа" }
}

/// Строки нового треда, когда проект выбран: что в нём происходит и что можно начать.
nonisolated struct ProjectRows: Hashable, Sendable {
    let waiting: [ThreadSummary]
    let threads: [ThreadSummary]
    let tasks: [TaskItem]

    init(project: String, threads all: [ThreadSummary], answered: Set<String> = [], board: TaskBoard?) {
        let live = HomeRows.live(all.filter { $0.projectId == project }, answered)
        waiting = live.filter { $0.activity == .waiting }
        threads = HomeRows.running(live)
        tasks = board?.todo(in: project) ?? []
    }
}
