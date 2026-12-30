import UIKit
import UniformTypeIdentifiers

/// Картинки и файлы из буфера обмена. Текст и ссылки поле ввода вставляет само.
nonisolated enum PastedFile {
    /// Вложение по типу: у таких данных текст рядом — лишь подпись или адрес, если он не стоит первым.
    private static let media: [UTType] = [.image, .audiovisualContent, .pdf, .archive, .presentation, .spreadsheet]
    private static let words: [UTType] = [.text, .url, .rtfd, .flatRTFD]

    /// В каком виде взять скопированное, или nil, если это текст.
    /// Источник перечисляет типы от точного к запасным: у картинки из Safari за ней идёт адрес, а у таблицы за текстом идёт её снимок.
    /// - Parameter openable: типы, которые источник отдаёт настоящим файлом, как «Файлы». Только по ним скопированный .txt отличается от просто текста.
    static func type(in identifiers: [String], openable: [String] = []) -> String? {
        if let file = openable.first(where: { $0 != UTType.fileURL.identifier && $0 != UTType.url.identifier }) { return file }
        let known = identifiers.compactMap { id in UTType(id).map { (id: id, type: $0) } }
        func isWords(_ type: UTType) -> Bool { words.contains(where: type.conforms(to:)) }
        for (id, type) in known {
            if media.contains(where: type.conforms(to:)) { return id }
            // Рядом с адресом файла текст — это его имя.
            if isWords(type), !identifiers.contains(UTType.fileURL.identifier) { return nil }
        }
        return known.first { $0.type.conforms(to: .data) && !isWords($0.type) }?.id
    }

    static func type(of provider: NSItemProvider) -> String? {
        type(in: provider.registeredTypeIdentifiers, openable: provider.registeredTypeIdentifiers(fileOptions: .openInPlace))
    }

    /// Имя с расширением: источник часто отдаёт его без расширения или не отдаёт совсем.
    static func name(_ suggested: String?, type identifier: String) -> String {
        let type = UTType(identifier)
        let name = (suggested ?? "").replacing("/", with: "_").trimmingCharacters(in: .whitespacesAndNewlines)
        let base = name.isEmpty ? type?.conforms(to: .image) == true ? "Фото" : "Файл" : name
        guard let type, let ending = type.preferredFilenameExtension else { return base }
        // «Отчёт v1.2» — ещё не расширение.
        if let own = UTType(filenameExtension: (base as NSString).pathExtension), own.isDeclared { return base }
        return base + "." + ending
    }

    /// Чтение начинается сразу: разрешение на буфер действует, пока идёт сама вставка.
    @MainActor static func pending(_ provider: NSItemProvider) -> PendingFile? {
        guard let type = type(of: provider) else { return nil }
        let id = UUID().uuidString
        let name = name(provider.suggestedName, type: type)
        let reading = Task.immediate {
            let file = try await copy(provider, type: type, name: name)
            defer { try? FileManager.default.removeItem(at: file.deletingLastPathComponent()) }
            return try await AttachmentFiles.addFile(file, id: id)
        }
        return PendingFile(id: id, name: name, isImage: UTType(type)?.conforms(to: .image) == true) { _ in try await reading.value }
    }

    /// Система убирает свой файл, как только вернётся обработчик, поэтому забираем его внутри.
    @MainActor private static func copy(_ provider: NSItemProvider, type: String, name: String) async throws -> URL {
        try await withCheckedThrowingContinuation { continuation in
            _ = provider.loadFileRepresentation(forTypeIdentifier: type) { url, error in
                continuation.resume(with: Result {
                    guard let url else { throw error ?? AttachmentFiles.Failure.unreadable }
                    let folder = URL.temporaryDirectory.appending(path: "paste-" + UUID().uuidString, directoryHint: .isDirectory)
                    try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
                    let file = folder.appending(path: name)
                    try FileManager.default.copyItem(at: url, to: file)
                    return file
                })
            }
        }
    }
}
