import AppIntents
import SwiftUI
import WidgetKit

@main
struct BBWidgetBundle: WidgetBundle {
    var body: some Widget {
        BBWidget()
        WaitingWidget()
        LimitsWidget()
    }
}

/// Один вид виджета на все виджеты bb: какой показать, выбирают в «Изменить виджет».
struct BBWidget: Widget {
    var body: some WidgetConfiguration {
        AppIntentConfiguration(kind: "bb", intent: ChooseWidgetIntent.self, provider: WidgetProvider()) { WidgetFrameView(frame: $0) }
            .configurationDisplayName("Виджет bb")
            .description("Показывает любой виджет, который вы сделали в bb.")
            .supportedFamilies([.systemSmall, .systemMedium, .systemLarge])
            // Отступы считает сама карточка, как в макете.
            .contentMarginsDisabled()
    }
}

struct WidgetFrame: TimelineEntry {
    enum Content {
        case face(WidgetFace, WidgetClock, id: String, isOld: Bool)
        case message(String)
    }

    var date: Date
    var content: Content
}

struct WidgetProvider: AppIntentTimelineProvider {
    private let client = WidgetClient()

    func placeholder(in context: Context) -> WidgetFrame { .sample }

    func snapshot(for intent: ChooseWidgetIntent, in context: Context) async -> WidgetFrame {
        // В галерее вместо ошибки показываем образец.
        guard case .success((let payload, let isCached)) = await load(intent), let face = payload.face(at: .now) else { return .sample }
        return WidgetFrame(date: .now, content: .face(face, WidgetClock(now: .now, timeZone: payload.timeZone), id: payload.id, isOld: payload.isOld(at: .now, isCached: isCached)))
    }

    func timeline(for intent: ChooseWidgetIntent, in context: Context) async -> Timeline<WidgetFrame> {
        let now = Date.now
        switch await load(intent) {
        case .success((let payload, let isCached)):
            let schedule = WidgetSchedule(payload, from: now)
            return Timeline(entries: schedule.frames.map {
                WidgetFrame(date: $0.date, content: .face($0.face, WidgetClock(now: $0.date, timeZone: payload.timeZone, countsMinutes: $0.countsMinutes), id: payload.id,
                                                         isOld: payload.isOld(at: $0.date, isCached: isCached)))
            }, policy: .after(schedule.next))
        case .failure(let trouble):
            return Timeline(entries: [WidgetFrame(date: now, content: .message(trouble.message))], policy: .after(now.addingTimeInterval(trouble.retry)))
        }
    }

    enum Trouble: Error {
        case signedOut, none, removed, offline, broken

        var message: String {
            switch self {
            case .signedOut: "Откройте bb и войдите"
            case .none: "Сделайте первый виджет в bb: «Ещё», «Виджеты»"
            case .removed: "Этот виджет удалён. Выберите другой"
            case .offline: "Нет связи с bb"
            case .broken: "bb ответил ошибкой"
            }
        }

        /// 502–504 отвечает не bb, а посредник, который до него не достучался.
        init(_ error: Error) {
            self = switch error as? SharedClient.Failure {
            case .http(let status, _) where !(502...504).contains(status): .broken
            case .invalidResponse: .broken
            default: .offline
            }
        }

        /// Вход, новый виджет и удаление приложение объявит само, а сеть вернётся без предупреждения.
        var retry: TimeInterval {
            switch self {
            case .offline, .broken: 15 * 60
            case .signedOut, .none, .removed: 6 * 3600
            }
        }
    }

    private func load(_ intent: ChooseWidgetIntent) async -> Result<(WidgetPayload, isCached: Bool), Trouble> {
        var id = intent.widget?.id
        do {
            if id == nil { id = WidgetCache.pinned }
            if id == nil {
                id = try await client.list().first?.id
                WidgetCache.pinned = id
            }
            guard let id else { return .failure(.none) }
            let json = try await client.render(id)
            guard let payload = WidgetPayload(json) else { throw SharedClient.Failure.invalidResponse }
            WidgetCache.save(json, id)
            return .success((payload, isCached: false))
        } catch SharedClient.Failure.signedOut {
            WidgetCache.clear()
            return .failure(.signedOut)
        } catch {
            guard let id else { return .failure(Trouble(error)) }
            if let list = try? await client.list(), !list.contains(where: { $0.id == id }) {
                WidgetCache.remove(id)
                return .failure(.removed)
            }
            // Сети нет: прошлый ответ держит состояния на часы вперёд.
            return WidgetCache.load(id).map { .success(($0, isCached: true)) } ?? .failure(Trouble(error))
        }
    }
}

/// Последний ответ каждого виджета, чтобы он жил и без сети.
enum WidgetCache {
    private static var folder: URL { URL.cachesDirectory.appending(path: "widgets") }
    private static func file(_ id: String) -> URL { folder.appending(path: id.filter { $0.isLetter || $0.isNumber || $0 == "-" } + ".json") }

    static func save(_ json: JSONValue, _ id: String) {
        try? FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        try? json.data().write(to: file(id), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
    }

    static func load(_ id: String) -> WidgetPayload? { (try? Data(contentsOf: file(id))).flatMap { try? JSONValue(data: $0) }.flatMap(WidgetPayload.init) }

    static func remove(_ id: String) {
        try? FileManager.default.removeItem(at: file(id))
        if pinned == id { pinned = nil }
    }

    static func clear() {
        try? FileManager.default.removeItem(at: folder)
        pinned = nil
    }

    /// Что показывать, пока виджет не выбрали. Держим одно и то же: новый виджет в списке не должен его подменить.
    static var pinned: String? {
        get { UserDefaults.standard.string(forKey: "pinned") }
        set { UserDefaults.standard.set(newValue, forKey: "pinned") }
    }
}

struct WidgetFrameView: View {
    @Environment(\.widgetFamily) private var family
    let frame: WidgetFrame

    var body: some View {
        Group {
            switch frame.content {
            case .face(let face, let clock, let id, let isOld):
                WidgetCard(face: face, size: size, clock: clock) { mark in
                    Button(intent: MarkIntent(widget: id, mark)) { WidgetMark(isDone: mark.isDone) }
                        .buttonStyle(.plain)
                        .accessibilityLabel(mark.isDone ? "Снять отметку" : "Отметить")
                }
                .opacity(isOld ? 0.5 : 1)
            case .message(let text):
                Text(text).font(.system(size: 15)).foregroundStyle(WidgetInk.secondary).minimumScaleFactor(0.8)
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading).padding(16)
            }
        }
        .containerBackground(WidgetInk.background, for: .widget)
    }

    private var size: WidgetSize {
        switch family {
        case .systemSmall: .small
        case .systemLarge: .large
        default: .medium
        }
    }
}

extension WidgetFrame {
    /// Образец для галереи виджетов и первой загрузки.
    static var sample: WidgetFrame {
        let now = Date.now
        let times = [6, 14, 24, 34].map { now.addingTimeInterval(Double($0) * 60) }
        let face = WidgetFace(title: "До центра", side: "12к", hero: .until(times[0], then: times[1], tone: .normal), rows: times.dropFirst().map(WidgetFace.Row.until))
        return WidgetFrame(date: now, content: .face(face, WidgetClock(now: now, timeZone: .current), id: "sample", isOld: false))
    }
}
