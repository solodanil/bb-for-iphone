import Foundation
import Testing
@testable import BBApp

@MainActor struct PictureGalleryTests {
    private let pictures = ["a", "b", "c"].map { PendingInteraction.Picture(id: $0, title: $0) }
    private func url(_ id: String) -> URL { URL(filePath: "/tmp/\(id).png") }

    @Test func brokenPictureCanBeRetriedAndDoesNotHoldOthers() async {
        let gallery = PictureGallery()
        var isBroken = true
        let source: PictureGallery.Source = { picture in
            if picture.id == "b", isBroken { throw APIError.network }
            if picture.id == "c" { throw APIError.http(status: 404, code: nil) }
            return URL(filePath: "/tmp/\(picture.id).png")
        }
        await gallery.show(pictures, from: source)
        #expect(gallery.phases == ["a": .ready(url("a")), "b": .failed("Нет сети"), "c": .failed("Картинки больше нет")])
        await gallery.open(pictures[1])
        #expect(gallery.page == nil, "незагруженную открывать нечем")
        await gallery.open(pictures[0])
        #expect(gallery.page == url("a") && gallery.pages == [url("a")])
        isBroken = false
        await gallery.load(pictures[1], from: source)
        await gallery.open(pictures[1])
        #expect(gallery.page == url("b") && gallery.pages == [url("a"), url("b")])
    }

    @Test func openingWaitsForNeighboursButNotForever() async throws {
        let gallery = PictureGallery(patience: .milliseconds(100))
        let loading = Task {
            await gallery.show(pictures) { picture in
                if picture.id == "c" { try await Task.sleep(for: .seconds(60)) }
                return URL(filePath: "/tmp/\(picture.id).png")
            }
        }
        defer { loading.cancel() }
        for _ in 0..<400 where gallery.phases["a"] != .ready(url("a")) || gallery.phases["b"] != .ready(url("b")) { try await Task.sleep(for: .milliseconds(5)) }
        await gallery.open(pictures[0])
        #expect(gallery.pages == [url("a"), url("b")] && gallery.opening == nil)
    }

    @Test func pictureGetsNameAndTypeForPreview() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let gif = folder.appending(path: "img_1"), text = folder.appending(path: "img_2")
        try #require(Data(base64Encoded: "R0lGODlhAQABAIAAAAAAAP///yH5BAEAAAAALAAAAAABAAEAAAIBRAA7")).write(to: gif)
        try Data("не картинка".utf8).write(to: text)
        #expect(await RemoteFiles.picture(gif, title: "До/после")?.lastPathComponent == "До_после.gif")
        #expect(await RemoteFiles.picture(text, title: "Текст") == nil)
        #expect(!FileManager.default.fileExists(atPath: text.path), "повтор скачает её заново")
    }
}
