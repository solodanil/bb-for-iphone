import Foundation

/// Всё, что карточке нужно от сервера: код плагина и ответы на её вызовы.
final class CardService {
    enum Failure: LocalizedError {
        case unknownCall, noPlugin
        var errorDescription: String? { self == .noPlugin ? "В вашем bb нет плагина карточек" : "Приложение так пока не умеет" }
    }

    private let api: () throws -> BBAPI
    private var plugin: (value: CardPlugin, at: Date)?
    private var pluginLoading: Task<CardPlugin?, Error>?
    private var assets: [String: Task<Data, Error>] = [:]

    init(api: @escaping () throws -> BBAPI) { self.api = api }

    /// Плагин на сервере обновляют редко, поэтому адрес его кода перечитываем раз в десять минут.
    func cardPlugin() async throws -> CardPlugin {
        if let plugin, plugin.at.timeIntervalSinceNow > -600 { return plugin.value }
        let api = try api()
        let loading = pluginLoading ?? Task { try await api.cardPlugin() }
        pluginLoading = loading
        defer { pluginLoading = nil }
        do {
            guard let value = try await loading.value else { throw Failure.noPlugin }
            plugin = (value, .now)
            return value
        } catch {
            // Без сети сойдёт и прежний: его код уже на диске.
            if let plugin, !(error is Failure) { return plugin.value }
            throw error
        }
    }

    /// Несколько карточек просят один и тот же файл разом, качаем его один раз.
    func asset(_ path: String) async throws -> Data {
        if let known = await CardAssets.known(path) { return known }
        if let loading = assets[path] { return try await loading.value }
        let api = try api()
        let loading = Task {
            let data = try await api.asset(path)
            await CardAssets.save(data, for: path)
            return data
        }
        assets[path] = loading
        defer { assets[path] = nil }
        do { return try await loading.value } catch {
            plugin = nil
            throw error
        }
    }

    /// Ответ сервера текстом: страница разберёт его сама.
    func answer(_ type: String, _ body: [String: Any]) async throws -> String {
        let api = try api()
        let thread = body["threadId"] as? String ?? ""
        let data = switch type {
        case "rpc": try await api.cardRPC(body["plugin"] as? String ?? "", body["method"] as? String ?? "", input: body["input"] as? String ?? "null")
        case "thread": try await api.threadData(thread)
        case "storage": try await api.storageData(thread)
        case "outline": try await api.outlineData(thread)
        default: throw Failure.unknownCall
        }
        return await Self.string(data)
    }

    @concurrent private nonisolated static func string(_ data: Data) async -> String { String(decoding: data, as: UTF8.self) }

    /// Карточка обычным текстом, если нарисовать её не вышло.
    func markdown(_ text: String, thread: String) async -> String? {
        let input: JSONValue = ["threadId": .string(thread), "text": .string(text)]
        guard let api = try? api(), let body = try? input.data(),
              let data = try? await api.cardRPC(CardPlugin.id, "render_markdown", input: String(decoding: body, as: UTF8.self)) else { return nil }
        return (try? JSONValue(data: data))?["result"]?["markdown"]?.string?.nonEmpty
    }

    func clear() {
        plugin = nil
        CardAssets.clear()
        CardHeights.clear()
    }
}

/// Какой высоты карточка сейчас. Пока страница грузится, она ниже, чем станет: держим прежнюю высоту, чтобы лента не дёргалась туда и обратно.
nonisolated struct CardHeight: Equatable, Sendable {
    /// Сколько ждать, что страница дорастёт до прежней высоты.
    static let patience = Duration.seconds(1)

    /// `nil`, пока страница ничего не нарисовала.
    private(set) var shown: CGFloat?
    private var expected: CGFloat?
    private var reported: CGFloat?

    /// Страница открывается заново, раньше она была такой высоты.
    mutating func load(expecting height: CGFloat?) { expected = height }

    /// Возвращает `true`, если высота временная и позже нужен `settle`.
    mutating func report(_ next: CGFloat) -> Bool {
        reported = next
        if let expected, next < expected {
            shown = expected
            return true
        }
        settle()
        return false
    }

    /// Страница дорисовалась или так и не доросла: верим тому, что она прислала последним.
    mutating func settle() {
        expected = nil
        if let reported { shown = reported }
    }
}

/// Высоты карточек с прошлого показа: лента сразу занимает своё место и не прыгает, пока они рисуются.
enum CardHeights {
    private static let name = "cards.heights", limit = 400
    private static var known = (UserDefaults.standard.dictionary(forKey: name) as? [String: Double]) ?? [:]
    private static var saving: Task<Void, Never>?

    static subscript(key: String) -> CGFloat? {
        get { known[key].map { CGFloat($0) } }
        set {
            if known.count >= limit, known[key] == nil { known.removeAll() }
            known[key] = newValue.map { Double($0) }
            guard saving == nil else { return }
            saving = Task {
                try? await Task.sleep(for: .seconds(2))
                UserDefaults.standard.set(known, forKey: name)
                saving = nil
            }
        }
    }

    static func clear() {
        known = [:]
        UserDefaults.standard.removeObject(forKey: name)
    }
}
