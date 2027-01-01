import AVFoundation
import Observation
import UIKit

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
    /// Забирает текст, когда поля на экране нет. Возвращает `false`, если такое поле умеет наполнить только его экран.
    @ObservationIgnored private let deliver: (String, Result) async -> Bool
    @ObservationIgnored private let report: (String) -> Void
    /// Поля на экране. Считаем, а не помним: новый экран появляется раньше, чем исчезает старый с тем же полем.
    @ObservationIgnored private var fields: [String: Int] = [:]
    @ObservationIgnored private var recorder: AVAudioRecorder?
    @ObservationIgnored private var activeKey: String?
    @ObservationIgnored private var metering: Task<Void, Never>?
    @ObservationIgnored private var waitsForNetwork: Set<String> = []

    static let barCount = 27

    init(folder: URL = URL.applicationSupportDirectory.appending(path: "Dictation", directoryHint: .isDirectory),
         transcribe: @escaping (URL) async throws -> String,
         deliver: @escaping (String, Result) async -> Bool = { _, _ in false }, report: @escaping (String) -> Void) {
        self.folder = folder
        self.transcribe = transcribe
        self.deliver = deliver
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
            // Пока говорят, экрана не касаются, а погасший экран оборвал бы запись.
            UIApplication.shared.isIdleTimerDisabled = true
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

    /// Поле ввода забрало текст: запись больше не нужна.
    func take(_ key: String) -> Result? {
        guard let result = results.removeValue(forKey: key) else { return nil }
        // В это поле могли уже начать диктовать снова.
        if states[key] == nil { discard(key) }
        return result
    }

    func fieldAppeared(_ key: String) { fields[key, default: 0] += 1 }

    func fieldDisappeared(_ key: String) {
        fields[key, default: 1] -= 1
        if fields[key] == 0 { fields[key] = nil }
        Task {
            // Поле ушло с экрана, не успев забрать текст.
            guard fields[key] == nil, states[key] == nil, let result = results.removeValue(forKey: key) else { return }
            states[key] = .transcribing
            await hand(result, to: key)
        }
    }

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
                await hand(Result(text: text, sends: sends), to: key)
            } catch {
                guard states[key] == .transcribing else { return }
                let error = error as? APIError ?? .invalidResponse
                if error.isTransient { waitsForNetwork.insert(key) }
                states[key] = .failed(error.message)
            }
        }
    }

    /// Запись лежит на диске, пока текст не окажется в поле, в сохранённом черновике или в очереди отправки.
    private func hand(_ result: Result, to key: String) async {
        if fields[key] == nil, await deliver(key, result) {
            if states[key] == .transcribing { discard(key) }
            return
        }
        guard states[key] == .transcribing else { return }
        results[key] = result
        states[key] = nil
    }

    private func measure() {
        guard let recorder else { return }
        // Запись могла встать и сама: кончилось место, перезапустилась звуковая служба.
        if !recorder.isRecording { UIApplication.shared.isIdleTimerDisabled = false }
        recorder.updateMeters()
        levels.append(Self.level(decibels: recorder.averagePower(forChannel: 0)))
        if levels.count > Self.barCount { levels.removeFirst(levels.count - Self.barCount) }
    }

    /// Речь в телефон лежит примерно между −50 и −10 дБ.
    static func level(decibels: Float) -> CGFloat { CGFloat(min(1, max(0, (decibels + 50) / 40))) }

    private func release() {
        guard recorder != nil || activeKey != nil else { return }
        UIApplication.shared.isIdleTimerDisabled = false
        metering?.cancel()
        metering = nil
        recorder?.stop()
        recorder = nil
        activeKey = nil
        try? AVAudioSession.sharedInstance().setActive(false, options: .notifyOthersOnDeactivation)
    }

    private func file(_ key: String) -> URL { folder.appending(path: key + ".m4a") }
}

/// Куда идёт надиктованное, когда поля уже нет на экране.
struct DictationTarget {
    /// Ключ черновика.
    let draft: String
    /// Тред, в который можно отправить и без экрана.
    let thread: String?

    init?(field key: String) {
        if key.hasPrefix("thr_") {
            // Правку закрыли вместе с экраном. Новым сообщением она уйти не должна, поэтому остаётся черновиком треда.
            let isEdit = key.hasSuffix(Self.editSuffix)
            draft = isEdit ? String(key.dropLast(Self.editSuffix.count)) : key
            thread = isEdit ? nil : key
        } else if key == AppModel.newThreadDraft || key == WidgetsView.draft || key.hasPrefix(Self.answerPrefix) {
            // Новый тред сам не создаётся: проект и модель выбирают на экране. Ответ на вопрос тоже отправляют из карточки.
            draft = key
            thread = nil
        } else {
            return nil
        }
    }

    static let editSuffix = "-edit"
    /// Поле в карточке вопроса.
    static let answerPrefix = "answer-"
}
