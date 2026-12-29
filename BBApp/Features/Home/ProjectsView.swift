import SwiftUI

/// Все проекты сразу, по папкам, но без папок, которые надо раскрывать.
struct ProjectsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let picked: () -> Void
    @State private var query = ""
    @FocusState private var isFocused: Bool
    @State private var isCreating = false
    @State private var created: String?

    var body: some View {
        let groups = ProjectPickerTree(projects: model.projects, folders: model.folders).groups(query: query)
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                ForEach(groups) { group in
                    VStack(alignment: .leading, spacing: 10) {
                        if let title = group.title {
                            Text(title).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                                .padding(.leading, 11)
                                .accessibilityAddTraits(.isHeader)
                        }
                        LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 0, alignment: .top), count: 5), spacing: 16) {
                            ForEach(group.rows) { tile($0) }
                        }
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.top, 14)
            .padding(.bottom, 32)
        }
        .background(BBColor.background)
        .scrollEdgeEffectHidden(true, for: .all)
        .scrollDismissesKeyboard(.interactively)
        .overlay {
            if groups.isEmpty { Text(isSearching ? "Ничего не нашлось" : "Проекты ещё не загрузились").font(.bb(.body)).foregroundStyle(BBColor.secondary) }
        }
        .fadesUnderBar()
        .safeAreaInset(edge: .bottom, spacing: 0) {
            search { if isSearching, let best = ProjectPickerTree.best(groups.flatMap(\.rows), query: query) { pick(best) } }
        }
        .navigationTitle("Проекты")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Button { isCreating = true } label: { Icon("ui-plus").foregroundStyle(BBColor.text) }
                    .accessibilityLabel("Новый проект")
            }
        }
        // Экран уходит, когда форма уже закрылась: вместе они дёргаются.
        .sheet(isPresented: $isCreating, onDismiss: { if let created { pick(created) } }) {
            NewProjectView(form: model.newProject()) {
                created = $0
                isCreating = false
            }
        }
    }

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    /// Не `searchable`: он прячет шапку, и если уйти прямо из поиска, дом под ней остаётся сдвинутым вниз.
    private func search(submit: @escaping () -> Void) -> some View {
        HStack(spacing: 10) {
            Icon("ui-search").foregroundStyle(BBColor.text)
            TextField("Найти проект", text: $query)
                .font(.bb(.body)).foregroundStyle(BBColor.text)
                .focused($isFocused).submitLabel(.search).autocorrectionDisabled()
                .onSubmit(submit)
                .accessibilityIdentifier("project-search")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 52)
        .contentShape(.capsule)
        .onTapGesture { isFocused = true }
        .bbGlass(in: .capsule, isInteractive: false)
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .padding(.bottom, 6)
        .fade(.bottom)
    }

    private func pick(_ project: String) {
        model.newThreadProject.pick(project)
        picked()
        dismiss()
    }

    private func tile(_ row: ProjectPickerTree.Row) -> some View {
        let project = row.project ?? ""
        let isSelected = project == model.newThreadProject.selected
        let mark = ProjectShelf.mark(of: project, in: model.threads, answered: model.homeQuestions.answered)
        return Button { pick(project) } label: {
            VStack(spacing: 8) {
                ProjectIcon(art: row.art, size: 52).marked(mark)
                Text(row.title)
                    .font(.bb(.footnote, isSelected ? .semibold : .regular))
                    .foregroundStyle(BBColor.text)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
            }
            .frame(maxWidth: .infinity)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(row.title)
        .accessibilityValue(mark?.title ?? "")
        .accessibilityAddTraits(isSelected ? .isSelected : [])
    }
}
