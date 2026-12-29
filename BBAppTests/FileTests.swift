import Foundation
import Testing
@testable import BBApp

struct AnswerPartTests {
    @Test func picturesStandApartFromText() {
        let text = "Вот экран:\n\n![Экран](/tmp/a%20b.png)\n\nи `код`.\n```\n![нет](/tmp/c.png)\n```"
        #expect(AnswerPart.parts(of: text, thread: "t") == [
            .text("Вот экран:"), .image(RemoteFile(place: .thread("t"), path: "/tmp/a b.png")), .text("и `код`.\n```\n![нет](/tmp/c.png)\n```"),
        ])
    }

    @Test func relativePictureStaysText() {
        #expect(AnswerPart.parts(of: "![Экран](a.png) рядом", thread: "t") == [.text("![Экран](a.png) рядом")])
        #expect(AnswerPart.parts(of: "Просто текст", thread: "t") == [.text("Просто текст")])
    }

    @Test func webPictureKeepsItsAddress() throws {
        let url = try #require(URL(string: "https://example.com/a.png"))
        #expect(AnswerPart.parts(of: "до ![](https://example.com/a.png) после", thread: "t")
            == [.text("до"), .image(RemoteFile(place: .web(url), path: url.absoluteString, name: "a.png")), .text("после")])
    }
}

struct MultipartTests {
    @Test func bodyHasOneFileAndSafeName() throws {
        let file = URL.temporaryDirectory.appending(path: UUID().uuidString)
        try Data("привет".utf8).write(to: file)
        defer { try? FileManager.default.removeItem(at: file) }
        let form = Multipart(name: "от\"чёт\r\n.md", type: "text/markdown", file: file)
        #expect(String(decoding: try form.body(), as: UTF8.self) == "--\(form.boundary)\r\nContent-Disposition: form-data; name=\"file\"; filename=\"от_чёт_.md\"\r\nContent-Type: text/markdown\r\n\r\nпривет\r\n--\(form.boundary)--\r\n")
    }
}

@MainActor struct AttachmentOutboxTests {
    @Test func uploadsOnceEvenWhenSendingIsRepeated() async throws {
        var uploads = 0, attempts = 0
        var sent: OutgoingMessage?
        let outbox = Outbox(source: .init(
            upload: { attachment, _ in
                uploads += 1
                if uploads == 1 { throw APIError.network }
                return ["type": "localFile", "path": .string(attachment.name)]
            },
            send: { message in
                attempts += 1
                if attempts == 1 { throw APIError.network }
                sent = message
                return .sent(sequence: 5)
            },
            isDelivered: { _ in false }, save: { _ in }, queueChanged: { _, _ in }
        ), retryDelay: { _ in .milliseconds(5) })
        outbox.send("", attachments: [Attachment(name: "a.md", mimeType: "text/markdown", size: 3)], steers: true, to: "t", afterSequence: 0)
        for _ in 0..<400 where sent == nil { try await Task.sleep(for: .milliseconds(5)) }
        #expect(uploads == 2 && attempts == 2)
        #expect(sent?.attachments.first?.uploaded?["path"] == "a.md")
        let message = try #require(sent)
        let restored = OutgoingMessage(message.json)
        #expect(restored?.json == message.json && restored?.attachments == message.attachments && restored?.steers == true)
    }
}
