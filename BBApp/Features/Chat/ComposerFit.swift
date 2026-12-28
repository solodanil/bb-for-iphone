import UIKit

/// Сколько места займёт набранное. Считаем до раскладки: если ждать, пока строка перенесётся сама,
/// поле подпрыгивает на две строки и возвращается, потому что в раскрытом виде оно шире.
enum ComposerFit {
    /// Ширина кнопок по бокам в сжатом виде, когда есть что отправить.
    static let leading: CGFloat = 48
    static let trailing: CGFloat = 53
    /// Поля по бокам в раскрытом виде.
    static let side: CGFloat = 14
    static let maxLines = 8

    /// Раскрываемся чуть раньше, чем строка перенесётся на самом деле.
    private static let reserve: CGFloat = 3
    /// Сжимаемся, только когда освободилась заметная часть строки: иначе правка последнего слова дёргала бы поле туда и обратно.
    private static let comfort: CGFloat = 0.8

    static var font: UIFont { .preferredFont(forTextStyle: .body) }

    static func needsExpansion(_ text: String, width: CGFloat, wasExpanded: Bool, font: UIFont = font) -> Bool {
        if text.contains(where: \.isNewline) { return true }
        guard width > 0, !text.isEmpty else { return false }
        let room = width - leading - trailing - reserve
        // Самые узкие буквы шире двух точек: длинное можно не мерить на каждое нажатие.
        if CGFloat(text.count) * 2 > room { return true }
        // Пробелы в конце строку не переносят.
        let line = text.replacing(/\s+$/, with: "")
        return (line as NSString).size(withAttributes: [.font: font]).width > (wasExpanded ? room * comfort : room)
    }

    /// Выше полю такой ширины быть незачем. После смены ширины TextField до следующего нажатия помнит высоту,
    /// посчитанную в старой, и без этого предела поле поднималось бы на лишнюю строку и падало обратно.
    static func maxHeight(_ text: String, width: CGFloat?, font: UIFont = font) -> CGFloat {
        let count = CGFloat(lines(text, width: width, font: font))
        return (count * (font.lineHeight + font.leading) + (count - 1) * BBLeading.label).rounded(.up)
    }

    /// Считаем с запасом по ширине: лишняя строка не страшна, а скрытая мешала бы.
    static func lines(_ text: String, width: CGFloat?, font: UIFont = font) -> Int {
        guard let width, width > 12 else { return maxLines }
        // Пустую последнюю строку boundingRect не считает. Восемь строк даже из самых узких букв короче тысячи знаков.
        let shown = String(text.prefix(1000)) + (text.last?.isNewline == true ? "x" : "")
        let height = (shown as NSString).boundingRect(with: CGSize(width: width - 12, height: .greatestFiniteMagnitude), options: .usesLineFragmentOrigin,
                                                      attributes: [.font: font], context: nil).height
        return min(maxLines, max(1, Int((height / font.lineHeight).rounded())))
    }
}
