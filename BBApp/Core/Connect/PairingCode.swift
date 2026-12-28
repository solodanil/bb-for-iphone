import Foundation

/// Данные для сопряжения из QR-кода, ссылки или ручного ввода.
nonisolated struct PairingRequest: Hashable, Sendable {
    var code: String
    /// Адрес bb, например https://name.getbb.app. Пустой, если в QR был только код.
    var server: URL?
    var apex: URL
    var expiresAt: Date?

    static let defaultApex = URL(string: "https://getbb.app")!

    init(code: String, server: URL?, apex: URL = PairingRequest.defaultApex, expiresAt: Date? = nil) {
        self.code = code
        self.server = server
        self.apex = apex
        self.expiresAt = expiresAt
    }

    /// Понимает три вида QR: JSON, ссылку с параметрами и просто код.
    init?(scanned raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        var fields: [String: String] = [:]
        if text.hasPrefix("{"), let object = try? JSONValue(data: Data(text.utf8)) {
            fields["code"] = object["code"]?.string
            fields["server"] = object["serverUrl"]?.string
            fields["apex"] = object["apex"]?.string
            fields["expiresAt"] = object["expiresAt"]?.string ?? object["expiresAt"]?.int.map(String.init)
        } else if text.contains("?"), let items = URLComponents(string: text)?.queryItems {
            for item in items { fields[item.name] = item.value }
            fields["server"] = fields["serverUrl"] ?? fields["server"]
            fields["apex"] = fields["apex"] ?? fields["apexUrl"]
        } else {
            fields["code"] = text
        }
        guard let code = fields["code"].flatMap(Self.normalizedCode) else { return nil }
        self.code = code

        if let value = fields["apex"] {
            guard let url = ServerAddress.origin(value) else { return nil }
            apex = url
        } else {
            apex = Self.defaultApex
        }
        if let value = fields["server"] {
            guard let url = ServerAddress.parse(value, apex: apex) else { return nil }
            server = url
        }
        expiresAt = fields["expiresAt"].flatMap(Self.date)
    }

    static func normalizedCode(_ raw: String) -> String? {
        let code = raw.trimmingCharacters(in: .whitespacesAndNewlines).uppercased()
        return code.wholeMatch(of: /[A-Z0-9][A-Z0-9-]{3,63}/) == nil ? nil : code
    }

    private static func date(_ raw: String) -> Date? {
        if let milliseconds = Double(raw) { return Date(timeIntervalSince1970: milliseconds / 1000) }
        return (try? Date(raw, strategy: .iso8601))
            ?? (try? Date(raw, strategy: Date.ISO8601FormatStyle(includingFractionalSeconds: true)))
    }
}

nonisolated enum ServerAddress {
    /// «name» превращается в https://name.getbb.app, полный адрес остаётся как есть.
    static func parse(_ raw: String, apex: URL = PairingRequest.defaultApex) -> URL? {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines).lowercased()
        guard !text.isEmpty else { return nil }
        if text.contains("://") { return origin(text) }
        if text.wholeMatch(of: /[a-z0-9]([a-z0-9-]*[a-z0-9])?/) != nil {
            guard let host = apex.host() else { return nil }
            let port = apex.port.map { ":\($0)" } ?? ""
            return origin("\(apex.scheme ?? "https")://\(text).\(host)\(port)")
        }
        return origin("https://" + text)
    }

    /// Адрес сервера для заголовка Origin.
    static func header(_ server: URL) -> String {
        "\(server.scheme ?? "https")://\(server.host() ?? "")" + (server.port.map { ":\($0)" } ?? "")
    }

    /// Только схема, хост и порт. Ключ устройства нельзя слать открытым текстом, поэтому http
    /// допускаем лишь для локального шлюза в отладочной сборке.
    static func origin(_ raw: String) -> URL? {
        guard let parts = URLComponents(string: raw.trimmingCharacters(in: .whitespacesAndNewlines)),
              let scheme = parts.scheme?.lowercased(), let host = parts.host?.lowercased(), !host.isEmpty,
              parts.user == nil, parts.password == nil else { return nil }
        guard scheme == "https" || (scheme == "http" && allowsPlainHTTP(host)) else { return nil }
        var result = URLComponents()
        result.scheme = scheme
        result.host = host
        result.port = parts.port
        return result.url
    }

    /// Имя пользователя bb: первая метка хоста, если остальное совпадает с apex.
    static func handle(server: URL, apex: URL) -> String? {
        guard let host = server.host(), let apexHost = apex.host(), server.scheme == apex.scheme,
              server.port == apex.port, let dot = host.firstIndex(of: "."),
              host[host.index(after: dot)...] == apexHost, dot != host.startIndex else { return nil }
        return String(host[..<dot])
    }

    private static func allowsPlainHTTP(_ host: String) -> Bool {
        #if DEBUG
        host == "localhost" || host == "127.0.0.1" || host.hasSuffix(".localhost")
        #else
        false
        #endif
    }
}
