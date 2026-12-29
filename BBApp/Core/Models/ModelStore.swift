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

    /// Проект нового треда может смениться, пока пишут, а выбранная модель остаётся. Поэтому у нового треда выбор один.
    private enum Owner: Hashable { case newThread, thread(String) }

    private var picks: [Owner: ModelPick] = [:]
    private(set) var trials: [Place: Trial] = [:]
    private(set) var errors: [Place: String] = [:]
    private var bases: [Place: Execution] = [:]
    private var catalogs: [Shelf: ModelCatalog] = [:]
    @ObservationIgnored private let source: Source

    init(source: Source) { self.source = source }

    func execution(at place: Place) -> Execution? {
        bases[place].map { base in picks[Self.owner(place)]?.applied(to: base) ?? base }
    }

    func catalog(at place: Place) -> ModelCatalog? { execution(at: place).flatMap { catalogs[Shelf(place: place, agent: $0.agent)] } }

    func load(_ place: Place) async {
        do {
            let base = try await source.current(place)
            bases[place] = base
            settle(place)
            let agent = execution(at: place)?.agent ?? base.agent
            catalogs[Shelf(place: place, agent: agent)] = try await source.catalog(place, agent)
            errors[place] = nil
        } catch is CancellationError {
        } catch {
            errors[place] = (error as? APIError)?.message ?? APIError.invalidResponse.message
        }
    }

    // MARK: Выбор

    func pick(model: AgentModel, at place: Place) {
        change(place) { pick, now in
            pick.agent = now.agent
            pick.model = model.id
            // Усилие записываем и прежнее: у нового треда ещё может смениться проект, а с ним и обычные значения.
            pick.effort = model.effort(keeping: now.effort)
            if !model.allows(tier: now.tier) { pick.tier = Execution.standard }
        }
    }

    func pick(effort: String, at place: Place) { change(place) { pick, _ in pick.effort = effort } }
    func pick(access: String, at place: Place) { change(place) { pick, _ in pick.access = access } }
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
                put(ModelPick(next), at: place, base)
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

    private func change(_ place: Place, _ edit: (inout ModelPick, Execution) -> Void) {
        guard let base = bases[place], let now = execution(at: place) else { return }
        var pick = picks[Self.owner(place)] ?? ModelPick()
        edit(&pick, now)
        put(pick, at: place, base)
    }

    private func put(_ pick: ModelPick, at place: Place, _ base: Execution) {
        picks[Self.owner(place)] = pick.applied(to: base) == base ? nil : pick
    }

    // MARK: Отправка

    /// Уходит с каждым сообщением, пока bb сам не запомнит выбор: сообщение могло встать в очередь.
    func pick(forThread id: String) -> ModelPick? { picks[.thread(id)] }

    /// Полный набор для нового треда или nil, если всё осталось обычным.
    func pick(forProject id: String) async throws -> ModelPick? {
        guard let pick = picks[.newThread] else { return nil }
        let place = Place.project(id)
        let base = if let known = bases[place] { known } else { try await source.current(place) }
        return ModelPick(pick.applied(to: base))
    }

    /// Сообщение дошло: выбранное теперь обычное для этого треда.
    func sent(inThread id: String) async {
        for place in Array(bases.keys) where Self.owner(place) == .thread(id) { await load(place) }
    }

    /// Тред создан. Проект запомнил выбор, поэтому прежние обычные значения устарели.
    func created() {
        picks[.newThread] = nil
        trials = [:]
        for place in Array(bases.keys) where Self.owner(place) == .newThread { bases[place] = nil }
    }

    func clear() {
        picks = [:]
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
