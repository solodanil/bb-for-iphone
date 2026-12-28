import SwiftUI

/// Кто ждёт ответа: столько показывает виджет на экране блокировки.
nonisolated struct WaitingFace: Hashable, Sendable {
    var count = 0
    /// Тред, где вопрос появился последним: его и откроет нажатие.
    var title: String?
    var threadId: String?

    init(_ threads: JSONValue) {
        let waiting = (threads.array ?? []).compactMap(ThreadSummary.init).filter { $0.activity == .waiting && !$0.isHidden }
        let last = waiting.max { $0.updatedAt < $1.updatedAt }
        count = waiting.count
        title = last?.title
        threadId = last?.id
    }

    var caption: String { count % 10 == 1 && count % 100 != 11 ? "ждёт ответа" : "ждут ответа" }
    var spoken: String { title.map { "\(count) \(caption). \($0)" } ?? "Никто не ждёт ответа" }
}

/// Лимиты Claude в тот момент, на который iOS рисует виджет.
nonisolated struct LimitsFace: Hashable, Sendable {
    var rings: UsageRings
    var isOld: Bool

    init(_ limits: [UsageLimit], loadedAt: Date, at date: Date) {
        rings = UsageRings(limits, loadedAt: loadedAt, now: date, keepsOld: true)
        // Телефон мог спросить только что, а сам сервер прочитать лимиты давно.
        let readAt = limits.filter { $0.provider == UsageRings.provider }.compactMap(\.updatedAt).max() ?? loadedAt
        isOld = LockSchedule.isOld(min(readAt, loadedAt), at: date)
    }

    var number: String { rings.session.map { String(Int(($0.used * 100).rounded())) } ?? "–" }
    var spoken: String { "Лимиты Claude. " + rings.spoken }
}

/// На какие моменты рисовать виджет заранее: iOS даёт ходить в сеть лишь несколько десятков раз в день.
nonisolated enum LockSchedule {
    static let old: TimeInterval = 3600
    static let refresh: TimeInterval = 30 * 60
    private static let step: TimeInterval = 10 * 60, horizon: TimeInterval = 3 * 3600

    static func isOld(_ loaded: Date, at date: Date) -> Bool { date.timeIntervalSince(loaded) >= old }

    /// Риска времени едет каждые десять минут, а в минуту сброса прошлые цифры исчезают.
    static func limits(from now: Date, loadedAt: Date, resets: [Date]) -> [Date] {
        let steps = stride(from: 0, through: horizon, by: step).map(now.addingTimeInterval)
        let events = ([loadedAt.addingTimeInterval(old)] + resets).filter { $0 > now && $0 <= now.addingTimeInterval(horizon) }
        return Set(steps + events).sorted()
    }

    static func waiting(from now: Date, loadedAt: Date) -> [Date] {
        let fades = loadedAt.addingTimeInterval(old)
        return fades > now ? [now, fades] : [now]
    }
}

/// Куда ведёт нажатие на виджет.
nonisolated enum WidgetLink: Hashable, Sendable {
    case usage
    case thread(String)

    var url: URL {
        switch self {
        case .usage: URL(string: "bb-widget://usage")!
        case .thread(let id): URL(string: "bb-widget://thread")!.appending(path: id)
        }
    }

    init?(_ url: URL) {
        guard url.scheme == "bb-widget" else { return nil }
        switch url.host() {
        case "usage": self = .usage
        case "thread" where url.pathComponents.count == 2: self = .thread(url.lastPathComponent)
        default: return nil
        }
    }
}

// MARK: Рисунок, макет N2

/// Сверху пять часов, снизу неделя, как в кольце приложения. Красного на экране блокировки нет:
/// iOS красит виджет сама, поэтому перерасход показан точками за риской времени.
struct LockLimitsView: View {
    let face: LimitsFace

    var body: some View {
        GeometryReader { geometry in
            let unit = min(geometry.size.width, geometry.size.height) / 72
            ZStack {
                arc(face.rings.session, start: -50, sweep: 100, unit)
                arc(face.rings.week, start: -80, sweep: -200, unit)
                Text(face.number).font(.system(size: 32 * unit, weight: .bold)).fontWidth(.compressed)
                    .minimumScaleFactor(0.7).lineLimit(1).frame(width: 42 * unit)
            }
            .frame(width: 72 * unit, height: 72 * unit)
            .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
        }
        .opacity(face.isOld ? 0.5 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(face.spoken)
    }

    @ViewBuilder private func arc(_ ring: UsageRings.Ring?, start: Double, sweep: Double, _ unit: CGFloat) -> some View {
        let used = ring?.used ?? 0, elapsed = ring?.elapsed
        let isShort = ring?.isShort == true
        let onPace = isShort ? min(used, elapsed ?? used) : used
        let width = 6.4 * unit
        LockArc(start: start, sweep: sweep, from: 0, to: 1).stroke(style: StrokeStyle(lineWidth: width, lineCap: .round)).opacity(0.22)
        if onPace > 0 { LockArc(start: start, sweep: sweep, from: 0, to: onPace).stroke(style: StrokeStyle(lineWidth: width, lineCap: .round)) }
        if used > onPace {
            // Точки начинаются за риской, чтобы не слиться с ней.
            LockArc(start: start, sweep: sweep, from: min(used, onPace + 11 / abs(sweep)), to: used)
                .stroke(style: StrokeStyle(lineWidth: width * 0.8, lineCap: .round, dash: [0.1, width * 1.25]))
        }
        if let elapsed { Capsule().frame(width: 2.4 * unit, height: 14 * unit).offset(y: -31 * unit).rotationEffect(.degrees(start + sweep * elapsed)) }
    }
}

/// Часть дуги: углы от верха по часовой, доли от 0 до 1. Поле 72×72, как в макете.
private nonisolated struct LockArc: Shape {
    let start: Double, sweep: Double, from: Double, to: Double

    func path(in rect: CGRect) -> Path {
        Path { $0.addRelativeArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 72 * 31,
                                 startAngle: .degrees(start - 90 + sweep * from), delta: .degrees(sweep * (to - from))) }
    }
}

struct LockWaitingView: View {
    let face: WaitingFace
    let isOld: Bool

    var body: some View {
        HStack(alignment: .center, spacing: 10) {
            Text(String(face.count)).font(.system(size: 76, weight: .bold)).fontWidth(.compressed)
                .minimumScaleFactor(0.6).padding(.vertical, -12).layoutPriority(1)
            VStack(alignment: .leading, spacing: 1) {
                if let title = face.title {
                    Text(face.caption).font(.system(size: 14)).opacity(0.7).lineLimit(1)
                    Text(title).font(.system(size: 15, weight: .semibold)).lineLimit(2)
                } else {
                    Text("никто не ждёт ответа").font(.system(size: 15, weight: .medium)).lineLimit(2)
                }
            }
            .minimumScaleFactor(0.85)
            Spacer(minLength: 0)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
        .dynamicTypeSize(.large)
        .opacity(isOld ? 0.5 : 1)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel(face.spoken)
    }
}
