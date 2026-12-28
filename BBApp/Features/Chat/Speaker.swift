import AVFoundation
import Observation

/// Читает ответ вслух системным голосом.
@Observable
@MainActor final class Speaker: NSObject, AVSpeechSynthesizerDelegate {
    static let shared = Speaker()

    private(set) var current: String?
    @ObservationIgnored private let synthesizer = AVSpeechSynthesizer()

    override init() {
        super.init()
        synthesizer.delegate = self
    }

    func stop() {
        synthesizer.stopSpeaking(at: .immediate)
        current = nil
    }

    func toggle(_ text: String) {
        let isCurrent = current == text
        synthesizer.stopSpeaking(at: .immediate)
        current = nil
        guard !isCurrent else { return }
        let plain = ChatMarkdown.blocks(from: text).map(Self.words).joined(separator: "\n")
        let utterance = AVSpeechUtterance(string: plain)
        utterance.voice = AVSpeechSynthesisVoice(language: "ru-RU")
        current = text
        synthesizer.speak(utterance)
    }

    private static func words(_ block: ChatMarkdown.Block) -> String {
        func plain(_ raw: String) -> String { String(ChatMarkdown.inline(raw).characters) }
        return switch block {
        case .paragraph(let text), .quote(let text), .heading(_, let text): plain(text)
        case .list(let items): items.map { plain($0.text) }.joined(separator: "\n")
        case .table(let header, let rows): ([header] + rows).map { $0.map(plain).joined(separator: ", ") }.joined(separator: "\n")
        case .code, .divider: ""
        }
    }

    nonisolated func speechSynthesizer(_ synthesizer: AVSpeechSynthesizer, didFinish utterance: AVSpeechUtterance) {
        Task { @MainActor in if !self.synthesizer.isSpeaking { current = nil } }
    }
}
