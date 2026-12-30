import Foundation

/// Раскладка плагина «Папки проектов»: те же папки, порядок и иконки, что в боковой панели bb.
nonisolated struct ProjectFolders: Hashable, Sendable {
    static let plugin = "project-folders"
    static let root = "root"

    struct Folder: Hashable, Sendable {
        let id: String
        let name: String
        let color: String?
    }

    struct Activity: Hashable, Sendable {
        let at: Date
        let seen: Date
    }

    let raw: JSONValue
    let folders: [String: Folder]
    let children: [String: [String]]
    let hidden: Set<String>
    let staleDays: Int
    let showsProviderIcons: Bool
    /// «glyph:имя» либо картинка `data:image/…`.
    let icons: [String: String]
    let activity: [String: Activity]

    init?(_ raw: JSONValue) {
        guard let layout = raw["layout"], let children = layout["children"]?.object else { return nil }
        self.raw = raw
        self.children = children.mapValues { ($0.array ?? []).compactMap(\.string) }
        folders = Dictionary((layout["folders"]?.array ?? []).compactMap { item in
            guard let id = item["id"]?.string, let name = item["name"]?.string else { return nil }
            return ("folder:" + id, Folder(id: id, name: name, color: item["color"]?.string))
        }, uniquingKeysWith: { $1 })
        hidden = Set((layout["hidden"]?.array ?? []).compactMap(\.string))
        staleDays = layout["prefs"]?["staleDays"]?.int ?? 7
        showsProviderIcons = layout["prefs"]?["showProviderIcons"]?.bool ?? true
        icons = raw["icons"]?.object?.compactMapValues(\.string) ?? [:]
        activity = raw["activity"]?.object?.compactMapValues { item in
            guard let at = item["at"]?.date, let seen = item["seen"]?.date else { return nil }
            return Activity(at: at, seen: seen)
        } ?? [:]
    }

    /// Проект и папки над ним, ближняя первой.
    func chain(_ key: String) -> [String] {
        var chain = [key]
        while let parent = children.first(where: { $0.value.contains(chain[chain.count - 1]) })?.key,
              parent != Self.root, !chain.contains(parent) { chain.append(parent) }
        return chain
    }

    /// Цвета папок в плагине.
    static func color(_ name: String?) -> UInt32? {
        switch name {
        case "violet": 0x8B5CF6
        case "blue": 0x3B82F6
        case "green": 0x22C55E
        case "yellow": 0xEAB308
        case "orange": 0xF97316
        case "pink": 0xEC4899
        case "gray": 0x64748B
        default: nil
        }
    }

    /// Картинка из `data:image/…`, растровая или SVG: рисует её `IconPicture`.
    static func picture(_ icon: String) -> Data? {
        guard icon.hasPrefix("data:image/"), let comma = icon.firstIndex(of: ",") else { return nil }
        return Data(base64Encoded: String(icon[icon.index(after: comma)...]))
    }

    /// Импортированные треды несут время импорта; плагин помнит настоящее, пока в треде не случилось новое.
    func lastActivity(of thread: ThreadSummary) -> Date {
        guard let record = activity[thread.id], thread.updatedAt <= record.seen else { return thread.updatedAt }
        return record.at
    }
}

/// Когда просить проекты, папки и иконки. Меняются они редко, и об этом приходит событие, а весят почти треть всего списка.
nonisolated struct ProjectsRefresh: Sendable {
    /// На случай, если событие прошло мимо.
    static let pause: TimeInterval = 300
    static let retry: TimeInterval = 10

    private var next = Date.distantPast

    mutating func need() { next = .distantPast }

    /// Пора ли спросить сейчас. Событие, которое придёт, пока едет ответ, попросит ещё раз.
    mutating func begin(at now: Date) -> Bool {
        guard now >= next else { return false }
        next = now.addingTimeInterval(Self.pause)
        return true
    }

    mutating func failed(at now: Date) { next = min(next, now.addingTimeInterval(Self.retry)) }
}

/// Папка проекта на одной из машин.
nonisolated struct ProjectSource: Hashable, Sendable {
    let machine: String
    let path: String
}

nonisolated struct Project: Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let isPersonal: Bool
    let sources: [ProjectSource]

    init(id: String, name: String, isPersonal: Bool = false, sources: [ProjectSource] = []) {
        self.id = id
        self.name = isPersonal ? "Без проекта" : name
        self.isPersonal = isPersonal
        self.sources = sources
    }

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let name = raw["name"]?.string else { return nil }
        self.init(id: id, name: name, isPersonal: id == "proj_personal" || raw["kind"]?.string == "personal",
                  sources: (raw["sources"]?.array ?? []).compactMap { source in
                      guard let machine = source["hostId"]?.string, let path = source["path"]?.string else { return nil }
                      return ProjectSource(machine: machine, path: path)
                  })
    }
}
