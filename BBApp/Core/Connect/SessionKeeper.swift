import Foundation
import Observation

/// Держит вход живым: хранит ключ, открывает сессию и продлевает её без участия пользователя.
@Observable
final class SessionKeeper {
    enum State: Hashable {
        case signedOut
        case signedIn(DeviceCredential)
        /// Телефон отключили на компьютере. Кэш и черновики остаются.
        case revoked(server: URL)
    }

    /// Продлеваем за пять минут до конца: столько же bb считает сессию ещё годной.
    static let renewalMargin: TimeInterval = 5 * 60
    static let retryDelay: TimeInterval = 30

    private(set) var state: State

    @ObservationIgnored private let store: CredentialStoring
    @ObservationIgnored private let client: ConnectClient
    @ObservationIgnored private let now: () -> Date
    @ObservationIgnored private var access: StoredAccess?
    @ObservationIgnored private var renewal: Task<ServerSession, Error>?
    @ObservationIgnored private var timer: Task<Void, Never>?

    init(store: CredentialStoring = KeychainStore(), client: ConnectClient = ConnectClient(), now: @escaping () -> Date = Date.init) {
        self.store = store
        self.client = client
        self.now = now
        let access = store.load()
        self.access = access
        state = switch access {
        case nil: .signedOut
        case let access? where access.isRevoked: .revoked(server: access.device.server)
        case let access?: .signedIn(access.device)
        }
        if case .signedIn = state { schedule() }
    }

    func pair(_ request: PairingRequest, deviceName: String) async throws {
        let device = try await client.redeem(request, deviceName: deviceName)
        // Код одноразовый: сохраняем ключ до открытия сессии, чтобы обрыв сети не заставил брать новый.
        try adopt(StoredAccess(device: device))
        _ = try? await session()
    }

    func signOut() {
        cancelWork()
        access = nil
        store.clear()
        state = .signedOut
    }

    /// Действующая сессия. Если до конца меньше пяти минут, сначала продлевает.
    func session() async throws -> ServerSession {
        guard let access, !access.isRevoked else { throw ConnectError.revoked }
        if let session = access.session, session.expiresAt.timeIntervalSince(now()) > Self.renewalMargin { return session }
        return try await renew()
    }

    /// Сервер не принял сессию. Если её уже обновил параллельный запрос, второй раз не ходим.
    func session(replacing rejected: ServerSession) async throws -> ServerSession {
        if let session = access?.session, session != rejected { return try await self.session() }
        return try await renew()
    }

    func renewIfDue() {
        guard case .signedIn = state else { return }
        Task { _ = try? await session() }
    }

    private func renew() async throws -> ServerSession {
        if let renewal { return try await renewal.value }
        guard let device = access?.device, access?.isRevoked == false else { throw ConnectError.revoked }
        let task = Task { try await client.openSession(device) }
        renewal = task
        do {
            let session = try await task.value
            // Пока ждали ответ, могли выйти или войти заново.
            guard renewal == task else { throw CancellationError() }
            renewal = nil
            access?.session = session
            if let access { try? store.save(access) }
            schedule()
            return session
        } catch {
            guard renewal == task else { throw error }
            renewal = nil
            if error as? ConnectError == .revoked { markRevoked() } else { schedule(after: Self.retryDelay) }
            throw error
        }
    }

    private func adopt(_ access: StoredAccess) throws {
        cancelWork()
        try store.save(access)
        self.access = access
        state = .signedIn(access.device)
    }

    private func markRevoked() {
        guard var access else { return }
        cancelWork()
        access.device.credential = ""
        access.session = nil
        access.isRevoked = true
        self.access = access
        try? store.save(access)
        state = .revoked(server: access.device.server)
    }

    private func cancelWork() {
        timer?.cancel()
        timer = nil
        renewal?.cancel()
        renewal = nil
    }

    private func schedule(after delay: TimeInterval? = nil) {
        let due = access?.session.map { $0.expiresAt.timeIntervalSince(now()) - Self.renewalMargin } ?? 0
        let delay = delay ?? max(due, access?.session == nil ? 0 : Self.retryDelay)
        timer?.cancel()
        timer = Task { [weak self] in
            try? await Task.sleep(for: .seconds(delay))
            guard !Task.isCancelled else { return }
            _ = try? await self?.renew()
        }
    }
}
