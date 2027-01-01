import Foundation
import Testing
@testable import BBApp

@MainActor struct SharedInboxTests {
    private let root = URL.temporaryDirectory.appending(path: "inbox-" + UUID().uuidString, directoryHint: .isDirectory)
    private var inbox: SharedInbox { SharedInbox(root: root) }

    private func file(_ name: String, _ text: String = "x") throws -> URL {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        let file = folder.appending(path: name)
        try Data(text.utf8).write(to: file)
        return file
    }

    @Test func parcelsKeepOrderAndSameNames() throws {
        defer { inbox.clear() }
        let now = Date.now
        try inbox.put("второе", files: [], at: now)
        try inbox.put("первое", files: [file("a.md", "1"), file("a.md", "2")], at: now.addingTimeInterval(-5))
        let parcels = inbox.parcels()
        #expect(parcels.map(\.text) == ["первое", "второе"])
        #expect(try parcels[0].files.map { try String(contentsOf: $0, encoding: .utf8) } == ["1", "2"])
        #expect(parcels[0].files.map(\.lastPathComponent) == ["a.md", "a.md"])
    }

    @Test func unfinishedParcelIsNotShown() throws {
        defer { inbox.clear() }
        #expect(throws: (any Error).self) { try inbox.put("", files: []) }
        #expect(throws: (any Error).self) { try inbox.put("текст", files: [root.appending(path: "нет.pdf")]) }
        #expect(throws: (any Error).self) { try SharedInbox(root: nil).put("текст", files: []) }
        #expect(inbox.parcels().isEmpty)
        let draft = root.appending(path: "draft-1", directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: draft, withIntermediateDirectories: true)
        #expect(inbox.parcels().isEmpty && FileManager.default.fileExists(atPath: draft.path), "расширение ещё может её собирать")
        #expect(inbox.parcels(now: .now.addingTimeInterval(7200)).isEmpty && !FileManager.default.fileExists(atPath: draft.path))
    }

    @Test func textDoesNotRepeat() throws {
        let link = try #require(URL(string: "https://example.com/a"))
        #expect(SharedInbox.text(note: "Заголовок", texts: [], links: [link]) == "Заголовок\nhttps://example.com/a")
        #expect(SharedInbox.text(note: " Цитата ", texts: ["Цитата"], links: []) == "Цитата")
        #expect(SharedInbox.text(note: "", texts: ["Смотри https://example.com/a"], links: [link]) == "Смотри https://example.com/a")
        #expect(SharedInbox.text(note: "https://example.com/a", texts: [], links: [link]) == "https://example.com/a")
        let longer = try #require(URL(string: "https://example.com/a/b"))
        #expect(SharedInbox.text(note: "", texts: [], links: [longer, link]) == "https://example.com/a/b\nhttps://example.com/a")
    }

    @Test func opensOnlyByOwnLink() throws {
        func isLink(_ text: String) throws -> Bool { SharedInbox.isLink(try #require(URL(string: text)), app: "Solo.BBApp") }
        #expect(try isLink("solo.bbapp://shared"))
        #expect(try !isLink("solo.bbapp://thread") && !isLink("https://shared"))
    }

    @Test func draftTakesTheParcelAndEmptiesTheFolder() async throws {
        defer { inbox.clear() }
        var saved: [Drafts.Saved] = []
        let drafts = Drafts(save: { saved.append($0) }, report: { Issue.record("\($0)") })
        drafts.restore(.init(texts: ["new": "Набрано"]))
        try inbox.put("https://example.com", files: [file("план.md")])
        drafts.take(try #require(inbox.parcels().first), to: "new")
        #expect(drafts.text(for: "new") == "Набрано\nhttps://example.com" && drafts.isPreparing("new"))
        for _ in 0..<400 where !inbox.parcels().isEmpty || drafts.isPreparing("new") { try await Task.sleep(for: .milliseconds(5)) }
        #expect(drafts.files["new"]?.map(\.name) == ["план.md"] && inbox.parcels().isEmpty)
        #expect(saved.contains { $0.texts["new"] == "Набрано\nhttps://example.com" })
        AttachmentFiles.remove(drafts.files["new"] ?? [])
    }
}
