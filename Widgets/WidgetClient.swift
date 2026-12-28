import Foundation

/// Запросы виджета к плагину «Виджеты».
nonisolated struct WidgetClient: Sendable {
    private let client = SharedClient()

    func list() async throws -> [WidgetInfo] { WidgetInfo.list(try await call("list", .null)) }
    func render(_ id: String) async throws -> JSONValue { try await call("render", ["id": .string(id)]) }
    func act(_ id: String, _ action: String, _ args: JSONValue) async throws -> JSONValue { try await call("act", ["id": .string(id), "action": .string(action), "args": args]) }

    private func call(_ method: String, _ input: JSONValue) async throws -> JSONValue {
        let json = try await client.request("POST", "plugins/widgets/rpc/\(method)", input)
        guard json["ok"]?.bool == true, let result = json["result"] else { throw SharedClient.Failure.invalidResponse }
        return result
    }
}
