import SwiftUI
import UniformTypeIdentifiers

/// Обычное «Вставить» в поле ввода для картинок и файлов: TextField сам принимает только текст.
/// Стоит фоном у TextField и настраивает UITextView, который у него внутри.
struct PasteCatcher: UIViewRepresentable {
    let isEnabled: Bool
    let attach: ([PendingFile]) -> Void

    func makeUIView(context: Context) -> Probe { Probe() }

    func updateUIView(_ probe: Probe, context: Context) {
        probe.attach = attach
        probe.isEnabled = isEnabled
    }

    final class Probe: UIView, UITextPasteDelegate {
        var attach: ([PendingFile]) -> Void = { _ in }
        var isEnabled = false { didSet { if isEnabled != oldValue { configure() } } }
        private weak var field: UITextView?
        private var pasted: [PendingFile] = []

        override init(frame: CGRect) {
            super.init(frame: frame)
            isUserInteractionEnabled = false
            // Меню со «Вставить» бывает только у поля, в котором уже стоит курсор.
            NotificationCenter.default.addObserver(self, selector: #selector(began), name: UITextView.textDidBeginEditingNotification, object: nil)
        }

        @available(*, unavailable) required init?(coder: NSCoder) { fatalError() }

        @objc private func began(_ notification: Notification) {
            guard let field = notification.object as? UITextView, field !== self.field, isNear(field) else { return }
            self.field = field
            configure()
        }

        /// На экране бывает несколько полей. Наше лежит в ближайшем общем контейнере.
        private func isNear(_ field: UITextView) -> Bool {
            var place = superview
            while let current = place {
                if field.isDescendant(of: current) { return true }
                if Self.hasField(current) { return false }
                place = current.superview
            }
            return false
        }

        private static func hasField(_ view: UIView) -> Bool { view is UITextView || view.subviews.contains { hasField($0) } }

        private func configure() {
            guard let field else { return }
            field.pasteDelegate = isEnabled ? self : nil
            field.pasteConfiguration = isEnabled ? UIPasteConfiguration(acceptableTypeIdentifiers: [UTType.text.identifier, UTType.item.identifier]) : nil
        }

        func textPasteConfigurationSupporting(_ field: any UITextPasteConfigurationSupporting, transform item: any UITextPasteItem) {
            let provider = item.itemProvider
            if let file = PastedFile.pending(provider) {
                item.setNoResult()
                // Скопированное вместе прикрепляется одним разом и по порядку.
                pasted.append(file)
                if pasted.count == 1 {
                    Task {
                        attach(pasted)
                        pasted = []
                    }
                }
            } else if !provider.canLoadObject(ofClass: NSString.self), provider.canLoadObject(ofClass: NSURL.self) {
                // Ссылка без текста рядом сама в поле не вставляется.
                _ = provider.loadObject(ofClass: NSURL.self) { url, _ in
                    if let url = url as? URL { item.setResult(string: url.absoluteString) } else { item.setNoResult() }
                }
            } else {
                item.setDefaultResult()
            }
        }
    }
}
