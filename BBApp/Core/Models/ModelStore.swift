import Foundation
import Observation

/// Чем ответит агент в треде или в новом треде проекта. Выбор ждёт отправки, дальше его помнит сам bb.
@Observable
final class ModelStore {
    enum Place: Hashable {
        case project(String)
        case thread(String, agent: String, environment: String?)
    }

    struct Source {
        var current: (Place) async throws -> Execution
        var catalog: (Place, _ agent: String) async throws -> ModelCatalog
    }

    /// Агент, чьи модели ещё загружаются или не загрузились.
    struct Trial: Hashable {
        let agent: String
        var error: String?
    }

    private struct Shelf: Hashable {
        let place: Place
        let agent: String
    }

    /// bb помнит модель каждого проекта отдельно, а человек ждёт свою последнюю в любом. Поэтому у нового треда выбор один на все проекты.
    private enum Owner: Hashable { case newThread, thread(String) }

    private var picks: [Owner: ModelPick] = [:]
    private(set) var trials: [Place: Trial] = [:]
    private(set) var errors: [Place: String] = [:]
    private var bases: [Place: Execution] = [:]
    private var catalogs: [Shelf: ModelCatalog] = [:]
    @ObservationIgnored private let source: Source
    @ObservationIgnored private let memory: ModelMemory

    init(source: Source, memory: ModelMemory = ModelMemory()) {
        self.source = source
        self.memory = memory
        picks[.newThread] = memory.pick
    }

    func execution(at place: Place) -> Execution? { bases[place].map { resolve($0, at: place) } }

    private func resolve(_ base: Execution, at place: Place) -> Execution {
        guard let pick = picks[Self.owner(place)] else { return base }
        let next = pick.applied(to: base)
        // Проект может жить на машине, где выбранной модели нет.
        if case .project = place, next.agent != base.agent || next.model != base.model,
           let catalog = catalogs[Shelf(place: place, agent: next.agent)], catalog.model(next.model) == nil {
            return ModelPick(access: pick.access).applied(to: base)
        }
        return next
    }

    func catalog(at place: Place) -> ModelCatalog? { execution(at: place).flatMap { catalogs[Shelf(place: place, agent: $0.agent)] } }

    func load(_ place: Place) async {
        do {
            let base = try await source.current(place)
            bases[place] = base
            settle(place)
            let agent = resolve(base, at: place).agent
            catalogs[Shelf(place: place, agent: agent)] = try await catalog(of: agent, at: place, base)
            // Выбранного агента здесь нет, работать будет обычный.
            let next = resolve(base, at: place).agent
            if next != agent { catalogs[Shelf(place: place, agent: next)] = try await source.catalog(place, next) }
            errors[place] = nil
        } catch is CancellationError {
        } catch {
            errors[place] = (error as? APIError)?.message ?? APIError.invalidResponse.message
        }
    }

    private func catalog(of agent: String, at place: Place, _ base: Execution) async throws -> ModelCatalog {
        // Отказ сервера про чужого для проекта агента значит, что его здесь нет. Обрыв связи ничего не значит.
        do { return try await source.catalog(place, agent) } catch APIError.http where agent != base.agent { return ModelCatalog(.null) }
    }

    // MARK: Выбор

    func pick(model: AgentModel, at place: Place) {
        change(place) { pick, now in
            pick.model = model.id
            pick.effort = model.effort(keeping: now.effort)
            if !model.allows(tier: now.tier) { pick.tier = Execution.standard }
        }
    }

    func pick(effort: String, at place: Place) { change(place) { pick, _ in pick.effort = effort } }
    func pick(access: String, at place: Place) { change(place, pinsModel: false) { pick, _ in pick.access = access } }
    func toggleFast(at place: Place) { change(place) { pick, now in pick.tier = now.tier == Execution.fast ? Execution.standard : Execution.fast } }

    /// Другой агент начинает со своей обычной модели. Возврат к прежнему возвращает и её.
    func pick(agent: String, at place: Place) async {
        guard case .project = place, let now = execution(at: place), agent != (trials[place]?.agent ?? now.agent) else { return }
        guard agent != now.agent else { return trials[place] = nil }
        trials[place] = Trial(agent: agent)
        let failure: String
        do {
            let catalog = try await source.catalog(place, agent)
            // Пока грузилось, могли нажать на другого агента.
            guard trials[place]?.agent == agent, let now = execution(at: place), let base = bases[place] else { return }
            if let model = catalog.models.first(where: \.isDefault) ?? catalog.models.first {
                catalogs[Shelf(place: place, agent: agent)] = catalog
                trials[place] = nil
                let access = catalog.access(of: agent)
                var next = agent == base.agent ? base : Execution(agent: agent, model: model.id, effort: model.defaultEffort ?? now.effort)
                next.access = access.isEmpty || access.contains(now.access) ? now.access : access[0]
                var pick = ModelPick(next)
                if next.access == base.access { pick.access = nil }
                put(pick, at: place, base)
                return
            }
            failure = catalog.failure ?? "У агента нет моделей"
        } catch {
            failure = (error as? APIError)?.message ?? APIError.invalidResponse.message
        }
        if trials[place]?.agent == agent { trials[place]?.error = failure }
    }

    /// Панель закрыли на агенте, который не загрузился: сообщение уйдёт прежнему, его и покажем в следующий раз.
    func forgetFailedTrial(at place: Place) {
        if trials[place]?.error != nil { trials[place] = nil }
    }

    private func change(_ place: Place, pinsModel: Bool = true, _ edit: (inout ModelPick, Execution) -> Void) {
        guard let base = bases[place], let now = execution(at: place) else { return }
        var pick = picks[Self.owner(place)] ?? ModelPick()
        // В другом проекте обычная модель другая, и одно усилие к ней могло бы не подойти: запоминаем весь набор.
        if pinsModel, case .project = place { pick = ModelPick(agent: now.agent, model: now.model, effort: now.effort, tier: now.tier, access: pick.access) }
        edit(&pick, now)
        put(pick, at: place, base)
    }

    private func put(_ pick: ModelPick, at place: Place, _ base: Execution) {
        guard case .project = place else { return picks[Self.owner(place)] = pick.applied(to: base) == base ? nil : pick }
        // Совпадает с обычным только в этом проекте, поэтому помним и такой выбор.
        remember(pick)
    }

    private func remember(_ pick: ModelPick?) {
        picks[.newThread] = pick == ModelPick() ? nil : pick
        memory.save(picks[.newThread])
    }

    // MARK: Отправка

    /// Уходит с каждым сообщением, пока bb сам не запомнит выбор: сообщение могло встать в очередь.
    func pick(forThread id: String) -> ModelPick? { picks[.thread(id)] }

    /// Полный набор для нового треда или nil, если всё осталось обычным.
    func pick(forProject id: String) async throws -> ModelPick? {
        guard let pick = picks[.newThread] else { return nil }
        let place = Place.project(id)
        let base = if let known = bases[place] { known } else { try await source.current(place) }
        let agent = pick.applied(to: base).agent
        if catalogs[Shelf(place: place, agent: agent)] == nil { catalogs[Shelf(place: place, agent: agent)] = try await catalog(of: agent, at: place, base) }
        return ModelPick(resolve(base, at: place))
    }

    /// Сообщение дошло: выбранное теперь обычное для этого треда.
    func sent(inThread id: String) async {
        for place in Array(bases.keys) where Self.owner(place) == .thread(id) { await load(place) }
    }

    /// Тред создан. Модель остаётся и на следующий, а доступ дальше помнит сам проект: полный в одном не должен открыться во всех.
    /// Прежние обычные значения проекта устарели.
    func created() {
        var pick = picks[.newThread]
        pick?.access = nil
        remember(pick)
        trials = [:]
        for place in Array(bases.keys) where Self.owner(place) == .newThread { bases[place] = nil }
    }

    func clear() {
        picks = [:]
        memory.save(nil)
        trials = [:]
        errors = [:]
        bases = [:]
        catalogs = [:]
    }

    private func settle(_ place: Place) {
        guard case .thread = place, let base = bases[place], let pick = picks[Self.owner(place)], pick.applied(to: base) == base else { return }
        picks[Self.owner(place)] = nil
    }

    private static func owner(_ place: Place) -> Owner {
        switch place {
        case .project: .newThread
        case .thread(let id, _, _): .thread(id)
        }
    }
}

/// Последняя модель, выбранная для нового треда. Доступ здесь не хранится.
struct ModelMemory {
    private static let key = "new-thread-model"
    var store = UserDefaults.standard

    var pick: ModelPick? {
        (store.dictionary(forKey: Self.key) as? [String: String]).flatMap { ModelPick(.object($0.mapValues(JSONValue.string))) }
    }

    func save(_ pick: ModelPick?) {
        var pick = pick
        pick?.access = nil
        guard let fields = pick?.fields.compactMapValues(\.string), !fields.isEmpty else { return store.removeObject(forKey: Self.key) }
        store.set(fields, forKey: Self.key)
    }
}
