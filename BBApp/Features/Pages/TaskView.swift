import SwiftUI

struct TaskView: View {
    @Environment(AppModel.self) private var model
    @State private var isPickingDay = false
    @State private var isDelegating = false
    let id: String
    let push: (PluginPage) -> Void
    let open: (String) -> Void

    var body: some View {
        let board = model.pages.board
        let task = board?[id]
        PageScroll(isReady: task != nil, error: model.pages.errors[.tasks], reload: reload) {
            if let board, let task { content(task, board) }
        }
        .navigationTitle(task?.key ?? "")
        .navigationSubtitle(task.flatMap { board?.project(of: $0)?.name } ?? "")
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                Menu {
                    if let task {
                        Button("Скопировать номер") { UIPasteboard.general.string = task.key }
                        Button("Скопировать текст") { UIPasteboard.general.string = [task.title, task.text].filter { !$0.isEmpty }.joined(separator: "\n\n") }
                    }
                } label: { Icon("ui-dots").foregroundStyle(BBColor.text) }
                    .accessibilityLabel("Действия с задачей")
            }
        }
        .safeAreaInset(edge: .bottom, spacing: 0) { if let task, !task.status.isClosed { delegate(task) } }
        .sheet(isPresented: $isPickingDay) { if let task { DueDayView(task: task) } }
    }

    private func reload(_ isPulled: Bool) async {
        if isPulled || model.pages.board?[id] == nil { await model.pages.loadTasks() }
        if let task = model.pages.board?[id] { await model.pages.loadTask(task) }
    }

    @ViewBuilder private func content(_ task: TaskItem, _ board: TaskBoard) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(task.title).font(.bb(.title, .semibold)).foregroundStyle(BBColor.text)
                .fixedSize(horizontal: false, vertical: true)
                .accessibilityAddTraits(.isHeader)
            if !task.text.isEmpty { StreamingMarkdownText(text: task.text, look: .plain).foregroundStyle(BBColor.text).textSelection(.enabled) }
        }
        PageGroup {
            Menu { StatusPicker(task: task) } label: { ValueRow(title: "Статус", value: task.status.title, opens: true) }
            BBColor.line.frame(height: 1)
            Menu {
                Picker("Важность", selection: Binding { task.priority } set: { next in Task { await model.pages.change(task, .priority(next)) } }) {
                    ForEach(TaskItem.Priority.allCases, id: \.self) { Text($0.title).tag($0) }
                }
            } label: { ValueRow(title: "Важность", value: task.priority.title, opens: true) }
            BBColor.line.frame(height: 1)
            Button { isPickingDay = true } label: { ValueRow(title: "Срок", value: task.dueDay.flatMap { Ru.day($0) }.map { Ru.dayMonth($0) } ?? "Нет", opens: true) }
        }
        .buttonStyle(.plain)
        .menuOrder(.fixed)
        let subtasks = board.subtasks(of: task)
        if !subtasks.isEmpty {
            PageGroup(title: "Подзадачи") {
                PageRows(items: subtasks) { subtask in
                    HStack(alignment: .top, spacing: 12) {
                        Button { Task { await model.pages.change(subtask, .status(subtask.status == .done ? .todo : .done)) } } label: { CheckMark(isOn: subtask.status == .done).padding(11).contentShape(.rect) }
                            .padding(-11)
                            .accessibilityLabel(subtask.status == .done ? "Вернуть в работу" : "Отметить готовой")
                        Button { push(.task(subtask.id)) } label: { TwoLines(title: subtask.title, isStruck: subtask.status.isClosed).contentShape(.rect) }
                    }
                    .buttonStyle(.plain)
                    .padding(.vertical, 12)
                }
            }
        }
        if let threads = model.pages.taskThreads[task.id], !threads.isEmpty {
            let waiting = Set(model.waitingThreads.map(\.id))
            PageGroup(title: "Треды") {
                PageRows(items: threads) { thread in
                    Button { open(thread.id) } label: {
                        HStack(spacing: 10) {
                            TwoLines(title: thread.title, note: thread.note(isWaiting: waiting.contains(thread.id)))
                            RowArrow()
                        }
                        .padding(.vertical, 11)
                        .contentShape(.rect)
                    }
                    .buttonStyle(.plain)
                }
            }
        }
    }

    @ViewBuilder private func delegate(_ task: TaskItem) -> some View {
        let presets = model.pages.presets
        if !presets.isEmpty {
            MainButton(title: "Поручить агенту", height: 52, isBusy: model.pages.sending.contains("delegate")) { isDelegating = true }
                .confirmationDialog("Кому поручить \(task.key)?", isPresented: $isDelegating, titleVisibility: .visible) {
                    ForEach(presets) { preset in
                        Button(preset.name) { Task { if let thread = await model.pages.delegate(task, to: preset) { open(thread) } } }
                    }
                } message: { Text("Агент сразу начнёт работу в новом треде.") }
                .padding(.horizontal, 20)
                .padding(.top, 10)
                .padding(.bottom, 6)
                .fade(.bottom)
        }
    }
}

private struct DueDayView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @State private var date: Date
    let task: TaskItem

    init(task: TaskItem) {
        self.task = task
        _date = State(initialValue: task.dueDay.flatMap { Ru.day($0) } ?? .now)
    }

    var body: some View {
        NavigationStack {
            DatePicker("Срок", selection: $date, displayedComponents: .date)
                .datePickerStyle(.graphical)
                .environment(\.locale, Ru.locale)
                .padding(.horizontal, 16)
                .navigationTitle("Срок")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar {
                    if task.dueDay != nil { ToolbarItem(placement: .cancellationAction) { Button("Убрать") { save(nil) } } }
                    ToolbarItem(placement: .confirmationAction) { Button("Готово") { save(Ru.key(date)) } }
                }
        }
        .tint(BBColor.text)
        .presentationDetents([.height(500)])
    }

    private func save(_ day: String?) {
        dismiss()
        guard day != task.dueDay else { return }
        Task { await model.pages.change(task, .due(day)) }
    }
}
