import Foundation
import Testing
import UIKit
@testable import BBApp

@MainActor struct DraftsTests {
    /// Диск и сообщения об ошибках.
    final class Disk {
        var saved: [Drafts.Saved] = []
        var reports: [String] = []
        lazy var drafts = Drafts(save: { [weak self] in self?.saved.append($0) }, report: { [weak self] in self?.reports.append($0) })
    }

    private func settle(_ done: () -> Bool) async throws {
        for _ in 0..<400 where !done() { try await Task.sleep(for: .milliseconds(5)) }
        #expect(done())
    }

    // Имя типа здесь не назвать: в Testing есть свой Attachment.
    private let file = { (name: String) in Attachment(name: name, mimeType: "text/markdown", size: 1) }

    @Test func typedBeforeRestoreJoinsTheSaved() async throws {
        let disk = Disk(), drafts = disk.drafts
        drafts.set("новое", for: "t")
        await drafts.store().value
        #expect(disk.saved.isEmpty, "старые черновики ещё не прочитаны")
        let old = file("a.md")
        drafts.restore(.init(texts: ["t": "старое", "new": "дело"], files: ["t": [old]]))
        #expect(drafts.text(for: "t") == "старое\nновое" && drafts.text(for: "new") == "дело" && drafts.files["t"] == [old])
        #expect(drafts.revision == 1, "открытое поле перечитает текст")
        try await settle { disk.saved.last == .init(texts: ["t": "старое\nновое", "new": "дело"], files: ["t": [old]]) }
        drafts.restore(.init(texts: ["t": "старое"]))
        #expect(drafts.text(for: "t") == "старое\nновое", "второй раз не восстанавливаем")
    }

    @Test func fileHoldsTheFieldUntilReady() async throws {
        let disk = Disk(), drafts = disk.drafts
        drafts.restore(.init())
        let (gate, open) = AsyncStream<Void>.makeStream()
        let slow = PendingFile(name: "a.pdf", isImage: false) { id in
            for await _ in gate { break }
            return Attachment(id: id, name: "a.pdf", mimeType: "application/pdf", size: 1)
        }
        let broken = PendingFile(name: "b.pdf", isImage: false) { _ in throw AttachmentFiles.Failure.tooLarge }
        drafts.attach([slow, broken], to: "t")
        #expect(drafts.isPreparing("t") && drafts.hasFiles(in: "t") && drafts.files["t"] == nil)
        open.yield()
        try await settle { !drafts.isPreparing("t") }
        #expect(drafts.files["t"]?.map(\.id) == [slow.id])
        #expect(disk.reports == ["Файл больше 35 МБ, bb такой не примет"])
        try await settle { disk.saved.last?.files["t"]?.count == 1 }
    }

    @Test func droppedFileDoesNotComeBack() async throws {
        let drafts = Disk().drafts
        let (gate, open) = AsyncStream<Void>.makeStream()
        var isDone = false
        drafts.attach([PendingFile { id in
            for await _ in gate { break }
            defer { isDone = true }
            return Attachment(id: id, name: "a.jpg", mimeType: "image/jpeg", size: 1)
        }], to: "t")
        let id = try #require(drafts.pending["t"]?.first?.id)
        #expect(drafts.drop(id, from: "t") && !drafts.drop(id, from: "t"))
        open.yield()
        try await settle { isDone }
        try await Task.sleep(for: .milliseconds(20))
        #expect(!drafts.hasFiles(in: "t"))
    }

    @Test func onlySentLeavesTheField() async throws {
        let disk = Disk(), drafts = disk.drafts
        let sent = file("a.md"), added = file("b.md")
        drafts.restore(.init(texts: ["new": " Собери\nи проверь "], files: ["new": [sent, added]]))
        drafts.sent("Собери", [sent], from: "new")
        #expect(drafts.text(for: "new") == "и проверь" && drafts.files["new"] == [added])
        #expect(Drafts.rest(of: "Собери", without: "Собери") == "")
        #expect(Drafts.rest(of: "Другое", without: "Собери") == "Другое")
        #expect(Drafts.rest(of: "подпись", without: "") == "подпись", "уходили одни файлы")
    }
}

@MainActor struct ProtectedDataTests {
    @Test func waitsOnlyWhileLocked() async {
        let center = NotificationCenter()
        await ProtectedData.wait(center, isAvailable: { true })
        // Разблокировали между проверкой и подпиской: уведомления уже не будет.
        var checks = 0
        await ProtectedData.wait(center, isAvailable: {
            checks += 1
            return checks > 1
        })
        #expect(checks == 2)
    }

    @Test func wakesOnUnlock() async throws {
        let center = NotificationCenter()
        var checks = 0, isOver = false
        Task {
            await ProtectedData.wait(center, isAvailable: {
                checks += 1
                return false
            })
            isOver = true
        }
        for _ in 0..<200 where checks < 2 { try await Task.sleep(for: .milliseconds(5)) }
        #expect(!isOver)
        center.post(name: UIApplication.protectedDataDidBecomeAvailableNotification, object: nil)
        for _ in 0..<200 where !isOver { try await Task.sleep(for: .milliseconds(5)) }
        #expect(isOver)
    }
}
