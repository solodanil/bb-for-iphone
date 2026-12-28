import SwiftUI

/// Проект над полем ввода. Подбирается по тексту сам, по нажатию открывается список.
struct ProjectButton: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    let open: () -> Void

    var body: some View {
        let choice = model.newThreadProject!
        HStack(spacing: 14) {
            Button(action: open) { label(choice) }
                .buttonStyle(.plain)
                .accessibilityLabel("Проект: \(name)")
                .accessibilityHint("Открывает список проектов")
            if choice.previous != nil { undo(choice).transition(.opacity) }
        }
        .padding(.horizontal, 24)
        .animation(.snappy(duration: 0.3), value: choice.selected)
        .animation(.smooth(duration: 0.2), value: choice.previous)
        .sensoryFeedback(.selection, trigger: choice.selected)
    }

    private func label(_ choice: ProjectChoice) -> some View {
        // Пока проект подбирается, строка мягко дышит.
        let breath: Animation = choice.isAsking && !reduceMotion ? .easeInOut(duration: 0.6).repeatForever() : .smooth(duration: 0.2)
        return HStack(spacing: 8) {
            HStack(spacing: 8) {
                ArtView(art: tree.art(of: choice.selected))
                Text(name).font(.bb(.subheadline, .medium)).foregroundStyle(BBColor.text).lineLimit(1)
            }
            .id(choice.selected)
            .transition(change)
            Icon("ui-down", size: 16).foregroundStyle(BBColor.tertiary)
        }
        .animation(breath) { $0.opacity(choice.isAsking ? 0.45 : 1) }
        .frame(height: 40)
        .contentShape(.rect)
    }

    private func undo(_ choice: ProjectChoice) -> some View {
        Button { choice.undo() } label: {
            Text("Вернуть").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).frame(height: 40).contentShape(.rect)
        }
        .buttonStyle(.plain)
        .fixedSize()
        .accessibilityLabel("Вернуть прежний проект")
    }

    /// Новый проект въезжает снизу, прежний уходит вверх.
    private var change: AnyTransition {
        guard !reduceMotion else { return .opacity }
        return .asymmetric(insertion: .offset(y: 12).combined(with: .opacity), removal: .offset(y: -12).combined(with: .opacity))
    }

    private var tree: ProjectPickerTree { ProjectPickerTree(projects: model.projects, folders: model.folders) }

    private var name: String {
        let id = model.newThreadProject.selected
        return id == ProjectChoice.personal ? "Без проекта" : model.projects.first { $0.id == id }?.name ?? "Проект"
    }
}
