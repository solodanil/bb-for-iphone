import SwiftUI

struct TasksView: View {
    @Environment(AppModel.self) private var model
    @AppStorage("tasks.project") private var savedProject = ""
    /// «Отложено» свёрнуто с самого начала, остальные разделы открыты.
    @AppStorage("tasks.toggled") private var savedToggles = ""
    @State private var isCreating = false
    let push: (PluginPage) -> Void

    var body: some View {
        let board = model.pages.board
        let project = board?.projects.first { $0.id == savedProject }
        PageScroll(isReady: board != nil, error: model.pages.errors[.tasks], reload: { _ in await model.pages.loadTasks() }) {
            if let board {
                let sections = board.sections(project: project?.id)
                let waiting = Set(model.waitingThreads.map(\.id))
                if sections.isEmpty { Text("Открытых задач нет").font(.bb(.body)).foregroundStyle(BBColor.secondary) }
                VStack(alignment: .leading, spacing: 14) {
                    ForEach(sections) { section in
                        VStack(alignment: .leading, spacing: 0) {
                            header(section)
                            if isOpen(section) {
                                LazyVStack(spacing: 0) {
                                    ForEach(section.tasks) { task in
                                        Button { push(.task(task.id)) } label: {
                                            TaskRow(task: task, note: board.note(on: task, waiting: waiting), agent: board.agent(on: task, waiting: waiting))
                                        }
                                        .buttonStyle(.plain)
                                        .contextMenu { StatusPicker(task: task) }
                                    }
                                }
                            }
                        }
                    }
                }
            }
        }
        .pageHeader {
            Menu {
                Picker("Проект", selection: $savedProject) {
                    Text("Все проекты").tag("")
                    ForEach(board?.projects ?? []) { Text($0.name).tag($0.id) }
                }
            } label: {
                VStack(spacing: 0) {
                    PageTitle(text: "Задачи")
                    HStack(spacing: 2) {
                        Text(project?.name ?? "Все проекты").font(.bb(.footnote)).lineLimit(1)
                        Icon("ui-down", size: 13)
                    }
                    .foregroundStyle(BBColor.secondary)
                }
                .contentShape(.rect)
            }
            .accessibilityLabel("Задачи, \(project?.name ?? "все проекты")")
        } trailing: {
            GlassIconButton(title: "Новая задача", icon: "ui-plus") { isCreating = true }
                .disabled(board?.projects.isEmpty != false)
        }
        .sheet(isPresented: $isCreating) {
            NewTaskView(projects: board?.projects ?? [], project: project?.id ?? board?.projects.first?.id ?? "") { push(.task($0.id)) }
        }
    }

    private var toggled: Set<String> { Set(savedToggles.split(separator: "\n").map(String.init)) }
    private func isOpen(_ section: TaskBoard.Section) -> Bool { (section.status != .backlog) != toggled.contains(section.id) }

    private func header(_ section: TaskBoard.Section) -> some View {
        Button {
            var next = toggled
            if next.remove(section.id) == nil { next.insert(section.id) }
            withAnimation(.smooth(duration: 0.25)) { savedToggles = next.sorted().joined(separator: "\n") }
        } label: {
            HStack(spacing: 6) {
                Text(section.status.title).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                if !isOpen(section) { Text("\(section.tasks.count)").font(.bb(.subheadline)).foregroundStyle(BBColor.tertiary) }
                Icon("ui-down", size: 16).foregroundStyle(BBColor.tertiary).rotationEffect(.degrees(isOpen(section) ? 0 : -90))
            }
            .frame(maxWidth: .infinity, minHeight: 40, alignment: .leading)
            .contentShape(.rect)
        }
        .buttonStyle(.plain)
        .accessibilityAddTraits(.isHeader)
        .accessibilityValue(isOpen(section) ? "Раскрыто" : "Свёрнуто")
    }
}

private struct TaskRow: View {
    let task: TaskItem
    let note: String
    let agent: TaskBoard.Agent?

    var body: some View {
        HStack(alignment: .top, spacing: 12) {
            // Статус уже назван в заголовке раздела.
            TaskStatusMark(status: task.status).accessibilityHidden(true)
            TwoLines(title: task.title, note: note)
            switch agent {
            case .waiting: WaitingMark()
            case .working: WorkingMark()
            case nil: EmptyView()
            }
        }
        .padding(.vertical, 10)
        .contentShape(.rect)
        .accessibilityElement(children: .combine)
    }
}

/// Пустое кольцо, половина, три четверти и галочка: чем ближе к концу, тем полнее.
struct TaskStatusMark: View {
    let status: TaskItem.Status

    var body: some View {
        Group {
            switch status {
            case .backlog: Circle().strokeBorder(BBColor.tertiary, style: StrokeStyle(lineWidth: 1.8, dash: [2.6, 2.6]))
            case .todo: Circle().strokeBorder(BBColor.tertiary, lineWidth: 1.8)
            case .inProgress: pie(0.5)
            case .inReview: pie(0.75)
            case .done: Circle().fill(BBColor.text).overlay { Icon("glyph-check", size: 13).foregroundStyle(BBColor.background) }
            case .canceled: Circle().strokeBorder(BBColor.tertiary, lineWidth: 1.8).overlay { Icon("ui-plus", size: 13).rotationEffect(.degrees(45)).foregroundStyle(BBColor.tertiary) }
            }
        }
        .padding(1)
        .frame(width: 22, height: 22)
        .accessibilityLabel(status.title)
    }

    private func pie(_ part: Double) -> some View {
        Circle().strokeBorder(BBColor.text, lineWidth: 1.8).overlay {
            Circle().trim(from: 0, to: part).stroke(BBColor.text, lineWidth: 5.5).rotationEffect(.degrees(-90)).padding(7.25)
        }
    }
}

/// Столбики: чем выше приоритет, тем их больше. У срочной оранжевый значок, у задачи без приоритета ничего.
struct TaskPriorityMark: View {
    let priority: TaskItem.Priority

    var body: some View {
        if priority != .none {
            Group {
                if priority == .urgent {
                    RoundedRectangle(cornerRadius: 4, style: .continuous).fill(BBColor.waiting).overlay {
                        VStack(spacing: 1.8) {
                            Capsule().frame(width: 2, height: 5.6)
                            Circle().frame(width: 2, height: 2)
                        }
                        .foregroundStyle(.white)
                    }
                } else {
                    HStack(alignment: .bottom, spacing: 1.2) {
                        ForEach(1...3, id: \.self) { step in
                            RoundedRectangle(cornerRadius: 1.1, style: .continuous).fill(step <= level ? BBColor.secondary : BBColor.line)
                                .frame(width: 3.4, height: 2.3 + 3.4 * CGFloat(step))
                        }
                    }
                }
            }
            .frame(width: 16, height: 16)
            .accessibilityElement()
            .accessibilityLabel("Приоритет: \(priority.title.lowercased())")
        }
    }

    private var level: Int {
        switch priority {
        case .urgent, .high: 3
        case .medium: 2
        case .low: 1
        case .none: 0
        }
    }
}

/// Выбор статуса: в меню строки и на экране задачи он один и тот же.
struct StatusPicker: View {
    @Environment(AppModel.self) private var model
    let task: TaskItem

    var body: some View {
        Picker("Статус", selection: Binding { task.status } set: { next in Task { await model.pages.change(task, .status(next)) } }) {
            ForEach(TaskItem.Status.allCases, id: \.self) { Text($0.title).tag($0) }
        }
        .pickerStyle(.inline)
    }
}

private struct NewTaskView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var text = ""
    @State private var isAsking = false
    @FocusState private var isFocused: Bool
    let projects: [TaskProject]
    @State var project: String
    let created: (TaskItem) -> Void

    private var isSending: Bool { model.pages.sending.contains("new-task") }
    private var name: String { title.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var details: String { text.trimmingCharacters(in: .whitespacesAndNewlines) }
    private var isEmpty: Bool { name.isEmpty && details.isEmpty }

    var body: some View {
        @Bindable var pages = model.pages
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    VStack(alignment: .leading, spacing: 8) {
                        TextField("Что сделать", text: $title, axis: .vertical).font(.bb(.title, .semibold)).focused($isFocused)
                        TextField("Подробности", text: $text, axis: .vertical).font(.bb(.body)).lineLimit(3...)
                    }
                    PageGroup {
                        Menu {
                            Picker("Проект", selection: $project) { ForEach(projects) { Text($0.name).tag($0.id) } }
                        } label: { ValueRow(title: "Проект", value: projects.first { $0.id == project }?.name ?? "", opens: true) }
                            .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            .background(BBColor.background)
            .navigationTitle("Новая задача")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { if isEmpty { dismiss() } else { isAsking = true } } }
                ToolbarItem(placement: .confirmationAction) { Button("Создать") { create() }.disabled(name.isEmpty || isSending) }
            }
            .confirmationDialog("Удалить черновик задачи?", isPresented: $isAsking, titleVisibility: .visible) { Button("Удалить", role: .destructive) { dismiss() } }
            .alert(pages.actionError ?? "", isPresented: Binding { pages.actionError != nil } set: { if !$0 { pages.actionError = nil } }) { Button("Понятно") {} }
        }
        .tint(BBColor.text)
        .interactiveDismissDisabled(!isEmpty)
        .onAppear { isFocused = true }
    }

    private func create() {
        Task {
            guard let task = await model.pages.createTask(name, text: details, project: project) else { return }
            dismiss()
            created(task)
        }
    }
}
