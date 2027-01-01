import SwiftUI

/// Свайп вправо из чата открывает список, влево убирает. Своего фона у списка нет: чат отходит назад и размывается, а список выходит из размытия.
struct MainView: View {
    /// Справа от списка не только чат: там же «Сегодня», «Решения», «Задачи» и «Расход».
    enum Page: Hashable { case list, chat }

    @Environment(AppModel.self) private var model
    @State private var page: Page? = .chat
    @AppStorage(HomeStyle.key) private var home = HomeStyle.new
    @State private var isSearching = false
    /// Строка проекта, к которой список прокрутится.
    @State private var revealed: String?
    @State private var wantsKeyboard = false
    @State private var isMoving = false
    /// Страница, открытая на месте чата, и то, что открыли уже с неё.
    @State private var plugin: PluginPage?
    @State private var path: [PluginPage] = []
    /// Тред по ссылке или из уведомления, которого нет в списке: он ещё едет с сервера.
    @State private var opening: Opening?

    @Environment(\.colorScheme) private var scheme
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.accessibilityReduceTransparency) private var reduceTransparency

    var body: some View {
        @Bindable var model = model
        // Поверх вкладок обычной стопкой открываются задача и подробности дня.
        NavigationStack(path: $path) {
            pages
                .toolbarVisibility(.hidden, for: .navigationBar)
                .navigationDestination(for: PluginPage.self, destination: pluginPage)
        }
        .asksAboutThreads()
        .overlay { BusyMark(isShown: opening?.spot == spot, title: "Открываю тред") }
        .alert(model.actionError ?? "", isPresented: Binding { model.actionError != nil } set: { if !$0 { model.actionError = nil } }) {
            Button("Понятно") {}
        }
        .onChange(of: model.push.requestedThread, initial: true) { _, thread in
            guard let thread else { return }
            model.push.requestedThread = nil
            openFromNotification(thread)
        }
        .onChange(of: model.hasShared, initial: true) { _, hasShared in
            guard hasShared else { return }
            model.hasShared = false
            dismissSheets()
            startNew()
        }
        .onOpenURL { url in
            if SharedInbox.isLink(url) { return model.takeShared() }
            switch WidgetLink(url) {
            case .usage: dismissSheets(); open(.usage)
            case .thread(let id): openFromNotification(id)
            case nil: break
            }
        }
    }

    private var pages: some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ThreadListView(isSearching: $isSearching, revealed: $revealed, open: open, showChat: { show(.chat) }, startNew: startNew, show: open)
                .environment(\.isCovered, page == .chat && !isMoving)
                .containerRelativeFrame(.horizontal)
                .visualEffect { [reduceMotion] content, geometry in
                    // 0 — список открыт, 1 — закрыт. Едет он только последние пол-экрана, а резкость набирает вместе с пальцем.
                    let shift = -geometry.frame(in: .scrollView(axis: .horizontal)).minX
                    let depth = Self.depth(shift, geometry)
                    let travel = reduceMotion ? 0 : depth * geometry.size.width * 0.5
                    // Закрытый список остаётся за краем, чтобы не перехватывать нажатия.
                    let isAway = depth > 0.995
                    return content
                        .blur(radius: isAway ? 0 : depth * 24)
                        .opacity(isAway ? 0 : min(1, (1 - depth) * 1.25))
                        .offset(x: isAway ? 0 : max(0, shift) - travel)
                }
                .zIndex(1)
                // Соседняя страница за краем экрана: VoiceOver не должен её читать.
                .accessibilityHidden(page == .chat && !isMoving)
                .id(Page.list)

                Group {
                    if let plugin {
                        pluginPage(plugin).id(plugin)
                            .environment(\.showList, { show(.list) })
                            .transition(.opacity)
                    } else if let store = model.timeline {
                        ChatView(store: store) { show(.list) }.id(store.threadId)
                    } else if home == .old {
                        OldHomeView(wantsKeyboard: $wantsKeyboard, showList: { show(.list) }, search: { isSearching = true; show(.list) }, open: open)
                    } else {
                        HomeView(wantsKeyboard: $wantsKeyboard, showList: { show(.list) }, search: { isSearching = true; show(.list) },
                                 open: open, openToday: { open(PluginPage.today) })
                    }
                }
                .environment(\.isCovered, page == .list && !isMoving)
                .environment(\.chatRoutes, ChatRoutes(thread: { open(id: $0, message: $1) }, project: reveal, page: { path.append($0) }))
                .containerRelativeFrame(.horizontal)
                .visualEffect { [reduceMotion, reduceTransparency, scheme] content, geometry in
                    // Лента прокручивается, а чат возвращаем на место: 0 — он открыт, 1 — закрыт списком.
                    let shift = geometry.frame(in: .scrollView(axis: .horizontal)).minX
                    let depth = Self.depth(shift, geometry)
                    return content
                        .blur(radius: depth * 50)
                        .brightness(depth * (scheme == .dark ? 0.05 : 0.03))
                        .scaleEffect(reduceMotion ? 1 : 1 - depth * 0.08)
                        .opacity(1 - depth * (reduceTransparency ? 1 : 0.3))
                        .offset(x: -max(0, shift))
                }
                .accessibilityHidden(page == .list && !isMoving)
                .id(Page.chat)
            }
            .scrollTargetLayout()
        }
        .scrollTargetBehavior(.paging)
        .scrollPosition(id: $page)
        .defaultScrollAnchor(.trailing, for: .initialOffset)
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
        .background(BBColor.background)
        .onScrollPhaseChange { _, phase in withAnimation(.easeOut(duration: 0.15)) { isMoving = phase.isScrolling } }
        .onChange(of: page) { _, next in
            model.chatVisibilityChanged(next == .chat)
            if next == .list { UIApplication.shared.sendAction(#selector(UIResponder.resignFirstResponder), to: nil, from: nil, for: nil) }
        }
    }

    private func pluginPage(_ page: PluginPage) -> some View {
        PluginPageView(page: page, push: { path.append($0) }, open: { open(id: $0) })
    }

    private nonisolated static func depth(_ shift: CGFloat, _ geometry: GeometryProxy) -> CGFloat {
        min(1, max(0, shift / max(1, geometry.size.width)))
    }

    private func show(_ next: Page) { withAnimation(.smooth(duration: 0.4)) { page = next } }

    private func open(_ thread: ThreadSummary) { open(thread, message: nil) }

    private func open(_ thread: ThreadSummary, message: Int?) {
        opening = nil
        model.open(thread, message: message)
        // Со страницы уходим сразу в чат: он проявляется на её месте. Открытая поверх задача уезжает сама, даже если под ней не страница, а чат.
        if plugin != nil, page == .chat, path.isEmpty { withAnimation(.smooth(duration: 0.25)) { closePlugin() } } else { closePlugin() }
        show(.chat)
    }

    private func open(_ next: PluginPage) {
        opening = nil
        // Иначе ответы треда, которого уже не видно, считались бы прочитанными.
        model.closeThread()
        path = []
        plugin = next
        show(.chat)
    }

    private func startNew() {
        opening = nil
        model.closeThread()
        closePlugin()
        show(.chat)
        wantsKeyboard = true
    }

    private func closePlugin() {
        plugin = nil
        path = []
    }

    /// Настройки или архив остались бы поверх чата.
    private func dismissSheets() {
        UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow?.rootViewController }.forEach { $0.dismiss(animated: true) }
    }

    private func openFromNotification(_ id: String) {
        dismissSheets()
        open(id: id) { await model.refreshOpened(id) }
    }

    private func open(id: String, message: Int? = nil, then: @escaping () async -> Void = {}) {
        let request = UUID()
        opening = Opening(id: request, spot: nil)
        Task {
            var thread = await model.listed(id)
            if thread == nil, opening?.id == request {
                // Место запоминаем только здесь: при запуске по уведомлению экран до этого ещё встаёт.
                opening?.spot = spot
                thread = await model.thread(id)
            }
            // Пока тред ехал, открыли другой или ушли на другой экран.
            guard opening?.id == request else { return }
            let isHere = opening?.spot.map { $0 == spot } ?? true
            opening = nil
            guard isHere, let thread else { return }
            open(thread, message: message)
            await then()
        }
    }

    /// Где сейчас человек. Не `model.place`: тот меняется и сам по себе, пока экран встаёт при запуске.
    private var spot: Spot { Spot(page: page, isSearching: isSearching, plugin: plugin, path: path, thread: model.timeline?.threadId) }

    private struct Spot: Equatable {
        let page: Page?
        let isSearching: Bool
        let plugin: PluginPage?
        let path: [PluginPage]
        let thread: String?
    }

    private struct Opening {
        let id: UUID
        var spot: Spot?
    }

    /// Своей страницы у проекта нет: показываем его раскрытым в списке.
    private func reveal(project id: String) {
        let key = "project:" + id
        guard model.projects.contains(where: { $0.id == id }) else { return model.actionError = "Этого проекта больше нет" }
        guard (model.folders?.chain(key) ?? [key]).allSatisfy({ model.folders?.hidden.contains($0) != true }) else {
            return model.actionError = "Проект скрыт из списка"
        }
        isSearching = false
        revealed = key
        show(.list)
    }
}
