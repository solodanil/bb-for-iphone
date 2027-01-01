import UIKit
import UniformTypeIdentifiers

/// Отдельно от `PastedFile`: расширению «Поделиться» поле ввода не нужно.
extension PastedFile {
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
}
