import Foundation

/// Общая папка приложения и расширения «Поделиться»: расширение кладёт туда посылку, приложение переносит её в черновик нового треда.
nonisolated struct SharedInbox: Sendable {
    enum Failure: Error { case noFolder, empty }

    struct Parcel: Identifiable, Sendable {
        let folder: URL
        var id: String { folder.lastPathComponent }
        var textFile: URL { folder.appending(path: SharedInbox.textName) }
        var text: String { (try? String(contentsOf: textFile, encoding: .utf8)) ?? "" }
        /// Каждый файл в своей папке: имена у снимков могут совпасть.
        var files: [URL] {
            SharedInbox.contents(folder.appending(path: SharedInbox.filesName)).flatMap(SharedInbox.contents)
        }
    }

    private static let textName = "text.txt", filesName = "files", draftPrefix = "draft-"
    /// Расширение могли закрыть на полпути. Посылка моложе ещё может собираться.
    private static let draftLifetime: TimeInterval = 60 * 60

    /// `nil`, если приложение собрали без общей группы.
    let root: URL?

    init(root: URL?) { self.root = root }

    init() {
        let group = Bundle.main.object(forInfoDictionaryKey: "BBAppGroup") as? String
        root = group.flatMap(FileManager.default.containerURL(forSecurityApplicationGroupIdentifier:))?.appending(path: "Shared", directoryHint: .isDirectory)
    }

    /// Ссылка, которой расширение открывает приложение.
    static func isLink(_ url: URL, app: String? = Bundle.main.bundleIdentifier) -> Bool {
        url.host() == "shared" && url.scheme?.lowercased() == app?.lowercased()
    }

    // MARK: Расширение

    /// Складывает посылку в стороне и только целиком показывает приложению. Файлы переносит к себе.
    func put(_ text: String, files: [URL], at date: Date = .now) throws {
        guard let root else { throw Failure.noFolder }
        guard !text.isEmpty || !files.isEmpty else { throw Failure.empty }
        let manager = FileManager.default
        // Имя начинается со времени, поэтому порядок имён и есть порядок отправки.
        let name = String(format: "%015.0f-", date.timeIntervalSince1970 * 1000) + UUID().uuidString
        let draft = root.appending(path: Self.draftPrefix + name, directoryHint: .isDirectory)
        do {
            try manager.createDirectory(at: draft, withIntermediateDirectories: true)
            if !text.isEmpty { try Data(text.utf8).write(to: draft.appending(path: Self.textName), options: .completeFileProtection) }
            for (index, file) in files.enumerated() {
                let folder = draft.appending(path: "\(Self.filesName)/\(String(format: "%03d", index))", directoryHint: .isDirectory)
                try manager.createDirectory(at: folder, withIntermediateDirectories: true)
                let target = folder.appending(path: file.lastPathComponent)
                try manager.moveItem(at: file, to: target)
                try? manager.setAttributes([.protectionKey: FileProtectionType.complete], ofItemAtPath: target.path)
            }
            try manager.moveItem(at: draft, to: root.appending(path: name, directoryHint: .isDirectory))
        } catch {
            try? manager.removeItem(at: draft)
            throw error
        }
    }

    /// Текст посылки. Подпись часто повторяет сам текст или ссылку, дважды её не пишем.
    static func text(note: String, texts: [String], links: [URL]) -> String {
        var parts: [String] = []
        for part in [note] + texts {
            let part = part.trimmingCharacters(in: .whitespacesAndNewlines)
            guard !part.isEmpty, !parts.contains(where: { $0.contains(part) }) else { continue }
            parts.removeAll { part.contains($0) }
            parts.append(part)
        }
        // Ссылки сверяем целиком: одна может быть началом другой.
        for link in links.map(\.absoluteString) where !parts.contains(where: { $0.split(whereSeparator: \.isWhitespace).contains(link[...]) }) {
            parts.append(link)
        }
        return parts.joined(separator: "\n")
    }

    // MARK: Приложение

    /// Целые посылки по порядку. Пустые и брошенные заодно убирает.
    func parcels(now: Date = .now) -> [Parcel] {
        guard let root else { return [] }
        return Self.contents(root).compactMap { folder in
            if folder.lastPathComponent.hasPrefix(Self.draftPrefix) {
                let made = (try? folder.resourceValues(forKeys: [.creationDateKey]))?.creationDate ?? now
                if now.timeIntervalSince(made) > Self.draftLifetime { try? FileManager.default.removeItem(at: folder) }
                return nil
            }
            let parcel = Parcel(folder: folder)
            guard FileManager.default.fileExists(atPath: parcel.textFile.path) || !parcel.files.isEmpty else {
                try? FileManager.default.removeItem(at: folder)
                return nil
            }
            return parcel
        }
    }

    func clear() {
        if let root { try? FileManager.default.removeItem(at: root) }
    }

    private static func contents(_ folder: URL) -> [URL] {
        ((try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? []).sorted { $0.lastPathComponent < $1.lastPathComponent }
    }
}
