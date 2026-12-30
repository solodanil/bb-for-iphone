import SwiftUI

/// Недавние проекты над полем ввода и «Все» в конце. У выбранного рядом с иконкой видно имя, остальные приглушены.
struct ProjectStrip: View {
    @Environment(AppModel.self) private var model
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    /// Выбран рукой: такая иконка остаётся под пальцем, а подобранная по тексту сама выезжает к левому краю.
    @State private var tapped: String?
    let shelf: ProjectShelf
    let selected: String?
    /// Когда пишут новый тред, чужие статусы только отвлекают.
    let showsMarks: Bool
    let answered: Set<String>
    let pick: (String) -> Void
    let showAll: () -> Void

    var body: some View {
        let tree = ProjectPickerTree(projects: model.projects, folders: model.folders)
        ScrollViewReader { proxy in
            ScrollView(.horizontal) {
                HStack(spacing: 12) {
                    ForEach(shelf.shown(selected: selected), id: \.self) { id in
                        project(id, art: tree.art(of: id)).transition(.opacity)
                    }
                    Button(action: showAll) {
                        RoundedRectangle(cornerRadius: 11, style: .continuous).fill(BBColor.bubble)
                            .overlay { Icon("ui-grid", size: 22).foregroundStyle(BBColor.text) }
                            .frame(width: 44, height: 44)
                            .marked(showsMarks ? shelf.rest(in: model.threads, answered: answered) : nil)
                    }
                    .accessibilityLabel("Все проекты")
                    .accessibilityValue(shelf.rest(in: model.threads, answered: answered)?.title ?? "")
                }
                .buttonStyle(.plain)
                // Значки выступают за иконки, прокрутка не должна их срезать.
                .padding(.vertical, 8)
            }
            .contentMargins(.horizontal, 20, for: .scrollContent)
            .scrollIndicators(.hidden)
            .scrollBounceBehavior(.basedOnSize, axes: .horizontal)
            .onChange(of: selected) { _, next in
                let isTapped = next == tapped
                tapped = nil
                guard let next else { return }
                withAnimation(motion) { proxy.scrollTo(next, anchor: isTapped ? nil : .leading) }
            }
            .onChange(of: shelf) {
                if let first = selected ?? shelf.projects.first { proxy.scrollTo(first, anchor: .leading) }
            }
            // Дом снова пустой: ряд начинается сначала.
            .onChange(of: showsMarks) {
                if showsMarks, let first = shelf.projects.first { withAnimation(motion) { proxy.scrollTo(first, anchor: .leading) } }
            }
        }
        .animation(motion, value: selected)
        .animation(motion, value: showsMarks)
        .sensoryFeedback(.selection, trigger: selected)
    }

    private var motion: Animation? { reduceMotion ? nil : .smooth(duration: 0.3) }

    private func project(_ id: String, art: ThreadListRow.Art) -> some View {
        let name = model.projects.first { $0.id == id }?.name ?? "Проект"
        let isSelected = id == selected
        let mark = showsMarks ? ProjectShelf.mark(of: id, in: model.threads, answered: answered) : nil
        let choose = {
            tapped = id
            pick(id)
        }
        return Button(action: choose) {
            HStack(spacing: 12) {
                ProjectIcon(art: art, size: 44)
                    // При 0.35 в тёмной теме проекты выглядят недоступными.
                    .opacity(selected != nil && !isSelected ? 0.5 : 1)
                    .marked(mark)
                if isSelected {
                    Text(name).font(.bb(.body, .semibold)).foregroundStyle(BBColor.text).lineLimit(1).fixedSize()
                        .transition(.opacity)
                }
            }
            .contentShape(.rect)
        }
        .contentShape(.contextMenuPreview, .rect(cornerRadius: 11, style: .continuous))
        // Имён под иконками нет: узнать проект можно долгим нажатием.
        .contextMenu {
            Section(name) { Button(isSelected ? "Снять выбор" : "Начать тред", action: choose) }
        }
        .accessibilityLabel(name)
        .accessibilityValue(mark?.title ?? "")
        .accessibilityHint(isSelected ? "Снимает выбор" : "Начинает тред в проекте")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}

extension ProjectShelf.Mark {
    nonisolated var title: String { self == .waiting ? "Ждут ответа" : "Идёт работа" }
}

extension View {
    /// Состояние проекта в углу его иконки.
    func marked(_ mark: ProjectShelf.Mark?) -> some View {
        overlay(alignment: .bottomTrailing) {
            if let mark {
                Group {
                    switch mark {
                    case .waiting: WaitingMark()
                    case .working: WorkingMark()
                    }
                }
                .background(BBColor.background, in: .circle)
                .offset(x: 6, y: 6)
                .transition(.opacity)
            }
        }
    }
}

/// Иконка проекта. Знак без своего фона стоит на плитке.
struct ProjectIcon: View {
    @Environment(AppModel.self) private var model
    let art: ThreadListRow.Art
    let size: CGFloat

    var body: some View {
        Group {
            if case .logo(let key) = art, let image = model.logos[key], !image.isTemplate {
                ArtView(art: art, size: size)
            } else {
                RoundedRectangle(cornerRadius: size / 4, style: .continuous).fill(BBColor.bubble)
                    .overlay {
                        // Точка папки на плитке теряется, вместо неё сама папка.
                        if case .dot(let color) = art { ArtView(art: .glyph("folder", color: color), size: size / 2) } else { ArtView(art: art, size: size / 2) }
                    }
            }
        }
        .frame(width: size, height: size)
    }
}
