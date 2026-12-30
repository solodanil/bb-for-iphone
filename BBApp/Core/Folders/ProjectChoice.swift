import Foundation
import Observation

nonisolated enum ProjectDetection: Hashable, Sendable {
    case project(String)
    case none
    case unclear

    init(_ raw: JSONValue) {
        switch raw["kind"]?.string {
        case "project": self = raw["projectId"]?.string.map(Self.project) ?? .unclear
        case "none": self = .none
        default: self = .unclear
        }
    }
}

/// Проект нового треда. Пока человек не выбрал его сам, проект подбирается по тексту:
/// правила те же, что у плагина «Папки проектов» в вебе, определяет тоже он.
@Observable
final class ProjectChoice {
    struct Source {
        /// Сервер готовит список проектов и соединение с моделью, поэтому будим его, пока человек ещё пишет.
        let warm: () async throws -> Void
        let detect: (String) async throws -> ProjectDetection
    }

    nonisolated static let personal = "proj_personal"
    nonisolated static let minLength = 12
    private static let lockLifetime: TimeInterval = 600

    private(set) var selected = ProjectChoice.personal
    /// Что стояло до автовыбора: старый экран предлагает к нему вернуться.
    private(set) var previous: String?
    var isAsking: Bool { asking != nil }

    private var asking: Task<Void, Never>?
    @ObservationIgnored private var waiting: Task<Void, Never>?
    @ObservationIgnored private var text = ""
    @ObservationIgnored private var checked: String?
    @ObservationIgnored private var isWarm = false
    @ObservationIgnored private var lockedAt: Date?
    @ObservationIgnored private let source: Source
    @ObservationIgnored private let pause: Duration
    @ObservationIgnored private let patience: Duration

    init(source: Source, pause: Duration = .milliseconds(300), patience: Duration = .seconds(2)) {
        self.source = source
        self.pause = pause
        self.patience = patience
    }

    func pick(_ project: String) {
        forgetCheck()
        lockedAt = .now
        selected = project
    }

    func undo() {
        if let previous { pick(previous) }
    }

    /// Повторное нажатие снимает выбор. Написанному тексту проект уже не подбираем: человек от него отказался.
    func drop() {
        pick(Self.personal)
        if text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { lockedAt = nil }
    }

    func textChanged(_ next: String) {
        text = next
        guard !next.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            forgetCheck()
            // Проект выбрали, но так ничего и не написали. Отказ от проекта касался только стёртого текста.
            if selected == Self.personal { lockedAt = nil }
            if let lockedAt, -lockedAt.timeIntervalSinceNow > Self.lockLifetime { self.lockedAt = nil }
            return
        }
        schedule()
    }

    /// Начали диктовать: текст появится сразу целиком.
    func prepare() {
        guard lockedAt == nil, !isWarm else { return }
        isWarm = true
        Task { try? await source.warm() }
    }

    /// Проект для отправки. Надиктованное уходит сразу, поэтому ответа немного ждём.
    func settled(for message: String) async -> String {
        waiting?.cancel()
        text = message
        // Ответ, который ещё едет, мог быть про начало текста.
        if lockedAt == nil, Self.isWorthChecking(checked, message) {
            stopAsking()
            ask()
        }
        let deadline = ContinuousClock.now + patience
        while asking != nil, ContinuousClock.now < deadline { try? await Task.sleep(for: .milliseconds(30)) }
        waiting?.cancel()
        // Опоздавший ответ не должен менять проект у того, что уже отправляется.
        stopAsking()
        return selected
    }

    func sent() {
        forgetCheck()
        text = ""
        lockedAt = nil
    }

    func reset() {
        sent()
        selected = Self.personal
    }

    /// Текст достаточно изменился с прошлой проверки, чтобы спросить ещё раз.
    nonisolated static func isWorthChecking(_ checked: String?, _ next: String) -> Bool {
        let text = Array(next.trimmingCharacters(in: .whitespacesAndNewlines).utf16)
        guard text.count >= minLength else { return false }
        guard let checked else { return true }
        let before = Array(checked.trimmingCharacters(in: .whitespacesAndNewlines).utf16)
        let shortest = min(before.count, text.count)
        var head = 0
        while head < shortest, before[head] == text[head] { head += 1 }
        var tail = 0
        while tail < shortest - head, before[before.count - 1 - tail] == text[text.count - 1 - tail] { tail += 1 }
        return max(before.count, text.count) - head - tail >= max(20, before.count / 4)
    }

    private func schedule() {
        waiting?.cancel()
        guard lockedAt == nil, asking == nil else { return }
        let isWorth = Self.isWorthChecking(checked, text)
        if checked == nil || isWorth { prepare() }
        guard isWorth else { return }
        waiting = Task { [weak self, pause] in
            try? await Task.sleep(for: pause)
            guard !Task.isCancelled else { return }
            self?.ask()
        }
    }

    private func ask() {
        let asked = text
        checked = asked
        isWarm = false
        asking = Task { [weak self, source] in
            // Автовыбор — удобство: не ответил сервер, значит, проект остаётся прежним.
            let found = try? await source.detect(asked)
            guard !Task.isCancelled, let self else { return }
            asking = nil
            apply(found ?? .unclear)
            schedule()
        }
    }

    private func apply(_ found: ProjectDetection) {
        let target: String
        switch found {
        case .project(let id): target = id
        case .none: target = Self.personal
        case .unclear: return
        }
        guard target != selected else { return }
        previous = selected
        selected = target
    }

    private func stopAsking() {
        asking?.cancel()
        if asking != nil { asking = nil }
    }

    private func forgetCheck() {
        waiting?.cancel()
        stopAsking()
        checked = nil
        if previous != nil { previous = nil }
    }
}
