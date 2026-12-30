import Foundation
import ImageIO
import UniformTypeIdentifiers

/// Фото или файл к сообщению. Копия лежит на диске приложения, пока сообщение не уйдёт.
nonisolated struct Attachment: Hashable, Identifiable, Sendable {
    let id: String
    let name: String
    let mimeType: String
    let size: Int
    /// То, что вернул сервер после загрузки. Повтор отправки файл второй раз не грузит.
    var uploaded: JSONValue?

    var isImage: Bool { mimeType.hasPrefix("image/") }
    var file: URL { AttachmentFiles.root.appending(path: id) }

    init(id: String = UUID().uuidString, name: String, mimeType: String, size: Int) {
        self.id = id
        self.name = name
        self.mimeType = mimeType
        self.size = size
    }

    init?(_ raw: JSONValue) {
        guard let id = raw["id"]?.string, let name = raw["name"]?.string, let type = raw["mimeType"]?.string, let size = raw["size"]?.int else { return nil }
        self.init(id: id, name: name, mimeType: type, size: size)
        uploaded = raw["uploaded"]
    }

    var json: JSONValue {
        ["id": .string(id), "name": .string(name), "mimeType": .string(mimeType), "size": .int(size), "uploaded": uploaded ?? .null]
    }
}

nonisolated enum AttachmentFiles {
    enum Failure: Error { case tooLarge, unreadable }

    /// Ограничение сервера на один файл.
    static let maxBytes = 35 * 1024 * 1024
    /// Больше модели всё равно уменьшают сами, а через мобильную сеть лишние мегабайты заметны.
    static let maxImageSide = 2560

    static let root = URL.applicationSupportDirectory.appending(path: "Attachments", directoryHint: .isDirectory)

    /// Фото: уменьшаем и переводим в JPEG. HEIC сервер не принимает.
    @concurrent static func addImage(_ data: Data, name: String = "Фото", id: String = UUID().uuidString) async throws -> Attachment {
        guard let jpeg = jpeg(from: data) else { throw Failure.unreadable }
        return try store(jpeg, name: (name as NSString).deletingPathExtension + ".jpg", mimeType: "image/jpeg", id: id)
    }

    /// Файл из «Файлов»: картинки проходят тот же путь, что фото, остальное уходит как есть.
    @concurrent static func addFile(_ url: URL, id: String = UUID().uuidString) async throws -> Attachment {
        let isScoped = url.startAccessingSecurityScopedResource()
        defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
        let type = UTType(filenameExtension: url.pathExtension)
        if let size = try? url.resourceValues(forKeys: [.fileSizeKey]).fileSize, size > maxBytes, type?.conforms(to: .image) != true { throw Failure.tooLarge }
        guard let data = try? Data(contentsOf: url, options: .mappedIfSafe) else { throw Failure.unreadable }
        // GIF и SVG пересжатие испортит.
        if let type, type.conforms(to: .image), type != .gif, type != .svg, let jpeg = jpeg(from: data) {
            return try store(jpeg, name: url.deletingPathExtension().lastPathComponent + ".jpg", mimeType: "image/jpeg", id: id)
        }
        return try store(data, name: url.lastPathComponent, mimeType: type?.preferredMIMEType ?? "application/octet-stream", id: id)
    }

    static func remove(_ attachments: [Attachment]) {
        for attachment in attachments { try? FileManager.default.removeItem(at: attachment.file) }
    }

    /// Файлы, на которые больше никто не ссылается: сообщение ушло или приложение закрыли до отправки.
    @concurrent static func removeAll(except keep: Set<String>) async {
        for file in (try? FileManager.default.contentsOfDirectory(at: root, includingPropertiesForKeys: nil)) ?? [] where !keep.contains(file.lastPathComponent) {
            try? FileManager.default.removeItem(at: file)
        }
    }

    static func jpeg(from data: Data, maxSide: Int = maxImageSide) -> Data? {
        // Картинка разворачивается в память сразу уменьшенной, поэтому и 48 мегапикселей не страшны.
        guard let source = CGImageSourceCreateWithData(data as CFData, [kCGImageSourceShouldCache: false] as CFDictionary),
              let image = thumbnail(source, maxSide: maxSide) else { return nil }
        let result = NSMutableData()
        guard let target = CGImageDestinationCreateWithData(result, UTType.jpeg.identifier as CFString, 1, nil) else { return nil }
        CGImageDestinationAddImage(target, image, [kCGImageDestinationLossyCompressionQuality: 0.82] as CFDictionary)
        return CGImageDestinationFinalize(target) ? result as Data : nil
    }

    static func thumbnail(_ source: CGImageSource, maxSide: Int) -> CGImage? {
        CGImageSourceCreateThumbnailAtIndex(source, 0, [
            kCGImageSourceCreateThumbnailFromImageAlways: true,
            kCGImageSourceCreateThumbnailWithTransform: true,
            kCGImageSourceShouldCacheImmediately: true,
            kCGImageSourceThumbnailMaxPixelSize: maxSide,
        ] as CFDictionary)
    }

    private static func store(_ data: Data, name: String, mimeType: String, id: String = UUID().uuidString) throws -> Attachment {
        guard data.count <= maxBytes else { throw Failure.tooLarge }
        let attachment = Attachment(id: id, name: name, mimeType: mimeType, size: data.count)
        try prepare(root)
        try data.write(to: attachment.file, options: [.atomic, .completeFileProtection])
        return attachment
    }

    /// Папка вне резервной копии: в ней чужие фото и черновики записей.
    static func prepare(_ folder: URL) throws {
        guard !FileManager.default.fileExists(atPath: folder.path) else { return }
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        var values = URLResourceValues()
        values.isExcludedFromBackup = true
        var folder = folder
        try folder.setResourceValues(values)
    }
}

/// Тело запроса с одним файлом, поле `file`.
nonisolated struct Multipart: Sendable {
    let name: String
    let type: String
    let file: URL
    let boundary = "bb-" + UUID().uuidString

    var contentType: String { "multipart/form-data; boundary=\(boundary)" }

    @concurrent func data() async throws -> Data { try body() }

    func body() throws -> Data {
        // Кавычки и переводы строк в имени сломали бы заголовок части.
        let name = String(name.map { $0 == "\"" || $0 == "\\" || $0.isNewline ? "_" : $0 })
        var body = Data("--\(boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"\(name)\"\r\nContent-Type: \(type)\r\n\r\n".utf8)
        body.append(try Data(contentsOf: file))
        body.append(Data("\r\n--\(boundary)--\r\n".utf8))
        return body
    }
}

/// Файл, который лежит на стороне bb и показывается в ленте.
nonisolated struct RemoteFile: Hashable, Identifiable, Sendable {
    enum Place: Hashable, Sendable {
        case project(String)
        /// Полный путь на машине агента.
        case thread(String)
        /// Путь внутри хранилища треда.
        case storage(String)
        /// Путь внутри рабочей папки, по id окружения.
        case workspace(String)
        /// Картинка из вопроса плагина «Решения», `path` — её id.
        case question
        case web(URL)
    }

    let place: Place
    let path: String
    let name: String
    var size: Int?
    /// Когда о файле написали. По тому же пути агент мог положить новый, поэтому копия старше сообщения не годится.
    private(set) var date: Date?

    var id: String { "\(place) \(path)" }
    var isImage: Bool { UTType(filenameExtension: (name as NSString).pathExtension)?.conforms(to: .image) ?? false }

    init(place: Place, path: String, name: String? = nil, size: Int? = nil) {
        self.place = place
        self.path = path
        self.name = name ?? path.split(separator: "/").last.map(String.init) ?? path
        self.size = size
    }

    /// Вложения проекта лежат под своими именами и не меняются.
    func mentioned(at date: Date?) -> RemoteFile {
        if case .project = place { return self }
        var file = self
        file.date = date
        return file
    }
}
