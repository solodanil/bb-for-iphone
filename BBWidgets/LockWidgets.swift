import SwiftUI
import WidgetKit

/// Лимиты Claude на экране блокировки.
struct LimitsWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.limits, provider: LimitsProvider()) { entry in
            LockLimitsView(face: entry.face)
                .containerBackground(.clear, for: .widget)
                .widgetURL(WidgetLink.usage.url)
        }
        .configurationDisplayName("Лимиты Claude")
        .description("Сколько потрачено за пять часов и за неделю.")
        .supportedFamilies([.accessoryCircular])
    }
}

/// Кто ждёт ответа.
struct WaitingWidget: Widget {
    var body: some WidgetConfiguration {
        StaticConfiguration(kind: WidgetKind.waiting, provider: WaitingProvider()) { entry in
            Group {
                switch entry.content {
                case .face(let face, let isOld): LockWaitingView(face: face, isOld: isOld).widgetURL(face.threadId.map { WidgetLink.thread($0).url })
                case .message(let text): Text(text).font(.system(size: 15, weight: .medium)).frame(maxWidth: .infinity, alignment: .leading)
                }
            }
            .containerBackground(.clear, for: .widget)
        }
        .configurationDisplayName("Ждут ответа")
        .description("Сколько тредов ждёт вас и какой спросил последним.")
        .supportedFamilies([.accessoryRectangular])
    }
}

struct LimitsEntry: TimelineEntry {
    var date: Date
    var face: LimitsFace
}

struct LimitsProvider: TimelineProvider {
    func placeholder(in context: Context) -> LimitsEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (LimitsEntry) -> Void) {
        if context.isPreview { return completion(.sample) }
        Task {
            let (limits, loadedAt) = await load()
            completion(LimitsEntry(date: .now, face: LimitsFace(limits, loadedAt: loadedAt, at: .now)))
        }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<LimitsEntry>) -> Void) {
        Task {
            let (limits, loadedAt) = await load()
            let now = Date.now
            let dates = LockSchedule.limits(from: now, loadedAt: loadedAt, resets: limits.flatMap(\.windows).compactMap(\.resetsAt))
            completion(Timeline(entries: dates.map { LimitsEntry(date: $0, face: LimitsFace(limits, loadedAt: loadedAt, at: $0)) }, policy: .after(now.addingTimeInterval(LockSchedule.refresh))))
        }
    }

    private func load() async -> ([UsageLimit], Date) {
        let saved = await LockCache.load("limits") { client in
            let json = try await client.request("POST", "plugins/usage-pace/rpc/providerLimits", .null)
            guard json["ok"]?.bool == true, let result = json["result"] else { throw SharedClient.Failure.invalidResponse }
            return result
        }
        guard case .success(let saved) = saved else { return ([], .now) }
        return ((saved.json["limits"]?.array ?? []).compactMap(UsageLimit.init), saved.loadedAt)
    }
}

struct WaitingEntry: TimelineEntry {
    enum Content {
        case face(WaitingFace, isOld: Bool)
        case message(String)
    }

    var date: Date
    var content: Content
}

struct WaitingProvider: TimelineProvider {
    func placeholder(in context: Context) -> WaitingEntry { .sample }

    func getSnapshot(in context: Context, completion: @escaping (WaitingEntry) -> Void) {
        if context.isPreview { return completion(.sample) }
        Task { completion(await entries()[0]) }
    }

    func getTimeline(in context: Context, completion: @escaping (Timeline<WaitingEntry>) -> Void) {
        Task { completion(Timeline(entries: await entries(), policy: .after(.now.addingTimeInterval(LockSchedule.refresh)))) }
    }

    private func entries() async -> [WaitingEntry] {
        let saved = await LockCache.load("threads") { client in
            // Весь список весит сотни килобайт, а нужны только ждущие.
            .array((try await client.request("GET", "threads", query: ["archived": "false", "limit": "1000"]).array ?? []).filter { $0["hasPendingInteraction"]?.bool == true })
        }
        switch saved {
        case .success(let saved):
            let face = WaitingFace(saved.json)
            return LockSchedule.waiting(from: .now, loadedAt: saved.loadedAt).map { WaitingEntry(date: $0, content: .face(face, isOld: LockSchedule.isOld(saved.loadedAt, at: $0))) }
        case .failure(.signedOut): return [WaitingEntry(date: .now, content: .message("Войдите в bb на этом телефоне"))]
        case .failure: return [WaitingEntry(date: .now, content: .message("Нет связи с bb"))]
        }
    }
}

/// Прошлый ответ: без сети виджет показывает его, а через час бледнеет.
enum LockCache {
    struct Saved {
        var json: JSONValue
        var loadedAt: Date
    }

    private static func file(_ name: String) -> URL { URL.cachesDirectory.appending(path: "lock-\(name).json") }

    static func load(_ name: String, _ fetch: (SharedClient) async throws -> JSONValue) async -> Result<Saved, SharedClient.Failure> {
        do {
            let saved = Saved(json: try await fetch(SharedClient()), loadedAt: .now)
            try? saved.json.data().write(to: file(name), options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
            return .success(saved)
        } catch SharedClient.Failure.signedOut {
            try? FileManager.default.removeItem(at: file(name))
            return .failure(.signedOut)
        } catch {
            guard let data = try? Data(contentsOf: file(name)), let json = try? JSONValue(data: data),
                  let date = try? FileManager.default.attributesOfItem(atPath: file(name).path)[.modificationDate] as? Date else { return .failure(.network) }
            return .success(Saved(json: json, loadedAt: date))
        }
    }
}

// Образцы для галереи и первой загрузки.
extension LimitsEntry {
    static var sample: LimitsEntry {
        let now = Date.now
        func window(_ label: String, _ kind: String, _ used: Int, _ left: TimeInterval) -> JSONValue {
            ["label": .string(label), "kind": .string(kind), "usedPercent": .int(used), "resetsAt": .string(now.addingTimeInterval(left).ISO8601Format())]
        }
        let limit = UsageLimit(["id": "claude", "providerId": "claude", "providerName": "Claude", "status": "ok",
                                "windows": [window("Current session", "session", 42, 2 * 3600), window("Weekly limit", "weekly", 31, 3.5 * 86400)]])
        return LimitsEntry(date: now, face: LimitsFace([limit].compactMap(\.self), loadedAt: now, at: now))
    }
}

extension WaitingEntry {
    static var sample: WaitingEntry {
        let thread: JSONValue = ["id": "sample", "title": "Ревью открытых PR", "hasPendingInteraction": true]
        let other: JSONValue = ["id": "other", "title": "План поездки", "hasPendingInteraction": true, "latestAttentionAt": 0]
        return WaitingEntry(date: .now, content: .face(WaitingFace([other, thread]), isOld: false))
    }
}
