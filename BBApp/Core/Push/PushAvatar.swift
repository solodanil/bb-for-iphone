import Intents
import UIKit
import UserNotifications

/// Иконка проекта вместо иконки приложения. iOS ставит её только сообщениям от собеседника, а bb показывает
/// маленьким значком в углу. Собеседником становится тред.
nonisolated enum PushAvatar {
    enum Art: Hashable, Sendable {
        case logo(Data)
        case glyph(String, color: String?)
    }

    /// Своя иконка проекта, а без неё иконка ближайшей папки. `nil`: уведомление останется с обычной иконкой bb.
    static func art(of project: String, in folders: ProjectFolders) -> Art? {
        let chain = folders.chain("project:" + project)
        guard let icon = chain.lazy.compactMap({ folders.icons[$0] }).first else { return nil }
        if icon.hasPrefix("glyph:") { return .glyph(String(icon.dropFirst("glyph:".count)), color: chain.lazy.compactMap { folders.folders[$0]?.color }.first) }
        return ProjectFolders.picture(icon).map(Art.logo)
    }

    /// Иконка не должна задерживать само уведомление, поэтому ждём недолго, а без связи берём прошлую раскладку.
    static func load(thread: String, client: SharedClient = SharedClient(timeout: 5)) async -> Data? {
        guard let project = try? await client.request("GET", "threads/\(thread)")["projectId"]?.string else { return nil }
        async let layout = rpc("layout_get", client)
        async let icons = rpc("icons_get", client)
        let file = URL.cachesDirectory.appending(path: "push-folders.json")
        let raw: JSONValue
        if let layout = await layout, let icons = await icons {
            raw = ["layout": layout, "icons": icons]
            try? raw.data().write(to: file, options: [.atomic, .completeFileProtectionUntilFirstUserAuthentication])
        } else {
            guard let data = try? Data(contentsOf: file), let saved = try? JSONValue(data: data) else { return nil }
            raw = saved
        }
        return ProjectFolders(raw).flatMap { art(of: project, in: $0) }.flatMap(draw)
    }

    private static func rpc(_ method: String, _ client: SharedClient) async -> JSONValue? {
        guard let json = try? await client.request("POST", "plugins/project-folders/rpc/\(method)", .null), json["ok"]?.bool == true else { return nil }
        return json["result"]
    }

    // MARK: Рисунок

    private static let side: CGFloat = 40
    /// Фон одинаковый в обеих темах: картинка уходит в уведомление один раз.
    private static let plate = UIColor(red: 0.875, green: 0.882, blue: 0.898, alpha: 1), ink = UIColor(white: 0.2, alpha: 1)

    /// Круг вырезает iOS. Логотип со своим фоном занимает его целиком, прозрачный стоит на светлом.
    static func draw(_ art: Art) -> Data? {
        let image: UIImage, part: CGFloat
        switch art {
        case .logo(let data):
            guard let logo = IconPicture.image(data) else { return nil }
            image = logo.isTemplate ? logo.withTintColor(ink, renderingMode: .alwaysOriginal) : logo
            part = fillsCircle(logo) ? 1 : 0.65
        case .glyph(let name, let color):
            guard let glyph = UIImage(named: "glyph-" + name) ?? UIImage(named: "glyph-folder") else { return nil }
            image = glyph.withTintColor(ProjectFolders.color(color).map(UIColor.init(rgb:)) ?? ink, renderingMode: .alwaysOriginal)
            part = 0.55
        }
        let format = UIGraphicsImageRendererFormat()
        format.scale = 3
        format.opaque = true
        return UIGraphicsImageRenderer(size: CGSize(width: side, height: side), format: format).pngData { context in
            plate.setFill()
            context.fill(CGRect(x: 0, y: 0, width: side, height: side))
            context.cgContext.interpolationQuality = .high
            let scale = side * part / max(image.size.width, image.size.height)
            let size = CGSize(width: image.size.width * scale, height: image.size.height * scale)
            image.draw(in: CGRect(x: (side - size.width) / 2, y: (side - size.height) / 2, width: size.width, height: size.height))
        }
    }

    /// Непрозрачен ли логотип вдоль всего круга, по которому его обрежет iOS. Скруглённые углы не мешают, они за кругом.
    static func fillsCircle(_ image: UIImage) -> Bool {
        guard let cgImage = image.cgImage else { return false }
        let side = 64
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        let isDrawn = pixels.withUnsafeMutableBytes { buffer in
            guard let context = CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                                          space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
            context.draw(cgImage, in: CGRect(x: 0, y: 0, width: side, height: side))
            return true
        }
        return isDrawn && (0..<24).allSatisfy { step in
            let angle = Double(step) * .pi / 12
            return pixels[(Int(32 + 29 * sin(angle)) * side + Int(32 + 29 * cos(angle))) * 4 + 3] >= 230
        }
    }

    // MARK: Уведомление

    /// Заголовком станет имя собеседника, поэтому им остаётся название треда.
    static func dress(_ content: UNNotificationContent, thread: String, avatar: Data) -> UNNotificationContent {
        guard let content = content.mutableCopy() as? UNMutableNotificationContent else { return content }
        // Подзаголовка у сообщений нет, iOS его выбрасывает. «Разрешить команду?» терять нельзя: ставим первой строкой.
        if !content.subtitle.isEmpty {
            content.body = content.subtitle + "\n" + content.body
            content.subtitle = ""
        }
        let sender = INPerson(personHandle: INPersonHandle(value: thread, type: .unknown), nameComponents: nil, displayName: content.title,
                              image: INImage(imageData: avatar), contactIdentifier: nil, customIdentifier: thread)
        let intent = INSendMessageIntent(recipients: nil, outgoingMessageType: .outgoingMessageText, content: content.body, speakableGroupName: nil,
                                         conversationIdentifier: thread, serviceName: nil, sender: sender, attachments: nil)
        return (try? content.updating(from: intent)) ?? content
    }
}

private nonisolated extension UIColor {
    convenience init(rgb: UInt32) {
        self.init(red: CGFloat(rgb >> 16 & 0xFF) / 255, green: CGFloat(rgb >> 8 & 0xFF) / 255, blue: CGFloat(rgb & 0xFF) / 255, alpha: 1)
    }
}
