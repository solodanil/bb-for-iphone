import Foundation

/// Последние треды и ленты на диске: приложение открывается с содержимым, а не с пустым экраном.
/// Файлы зашифрованы системой, пока телефон заблокирован, и не попадают в резервную копию.
actor DiskCache {
    static let maxTimelines = 30
    private static let version = 2

    private let root: URL

    init(root: URL = URL.applicationSupportDirectory.appending(path: "BBCache", directoryHint: .isDirectory)) {
        self.root = root
    }

    func threads() -> [ThreadSummary]? { read("threads")?.array?.compactMap(ThreadSummary.init) }
    func threadsDate() -> Date? {
        (try? url("threads").resourceValues(forKeys: [.contentModificationDateKey]))?.contentModificationDate
    }

    func save(threads: [ThreadSummary]) { write(.array(threads.map(\.raw)), to: "threads") }

    func projects() -> [Project]? {
        read("projects")?.array?.compactMap(Project.init)
    }

    func save(projects: [Project]) {
        write(.array(projects.map { project in
            let sources = project.sources.map { ["hostId": .string($0.machine), "path": .string($0.path)] as JSONValue }
            return ["id": .string(project.id), "name": .string(project.name), "kind": project.isPersonal ? "personal" : "standard", "sources": .array(sources)]
        }), to: "projects")
    }

    func folders() -> ProjectFolders? { read("folders").flatMap(ProjectFolders.init) }
    func save(folders: ProjectFolders) { write(folders.raw, to: "folders") }

    /// Очередь и черновики. Бросает, если файл есть, но прочитать его нельзя: телефон заблокирован, и это не то же самое, что пусто.
    func unsent() throws -> (outbox: [OutgoingMessage], drafts: Drafts.Saved) {
        let outbox = (try check("outbox")?.array ?? []).compactMap(OutgoingMessage.init)
        let texts = try check("drafts")?.object?.compactMapValues(\.string) ?? [:]
        let files = try check("draft-files")?.object ?? [:]
        // Запись без файла прикрепить уже не к чему.
        let kept = files.mapValues { ($0.array ?? []).compactMap(Attachment.init).filter { FileManager.default.fileExists(atPath: $0.file.path) } }
        return (outbox, Drafts.Saved(texts: texts, files: kept.filter { !$0.value.isEmpty }))
    }

    func agentLogos() -> [AgentLogo] { (read("agent-logos")?.array ?? []).compactMap(AgentLogo.init) }
    func save(agentLogos: [AgentLogo]) { write(.array(agentLogos.map(\.json)), to: "agent-logos") }

    func save(outbox: [OutgoingMessage]) { write(.array(outbox.map(\.json)), to: "outbox") }

    func save(drafts: Drafts.Saved) {
        write(.object(drafts.texts.mapValues(JSONValue.string)), to: "drafts")
        // Отдельно от текста: прежний файл черновиков читается как раньше.
        write(.object(drafts.files.mapValues { .array($0.map(\.json)) }), to: "draft-files")
    }

    func timeline(thread id: String) -> TimelineWindow? { read(Self.name(id)).flatMap(TimelineWindow.init) }

    func save(timeline: TimelineWindow, thread id: String) {
        write(timeline.json, to: Self.name(id))
        prune()
    }

    func clear() { try? FileManager.default.removeItem(at: root) }

    private static func name(_ id: String) -> String {
        "timeline-" + id.filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "_" || $0 == "-") }
    }

    private func url(_ name: String) -> URL { root.appending(path: name + ".json") }

    private func read(_ name: String) -> JSONValue? { try? check(name) }

    private func check(_ name: String) throws -> JSONValue? {
        guard FileManager.default.fileExists(atPath: url(name).path) else { return nil }
        let data = try Data(contentsOf: url(name))
        guard let file = try? JSONValue(data: data), file["version"]?.int == Self.version else { return nil }
        return file["value"]
    }

    private func write(_ value: JSONValue, to name: String) {
        do {
            if !FileManager.default.fileExists(atPath: root.path) {
                try FileManager.default.createDirectory(at: root, withIntermediateDirectories: true, attributes: [.protectionKey: FileProtectionType.complete])
                var values = URLResourceValues()
                values.isExcludedFromBackup = true
                var root = root
                try root.setResourceValues(values)
            }
            let data = try (["version": .int(Self.version), "value": value] as JSONValue).data()
            try data.write(to: url(name), options: [.atomic, .completeFileProtection])
        } catch {
            // Кэш необязателен: на заблокированном телефоне запись запрещена, лента просто загрузится заново.
        }
    }

    private func prune() {
        let keys: Set<URLResourceKey> = [.contentModificationDateKey]
        let files = (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: Array(keys))) ?? []
        let timelines = files.filter { $0.lastPathComponent.hasPrefix("timeline-") }
        guard timelines.count > Self.maxTimelines else { return }
        let dated = timelines.map { ($0, (try? $0.resourceValues(forKeys: keys))?.contentModificationDate ?? .distantPast) }
        for (url, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(Self.maxTimelines) {
            try? FileManager.default.removeItem(at: url)
        }
    }
}
