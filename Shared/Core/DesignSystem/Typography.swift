import SwiftUI

/// Типографика — приоритет на системные text styles (Dynamic Type, accessibility).
/// Маппинг с Figma:
/// - Large Title Emphasized 34/41 → .largeTitle + .bold (iOS .largeTitle = 34pt по умолчанию)
/// - Heading 3 24/28.8 medium     → .title2 + .medium
/// - Footnote Semibold 15/20      → .subheadline + .semibold (subheadline = 15pt)
/// - Body 16/Regular              → .body
/// - Pill control 17/Medium       → .body + .medium
extension Text {
    func soloLargeTitle() -> some View {
        self.font(.largeTitle.bold())
            .foregroundStyle(.primary)
    }

    func soloHeading3() -> some View {
        self.font(.title2.weight(.medium))
            .foregroundStyle(.primary)
    }

    func soloSectionLabel() -> some View {
        self.font(.subheadline.weight(.semibold))
            .foregroundStyle(.secondary)
    }

    func soloBody() -> some View {
        self.font(.body)
            .foregroundStyle(.primary)
    }

    func soloPillControl() -> some View {
        self.font(.body.weight(.medium))
    }

    func soloChipLabel() -> some View {
        self.font(.body.weight(.semibold))
    }

    // MARK: - Finance redesign (Figma)

    /// Title2 Emphasized 22/28 Bold — заголовки секций дашборда (#0A0A0A).
    func soloSectionTitle() -> some View {
        self.font(.system(size: 22, weight: .bold))
            .tracking(-0.26)
            .foregroundStyle(SoloColor.foreground)
    }

    /// Body Emphasized 17/22 Semibold — названия строк/карточек (#0A0A0A).
    func soloBodyEmphasized() -> some View {
        self.font(.system(size: 17, weight: .semibold))
            .tracking(-0.43)
            .foregroundStyle(SoloColor.foreground)
    }

    /// Body Regular 17/22 — подписи строк, вторичный текст.
    func soloBodyRegular() -> some View {
        self.font(.system(size: 17, weight: .regular))
            .tracking(-0.43)
    }

    // MARK: - Thoughts

    /// Заголовок карточки заметки — Title3 Emphasized 20/25.
    func soloCardTitle() -> some View {
        self.font(.system(size: 20, weight: .semibold))
            .tracking(-0.45)
            .foregroundStyle(SoloColor.foreground)
    }

    /// Subheadline 15/20 — превью заметки, вторичные строки.
    func soloSubheadline() -> some View {
        self.font(.system(size: 15, weight: .regular))
            .tracking(-0.23)
    }

    /// Footnote 13/18 — штампы времени, счётчики, мелкие подписи.
    func soloFootnote() -> some View {
        self.font(.system(size: 13, weight: .regular))
            .tracking(-0.08)
    }

    /// Текст заметки (саммери, транскрипт) — как тело заметки в системных Заметках:
    /// системный body (17/22, Dynamic Type), стандартный интерлиньяж без разрядки.
    func soloNoteBody() -> some View {
        self.font(.body)
            .foregroundStyle(SoloColor.labelPrimary)
            .lineSpacing(2)
    }

    /// Заголовок секции контента («сегодня», «саммери», «записи на девайсе») —
    /// 15 Semibold, вторичный цвет: отделяет секции, не соревнуясь с карточками.
    func soloSectionHeader() -> some View {
        self.font(.system(size: 15, weight: .semibold))
            .tracking(-0.23)
            .foregroundStyle(SoloColor.secondaryText)
    }

    /// Крупный заголовок вкладки (34 Bold) — как system Large Title.
    func soloScreenTitle() -> some View {
        self.font(.system(size: 34, weight: .bold))
            .tracking(0.4)
            .foregroundStyle(SoloColor.foreground)
    }

    /// «дельта» — заголовок hero 22 Bold (белый).
    func soloHeroCaption() -> some View {
        self.font(.system(size: 22, weight: .bold))
            .tracking(-0.26)
            .foregroundStyle(.white)
    }

    /// Большое число hero: SF Pro Expanded Black 66 (белое).
    func soloHeroAmount() -> some View {
        self.font(.system(size: 56, weight: .black))
            .fontWidth(.expanded)
            .foregroundStyle(.white)
    }
}
