import Foundation

/// Нажатая кнопка уведомления вместе с набранным текстом.
nonisolated enum PushReply: Hashable, Sendable {
    case allow, deny
    case option(String)
    case text(String)

    init?(action: String, text: String?) {
        switch action {
        case PushButton.allow.id: self = .allow
        case PushButton.deny.id: self = .deny
        case PushCard.answer.id:
            guard let text = text?.trimmingCharacters(in: .whitespacesAndNewlines), !text.isEmpty else { return nil }
            self = .text(text)
        case _ where action.hasPrefix("option."): self = .option(String(action.dropFirst("option.".count)))
        default: return nil
        }
    }

    var text: String? { if case .text(let text) = self { text } else { nil } }
}

/// Отвечает агенту прямо из уведомления. Приложение при этом может быть закрыто.
nonisolated struct PushReplies: Sendable {
    enum Outcome: Hashable, Sendable {
        case sent
        /// Вопроса больше нет: ответили с компьютера, или агент пошёл дальше.
        case late
        case failed(String)
    }

    struct Source: Sendable {
        var load: @Sendable (_ thread: String) async throws -> [PendingInteraction]
        var resolve: @Sendable (PendingInteraction, JSONValue) async throws -> Void
        var answerDecision: @Sendable (String, PendingInteraction, JSONValue) async throws -> Void
        /// Ключ не даёт повтору прийти вторым сообщением.
        var send: @Sendable (_ text: String, _ thread: String, _ key: String) async throws -> Void
    }

    let source: Source

    func send(_ reply: PushReply, thread: String, interaction id: String?) async -> Outcome {
        guard let id else {
            guard let text = reply.text else { return .late }
            return await write(text, thread)
        }
        do {
            // Отвечаем ровно на тот вопрос, который был в уведомлении: у агента уже мог появиться следующий.
            guard let interaction = try await pending(id, thread) else { return .late }
            guard let answer = Self.answer(reply, to: interaction) else { return .failed("Этот ответ уже не подходит. Откройте тред") }
            do {
                if let decision = interaction.decisionId { try await source.answerDecision(decision, interaction, answer) } else { try await source.resolve(interaction, answer) }
                return .sent
            } catch {
                // Ответ мог дойти, хотя связь оборвалась. Второй раз его не шлём.
                do { if try await pending(id, thread) == nil { return .late } } catch {}
                return .failed(Self.reason(error))
            }
        } catch {
            return .failed(Self.reason(error))
        }
    }

    private func pending(_ id: String, _ thread: String) async throws -> PendingInteraction? {
        try await source.load(thread).first { $0.id == id && !$0.isResolving }
    }

    private func write(_ text: String, _ thread: String) async -> Outcome {
        let key = UUID().uuidString
        do {
            do { try await source.send(text, thread, key) } catch SharedClient.Failure.network { try await source.send(text, thread, key) }
            return .sent
        } catch {
            return .failed(Self.reason(error))
        }
    }

    /// Тело ответа. `nil`, если такого выбора у вопроса нет.
    static func answer(_ reply: PushReply, to interaction: PendingInteraction) -> JSONValue? {
        switch (reply, interaction.content) {
        case (.allow, .approval(let approval)) where approval.decisions.contains(.once): return interaction.resolution(.once)
        case (.deny, .approval(let approval)) where approval.decisions.contains(.deny): return interaction.resolution(.deny)
        case (.option(let value), .questions(_, let questions)):
            guard questions.count == 1, let question = questions.first, question.options.contains(where: { $0.value == value }) else { return nil }
            return body([question.id: .init(selected: [value])], interaction)
        case (.text(let text), .questions(_, let questions)):
            guard questions.count == 1, let question = questions.first, question.allowsText else { return nil }
            return body([question.id: .init(text: text)], interaction)
        default: return nil
        }
    }

    private static func body(_ answers: [String: PendingInteraction.Answer], _ interaction: PendingInteraction) -> JSONValue {
        interaction.decisionId == nil ? interaction.resolution(answers) : interaction.decisionAnswer(answers)
    }

    private static func reason(_ error: Error) -> String {
        switch error as? SharedClient.Failure {
        // Обрыв случается и после того, как сервер всё получил.
        case .network: "Нет связи с bb, ответ мог не дойти. Откройте тред и проверьте"
        case .signedOut: "Ответ не ушёл: нужно войти в bb снова"
        case .http(_, "awaiting_user_interaction"): "Ответ не ушёл: сначала агент ждёт ответа на вопрос"
        case .http(502..<505, _): "Ответ не ушёл: компьютер с bb не на связи"
        default: "Ответ не ушёл: bb ответил ошибкой"
        }
    }
}

nonisolated extension PushReplies {
    /// На ответ в фоне iOS даёт около 30 секунд, поэтому ждём каждый запрос недолго.
    static let live = PushReplies(source: .shared(SharedClient(timeout: 7)))
}

nonisolated extension PushReplies.Source {
    static func path(_ interaction: PendingInteraction, _ route: PendingInteraction.Route) -> String {
        "threads/\(interaction.threadId)/interactions/\(interaction.id)/\(route.rawValue)"
    }

    static func shared(_ client: SharedClient) -> Self {
        Self(
            load: { try await client.interactions(thread: $0) },
            resolve: { _ = try await client.request("POST", path($0, $0.route), $1) },
            answerDecision: { id, interaction, answer in
                let json = try await client.request("POST", "plugins/ask-owner/http/answer", ["id": .string(id), "answer": answer, "card": true], asOwner: true)
                guard json["ok"]?.bool == true else { throw SharedClient.Failure.invalidResponse }
                // Плагин мог закрыть карточку сам, тогда отвечать уже некому.
                _ = try? await client.request("POST", path(interaction, .respond), ["value": answer])
            },
            send: { text, thread, key in
                _ = try await client.request("POST", "threads/\(thread)/send", ["input": [["type": "text", "text": .string(text), "mentions": []]], "mode": "queue-if-active"], headers: ["Idempotency-Key": key])
            }
        )
    }
}
