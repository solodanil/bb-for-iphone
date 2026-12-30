import SwiftUI

struct ThreadListView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.scenePhase) private var phase
    @AppStorage("list.toggled") private var savedToggles = ""
    /// Не @AppStorage: с ним строки списка появляются и исчезают без анимации.
    @State private var showsUsage = UserDefaults.standard.object(forKey: Self.usageKey) as? Bool ?? true
    private static let usageKey = "list.usage.open"
    @Binding var isSearching: Bool
    @Binding var revealed: String?
    @State private var sheet: Sheet?
    @State private var assembled = Assembled()
    @Environment(\.isCovered) private var isCovered

    /// Последние собранные строки. Класс, чтобы запись во время сборки экрана не вызывала новую.
    private final class Assembled { var rows: [ThreadListRow]? }

    let open: (ThreadSummary) -> Void
    let showChat: () -> Void
    let startNew: () -> Void
    let show: (PluginPage) -> Void

    enum Sheet: String, Identifiable {
        case archive, settings
        var id: String { rawValue }
    }

    var body: some View {
        if isSearching {
            SearchView(open: { isSearching = false; open($0) }, close: { isSearching = false })
        } else {
            ScrollViewReader { proxy in
                list.onChange(of: revealed, initial: true) { reveal(proxy) }
            }
                .sheet(item: $sheet) { sheet in
                    switch sheet {
                    case .archive: ArchiveView { self.sheet = nil; open($0) }
                    case .settings: SettingsView()
                    }
                }
        }
    }

    private var toggled: Set<String> { Set(savedToggles.split(separator: "\n").map(String.init)) }

    private func toggle(_ key: String) {
        var next = toggled
        if next.remove(key) == nil { next.insert(key) }
        withAnimation(.smooth(duration: 0.25)) { savedToggles = next.sorted().joined(separator: "\n") }
    }

    /// Раскрывает проект вместе с папками над ним.
    private func reveal(_ proxy: ScrollViewProxy) {
        guard let key = revealed else { return }
        revealed = nil
        savedToggles = toggled.union(model.folders?.chain(key) ?? [key]).sorted().joined(separator: "\n")
        Task {
            // Новым строкам нужен кадр, чтобы попасть в список.
            try? await Task.sleep(for: .milliseconds(50))
            withAnimation(.smooth(duration: 0.3)) { proxy.scrollTo(key, anchor: UnitPoint(x: 0.5, y: 0.2)) }
        }
    }

    /// Под открытым чатом список не виден, а треды меняются каждую секунду: остаются прежние строки. Свайп к списку соберёт их заново.
    private var rows: [ThreadListRow] {
        if isCovered, let rows = assembled.rows { return rows }
        let rows = ThreadTree(threads: model.threads, projects: model.projects, folders: model.folders, toggled: toggled).rows()
        // До первого ответа сервера список ещё собирается по частям.
        assembled.rows = model.hasLoadedList ? rows : nil
        return rows
    }

    private var list: some View {
        let rows = rows
        return List {
            Group {
                pageRow("Сегодня", icon: "ui-today", page: .today).padding(.top, 8)
                pageRow("Решения", icon: "ui-decide", page: .decisions)
                pageRow("Задачи", icon: "ui-tasks", page: .tasks)
                // Полоски лежат отдельной строкой: если менять высоту самой строки «Расход», список сдвигает кольцо во время анимации.
                usageRow
                if showsUsage { usageBars }
                Color.clear.frame(height: 18).accessibilityHidden(true)
                ForEach(rows) { rowView($0) }
            }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        // Накопившееся под чатом встаёт сразу, а не едет на глазах.
        .transaction(value: isCovered) { $0.animation = nil }
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .contentMargins(.bottom, 96, for: .scrollContent)
        .overlay { placeholder }
        .scrollEdgeEffectHidden(true, for: .all)
        .dissolvesAtEdges()
        .safeAreaInset(edge: .top, spacing: 0) {
            // Без шапки: кнопки плавают над списком.
            VStack(alignment: .leading, spacing: 0) {
                Color.clear.frame(height: 4)
                offline
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            // Висят сразу под этой полосой, поэтому плашка «нет сети» сдвигает и их.
            .overlay(alignment: .bottomTrailing) { controls.alignmentGuide(.bottom) { $0[.top] - 12 } }
        }
        .overlay(alignment: .bottomTrailing) { newThreadButton }
        .task(id: phase) {
            while phase == .active, !Task.isCancelled {
                await model.pages.loadLimits(maxAge: 5 * 60)
                try? await Task.sleep(for: .seconds(60))
            }
        }
        .refreshable { await model.reloadList() }
        .gesture(RowSwipeGuard())
        // Кнопки назад нет, есть свайп; с VoiceOver в чат возвращает жест «назад».
        .accessibilityAction(.escape, showChat)
    }

    private var controls: some View {
        HStack(spacing: 0) {
            Button { isSearching = true } label: { headerIcon("ui-search") }.accessibilityLabel("Поиск")
            menu
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 4)
        .bbGlass(in: .capsule)
        .padding(.trailing, 16)
    }

    /// Страницы, которые открывают чаще всего, стоят крупно в начале списка и прокручиваются вместе с ним.
    private func pageRow(_ title: String, icon: String, page: PluginPage) -> some View {
        Button { show(page) } label: {
            HStack(spacing: 14) {
                Icon(icon, size: 26)
                Text(title).font(.bb(.title3, .semibold))
            }
            .foregroundStyle(BBColor.text)
            .padding(.horizontal, 20)
            .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(RowButtonStyle())
    }

    private func headerIcon(_ name: String) -> some View {
        Icon(name).foregroundStyle(BBColor.text).frame(width: 41, height: 44).contentShape(.rect)
    }

    private var menu: some View {
        Menu {
            Button { show(.usage) } label: { Label("Расход", image: "ui-usage") }
            Button { show(.widgets) } label: { Label("Виджеты", image: "ui-widgets") }
            Button { sheet = .archive } label: { Label("Архив", image: "ui-archive") }
            Button { sheet = .settings } label: { Label("Настройки", image: "ui-gear") }
        } label: { headerIcon("ui-dots") }
            .menuOrder(.fixed)
            .accessibilityLabel("Ещё")
    }

    private var newThreadButton: some View {
        Button(action: startNew) {
            HStack(spacing: 9) {
                Icon("ui-new", size: 22)
                Text("Новый тред").font(.bb(.body, .semibold))
            }
            .foregroundStyle(.white)
            .padding(.leading, 21)
            .padding(.trailing, 22)
            .frame(height: 56)
            .contentShape(.capsule)
            .bbGlass(in: .capsule, tint: BBColor.action)
        }
        .buttonStyle(.plain)
        .padding(.trailing, 22)
        .padding(.bottom, 2)
    }

    /// Лимиты Claude: нажатие разворачивает полоски, в свёрнутой строке остаются проценты. Страница расхода открывается из меню.
    private var usageRow: some View {
        TimelineView(.everyMinute) { context in
            let rings = rings(at: context.date)
            Button(action: toggleUsage) { UsageRow(rings: rings, isOpen: showsUsage) }
                .buttonStyle(RowButtonStyle())
                .accessibilityLabel("Расход, лимиты Claude")
                .accessibilityValue("\(rings.spoken). \(showsUsage ? "Раскрыто" : "Свёрнуто")")
        }
    }

    private var usageBars: some View {
        TimelineView(.everyMinute) { context in
            UsageBars(rings: rings(at: context.date))
                .contentShape(.rect)
                .onTapGesture(perform: toggleUsage)
                .accessibilityElement(children: .combine)
        }
    }

    private func rings(at date: Date) -> UsageRings { UsageRings(model.pages.limits ?? [], loadedAt: model.pages.limitsLoadedAt, now: date) }

    private func toggleUsage() {
        withAnimation(.smooth(duration: 0.25)) { showsUsage.toggle() }
        UserDefaults.standard.set(showsUsage, forKey: Self.usageKey)
    }

    @ViewBuilder private func rowView(_ row: ThreadListRow) -> some View {
        switch row.kind {
        case .section(let title, let isOpen):
            Button { toggle(row.id) } label: {
                HStack(spacing: 6) {
                    Text(title).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                    Icon("ui-down", size: 16).foregroundStyle(BBColor.tertiary).rotationEffect(.degrees(isOpen ? 0 : -90))
                }
                .padding(.horizontal, 20)
                .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(RowButtonStyle())
            .accessibilityAddTraits(.isHeader)
            .accessibilityValue(isOpen ? "Раскрыто" : "Свёрнуто")
        case .caption(let title):
            Text(title).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                .padding(.leading, 20).padding(.top, 14).padding(.bottom, 6)
                .accessibilityAddTraits(.isHeader)
        case .thread(let thread, let project, let art, let mark):
            Button { open(thread) } label: { ThreadRow(title: thread.title, project: project, art: art, mark: mark, depth: row.depth) }
                .buttonStyle(RowButtonStyle())
                // Влево список уезжает к чату, поэтому действие живёт на свайпе вправо.
                .swipeActions(edge: .leading) {
                    Button { model.archive(thread) } label: { Label("В архив", image: "ui-archive") }.tint(BBColor.secondary)
                }
                .contextMenu { ThreadActions(thread: thread) }
        case .node(let title, let art, let count, let mark, let isOpen):
            Button { toggle(row.id) } label: { NodeRow(title: title, art: art, count: count, mark: mark, isOpen: isOpen, depth: row.depth) }
                .buttonStyle(RowButtonStyle())
                .accessibilityValue(isOpen ? "Раскрыто" : "Свёрнуто")
        case .fold(let title, _):
            Button { toggle(row.id) } label: {
                Text(title).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                    .padding(.leading, 54 + CGFloat(row.depth) * 26)
                    .frame(maxWidth: .infinity, minHeight: 38, alignment: .leading)
                    .contentShape(.rect)
            }
            .buttonStyle(RowButtonStyle())
        }
    }

    @ViewBuilder private var placeholder: some View {
        if !isCovered, model.threads.isEmpty {
            if model.hasLoadedList {
                VStack(spacing: 6) {
                    Text("Тредов пока нет").font(.bb(.title2, .semibold)).foregroundStyle(BBColor.text)
                    Text("Напишите, что нужно сделать, и агент возьмётся за работу").font(.bb(.body)).foregroundStyle(BBColor.secondary)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 50)
            } else if let error = model.listError {
                VStack(spacing: 16) {
                    Text(error.message).font(.bb(.body)).foregroundStyle(BBColor.secondary)
                    Button("Повторить") { model.refreshList(withProjects: true) }.font(.bb(.body, .semibold)).foregroundStyle(BBColor.text)
                }
            } else {
                WorkingMark()
            }
        }
    }

    @ViewBuilder private var offline: some View {
        if let error = model.listError, !model.threads.isEmpty {
            HStack(spacing: 10) {
                Icon("glyph-offline", size: 22)
                Text(error.message + (model.listUpdatedAt.map { ", список на \($0.formatted(date: .omitted, time: .shortened))" } ?? ""))
                    .font(.bb(.subheadline))
            }
            .foregroundStyle(BBColor.secondary)
            .padding(.horizontal, 20)
            .padding(.top, 4)
            .padding(.bottom, 14)
        }
    }
}

struct RowButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label.background(configuration.isPressed ? BBColor.bubble : .clear)
    }
}

struct ArtView: View {
    @Environment(AppModel.self) private var model
    let art: ThreadListRow.Art
    var size: CGFloat = 22

    var body: some View {
        Group {
            switch art {
            case .glyph(let name, let color):
                Image(UIImage(named: "glyph-" + name) == nil ? "glyph-folder" : "glyph-" + name).resizable().scaledToFit()
                    .foregroundStyle(BBColor.folder(color))
            case .logo(let key):
                if let image = model.logos[key] {
                    Image(uiImage: image).resizable().interpolation(.high).scaledToFit()
                        // Цвет нужен только знаку без своих цветов, углы скругляем только картинке.
                        .foregroundStyle(BBColor.text)
                        .clipShape(.rect(cornerRadius: image.isTemplate ? 0 : size / 4, style: .continuous))
                } else {
                    Image("glyph-folder").resizable().foregroundStyle(BBColor.secondary)
                }
            case .provider(let id):
                if UIImage(named: "provider-" + id) != nil {
                    Image("provider-" + id).resizable().scaledToFit().padding(2)
                        .foregroundStyle(id == "claude-code" ? BBColor.claude : BBColor.text)
                } else if let (image, logo) = model.agentLogos[id] {
                    Image(uiImage: image).resizable().interpolation(.high).scaledToFit().padding(2)
                        .foregroundStyle(logo.tint)
                } else {
                    Image("glyph-message").resizable().foregroundStyle(BBColor.secondary)
                }
            case .dot(let color):
                Circle().fill(BBColor.folder(color)).frame(width: 8, height: 8)
            }
        }
        .frame(width: size, height: size)
        .accessibilityHidden(true)
    }
}

private extension AgentLogo {
    var tint: Color {
        guard let any = light ?? dark else { return BBColor.text }
        return .solo(light: light ?? any, dark: dark ?? any)
    }
}

struct ThreadRow: View {
    let title: String
    let project: String?
    let art: ThreadListRow.Art
    let mark: ThreadListRow.Mark
    var depth = 0

    var body: some View {
        HStack(spacing: 12) {
            ArtView(art: art)
            Text(title)
                .font(.bb(.body, mark == .unread ? .semibold : .regular))
                .foregroundStyle(BBColor.text)
                .lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let project {
                AtMost(width: 110) { Text(project).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).lineLimit(1) }
            }
            MarkView(mark: mark)
        }
        .padding(.leading, 20 + CGFloat(depth) * 26)
        .padding(.trailing, 20)
        .frame(minHeight: 44)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// По ширине содержимого, но не шире предела. `frame(maxWidth:)` короткому имени отдал бы весь предел, а с `fixedSize` длинное вылезает за край.
private nonisolated struct AtMost: Layout {
    let width: CGFloat

    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize { subviews.first?.sizeThatFits(offer) ?? .zero }

    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) { subviews.first?.place(at: bounds.origin, proposal: offer) }

    private var offer: ProposedViewSize { ProposedViewSize(width: width, height: nil) }
}

private struct NodeRow: View {
    let title: String
    let art: ThreadListRow.Art
    let count: Int
    let mark: ThreadListRow.Mark
    let isOpen: Bool
    let depth: Int

    var body: some View {
        HStack(spacing: 10) {
            Icon("ui-right", size: 16).foregroundStyle(BBColor.tertiary).rotationEffect(.degrees(isOpen ? 90 : 0))
            ArtView(art: art)
            HStack(spacing: 8) {
                Text(title).font(.bb(.body)).foregroundStyle(BBColor.text).lineLimit(1)
                if count > 0 { Text("\(count)").font(.bb(.subheadline)).foregroundStyle(BBColor.tertiary) }
            }
            Spacer(minLength: 8)
            MarkView(mark: mark)
        }
        .padding(.leading, 20 + CGFloat(depth) * 26)
        .padding(.trailing, 20)
        .frame(minHeight: 44)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

struct MarkView: View {
    let mark: ThreadListRow.Mark

    var body: some View {
        switch mark {
        case .waiting: WaitingMark()
        case .working: WorkingMark()
        case .failed: FailedMark()
        case .unread: UnreadMark()
        case .age(let date):
            TimelineView(.everyMinute) { _ in
                Text(shortAge(since: date)).font(.bb(.subheadline)).monospacedDigit().foregroundStyle(BBColor.tertiary).lineLimit(1).fixedSize()
            }
        case .none: EmptyView()
        }
    }
}

private struct UsageRow: View {
    let rings: UsageRings
    let isOpen: Bool

    var body: some View {
        HStack(spacing: 14) {
            UsageMark(rings: rings, size: 26)
            HStack(spacing: 6) {
                Text("Расход").font(.bb(.title3, .semibold))
                Icon("ui-down", size: 16).foregroundStyle(BBColor.tertiary).rotationEffect(.degrees(isOpen ? 0 : -90))
            }
            Spacer(minLength: 0)
            HStack(spacing: 14) {
                share("5 ч", rings.session)
                share("нед", rings.week)
            }
            .opacity(isOpen ? 0 : 1)
        }
        .foregroundStyle(BBColor.text)
        .lineLimit(1)
        .padding(.horizontal, 20)
        .frame(maxWidth: .infinity, minHeight: 52, alignment: .leading)
        .contentShape(.rect)
    }

    @ViewBuilder private func share(_ title: String, _ ring: UsageRings.Ring?) -> some View {
        if let ring {
            HStack(spacing: 5) {
                Text(title).foregroundStyle(BBColor.secondary)
                UsagePercent(ring: ring)
            }
            .font(.bb(.subheadline))
        }
    }
}

private struct UsagePercent: View {
    let ring: UsageRings.Ring

    var body: some View {
        Text("\(Int((ring.used * 100).rounded()))%").fontWeight(.semibold).monospacedDigit().foregroundStyle(ring.isShort ? BBColor.failed : BBColor.text)
    }
}

private struct UsageBars: View {
    let rings: UsageRings

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            if let session = rings.session { bar("5 часов", session) }
            if let week = rings.week { bar("Неделя", week) }
            if rings.session == nil, rings.week == nil { Text("Нет свежих данных").foregroundStyle(BBColor.secondary) }
        }
        .font(.bb(.subheadline))
        .foregroundStyle(BBColor.text)
        .lineLimit(1)
        .padding(.leading, 60)
        .padding(.trailing, 20)
        .padding(.bottom, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
    }

    /// Заливка — сколько потрачено, риска — сколько прошло времени, под полоской сброс.
    private func bar(_ title: String, _ ring: UsageRings.Ring) -> some View {
        HStack(alignment: .top, spacing: 10) {
            // Невидимые образцы держат столбцы ровными при любом размере текста.
            Text("5 часов").hidden().overlay(alignment: .leading) { Text(title).fixedSize().foregroundStyle(BBColor.secondary) }
            VStack(alignment: .leading, spacing: 3) {
                Text(" ").frame(maxWidth: .infinity).overlay { track(ring) }
                if let date = ring.resetsAt { Text("сброс \(UsageLimit.reset(date))").font(.bb(.footnote)).foregroundStyle(BBColor.secondary) }
            }
            Text("100%").fontWeight(.semibold).monospacedDigit().hidden().overlay(alignment: .trailing) { UsagePercent(ring: ring).fixedSize() }
        }
    }

    private func track(_ ring: UsageRings.Ring) -> some View {
        Capsule().fill(BBColor.text.opacity(0.14)).frame(height: 5)
            .overlay {
                GeometryReader { box in
                    if ring.used > 0 { Capsule().fill(ring.isShort ? BBColor.failed : BBColor.text).frame(width: max(5, box.size.width * ring.used)) }
                    if let elapsed = ring.elapsed { Capsule().fill(BBColor.text).frame(width: 2, height: 11).offset(x: (box.size.width - 2) * elapsed, y: -3) }
                }
            }
    }
}
