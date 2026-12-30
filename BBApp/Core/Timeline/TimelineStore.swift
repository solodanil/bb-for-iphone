import Foundation
import Observation

/// Живая лента одного треда: кэш, загрузка, дельты, история.
@Observable
final class TimelineStore {
    /// Откуда лента берёт данные. Отдельным типом, чтобы проверять логику без сети.
    struct Source {
        /// С тегом сервер отдаёт только изменения, а если уже забыл его — окно целиком.
        var latest: (_ thread: String, _ after: String?) async throws -> TimelineAnswer
        var older: (String, TimelineCursor) async throws -> TimelineWindow
        var watch: (_ thread: String, _ tag: String?) -> Void
        var unwatch: (String) -> Void
        var noteTag: (_ thread: String, _ tag: String) -> Void
        var cached: (String) async -> TimelineWindow?
        var save: (TimelineWindow, String) async -> Void
    }

    let threadId: String
    private(set) var loaded: LoadedTimeline?
    private(set) var window: TimelineWindow?
    private(set) var error: APIError?
    private(set) var isLoadingOlder = false
    /// Сколько порций истории добавлено сверху.
    private(set) var olderPages = 0

    @ObservationIgnored private let source: Source
    @ObservationIgnored private var refresh: Task<Void, Never>?
    @ObservationIgnored private var needsAnotherRefresh = false
    @ObservationIgnored private var saving: Task<Void, Never>?
    @ObservationIgnored private var isOpen = false
    /// На экране ещё копия с диска или лента, пролежавшая в фоне: первый ответ сервера важнее её, даже если счётчик у него меньше.
    private var isFromDisk = false
    /// Копия с диска заранее обновлена, и последний ответ в ней уже есть.
    private var isWarm = false
    @ObservationIgnored private let hasWarmCopy: Bool

    init(threadId: String, source: Source, hasWarmCopy: Bool = false) {
        self.threadId = threadId
        self.hasWarmCopy = hasWarmCopy
        self.source = source
    }

    var rows: [TimelineRow] {
        guard let loaded else { return [] }
        // Дополнения, которые агент ещё не принял, сервер держит отдельно от строк.
        let ids = Set(loaded.rows.map(\.id))
        return loaded.rows + (window?.pendingSteers.filter { !ids.contains($0.id) } ?? [])
    }

    /// Лента пришла с сервера: новый ответ в ней точно есть.
    var isFresh: Bool { window != nil && !isFromDisk }

    /// Последний ответ уже в ленте, даже если сервер ещё не подтвердил остальное.
    var hasLatestAnswer: Bool { isFresh || window != nil && isWarm }

    var hasOlder: Bool { loaded?.olderCursor != nil }

    func open() async {
        guard !isOpen else { return }
        isOpen = true
        if window == nil, let cached = await source.cached(threadId), window == nil {
            accept(cached)
            isFromDisk = true
            isWarm = hasWarmCopy
        }
        guard isOpen else { return }
        source.watch(threadId, window?.tag)
        // Подписка с тегом сама принесёт дельту, но сокет может быть не поднят: запрос подстрахует.
        reload()
    }

    /// Приложение ушло в фон: до первого ответа сервера лента на экране считается старой копией.
    func markStale() {
        if window != nil { isFromDisk = true }
        isWarm = false
        // Запрос, который застал сон, может висеть до тайм-аута и не пускать новый.
        refresh?.cancel()
        refresh = nil
    }

    func close() {
        isOpen = false
        refresh?.cancel()
        refresh = nil
        source.unwatch(threadId)
        flush()
    }

    /// Сообщение сокета: полное окно, дельта или просьба перечитать.
    func receive(_ payload: JSONValue?) {
        guard isOpen else { return }
        guard let payload else { return reload() }
        if TimelineWindow.isDelta(payload) {
            if let next = window?.applying(payload) {
                accept(next)
            } else if (payload["maxSeq"]?.int ?? .max) > (window?.maxSeq ?? -1) {
                reload()
            }
        } else if let full = TimelineWindow(payload) {
            if isFromDisk || full.maxSeq >= (window?.maxSeq ?? -1) { accept(full) }
        } else {
            reload()
        }
    }

    func reload() {
        guard isOpen else { return }
        guard refresh == nil else {
            needsAnotherRefresh = true
            return
        }
        refresh = Task { [weak self] in await self?.runRefresh() }
    }

    func loadOlder() async {
        guard let cursor = loaded?.olderCursor, !isLoadingOlder else { return }
        isLoadingOlder = true
        defer { isLoadingOlder = false }
        do {
            let page = try await source.older(threadId, cursor)
            loaded?.prepend(page: page, requested: cursor)
            olderPages += 1
        } catch let failure as APIError where failure.isStaleCursor {
            guard case .whole(let latest)? = try? await source.latest(threadId, nil) else { return }
            window = latest
            loaded?.recoverFromStaleCursor(latest: latest)
            source.watch(threadId, latest.tag)
        } catch let failure as APIError {
            error = failure
        } catch {}
    }

    /// Догружает историю, пока в ней не окажется нужное сообщение.
    func loadHistory(to message: Int) async {
        var failures = 0
        while !Task.isCancelled, hasOlder, let first = loaded?.rows.first, first.sourceSeqStart > message, failures < 2 {
            if isLoadingOlder {
                try? await Task.sleep(for: .milliseconds(50))
                continue
            }
            let pages = olderPages
            await loadOlder()
            // Устаревший курсор лента обновляет сама, вторая попытка идёт уже с новым.
            if pages == olderPages { failures += 1 }
        }
    }

    /// Дописывает на диск сразу: приложение уходит в фон.
    func flush() {
        saving?.cancel()
        saving = nil
        if let window { Task { await source.save(window, threadId) } }
    }

    private func runRefresh() async {
        var wantsWhole = false
        repeat {
            needsAnotherRefresh = false
            do {
                let asked = wantsWhole ? nil : window?.tag.nonEmpty
                let answer = try await source.latest(threadId, asked)
                guard !Task.isCancelled else { return }
                error = nil
                wantsWhole = false
                switch answer {
                case .whole(let latest):
                    // Пока ждали ответ, дельты могли уйти дальше него.
                    if isFromDisk || latest.maxSeq >= (window?.maxSeq ?? -1) && latest.tag != window?.tag { accept(latest) }
                case .delta(let delta):
                    if let next = window?.applying(delta) {
                        if next.tag == window?.tag { isFromDisk = false } else { accept(next) }
                    } else if window?.tag == asked {
                        wantsWhole = true
                        needsAnotherRefresh = true
                    } else if isFromDisk || (delta["maxSeq"]?.int ?? .max) > (window?.maxSeq ?? -1) {
                        // Окно сдвинул сокет, и дельта к нему уже не подходит: спросим от нового тега.
                        needsAnotherRefresh = true
                    }
                }
                if let tag = window?.tag { source.watch(threadId, tag) }
            } catch is CancellationError {
                return
            } catch {
                guard !Task.isCancelled else { return }
                self.error = error as? APIError ?? .invalidResponse
                needsAnotherRefresh = false
            }
        } while needsAnotherRefresh && !Task.isCancelled
        if !Task.isCancelled { refresh = nil }
    }

    private func accept(_ next: TimelineWindow) {
        window = next
        isFromDisk = false
        if loaded == nil { loaded = LoadedTimeline(latest: next) } else { loaded?.merge(latest: next) }
        error = nil
        source.noteTag(threadId, next.tag)
        scheduleSave()
    }

    /// Во время ответа дельты идут несколько раз в секунду, на диск хватает раза в две секунды.
    private func scheduleSave() {
        guard saving == nil else { return }
        saving = Task { [weak self] in
            try? await Task.sleep(for: .seconds(2))
            guard !Task.isCancelled, let self, let window else { return }
            saving = nil
            await source.save(window, threadId)
        }
    }
}
