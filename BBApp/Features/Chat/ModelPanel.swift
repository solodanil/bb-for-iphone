import SwiftUI

/// Открыта ли панель выбора модели и что в ней под пальцем.
@Observable
final class ModelStage {
    enum Page { case main, others, access }
    enum Row: Hashable { case agent(String), model(String), others, fast, access, mode(String), back }

    private(set) var isOpen = false
    private(set) var page = Page.main
    /// Строка под пальцем, который ещё не отпустили после удержания.
    private(set) var aimed: Row?
    /// Строка, на которой палец отпустили.
    var released: Row?
    /// Где на экране панель и её строки.
    @ObservationIgnored var frame = CGRect.zero
    @ObservationIgnored var rows: [Row: CGRect] = [:]

    func open() {
        guard !isOpen else { return }
        page = .main
        withAnimation(.spring(duration: 0.36, bounce: 0.18)) { isOpen = true }
    }

    func close() {
        guard isOpen else { return }
        aimed = nil
        released = nil
        withAnimation(.spring(duration: 0.28, bounce: 0)) { isOpen = false }
    }

    func show(_ next: Page) { withAnimation(.smooth(duration: 0.25)) { page = next } }

    func aim(at point: CGPoint) {
        guard isOpen else { return }
        let next = frame.contains(point) ? rows.first { $0.value.contains(point) }?.key : nil
        if next != aimed { aimed = next }
    }

    /// Отпустили на строке — это выбор. Отпустили на кнопке — панель остаётся.
    func release(isCancelled: Bool) {
        if !isCancelled { released = aimed }
        aimed = nil
    }
}

/// Модель, усилие, скорость и доступ. Открывается удержанием «Отправить» и стоит над кнопкой.
struct ModelPanel: View {
    let store: ModelStore
    let place: ModelStore.Place
    let stage: ModelStage
    /// Сколько места до верха экрана.
    let room: CGFloat

    static let width: CGFloat = 290
    private static let radius: CGFloat = 28
    /// С такими строками всё помещается над клавиатурой без прокрутки.
    private static let rowHeight: CGFloat = 38
    /// Панель держит эту высоту, пока не измерила содержимое.
    @State private var height: CGFloat = 0

    var body: some View {
        let shape = RoundedRectangle(cornerRadius: Self.radius, style: .continuous)
        ScrollView {
            content
                .padding(.vertical, 8)
                .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { next in
                    if height == 0 { height = next } else { withAnimation(.smooth(duration: 0.25)) { height = next } }
                }
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize)
        .frame(width: Self.width, height: min(height == 0 ? 400 : height, max(120, room)))
        .clipShape(shape)
        .glassEffect(.regular.tint(BBColor.glass), in: shape)
        .shadow(color: .black.opacity(0.14), radius: 24, y: 10)
        .contentShape(shape)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stage.frame = $0 }
        .onChange(of: stage.released) { _, row in
            guard let row else { return }
            stage.released = nil
            perform(row)
            // Одним движением выбирают только модель: на остальное ещё посмотрят.
            if case .model = row { stage.close() }
        }
        .task(id: place) { await store.load(place) }
        .onDisappear { store.forgetFailedTrial(at: place) }
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(.isModal)
        .accessibilityAction(.escape) { stage.close() }
        .accessibilityIdentifier("model-panel")
    }

    @ViewBuilder private var content: some View {
        if let now = store.execution(at: place), let catalog = store.catalog(at: place) {
            VStack(spacing: 0) {
                switch stage.page {
                case .main: main(now, catalog)
                case .others: others(now, catalog)
                case .access: access(now, catalog)
                }
            }
            .sensoryFeedback(.selection, trigger: now)
        } else if let error = store.errors[place] {
            message(error) { Task { await store.load(place) } }
        } else {
            WorkingMark().frame(maxWidth: .infinity, minHeight: 120)
        }
    }

    // MARK: Страницы

    @ViewBuilder private func main(_ now: Execution, _ catalog: ModelCatalog) -> some View {
        let trial = store.trials[place]
        if case .project = place, catalog.agents.count > 1 { agents(catalog.agents, selected: trial?.agent ?? now.agent) }
        if let trial {
            if let error = trial.error { message(error) } else { WorkingMark().frame(maxWidth: .infinity, minHeight: 120) }
        } else {
            let models = catalog.main(with: now.model)
            ForEach(models) { row(.model($0.id), $0.name, isSelected: $0.id == now.model) }
            // Этой модели в каталоге уже нет, но тред на ней работает.
            if catalog.model(now.model) == nil { row(.model(now.model), now.model, isSelected: true) }
            if catalog.hasOthers(than: models) { row(.others, "Другие модели", leads: true) }
            let efforts = catalog.model(now.model)?.efforts ?? []
            if efforts.count > 1 {
                divider
                EffortSlider(levels: efforts, level: now.effort, title: { catalog.title(effort: $0, of: now.agent) }) { store.pick(effort: $0, at: place) }
            }
            let hasFast = catalog.hasFast(now), hasAccess = catalog.access(of: now.agent).count > 1
            if hasFast || hasAccess { divider }
            if hasFast { row(.fast, "Быстрый режим", value: now.tier == Execution.fast ? "Вкл" : "Выкл") }
            if hasAccess { row(.access, "Доступ", value: Execution.title(access: now.access), leads: true) }
        }
    }

    @ViewBuilder private func others(_ now: Execution, _ catalog: ModelCatalog) -> some View {
        back("Модели")
        ForEach(catalog.models) { row(.model($0.id), $0.name, isSelected: $0.id == now.model) }
    }

    @ViewBuilder private func access(_ now: Execution, _ catalog: ModelCatalog) -> some View {
        back("Доступ")
        ForEach(catalog.access(of: now.agent), id: \.self) { mode in
            row(.mode(mode), Execution.title(access: mode), note: Execution.note(access: mode), isSelected: mode == now.access)
        }
    }

    private func perform(_ row: ModelStage.Row) {
        switch row {
        case .agent(let id): Task { await store.pick(agent: id, at: place) }
        case .model(let id):
            if let model = store.catalog(at: place)?.model(id) { store.pick(model: model, at: place) }
            if stage.page == .others { stage.show(.main) }
        case .others: stage.show(.others)
        case .fast: store.toggleFast(at: place)
        case .access: stage.show(.access)
        case .mode(let mode):
            store.pick(access: mode, at: place)
            stage.show(.main)
        case .back: stage.show(.main)
        }
    }

    // MARK: Строки

    private func agents(_ agents: [AgentInfo], selected: String) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 0) {
                ForEach(agents) { agent in
                    let isSelected = agent.id == selected
                    Button { perform(.agent(agent.id)) } label: {
                        Text(agent.name).font(.bb(.body, isSelected ? .semibold : .regular))
                            .foregroundStyle(isSelected || stage.aimed == .agent(agent.id) ? BBColor.text : BBColor.tertiary)
                            .padding(.horizontal, 10)
                            .frame(minHeight: Self.rowHeight)
                            .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                    .accessibilityAddTraits(isSelected ? .isSelected : [])
                    .modifier(Aimable(row: .agent(agent.id), stage: stage))
                }
            }
            .padding(.horizontal, 8)
        }
        .scrollIndicators(.hidden)
        .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
    }

    private func row(_ row: ModelStage.Row, _ title: String, note: String? = nil, value: String? = nil, isSelected: Bool = false, leads: Bool = false) -> some View {
        Button { perform(row) } label: {
            HStack(spacing: 8) {
                VStack(alignment: .leading, spacing: 1) {
                    Text(title).foregroundStyle(BBColor.text).lineLimit(1)
                    if let note { Text(note).font(.bb(.footnote)).foregroundStyle(BBColor.secondary).fixedSize(horizontal: false, vertical: true) }
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                if let value { Text(value).foregroundStyle(BBColor.secondary).lineLimit(1) }
                if isSelected { Icon("glyph-check", size: 22).foregroundStyle(BBColor.text) }
                if leads { Icon("ui-right", size: 16).foregroundStyle(BBColor.tertiary) }
            }
            .font(.bb(.body))
            .padding(.vertical, note == nil ? 0 : 8)
            .padding(.horizontal, 10)
            .frame(minHeight: Self.rowHeight)
            .contentShape(.rect)
        }
        .buttonStyle(RowStyle(isAimed: stage.aimed == row))
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .modifier(Aimable(row: row, stage: stage))
    }

    private func back(_ title: String) -> some View {
        Button { perform(.back) } label: {
            HStack(spacing: 6) {
                Icon("ui-back", size: 20)
                Text(title).font(.bb(.body, .semibold))
                Spacer(minLength: 0)
            }
            .foregroundStyle(BBColor.text)
            .padding(.horizontal, 8)
            .frame(minHeight: Self.rowHeight)
            .contentShape(.rect)
        }
        .buttonStyle(RowStyle(isAimed: stage.aimed == .back))
        .accessibilityLabel("Назад, \(title)")
        .modifier(Aimable(row: .back, stage: stage))
    }

    private var divider: some View { BBColor.line.frame(height: 1).padding(.horizontal, 18).padding(.vertical, 4) }

    private func message(_ text: String, retry: (() -> Void)? = nil) -> some View {
        VStack(spacing: 8) {
            Text(text).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).multilineTextAlignment(.center)
            if let retry { Button("Повторить", action: retry).font(.bb(.subheadline, .semibold)).foregroundStyle(BBColor.text).buttonStyle(.plain) }
        }
        .padding(.horizontal, 18)
        .frame(maxWidth: .infinity, minHeight: 120)
    }

    private struct RowStyle: ButtonStyle {
        let isAimed: Bool

        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(BBColor.text.opacity(isAimed || configuration.isPressed ? 0.07 : 0), in: .rect(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 8)
        }
    }

    /// Палец, который открыл панель, может доехать до строки не отрываясь.
    private struct Aimable: ViewModifier {
        let row: ModelStage.Row
        let stage: ModelStage

        func body(content: Content) -> some View {
            content
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { stage.rows[row] = $0 }
                .onDisappear { stage.rows[row] = nil }
        }
    }
}

/// Усилие по шагам: у каждой модели свой набор. Ручка идёт за пальцем, а отпущенная встаёт на ближайший шаг.
private struct EffortSlider: View {
    let levels: [String]
    let level: String
    let title: (String) -> String
    let pick: (String) -> Void

    private static let height: CGFloat = 32
    private static let inset: CGFloat = 3
    private static let dot: CGFloat = 5

    /// Где палец. Пусто, когда ползунок отпустили.
    @GestureState private var finger: CGFloat?
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    private var index: Int { levels.firstIndex(of: level) ?? 0 }

    var body: some View {
        VStack(spacing: 6) {
            HStack(spacing: 8) {
                Text("Усилие").foregroundStyle(BBColor.text).frame(maxWidth: .infinity, alignment: .leading)
                Text(title(level)).foregroundStyle(BBColor.action).contentTransition(.opacity).animation(.smooth(duration: 0.15), value: level)
            }
            .font(.bb(.body))
            .lineLimit(1)
            GeometryReader { geometry in
                let edge = Self.height / 2
                let step = (geometry.size.width - Self.height) / CGFloat(max(1, levels.count - 1))
                let place = finger.map { min(geometry.size.width - edge, max(edge, $0)) } ?? edge + step * CGFloat(index)
                ZStack(alignment: .leading) {
                    Capsule().fill(BBColor.text.opacity(0.07))
                    dots(step).foregroundStyle(BBColor.tertiary.opacity(0.7))
                    Capsule().fill(BBColor.action).frame(width: place + edge)
                    // Пройденные шаги видны и на заливке.
                    dots(step).foregroundStyle(.white.opacity(0.4)).mask(alignment: .leading) { Capsule().frame(width: place + edge) }
                    Circle().fill(.white).shadow(color: .black.opacity(0.18), radius: 3, y: 1)
                        .frame(width: Self.height - Self.inset * 2, height: Self.height - Self.inset * 2)
                        .offset(x: place - edge + Self.inset)
                }
                .contentShape(.rect)
                .animation(reduceMotion ? nil : .spring(duration: finger == nil ? 0.32 : 0.12, bounce: finger == nil ? 0.2 : 0), value: place)
                .gesture(DragGesture(minimumDistance: 0)
                    .updating($finger) { value, finger, _ in finger = value.location.x }
                    .onChanged { value in
                        let next = levels[min(levels.count - 1, max(0, Int(((value.location.x - edge) / step).rounded())))]
                        if next != level { pick(next) }
                    })
            }
            .frame(height: Self.height)
        }
        .padding(.horizontal, 18)
        .padding(.top, 4)
        .padding(.bottom, 6)
        .accessibilityElement()
        .accessibilityLabel("Усилие")
        .accessibilityValue(title(level))
        .accessibilityIdentifier("effort")
        .accessibilityAdjustableAction { direction in
            let next = index + (direction == .increment ? 1 : -1)
            if levels.indices.contains(next) { pick(levels[next]) }
        }
    }

    private func dots(_ step: CGFloat) -> some View {
        ZStack(alignment: .leading) {
            ForEach(levels.indices, id: \.self) { index in
                Circle().frame(width: Self.dot, height: Self.dot).offset(x: (Self.height - Self.dot) / 2 + step * CGFloat(index))
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
    }
}

/// Удержание «Отправить». Короткое нажатие остаётся обычной отправкой.
struct SendHold: UIGestureRecognizerRepresentable {
    let began: () -> Void
    /// Точка на экране.
    let moved: (CGPoint) -> Void
    let ended: (_ isCancelled: Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.3
        return press
    }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        switch press.state {
        case .began: began()
        case .changed: moved(context.converter.location(in: .global))
        case .ended: ended(false)
        case .cancelled, .failed: ended(true)
        default: break
        }
    }
}
