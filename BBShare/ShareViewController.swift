import ImageIO
import UIKit
import UniformTypeIdentifiers

/// Пункт bb в меню «Поделиться»: забирает присланное в общую папку и сразу открывает приложение на новом треде.
/// Своего экрана нет, только ожидание: снимок может долго ехать из iCloud.
final class ShareViewController: UIViewController {
    private var work: Task<Void, Never>?

    override func viewDidLoad() {
        super.viewDidLoad()
        view.backgroundColor = .systemBackground
        let spinner = UIActivityIndicatorView(style: .medium)
        spinner.startAnimating()
        spinner.accessibilityLabel = "Передаю в bb"
        spinner.translatesAutoresizingMaskIntoConstraints = false
        view.addSubview(spinner)
        NSLayoutConstraint.activate([
            spinner.centerXAnchor.constraint(equalTo: view.centerXAnchor),
            spinner.centerYAnchor.constraint(equalTo: view.centerYAnchor),
        ])
    }

    override func viewDidAppear(_ animated: Bool) {
        super.viewDidAppear(animated)
        guard work == nil else { return }
        work = Task { await run() }
    }

    private func run() async {
        let items = (extensionContext?.inputItems ?? []).compactMap { $0 as? NSExtensionItem }
        let found = await SharedContent.read(items)
        do {
            try SharedInbox().put(found.text, files: found.files)
        } catch {
            return finish(saying: "Не удалось передать в bb", "Попробуй ещё раз или прикрепи файл в самом приложении.")
        }
        let isOpened = await openApp()
        if found.failed > 0 {
            finish(saying: "Передано не всё", "Не удалось прочитать файлы: \(found.failed). Остальное ждёт в новом треде bb.")
        } else if isOpened {
            extensionContext?.completeRequest(returningItems: nil)
        } else {
            finish(saying: "Сохранено в новый тред", "Открой bb, чтобы дописать и отправить.")
        }
    }

    private func finish(saying title: String, _ message: String) {
        let alert = UIAlertController(title: title, message: message, preferredStyle: .alert)
        alert.addAction(UIAlertAction(title: "Понятно", style: .default) { [weak self] _ in self?.extensionContext?.completeRequest(returningItems: nil) })
        present(alert, animated: true)
    }

    /// Открытого способа запустить приложение из этого меню у Apple нет: `extensionContext.open` здесь не работает.
    /// Поэтому ищем приложение среди тех, кому передаются события. Не вышло — посылка дождётся в общей папке.
    private func openApp() async -> Bool {
        guard let link = (Bundle.main.object(forInfoDictionaryKey: "BBAppLink") as? String).flatMap(URL.init(string:)) else { return false }
        var responder: UIResponder? = self
        while let current = responder {
            if let application = current as? UIApplication { return await application.open(link, options: [:]) }
            responder = current.next
        }
        return false
    }
}

/// То, чем поделились: текст со ссылками и файлы во временной папке.
@MainActor private struct SharedContent {
    var text = ""
    var files: [URL] = []
    var failed = 0

    static func read(_ items: [NSExtensionItem]) async -> SharedContent {
        var result = SharedContent()
        var texts: [String] = [], links: [URL] = []
        for provider in items.flatMap({ $0.attachments ?? [] }) {
            if let type = PastedFile.type(of: provider) {
                if let file = await file(provider, type: type) { result.files.append(file) } else { result.failed += 1 }
            } else if provider.hasItemConformingToTypeIdentifier(UTType.fileURL.identifier) {
                // Текстовый файл: по типам он не отличается от просто текста.
                if let file = await localFile(provider) { result.files.append(file) } else { result.failed += 1 }
            } else if provider.canLoadObject(ofClass: URL.self) {
                if let link = await object(provider, URL.self) { links.append(link) } else { result.failed += 1 }
            } else if provider.canLoadObject(ofClass: String.self) {
                if let text = await object(provider, String.self) { texts.append(text) } else { result.failed += 1 }
            } else {
                result.failed += 1
            }
        }
        let note = items.compactMap { $0.attributedContentText?.string }.joined(separator: "\n")
        result.text = SharedInbox.text(note: note, texts: texts, links: links)
        return result
    }

    private static func file(_ provider: NSItemProvider, type: String) async -> URL? {
        let name = PastedFile.name(provider.suggestedName, type: type)
        let file = try? await PastedFile.copy(provider, type: type, name: name)
        guard UTType(type)?.conforms(to: .image) == true, type != UTType.svg.identifier else { return file }
        if let file, let source = CGImageSourceCreateWithURL(file as CFURL, nil), CGImageSourceGetType(source) != nil { return file }
        // Снимок экрана из редактора iOS приходит картинкой в памяти: на диске вместо неё лежит архив.
        guard let image = await picture(provider, type: type), let data = image.jpegData(compressionQuality: 0.95) else { return nil }
        return save(data, as: (name as NSString).deletingPathExtension + ".jpg")
    }

    private static func picture(_ provider: NSItemProvider, type: String) async -> UIImage? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: type, options: nil) { item, _ in
                let image = (item as? UIImage) ?? (item as? Data).flatMap(UIImage.init(data:)) ?? (item as? URL).flatMap { UIImage(contentsOfFile: $0.path) }
                continuation.resume(returning: image)
            }
        }
    }

    private static func localFile(_ provider: NSItemProvider) async -> URL? {
        await withCheckedContinuation { continuation in
            provider.loadItem(forTypeIdentifier: UTType.fileURL.identifier, options: nil) { item, _ in
                let url = (item as? URL) ?? (item as? Data).flatMap { URL(dataRepresentation: $0, relativeTo: nil) }
                // Доступ к файлу есть, пока не вернётся обработчик.
                continuation.resume(returning: url.flatMap { url in
                    let isScoped = url.startAccessingSecurityScopedResource()
                    defer { if isScoped { url.stopAccessingSecurityScopedResource() } }
                    return folder().flatMap { folder in
                        let target = folder.appending(path: url.lastPathComponent)
                        return (try? FileManager.default.copyItem(at: url, to: target)).map { target }
                    }
                })
            }
        }
    }

    private static func object<Value: _ObjectiveCBridgeable & Sendable>(_ provider: NSItemProvider, _ type: Value.Type) async -> Value?
    where Value._ObjectiveCType: NSItemProviderReading {
        await withCheckedContinuation { continuation in
            _ = provider.loadObject(ofClass: type) { value, _ in continuation.resume(returning: value) }
        }
    }

    private static func save(_ data: Data, as name: String) -> URL? {
        folder().flatMap { folder in
            let target = folder.appending(path: name)
            return (try? data.write(to: target)).map { target }
        }
    }

    nonisolated private static func folder() -> URL? {
        let folder = URL.temporaryDirectory.appending(path: "share-" + UUID().uuidString, directoryHint: .isDirectory)
        return (try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)).map { folder }
    }
}
