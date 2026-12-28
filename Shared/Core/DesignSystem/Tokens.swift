import SwiftUI
import UIKit

/// Цвета.
/// Где возможно — системные семантические токены (адаптируются к Light/Dark, accessibility).
/// Кастомные брендовые токены заданы парой light/dark и резолвятся динамически,
/// поэтому их можно смешивать с системными (`Color.primary` и т.п.) без «белого на белом».
enum SoloColor {
    static let background = Color(UIColor.systemGroupedBackground)
    static let cardBackground = Color(UIColor.secondarySystemGroupedBackground)

    static let labelPrimary = Color.primary
    static let labelSecondary = Color.secondary
    static let labelTertiary = Color(UIColor.tertiaryLabel)

    static let separator = Color(UIColor.separator)
    static let neutral200 = Color(UIColor.systemGray5)
    static let neutral100 = Color(UIColor.systemGray6)

    // Брендовые (Figma-specific, не из системной палитры)
    static let brandGreen = Color.solo(light: 0x22C55E, dark: 0x30D158)
    static let overBudgetHatch = Color.solo(light: 0xFFE1E1, dark: 0x4D2626)
    /// Лимит пробит: кольцо категории, суммы сверх плана. Системный красный, чтобы сигнал
    /// читался так же, как в остальной системе.
    static let overBudget = Color.solo(light: 0xFF3B30, dark: 0xFF453A)

    // Service chips — системные fill'ы, чтобы адаптироваться к Light/Dark
    static let chipBackground = Color(UIColor.secondarySystemFill)
    static let chipActiveText = Color.primary
    static let chipInactiveText = Color.secondary

    // MARK: - Finance / Thoughts surface (Figma)
    // Макет нарисован в светлой палитре; dark-варианты подобраны по системной шкале
    // (systemBackground / secondarySystemBackground), чтобы карточки читались на фоне.

    /// Поверхность дашборда (#F8F8F8) — хвост hero-градиента и фон контента.
    static let financeSurface = Color.solo(light: 0xF8F8F8, dark: 0x000000)
    /// Карточки дашборда (#FFFFFF).
    static let financeCard = Color.solo(light: 0xFFFFFF, dark: 0x1C1C1E)
    /// general/foreground (#0A0A0A) — основной текст.
    static let foreground = Color.solo(light: 0x0A0A0A, dark: 0xFFFFFF)
    /// labels/secondary — вторичный текст.
    static let secondaryText = Color.solo(
        light: UIColor(red: 60/255, green: 60/255, blue: 67/255, alpha: 0.6),
        dark: UIColor(red: 235/255, green: 235/255, blue: 245/255, alpha: 0.6)
    )
    /// grays/gray-6 (#F2F2F7) — трек прогресс-бара.
    static let track = Color.solo(light: 0xF2F2F7, dark: 0x2C2C2E)
    /// accents/blue — выбранная вкладка таб-бара, акцент.
    static let accentBlue = Color.solo(light: 0x0088FF, dark: 0x0A84FF)

    /// Верхний (самый насыщенный) стоп hero-градиента.
    static let heroBlueTop = Color.solo(light: 0x005FFF, dark: 0x0047D6)

    /// Заливка прогресс-бара бюджета (#3A81F6 → #6D9FF1) — лежит на синем, тема не влияет.
    static let budgetFillStart = Color(hex: 0x3A81F6)
    static let budgetFillEnd = Color(hex: 0x6D9FF1)

    // MARK: - Thoughts (Figma)

    /// Фон чипа папки/тега на карточке.
    static let chipSurface = Color.solo(light: 0xF8F8F8, dark: 0x2C2C2E)
    /// labels-vibrant/secondary — текст и иконка чипа метаданных.
    static let chipMetaText = Color.solo(light: 0x727272, dark: 0x9A9AA0)
    /// Бирюзовый акцент раздела «Мысли» (#05A3D1 из макета страницы заметки): волна и
    /// play-кнопка плеера, пульсация «Транскрибирую…». Остальное приложение живёт
    /// на `accentBlue` — этот токен только для модуля Thoughts.
    static let thoughtsAccent = Color.solo(light: 0x05A3D1, dark: 0x2BB8E4)
    /// Проигранная часть волны аудио и play-кнопка.
    static let waveformPlayed = thoughtsAccent
    /// Непроигранная часть волны.
    static let waveformPending = Color.solo(light: 0xD6D6D6, dark: 0x48484A)

    // MARK: - Мысли v3 (Figma «Мысли · v3»)

    /// Фон экранов «Мыслей» (фон/главная #F9F8F7) — тёплее, чем серый дашборда.
    static let thoughtsSurface = Color.solo(light: 0xF9F8F7, dark: 0x000000)
    /// Лист заметки (backgrounds/primary): белый, как страница в Заметках.
    static let notePage = Color(UIColor.systemBackground)
    /// Карточки и сгруппированные строки (backgrounds-grouped/secondary).
    static let thoughtsCard = Color.solo(light: 0xFFFFFF, dark: 0x1C1C1E)
    /// separators/non-opaque — разделитель строк внутри группы.
    static let thoughtsSeparator = Color.solo(
        light: UIColor(white: 0, alpha: 0.12),
        dark: UIColor(white: 1, alpha: 0.15)
    )
    /// fills/tertiary — плашки, чипы, полоски-заглушки.
    static let fillTertiary = Color(UIColor.tertiarySystemFill)
    /// fills/quaternary — самые тихие подложки.
    static let fillQuaternary = Color(UIColor.quaternarySystemFill)
    /// Плашка «Solo не на связи» и прочие нейтральные статусы в заметке.
    static let statusNeutral = Color.solo(light: 0xEFEFEF, dark: 0x2C2C2E)
    /// Плашка ошибки («В записи нет речи», «Не получилось расшифровать»).
    static let statusError = Color.solo(light: 0xFDE4E2, dark: 0x3A1F1D)
    /// Плашка ожидания («Загружено 2:10 из 4:12», «Загрузка распознавания речи»)
    /// и подсветка выбранного голосового фрагмента.
    static let statusInfo = Color.solo(light: 0xE6F1FC, dark: 0x16273A)
    /// Системный красный — «Удалить», «Идёт запись».
    static let destructive = Color(UIColor.systemRed)
    /// Галочка в отмеченном кружке чек-листа — цвет фона поверх «чернильного» кружка.
    static let taskCheckmark = Color(UIColor.systemBackground)
    /// Карточка ссылки в тексте заметки (fills/quaternary) и плашка иконки на ней.
    static let linkCardSurface = Color(UIColor.quaternarySystemFill)
    static let linkIconSurface = Color(UIColor.systemBackground)

    // MARK: - Чат с агентом (Figma)

    /// Полотно ленты чата (#F8F8F8) — то же, что поверхность дашборда.
    static let chatSurface = financeSurface
    /// Пузырь вопроса пользователя (#F0F0F0).
    static let chatUserBubble = Color.solo(light: 0xF0F0F0, dark: 0x2C2C2E)

    // MARK: - Hero-градиент

    /// Кривая hero-градиента из Figma `radialGradient`: (location, доля синего).
    /// Стопы Figma — это easing от поверхности к `heroBlueTop`, поэтому храним саму кривую,
    /// а цвета интерполируем для текущей темы.
    private static let heroCurve: [(location: CGFloat, blend: CGFloat)] = [
        (0.00, 0.000), (0.07, 0.008), (0.13, 0.036), (0.20, 0.081),
        (0.27, 0.149), (0.33, 0.230), (0.40, 0.331), (0.47, 0.444),
        (0.53, 0.556), (0.60, 0.669), (0.67, 0.770), (0.73, 0.851),
        (0.80, 0.919), (0.87, 0.964), (0.93, 0.992), (1.00, 1.000)
    ]

    /// Стопы hero-градиента в порядке radial: центр (низ, поверхность) → край (верх, синий).
    static let heroGradientStops: [Gradient.Stop] = heroCurve.map { stop in
        Gradient.Stop(
            color: Color.solo(
                light: UIColor(hex: 0xF8F8F8).mixed(with: UIColor(hex: 0x005FFF), amount: stop.blend),
                dark: UIColor(hex: 0x000000).mixed(with: UIColor(hex: 0x0047D6), amount: stop.blend)
            ),
            location: stop.location
        )
    }
}

extension Color {
    /// Инициализация из 0xRRGGBB.
    init(hex: UInt32) {
        self.init(uiColor: UIColor(hex: hex))
    }

    /// Динамический цвет: резолвится по текущей теме (в т.ч. внутри виджетов).
    static func solo(light: UIColor, dark: UIColor) -> Color {
        Color(uiColor: UIColor { $0.userInterfaceStyle == .dark ? dark : light })
    }

    static func solo(light: UInt32, dark: UInt32) -> Color {
        solo(light: UIColor(hex: light), dark: UIColor(hex: dark))
    }
}

extension UIColor {
    convenience init(hex: UInt32) {
        self.init(
            red: CGFloat((hex >> 16) & 0xFF) / 255,
            green: CGFloat((hex >> 8) & 0xFF) / 255,
            blue: CGFloat(hex & 0xFF) / 255,
            alpha: 1
        )
    }

    /// Линейная интерполяция в sRGB: 0 — self, 1 — other.
    func mixed(with other: UIColor, amount: CGFloat) -> UIColor {
        var r1: CGFloat = 0, g1: CGFloat = 0, b1: CGFloat = 0, a1: CGFloat = 0
        var r2: CGFloat = 0, g2: CGFloat = 0, b2: CGFloat = 0, a2: CGFloat = 0
        getRed(&r1, green: &g1, blue: &b1, alpha: &a1)
        other.getRed(&r2, green: &g2, blue: &b2, alpha: &a2)
        let t = min(max(amount, 0), 1)
        return UIColor(
            red: r1 + (r2 - r1) * t,
            green: g1 + (g2 - g1) * t,
            blue: b1 + (b2 - b1) * t,
            alpha: a1 + (a2 - a1) * t
        )
    }
}

enum SoloRadius {
    static let card: CGFloat = 20
    static let chip: CGFloat = 100
    static let pill: CGFloat = 296
}

/// Плавающие стеклянные контролы у нижнего края карточки сервиса (таб-бар, «+», запись).
/// Скругления концентричны: угол карточки = радиус капсулы + отступ от края,
/// а линза селектора внутри капсулы = радиус капсулы − зазор `ServiceTabBar`.
enum SoloChrome {
    static let barHeight: CGFloat = 48
    /// Отступ контролов от нижнего и боковых краёв карточки.
    static let edgeInset: CGFloat = 12
    /// Нижние углы карточки сервиса: 24 + 12 = 36.
    static let cardBottomRadius: CGFloat = barHeight / 2 + edgeInset
}

enum SoloSpacing {
    static let cardPadding: CGFloat = 15
    static let sectionGap: CGFloat = 27
    static let screenHorizontal: CGFloat = 21
}
