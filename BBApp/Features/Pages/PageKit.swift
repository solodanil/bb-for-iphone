import SwiftUI

/// Страницы, которые открываются из списка на месте чата.
enum PluginPage: Hashable {
    case today, decisions, tasks, usage, widgets
    case task(String)
}

struct PluginPageView: View {
    @Environment(AppModel.self) private var model
    let page: PluginPage
    let push: (PluginPage) -> Void
    /// Открывает чат треда.
    let open: (String) -> Void

    var body: some View {
        @Bindable var pages = model.pages
        Group {
            switch page {
            case .today: TodayView(open: open)
            case .decisions: DecisionsView(open: open)
            case .tasks: TasksView(push: push)
            case .task(let id): TaskView(id: id, push: push, open: open).fadesUnderBar()
            case .usage: UsageView()
            case .widgets: WidgetsView(open: open)
            }
        }
        .navigationBarTitleDisplayMode(.inline)
        .alert(pages.actionError ?? "", isPresented: Binding { pages.actionError != nil } set: { if !$0 { pages.actionError = nil } }) {
            Button("Понятно") {}
        }
    }
}

/// Прокрутка с отступами страницы; пока данных нет, на их месте ожидание или ошибка.
struct PageScroll<Content: View>: View {
    let isReady: Bool
    var error: APIError?
    /// Сменился, значит, и данные нужны другие.
    var key = ""
    /// `true`, если страницу потянули вниз: тогда плагин не должен отвечать из своего кэша.
    let reload: (_ isPulled: Bool) async -> Void
    @ViewBuilder let content: Content
    @Environment(\.scenePhase) private var phase

    var body: some View {
        ScrollView {
            if isReady {
                VStack(alignment: .leading, spacing: 22) {
                    if let error { Text("\(error.pageMessage), показано прежнее").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary) }
                    content
                }
                .padding(.horizontal, 20)
                .padding(.top, 14)
                .padding(.bottom, 32)
                .frame(maxWidth: .infinity, alignment: .leading)
            }
        }
        .background(BBColor.background)
        .scrollEdgeEffectHidden(true, for: .top)
        .overlay {
            if !isReady {
                if let error {
                    VStack(spacing: 16) {
                        Text(error.pageMessage).font(.bb(.body)).foregroundStyle(BBColor.secondary).multilineTextAlignment(.center)
                        Button("Повторить") { Task { await reload(true) } }.font(.bb(.body, .semibold)).foregroundStyle(BBColor.text)
                    }
                    .padding(.horizontal, 40)
                } else {
                    WorkingMark()
                }
            }
        }
        .refreshable { await reload(true) }
        .task(id: key) { await reload(false) }
        .onChange(of: phase) { old, next in if next == .active, old != .active { Task { await reload(false) } } }
    }
}

extension EnvironmentValues {
    /// Открывает список тредов.
    @Entry var showList: () -> Void = {}
}

extension View {
    /// Шапка вкладки, такая же, как у чата. Системная не подходит: пока экран едет, она теряет отступ под строку состояния, и страница прыгает.
    func pageHeader(@ViewBuilder title: @escaping () -> some View, @ViewBuilder trailing: @escaping () -> some View = { EmptyView() }) -> some View {
        safeAreaInset(edge: .top, spacing: 0) { PageHeader(title: title, trailing: trailing) }
    }

    /// Под системной шапкой лента тает так же, как в списке и чате.
    func fadesUnderBar() -> some View {
        overlay(alignment: .top) { Color.clear.frame(height: 1).fade(.top) }
    }
}

private struct PageHeader<Title: View, Trailing: View>: View {
    @Environment(\.showList) private var showList
    @ViewBuilder let title: Title
    @ViewBuilder let trailing: Trailing

    init(title: () -> Title, trailing: () -> Trailing) {
        self.title = title()
        self.trailing = trailing()
    }

    var body: some View {
        ZStack {
            title.padding(.horizontal, 60)
            HStack(spacing: 0) {
                GlassIconButton(title: "Треды", icon: "ui-menu", action: showList)
                Spacer(minLength: 0)
                trailing.buttonStyle(.plain)
            }
        }
        .frame(minHeight: 44)
        .padding(.horizontal, 16)
        .padding(.top, 4)
        .padding(.bottom, 10)
        .fade(.top)
    }
}

/// Название вкладки в шапке.
struct PageTitle: View {
    let text: String

    var body: some View {
        Text(text).font(.bb(.body, .semibold)).foregroundStyle(BBColor.text).lineLimit(1).accessibilityAddTraits(.isHeader)
    }
}

extension APIError {
    var pageMessage: String {
        if case .http(404, _) = self { "Этого плагина нет в вашем bb" } else { message }
    }
}

/// Подпись и карточка под ней. Между ними может стоять разбор: что значат цифры карточки.
struct PageGroup<Content: View>: View {
    var title: String?
    /// Мелочь справа от подписи: «сделано 2 из 5».
    var aside: String?
    var text: String?
    /// Строкам отступ сверху и снизу не нужен, а графику нужен.
    var inset: CGFloat = 0
    @ViewBuilder let content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let title {
                HStack(alignment: .firstTextBaseline, spacing: 12) {
                    Text(title).accessibilityAddTraits(.isHeader)
                    Spacer(minLength: 0)
                    if let aside { Text(aside).monospacedDigit() }
                }
                .font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
            }
            if let text { LeadText(text: text).padding(.bottom, 4) }
            VStack(spacing: 0) { content }.pageCard(vertical: inset)
        }
    }
}

extension View {
    func pageCard(vertical: CGFloat = 18) -> some View {
        padding(.horizontal, 18)
            .padding(.vertical, vertical)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background(BBColor.block, in: .rect(cornerRadius: 26, style: .continuous))
    }
}

/// Строки карточки с линиями между ними.
struct PageRows<Item: Hashable, Row: View>: View {
    let items: [Item]
    @ViewBuilder let row: (Item) -> Row

    var body: some View {
        ForEach(Array(items.enumerated()), id: \.element) { index, item in
            if index > 0 { BBColor.line.frame(height: 1) }
            row(item)
        }
    }
}

/// Первые строки карточки и кнопка, которая раскрывает остальные.
struct FoldedRows<Item: Hashable, Row: View>: View {
    let items: [Item]
    let shown: Int
    /// Подпись кнопки по числу спрятанных строк.
    let more: (Int) -> String
    @ViewBuilder let row: (Item) -> Row
    @State private var isOpen = false

    var body: some View {
        PageRows(items: isOpen ? items : Array(items.prefix(shown)), row: row)
        if items.count > shown {
            BBColor.line.frame(height: 1)
            Button { withAnimation(.smooth(duration: 0.25)) { isOpen.toggle() } } label: {
                HStack(spacing: 6) {
                    Text(isOpen ? "Свернуть" : more(items.count - shown))
                    Icon("ui-down", size: 16).rotationEffect(.degrees(isOpen ? 180 : 0))
                }
                .font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                .frame(maxWidth: .infinity, minHeight: 46)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
    }
}

/// Полоска «сколько из цели».
struct PageBar: View {
    /// От нуля до единицы.
    let share: Double
    var color = BBColor.text

    var body: some View {
        Capsule().fill(BBColor.line).frame(height: 6)
            .overlay {
                GeometryReader { box in Capsule().fill(color).frame(width: share <= 0 ? 0 : max(6, box.size.width * min(share, 1))) }
            }
    }
}

/// Строка «название, значение» высотой 50.
struct ValueRow: View {
    let title: String
    let value: String
    var opens = false

    var body: some View {
        HStack(spacing: 10) {
            Text(title).foregroundStyle(BBColor.text)
            Spacer(minLength: 8)
            Text(value).foregroundStyle(BBColor.secondary).multilineTextAlignment(.trailing)
            if opens { RowArrow() }
        }
        .font(.bb(.body))
        .padding(.vertical, 6)
        .frame(minHeight: 50)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct RowArrow: View {
    var body: some View { Icon("ui-right", size: 16).foregroundStyle(BBColor.tertiary) }
}

/// Название и подпись под ним.
struct TwoLines: View {
    let title: String
    var note: String?
    /// Красный хвост подписи: «просрочено».
    var alert: String?
    var isStruck = false

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            Text(title).font(.bb(.body, .medium))
                .strikethrough(isStruck)
                .foregroundStyle(isStruck ? BBColor.secondary : BBColor.text)
            if let line { Text(line).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary) }
        }
        .multilineTextAlignment(.leading)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var line: AttributedString? {
        guard let alert else { return note.map { AttributedString($0) } }
        var tail = AttributedString(alert)
        tail.foregroundColor = BBColor.failed
        return AttributedString(note.map { "\($0), " } ?? "") + tail
    }
}

/// Кружок сделанного: пустой или чёрный с галочкой.
struct CheckMark: View {
    let isOn: Bool

    var body: some View {
        Group {
            if isOn {
                Circle().fill(BBColor.text).overlay { Icon("glyph-check", size: 14).foregroundStyle(BBColor.background) }
            } else {
                Circle().strokeBorder(BBColor.tertiary, lineWidth: 1.5)
            }
        }
        .frame(width: 22, height: 22)
    }
}

/// Абзац страницы. Если в нём есть **важное**, остальное уходит в серый.
struct LeadText: View {
    let text: String

    var body: some View {
        Text(marked).font(.bb(.body)).lineSpacing(BBLeading.prose).textSelection(.enabled)
            .frame(maxWidth: .infinity, alignment: .leading)
    }

    private var marked: AttributedString {
        let parts = text.components(separatedBy: "**")
        // Одинокие звёздочки разметкой не считаем.
        guard parts.count > 1, !parts.count.isMultiple(of: 2) else {
            var plain = AttributedString(text)
            plain.foregroundColor = BBColor.text
            return plain
        }
        return parts.enumerated().reduce(into: AttributedString()) { result, part in
            var piece = AttributedString(part.element)
            piece.foregroundColor = part.offset.isMultiple(of: 2) ? BBColor.secondary : BBColor.text
            result += piece
        }
    }
}

/// Чёрная капсула: главное действие страницы.
struct MainButton: View {
    let title: String
    var height: CGFloat = 48
    var isBusy = false
    let action: () -> Void

    var body: some View {
        Button(action: action) { MainButtonLabel(title: title, height: height, isBusy: isBusy) }
            .buttonStyle(.plain)
            .disabled(isBusy)
    }
}

struct MainButtonLabel: View {
    let title: String
    var height: CGFloat = 48
    var isBusy = false
    @Environment(\.isEnabled) private var isEnabled

    var body: some View {
        Text(title).font(.bb(.body, .semibold))
            .foregroundStyle(BBColor.background)
            .frame(maxWidth: .infinity, minHeight: height)
            .background(BBColor.text, in: .capsule)
            .contentShape(.capsule)
            .opacity(isEnabled || isBusy ? isBusy ? 0.6 : 1 : 0.35)
    }
}

/// «День ⌄» в шапке, на стекле.
struct PillLabel: View {
    let title: String

    var body: some View {
        HStack(spacing: 6) {
            Text(title).font(.bb(.body, .medium))
            Icon("ui-down", size: 16)
        }
        .foregroundStyle(BBColor.text)
        .padding(.horizontal, 16)
        .frame(height: 44)
        .fixedSize()
        .contentShape(.capsule)
        .bbGlass(in: .capsule)
    }
}
