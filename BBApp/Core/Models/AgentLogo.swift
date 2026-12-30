import Foundation

/// Логотип агента с сервера. Нужен тем, чьего логотипа нет в приложении: их добавляют плагины bb.
nonisolated struct AgentLogo: Hashable, Sendable {
    let id: String
    let data: Data
    /// Цвет одноцветного логотипа в светлой и тёмной теме.
    let light: UInt32?
    let dark: UInt32?

    /// `agent` — запись из `system/providers`.
    init?(agent: JSONValue, data: Data) {
        guard let id = agent["id"]?.string else { return nil }
        self.id = id
        self.data = data
        let tint = agent["strings"]?["iconTint"]
        light = Self.color(tint?["light"]?.string)
        dark = Self.color(tint?["dark"]?.string)
    }

    init?(_ json: JSONValue) {
        guard let id = json["id"]?.string, let data = json["data"]?.string.flatMap({ Data(base64Encoded: $0) }) else { return nil }
        self.id = id
        self.data = data
        light = json["light"]?.int.flatMap(UInt32.init(exactly:))
        dark = json["dark"]?.int.flatMap(UInt32.init(exactly:))
    }

    var json: JSONValue {
        var fields: [String: JSONValue] = ["id": .string(id), "data": .string(data.base64EncodedString())]
        fields["light"] = light.map { .int(Int($0)) }
        fields["dark"] = dark.map { .int(Int($0)) }
        return .object(fields)
    }

    /// `#D97757`.
    static func color(_ text: String?) -> UInt32? {
        guard let text, text.count == 7, text.first == "#" else { return nil }
        return UInt32(text.dropFirst(), radix: 16)
    }
}
