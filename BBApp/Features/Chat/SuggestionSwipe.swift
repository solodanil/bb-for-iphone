import SwiftUI

/// Свайп вправо по полю ввода. Он важнее свайпа, который открывает список тредов, но только пока в поле есть подсказка.
struct SuggestionSwipe: UIGestureRecognizerRepresentable {
    let isEnabled: Bool
    /// 0 — палец на месте, 1 — можно отпускать.
    @Binding var progress: CGFloat
    let accept: () -> Void

    private static let distance: CGFloat = 70

    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.delegate = context.coordinator
        pan.isEnabled = isEnabled
        return pan
    }

    func updateUIGestureRecognizer(_ pan: UIPanGestureRecognizer, context: Context) {
        if pan.isEnabled != isEnabled { pan.isEnabled = isEnabled }
    }

    func handleUIGestureRecognizerAction(_ pan: UIPanGestureRecognizer, context: Context) {
        let shift = pan.translation(in: pan.view).x
        switch pan.state {
        case .began, .changed:
            progress = min(1, max(0, shift / Self.distance))
        case .ended:
            // Короткий быстрый взмах тоже считается.
            if progress >= 1 || shift > 20 && pan.velocity(in: pan.view).x > 500 { accept() } else { release() }
        case .cancelled, .failed:
            release()
        default:
            break
        }
    }

    private func release() { withAnimation(.smooth(duration: 0.25)) { progress = 0 } }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return speed.x > abs(speed.y) * 1.5
        }

        /// Прокрутка ждёт, пока станет ясно, что это не наш свайп.
        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool {
            other is UIPanGestureRecognizer && other.view is UIScrollView
        }
    }
}
