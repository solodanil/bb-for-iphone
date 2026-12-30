import Foundation
import Testing
@testable import BBApp

struct PairingTests {
    @Test func readsThreeKindsOfQR() {
        let json = PairingRequest(scanned: #"{"code":"abcd-efgh","serverUrl":"https://bee.getbb.app","apex":"https://getbb.app","expiresAt":1797454588300}"#)
        #expect(json?.code == "ABCD-EFGH")
        #expect(json?.server?.absoluteString == "https://bee.getbb.app")
        #expect(json?.expiresAt == Date(timeIntervalSince1970: 1_797_454_588.3))
        let link = PairingRequest(scanned: "bb://connect?code=ABCD-EFGH&server=https%3A%2F%2Fbee.getbb.app&apexUrl=https%3A%2F%2Fgetbb.app")
        #expect(link?.server == json?.server)
        let bare = PairingRequest(scanned: " abcd-efgh\n")
        #expect(bare?.code == "ABCD-EFGH")
        #expect(bare?.server == nil)
    }

    @Test(arguments: ["", "привет", "https://example.com", "{\"code\":1}", "WIFI:S:home;;",
                      "bb://connect?code=ABCD-EFGH&server=http%3A%2F%2Fevil.example",
                      "{\"code\":\"ABCD-EFGH\",\"apex\":\"javascript:1\"}"])
    func rejectsForeignQR(_ text: String) { #expect(PairingRequest(scanned: text) == nil) }

    @Test func parsesAddress() {
        #expect(ServerAddress.parse("Bee")?.absoluteString == "https://bee.getbb.app")
        #expect(ServerAddress.parse("bee.getbb.app")?.absoluteString == "https://bee.getbb.app")
        #expect(ServerAddress.parse("https://bee.getbb.app/threads?x=1")?.absoluteString == "https://bee.getbb.app")
        #expect(ServerAddress.parse("http://bee.getbb.app") == nil)
        #expect(ServerAddress.parse("https://user:pass@bee.getbb.app") == nil)
        #expect(ServerAddress.parse("") == nil)
    }

    @Test func handleStaysInsideApex() {
        let apex = PairingRequest.defaultApex
        func handle(_ url: String) -> String? { ServerAddress.handle(server: URL(string: url)!, apex: apex) }
        #expect(handle("https://bee.getbb.app") == "bee")
        #expect(handle("https://bee.getbb.app.evil.example") == nil)
        #expect(handle("https://a.b.getbb.app") == nil)
        #expect(handle("http://bee.getbb.app") == nil)
        #expect(handle("https://getbb.app") == nil)
    }

    @Test func cookieDomainMustMatch() {
        func matches(_ domain: String, _ host: String) -> Bool {
            ServerSession(name: "s", value: "v", domain: domain, expiresAt: .now).matches(host: host)
        }
        #expect(matches(".getbb.app", "bee.getbb.app"))
        #expect(matches("GetBB.app", "bee.getbb.app"))
        #expect(!matches("ee.getbb.app", "bee.getbb.app"))
        #expect(!matches("getbb.app", "bee.getbb.app.evil.example"))
        #expect(!matches("", "bee.getbb.app"))
    }

    @MainActor @Test func formatsTypedCode() {
        #expect(CodeField.normalized("abcd") == "ABCD")
        #expect(CodeField.normalized("abcde") == "ABCD-E")
        #expect(CodeField.normalized("abcd-efgh ") == "ABCD-EFGH")
        #expect(CodeField.normalized("ABCDE-FGHIJ") == "ABCDE-FGHIJ")
    }
}

/// Ответы шлюза без сети.
nonisolated final class StubProtocol: URLProtocol {
    typealias Handler = @Sendable (URLRequest) -> (Int, String, String)?
    nonisolated(unsafe) static var handler: Handler = { _ in nil }

    static func session() -> URLSession {
        let configuration = URLSessionConfiguration.ephemeral
        configuration.protocolClasses = [StubProtocol.self]
        configuration.httpShouldSetCookies = false
        return URLSession(configuration: configuration)
    }

    override class func canInit(with request: URLRequest) -> Bool { true }
    override class func canonicalRequest(for request: URLRequest) -> URLRequest { request }
    override func stopLoading() {}
    override func startLoading() {
        guard let (status, type, body) = Self.handler(request) else {
            client?.urlProtocol(self, didFailWithError: URLError(.notConnectedToInternet))
            return
        }
        let response = HTTPURLResponse(url: request.url!, statusCode: status, httpVersion: nil, headerFields: ["Content-Type": type])!
        client?.urlProtocol(self, didReceive: response, cacheStoragePolicy: .notAllowed)
        client?.urlProtocol(self, didLoad: Data(body.utf8))
        client?.urlProtocolDidFinishLoading(self)
    }
}

nonisolated final class MemoryStore: CredentialStoring, @unchecked Sendable {
    var access: StoredAccess?
    init(_ access: StoredAccess? = nil) { self.access = access }
    func load() -> StoredAccess? { access }
    func save(_ access: StoredAccess) throws { self.access = access }
    func clear() { access = nil }
}

nonisolated final class Counter: @unchecked Sendable {
    private let lock = NSLock()
    private var counts: [String: Int] = [:]
    func hit(_ key: String) -> Int { lock.withLock { counts[key, default: 0] += 1; return counts[key]! } }
    subscript(key: String) -> Int { lock.withLock { counts[key] ?? 0 } }
}

/// Заглушка общая, поэтому тесты идут по одному.
@MainActor @Suite(.serialized)
struct SessionTests {
    private let server = URL(string: "https://bee.getbb.app")!
    private var device: DeviceCredential {
        DeviceCredential(credential: "key", machineId: "m", server: server, apex: PairingRequest.defaultApex)
    }
    private nonisolated static func cookie(_ value: String, minutes: Double = 60) -> String {
        let expires = Int((Date.now.timeIntervalSince1970 + minutes * 60) * 1000)
        return #"{"cookie":{"name":"s","value":"\#(value)","domain":".getbb.app","expiresAt":\#(expires)}}"#
    }
    private func keeper(_ store: MemoryStore) -> SessionKeeper {
        SessionKeeper(store: store, client: ConnectClient(urlSession: StubProtocol.session()))
    }
    private func session(_ value: String, minutes: Double) -> ServerSession {
        ServerSession(name: "s", value: value, domain: ".getbb.app", expiresAt: .now.addingTimeInterval(minutes * 60))
    }

    @Test func pairsAndSurvivesRestart() async throws {
        StubProtocol.handler = { request in
            request.url!.path.hasSuffix("redeem-machine")
                ? (200, "application/json", #"{"credential":"key","machineId":"m","serverUrl":"https://bee.getbb.app"}"#)
                : (200, "application/json", Self.cookie("one"))
        }
        let store = MemoryStore()
        let first = keeper(store)
        try await first.pair(PairingRequest(code: "ABCD-EFGH", server: nil), deviceName: "iPhone")
        #expect(first.state == .signedIn(device))
        StubProtocol.handler = { _ in nil }
        let second = keeper(store)
        #expect(second.state == .signedIn(device))
        #expect(try await second.session().value == "one")
    }

    @Test(arguments: [(409, "already-used", ConnectError.codeRejected), (410, "expired", .codeRejected), (404, "nope", .codeRejected),
                      (403, "machine-limit", .machineLimit), (502, "", .network)])
    func explainsPairingFailure(status: Int, code: String, expected: ConnectError) async {
        StubProtocol.handler = { _ in (status, "application/json", #"{"error":"\#(code)"}"#) }
        let keeper = keeper(MemoryStore())
        await #expect(throws: expected) { try await keeper.pair(PairingRequest(code: "ABCD-EFGH", server: server), deviceName: "iPhone") }
        #expect(keeper.state == .signedOut)
    }

    @Test func refusesForeignServer() async {
        StubProtocol.handler = { _ in (200, "application/json", #"{"credential":"key","machineId":"m","serverUrl":"https://evil.example"}"#) }
        let store = MemoryStore()
        await #expect(throws: ConnectError.invalidResponse) {
            try await keeper(store).pair(PairingRequest(code: "ABCD-EFGH", server: server), deviceName: "iPhone")
        }
        #expect(store.access == nil)
    }

    @Test func renewsBeforeExpiryOnce() async throws {
        let calls = Counter()
        StubProtocol.handler = { _ in (200, "application/json", Self.cookie("new\(calls.hit("session"))")) }
        let store = MemoryStore(StoredAccess(device: device, session: session("old", minutes: 4)))
        let keeper = keeper(store)
        async let first = keeper.session()
        async let second = keeper.session()
        #expect(try await [first.value, second.value] == ["new1", "new1"])
        #expect(calls["session"] == 1)
        #expect(store.access?.session?.value == "new1")
    }

    @Test func revokedReturnsToLogin() async {
        StubProtocol.handler = { _ in (401, "text/html", "<html>") }
        let store = MemoryStore(StoredAccess(device: device, session: session("old", minutes: 1)))
        let keeper = keeper(store)
        await #expect(throws: ConnectError.revoked) { try await keeper.session() }
        #expect(keeper.state == .revoked(server: server))
        #expect(store.access?.device.credential == "")
        #expect(self.keeper(store).state == .revoked(server: server))
    }

    @Test func networkFailureKeepsLogin() async {
        StubProtocol.handler = { _ in nil }
        let keeper = keeper(MemoryStore(StoredAccess(device: device, session: session("old", minutes: 1))))
        await #expect(throws: ConnectError.network) { try await keeper.session() }
        #expect(keeper.state == .signedIn(device))
    }

    @Test func apiRenewsRejectedSession() async throws {
        StubProtocol.handler = { request in
            if request.url!.path.hasSuffix("desktop-session") { return (200, "application/json", Self.cookie("fresh")) }
            return request.value(forHTTPHeaderField: "Cookie") == "s=fresh"
                ? (200, "application/json", #"[{"id":"thr_1","title":"Тред","status":"неизвестный","future":{"a":1}},{"noId":true}]"#)
                : (200, "text/html; charset=utf-8", "<html>вход</html>")
        }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("dead", minutes: 60)))),
                        urlSession: StubProtocol.session())
        let threads = try await api.threads()
        #expect(threads.map(\.id) == ["thr_1"])
        #expect(threads.first?.activity == .idle)
    }

    @Test func searchKeepsArchiveApart() async throws {
        nonisolated(unsafe) var asked: String?
        StubProtocol.handler = { request in
            asked = request.url?.query()
            return (200, "application/json", #"""
            {"active":{"results":[{"thread":{"id":"a","title":"Ролик"},"matches":[{"sourceKind":"title","text":"Ролик"},{"sourceKind":"user_message","text":"про ролик"}]}]},
             "archived":{"results":[{"thread":{"id":"b","title":"Старый ролик","archivedAt":5},"matches":[{"sourceKind":"title","text":"Старый ролик"}]}]}}
            """#)
        }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))),
                        urlSession: StubProtocol.session())
        let found = try await api.search("ролик")
        #expect(found.active.map(\.id) == ["a"])
        #expect(found.active.first?.snippet == "про ролик")
        #expect(found.archived.map(\.id) == ["b"])
        #expect(found.archived.first?.snippet == nil)
        #expect(asked?.contains("limitPerGroup=50") == true)
    }

    @Test func failedDelegationTellsReason() async throws {
        StubProtocol.handler = { _ in
            (500, "application/json", #"{"ok":false,"error":{"code":"handler_error","message":"HTTP 409: This project checkout has no usable git branch."}}"#)
        }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))),
                        urlSession: StubProtocol.session())
        let task = try #require(TaskItem(["id": "t", "projectId": "p", "key": "CHI-25", "number": 25, "title": "Сервер", "status": "todo", "priority": "urgent"]))
        let preset = try #require(TaskPreset(["id": "f", "name": "Флоу"]))
        let refusal = await #expect(throws: PluginRefusal.self) { try await api.delegate(task, to: preset) }
        #expect(refusal?.message == "В папке проекта нет git-репозитория с коммитами, поэтому агенту не создать рабочую копию")
        #expect(PluginRefusal(delegation: "HTTP 404: Preset not found").message == "Агент не запустился: Preset not found")
    }

    @Test func savesEditsInServerFormat() async throws {
        nonisolated(unsafe) var asked: [(method: String, path: String, body: JSONValue)] = []
        StubProtocol.handler = { request in
            var body = Data()
            if let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            }
            asked.append((request.httpMethod ?? "", request.url!.path, (try? JSONValue(data: body)) ?? .null))
            return (200, "application/json", "{}")
        }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))),
                        urlSession: StubProtocol.session())
        let old: [JSONValue] = [["type": "text", "text": "Было", "mentions": []]]
        let new: JSONValue = [["type": "text", "text": "Стало", "mentions": []]]
        try await api.save(MessageEdit(threadId: "t", target: .sent(sequence: 7), content: old, operationId: "op"), text: "Стало")
        try await api.save(MessageEdit(threadId: "t", target: .queued(id: "q", updatedAt: 5), content: old), text: "Стало")
        let message = try #require(QueuedMessage(["id": "q", "threadId": "t", "content": .array(old)]))
        try await api.sendQueuedNow(message, isStarting: false)
        #expect(asked.map(\.method) == ["POST", "PATCH", "POST"])
        #expect(asked.map(\.path) == ["/api/v1/threads/t/edit-message", "/api/v1/threads/t/queued-messages/q", "/api/v1/threads/t/queued-messages/q/send"])
        #expect(asked.map(\.body) == [["operationId": "op", "expectedRequestSequence": 7, "input": new], ["expectedUpdatedAt": 5, "input": new], ["mode": "auto"]])
    }

    @Test func continuesExactlyTheFailedTurn() async throws {
        nonisolated(unsafe) var asked: (path: String, body: JSONValue)?
        StubProtocol.handler = { request in
            var body = Data()
            if let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            }
            asked = (request.url!.path, (try? JSONValue(data: body)) ?? .null)
            return (200, "application/json", #"{"ok":true,"delivery":"sent","turnRequestId":"creq_1","attempt":2}"#)
        }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))),
                        urlSession: StubProtocol.session())
        let turn = try #require(FailedTurn(["turnRequestId": "creq_1", "inputAccepted": true, "retryQueued": false]))
        #expect(turn.action == "Продолжить" && !turn.isQueued)
        try await api.retry(turn, thread: "t")
        #expect(asked?.path == "/api/v1/threads/t/retry")
        #expect(asked?.body == ["turnRequestId": "creq_1"])
        #expect(FailedTurn(["turnRequestId": "creq_1", "inputAccepted": false, "retryQueued": true])?.action == "Отправить ещё раз")
        #expect(FailedTurn(.null) == nil && FailedTurn(nil) == nil)
    }

    @Test func changesThreadInServerFormat() async throws {
        nonisolated(unsafe) var asked: [(method: String, path: String, body: JSONValue)] = []
        StubProtocol.handler = { request in
            var body = Data()
            if let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            }
            asked.append((request.httpMethod ?? "", request.url!.path, (try? JSONValue(data: body)) ?? .null))
            return (200, "application/json", #"{"nonDeletedChildCount":2,"unarchivedDescendantCount":0}"#)
        }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))),
                        urlSession: StubProtocol.session())
        try await api.update(thread: "t", ["title": "Новое"])
        try await api.regenerateTitle(thread: "t")
        // Оба сабтреда в архиве, но удалятся и они.
        #expect(try await api.hasSubthreads("t"))
        try await api.delete(thread: "t", withSubthreads: true)
        #expect(asked.map(\.method) == ["PATCH", "POST", "GET", "DELETE"])
        #expect(asked.map(\.path) == ["/api/v1/threads/t", "/api/v1/threads/t/title/regenerate", "/api/v1/threads/t/child-summary", "/api/v1/threads/t"])
        #expect(asked[0].body == ["title": "Новое"] && asked[3].body == ["childThreadsConfirmed": true])
    }

    @Test func sendingToArchivedThreadRestoresIt() async throws {
        nonisolated(unsafe) var asked: [(path: String, key: String?)] = []
        nonisolated(unsafe) var isArchived = true
        StubProtocol.handler = { request in
            let path = request.url!.path
            asked.append((path, request.value(forHTTPHeaderField: "Idempotency-Key")))
            if path.hasSuffix("/unarchive") { isArchived = false }
            else if isArchived { return (409, "application/json", #"{"code":"thread_not_writable","message":"Thread is archived","details":{"reason":"archived","archivedAt":5,"threadStatus":"idle"}}"#) }
            return (200, "application/json", #"{"ok":true,"delivery":"sent","messageSequence":7}"#)
        }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))),
                        urlSession: StubProtocol.session())
        #expect(try await api.send(OutgoingMessage(id: "key", threadId: "t", text: "Давай", afterSequence: 0)) == .sent(sequence: 7))
        #expect(asked.map(\.path) == ["/api/v1/threads/t/send", "/api/v1/threads/t/unarchive", "/api/v1/threads/t/send"])
        #expect(asked.first?.key == "key" && asked.last?.key == "key")
    }

    /// Останавливающийся тред архивным не считается: возвращать нечего, отказ видит человек.
    @Test func otherRefusalsDoNotTouchTheArchive() async throws {
        nonisolated(unsafe) var asked: [String] = []
        StubProtocol.handler = { request in
            asked.append(request.url!.path)
            return (409, "application/json", #"{"code":"thread_not_writable","details":{"reason":"stopping"}}"#)
        }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))),
                        urlSession: StubProtocol.session())
        await #expect(throws: APIError.http(status: 409, code: "stopping")) { try await api.send(OutgoingMessage(threadId: "t", text: "Давай", afterSequence: 0)) }
        #expect(asked == ["/api/v1/threads/t/send"])
    }

    @Test func apiReportsOfflineComputer() async {
        StubProtocol.handler = { _ in (503, "text/html", "<html>") }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))),
                        urlSession: StubProtocol.session())
        await #expect(throws: APIError.serverOffline) { try await api.threads() }
    }

    /// Поля из тела запроса: URLSession отдаёт его потоком.
    private nonisolated static func body(_ request: URLRequest) -> JSONValue {
        var body = request.httpBody ?? Data()
        if let stream = request.httpBodyStream {
            stream.open()
            var buffer = [UInt8](repeating: 0, count: 4096)
            while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
        }
        return (try? JSONValue(data: body)) ?? .null
    }

    private func pages() -> PagesModel {
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))), urlSession: StubProtocol.session())
        return PagesModel { api }
    }

    @Test func siteErrorIsNotAPicture() async throws {
        StubProtocol.handler = { $0.url!.path == "/a.png" ? (200, "image/png", "картинка") : (404, "text/html", "<html>") }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))), urlSession: StubProtocol.session())
        func content(_ path: String) async throws -> Data { try await api.content(of: RemoteFile(place: .web(URL(string: "https://a.ru" + path)!), path: path)) }
        #expect(try await content("/a.png") == Data("картинка".utf8))
        await #expect(throws: APIError.http(status: 404, code: "site")) { try await content("/b.png") }
    }

    @Test func quickTaskEditsGoOneAfterAnother() async throws {
        nonisolated(unsafe) var asked: [String] = []
        StubProtocol.handler = { request in
            let path = request.url!.path, task = #"{"id":"1","projectId":"p","key":"A-1","title":"Задача","status":"\#(asked.last { $0 != "backlog" } ?? "todo")"}"#
            guard path.hasSuffix("updateTask") else { return (200, "application/json", #"{"ok":true,"result":{"projects":[],"tasks":[\#(task)]}}"#) }
            let status = Self.body(request)["status"]?.string ?? ""
            asked.append(status)
            if status == "backlog" { return (400, "application/json", "{}") }
            return (200, "application/json", #"{"ok":true,"result":{"ok":true,"task":{"id":"1","projectId":"p","key":"A-1","title":"Задача","status":"\#(status)"}}}"#)
        }
        let pages = pages()
        await pages.loadBoard()
        let task = try #require(pages.board?["1"])
        let first = Task { await pages.change(task, .status(.inProgress)) }
        let second = Task { await pages.change(task, .status(.done)) }
        await first.value
        #expect(pages.board?["1"]?.status == .done, "ответ на первую правку вторую не отменяет")
        await second.value
        #expect(asked == ["in_progress", "done"] && pages.board?["1"]?.status == .done)
        await pages.change(task, .status(.backlog))
        #expect(pages.board?["1"]?.status == .done && pages.actionError != nil, "отказ возвращает то, что на сервере")
    }

    @Test func quickWidgetMarksAreNotLost() async {
        nonisolated(unsafe) var asked: [Int] = []
        StubProtocol.handler = { request in
            asked.append(Self.body(request)["args"]?["id"]?.int ?? 0)
            return (200, "application/json", #"{"ok":true,"result":{"id":"w","name":"Дела","entries":[{"at":0,"view":{"title":"Отметок: \#(asked.count)"}}]}}"#)
        }
        let pages = pages(), widget = WidgetInfo(id: "w", name: "Дела", description: "")
        func tap(_ id: Int) -> Task<Void, Never> { Task { await pages.check(.init(action: "toggle", args: ["id": .int(id)], isDone: false), in: widget) } }
        for tap in [tap(1), tap(2), tap(1)] { await tap.value }
        #expect(asked == [1, 2], "повторное касание той же отметки её не переключает")
        #expect(pages.widgetPayloads["w"]?.states.first?.face.title == "Отметок: 2")
    }

    @Test func createsProjectInServerFormat() async throws {
        nonisolated(unsafe) var asked: [(method: String, url: String, body: JSONValue)] = []
        StubProtocol.handler = { request in
            var body = Data()
            if let stream = request.httpBodyStream {
                stream.open()
                var buffer = [UInt8](repeating: 0, count: 4096)
                while case let count = stream.read(&buffer, maxLength: buffer.count), count > 0 { body.append(contentsOf: buffer[..<count]) }
            }
            let url = request.url!
            asked.append((request.httpMethod ?? "", url.path + (url.query().map { "?" + $0 } ?? ""), (try? JSONValue(data: body)) ?? .null))
            switch url.path {
            case "/api/v1/hosts/m/directory": return (200, "application/json", #"{"directory":"/h","parent":"/","entries":[{"kind":"directory","name":"a","path":"/h/a"},{"kind":"file","name":"b","path":"/h/b"}],"roots":["/"]}"#)
            case "/api/v1/projects": return (201, "application/json", #"{"id":"p","name":"Подкаст","kind":"standard","sources":[{"type":"local_path","hostId":"m","path":"/h/x"}]}"#)
            default: return (200, "application/json", #"{"ok":true}"#)
            }
        }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))),
                        urlSession: StubProtocol.session())
        #expect(try await api.folder("/h", on: "m").folders.map(\.path) == ["/h/a"])
        let target = ProjectSource(machine: "m", path: "/h/x")
        try await api.makeFolder(target)
        #expect(try await api.createProject("Подкаст", at: target) == Project(id: "p", name: "Подкаст", sources: [target]))
        #expect(asked.map(\.method) == ["GET", "POST", "POST"])
        #expect(asked.map(\.url) == ["/api/v1/hosts/m/directory?path=/h", "/api/v1/files/mkdir", "/api/v1/projects"])
        #expect(asked[1].body == ["hostId": "m", "path": "/h/x"])
        #expect(asked[2].body == ["name": "Подкаст", "source": ["type": "local_path", "hostId": "m", "path": "/h/x"]])
    }

    /// Ошибка папки приходит тем же 502, что и выключенный компьютер, но с кодом.
    @Test(arguments: [(502, #"{"code":"ENOENT"}"#, APIError.http(status: 502, code: "ENOENT")), (502, "<html>", .serverOffline), (503, "{}", .serverOffline)])
    func tellsFolderErrorFromOfflineComputer(status: Int, body: String, expected: APIError) async {
        StubProtocol.handler = { _ in (status, "application/json", body) }
        let api = BBAPI(server: server, sessions: keeper(MemoryStore(StoredAccess(device: device, session: session("ok", minutes: 60)))),
                        urlSession: StubProtocol.session())
        await #expect(throws: expected) { try await api.folder("/nope", on: "m") }
        // Для остальных запросов 502 по-прежнему значит, что компьютер выключен.
        await #expect(throws: APIError.serverOffline) { try await api.threads() }
    }

    @Test func keychainRoundTrip() throws {
        let store = KeychainStore(service: "SoloSystems.BBAppTests.\(UUID().uuidString)")
        defer { store.clear() }
        #expect(store.load() == nil)
        var access = StoredAccess(device: device, session: session("a", minutes: 1))
        try store.save(access)
        access.session = nil
        try store.save(access)
        #expect(store.load() == access)
        store.clear()
        #expect(store.load() == nil)
    }
}
