import Foundation
import Testing
@testable import BBApp

/// Машина с папками вместо настоящей.
@MainActor
private final class FakeMachine {
    var machines = [NewProjectTests.machine("mac", kind: "laptop", family: "macos"), NewProjectTests.machine("vps")]
    var disk: [String: Set<String>] = [
        "vps": ["/home/d", "/home/d/Projects", "/home/d/Projects/Eurotrip", "/home/d/Projects/Диплом", "/home/d/Work"],
        "mac": ["/Users/d", "/Users/d/Projects", "/Users/d/Projects/Podcast"],
    ]
    var projects = [Project(id: "trip", name: "Поездка", sources: [ProjectSource(machine: "vps", path: "/home/d/Projects/Eurotrip")])]
    var made: [String] = []
    var created: [ProjectSource] = []
    var makeError: APIError?
    var createError: APIError?
    var folderError: APIError?
    /// Ошибка только для этого пути.
    var brokenPath: String?
    /// Ссылки: путь к ним и куда они ведут.
    var links: [String: String] = [:]
    var hidden: Set<String> = []
    var pause: [String: CheckedContinuation<Void, Never>] = [:]
    var slow: Set<String> = []

    func form(_ memory: NewProjectMemory) -> NewProject {
        NewProject(source: .init(
            machines: { self.machines },
            folder: { machine, path in
                if self.slow.contains(machine) { await withCheckedContinuation { self.pause[machine] = $0 } }
                return try self.folder(machine, path)
            },
            makeFolder: { target in
                if let error = self.makeError { throw error }
                guard self.disk[target.machine]?.insert(target.path).inserted == true else { throw APIError.http(status: 502, code: "EEXIST") }
                self.made.append(target.path)
            },
            create: { name, target in
                if let error = self.createError { throw error }
                if let known = self.projects.first(where: { $0.sources == [target] }) { return known }
                self.created.append(target)
                self.projects.append(Project(id: "new", name: name, sources: [target]))
                return self.projects.last!
            },
            projects: { self.projects }
        ), memory: memory)
    }

    private func folder(_ machine: String, _ path: String?) throws -> RemoteFolder {
        if let folderError, brokenPath == nil || brokenPath == path { throw folderError }
        let path = path.map { links[$0] ?? $0 } ?? (machine == "mac" ? "/Users/d" : "/home/d")
        guard let all = disk[machine], all.contains(path) else { throw APIError.http(status: 502, code: "ENOENT") }
        return NewProjectTests.folder(path, all.filter { !hidden.contains($0) && $0.hasPrefix(path + "/") && !$0.dropFirst(path.count + 1).contains("/") }.sorted())
    }
}

@MainActor
struct NewProjectTests {
    private let host = FakeMachine()
    private let memory: NewProjectMemory = {
        let name = "new-project-tests-\(UUID().uuidString)"
        return NewProjectMemory(store: UserDefaults(suiteName: name)!)
    }()

    nonisolated static func machine(_ id: String, kind: String = "cloud", family: String = "linux", status: String = "connected") -> Machine {
        Machine(["id": .string(id), "name": .string(id), "kind": .string(kind), "status": .string(status), "os": ["family": .string(family)]])!
    }

    nonisolated static func folder(_ path: String, _ inner: [String]) -> RemoteFolder {
        let entries = inner.map { ["kind": "directory", "name": .string(RemoteFolder.name(of: $0)), "path": .string($0)] as JSONValue }
        return RemoteFolder(["directory": .string(path), "entries": .array(entries + [["kind": "file", "name": "a.txt", "path": .string(path + "/a.txt")]])])!
    }

    private func loaded() async -> NewProject {
        let form = host.form(memory)
        await form.load()
        return form
    }

    @Test func firstTimeOffersAlwaysOnMachineAndProjects() async {
        let form = await loaded()
        #expect(form.machine?.id == "vps")
        #expect(form.place?.folder.path == "/home/d/Projects")
        #expect(form.outcome == .nothing)
        form.title = " Подкаст "
        #expect(form.outcome == .newFolder("/home/d/Projects/Подкаст"))
        #expect(form.shown("/home/d/Projects/Подкаст") == "~/Projects/Подкаст")
        #expect(form.shown("/home/dan/x") == "/home/dan/x")
    }

    @Test func withoutProjectsStartsAtHome() async {
        host.disk["vps"] = ["/home/d", "/home/d/Work"]
        #expect(await loaded().place?.folder.path == "/home/d")
    }

    @Test func createsFolderAndProjectThenRemembersPlace() async {
        let form = await loaded()
        form.choose(.inside(Self.folder("/home/d/Work", [])))
        form.title = "Подкаст"
        #expect(await form.submit() == "new")
        #expect(host.made == ["/home/d/Work/Подкаст"])
        #expect(host.created == [ProjectSource(machine: "vps", path: "/home/d/Work/Подкаст")])
        let next = await loaded()
        #expect(next.place?.folder.path == "/home/d/Work")
        // Запомненной папки больше нет.
        host.disk["vps"]?.remove("/home/d/Work")
        #expect(await loaded().place?.folder.path == "/home/d/Projects")
    }

    @Test func remembersMachineEvenWhenItIsOffline() async {
        memory.remember(machine: "mac", folder: "/Users/d/Projects")
        host.machines[0] = Self.machine("mac", kind: "laptop", family: "macos", status: "disconnected")
        let form = await loaded()
        form.title = "Подкаст"
        #expect(form.machine?.id == "mac")
        #expect(form.place == nil)
        #expect(form.outcome == .nothing)
        #expect(await form.submit() == nil)
        // Ноутбук открыли.
        host.machines[0] = Self.machine("mac", kind: "laptop", family: "macos")
        await form.load()
        #expect(form.outcome == .newFolder("/Users/d/Projects/Подкаст"))
    }

    @Test func lostConnectionDoesNotSwapRememberedFolder() async {
        memory.remember(machine: "vps", folder: "/home/d/Work")
        host.folderError = .network
        host.brokenPath = "/home/d/Work"
        let form = await loaded()
        #expect(form.failure == .network)
        #expect(form.place == nil)
        host.folderError = nil
        await form.load()
        #expect(form.failure == nil)
        #expect(form.place?.folder.path == "/home/d/Work")
    }

    @Test func usesFolderThatIsAlreadyThere() async {
        let form = await loaded()
        form.title = "Диплом"
        #expect(form.outcome == .foundFolder("/home/d/Projects/Диплом"))
        #expect(await form.submit() == "new")
        #expect(host.made.isEmpty)
        #expect(host.created.map(\.path) == ["/home/d/Projects/Диплом"])
    }

    @Test func macIgnoresCaseAndLinuxDoesNot() async {
        let form = await loaded()
        form.title = "диплом"
        #expect(form.outcome == .newFolder("/home/d/Projects/диплом"))
        await form.select(host.machines[0])
        form.title = "podcast"
        #expect(form.outcome == .foundFolder("/Users/d/Projects/Podcast"))
    }

    @Test func offersProjectThatLivesInTheFolder() async {
        let form = await loaded()
        form.title = "Eurotrip"
        #expect(form.outcome == .taken(host.projects[0]))
        #expect(await form.submit() == "trip")
        #expect(host.created.isEmpty)
        // Тот же путь на другой машине свободен.
        host.disk["mac"]?.insert("/home/d/Projects/Eurotrip")
        await form.select(host.machines[0])
        form.choose(.itself(Self.folder("/home/d/Projects/Eurotrip", [])))
        #expect(form.outcome == .folder("/home/d/Projects/Eurotrip"))
    }

    @Test func doesNotPassOldProjectForNewOne() async {
        // Проект в этой папке завели в вебе, пока форма была открыта.
        let old = Project(id: "old", name: "ВКР", sources: [ProjectSource(machine: "vps", path: "/home/d/Projects/Диплом")])
        let form = NewProject(source: .init(
            machines: { self.host.machines }, folder: { _, path in Self.folder(path ?? "/home/d", path == nil ? ["/home/d/Projects"] : path == "/home/d/Projects" ? ["/home/d/Projects/Диплом"] : []) },
            makeFolder: { _ in },
            create: { _, _ in self.host.projects.append(old); return old }, projects: { self.host.projects }
        ), memory: memory)
        await form.load()
        form.title = "Диплом"
        #expect(await form.submit() == nil)
        #expect(form.outcome == .taken(old))
        #expect(await form.submit() == "old")
    }

    @Test func readyFolderLendsItsNameToEmptyTitle() async {
        let form = await loaded()
        let work = Self.folder("/home/d/Work", []), thesis = Self.folder("/home/d/Projects/Диплом", [])
        form.choose(.itself(work))
        #expect(form.title == "Work")
        form.choose(.itself(thesis))
        #expect(form.title == "Диплом")
        form.choose(.inside(work))
        #expect(form.title.isEmpty)
        form.title = "Моё"
        form.choose(.itself(thesis))
        #expect(form.title == "Моё")
        #expect(await form.submit() == "new")
        #expect(host.created.map(\.path) == ["/home/d/Projects/Диплом"])
        #expect(host.projects.last?.name == "Моё")
        #expect(host.made.isEmpty)
        #expect(memory.folder(on: "vps") == "/home/d/Projects")
    }

    @Test(arguments: ["a/b", "a\\b", ".", "..", String(repeating: "я", count: 128)])
    func rejectsNamesThatAreNotFolders(name: String) async {
        let form = await loaded()
        form.title = name
        guard case .wrongName = form.outcome else { Issue.record("\(form.outcome)"); return }
        #expect(await form.submit() == nil)
        #expect(host.made.isEmpty)
    }

    @Test func repeatsAfterFolderWasMadeButProjectWasNot() async {
        let form = await loaded()
        form.title = "Подкаст"
        host.createError = .network
        #expect(await form.submit() == nil)
        #expect(form.error == "Нет сети")
        #expect(form.outcome == .foundFolder("/home/d/Projects/Подкаст"))
        host.createError = nil
        #expect(await form.submit() == "new")
        #expect(host.made == ["/home/d/Projects/Подкаст"])
    }

    @Test func folderThatAppearedMeanwhileIsShownNotOverwritten() async {
        let form = await loaded()
        form.title = "Подкаст"
        host.disk["vps"]?.insert("/home/d/Projects/Подкаст")
        #expect(await form.submit() == nil)
        #expect(form.error == nil)
        #expect(form.outcome == .foundFolder("/home/d/Projects/Подкаст"))
        #expect(host.created.isEmpty)
    }

    @Test func hiddenNameClashIsExplained() async {
        let form = await loaded()
        form.title = "Подкаст"
        host.makeError = .http(status: 502, code: "EEXIST")
        #expect(await form.submit() == nil)
        #expect(form.error == "Такое имя в этой папке уже занято")
        host.makeError = .http(status: 502, code: "EACCES")
        _ = await form.submit()
        #expect(form.error == "К этой папке нет доступа")
    }

    @Test func hiddenFolderIsUsedOnSecondTry() async {
        host.disk["vps"]?.insert("/home/d/Projects/.dotfiles")
        host.hidden = ["/home/d/Projects/.dotfiles"]
        let form = await loaded()
        form.title = ".dotfiles"
        #expect(form.outcome == .newFolder("/home/d/Projects/.dotfiles"))
        #expect(await form.submit() == nil)
        #expect(form.error == nil)
        #expect(form.outcome == .foundFolder("/home/d/Projects/.dotfiles"))
        #expect(await form.submit() == "new")
    }

    @Test func smartQuotesFindPlainFolder() async {
        host.disk["vps"]?.insert("/home/d/Projects/Juma's case")
        let form = await loaded()
        form.title = "Juma’s case"
        #expect(form.outcome == .foundFolder("/home/d/Projects/Juma's case"))
    }

    @Test func linkToTakenFolderDoesNotMakeSecondProject() async {
        host.disk["vps"]?.insert("/home/d/Projects/trip")
        host.links["/home/d/Projects/trip"] = "/home/d/Projects/Eurotrip"
        let form = await loaded()
        form.title = "trip"
        #expect(await form.submit() == nil)
        #expect(form.outcome == .taken(host.projects[0]))
        #expect(host.created.isEmpty)
    }

    @Test func homeAsProjectDoesNotOfferFolderAboveIt() async {
        let form = await loaded()
        form.choose(.itself(form.home!))
        #expect(await form.submit() == "new")
        #expect(memory.folder(on: "vps") == "/home/d")
    }

    @Test func slowMachineDoesNotSpoilTheOneChosenLater() async {
        host.slow = ["vps"]
        let form = host.form(memory)
        let loading = Task { await form.load() }
        while host.pause["vps"] == nil { await Task.yield() }
        await form.select(host.machines[0])
        #expect(form.place?.folder.path == "/Users/d/Projects")
        host.slow = []
        host.folderError = .network
        host.pause["vps"]?.resume()
        await loading.value
        #expect(form.machine?.id == "mac")
        #expect(form.failure == nil)
        #expect(form.place?.folder.path == "/Users/d/Projects")
    }

    @Test func trailLeadsFromHome() async {
        let form = await loaded()
        #expect(form.trail(to: "/home/d/Projects/Диплом") == ["/home/d", "/home/d/Projects", "/home/d/Projects/Диплом"])
        #expect(form.trail(to: "/home/d") == ["/home/d"])
        #expect(form.trail(to: "/srv/x") == ["/home/d", "/srv/x"])
    }

    @Test func cacheKeepsProjectFolders() async {
        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let all = host.projects + [Project(id: "proj_personal", name: "Personal", isPersonal: true)]
        await DiskCache(root: root).save(projects: all)
        #expect(await DiskCache(root: root).projects() == all)
    }
}
