import Foundation

/// Ключ телефона и адрес bb. Живёт в Keychain до выхода или отзыва.
nonisolated struct DeviceCredential: Codable, Hashable, Sendable {
    var credential: String
    var machineId: String
    var server: URL
    var apex: URL
}

/// Короткая сессия: cookie, с которой шлюз пускает к серверу.
nonisolated struct ServerSession: Codable, Hashable, Sendable {
    var name: String
    var value: String
    var domain: String
    var expiresAt: Date

    var header: String { "\(name)=\(value)" }

    func matches(host: String) -> Bool {
        let bare = (domain.hasPrefix(".") ? String(domain.dropFirst()) : domain).lowercased()
        let host = host.lowercased()
        return !bare.isEmpty && (host == bare || host.hasSuffix("." + bare))
    }
}

nonisolated enum ConnectError: Error, Hashable, Sendable {
    /// Код неверный, использован или устарел.
    case codeRejected
    case machineLimit
    /// Ключ больше не действует: телефон отключили.
    case revoked
    case network
    case invalidResponse
}

nonisolated struct ConnectClient: Sendable {
    var urlSession: URLSession = .bbConnect

    func redeem(_ request: PairingRequest, deviceName: String) async throws -> DeviceCredential {
        let body: JSONValue = ["code": .string(request.code), "deviceName": .string(deviceName), "kind": "mobile"]
        var call = URLRequest(url: request.apex.appending(path: "api/connect/redeem-machine"))
        call.httpMethod = "POST"
        call.setValue("application/json", forHTTPHeaderField: "Content-Type")
        call.httpBody = try body.data()
        let (json, status) = try await send(call)

        guard status == 200 else {
            if status >= 500 { throw ConnectError.network }
            throw json?["error"]?.string == "machine-limit" ? ConnectError.machineLimit : ConnectError.codeRejected
        }
        guard let credential = json?["credential"]?.string, !credential.isEmpty,
              let machineId = json?["machineId"]?.string,
              let server = json?["serverUrl"]?.string.flatMap(ServerAddress.origin) ?? request.server
        else { throw ConnectError.invalidResponse }
        // Адрес от сервера входа обязан быть внутри его же домена, иначе ключ уйдёт на чужой хост.
        guard ServerAddress.handle(server: server, apex: request.apex) != nil else { throw ConnectError.invalidResponse }
        return DeviceCredential(credential: credential, machineId: machineId, server: server, apex: request.apex)
    }

    func openSession(_ device: DeviceCredential) async throws -> ServerSession {
        var call = URLRequest(url: device.server.appending(path: "api/connect/desktop-session"))
        call.httpMethod = "POST"
        call.setValue(device.credential, forHTTPHeaderField: "x-bb-connect-machine")
        let (json, status) = try await send(call)

        if status == 401 || status == 403 { throw ConnectError.revoked }
        guard status == 200 else { throw ConnectError.network }
        guard let cookie = json?["cookie"], let name = cookie["name"]?.string, let value = cookie["value"]?.string,
              let domain = cookie["domain"]?.string, let expiresAt = cookie["expiresAt"]?.date
        else { throw ConnectError.invalidResponse }
        let session = ServerSession(name: name, value: value, domain: domain, expiresAt: expiresAt)
        guard session.matches(host: device.server.host() ?? "") else { throw ConnectError.invalidResponse }
        return session
    }

    private func send(_ request: URLRequest) async throws -> (JSONValue?, Int) {
        do {
            let (data, response) = try await urlSession.data(for: request)
            guard let http = response as? HTTPURLResponse else { throw ConnectError.invalidResponse }
            return (try? JSONValue(data: data), http.statusCode)
        } catch is CancellationError {
            throw CancellationError()
        } catch let error as ConnectError {
            throw error
        } catch {
            if (error as? URLError)?.code == .cancelled { throw CancellationError() }
            throw ConnectError.network
        }
    }
}

nonisolated extension URLSession {
    /// Cookie и кэш ведём сами: общие хранилища не должны ни подмешивать, ни сохранять сессию bb.
    static let bbConnect: URLSession = {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.httpShouldSetCookies = false
        configuration.httpCookieAcceptPolicy = .never
        configuration.httpCookieStorage = nil
        configuration.urlCache = nil
        configuration.timeoutIntervalForRequest = 20
        configuration.waitsForConnectivity = false
        return URLSession(configuration: configuration, delegate: RedirectGuard(), delegateQueue: nil)
    }()
}

/// Ключ и cookie стоят в заголовках вручную, поэтому переход на другой хост унёс бы их с собой.
private nonisolated final class RedirectGuard: NSObject, URLSessionTaskDelegate {
    // Вариант с completionHandler, а не async: на async-версии падает компилятор Swift 6.4.
    func urlSession(_ session: URLSession, task: URLSessionTask, willPerformHTTPRedirection response: HTTPURLResponse,
                    newRequest request: URLRequest, completionHandler: @escaping @Sendable (URLRequest?) -> Void) {
        let old = task.originalRequest?.url
        completionHandler(old?.host() == request.url?.host() && old?.scheme == request.url?.scheme ? request : nil)
    }
}
