import SwiftUI
import WebKit

/// Карточка в ленте. Страница живёт, пока карточка рядом с экраном или в ней что-то начали, дальше остаётся пустое место той же высоты.
struct CardView: View {
    @Environment(AppModel.self) private var model
    @Environment(CardDesk.self) private var desk
    @Environment(\.colorScheme) private var scheme
    @Environment(\.dynamicTypeSize) private var typeSize
    let block: CardBlock
    let message: String

    @State private var page: CardPage?
    @State private var isNear = false
    @State private var latest = Latest()
    @State private var plain: String?
    @State private var hasFailed = false
    /// Ссылка, нажатая в открытой схеме: откроется, когда схема закроется.
    @State private var link: URL?

    /// Страница читает блок сама, когда ей пора рисовать, поэтому он лежит отдельно от вида.
    private final class Latest { var block: CardBlock? }

    var body: some View {
        content
            .frame(maxWidth: .infinity, alignment: .leading)
            .onGeometryChange(for: Bool.self) { geometry in
                guard let screen = geometry.bounds(of: .scrollView(axis: .vertical)) else { return true }
                return screen.insetBy(dx: 0, dy: -screen.height * 1.2).intersects(CGRect(origin: .zero, size: geometry.size))
            } action: { isNear = $0 }
            .growsAboveScreen()
            .onChange(of: isNear, initial: true) { mount() }
            .onChange(of: page?.isTouched) { mount() }
            .onChange(of: block, initial: true) {
                latest.block = block
                page?.show()
            }
            .onChange(of: look) { page?.apply(look) }
            .onChange(of: page?.problem) { _, problem in if problem != nil { Task { await fallBack() } } }
            .fullScreenCover(isPresented: Binding { page?.isExpanded == true } set: { _ in }) {
                if let page {
                    CardSurface(page: page, isActive: page.isExpanded)
                        .ignoresSafeArea()
                        .background(BBColor.background)
                        .environment(\.colorScheme, scheme)
                }
            }
            .fullScreenCover(item: Binding { page?.diagram } set: { page?.diagram = $0 }) {
                if let link { page?.open(link) }
                link = nil
            } content: { diagram in
                DiagramView(diagram: diagram) { link = $0 }
            }
    }

    @ViewBuilder private var content: some View {
        if let plain {
            StreamingMarkdownText(text: plain, look: .plain).foregroundStyle(BBColor.text).textSelection(.enabled)
        } else if hasFailed {
            HStack(spacing: 14) {
                Text(page?.problem?.nonEmpty.map { "Карточка не открылась: \($0)" } ?? "Карточка не открылась").foregroundStyle(BBColor.secondary)
                Button("Повторить") { retry() }.foregroundStyle(BBColor.text)
            }
            .buttonStyle(.plain)
            .font(.bb(.subheadline))
        } else {
            let height = page?.height ?? CardHeights[key]
            ZStack(alignment: .topLeading) {
                if page?.height == nil { BBColor.block.clipShape(.rect(cornerRadius: 16, style: .continuous)) }
                if let page { CardSurface(page: page, isActive: !page.isExpanded).opacity(page.height == nil ? 0 : 1) }
            }
            .frame(height: height ?? 140)
        }
    }

    private var thread: String { model.timeline?.threadId ?? "" }
    private var key: String { "\(message)#\(block.key)" }

    private var look: CardPage.Look {
        // Размер шрифта карточки растёт вместе с системным, как и остальной текст.
        let traits = UITraitCollection(preferredContentSizeCategory: UIContentSizeCategory(typeSize))
        return CardPage.Look(isDark: scheme == .dark, scale: UIFontMetrics.default.scaledValue(for: 17, compatibleWith: traits) / 17)
    }

    private func mount() {
        guard isNear else {
            if page?.isExpanded != true, page?.diagram == nil, page?.problem == nil, page?.isTouched != true { page = nil }
            return
        }
        guard page == nil, plain == nil, !hasFailed else { return }
        latest.block = block
        page = CardPage(key: key, thread: thread, message: message, look: look, service: model.cards, desk: desk) { [latest, block] in latest.block ?? block }
    }

    /// Нарисовать не вышло: показываем то же обычным текстом, а без сети предлагаем повторить.
    private func fallBack() async {
        let source = switch block {
        case .fence(let language, let code, _, _): "```\(language)\n\(code)\n```"
        case .directive(_, _, let source): source
        }
        if block.needsPlugin, let text = await model.cards.markdown(source, thread: thread) { plain = text } else { hasFailed = true }
    }

    private func retry() {
        hasFailed = false
        page = nil
        mount()
    }
}

/// Место, где стоит страница карточки: в ленте или на весь экран. Сама страница одна и переезжает между ними.
private struct CardSurface: UIViewRepresentable {
    let page: CardPage
    let isActive: Bool

    func makeUIView(context: Context) -> UIView {
        let view = UIView()
        view.clipsToBounds = true
        return view
    }

    func updateUIView(_ view: UIView, context: Context) {
        guard isActive, page.web.superview !== view else { return }
        page.web.frame = view.bounds
        page.web.autoresizingMask = [.flexibleWidth, .flexibleHeight]
        view.addSubview(page.web)
    }
}

/// Задача из плагина «Задачи», на которую сослался агент.
struct TaskCard: View {
    @Environment(AppModel.self) private var model
    @Environment(\.chatRoutes) private var routes
    let key: String
    let title: String?
    @State private var loaded: TaskItem?

    var body: some View {
        let task = model.pages.board?.tasks.first { $0.key == key } ?? loaded
        Button { if let task { routes.page(.task(task.id)) } } label: {
            HStack(spacing: 12) {
                if let task { TaskStatusMark(status: task.status).accessibilityHidden(true) } else { Icon("ui-tasks", size: 22).foregroundStyle(BBColor.secondary) }
                VStack(alignment: .leading, spacing: 2) {
                    Text(task?.title ?? title ?? key).font(.bb(.body)).foregroundStyle(BBColor.text).lineLimit(2).multilineTextAlignment(.leading)
                    Text(task.map { "\(key), \($0.status.title.lowercased())" } ?? key).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                }
                Spacer(minLength: 0)
                if let task { TaskPriorityMark(priority: task.priority) }
                if task != nil { Icon("ui-right", size: 18).foregroundStyle(BBColor.tertiary) }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 13)
            .background(BBColor.block, in: .rect(cornerRadius: 20, style: .continuous))
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .disabled(task == nil)
        .task(id: key) { if task == nil { loaded = try? await model.task(key: key) } }
    }
}
