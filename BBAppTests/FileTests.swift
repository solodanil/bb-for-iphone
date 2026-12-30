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

struct RemoteFilesTests {
    @Test func copyOlderThanTheMessageIsNotUsed() async throws {
        let file = RemoteFile(place: .thread(UUID().uuidString), path: "/tmp/shot.png")
        let copy = try await RemoteFiles.save(Data("картинка".utf8), for: file)
        defer { RemoteFiles.forget(file) }
        #expect(RemoteFiles.known(file) == copy && RemoteFiles.isCurrent(copy, for: file))
        #expect(RemoteFiles.isCurrent(copy, for: file.mentioned(at: .now.addingTimeInterval(-60))))
        let again = file.mentioned(at: .now.addingTimeInterval(60))
        #expect(RemoteFiles.known(again) == copy && !RemoteFiles.isCurrent(copy, for: again), "по тому же пути уже другая картинка")
        let upload = RemoteFile(place: .project("p"), path: "a.png")
        #expect(upload.mentioned(at: .now) == upload, "вложения проекта не меняются")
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

struct PastedFileTests {
    @Test func picturesAndFilesAreAttached() {
        #expect(PastedFile.type(in: ["public.png"]) == "public.png")
        // Картинка из Safari: за ней адрес.
        #expect(PastedFile.type(in: ["public.jpeg", "public.url", "public.utf8-plain-text"]) == "public.jpeg")
        #expect(PastedFile.type(in: ["com.adobe.pdf"]) == "com.adobe.pdf")
        #expect(PastedFile.type(in: ["public.zip-archive"]) == "public.zip-archive")
        #expect(PastedFile.type(in: ["public.mpeg-4"]) == "public.mpeg-4")
    }

    @Test func textStaysText() {
        #expect(PastedFile.type(in: ["public.utf8-plain-text"]) == nil)
        #expect(PastedFile.type(in: ["public.url", "public.utf8-plain-text"]) == nil)
        #expect(PastedFile.type(in: ["com.apple.flat-rtfd", "public.utf8-plain-text"]) == nil)
        // Таблица отдаёт ещё и свой снимок.
        #expect(PastedFile.type(in: ["public.html", "public.utf8-plain-text", "public.png"]) == nil)
        #expect(PastedFile.type(in: []) == nil)
    }

    @Test func textFileIsNotText() {
        #expect(PastedFile.type(in: ["public.plain-text"], openable: ["public.plain-text"]) == "public.plain-text")
        #expect(PastedFile.type(in: ["public.file-url", "public.utf8-plain-text", "com.adobe.pdf"]) == "com.adobe.pdf")
    }

    @Test func nameGetsExtension() {
        #expect(PastedFile.name(nil, type: "public.png") == "Фото.png")
        #expect(PastedFile.name("Отчёт v1.2", type: "com.adobe.pdf") == "Отчёт v1.2.pdf")
        #expect(PastedFile.name("a/b.pdf", type: "com.adobe.pdf") == "a_b.pdf")
        #expect(PastedFile.name(" ", type: "com.adobe.pdf") == "Файл.pdf")
    }

    @MainActor @Test func pastedFileIsStored() async throws {
        let provider = NSItemProvider()
        provider.suggestedName = "Счёт"
        provider.registerDataRepresentation(forTypeIdentifier: "com.adobe.pdf", visibility: .all) { done in
            done(Data("%PDF".utf8), nil)
            return nil
        }
        let pending = try #require(PastedFile.pending(provider))
        #expect(pending.name == "Счёт.pdf" && !pending.isImage)
        let file = try await pending.prepare(pending.id)
        defer { AttachmentFiles.remove([file]) }
        #expect(file.id == pending.id && file.name == "Счёт.pdf" && file.mimeType == "application/pdf" && file.size == 4)
        #expect(try Data(contentsOf: file.file) == Data("%PDF".utf8))
    }
}
