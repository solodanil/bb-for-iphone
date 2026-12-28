import SwiftUI

/// Список проектов: «Без проекта», недавние и папки, как в списке тредов.
struct ProjectPickerSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let picked: () -> Void
    @State private var query = ""
    @State private var opened: Set<String> = []
    @State private var isCreating = false

    var body: some View {
        let tree = ProjectPickerTree(projects: model.projects, folders: model.folders)
        let rows = tree.rows(opened: opened, query: query)
        NavigationStack {
            List {
                Group {
                    if isSearching {
                        ForEach(rows) { rowView($0) }
                    } else {
                        let recent = tree.recent(model.threads)
                        ForEach(rows.prefix { $0.project == ProjectChoice.personal }) { rowView($0) }
                        if !recent.isEmpty {
                            caption("Недавние")
                            ForEach(recent) { rowView($0) }
                            caption("Все проекты")
                        }
                        ForEach(rows.drop { $0.project == ProjectChoice.personal }) { rowView($0) }
                        newProject
                    }
                }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .scrollContentBackground(.hidden)
            .overlay {
                if rows.isEmpty { Text(isSearching ? "Ничего не нашлось" : "Проекты ещё не загрузились").font(.bb(.body)).foregroundStyle(BBColor.secondary) }
            }
            .searchable(text: $query, placement: .navigationBarDrawer(displayMode: .always), prompt: "Найти проект")
            .autocorrectionDisabled()
            .onSubmit(of: .search) { if isSearching, let best = ProjectPickerTree.best(rows, query: query) { pick(best) } }
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Проект")
            .navigationBarTitleDisplayMode(.inline)
        }
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
        .presentationBackground(BBColor.background)
        .onAppear { opened = tree.path(to: model.newThreadProject.selected) }
        .sheet(isPresented: $isCreating) { NewProjectView(form: model.newProject(), done: pick) }
    }

    private var isSearching: Bool { !query.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }

    private func pick(_ project: String) {
        model.newThreadProject.pick(project)
        picked()
        dismiss()
    }

    private func caption(_ title: String) -> some View {
        Text(title).font(.bb(.footnote)).foregroundStyle(BBColor.secondary)
            .padding(.leading, 20).padding(.top, 14).padding(.bottom, 6)
            .accessibilityAddTraits(.isHeader)
    }

    private var newProject: some View {
        Button { isCreating = true } label: {
            HStack(spacing: 12) {
                Icon("ui-plus", size: 22).foregroundStyle(BBColor.text)
                Text("Новый проект…").font(.bb(.body, .medium)).foregroundStyle(BBColor.text)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 20)
            .frame(minHeight: 46)
            .contentShape(.rect)
        }
        .buttonStyle(RowButtonStyle())
        .padding(.top, 14)
        .padding(.bottom, 8)
    }

    private func rowView(_ row: ProjectPickerTree.Row) -> some View {
        let isSelected = row.project == model.newThreadProject.selected
        return Button {
            if let project = row.project { return pick(project) }
            guard !isSearching else { return }
            withAnimation(.smooth(duration: 0.25)) { opened.formSymmetricDifference([row.id]) }
        } label: {
            HStack(spacing: 12) {
                ArtView(art: row.art)
                Text(row.title).font(.bb(.body, row.project == nil ? .medium : .regular)).foregroundStyle(BBColor.text).lineLimit(1)
                Spacer(minLength: 8)
                if row.project == nil {
                    Icon("ui-right", size: 16).foregroundStyle(BBColor.tertiary).rotationEffect(.degrees(row.isOpen ? 90 : 0))
                } else if isSelected {
                    Icon("glyph-check", size: 20).foregroundStyle(BBColor.text)
                }
            }
            .padding(.leading, 20 + CGFloat(row.depth) * 34)
            .padding(.trailing, 20)
            .frame(minHeight: 46)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(RowButtonStyle())
        .accessibilityAddTraits(isSelected ? .isSelected : [])
        .accessibilityValue(row.project != nil ? "" : row.isOpen ? "Раскрыто" : "Свёрнуто")
    }
}
