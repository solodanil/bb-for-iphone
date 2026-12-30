import SwiftUI
import UniformTypeIdentifiers
import WebKit

/// Карточки открытой ленты и поле ввода под ней: ответ, выбранный в карточке, пишется в черновик.
@Observable
final class CardDesk {
    @ObservationIgnored var draft = ""
    @ObservationIgnored var write: (String) -> Void = { _ in }
    @ObservationIgnored var focus: () -> Void = {}
    @ObservationIgnored var send: (String) -> Void = { _ in }
    @ObservationIgnored var open: (ChatLink) -> Void = { _ in }
    @ObservationIgnored private let pages = NSHashTable<CardPage>.weakObjects()
    /// Карточки, которых касались, последняя в конце.
    @ObservationIgnored private var touched: [Touched] = []
    /// Страница занимает десятки мегабайт, поэтому вдали от экрана живут только несколько последних.
    static let touchedLimit = 4

    private struct Touched { weak var page: CardPage? }

    func touch(_ page: CardPage) {
        touched = touched.filter { $0.page != nil && $0.page !== page } + [Touched(page: page)]
        page.isTouched = true
        if touched.count > Self.touchedLimit { touched.removeFirst().page?.isTouched = false }
    }

    func add(_ page: CardPage) { pages.add(page) }

    func draftChanged(_ text: String) {
        guard text != draft else { return }
        draft = text
        for page in pages.allObjects { page.run("bbCard.draft(value)", ["value": text]) }
    }

    /// Сообщение ушло вместе с ответами карточек.
    func submitted() {
        draft = ""
        for page in pages.allObjects { page.run("bbCard.submitted()") }
    }

    func conversationChanged() { for page in pages.allObjects { page.run("bbCard.conversationChanged()") } }
}

/// Одна карточка: страница из ресурсов приложения, в которой рисует плагин bb.
@Observable
final class CardPage: NSObject {
    struct Look: Equatable {
        let isDark: Bool
        let scale: Double
    }

    let key: String
    private var size = CardHeight()
    var height: CGFloat? { size.shown }
    /// Внутри карточки открылось окно, ему нужен весь экран.
    private(set) var isExpanded = false
    private(set) var problem: String?
    /// В карточке что-то нажали или ввели: закрыть страницу значило бы это потерять.
    fileprivate(set) var isTouched = false
    /// Схема, которую открыли на весь экран.
    var diagram: Diagram?

    @ObservationIgnored let web: WKWebView
    @ObservationIgnored private let block: () -> CardBlock
    @ObservationIgnored private let thread: String
    @ObservationIgnored private let message: String
    @ObservationIgnored private let service: CardService
    @ObservationIgnored private let desk: CardDesk
    @ObservationIgnored private var look: Look
    @ObservationIgnored private var isReady = false
    @ObservationIgnored private var settling: Task<Void, Never>?
    /// До этого времени страница агента молчит: иначе её скрипт засыпал бы вопросами.
    @ObservationIgnored private var refusedUntil = Date.distantPast

    init(key: String, thread: String, message: String, look: Look, service: CardService, desk: CardDesk, block: @escaping () -> CardBlock) {
        self.key = key
        self.thread = thread
        self.message = message
        self.look = look
        self.service = service
        self.desk = desk
        self.block = block
        let configuration = WKWebViewConfiguration()
        configuration.setURLSchemeHandler(CardScheme(service: service), forURLScheme: CardScheme.name)
        configuration.allowsInlineMediaPlayback = true
        web = WKWebView(frame: .zero, configuration: configuration)
        super.init()
        configuration.userContentController.addScriptMessageHandler(CardMessages(page: self), contentWorld: .page, name: "bb")
        web.isOpaque = false
        web.backgroundColor = .clear
        web.scrollView.backgroundColor = .clear
        web.scrollView.isScrollEnabled = false
        web.scrollView.contentInsetAdjustmentBehavior = .never
        web.allowsLinkPreview = false
        web.navigationDelegate = self
        web.uiDelegate = self
        // Касания внутри страницы агента самой карточке не видны, поэтому за ними следит приложение.
        let tap = UITapGestureRecognizer(target: self, action: #selector(touch))
        tap.cancelsTouchesInView = false
        tap.delegate = self
        web.addGestureRecognizer(tap)
        #if DEBUG
        web.isInspectable = true
        #endif
        desk.add(self)
        load()
    }

    private func load() {
        isReady = false
        size.load(expecting: height ?? CardHeights[key])
        web.load(URLRequest(url: URL(string: "\(CardScheme.name)://app/card.html")!))
    }

    func run(_ script: String, _ arguments: [String: Any] = [:]) {
        guard isReady else { return }
        web.callAsyncJavaScript(script, arguments: arguments, in: nil, in: .page)
    }

    func apply(_ next: Look) {
        guard next != look else { return }
        look = next
        showLook()
    }

    private func showLook() { run("bbCard.look(value)", ["value": ["dark": look.isDark, "scale": look.scale]]) }

    /// Показывает карточку заново: ответ дописался или страница перезапустилась.
    func show() {
        guard isReady else { return }
        let block = block()
        Task {
            do {
                let plugin = block.needsPlugin ? try await service.cardPlugin() : nil
                let card: JSONValue = [
                    "key": .string(key), "threadId": .string(thread), "messageId": .string(message), "draft": .string(desk.draft), "block": block.json,
                    "height": CardHeights[key].map { .double(Double($0)) } ?? .null,
                    "plugin": plugin.map { ["id": .string(CardPlugin.id), "js": .string($0.js), "css": $0.css.map { .string($0) } ?? .null] } ?? .null,
                ]
                run("bbCard.show(card)", ["card": card.foundation])
            } catch {
                fail((error as? APIError)?.message ?? error.localizedDescription)
            }
        }
    }

    @objc private func touch() {
        // В схему ничего не введёшь.
        if case .fence("mermaid", _, _, _) = block() { return }
        desk.touch(self)
    }

    private func fail(_ message: String) { problem = message }

    fileprivate func receive(_ type: String, _ body: [String: Any]) async throws -> Any? {
        switch type {
        case "ready":
            isReady = true
            showLook()
            show()
        case "height":
            guard !isExpanded, let next = (body["height"] as? NSNumber)?.doubleValue, next > 0 else { break }
            resize(to: next)
        case "expand":
            var transaction = Transaction()
            transaction.disablesAnimations = true
            withTransaction(transaction) { isExpanded = body["on"] as? Bool ?? false }
        case "diagram": if !isExpanded { diagram = Diagram(body) }
        case "draft":
            guard let text = body["text"] as? String else { break }
            desk.write(text)
        case "input": touch()
        case "focus": desk.focus()
        case "send": if let text = body["text"] as? String { desk.send(text) }
        case "copy": UIPasteboard.general.string = body["text"] as? String
        case "openUrl":
            guard let url = (body["url"] as? String).flatMap(URL.init(string:)) else { break }
            if body["asks"] as? Bool == true { ask(url) } else { open(url) }
        case "openThread": if let id = body["threadId"] as? String { desk.open(.thread(id, message: nil)) }
        case "openFile": if let file = (body["target"] as? [String: Any]).flatMap(file) { desk.open(.file(file)) }
        case "save": try save(body)
        case "failed": fail(body["message"] as? String ?? "")
        default: return try await service.answer(type, body)
        }
        return nil
    }

    private func resize(to next: CGFloat) {
        guard size.report(next) else {
            settling?.cancel()
            settling = nil
            return remember()
        }
        guard settling == nil else { return }
        settling = Task { [weak self] in
            guard (try? await Task.sleep(for: CardHeight.patience)) != nil, let self else { return }
            settling = nil
            size.settle()
            remember()
        }
    }

    private func remember() { if height != CardHeights[key] { CardHeights[key] = height } }

    private func file(_ target: [String: Any]) -> RemoteFile? {
        guard let path = target["path"] as? String else { return nil }
        return switch target["kind"] as? String {
        case "thread-storage": RemoteFile(place: .storage(target["threadId"] as? String ?? thread), path: path)
        case "workspace": (target["environmentId"] as? String).map { RemoteFile(place: .workspace($0), path: path) }
        case "host": RemoteFile(place: .thread(thread), path: path)
        default: nil
        }
    }

    func open(_ url: URL) {
        guard let link = ChatLink(url, thread: thread, environment: nil, server: nil) else { return }
        desk.open(link)
    }

    /// HTML агента может попросить открыть ссылку сам, без касания: решает человек, и адрес он видит целиком.
    private func ask(_ url: URL) {
        guard Self.isWeb(url), refusedUntil < .now, let top, !(top is UIAlertController) else { return }
        let question = UIAlertController(title: "Открыть ссылку?", message: url.absoluteString, preferredStyle: .alert)
        question.addAction(UIAlertAction(title: "Отмена", style: .cancel) { [weak self] _ in self?.refusedUntil = .now.addingTimeInterval(5) })
        question.addAction(UIAlertAction(title: "Открыть", style: .default) { [weak self] _ in self?.open(url) })
        top.present(question, animated: true)
    }

    static func isWeb(_ url: URL) -> Bool { ["http", "https"].contains(url.scheme?.lowercased()) && url.host()?.isEmpty == false }

    private var top: UIViewController? {
        var top = web.window?.rootViewController
        while let next = top?.presentedViewController { top = next }
        return top
    }

    /// Файл, который собрала сама карточка: таблица или картинка графика.
    private func save(_ body: [String: Any]) throws {
        guard let name = body["name"] as? String, let data = (body["data"] as? String).flatMap({ Data(base64Encoded: $0) }) else { return }
        let safe = String(name.map { $0 == "/" || $0 == ":" ? "_" : $0 }.suffix(100))
        let file = URL.temporaryDirectory.appending(path: safe.isEmpty ? "file" : safe)
        try data.write(to: file, options: .atomic)
        let sheet = UIActivityViewController(activityItems: [file], applicationActivities: nil)
        sheet.popoverPresentationController?.sourceView = web
        top?.present(sheet, animated: true)
    }
}

extension CardPage: UIGestureRecognizerDelegate {
    func gestureRecognizer(_ gesture: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { true }
}

extension CardPage: WKNavigationDelegate, WKUIDelegate {
    func webView(_ webView: WKWebView, decidePolicyFor action: WKNavigationAction) async -> WKNavigationActionPolicy {
        guard let url = action.request.url else { return .cancel }
        let isInside = url.scheme == CardScheme.name || url.scheme == "about"
        // Рамка внутри карточки может грузить своё, но уйти с самой страницы нельзя: ссылку откроет приложение.
        if action.targetFrame?.isMainFrame == false, action.navigationType != .linkActivated { return .allow }
        if isInside { return .allow }
        if action.navigationType == .linkActivated { follow(url, action) }
        return .cancel
    }

    func webView(_ webView: WKWebView, createWebViewWith configuration: WKWebViewConfiguration, for action: WKNavigationAction, windowFeatures: WKWindowFeatures) -> WKWebView? {
        if let url = action.request.url { follow(url, action) }
        return nil
    }

    /// Скрипт в рамке умеет нажать ссылку сам, и для WebKit это неотличимо от касания.
    private func follow(_ url: URL, _ action: WKNavigationAction) {
        if action.sourceFrame.isMainFrame { open(url) } else { ask(url) }
    }

    func webView(_ webView: WKWebView, didFail navigation: WKNavigation!, withError error: Error) { fail(error.localizedDescription) }
    func webView(_ webView: WKWebView, didFailProvisionalNavigation navigation: WKNavigation!, withError error: Error) { fail(error.localizedDescription) }

    /// Система забрала память у страницы: рисуем её заново, выбранное карточка помнит сама.
    func webViewWebContentProcessDidTerminate(_ webView: WKWebView) {
        isExpanded = false
        isTouched = false
        load()
    }
}

/// WebKit держит обработчик сильной ссылкой, поэтому сама карточка в нём слабая.
private final class CardMessages: NSObject, WKScriptMessageHandlerWithReply {
    weak var page: CardPage?
    init(page: CardPage) { self.page = page }

    func userContentController(_ controller: WKUserContentController, didReceive message: WKScriptMessage) async -> (Any?, String?) {
        // HTML от агента живёт во вложенной рамке. К серверу она обращаться не может, только сама карточка.
        guard message.frameInfo.isMainFrame, let page, let body = message.body as? [String: Any], let type = body["type"] as? String else { return (nil, "Нет доступа") }
        do { return (try await page.receive(type, body), nil) } catch {
            return (nil, (error as? APIError)?.message ?? error.localizedDescription)
        }
    }
}

/// Адреса bb-card://app/…: страница лежит в приложении, код плагина приходит с сервера.
private final class CardScheme: NSObject, WKURLSchemeHandler {
    static let name = "bb-card"
    private let service: CardService
    private var running: [ObjectIdentifier: Task<Void, Never>] = [:]

    init(service: CardService) { self.service = service }

    func webView(_ webView: WKWebView, start task: WKURLSchemeTask) {
        let id = ObjectIdentifier(task)
        running[id] = Task { [service] in
            guard let url = task.request.url else { return }
            let result: Result<Data, Error>
            do { result = .success(try await Self.data(url, service)) } catch { result = .failure(error) }
            // После остановки обращаться к задаче нельзя: WebKit бросит исключение.
            guard !Task.isCancelled else { return }
            running[id] = nil
            switch result {
            case .success(let data):
                let type = ["html": "text/html", "js": "text/javascript", "css": "text/css"][url.pathExtension] ?? "application/octet-stream"
                let headers = ["Content-Type": type + "; charset=utf-8", "Content-Length": String(data.count)]
                task.didReceive(HTTPURLResponse(url: url, statusCode: 200, httpVersion: "HTTP/1.1", headerFields: headers)!)
                task.didReceive(data)
                task.didFinish()
            case .failure(let error): task.didFailWithError(error)
            }
        }
    }

    func webView(_ webView: WKWebView, stop task: WKURLSchemeTask) { running.removeValue(forKey: ObjectIdentifier(task))?.cancel() }

    private static func data(_ url: URL, _ service: CardService) async throws -> Data {
        if url.path.hasPrefix("/api/v1/plugin-app-assets/") { return try await service.asset(url.path) }
        let name = url.deletingPathExtension().lastPathComponent
        guard ["card", "agentic", "mermaid"].contains(name), let file = Bundle.main.url(forResource: name, withExtension: url.pathExtension) else { throw URLError(.fileDoesNotExist) }
        return try Data(contentsOf: file, options: .mappedIfSafe)
    }
}
