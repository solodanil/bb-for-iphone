import Foundation
import UniformTypeIdentifiers

extension Drafts {
    /// Переносит посылку из меню «Поделиться» в поле. Из общей папки каждая часть уходит, только когда сохранена здесь:
    /// закрытое на полпути приложение доберёт остальное при следующем запуске.
    func take(_ parcel: SharedInbox.Parcel, to key: String) {
        let text = parcel.text
        if !text.isEmpty {
            add(text, separator: "\n", to: key)
            let saving = store()
            Task {
                await saving.value
                try? FileManager.default.removeItem(at: parcel.textFile)
            }
        }
        let files = parcel.files.map { file in
            PendingFile(name: file.lastPathComponent, isImage: UTType(filenameExtension: file.pathExtension)?.conforms(to: .image) == true) { id in
                defer { try? FileManager.default.removeItem(at: file) }
                return try await AttachmentFiles.addFile(file, id: id)
            }
        }
        if !files.isEmpty { attach(files, to: key) }
    }
}
