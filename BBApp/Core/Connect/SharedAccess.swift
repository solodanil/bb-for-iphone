import Foundation

/// Вход в bb для расширений: виджетов и уведомлений. Приложение кладёт копию ключа в общую группу Keychain,
/// расширение открывает по ней свою сессию.
nonisolated struct SharedAccess: Sendable {
    // Имя осталось от виджетов: под ним ключ уже лежит на телефонах.
    private let store = KeychainStore(service: "SoloSystems.BBApp.widgets", group: Bundle.main.object(forInfoDictionaryKey: "BBKeychainGroup") as? String)

    func load() -> StoredAccess? { store.load() }

    /// Возвращает `true`, если вход сменился и виджетам пора обновиться.
    func share(_ device: DeviceCredential?) -> Bool {
        let old = store.load()
        guard old?.device != device else { return false }
        if let device { try? store.save(StoredAccess(device: device)) } else { store.clear() }
        return true
    }

    /// Только поверх того же ключа: иначе поздний ответ вернул бы вход, из которого уже вышли.
    func remember(_ session: ServerSession, for device: DeviceCredential) {
        guard store.load()?.device == device else { return }
        store.update(StoredAccess(device: device, session: session))
    }
}

/// Имена видов виджетов: по ним приложение и расширение уведомлений просят iOS их перечитать.
nonisolated enum WidgetKind {
    static let limits = "bb.limits", waiting = "bb.waiting"
}

/// Запросы к bb без открытого приложения. Само приложение ходит через `BBAPI`.
nonisolated struct SharedClient: Sendable {
    enum Failure: Error, Hashable {
        case signedOut, network, invalidResponse
        case http(status: Int, code: String?)
    }

    var access = SharedAccess()
    var timeout: TimeInterval = 20

    /// `asOwner`: запрос с адресом сервера в Origin, как со страницы самого bb.
    func request(_ method: String, _ path: String, _ body: JSONValue? = nil, query: [String: String] = [:], headers: [String: String] = [:], asOwner: Bool = false) async throws -> JSONValue {
        guard let stored = access.load() else { throw Failure.signedOut }
        let device = stored.device
        var url = device.server.appending(path: "api/v1/\(path)")
        if !query.isEmpty { url.append(queryItems: query.sorted { $0.key < $1.key }.map { URLQueryItem(name: $0.key, value: $0.value) }) }
        var request = URLRequest(url: url, timeoutInterval: timeout)
        request.httpMethod = method
        request.setValue("application/json", forHTTPHeaderField: "Accept")
        if let body {
            request.setValue("application/json", forHTTPHeaderField: "Content-Type")
            request.httpBody = try body.data()
        }
        for (name, value) in headers { request.setValue(value, forHTTPHeaderField: name) }
        if asOwner { request.setValue(ServerAddress.header(device.server), forHTTPHeaderField: "Origin") }

        if let session = stored.session, session.expiresAt.timeIntervalSinceNow > 60, let result = try await send(request, session) { return result }
        let session: ServerSession
        do { session = try await SessionOpener.shared.open(device, access, after: stored.session) } catch ConnectError.revoked { throw Failure.signedOut } catch { throw Failure.network }
        guard let result = try await send(request, session) else { throw Failure.signedOut }
        return result
    }

    /// `nil`, если шлюз не принял сессию.
    private func send(_ request: URLRequest, _ session: ServerSession) async throws -> JSONValue? {
        var request = request
        request.setValue(session.header, forHTTPHeaderField: "Cookie")
        let data: Data, response: URLResponse
        do { (data, response) = try await URLSession.bbConnect.data(for: request) } catch { throw Failure.network }
        guard let http = response as? HTTPURLResponse else { throw Failure.invalidResponse }
        // Без сессии шлюз отвечает страницей входа, а не ошибкой JSON.
        let isHTML = http.value(forHTTPHeaderField: "Content-Type")?.lowercased().hasPrefix("text/html") ?? false
        if [401, 403].contains(http.statusCode) || http.statusCode < 400 && isHTML { return nil }
        let json = try? JSONValue(data: data)
        guard (200..<300).contains(http.statusCode) else { throw Failure.http(status: http.statusCode, code: json?["code"]?.string) }
        guard let json else { throw Failure.invalidResponse }
        return json
    }
}

/// Уведомление спрашивает у bb сразу о вопросе и об иконке. Сессию на всех открываем одну: новая может отменить прежнюю.
private actor SessionOpener {
    static let shared = SessionOpener()
    private var opening: [DeviceCredential: Task<ServerSession, Error>] = [:]

    /// `old`: сессия, которую шлюз уже не принял.
    func open(_ device: DeviceCredential, _ access: SharedAccess, after old: ServerSession?) async throws -> ServerSession {
        if let task = opening[device] { return try await task.value }
        if let saved = access.load(), saved.device == device, let session = saved.session, session != old, session.expiresAt.timeIntervalSinceNow > 60 { return session }
        let task = Task { try await ConnectClient().openSession(device) }
        opening[device] = task
        defer { opening[device] = nil }
        let session = try await task.value
        access.remember(session, for: device)
        return session
    }
}
