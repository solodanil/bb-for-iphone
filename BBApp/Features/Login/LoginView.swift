import SwiftUI
import UIKit
import AVFoundation

struct LoginView: View {
    private enum Step: Hashable { case scanner, code }
    @State private var path: [Step] = []
    @State private var pairing = PairingModel()

    var body: some View {
        NavigationStack(path: $path) {
            VStack(spacing: 0) {
                Spacer()
                VStack(spacing: 12) {
                    Text("Подключите свой bb").font(.bb(.title, .semibold))
                    Text("На компьютере откройте в bb настройки, раздел Mobile, и добавьте телефон. Появится QR-код")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                Spacer()
                VStack(spacing: 8) {
                    Button { path = [.scanner] } label: { Label("Сканировать QR-код", systemImage: "qrcode") }
                        .buttonStyle(WideButtonStyle())
                    Button("Ввести код вручную") { path = [.code] }
                        .buttonStyle(WideButtonStyle(isPrimary: false))
                }
            }
            .padding(20)
            .navigationDestination(for: Step.self) { step in
                switch step {
                case .scanner: ScannerView(pairing: pairing) { path = [.code] }
                case .code: CodeEntryView(pairing: pairing)
                }
            }
        }
    }
}

struct RevokedView: View {
    let server: URL
    @State private var isSigningIn = false

    var body: some View {
        if isSigningIn {
            LoginView()
        } else {
            VStack(spacing: 0) {
                Spacer()
                VStack(spacing: 12) {
                    Text("Телефон отключён от bb").font(.bb(.title, .semibold))
                    Text("Его отключили на компьютере или закончился срок входа. Треды и черновики на месте")
                        .foregroundStyle(.secondary)
                }
                .multilineTextAlignment(.center)
                .padding(.horizontal, 28)
                Spacer()
                Button("Войти снова") { isSigningIn = true }.buttonStyle(WideButtonStyle())
            }
            .padding(20)
        }
    }
}

/// Одна попытка сопряжения и её ошибка, общая для сканера и ручного ввода.
@Observable
final class PairingModel {
    private(set) var isPairing = false
    private(set) var error: String?
    private(set) var isCodeSpent = false

    func pair(_ request: PairingRequest, sessions: SessionKeeper) async {
        guard !isPairing else { return }
        isPairing = true
        reset()
        defer { isPairing = false }
        if let expiresAt = request.expiresAt, expiresAt < .now { return fail(.codeRejected) }
        do {
            try await sessions.pair(request, deviceName: UIDevice.current.model)
        } catch is CancellationError {
        } catch {
            fail(error as? ConnectError ?? .invalidResponse)
        }
    }

    func reset() {
        error = nil
        isCodeSpent = false
    }

    private func fail(_ reason: ConnectError) {
        error = Self.message(reason)
        isCodeSpent = reason == .codeRejected
    }

    static func message(_ error: ConnectError) -> String {
        switch error {
        case .codeRejected: "Код не подошёл или устарел. Он живёт 10 минут, на компьютере можно создать новый"
        case .machineLimit: "К bb подключено слишком много устройств. Отключите лишнее на компьютере"
        case .network: "Не получилось связаться с bb. Проверьте сеть и попробуйте ещё раз"
        case .revoked, .invalidResponse: "bb ответил непонятно. Попробуйте ещё раз с новым кодом"
        }
    }
}

struct CodeEntryView: View {
    @Environment(AppModel.self) private var model
    let pairing: PairingModel
    @AppStorage("login.address") private var address = ""
    @State private var code = ""
    @FocusState private var focus: Field?

    private enum Field { case code, address }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                Text("Введите код с компьютера").font(.bb(.title, .semibold))
                CodeField(code: CodeField.normalized(code), isFocused: focus == .code)
                    .overlay {
                        // Клетки рисуем сами, а ввод, вставка и VoiceOver остаются у системного поля.
                        TextField("Код", text: $code)
                            .focused($focus, equals: .code)
                            .textInputAutocapitalization(.characters)
                            .autocorrectionDisabled()
                            .keyboardType(.asciiCapable)
                            .textContentType(.oneTimeCode)
                            .foregroundStyle(.clear)
                            .tint(.clear)
                            .accessibilityIdentifier("pairing-code")
                    }
                Text(pairing.error ?? "Он показан под QR-кодом, регистр не важен")
                    .font(.subheadline)
                    .foregroundStyle(pairing.error == nil ? Color.secondary : SoloColor.destructive)
                VStack(spacing: 0) {
                    Divider()
                    HStack {
                        Text("Адрес").foregroundStyle(.secondary)
                        TextField("имя.getbb.app", text: $address)
                            .focused($focus, equals: .address)
                            .multilineTextAlignment(.trailing)
                            .textInputAutocapitalization(.never)
                            .autocorrectionDisabled()
                            .keyboardType(.URL)
                            .accessibilityIdentifier("pairing-address")
                    }
                    .padding(.vertical, 14)
                    Divider()
                }
            }
            .padding(20)
        }
        .safeAreaInset(edge: .bottom) {
            Group {
                if pairing.isCodeSpent {
                    // Код одноразовый, повторять его бессмысленно.
                    Button("Ввести новый код") {
                        pairing.reset()
                        code = ""
                        focus = .code
                    }
                } else {
                    Button(action: submit) {
                        if pairing.isPairing { ProgressView().tint(Color(uiColor: .systemBackground)) } else { Text("Подключить") }
                    }
                    .disabled(request == nil || pairing.isPairing)
                }
            }
            .buttonStyle(WideButtonStyle())
            .padding(20)
        }
        .onAppear { focus = .code }
        .onChange(of: code) { pairing.reset() }
        .onSubmit(submit)
        .navigationBarTitleDisplayMode(.inline)
    }

    private var request: PairingRequest? {
        // Сам ввод не переписываем: правка поля на ходу теряет буквы при быстром наборе.
        let clean = CodeField.normalized(code)
        guard clean.filter({ $0 != "-" }).count >= CodeField.length, let code = PairingRequest.normalizedCode(clean),
              let server = ServerAddress.parse(address), let apex = Self.apex(of: server) else { return nil }
        return PairingRequest(code: code, server: server, apex: apex)
    }

    /// name.getbb.app входит через getbb.app: отбрасываем имя.
    private static func apex(of server: URL) -> URL? {
        guard var parts = URLComponents(url: server, resolvingAgainstBaseURL: false), let host = parts.host,
              let dot = host.firstIndex(of: ".") else { return nil }
        parts.host = String(host[host.index(after: dot)...])
        return parts.url
    }

    private func submit() {
        guard let request, !pairing.isCodeSpent else { return }
        Task { await pairing.pair(request, sessions: model.sessions) }
    }
}

struct CodeField: View {
    static let length = 8

    let code: String
    let isFocused: Bool

    /// Дефис ставим сами, поэтому вставка и с ним, и без него даёт одно и то же.
    /// Длину кода задаёт сервер: если она когда-нибудь вырастет, лишнее не отрезаем.
    static func normalized(_ raw: String) -> String {
        let text = raw.uppercased().filter { $0.isASCII && ($0.isLetter || $0.isNumber || $0 == "-") }
        let letters = text.filter { $0 != "-" }
        guard letters.count <= length else { return String(text.prefix(64)) }
        return letters.count > 4 ? letters.prefix(4) + "-" + letters.dropFirst(4) : letters
    }

    var body: some View {
        let letters = Array(code.filter { $0 != "-" })
        Group {
            if letters.count > Self.length {
                Text(code).font(.title2.weight(.medium)).lineLimit(1).minimumScaleFactor(0.5)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .background(SoloColor.chatUserBubble, in: .rect(cornerRadius: 12, style: .continuous))
            } else {
                cells(letters)
            }
        }
        .frame(height: 52)
        .accessibilityHidden(true)
    }

    private func cells(_ letters: [Character]) -> some View {
        HStack(spacing: 6) {
            ForEach(0..<Self.length, id: \.self) { index in
                if index == 4 { Text("–").foregroundStyle(.tertiary) }
                RoundedRectangle(cornerRadius: 12, style: .continuous)
                    .fill(SoloColor.chatUserBubble)
                    .overlay {
                        if index < letters.count {
                            Text(String(letters[index])).font(.title2.weight(.medium))
                        } else if isFocused, index == letters.count {
                            Capsule().fill(SoloColor.foreground).frame(width: 2, height: 26)
                        }
                    }
            }
        }
    }
}

struct WideButtonStyle: ButtonStyle {
    var isPrimary = true
    @Environment(\.isEnabled) private var isEnabled

    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.body.weight(.semibold))
            .foregroundStyle(isPrimary ? Color(uiColor: .systemBackground) : SoloColor.foreground)
            .frame(maxWidth: .infinity, minHeight: 54)
            .background(isPrimary ? SoloColor.foreground : SoloColor.chatUserBubble, in: .capsule)
            .opacity(isEnabled ? (configuration.isPressed ? 0.75 : 1) : 0.3)
            .contentShape(.capsule)
    }
}
