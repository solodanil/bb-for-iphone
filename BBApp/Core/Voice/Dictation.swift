import AVFoundation
import Observation

/// Диктовка в поле ввода. Запись лежит на диске, пока не станет текстом: обрыв сети, звонок
/// или закрытое приложение её не теряют.
@Observable
final class Dictation {
    enum State: Hashable {
        case recording(since: Date)
        case transcribing
        case failed(String)
    }

    struct Result: Hashable {
        let text: String
        /// Кнопка «Отправить» во время записи: текст уходит сразу, без правки.
        let sends: Bool
    }

    /// Полей ввода несколько (по одному на тред), микрофон один.
    private(set) var states: [String: State] = [:]
    private(set) var results: [String: Result] = [:]
    /// Последние уровни громкости от 0 до 1, свежий в конце.
    private(set) var levels: [CGFloat] = []

    @ObservationIgnored private let folder: URL
    @ObservationIgnored private let transcribe: (URL) async throws -> String
    @ObservationIgnored private let report: (String) -> Void
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var activeKey: String?
    @ObservationIgnored private var metering: Task<Void, Never>?
    @ObservationIgnored private var waitsForNetwork: Set<String> = []

    static let barCount = 27

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Dictation", directoryHint: .isDirectory),
         transcribe: @escaping (URL) async throws -> String, report: @escaping (String) -> Void) {
        self.folder = folder
        self.transcribe = transcribe
        self.report = report
        for file in (try? FileManager.default.contentsOfDirectory(at: folder, includingPropertiesForKeys: nil)) ?? [] {
            states[file.deletingPathExtension().lastPathComponent] = .failed("Запись ещё не распознана")
        }
        // Звонок или будильник забирают микрофон: дальше не запишем, но сказанное сохраним.
        _ = NotificationCenter.default.addObserver(forName: AVAudioSession.interruptionNotification, object: nil, queue: .main) { [weak self] note in
            let began = note.userInfo?[AVAudioSessionInterruptionTypeKey] as? UInt == AVAudioSession.InterruptionType.began.rawValue
            guard began else { return }
            MainActor.assumeIsolated { self?.interrupt() }
        }
    }

    func start(_ key: String) async {
        interrupt()
        guard await AVAudioApplication.requestRecordPermission() else {
            report("Нет доступа к микрофону. Его можно включить в Настройках айфона")
            return
        }
        do {
            Speaker.shared.stop()
            try AttachmentFiles.prepare(folder)
            let session = AVAudioSession.sharedInstance()
            try session.setCategory(.record, mode: .default)
            try session.setActive(true)
            let recorder = try AVAudioRecorder(url: file(key), settings: [
                AVFormatIDKey: kAudioFormatMPEG4AAC, AVSampleRateKey: 24_000, AVNumberOfChannelsKey: 1, AVEncoderBitRateKey: 32_000,
            ])
            recorder.isMeteringEnabled = true
            guard recorder.record() else { throw CocoaError(.fileWriteUnknown) }
            self.recorder = recorder
            activeKey = key
            levels = []
            states[key] = .recording(since: .now)
            metering = Task { [weak self] in
                while (try? await Task.sleep(for: .milliseconds(80))) != nil { self?.measure() }
            }
        } catch {
            release()
            report("Не удалось начать запись")
        }
    }

    /// Останавливает запись и превращает её в текст.
    func finish(_ key: String, sends: Bool) {
        guard activeKey == key, let recorder else { return }
        let duration = recorder.currentTime
        release()
        guard duration > 0.4 else { return discard(key) }
        recognize(key, sends: sends)
    }

    func retry(_ key: String) {
        guard case .failed = states[key] else { return }
        recognize(key, sends: false)
    }

    func discard(_ key: String) {
        if activeKey == key { release() }
        waitsForNetwork.remove(key)
        states[key] = nil
        try? FileManager.default.removeItem(at: file(key))
    }

    /// Поле ввода забрало текст.
    func take(_ key: String) -> Result? { results.removeValue(forKey: key) }

    /// Микрофон забирают: звонок, уход в фон или запись в другом треде.
    func interrupt() { if let activeKey { finish(activeKey, sends: false) } }

    /// Связь вернулась.
    func wake() { for key in waitsForNetwork { retry(key) } }

    func clear() {
        release()
        states = [:]
        results = [:]
        waitsForNetwork = []
        try? FileManager.default.removeItem(at: folder)
    }

    private func recognize(_ key: String, sends: Bool) {
        waitsForNetwork.remove(key)
        states[key] = .transcribing
        Task {
            do {
                let text = try await transcribe(file(key))
                guard states[key] == .transcribing else { return }
                guard !text.isEmpty else {
                    states[key] = .failed("Не слышно слов")
                    return
                }
                results[key] = Result(text: text, sends: sends)
                discard(key)
            } catch {
                guard states[key] == .transcribing else { return }
                let error = error as? APIError ?? .invalidResponse
                if error.isTransient { waitsForNetwork.insert(key) }
                states[key] = .failed(error.message)
            }
        }
    }

    private func measure() {
        guard let recorder else { return }
        recorder.updateMeters()
        levels.append(Self.level(decibels: recorder.averagePower(forChannel: 0)))
        if levels.count > Self.barCount { levels.removeFirst(levels.count - Self.barCount) }
    }

    /// Речь в телефон лежит примерно между −50 и −10 дБ.
    static func level(decibels: Float) -> CGFloat { CGFloat(min(1, max(0, (decibels + 50) / 40))) }

    private func release() {
        guard recorder != nil || activeKey != nil else { return }
        metering?.cancel()
        metering = nil
        recorder?.stop()
        recorder = nil
        activeKey = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func file(_ key: String) -> URL { folder.appending(path: key + ".m4a") }
}
