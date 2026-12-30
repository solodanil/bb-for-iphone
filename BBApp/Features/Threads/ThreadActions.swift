import SwiftUI

/// Действия с тредом: в меню строки и в шапке чата они одни и те же, порядок как на вебе.
struct ThreadActions: View {
    @Environment(AppModel.self) private var model
    @Environment(\.askAboutThread) private var ask
    let thread: ThreadSummary
    var onArchive: () -> Void = {}

    var body: some View {
        if let server = model.server {
            Section {
                Button { UIPasteboard.general.url = thread.link(on: server) } label: { Label("Скопировать ссылку", image: "ui-copy") }
            }
        }
        Section {
            Button { model.setPinned(!thread.isPinned, thread) } label: { Label(thread.isPinned ? "Открепить" : "Закрепить", image: "glyph-pin") }
            if thread.isUnread {
                Button { model.markRead(thread) } label: { Label("Отметить прочитанным", systemImage: "checkmark.circle") }
            } else {
                Button { model.setUnread(thread) } label: { Label("Отметить непрочитанным", systemImage: "circle.fill") }
            }
            if thread.parentId != nil {
                Picker(selection: Binding { thread.parentNotifications } set: { if let next = $0 { model.setParentNotifications(next, thread) } }) {
                    ForEach(ThreadSummary.ParentNotifications.allCases, id: \.self) { Text($0.title).tag(Optional($0)) }
                } label: { Label("Уведомлять родителя", image: "glyph-megaphone") }
                    .pickerStyle(.menu)
            }
        }
        Section {
            Button { ask(.rename(thread)) } label: { Label("Переименовать", image: "glyph-pencil") }
            Button { model.regenerateTitle(thread) } label: { Label("Придумать название", image: "ui-retry") }
        }
        Section {
            Button { model.archive(thread); onArchive() } label: { Label("В архив", image: "ui-archive") }
            Button(role: .destructive) {
                Task { if let hasSubthreads = await model.hasSubthreads(thread) { ask(.delete(thread, hasSubthreads: hasSubthreads)) } }
            } label: { Label("Удалить", systemImage: "trash") }
        }
    }
}

extension ThreadSummary.ParentNotifications {
    var title: String {
        switch self {
        case .auto: "Всегда"
        case .stuck: "Если застрял"
        case .off: "Никогда"
        }
    }
}

/// Меню закрывается раньше, чем человек ответит, поэтому вопрос показывает экран под ним.
enum ThreadQuestion {
    case rename(ThreadSummary)
    case delete(ThreadSummary, hasSubthreads: Bool)
}

extension EnvironmentValues {
    @Entry var askAboutThread: (ThreadQuestion) -> Void = { _ in }
}

extension View {
    /// Нужен экрану с меню треда. У листа свой: вопрос экрана под ним не виден.
    func asksAboutThreads() -> some View { modifier(ThreadQuestions()) }
}

private struct ThreadQuestions: ViewModifier {
    @Environment(AppModel.self) private var model
    @State private var renamed: ThreadSummary?
    @State private var title = ""
    @State private var deleted: (thread: ThreadSummary, hasSubthreads: Bool)?

    func body(content: Content) -> some View {
        content
            .environment(\.askAboutThread) { question in
                switch question {
                case .rename(let thread):
                    title = thread.title
                    renamed = thread
                case .delete(let thread, let hasSubthreads): deleted = (thread, hasSubthreads)
                }
            }
            .alert("Название треда", isPresented: Binding { renamed != nil } set: { if !$0 { renamed = nil } }, presenting: renamed) { thread in
                TextField("Название", text: $title)
                Button("Отмена", role: .cancel) {}
                Button("Сохранить") { model.rename(thread, to: title) }
            }
            .alert("Удалить «\(deleted?.thread.title ?? "")»?", isPresented: Binding { deleted != nil } set: { if !$0 { deleted = nil } }, presenting: deleted) { asked in
                Button("Удалить", role: .destructive) { model.delete(asked.thread, withSubthreads: asked.hasSubthreads) }
                Button("Отмена", role: .cancel) {}
            } message: { asked in
                Text(asked.hasSubthreads ? "Вместе с ним удалятся его сабтреды. Вернуть их будет нельзя." : "Вернуть его будет нельзя.")
            }
    }
}
