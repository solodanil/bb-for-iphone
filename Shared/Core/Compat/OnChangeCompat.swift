import SwiftUI

extension View {
    /// `onChange(of:initial:_:)` с двумя параметрами есть только с iOS 17. На iOS 16 — старый
    /// `onChange(of:perform:)`; прежнее значение берём через capture list: замыкание
    /// создано на прошлом рендере и держит значение того момента.
    @ViewBuilder
    func onChangeCompat<V: Equatable>(
        of value: V,
        initial: Bool = false,
        _ action: @escaping (_ oldValue: V, _ newValue: V) -> Void
    ) -> some View {
        if #available(iOS 17, macOS 14, *) {
            onChange(of: value, initial: initial, action)
        } else {
            self
                .onAppear { if initial { action(value, value) } }
                .onChange(of: value) { [value] newValue in action(value, newValue) }
        }
    }

    func onChangeCompat<V: Equatable>(
        of value: V,
        initial: Bool = false,
        _ action: @escaping () -> Void
    ) -> some View {
        onChangeCompat(of: value, initial: initial) { _, _ in action() }
    }
}
