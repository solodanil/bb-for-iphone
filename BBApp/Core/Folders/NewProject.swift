import Foundation
import Observation

/// Компьютер, на котором может лежать проект.
nonisolated struct Machine: Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let isOnline: Bool
    let isLaptop: Bool
    /// На маке «Подкаст» и «подкаст» — одна папка.
    let ignoresCase: Bool

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let name = raw["name"]?.string else { return nil }
        self.id = id
        self.name = name
        isOnline = raw["status"]?.string == "connected"
        isLaptop = raw["kind"]?.string == "laptop"
        ignoresCase = raw["os"]?["family"]?.string == "macos"
    }
}

/// Папка на машине и то, что в ней лежит. Скрытое машина не показывает.
nonisolated struct RemoteFolder: Hashable, Sendable {
    struct Item: Hashable, Sendable {
        let name: String
        let path: String
    }

    let path: String
    let folders: [Item]

    init?(_ raw: JSONValue) {
        guard let path = raw["directory"]?.string, let entries = raw["entries"]?.array else { return nil }
        self.path = path
        folders = entries.compactMap { entry in
            guard entry["kind"]?.string == "directory", let name = entry["name"]?.string, let path = entry["path"]?.string else { return nil }
            return Item(name: name, path: path)
        }
    }

    var name: String { Self.name(of: path) }

    func path(to name: String) -> String { path.hasSuffix("/") ? path + name : path + "/" + name }

    static func name(of path: String) -> String { path.split(separator: "/").last.map(String.init) ?? path }
}

/// Форма «Новый проект»: название, машина и место на ней.
@Observable
final class NewProject {
    struct Source {
        let machines: () async throws -> [Machine]
        /// Без пути отдаёт домашнюю папку.
        let folder: (_ machine: String, _ path: String?) async throws -> RemoteFolder
        let makeFolder: (ProjectSource) async throws -> Void
        let create: (_ name: String, ProjectSource) async throws -> Project
        let projects: () -> [Project]
    }

    nonisolated enum Place: Hashable {
        /// Внутри появится папка с названием проекта.
        case inside(RemoteFolder)
        /// Проектом станет сама папка.
        case itself(RemoteFolder)

        var folder: RemoteFolder {
            switch self { case .inside(let folder), .itself(let folder): folder }
        }
    }

    /// Что сделает кнопка в углу.
    nonisolated enum Outcome: Hashable {
        case nothing
        case wrongName(String)
        case newFolder(String)
        /// Папка с таким названием уже лежит на этом месте.
        case foundFolder(String)
        case folder(String)
        case taken(Project)
    }

    var title = ""
    private(set) var machines: [Machine] = []
    private(set) var machine: Machine?
    private(set) var home: RemoteFolder?
    private(set) var place: Place?
    /// Папки, которых нет в списке, но машина говорит, что они есть: скрытые и служебные.
    private var unlisted: Set<String> = []
    private(set) var isLoading = false
    private(set) var isSending = false
    /// Машины или папка не загрузились, форму пока не заполнить.
    private(set) var failure: APIError?
    /// Не получилось создать: показываем один раз.
    var error: String?

    /// Название, которое форма взяла у выбранной папки, а не человек написал сам.
    @ObservationIgnored private var borrowedTitle: String?
    @ObservationIgnored private let source: Source
    @ObservationIgnored private let memory: NewProjectMemory

    init(source: Source, memory: NewProjectMemory = NewProjectMemory()) {
        self.source = source
        self.memory = memory
    }

    var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }

    var outcome: Outcome {
        guard let machine, machine.isOnline, let place else { return .nothing }
        switch place {
        case .itself(let folder):
            if let project = project(at: folder.path) { return .taken(project) }
            return name.isEmpty ? .nothing : .folder(folder.path)
        case .inside(let folder):
            guard !name.isEmpty else { return .nothing }
            if let problem = Self.problem(with: name) { return .wrongName(problem) }
            let key = Self.key(name)
            let found = folder.folders.first { $0.name == name }
                ?? folder.folders.first { Self.key($0.name) == key || machine.ignoresCase && Self.key($0.name).lowercased() == key.lowercased() }
            let path = found?.path ?? folder.path(to: name)
            if let project = project(at: path) { return .taken(project) }
            return found == nil && !unlisted.contains(path) ? .newFolder(path) : .foundFolder(path)
        }
    }

    /// Клавиатура сама ставит «умные» кавычки и тире, а в именах папок обычно простые.
    private static func key(_ name: String) -> String {
        name.replacing(#/[’‘]/#, with: "'").replacing(#/[“”„«»]/#, with: "\"").replacing(#/[–—]/#, with: "-")
    }

    /// Почему папку так не назвать.
    static func problem(with name: String) -> String? {
        if name.contains("/") || name.contains("\\") { return "В названии папки не может быть косой черты" }
        if name == "." || name == ".." { return "Так папку назвать нельзя" }
        // Больше 255 байт имя папки не занимает ни на маке, ни на Linux, а русская буква — это два.
        return name.utf8.count > 255 ? "Слишком длинное название для папки" : nil
    }

    /// Название папки для заголовка и строки формы.
    func title(of path: String) -> String { path == home?.path ? "Домашняя папка" : RemoteFolder.name(of: path) }

    /// Путь, как его показывают: домашняя папка сокращается до «~».
    func shown(_ path: String) -> String {
        guard let home = home?.path, path == home || path.hasPrefix(home + "/") else { return path }
        return "~" + path.dropFirst(home.count)
    }

    /// Папки от домашней до этой: по ним возвращается кнопка «назад».
    func trail(to path: String) -> [String] {
        guard let home = home?.path, path != home else { return [path] }
        guard path.hasPrefix(home + "/") else { return [home, path] }
        return path.dropFirst(home.count + 1).split(separator: "/").reduce(into: [home]) { $0.append("\($0.last ?? home)/\($1)") }
    }

    // MARK: Загрузка

    func load() async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        failure = nil
        do {
            machines = try await source.machines()
            let current = machine?.id ?? memory.machine
            let known = machines.first { $0.id == current }
            // Ноутбук бывает закрыт, поэтому впервые предлагаем машину, которая всегда включена.
            let next = known ?? machines.first { $0.isOnline && !$0.isLaptop } ?? machines.first(where: \.isOnline) ?? machines.first
            await settle(on: next)
        } catch {
            // Форма уже заполнена, значит, можно работать и со старым списком машин.
            if place == nil { failure = error as? APIError ?? .invalidResponse }
        }
    }

    func select(_ next: Machine) async {
        guard next.id != machine?.id else { return }
        await settle(on: next)
    }

    private func settle(on next: Machine?) async {
        if next?.id != machine?.id {
            home = nil
            place = nil
            returnTitle()
        }
        machine = next
        failure = nil
        guard let next, next.isOnline, place == nil else { return }
        // Пока папки грузятся, могут выбрать другую машину: её форму не трогаем.
        do {
            let home = try await source.folder(next.id, nil)
            let start = try await start(on: next, home)
            guard machine?.id == next.id, place == nil else { return }
            self.home = home
            place = .inside(start)
        } catch {
            if machine?.id == next.id, place == nil { failure = error as? APIError ?? .invalidResponse }
        }
    }

    /// Как в прошлый раз, иначе Projects, иначе домашняя.
    private func start(on machine: Machine, _ home: RemoteFolder) async throws -> RemoteFolder {
        for path in [memory.folder(on: machine.id), home.folders.first { $0.name == "Projects" }?.path].compactMap(\.self) {
            // Папку могли удалить или закрыть, а вот обрыв связи — не повод подставлять другую.
            do { return try await source.folder(machine.id, path) } catch let error as APIError where error.isFolderProblem {}
        }
        return home
    }

    // MARK: Выбор папки

    func folder(_ path: String) async throws -> RemoteFolder {
        guard let machine else { throw APIError.invalidResponse }
        return try await source.folder(machine.id, path)
    }

    func choose(_ next: Place) {
        place = next
        failure = nil
        switch next {
        case .inside: returnTitle()
        case .itself(let folder):
            guard name.isEmpty || title == borrowedTitle else { return }
            title = folder.name
            borrowedTitle = title
        }
    }

    private func returnTitle() {
        if let borrowedTitle, title == borrowedTitle { title = "" }
        borrowedTitle = nil
    }

    // MARK: Создание

    /// Возвращает проект, который пора выбрать, или nil, если форма остаётся открытой.
    func submit() async -> String? {
        guard !isSending, let machine else { return nil }
        var path: String
        let isNew: Bool
        switch outcome {
        case .nothing, .wrongName: return nil
        case .taken(let project): return project.id
        case .newFolder(let next):
            path = next
            isNew = true
        case .foundFolder(let next), .folder(let next):
            path = next
            isNew = false
        }
        isSending = true
        defer { isSending = false }
        let name = name
        do {
            if isNew { try await source.makeFolder(ProjectSource(machine: machine.id, path: path)) } else {
                // Папка может оказаться ссылкой, а проект записан по настоящему пути.
                let real = try await source.folder(machine.id, path)
                if real.path != path, project(at: real.path) != nil {
                    place = .itself(real)
                    return nil
                }
                path = real.path
            }
            let target = ProjectSource(machine: machine.id, path: path)
            let known = Set(source.projects().map(\.id))
            let made = try await source.create(name, target)
            // Папку успели занять: сервер молча отдаёт прежний проект, а человек ждал новый.
            if known.contains(made.id) || made.name != name, case .taken = outcome { return nil }
            memory.remember(machine: machine.id, folder: nextPlace)
            return made.id
        } catch {
            let problem = error as? APIError ?? .invalidResponse
            // Папка могла появиться раньше нас или до обрыва связи: перечитываем место, чтобы форма сказала правду.
            await refresh()
            if isNew, problem.isNameTaken {
                if outcome == .newFolder(path), (try? await source.folder(machine.id, path)) != nil { unlisted.insert(path) }
                if outcome != .newFolder(path) { return nil }
            }
            self.error = problem.folderMessage
            return nil
        }
    }

    private func refresh() async {
        guard let place, let machine, let next = try? await source.folder(machine.id, place.folder.path), self.place == place else { return }
        switch place {
        case .inside: self.place = .inside(next)
        case .itself: self.place = .itself(next)
        }
    }

    /// Где в следующий раз предложить новую папку: там же или рядом с выбранной, но не выше домашней.
    private var nextPlace: String {
        guard let place else { return "" }
        let path = place.folder.path
        guard case .itself = place, let home = home?.path, path.hasPrefix(home + "/"), let slash = path.lastIndex(of: "/") else { return path }
        return String(path[..<slash])
    }

    private func project(at path: String) -> Project? {
        guard let machine else { return nil }
        return source.projects().first { $0.sources.contains(ProjectSource(machine: machine.id, path: path)) }
    }
}

/// Машина и папка, выбранные в прошлый раз.
struct NewProjectMemory {
    private static let key = "new-project"
    var store = UserDefaults.standard

    var machine: String? { store.dictionary(forKey: Self.key)?["machine"] as? String }
    func folder(on machine: String) -> String? { folders[machine] }
    private var folders: [String: String] { store.dictionary(forKey: Self.key)?["folders"] as? [String: String] ?? [:] }

    func remember(machine: String, folder: String) {
        let next = folder.isEmpty ? folders : folders.merging([machine: folder]) { $1 }
        store.set(["machine": machine, "folders": next], forKey: Self.key)
    }

    func clear() { store.removeObject(forKey: Self.key) }
}

nonisolated extension APIError {
    private var folderCode: String? { if case .http(_, let code) = self { code } else { nil } }

    /// Дело в самой папке, а не в связи с машиной.
    var isFolderProblem: Bool { ["ENOENT", "ENOTDIR", "EACCES", "EPERM", "invalid_path"].contains(folderCode) }
    var isNameTaken: Bool { folderCode == "EEXIST" }

    var folderMessage: String {
        switch folderCode {
        case "ENOENT", "ENOTDIR": "Этой папки больше нет"
        case "EACCES", "EPERM", "EROFS": "К этой папке нет доступа"
        case "EEXIST": "Такое имя в этой папке уже занято"
        case "ENAMETOOLONG": "Слишком длинное название для папки"
        case "host_unavailable", "host_disconnected", "host_connection_lost": "Машина не на связи"
        case "command_timeout": "Машина не ответила"
        default: message
        }
    }
}
