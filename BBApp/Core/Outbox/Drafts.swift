import Observation
import UIKit

/// Вложение уже видно в поле, но его файл ещё готовится: снимок может долго ехать из iCloud.
struct PendingFile: Identifiable {
    /// Станет id вложения, поэтому плитка в поле остаётся той же самой.
    var id = UUID().uuidString
    var name = "Фото"
    var isImage = true
    var preview: UIImage?
    let prepare: (_ id: String) async throws -> Attachment
}

/// Неотправленное в полях ввода: текст и вложения. Ключ — тред или «новый тред».
/// Пока прежнее не прочитано с диска, туда ничего не пишем: пустые черновики затёрли бы сохранённые.
@Observable
final class Drafts {
    nonisolated struct Saved: Hashable, Sendable {
        var texts: [String: String] = [:]
        var files: [String: [Attachment]] = [:]
    }

    private(set) var files: [String: [Attachment]] = [:]
    private(set) var pending: [String: [PendingFile]] = [:]
    /// Растёт, когда текст поменяло не само поле ввода: открытый экран его перечитывает.
    private(set) var revision = 0
    @ObservationIgnored private var texts: [String: String] = [:]
    @ObservationIgnored private var isRestored = false
    @ObservationIgnored private var pause: Task<Void, Never>?
    @ObservationIgnored private let save: (Saved) async -> Void
    @ObservationIgnored private let report: (String) -> Void

    init(save: @escaping (Saved) async -> Void, report: @escaping (String) -> Void) {
        self.save = save
        self.report = report
    }

    // MARK: Текст

    func text(for key: String) -> String { texts[key] ?? "" }

    func set(_ text: String, for key: String) {
        guard text != self.text(for: key) else { return }
        texts[key] = text.isEmpty ? nil : text
        guard pause == nil else { return }
        pause = Task { [weak self] in
            guard (try? await Task.sleep(for: .seconds(1))) != nil else { return }
            self?.store()
        }
    }

    /// Дописывает к набранному то, что пришло мимо поля: ответ из уведомления или диктовку в закрытом чате.
    func add(_ text: String, separator: String, to key: String) {
        set(Self.joined(self.text(for: key), text, separator), for: key)
        revision += 1
    }

    static func joined(_ typed: String, _ text: String, _ separator: String) -> String {
        [typed.trimmingCharacters(in: .whitespacesAndNewlines), text].filter { !$0.isEmpty }.joined(separator: separator)
    }

    // MARK: Вложения

    func hasFiles(in key: String) -> Bool { files[key]?.isEmpty == false || isPreparing(key) }
    /// Без последнего файла сообщение не уходит.
    func isPreparing(_ key: String) -> Bool { pending[key]?.isEmpty == false }

    /// Файлы видны в поле сразу, а готовятся по очереди.
    func attach(_ added: [PendingFile], to key: String) {
        pending[key, default: []] += added
        Task {
            for file in added {
                do {
                    let attachment = try await file.prepare(file.id)
                    // Пока файл готовился, его могли убрать.
                    guard drop(file.id, from: key) else {
                        AttachmentFiles.remove([attachment])
                        continue
                    }
                    files[key, default: []].append(attachment)
                    store()
                } catch {
                    guard drop(file.id, from: key) else { continue }
                    report(error as? AttachmentFiles.Failure == .tooLarge ? "Файл больше 35 МБ, bb такой не примет"
                        : file.isImage ? "Не удалось загрузить фото" : "Не удалось прочитать файл")
                }
            }
        }
    }

    /// Убирает заготовку. Возвращает `false`, если её уже нет.
    @discardableResult func drop(_ id: String, from key: String) -> Bool {
        guard let index = pending[key]?.firstIndex(where: { $0.id == id }) else { return false }
        pending[key]?.remove(at: index)
        return true
    }

    func detach(_ attachment: Attachment, from key: String) {
        files[key]?.removeAll { $0.id == attachment.id }
        AttachmentFiles.remove([attachment])
        store()
    }

    func uploaded(_ id: String, _ value: JSONValue, in key: String) {
        guard let index = files[key]?.firstIndex(where: { $0.id == id }) else { return }
        files[key]?[index].uploaded = value
    }

    // MARK: Отправка

    /// Очищает поле от того, что ушло. Дописанное и прикреплённое за это время остаётся.
    func sent(_ text: String, _ sent: [Attachment], from key: String) {
        set(Self.rest(of: self.text(for: key), without: text), for: key)
        revision += 1
        forget(sent, in: key)
    }

    /// Вложения ушли в очередь отправки, и файлы теперь её.
    func forget(_ sent: [Attachment], in key: String) {
        let ids = Set(sent.map(\.id))
        files[key]?.removeAll { ids.contains($0.id) }
        store()
    }

    static func rest(of field: String, without sent: String) -> String {
        let typed = field.trimmingCharacters(in: .whitespacesAndNewlines)
        guard typed.hasPrefix(sent) else { return field }
        return typed.dropFirst(sent.count).trimmingCharacters(in: .whitespacesAndNewlines)
    }

    // MARK: Диск

    /// Набранное до чтения с диска встаёт после сохранённого.
    func restore(_ saved: Saved) {
        guard !isRestored else { return }
        isRestored = true
        for (key, text) in saved.texts where text != self.text(for: key) { texts[key] = Self.joined(text, self.text(for: key), "\n") }
        files.merge(saved.files) { $1 + $0 }
        revision += 1
        store()
    }

    /// Ждать записи нужно, только если после неё забывают исходник.
    @discardableResult
    func store() -> Task<Void, Never> {
        pause?.cancel()
        pause = nil
        guard isRestored else { return Task {} }
        let saved = Saved(texts: texts, files: files)
        return Task { await save(saved) }
    }

    func clear() {
        pause?.cancel()
        pause = nil
        AttachmentFiles.remove(files.values.flatMap(\.self))
        files = [:]
        pending = [:]
        texts = [:]
        isRestored = false
    }
}
