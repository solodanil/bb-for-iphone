import CryptoKit
import Foundation
import ImageIO

/// Скачанные файлы из лент. Лежат в кэше: система сама удалит их, когда кончится место.
nonisolated enum RemoteFiles {
    private static let root = URL.cachesDirectory.appending(path: "BBFiles", directoryHint: .isDirectory)

    static func known(_ file: RemoteFile) -> URL? {
        let url = location(file)
        return FileManager.default.fileExists(atPath: url.path) ? url : nil
    }

    /// Скачана ли копия после того, как о файле написали.
    static func isCurrent(_ copy: URL, for file: RemoteFile) -> Bool {
        guard let date = file.date else { return true }
        let saved = try? FileManager.default.attributesOfItem(atPath: copy.path)[.modificationDate] as? Date
        return saved.map { $0 >= date } ?? false
    }

    @concurrent static func save(_ data: Data, for file: RemoteFile) async throws -> URL {
        let url = location(file)
        try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
        try data.write(to: url, options: [.atomic, .completeFileProtection])
        return url
    }

    static func forget(_ file: RemoteFile) { try? FileManager.default.removeItem(at: location(file)) }
    static func clear() { try? FileManager.default.removeItem(at: root) }

    /// Миниатюра читается сразу уменьшенной: в ленте может быть десяток больших снимков.
    @concurrent static func thumbnail(_ url: URL, maxSide: Int) async -> CGImage? {
        CGImageSourceCreateWithURL(url as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary).flatMap { AttachmentFiles.thumbnail($0, maxSide: maxSide) }
    }

    /// Имя файла сохраняем: его показывает просмотр и «Поделиться».
    private static func location(_ file: RemoteFile) -> URL {
        let key = SHA256.hash(data: Data(file.id.utf8)).prefix(12).map { String(format: "%02x", $0) }.joined()
        let name = String(file.name.map { $0 == "/" || $0 == ":" ? "_" : $0 }.suffix(100))
        return root.appending(path: key, directoryHint: .isDirectory).appending(path: name.isEmpty ? "file" : name)
    }
}
