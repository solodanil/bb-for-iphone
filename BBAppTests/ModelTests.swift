import Foundation
import Testing
@testable import BBApp

private func model(_ id: String, _ name: String, efforts: [String] = ["low", "medium", "high"], usual: String = "medium", isDefault: Bool = false, tiers: [String]? = nil) -> JSONValue {
    var raw: [String: JSONValue] = ["model": .string(id), "displayName": .string(name), "isDefault": .bool(isDefault), "defaultReasoningEffort": .string(usual),
                                    "supportedReasoningEfforts": .array(efforts.map { ["reasoningEffort": .string($0)] })]
    if let tiers { raw["supportedServiceTiers"] = .array(tiers.map { ["id": .string($0)] }) }
    return .object(raw)
}

private func agent(_ id: String, _ name: String, available: Bool = true) -> JSONValue {
    ["id": .string(id), "displayName": .string(name), "available": .bool(available), "reasoningLevels": [["id": "ultracode", "label": "Ultracode"]],
     "serviceTiers": [["id": "default"], ["id": "fast"]], "capabilities": ["permissionModes": ["accept-edits", "auto", "full"]]]
}

private func catalog(_ models: [JSONValue], ceiling: String = "full", error: JSONValue = .null) -> ModelCatalog {
    ModelCatalog(["providers": [agent("claude-code", "Claude Code"), agent("codex", "Codex"), agent("off", "Off", available: false)], "models": .array(models),
                  "selectedOnlyModels": [model("opus", "Opus")], "permissionCeiling": .string(ceiling), "modelLoadError": error])
}

private let claude = catalog([model("opus-2", "Opus 2.1", efforts: ["low", "medium", "high", "max"], isDefault: true), model("haiku-2", "Haiku 2", tiers: ["default"]), model("opus-1", "Opus 1.9")])
private let codex = catalog([model("gpt", "GPT-2-Astra", usual: "low", isDefault: true)])

struct ModelCatalogTests {
    @Test func showsNewestOfEachFamily() {
        #expect(claude.agents.map(\.name) == ["Claude", "Codex"])
        #expect(claude.main(with: "opus-2").map(\.id) == ["opus-2", "haiku-2"])
        #expect(claude.main(with: "opus-1").map(\.id) == ["opus-2", "haiku-2", "opus-1"], "выбранная старая модель видна сразу")
        #expect(claude.main(with: "opus").last?.id == "opus", "тред мог начаться с краткого имени")
        #expect(claude.hasOthers(than: claude.main(with: "opus-2")))
        #expect(!claude.hasOthers(than: claude.main(with: "opus-1")))
    }

    @Test func offersOnlyWhatAgentAndMachineAllow() {
        #expect(claude.hasFast(Execution(agent: "claude-code", model: "opus-2", effort: "low")))
        #expect(!claude.hasFast(Execution(agent: "claude-code", model: "haiku-2", effort: "low")))
        #expect(claude.access(of: "codex") == ["accept-edits", "auto", "full"])
        #expect(catalog([], ceiling: "auto").access(of: "codex") == ["accept-edits", "auto"])
        #expect(claude.title(effort: "ultracode", of: "codex") == "Ultracode")
        #expect(claude.title(effort: "xhigh", of: "codex") == "Очень высокое")
        #expect(catalog([], error: ["code": "missing_executable"]).failure == "Агент не установлен на компьютере")
        #expect(claude.failure == nil)
    }
}

@MainActor struct ModelStoreTests {
    @MainActor private final class Server {
        var remembered = Execution(agent: "claude-code", model: "opus-2", effort: "max", tier: "fast")
        /// Чем обычно отвечает проект «другой».
        var elsewhere: Execution?
        var codexFails = false
        let memory = ModelMemory(store: UserDefaults(suiteName: "model-tests-\(UUID().uuidString)")!)

        func store() -> ModelStore {
            ModelStore(source: .init(current: { $0 == .project("другой") ? self.elsewhere ?? self.remembered : self.remembered }, catalog: { _, agent in
                if agent == "codex", self.codexFails { return catalog([], error: ["code": "missing_executable"]) }
                return agent == "codex" ? codex : claude
            }), memory: memory)
        }
    }

    private let thread = ModelStore.Place.thread("t", agent: "claude-code", environment: nil)
    private let project = ModelStore.Place.project("p")

    @Test func modelKeepsOnlyWhatItSupports() async throws {
        let store = Server().store()
        await store.load(thread)
        #expect(store.pick(forThread: "t") == nil, "пока ничего не меняли, в запрос ничего не уходит")

        store.pick(model: try #require(claude.model("haiku-2")), at: thread)
        #expect(store.execution(at: thread) == Execution(agent: "claude-code", model: "haiku-2", effort: "medium", tier: "default"))
        let pick = try #require(store.pick(forThread: "t"))
        #expect(pick.threadFields == ["model": "haiku-2", "reasoningLevel": "medium", "serviceTier": "default"])
        #expect(store.pick(forThread: "другой") == nil)
    }

    @Test func returningToUsualForgetsPick() async {
        let store = Server().store()
        await store.load(thread)
        store.toggleFast(at: thread)
        #expect(store.pick(forThread: "t")?.threadFields == ["serviceTier": "default"])
        store.toggleFast(at: thread)
        #expect(store.pick(forThread: "t") == nil)
    }

    @Test func pickStaysUntilServerRemembersIt() async {
        let server = Server()
        let store = server.store()
        await store.load(thread)
        store.pick(effort: "low", at: thread)
        // Сообщение встало в очередь: сервер ещё отвечает прежним.
        await store.sent(inThread: "t")
        #expect(store.pick(forThread: "t") != nil)
        server.remembered.effort = "low"
        await store.sent(inThread: "t")
        #expect(store.pick(forThread: "t") == nil)
        #expect(store.execution(at: thread)?.effort == "low")
    }

    @Test func newThreadTakesWholeChoiceToAnyProject() async throws {
        let store = Server().store()
        await store.load(project)
        #expect(try await store.pick(forProject: "p") == nil)
        await store.pick(agent: "codex", at: project)
        #expect(store.execution(at: project) == Execution(agent: "codex", model: "gpt", effort: "low"))
        store.pick(access: "full", at: project)

        let fields = try #require(try await store.pick(forProject: "другой")).fields
        #expect(fields == ["providerId": "codex", "model": "gpt", "reasoningLevel": "low", "serviceTier": "default", "permissionMode": "full"])
    }

    @Test func choiceStaysForNextThreads() async throws {
        let server = Server()
        server.elsewhere = Execution(agent: "claude-code", model: "opus-1", effort: "low")
        let store = server.store()
        await store.load(project)
        await store.pick(agent: "codex", at: project)
        store.pick(access: "full", at: project)
        store.created()
        let next = ModelPick(agent: "codex", model: "gpt", effort: "low", tier: "default", access: "auto")
        #expect(try await store.pick(forProject: "другой") == next, "модель та же, а полный доступ в другой проект не уходит")
        #expect(try await server.store().pick(forProject: "другой") == next, "выбор пережил перезапуск")

        // Обычная модель этого проекта выбрана рукой: в остальных нужна она же.
        await store.load(.project("другой"))
        await store.pick(agent: "claude-code", at: .project("другой"))
        store.created()
        #expect(try await store.pick(forProject: "p")?.model == "opus-1")

        store.clear()
        #expect(try await server.store().pick(forProject: "p") == nil)
    }

    @Test func effortTravelsWithItsModel() async throws {
        let server = Server()
        server.elsewhere = Execution(agent: "codex", model: "gpt", effort: "low")
        let store = server.store()
        await store.load(project)
        store.pick(effort: "high", at: project)
        let pick = try #require(try await store.pick(forProject: "другой"))
        #expect(pick.model == "opus-2" && pick.agent == "claude-code" && pick.effort == "high")
    }

    @Test func projectWithoutChosenAgentUsesItsOwn() async throws {
        let server = Server()
        let store = server.store()
        await store.load(project)
        await store.pick(agent: "codex", at: project)
        store.created()
        server.codexFails = true
        let other = ModelStore.Place.project("другой")
        await store.load(other)
        #expect(store.execution(at: other) == server.remembered)
        #expect(store.catalog(at: other) == claude)
        #expect(try await store.pick(forProject: "другой")?.model == "opus-2")
    }

    @Test func agentWithoutModelsChangesNothing() async throws {
        let server = Server()
        server.codexFails = true
        let store = server.store()
        await store.load(project)
        await store.pick(agent: "codex", at: project)
        #expect(store.trials[project] == .init(agent: "codex", error: "Агент не установлен на компьютере"))
        #expect(try await store.pick(forProject: "p") == nil)
        store.forgetFailedTrial(at: project)
        #expect(store.trials[project] == nil)
        #expect(store.execution(at: project)?.agent == "claude-code")
    }

    @Test func messageKeepsPickAfterRestart() throws {
        let pick = ModelPick(model: "haiku-2", effort: "low")
        let message = OutgoingMessage(threadId: "t", text: "привет", pick: pick, afterSequence: 1)
        #expect(OutgoingMessage(message.json)?.pick == pick)
        #expect(OutgoingMessage(OutgoingMessage(threadId: "t", text: "привет", afterSequence: 1).json)?.pick == nil)
    }
}
