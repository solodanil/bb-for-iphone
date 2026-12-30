import Foundation

/// Что случилось с сабтредом. bb присылает это родителю служебным сообщением.
nonisolated struct SubthreadEvent: Hashable, Sendable {
    enum Outcome: Hashable, Sendable {
        case completed, failed, interrupted, waiting, assigned, removed

        var title: String {
            switch self {
            case .completed: "закончил"
            case .failed: "остановился с ошибкой"
            case .interrupted: "прерван"
            case .waiting: "попросил помощи"
            case .assigned: "теперь сабтред"
            case .removed: "больше не сабтред"
            }
        }
    }

    let thread: String
    /// Имя на момент события: сам тред мог уйти в архив.
    let name: String?
    let outcome: Outcome
}

nonisolated extension TimelineRow {
    var isFromSystem: Bool { raw["initiator"]?.string == "system" }

    /// Пусто, если служебное сообщение не про сабтреды.
    var subthreadEvents: [SubthreadEvent] {
        guard isFromSystem, let subject = raw["systemMessageSubject"] else { return [] }
        let single: SubthreadEvent.Outcome? = switch raw["systemMessageKind"]?.string {
        case "child-completed": .completed
        case "child-failed": .failed
        case "child-interrupted": .interrupted
        case "child-needs-attention": .waiting
        case "ownership-assigned": .assigned
        case "ownership-removed": .removed
        default: nil
        }
        if let single {
            guard let thread = subject["threadId"]?.string else { return [] }
            return [SubthreadEvent(thread: thread, name: subject["threadName"]?.string, outcome: single)]
        }
        guard raw["systemMessageKind"]?.string == "child-outcome-batch" else { return [] }
        return (subject["outcomes"]?.array ?? []).compactMap { item in
            let outcome: SubthreadEvent.Outcome? = switch item["status"]?.string {
            case "completed": .completed
            case "failed": .failed
            case "interrupted": .interrupted
            default: nil
            }
            guard let outcome, let thread = item["threadId"]?.string else { return nil }
            return SubthreadEvent(thread: thread, name: nil, outcome: outcome)
        }
    }

    /// Сообщение от агента другого треда, без служебной шапки «[bb message from thread:…]».
    var agentText: String? {
        guard raw["initiator"]?.string == "agent", let text = userText else { return nil }
        guard let header = text.prefixMatch(of: #/\[bb message from thread:[^\]]*\]\s*/#) else { return text }
        return String(text[header.range.upperBound...])
    }
}
