import SwiftUI

/// Цвета из макета «bb для iPhone».
enum BBColor {
    static let background = Color.solo(light: 0xFFFFFF, dark: 0x1C1C1E)
    static let text = Color.solo(light: 0x0D0D0D, dark: 0xF4F4F5)
    static let secondary = Color.solo(light: 0x6B6B70, dark: 0xABABB2)
    static let tertiary = Color.solo(light: 0xA2A2A8, dark: 0x7E7E86)
    static let line = Color.solo(light: 0xE7E7E9, dark: 0x3A3A3D)
    static let bubble = Color.solo(light: 0xF0F0F1, dark: 0x333336)
    static let block = Color.solo(light: 0xF7F7F7, dark: 0x28282A)
    static let glass = Color.solo(light: UIColor.white.withAlphaComponent(0.7), dark: UIColor(white: 0.23, alpha: 0.6))
    /// Главное действие на списке. Чуть прозрачный, чтобы стекло оставалось стеклом.
    static let action = Color.solo(light: UIColor(red: 0, green: 0.46, blue: 1, alpha: 0.88), dark: UIColor(red: 0.04, green: 0.5, blue: 1, alpha: 0.85))
    static let inlineCode = Color.solo(light: 0xEEEEEE, dark: 0x3A3A3D)
    static let waiting = Color.solo(light: 0xD97B00, dark: 0xF09A1A)
    static let failed = Color.solo(light: 0xD6383E, dark: 0xFF6961)
    static let claude = Color(hex: 0xD97757)

    /// Цвета папок из плагина «Папки проектов».
    static func folder(_ name: String?) -> Color { ProjectFolders.color(name).map { Color(hex: $0) } ?? secondary }
}

extension Font {
    /// Шкала приложения, системные стили iOS: title 28, title2 22, title3 20, body 17, subheadline 15, footnote 13, caption 12.
    /// Основной текст — body, всё второстепенное — subheadline, footnote для мелких подписей.
    /// Межбуквенный интервал SF ставит сам. Значения tracking из Figma повторяют его, в коде они сожмут текст второй раз.
    static func bb(_ style: TextStyle, _ weight: Weight = .regular) -> Font { .system(style, weight: weight) }

    static let bbMono = Font.system(.footnote, design: .monospaced)
}

/// Добавка к межстрочному интервалу SF.
enum BBLeading {
    /// Подписи и короткие тексты, задана всему приложению.
    static let label: CGFloat = 1.5
    /// Реплики и абзацы, которые читают подряд.
    static let prose: CGFloat = 4
}

struct Icon: View {
    let name: String
    var size: CGFloat = 24

    init(_ name: String, size: CGFloat = 24) {
        self.name = name
        self.size = size
    }

    var body: some View {
        Image(name).resizable().scaledToFit().frame(width: size, height: size).accessibilityHidden(true)
    }
}

/// Круглая стеклянная кнопка в шапке, 44×44.
struct GlassIconButton: View {
    let title: String
    let icon: String
    let action: () -> Void

    var body: some View {
        Button(action: action) { GlassIcon(icon: icon) }
            .buttonStyle(.plain)
            .accessibilityLabel(title)
    }
}

struct GlassIcon: View {
    let icon: String

    var body: some View {
        Icon(icon)
            .foregroundStyle(BBColor.text)
            .frame(width: 44, height: 44)
            .contentShape(.circle)
            .bbGlass(in: .circle)
    }
}

extension View {
    /// Стекло из макета: почти белое, с мягкой тенью вместо тёмной кромки.
    /// Живое стекло перехватывает касания меню, открытого поверх него, поэтому полю ввода оно не подходит.
    func bbGlass(in shape: some Shape, tint: Color = BBColor.glass, isInteractive: Bool = true) -> some View {
        glassEffect(.regular.tint(tint).interactive(isInteractive), in: shape)
            .shadow(color: .black.opacity(0.07), radius: 12, y: 6)
    }

    /// Затухание списка без своего фона: строки растворяются у краёв, а размытый чат под ними остаётся.
    func dissolvesAtEdges() -> some View {
        mask {
            GeometryReader { geometry in
                let top = geometry.safeAreaInsets.top + 4
                VStack(spacing: 0) {
                    LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: max(0, 1 - 24 / top)), .init(color: .black, location: 1)],
                                   startPoint: .top, endPoint: .bottom)
                        .frame(height: top)
                    Color.black
                    LinearGradient(colors: [.black, .black.opacity(0.1)], startPoint: .top, endPoint: .bottom)
                        .frame(height: geometry.safeAreaInsets.bottom + 24)
                }
                .ignoresSafeArea()
            }
        }
    }

    /// Затухание ленты под шапкой или полем ввода.
    func fade(_ edge: VerticalEdge) -> some View {
        background {
            LinearGradient(stops: [.init(color: BBColor.background, location: 0), .init(color: BBColor.background, location: 0.82), .init(color: BBColor.background.opacity(0), location: 1)],
                           startPoint: edge == .top ? .top : .bottom, endPoint: edge == .top ? .bottom : .top)
                .padding(edge == .top ? .bottom : .top, -18)
                .ignoresSafeArea()
                .allowsHitTesting(false)
        }
    }
}

extension EnvironmentValues {
    /// Экран размыт под списком: крутить в нём анимации незачем, а размытие из-за них пересчитывается каждый кадр.
    @Entry var isCovered = false
}

/// Кольцо «работает»: дорожка и бегущая дуга.
struct WorkingMark: View {
    var size: CGFloat = 20
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.isCovered) private var isCovered

    var body: some View {
        TimelineView(.animation(paused: reduceMotion || isCovered)) { context in
            let turn = context.date.timeIntervalSinceReferenceDate.truncatingRemainder(dividingBy: 1)
            Circle()
                .stroke(BBColor.line, lineWidth: 1.98)
                .overlay {
                    Circle().trim(from: 0, to: 0.625)
                        .stroke(BBColor.text, lineWidth: 1.98)
                        .rotationEffect(.degrees((reduceMotion ? 0 : turn * 360) - 90))
                }
        }
        .padding(1.99)
        .frame(width: size, height: size)
        .accessibilityLabel("Работает")
    }
}

/// Ждём сервер поверх экрана, который остаётся рабочим. Быстрый ответ обходится без неё.
struct BusyMark: View {
    let isShown: Bool
    let title: String

    var body: some View {
        ZStack {
            if isShown {
                WorkingMark().padding(14).bbGlass(in: .circle, isInteractive: false).accessibilityLabel(title).transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2).delay(isShown ? 0.3 : 0), value: isShown)
        .allowsHitTesting(false)
    }
}

/// Две дуги расхода из сайдбара bb: заливка — сколько потрачено, риска — сколько прошло времени, красное — перерасход.
struct UsageMark: View {
    let rings: UsageRings
    var size: CGFloat = 32

    var body: some View {
        ZStack {
            arc(rings.session, start: -50, sweep: 100)
            arc(rings.week, start: -80, sweep: -200)
            RoundedRectangle(cornerRadius: unit * 1.4).fill(BBColor.text.opacity(0.35))
                .frame(width: unit * 6.5, height: unit * 6.5).rotationEffect(.degrees(45))
        }
        .frame(width: size, height: size)
    }

    /// Рисунок в плагине размечен на поле 24×24.
    private var unit: CGFloat { size / 24 }

    private func arc(_ ring: UsageRings.Ring?, start: Double, sweep: Double) -> some View {
        let used = ring?.used ?? 0
        let onPace = ring?.isShort == true ? min(used, ring?.elapsed ?? 0) : used
        return ZStack {
            ZStack {
                line(start, sweep, to: 1, BBColor.text.opacity(0.2))
                if used > onPace { line(start, sweep, to: used, BBColor.failed) }
                if onPace > 0 { line(start, sweep, to: onPace, BBColor.text) }
                // Вокруг риски просвет, чтобы она не сливалась с дугой.
                if let elapsed = ring?.elapsed { tick(start + sweep * elapsed, width: 4, length: 6).blendMode(.destinationOut) }
            }
            .compositingGroup()
            if let elapsed = ring?.elapsed { tick(start + sweep * elapsed, width: 1.8, length: 4.4).foregroundStyle(BBColor.text) }
        }
    }

    private func line(_ start: Double, _ sweep: Double, to end: Double, _ color: Color) -> some View {
        UsageArc(start: start, sweep: sweep, end: end)
            .stroke(color, style: StrokeStyle(lineWidth: unit * 2.2, lineCap: .round))
    }

    private func tick(_ angle: Double, width: CGFloat, length: CGFloat) -> some View {
        Capsule().frame(width: unit * width, height: unit * length).offset(y: -unit * 10).rotationEffect(.degrees(angle))
    }
}

/// Дуга от `start` градусов по часовой от верха; отрицательный `sweep` ведёт её против часовой.
private struct UsageArc: Shape {
    let start: Double
    let sweep: Double
    let end: Double

    func path(in rect: CGRect) -> Path {
        Path { path in
            path.addRelativeArc(center: CGPoint(x: rect.midX, y: rect.midY), radius: rect.width / 24 * 10.6,
                                startAngle: .degrees(start - 90), delta: .degrees(sweep * end))
        }
    }
}

struct WaitingMark: View {
    var body: some View {
        Circle().fill(BBColor.waiting).padding(5.5)
            .overlay { Circle().stroke(BBColor.waiting, lineWidth: 1.8).padding(1.9) }
            .frame(width: 20, height: 20)
            .accessibilityLabel("Ждёт ответа")
    }
}

struct UnreadMark: View {
    var body: some View {
        Circle().fill(BBColor.text).padding(1)
            .overlay {
                Path { path in
                    path.move(to: CGPoint(x: 6.5, y: 10.3))
                    path.addLine(to: CGPoint(x: 8.9, y: 12.7))
                    path.addLine(to: CGPoint(x: 13.6, y: 7.7))
                }
                .stroke(BBColor.background, style: StrokeStyle(lineWidth: 1.7, lineCap: .round, lineJoin: .round))
            }
            .frame(width: 20, height: 20)
            .accessibilityLabel("Есть новый ответ")
    }
}

struct FailedMark: View {
    var size: CGFloat = 20

    var body: some View {
        Circle().stroke(BBColor.failed, lineWidth: 1.8).padding(1.9)
            .overlay {
                VStack(spacing: size * 0.1) {
                    Capsule().frame(width: 1.8, height: size * 0.26)
                    Circle().frame(width: 2, height: 2)
                }
                .foregroundStyle(BBColor.failed)
            }
            .frame(width: size, height: size)
            .accessibilityLabel("Ошибка")
    }
}

/// «5 мин», «2 ч», «3 дн», дальше дата: в строке списка мало места.
func shortAge(since date: Date, now: Date = .now) -> String {
    let minutes = Int(now.timeIntervalSince(date) / 60)
    return switch minutes {
    case ..<1: "сейчас"
    case ..<60: "\(minutes) мин"
    case ..<(24 * 60): "\(minutes / 60) ч"
    case ..<(7 * 24 * 60): "\(minutes / (24 * 60)) дн"
    default: date.formatted(.dateTime.day().month(.abbreviated).locale(Locale(identifier: "ru_RU")))
    }
}
