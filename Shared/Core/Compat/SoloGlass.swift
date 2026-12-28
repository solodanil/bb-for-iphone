import SwiftUI

/// Зеркало `Glass` (iOS 26). На iOS 16–25 вместо стекла — материал с тонкой обводкой;
/// замена текстовая: `.glassEffect(` → `.soloGlass(`.
struct SoloGlass {
    var tintColor: Color?
    var isInteractive = false
    var isClear = false

    static let regular = SoloGlass()
    static let clear = SoloGlass(isClear: true)

    func tint(_ color: Color?) -> SoloGlass { var copy = self; copy.tintColor = color; return copy }
    func interactive(_ isEnabled: Bool = true) -> SoloGlass { var copy = self; copy.isInteractive = isEnabled; return copy }

    @available(iOS 26, macOS 26, *)
    var glass: Glass {
        var glass: Glass = isClear ? .clear : .regular
        if let tintColor { glass = glass.tint(tintColor) }
        if isInteractive { glass = glass.interactive() }
        return glass
    }
}

extension View {
    @ViewBuilder
    func soloGlass<S: Shape>(_ style: SoloGlass = .regular, in shape: S) -> some View {
        if #available(iOS 26, macOS 26, *) {
            glassEffect(style.glass, in: shape)
        } else {
            background {
                ZStack {
                    shape.fill(.ultraThinMaterial)
                    if let tint = style.tintColor { shape.fill(tint) }
                    shape.stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                }
            }
        }
    }

    /// `.glassEffect()` без формы — по умолчанию капсула, как у системы.
    func soloGlass(_ style: SoloGlass = .regular) -> some View {
        soloGlass(style, in: Capsule())
    }

    @ViewBuilder
    func soloGlassID<ID: Hashable & Sendable>(_ id: ID, in namespace: Namespace.ID) -> some View {
        if #available(iOS 26, macOS 26, *) { glassEffectID(id, in: namespace) } else { self }
    }
}

struct SoloGlassContainer<Content: View>: View {
    var spacing: CGFloat?
    @ViewBuilder var content: Content

    init(spacing: CGFloat? = nil, @ViewBuilder content: () -> Content) {
        self.spacing = spacing
        self.content = content()
    }

    var body: some View {
        if #available(iOS 26, macOS 26, *) {
            GlassEffectContainer(spacing: spacing) { content }
        } else {
            content
        }
    }
}
