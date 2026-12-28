import AppIntents
import WidgetKit

struct WidgetChoice: AppEntity {
    static let typeDisplayRepresentation: TypeDisplayRepresentation = "Выбрать"
    static let defaultQuery = WidgetChoiceQuery()

    var id: String
    var name: String

    var displayRepresentation: DisplayRepresentation { DisplayRepresentation(title: "\(name)") }
}

struct WidgetChoiceQuery: EntityQuery {
    func entities(for identifiers: [String]) async throws -> [WidgetChoice] {
        let known = (try? await WidgetClient().list()) ?? []
        // Без сети и после удаления выбор остаётся: виджет сам скажет, что с ним.
        return identifiers.map { id in WidgetChoice(id: id, name: known.first { $0.id == id }?.name ?? WidgetCache.load(id)?.name ?? "Без названия") }
    }

    func suggestedEntities() async throws -> [WidgetChoice] { try await WidgetClient().list().map { WidgetChoice(id: $0.id, name: $0.name) } }
    func defaultResult() async -> WidgetChoice? { try? await suggestedEntities().first }
}

struct ChooseWidgetIntent: WidgetConfigurationIntent {
    static let title: LocalizedStringResource = "Какой виджет показать"

    @Parameter(title: "Показывать") var widget: WidgetChoice?
}

/// Нажатие на кружок в строке виджета.
struct MarkIntent: AppIntent {
    static let title: LocalizedStringResource = "Отметить в виджете"
    static let isDiscoverable = false

    @Parameter(title: "Виджет") var widget: String
    @Parameter(title: "Действие") var action: String
    @Parameter(title: "Данные") var args: String

    init() {}

    init(widget: String, _ mark: WidgetFace.Check) {
        self.widget = widget
        action = mark.action
        args = (try? mark.args.data()).map { String(decoding: $0, as: UTF8.self) } ?? "{}"
    }

    func perform() async throws -> some IntentResult {
        // Не дошло, значит, отметка останется прежней: после действия iOS перечитывает виджет.
        if let json = try? await WidgetClient().act(widget, action, JSONValue(data: Data(args.utf8))) { WidgetCache.save(json, widget) }
        return .result()
    }
}
