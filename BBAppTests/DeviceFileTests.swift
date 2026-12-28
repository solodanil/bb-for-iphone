import AVFoundation
import Foundation
import Testing
import UIKit
@testable import BBApp

struct PhotoTests {
    @Test func bigPhotoShrinksFast() async throws {
        let size = CGSize(width: 6000, height: 8000)
        let format = UIGraphicsImageRendererFormat()
        format.scale = 1
        let data = UIGraphicsImageRenderer(size: size, format: format).pngData { context in
            for step in 0..<40 {
                UIColor(hue: CGFloat(step) / 40, saturation: 1, brightness: 1, alpha: 1).setFill()
                context.fill(CGRect(x: 0, y: CGFloat(step) * 200, width: size.width, height: 200))
            }
        }
        let start = ContinuousClock.now
        let photo = try await AttachmentFiles.addImage(data, name: "IMG_1.HEIC")
        defer { AttachmentFiles.remove([photo]) }
        #expect(ContinuousClock.now - start < .seconds(5))
        #expect(photo.name == "IMG_1.jpg" && photo.mimeType == "image/jpeg" && photo.size < 4_000_000)
        let image = try #require(UIImage(contentsOfFile: photo.file.path))
        #expect(max(image.size.width, image.size.height) == 2560)
    }

    @Test func unreadablePhotoIsRefused() async {
        await #expect(throws: AttachmentFiles.Failure.unreadable) { try await AttachmentFiles.addImage(Data("не фото".utf8)) }
    }
}

@MainActor struct DictationTests {
    /// Запись, которую приложение не успело распознать, должна пережить перезапуск.
    @Test func recordingSurvivesRestartAndNetworkFailure() async throws {
        let folder = URL.temporaryDirectory.appending(path: UUID().uuidString, directoryHint: .isDirectory)
        try FileManager.default.createDirectory(at: folder, withIntermediateDirectories: true)
        defer { try? FileManager.default.removeItem(at: folder) }
        let file = folder.appending(path: "thr_1.m4a")
        try Data("звук".utf8).write(to: file)
        var isOnline = false
        let dictation = Dictation(folder: folder, transcribe: { url in
            #expect(url.lastPathComponent == "thr_1.m4a")
            guard isOnline else { throw APIError.network }
            return "привет"
        }, report: { _ in })
        guard case .failed = dictation.states["thr_1"] else { Issue.record("запись потерялась"); return }
        dictation.retry("thr_1")
        for _ in 0..<200 where dictation.states["thr_1"] == .transcribing { try await Task.sleep(for: .milliseconds(5)) }
        #expect(dictation.states["thr_1"] == .failed("Нет сети"))
        #expect(FileManager.default.fileExists(atPath: file.path), "без сети запись остаётся")
        isOnline = true
        dictation.wake()
        for _ in 0..<200 where dictation.results.isEmpty { try await Task.sleep(for: .milliseconds(5)) }
        #expect(dictation.take("thr_1") == .init(text: "привет", sends: false))
        #expect(dictation.take("thr_1") == nil && dictation.states["thr_1"] == nil)
        #expect(!FileManager.default.fileExists(atPath: file.path))
    }

    @Test func loudness() {
        #expect([-80, -50, -30, -10, 0].map { Dictation.level(decibels: $0) } == [0, 0, 0.5, 1, 1])
    }
}
