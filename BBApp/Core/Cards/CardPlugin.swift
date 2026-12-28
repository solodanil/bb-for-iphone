import CryptoKit
import Foundation

/// Плагин bb, который рисует карточки. Его собранный код берём с сервера, поэтому карточки в приложении и в вебе всегда одной версии.
nonisolated struct CardPlugin: Hashable, Sendable {
    static let id = "genui"

    let js: String
    let css: String?

    init?(_ raw: JSONValue) {
        let bundle = raw["app"]?["bundle"]
        guard raw["enabled"]?.bool != false, let js = bundle?["jsUrl"]?.string else { return nil }
        self.js = js
        css = bundle?["cssUrl"]?.string
    }
}

/// Код плагина на диске. В адресе есть его хеш, поэтому сохранённое не устаревает.
nonisolated enum CardAssets {
    private static let root = URL.cachesDirectory.appending(path: "BBCards", directoryHint: .isDirectory)

    @concurrent static func known(_ path: String) async -> Data? { try? Data(contentsOf: location(path), options: .mappedIfSafe) }

    @concurrent static func save(_ data: Data, for path: String) async {
        // Старые сборки больше не понадобятся: держим последние восемь файлов.
        let manager = FileManager.default
        try? manager.createDirectory(at: root, withIntermediateDirectories: true)
        try? data.write(to: location(path), options: .atomic)
        let files = (try? manager.contentsOfDirectory(at: root, includingPropertiesForKeys: [.contentModificationDateKey])) ?? []
        let dated = files.map { ($0, (try? $0.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate) ?? .distantPast) }
        for (file, _) in dated.sorted(by: { $0.1 > $1.1 }).dropFirst(8) { try? manager.removeItem(at: file) }
    }

    static func clear() { try? FileManager.default.removeItem(at: root) }

    private static func location(_ path: String) -> URL {
        root.appending(path: SHA256.hash(data: Data(path.utf8)).map { String(format: "%02x", $0) }.joined())
    }
}
