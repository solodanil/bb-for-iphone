import Photos
import SwiftUI

/// Что сейчас открыто над «плюсом» и какие снимки летят в поле.
@Observable final class AttachmentStage {
    enum Step { case closed, menu, photos, recents }

    /// Снимок, который вылетел из «плюса» или из сетки и может сесть в поле.
    struct Flier: Identifiable {
        enum Spot: Equatable { case plus, row(Int), cell(CGRect) }
        let id = UUID().uuidString
        let asset: PHAsset
        let image: UIImage
        /// Откуда появился.
        let start: Spot
        var spot: Spot
        /// Садится в поле.
        var isLanding = false
        var isFading = false
    }

    private(set) var step = Step.closed { didSet { previous = oldValue } }
    private(set) var previous = Step.closed
    var fliers: [Flier] = []
    /// Снимок под пальцем.
    var aimed: String?

    var isOpen: Bool { step != .closed }
    var inFlight: Set<String> { Set(fliers.filter(\.isLanding).map(\.id)) }

    static let opening = Animation.spring(duration: 0.4, bounce: 0.2)
    static let switching = Animation.spring(duration: 0.42, bounce: 0.16)
    /// Близко к ходу системной клавиатуры, подобрано по записи экрана. Сетка раскрывается с ней вместе: сцена едет вниз, стекло растёт вверх, и его верх стоит на месте.
    static let keyboard = Animation.smooth(duration: 0.26)
    static let closing = Animation.spring(duration: 0.34, bounce: 0)

    func show(_ next: Step, with animation: Animation? = nil) { withAnimation(animation ?? (isOpen ? Self.switching : Self.opening)) { step = next } }

    /// Четыре последних снимка разлетаются из «плюса» в ряд.
    func fan(_ recent: [PhotoLibrary.Recent]) {
        fliers.removeAll { !$0.isLanding }
        fliers += recent.enumerated().map { Flier(asset: $1.asset, image: $1.image, start: .plus, spot: .row($0)) }
        show(.recents)
    }

    /// Выбранные летят в поле, остальные гаснут на месте.
    func land(_ ids: Set<String>) {
        aimed = nil
        withAnimation(Self.closing) { step = .closed }
        for index in fliers.indices where !fliers[index].isLanding {
            if ids.contains(fliers[index].id) { fliers[index].isLanding = true } else { fliers[index].isFading = true }
        }
        clear(fliers.filter { $0.isLanding || $0.isFading }.map(\.id))
    }

    func close() {
        guard isOpen else { return }
        aimed = nil
        withAnimation(Self.closing) { step = .closed }
        let left = fliers.indices.filter { !fliers[$0].isLanding }
        for index in left {
            fliers[index].spot = .plus
            fliers[index].isFading = true
        }
        clear(left.map { fliers[$0].id })
    }

    /// Летящая копия исчезает, когда уже лежит ровно поверх настоящей плитки.
    private func clear(_ ids: [String]) {
        Task {
            try? await Task.sleep(for: .milliseconds(550))
            fliers.removeAll { ids.contains($0.id) }
        }
    }
}

/// Место плитки в поле: туда садится летящий снимок.
struct TileAnchors: PreferenceKey {
    static var defaultValue: [String: Anchor<CGRect>] { [:] }
    static func reduce(value: inout [String: Anchor<CGRect>], nextValue: () -> [String: Anchor<CGRect>]) { value.merge(nextValue()) { $1 } }
}

/// Размеры сцены. Её низ и бока совпадают с полем ввода, поэтому поле может расти, а снимки в воздухе не вздрагивают.
struct StageLayout {
    static let height: CGFloat = 640
    /// Нижняя строка поля, в ней «плюс».
    static let bar: CGFloat = 52
    static let tile: CGFloat = 84

    let width: CGFloat
    var bottomInset: CGFloat = 0
    var screenHeight: CGFloat = 844

    static let gap: CGFloat = 10
    /// Как в ChatGPT: снимок 80, до строки ввода 13.
    var photo: CGFloat { min(80, (width - Self.gap * 3) / 4) }

    var plus: CGRect { CGRect(x: 7, y: Self.height - 43, width: 34, height: 34) }

    func row(_ index: Int) -> CGRect {
        let start = (width - photo * 4 - Self.gap * 3) / 2
        return CGRect(x: start + CGFloat(index) * (photo + Self.gap), y: Self.height - Self.bar - 13 - photo, width: photo, height: photo)
    }

    /// Палец закрывает снимок, поэтому попадание щедрое: по вертикали с запасом, по горизонтали ближайший.
    func aimed(at point: CGPoint, count: Int) -> Int? {
        let first = row(0)
        guard count > 0, point.y < first.maxY + 12, point.y > first.minY - 90, point.x > -20, point.x < width + 20 else { return nil }
        let index = Int(((point.x - first.minX + Self.gap / 2) / (photo + Self.gap)).rounded(.down))
        return index < count ? max(0, index) : nil
    }

    func menu(rows: Int) -> CGRect {
        let height = CGFloat(rows) * AttachmentMenu.row + AttachmentMenu.padding * 2
        return CGRect(x: 0, y: Self.height - height, width: min(AttachmentMenu.width, width), height: height)
    }

    /// Сетка встаёт на 10 от краёв экрана. Поле само отступает на 20 по бокам и на 6 от безопасной зоны.
    var photos: CGRect {
        let height = min(max(screenHeight * 0.575, 400), 520)
        return CGRect(x: -10, y: Self.height + max(6, bottomInset - 4) - height, width: width + 20, height: height)
    }
}

/// Слой над полем ввода: меню и сетка на одном стекле и снимки в полёте.
struct AttachmentStageView: View {
    let stage: AttachmentStage
    let anchors: [String: Anchor<CGRect>]
    let actions: [AttachmentMenu.Item]
    /// Уже прикреплённые снимки входят в предел.
    let limit: Int
    let attach: ([AttachmentStage.Flier]) -> Void
    let openGallery: () -> Void

    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        GeometryReader { geometry in
            let window = UIApplication.shared.connectedScenes.compactMap { ($0 as? UIWindowScene)?.keyWindow }.first
            let layout = StageLayout(width: geometry.size.width, bottomInset: window?.safeAreaInsets.bottom ?? 0, screenHeight: window?.bounds.height ?? 844)
            if stage.isOpen {
                // Касание мимо закрывает, как у системного меню.
                Color.clear
                    .contentShape(.rect)
                    .frame(width: 2400, height: 4000)
                    .position(x: geometry.size.width / 2, y: geometry.size.height / 2)
                    .onTapGesture { stage.close() }
                    .accessibilityHidden(true)
            }
            panel(layout)
            ForEach(stage.fliers) { flier in
                FlierView(flier: flier, layout: layout, field: anchors[flier.id].map { geometry[$0] }, isAimed: stage.aimed == flier.id, isStill: reduceMotion)
                    .allowsHitTesting(stage.step == .recents)
                    .onTapGesture { attach([flier]) }
                    .accessibilityLabel(Self.title(flier))
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHidden(stage.step != .recents)
            }
        }
        .frame(height: StageLayout.height)
        .coordinateSpace(.named(Self.space))
        .accessibilityAction(.escape) { stage.close() }
    }

    static let space = "attachment-stage"

    private static func title(_ flier: AttachmentStage.Flier) -> String {
        if case .row(let index) = flier.spot { "Последнее фото \(index + 1)" } else { "Фото" }
    }

    // MARK: Стекло

    private func panel(_ layout: StageLayout) -> some View {
        let isShown = stage.step == .menu || stage.step == .photos
        let menu = layout.menu(rows: actions.count)
        let rect = switch stage.step {
        case .menu: menu
        case .photos: layout.photos
        case .closed, .recents: layout.plus
        }
        let radius: CGFloat = switch stage.step {
        case .menu: 26
        case .photos: layout.bottomInset > 0 ? 45 : 28
        case .closed, .recents: 17
        }
        let shape = RoundedRectangle(cornerRadius: radius, style: .continuous)
        return ZStack(alignment: .bottomLeading) {
            // Стекло не обрезаем и не делаем прозрачным: от этого пропадает преломление. Обрезано только содержимое.
            Color.clear
                .glassEffect(isShown ? .regular.tint(BBColor.glass) : .identity, in: shape)
                .shadow(color: .black.opacity(isShown ? 0.14 : 0), radius: 24, y: 10)
            ZStack(alignment: .bottomLeading) {
                // Содержимое всегда в полном размере и только масштабируется, поэтому строки на ходу не переносятся.
                // Закрытое меню в дереве не живёт, иначе его находил бы VoiceOver.
                if stage.step == .menu {
                    AttachmentMenu(items: actions)
                        .frame(width: menu.width, height: menu.height)
                        .transition(.asymmetric(insertion: stage.previous == .photos ? .opacity : .modifier(
                            active: Unfold(x: layout.plus.width / menu.width, y: layout.plus.height / menu.height, opacity: 0),
                            identity: Unfold(x: 1, y: 1, opacity: 1)), removal: .opacity.animation(.easeOut(duration: 0.1))))
                }
                if stage.step == .photos {
                    PhotoGrid(size: layout.photos.size, limit: limit, back: { stage.show(.menu) }, openGallery: openGallery, attach: attach)
                        .transition(.scale(scale: menu.width / layout.photos.width, anchor: .bottomLeading).combined(with: .opacity))
                }
            }
            .frame(width: rect.width, height: rect.height, alignment: .bottomLeading)
            .clipShape(shape)
        }
        .frame(width: rect.width, height: rect.height)
        .contentShape(shape)
        .offset(x: rect.minX, y: rect.minY)
        .allowsHitTesting(isShown)
        .accessibilityElement(children: .contain)
        .accessibilityAddTraits(isShown ? .isModal : [])
    }
}

/// Содержимое растёт вместе со стеклом из «плюса».
private struct Unfold: ViewModifier {
    let x: CGFloat
    let y: CGFloat
    let opacity: Double

    func body(content: Content) -> some View { content.scaleEffect(x: x, y: y, anchor: .bottomLeading).opacity(opacity) }
}

/// Один снимок в воздухе. Место меняется пружиной, поэтому выбрать его можно, пока он ещё вылетает.
private struct FlierView: View {
    let flier: AttachmentStage.Flier
    let layout: StageLayout
    /// Где лежит его плитка. Пока поле не разложено, неизвестно.
    let field: CGRect?
    let isAimed: Bool
    let isStill: Bool

    @State private var hasStarted = false

    var body: some View {
        let spot = hasStarted || isStill ? flier.spot : flier.start
        let rect = rect(spot)
        let field = field ?? CGRect(x: 12, y: StageLayout.height - StageLayout.bar - StageLayout.tile, width: StageLayout.tile, height: StageLayout.tile)
        let isLanding = flier.isLanding && hasStarted
        let isHidden = flier.isFading || (!hasStarted && flier.start == .plus)
        Image(uiImage: flier.image)
            .resizable()
            .scaledToFill()
            .frame(width: rect.width, height: rect.height)
            .clipShape(.rect(cornerRadius: radius(rect, field), style: .continuous))
            .shadow(color: .black.opacity(isLanding ? 0 : 0.16), radius: 9, y: 4)
            .contentShape(.rect)
            .blur(radius: spot == .plus ? 6 : 0)
            .opacity(isHidden ? 0 : 1)
            .animation(.easeOut(duration: 0.16), value: isHidden)
            .scaleEffect(isAimed ? 1.1 : 1)
            .animation(.spring(duration: 0.25, bounce: 0.3), value: isAimed)
            .modifier(Landing(progress: isLanding ? 1 : 0, scale: field.width / rect.width, shift: .zero))
            .animation(landing, value: isLanding)
            .offset(y: rect.minY)
            // Сначала вверх, потом в сторону: ряд раскрывается веером.
            .animation(rise, value: rect)
            .offset(x: rect.minX)
            .animation(spread, value: rect)
            .modifier(Landing(progress: isLanding ? 1 : 0, scale: 1, shift: CGSize(width: field.minX - rect.minX, height: field.minY - rect.minY)))
            .animation(landing, value: isLanding)
            .zIndex(isAimed || flier.isLanding ? 1 : 0)
            .onAppear { hasStarted = true }
    }

    private func rect(_ spot: AttachmentStage.Flier.Spot) -> CGRect {
        switch spot {
        case .plus: layout.plus
        case .row(let index): layout.row(index)
        case .cell(let rect): rect
        }
    }

    /// После посадки скругление должно совпасть с плиткой, а ячейку сетки перед этим ещё и сожмёт.
    private func radius(_ rect: CGRect, _ field: CGRect) -> CGFloat {
        if case .cell = flier.spot { flier.isLanding && hasStarted ? 16 * rect.width / field.width : 0 } else { min(16, rect.width / 2) }
    }

    private var index: Double { if case .row(let index) = flier.spot { Double(index) } else { 0 } }

    private var landing: Animation? { isStill ? nil : .spring(duration: 0.4, bounce: 0.14) }

    /// Вверх все идут разом, дальние чуть выше ближних.
    private var rise: Animation? {
        if isStill { return nil }
        return flier.spot == .plus ? .smooth(duration: 0.22) : .spring(duration: 0.3, bounce: 0.24 + index * 0.07)
    }

    private var spread: Animation? {
        if isStill { return nil }
        return flier.spot == .plus ? .smooth(duration: 0.22) : .spring(duration: 0.42, bounce: 0.24).delay(0.03 + index * 0.012)
    }
}

/// Посадка добавляется к месту снимка одним ходом от 0 до 1. Поле в это время растёт, и плитка в нём каждый кадр сдвигается:
/// если анимировать само место, пружина каждый кадр начинала бы заново и снимок висел бы.
private struct Landing: ViewModifier, Animatable {
    var progress: CGFloat
    let scale: CGFloat
    let shift: CGSize

    var animatableData: CGFloat {
        get { progress }
        set { progress = newValue }
    }

    func body(content: Content) -> some View {
        content
            .scaleEffect(1 + (scale - 1) * progress, anchor: .topLeading)
            .offset(x: shift.width * progress, y: shift.height * progress)
    }
}

/// Строки меню на стекле.
struct AttachmentMenu: View {
    struct Item: Identifiable {
        let title: String
        let icon: String
        let action: () -> Void
        var id: String { title }
    }

    static let width: CGFloat = 236
    static let row: CGFloat = 48
    static let padding: CGFloat = 8

    let items: [Item]

    var body: some View {
        VStack(spacing: 0) {
            ForEach(items) { item in
                Button(action: item.action) {
                    HStack(spacing: 12) {
                        Icon(item.icon)
                        Text(item.title).font(.bb(.body)).lineLimit(1).minimumScaleFactor(0.7)
                        Spacer(minLength: 0)
                    }
                    .foregroundStyle(BBColor.text)
                    .padding(.horizontal, 10)
                    .frame(height: Self.row)
                    .contentShape(.rect)
                }
                .buttonStyle(RowStyle())
            }
        }
        .padding(.vertical, Self.padding)
    }

    private struct RowStyle: ButtonStyle {
        func makeBody(configuration: Configuration) -> some View {
            configuration.label
                .background(BBColor.text.opacity(configuration.isPressed ? 0.07 : 0), in: .rect(cornerRadius: 18, style: .continuous))
                .padding(.horizontal, 8)
        }
    }
}

/// Все снимки с телефона, три в ряд. Выбранные нумеруются в том порядке, в котором уйдут.
private struct PhotoGrid: View {
    let size: CGSize
    let limit: Int
    let back: () -> Void
    let openGallery: () -> Void
    let attach: ([AttachmentStage.Flier]) -> Void

    @State private var chosen: [Choice] = []
    /// Где выбранные ячейки стоят сейчас: оттуда они и полетят.
    @State private var frames: [String: CGRect] = [:]
    @Namespace private var controls

    private struct Choice {
        let asset: PHAsset
        let image: UIImage
    }

    private static let spacing: CGFloat = 2
    private var side: CGFloat { (size.width - Self.spacing * 2) / 3 }

    var body: some View {
        ZStack(alignment: .bottom) {
            BBColor.background
            if let photos = PhotoLibrary.shared.photos, photos.count > 0 {
                ScrollView {
                    LazyVGrid(columns: Array(repeating: GridItem(.fixed(side), spacing: Self.spacing), count: 3), spacing: Self.spacing) {
                        ForEach(0..<photos.count, id: \.self) { index in
                            cell(photos.object(at: index))
                        }
                    }
                    .padding(.bottom, 80)
                }
                .scrollIndicators(.hidden)
            } else {
                Text("Здесь нет фото").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).frame(maxHeight: .infinity)
            }
            bar
        }
        .frame(width: size.width, height: size.height)
        .sensoryFeedback(.selection, trigger: chosen.count)
    }

    private func cell(_ asset: PHAsset) -> some View {
        let id = asset.localIdentifier
        let order = chosen.firstIndex { $0.asset.localIdentifier == id }
        return PhotoCell(asset: asset, side: side, order: order.map { $0 + 1 }) { image in
            withAnimation(.spring(duration: 0.25, bounce: 0.25)) {
                if let order { chosen.remove(at: order) } else if chosen.count < limit { chosen.append(Choice(asset: asset, image: image)) }
            }
        }
        .id(id)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .named(AttachmentStageView.space)) } action: { frames[id] = $0 }
    }

    private var bar: some View {
        GlassEffectContainer(spacing: 12) {
            HStack {
                Button(action: back) { Icon("ui-back").foregroundStyle(BBColor.text).frame(width: 44, height: 44).contentShape(.circle) }
                    .glassEffect(.regular.tint(BBColor.glass).interactive(), in: .circle)
                    .glassEffectID("back", in: controls)
                    .accessibilityLabel("Назад")
                Spacer()
                if chosen.isEmpty {
                    Button(action: openGallery) { title("Вся галерея").foregroundStyle(BBColor.text) }
                        .glassEffect(.regular.tint(BBColor.glass).interactive(), in: .capsule)
                        .glassEffectID("main", in: controls)
                } else {
                    Button(action: add) { title("Добавить \(chosen.count)").contentTransition(.numericText()).foregroundStyle(BBColor.background) }
                        .glassEffect(.regular.tint(BBColor.text).interactive(), in: .capsule)
                        .glassEffectID("main", in: controls)
                }
            }
            .buttonStyle(.plain)
        }
        .padding(16)
    }

    private func title(_ text: String) -> some View {
        Text(text).font(.bb(.body, .medium)).padding(.horizontal, 18).frame(height: 44).contentShape(.capsule)
    }

    private func add() {
        attach(chosen.map { choice in
            let place = frames[choice.asset.localIdentifier] ?? CGRect(x: 0, y: StageLayout.height - side, width: side, height: side)
            return .init(asset: choice.asset, image: choice.image, start: .cell(place), spot: .cell(place))
        })
    }
}

private struct PhotoCell: View {
    let asset: PHAsset
    let side: CGFloat
    let order: Int?
    let toggle: (UIImage) -> Void

    @Environment(\.displayScale) private var scale
    @State private var image: UIImage?

    var body: some View {
        Button { if let image { toggle(image) } } label: {
            BBColor.bubble
                .overlay { if let image { Image(uiImage: image).resizable().scaledToFill() } }
                .frame(width: side, height: side)
                .clipped()
                .overlay { if order != nil { BBColor.background.opacity(0.35) } }
                // Верхние углы сетки сильно скруглены, номер там срезало бы.
                .overlay(alignment: .bottomTrailing) {
                    if let order {
                        Text("\(order)").font(.bb(.footnote, .semibold)).monospacedDigit().foregroundStyle(BBColor.background)
                            .frame(width: 24, height: 24)
                            .background(BBColor.text, in: .circle)
                            .padding(7)
                            .transition(.scale.combined(with: .opacity))
                    }
                }
                .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .task(id: asset.localIdentifier) {
            for await next in PhotoLibrary.thumbnails(asset, side: side * scale) { image = next }
        }
        .accessibilityLabel("Фото")
        .accessibilityValue(order.map { "Выбрано, \($0)" } ?? "")
        .accessibilityIdentifier("library-photo")
    }
}

/// Долгое нажатие на «плюс». Палец можно не отпускать: дальше он выбирает снимок.
struct PlusHold: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    let began: () -> Void
    /// Точка внутри кнопки, начало в её левом верхнем углу.
    let moved: (CGPoint) -> Void
    let ended: (_ isCancelled: Bool) -> Void

    func makeUIGestureRecognizer(context: Context) -> UILongPressGestureRecognizer {
        let press = UILongPressGestureRecognizer()
        press.minimumPressDuration = 0.25
        press.isEnabled = isEnabled
        return press
    }

    func updateUIGestureRecognizer(_ press: UILongPressGestureRecognizer, context: Context) {
        if press.isEnabled != isEnabled { press.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ press: UILongPressGestureRecognizer, context: Context) {
        switch press.state {
        case .began: began()
        case .changed: moved(context.converter.localLocation)
        case .ended: ended(false)
        case .cancelled, .failed: ended(true)
        default: break
        }
    }
}
