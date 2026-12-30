import SwiftDraw
import UIKit

/// Картинка иконки с сервера. SVG iOS из данных не читает, поэтому его рисует SwiftDraw.
nonisolated enum IconPicture {
    /// Самая крупная иконка в приложении 52 pt, на экране 3x это 156 пикселей.
    private static let side: CGFloat = 64
    /// До `<svg` бывают объявление XML, комментарии и DOCTYPE.
    private static let head = 4096

    /// У картинки в режиме шаблона нет своих цветов: её красит тот, кто показывает.
    static func image(_ data: Data) -> UIImage? {
        guard String(decoding: data.prefix(head), as: UTF8.self).range(of: "<svg", options: .caseInsensitive) != nil else { return UIImage(data: data) }
        guard let svg = SVG(data: data) else { return nil }
        let longest = max(svg.size.width, svg.size.height)
        guard longest.isFinite, svg.size.width > 0, svg.size.height > 0 else { return nil }
        let size = CGSize(width: svg.size.width / longest * side, height: svg.size.height / longest * side)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = false
        // Холст всегда квадратный: вытянутый знак встаёт по центру.
        let image = UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).image { context in
            context.cgContext.draw(svg, in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
        return hasOwnColors(String(decoding: data, as: UTF8.self)) ? image : image.withRenderingMode(.alwaysTemplate)
    }

    /// Знак, где всё нарисовано через `currentColor`, должен брать цвет у темы, иначе в тёмной он останется чёрным.
    static func hasOwnColors(_ svg: String) -> Bool {
        let svg = svg.lowercased()
        guard svg.contains("currentcolor"), !svg.contains("<image") else { return true }
        return svg.matches(of: #/(?:fill|stroke|color)\s*[=:]\s*["']?\s*([^"';\s}>]+)/#)
            .contains { !["currentcolor", "none", "inherit", "transparent"].contains($0.1) }
    }
}

nonisolated extension UIImage {
    var isTemplate: Bool { renderingMode == .alwaysTemplate }
}
