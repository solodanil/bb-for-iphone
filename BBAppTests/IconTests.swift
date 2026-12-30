import Foundation
import Testing
import UIKit
@testable import BBApp

struct IconPictureTests {
    private func svg(_ body: String, box: String = "0 0 24 24") -> Data {
        Data("<?xml version=\"1.0\"?><!-- знак --><svg xmlns=\"http://www.w3.org/2000/svg\" viewBox=\"\(box)\">\(body)</svg>".utf8)
    }

    /// Цвет точки, координаты от 0 до 1 от левого верхнего угла.
    private func pixel(_ image: UIImage, _ x: Double, _ y: Double) throws -> [UInt8] {
        let source = try #require(image.cgImage), side = 100
        var pixels = [UInt8](repeating: 0, count: side * side * 4)
        pixels.withUnsafeMutableBytes { buffer in
            CGContext(data: buffer.baseAddress, width: side, height: side, bitsPerComponent: 8, bytesPerRow: side * 4,
                      space: CGColorSpace(name: CGColorSpace.sRGB)!, bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue)?
                .draw(source, in: CGRect(x: 0, y: 0, width: side, height: side))
        }
        let start = (Int(y * Double(side)) * side + Int(x * Double(side))) * 4
        return Array(pixels[start..<start + 4])
    }

    @Test func drawsColoredSVG() throws {
        let image = try #require(IconPicture.image(svg("<rect width=\"24\" height=\"12\" fill=\"#ff0000\"/>")))
        #expect(!image.isTemplate && image.size == CGSize(width: 64, height: 64))
        let top = try pixel(image, 0.5, 0.25)
        #expect(top[0] > 240 && top[1] < 15 && top[3] > 240, "верх красный, картинка не перевёрнута")
        #expect(try pixel(image, 0.5, 0.75)[3] == 0, "фон прозрачный")
    }

    @Test func wideSVGKeepsProportions() throws {
        let image = try #require(IconPicture.image(svg("<rect width=\"40\" height=\"10\" fill=\"#00f\"/>", box: "0 0 40 10")))
        #expect(image.size == CGSize(width: 64, height: 64))
        #expect(try pixel(image, 0.5, 0.5)[3] > 240)
        #expect(try pixel(image, 0.5, 0.2)[3] == 0)
    }

    @Test func currentColorBecomesTemplate() throws {
        #expect(try #require(IconPicture.image(svg("<path fill=\"currentColor\" d=\"M0 0h24v24z\"/>"))).isTemplate)
        #expect(!IconPicture.hasOwnColors("<svg fill=\"none\" stroke='currentColor' fill-rule=\"evenodd\">"))
        #expect(!IconPicture.hasOwnColors("<svg><style>.a{fill:currentColor}</style>"))
        #expect(IconPicture.hasOwnColors("<svg fill=\"currentColor\"><path fill=\"#fff\"/>"))
        #expect(IconPicture.hasOwnColors("<svg fill=\"currentColor\"><stop stop-color=\"red\"/>"))
        #expect(IconPicture.hasOwnColors("<svg><path d=\"M0 0\"/>"), "без цветов SVG чёрный, как в браузере")
    }

    @Test func readsRasterAndRejectsJunk() throws {
        let png = UIGraphicsImageRenderer(size: CGSize(width: 8, height: 8)).pngData { $0.fill(CGRect(x: 0, y: 0, width: 8, height: 8)) }
        #expect(IconPicture.image(png)?.isTemplate == false)
        #expect(IconPicture.image(Data("<svg".utf8)) == nil)
        #expect(IconPicture.image(Data([1, 2])) == nil)
    }
}

struct AgentLogoTests {
    @Test func readsTintAndSurvivesCache() async throws {
        let agent: JSONValue = ["id": "acp-new", "logoUrl": "/logo", "strings": ["iconTint": ["light": "#111827", "dark": "#F5F5F5"]]]
        let logo = try #require(AgentLogo(agent: agent, data: Data("<svg/>".utf8)))
        #expect(logo.light == 0x111827 && logo.dark == 0xF5F5F5)
        let plain = try #require(AgentLogo(agent: ["id": "acp-plain", "strings": ["iconTint": .null]], data: Data([1])))
        #expect(plain.light == nil && plain.dark == nil)
        #expect(AgentLogo.color("red") == nil && AgentLogo.color("#12345") == nil)

        let root = URL.temporaryDirectory.appending(path: UUID().uuidString)
        defer { try? FileManager.default.removeItem(at: root) }
        let cache = DiskCache(root: root)
        #expect(await cache.agentLogos().isEmpty)
        await cache.save(agentLogos: [logo, plain])
        #expect(await cache.agentLogos() == [logo, plain])
    }
}
