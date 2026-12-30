import SwiftUI

/// Пока в поле правят текст, палец в нём двигает курсор и края выделения, а не листает страницы.
/// Сам распознаватель ничего не делает: он только держит листалку и не мешает жестам текста и кнопок.
struct CaretDragGuard: UIGestureRecognizerRepresentable {
    /// Без текста или клавиатуры двигать нечего: свайп, как везде, открывает список.
    let isEditing: Bool

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.cancelsTouchesInView = false
        pan.delaysTouchesEnded = false
        pan.delegate = context.coordinator
        context.coordinator.isEditing = isEditing
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) { context.coordinator.isEditing = isEditing }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        var isEditing = false

        /// Направление не важно: курсор можно повести вниз, а потом вбок.
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool { isEditing }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { isPager(other) }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { !isPager(other) }

        /// Само поле тоже прокрутка, но это UITextView. В открытой поверх странице листалку заменяет системный свайп назад.
        private func isPager(_ other: UIGestureRecognizer) -> Bool {
            if let stack = other.view?.next as? UINavigationController, other === stack.interactiveContentPopGestureRecognizer { return true }
            guard let scroll = other.view as? UIScrollView, !(scroll is UITextView) else { return false }
            return other === scroll.panGestureRecognizer
        }
    }
}

/// Поднятый пальцем курсор выше строки, и UITextView срезал его вместе с тенью по своему краю.
/// Пока текст помещается целиком, обрезать нечего. Длинный прокручивается, и его край нужен.
struct CaretRoom: UIViewRepresentable {
    func makeUIView(context: Context) -> Marker { Marker() }
    func updateUIView(_ view: Marker, context: Context) {}

    static func clips(content: CGFloat, height: CGFloat, line: CGFloat) -> Bool { content > height + line / 2 }

    /// Лежит под полем и по своему месту узнаёт его среди других.
    final class Marker: UIView {
        private weak var field: UITextView?
        private var contentSize: NSKeyValueObservation?

        init() {
            super.init(frame: .zero)
            isUserInteractionEnabled = false
            NotificationCenter.default.addObserver(self, selector: #selector(began), name: UITextView.textDidBeginEditingNotification, object: nil)
        }

        required init?(coder: NSCoder) { nil }

        override func layoutSubviews() {
            super.layoutSubviews()
            update()
        }

        @objc private func began(_ note: Notification) {
            guard let view = note.object as? UITextView, let window, view.window === window,
                  bounds.contains(view.convert(CGPoint(x: view.bounds.midX, y: view.bounds.midY), to: self)) else { return }
            field = view
            contentSize = view.observe(\.contentSize) { [weak self] _, _ in
                MainActor.assumeIsolated { self?.update() }
            }
            update()
        }

        private func update() {
            guard let field else { return }
            let clips = CaretRoom.clips(content: field.contentSize.height, height: field.bounds.height, line: field.font?.lineHeight ?? ComposerFit.font.lineHeight)
            if field.clipsToBounds != clips { field.clipsToBounds = clips }
        }
    }
}
