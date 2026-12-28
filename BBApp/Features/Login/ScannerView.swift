import SwiftUI
import UIKit
import AVFoundation

struct ScannerView: View {
    @Environment(AppModel.self) private var model
    let pairing: PairingModel
    let enterManually: () -> Void

    @State private var access = AVCaptureDevice.authorizationStatus(for: .video)
    @State private var hint: String?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            if access == .authorized {
                // Пока идёт сопряжение или показана ошибка, повторно тот же код не читаем.
                QRCamera(isPaused: pairing.isPairing || pairing.error != nil, onCode: scanned).ignoresSafeArea()
            }
            VStack(spacing: 32) {
                Text(message).font(.headline).multilineTextAlignment(.center).padding(.horizontal, 32)
                RoundedRectangle(cornerRadius: 36, style: .continuous)
                    .strokeBorder(.white, lineWidth: 3)
                    .frame(width: 280, height: 280)
                    .overlay { if pairing.isPairing { ProgressView().tint(.white).controlSize(.large) } }
            }
            VStack(spacing: 8) {
                Spacer()
                if access == .denied || access == .restricted {
                    Button("Открыть настройки") {
                        if let url = URL(string: UIApplication.openSettingsURLString) { UIApplication.shared.open(url) }
                    }
                } else if pairing.error != nil {
                    Button("Сканировать ещё раз") { pairing.reset() }
                }
                Button("Ввести код вручную", action: enterManually)
            }
            .buttonStyle(WideButtonStyle(isPrimary: false))
            .padding(20)
        }
        .foregroundStyle(.white)
        .environment(\.colorScheme, .dark)
        .toolbarColorScheme(.dark, for: .navigationBar)
        .navigationBarTitleDisplayMode(.inline)
        .task {
            pairing.reset()
            guard access == .notDetermined else { return }
            _ = await AVCaptureDevice.requestAccess(for: .video)
            access = AVCaptureDevice.authorizationStatus(for: .video)
        }
    }

    private var message: String {
        if access == .denied || access == .restricted { return "Нет доступа к камере. Его можно включить в настройках или ввести код вручную" }
        return pairing.error ?? hint ?? "Наведите на QR-код в bb"
    }

    private func scanned(_ text: String) {
        guard let request = PairingRequest(scanned: text) else {
            hint = "Это не код bb. Нужен QR-код из раздела Mobile"
            return
        }
        hint = nil
        Task { await pairing.pair(request, sessions: model.sessions) }
    }
}

private struct QRCamera: UIViewRepresentable {
    let isPaused: Bool
    let onCode: (String) -> Void

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> PreviewView {
        let view = PreviewView()
        view.previewLayer.videoGravity = .resizeAspectFill
        view.previewLayer.session = context.coordinator.session
        context.coordinator.start()
        return view
    }

    func updateUIView(_ view: PreviewView, context: Context) {
        context.coordinator.onCode = onCode
        context.coordinator.isPaused = isPaused
    }

    static func dismantleUIView(_ view: PreviewView, coordinator: Coordinator) { coordinator.stop() }

    final class PreviewView: UIView {
        override class var layerClass: AnyClass { AVCaptureVideoPreviewLayer.self }
        var previewLayer: AVCaptureVideoPreviewLayer { layer as! AVCaptureVideoPreviewLayer }
    }

    final class Coordinator: NSObject, AVCaptureMetadataOutputObjectsDelegate {
        nonisolated(unsafe) let session = AVCaptureSession()
        private let queue = DispatchQueue(label: "bb.scanner")
        var onCode: (String) -> Void = { _ in }
        var isPaused = false

        func start() {
            guard let camera = AVCaptureDevice.default(for: .video), let input = try? AVCaptureDeviceInput(device: camera),
                  session.canAddInput(input) else { return }
            session.addInput(input)
            let output = AVCaptureMetadataOutput()
            guard session.canAddOutput(output) else { return }
            session.addOutput(output)
            output.setMetadataObjectsDelegate(self, queue: .main)
            if output.availableMetadataObjectTypes.contains(.qr) { output.metadataObjectTypes = [.qr] }
            let session = session
            // Запуск камеры блокирует поток, на главном он подвесил бы экран.
            queue.async { session.startRunning() }
        }

        func stop() {
            let session = session
            queue.async { session.stopRunning() }
        }

        nonisolated func metadataOutput(_ output: AVCaptureMetadataOutput, didOutput objects: [AVMetadataObject], from connection: AVCaptureConnection) {
            guard let text = (objects.first as? AVMetadataMachineReadableCodeObject)?.stringValue else { return }
            MainActor.assumeIsolated {
                guard !isPaused else { return }
                onCode(text)
            }
        }
    }
}
