import QuickLook
import SwiftUI

/// Переходы из чата в другой чат и на страницы плагинов.
struct ChatRoutes {
    /// Тред и номер сообщения в нём, если ссылка вела к сообщению.
    var thread: (String, Int?) -> Void = { _, _ in }
    var project: (String) -> Void = { _ in }
    var page: (PluginPage) -> Void = { _ in }
}

extension EnvironmentValues {
    @Entry var chatRoutes = ChatRoutes()
}

/// Открывает ссылки чата: тред и файл прямо в приложении, остальное отдаёт системе.
@Observable
final class ChatLinkOpener {
    struct TextFile: Identifiable {
        let url: URL
        let text: String
        var id: URL { url }
        var isMarkdown: Bool { ["md", "markdown"].contains(url.pathExtension.lowercased()) }
    }

    var preview: URL?
    var text: TextFile?
    private(set) var isLoading = false

    func open(_ link: ChatLink, _ model: AppModel, _ routes: ChatRoutes) {
        switch link {
        case .thread(let id, let message): routes.thread(id, message)
        case .project(let id): routes.project(id)
        case .task(let key): Task { await openTask(key, model, routes) }
        case .web(let url), .system(let url): UIApplication.shared.open(url)
        case .file(let file): Task { await open(file, model) }
        }
    }

    private func openTask(_ key: String, _ model: AppModel, _ routes: ChatRoutes) async {
        if let task = model.pages.board?.tasks.first(where: { $0.key == key }) { return routes.page(.task(task.id)) }
        do {
            guard let task = try await model.task(key: key) else { return model.actionError = "Задачи \(key) больше нет" }
            routes.page(.task(task.id))
        } catch {
            model.actionError = "\(key) не открылась. \((error as? APIError)?.message ?? "")"
        }
    }

    private func open(_ file: RemoteFile, _ model: AppModel) async {
        guard !isLoading else { return }
        isLoading = true
        defer { isLoading = false }
        do {
            let url = try await model.freshCopy(of: file)
            if let words = await Self.words(url) { text = TextFile(url: url, text: words) } else { preview = url }
        } catch is CancellationError {
        } catch APIError.http(404, _) {
            model.actionError = "Файла больше нет: \(file.name)"
        } catch {
            model.actionError = "\(file.name) не открылся. \((error as? APIError)?.message ?? "")"
        }
    }

    /// Код и заметки системный просмотр показывает плохо или никак, их рисуем сами.
    @concurrent private nonisolated static func words(_ url: URL) async -> String? {
        let seen = ["html", "htm", "svg", "csv", "rtf", "pdf"]
        guard !seen.contains(url.pathExtension.lowercased()), let data = try? Data(contentsOf: url, options: .mappedIfSafe),
              data.count < 3_000_000, !data.prefix(8000).contains(0) else { return nil }
        return String(data: data, encoding: .utf8)
    }
}

extension View {
    func opensChatLinks(_ opener: ChatLinkOpener) -> some View { modifier(ChatLinkSheets(opener: opener)) }
}

private struct ChatLinkSheets: ViewModifier {
    @Bindable var opener: ChatLinkOpener

    func body(content: Content) -> some View {
        content
            .overlay {
                if opener.isLoading { WorkingMark().padding(16).background(BBColor.block, in: .rect(cornerRadius: 18, style: .continuous)) }
            }
            .quickLookPreview($opener.preview)
            .sheet(item: $opener.text) { TextFileView(file: $0) }
    }
}

private struct TextFileView: View {
    @Environment(\.dismiss) private var dismiss
    let file: ChatLinkOpener.TextFile

    var body: some View {
        NavigationStack {
            ScrollView {
                if file.isMarkdown {
                    StreamingMarkdownText(text: file.text, look: .plain).foregroundStyle(BBColor.text).padding(20)
                } else {
                    let lines = file.text.split(separator: "\n", omittingEmptySubsequences: false)
                    LazyVStack(alignment: .leading, spacing: 3) {
                        ForEach(lines.indices, id: \.self) { Text(lines[$0].isEmpty ? " " : String(lines[$0])) }
                    }
                    .font(.bbMono)
                    .foregroundStyle(BBColor.text)
                    .padding(20)
                }
            }
            .textSelection(.enabled)
            .tint(BBColor.text)
            .background(BBColor.background)
            .navigationTitle(file.url.lastPathComponent)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Закрыть") { dismiss() } }
                ToolbarItem(placement: .primaryAction) { ShareLink(item: file.url) }
            }
        }
        .tint(BBColor.text)
    }
}
