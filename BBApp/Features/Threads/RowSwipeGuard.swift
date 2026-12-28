import SwiftUI

/// Свайп вправо по списку принадлежит строке: левее списка страниц нет, но листалка всё равно пыталась забрать жест себе.
/// Сам распознаватель ничего не делает: он только держит листалку, пока палец идёт вправо, и не мешает системному свайпу строки.
struct RowSwipeGuard: UIGestureRecognizerRepresentable {
    func makeCoordinator(converter: CoordinateSpaceConverter) -> Coordinator { Coordinator() }

    func makeUIGestureRecognizer(context: Context) -> UIPanGestureRecognizer {
        let pan = UIPanGestureRecognizer()
        pan.maximumNumberOfTouches = 1
        pan.cancelsTouchesInView = false
        pan.delegate = context.coordinator
        return pan
    }

    final class Coordinator: NSObject, UIGestureRecognizerDelegate {
        func gestureRecognizerShouldBegin(_ recognizer: UIGestureRecognizer) -> Bool {
            guard let pan = recognizer as? UIPanGestureRecognizer else { return false }
            let speed = pan.velocity(in: pan.view)
            return speed.x > abs(speed.y)
        }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldBeRequiredToFailBy other: UIGestureRecognizer) -> Bool { isPager(other) }

        func gestureRecognizer(_ recognizer: UIGestureRecognizer, shouldRecognizeSimultaneouslyWith other: UIGestureRecognizer) -> Bool { !isPager(other) }

        /// Сам список тоже прокрутка, но это UICollectionView.
        private func isPager(_ other: UIGestureRecognizer) -> Bool {
            guard let scroll = other.view as? UIScrollView, !(scroll is UICollectionView) else { return false }
            return other === scroll.panGestureRecognizer
        }
    }
}
