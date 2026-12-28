import SwiftUI

/// Четыре недавних проекта и «Все». Выбранный остаётся ярким, остальные приглушены.
struct ProjectShelfView: View {
    @Environment(AppModel.self) private var model
    let shelf: ProjectShelf
    let selected: String?
    let answered: Set<String>
    let pick: (String) -> Void
    let showAll: () -> Void

    var body: some View {
        let shown = ProjectShelf(projects: shelf.shown(selected: selected))
        let tree = ProjectPickerTree(projects: model.projects, folders: model.folders)
        HStack(alignment: .top, spacing: 0) {
            ForEach(shown.projects, id: \.self) { id in
                let name = model.projects.first { $0.id == id }?.name ?? "Проект"
                tile(name, mark: ProjectShelf.mark(of: id, in: model.threads, answered: answered), isSelected: id == selected, action: { pick(id) }) {
                    ProjectIcon(art: tree.art(of: id))
                }
                .accessibilityHint(id == selected ? "Снимает выбор" : "Начинает тред в проекте")
                .transition(.opacity)
            }
            tile("Все", mark: shown.rest(in: model.threads, answered: answered), isSelected: false, action: showAll) {
                RoundedRectangle(cornerRadius: 13, style: .continuous).fill(BBColor.bubble)
                    .overlay { Icon("ui-grid").foregroundStyle(BBColor.text) }
            }
            // Пока проектов меньше четырёх, иконки не растягиваются на весь ряд.
            ForEach(shown.projects.count..<max(shown.projects.count, ProjectShelf.size), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity, maxHeight: 0) }
        }
        .frame(maxWidth: .infinity, alignment: .leading)
        .animation(.smooth(duration: 0.25), value: selected)
        .sensoryFeedback(.selection, trigger: selected)
    }

    private func tile(_ name: String, mark: ProjectShelf.Mark?, isSelected: Bool, action: @escaping () -> Void, @ViewBuilder icon: () -> some View) -> some View {
        let isDimmed = selected != nil && !isSelected
        return Button(action: action) {
            VStack(spacing: 8) {
                icon()
                    .frame(width: 52, height: 52)
                    // При 0.35, как на макете, в тёмной теме проекты выглядят недоступными.
                    .opacity(isDimmed ? 0.5 : 1)
                    .overlay(alignment: .bottomTrailing) {
                        // Когда пишут новый тред, чужие статусы только отвлекают.
                        if let mark, selected == nil { badge(mark).offset(x: 6, y: 6).transition(.opacity) }
                    }
                Text(name)
                    .font(.bb(.footnote, isSelected ? .semibold : .regular))
                    .foregroundStyle(isDimmed ? BBColor.secondary : BBColor.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .padding(.horizontal, 2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(name == "Все" ? "Все проекты" : name)
        .accessibilityValue(selected != nil ? "" : mark == .waiting ? "Ждут ответа" : mark == .working ? "Идёт работа" : "")
        .accessibilityAddTraits(isSelected ? [.isButton, .isSelected] : .isButton)
    }

    private func badge(_ mark: ProjectShelf.Mark) -> some View {
        Group {
            switch mark {
            case .waiting: WaitingMark()
            case .working: WorkingMark()
            }
        }
        .frame(width: 24, height: 24)
        .background(BBColor.background, in: .circle)
    }
}

/// Иконка проекта 52×52. Знак без своего фона стоит на плитке.
private struct ProjectIcon: View {
    @Environment(AppModel.self) private var model
    let art: ThreadListRow.Art

    var body: some View {
        if case .logo(let key) = art, model.logos[key] != nil {
            ArtView(art: art, size: 52)
        } else {
            RoundedRectangle(cornerRadius: 13, style: .continuous).fill(BBColor.bubble)
                .overlay {
                    // Точка папки на плитке теряется, вместо неё сама папка.
                    if case .dot(let color) = art { ArtView(art: .glyph("folder", color: color), size: 26) } else { ArtView(art: art, size: 26) }
                }
        }
    }
}
