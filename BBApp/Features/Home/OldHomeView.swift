import SwiftUI

/// Какой экран открывается без треда. Выбирается в настройках, пока старый и новый сравнивают.
enum HomeStyle: String, CaseIterable {
    case new, old

    static let key = "home.style"
    var title: String { self == .new ? "Новый" : "Старый" }
}

/// Прежний экран без открытого треда: кто ждёт ответа и поле для нового.
struct OldHomeView: View {
    @Environment(AppModel.self) private var model
    /// Поля для имени в настройках больше нет, но сохранённое имя в приветствии остаётся.
    @AppStorage("profile.name") private var name = ""
    @State private var text = ""
    @State private var isPicking = false
    @FocusState private var isFocused: Bool
    /// Кнопка «Новый тред» сразу поднимает клавиатуру.
    @Binding var wantsKeyboard: Bool
    let showList: () -> Void
    let search: () -> Void
    let open: (ThreadSummary) -> Void

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                GlassIconButton(title: "Треды", icon: "ui-menu", action: showList)
                Spacer()
                GlassIconButton(title: "Поиск", icon: "ui-search", action: search)
            }
            .padding(.horizontal, 16)
            .padding(.top, 4)
            Spacer(minLength: 0)
            Group {
                if isWriting {
                    Text("Что делаем?").font(.bb(.title, .semibold)).foregroundStyle(BBColor.text)
                } else {
                    summary
                }
            }
            .transition(.opacity)
            Spacer(minLength: 0)
            Spacer(minLength: 0).frame(maxHeight: isWriting ? 0 : 90)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .animation(.smooth(duration: 0.25), value: isWriting)
        .contentShape(.rect)
        .onTapGesture { isFocused = false }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 6) {
                if isWriting { ProjectButton { isPicking = true } }
                Composer(key: AppModel.newThreadDraft, placeholder: "Новый тред", text: $text, isFocused: $isFocused, isSending: model.isCreating,
                     place: .project(model.newThreadProject.selected), send: send)
            }
        }
        .background(BBColor.background)
        .onAppear { text = model.draft(for: AppModel.newThreadDraft); focusIfAsked() }
        .onChange(of: wantsKeyboard) { focusIfAsked() }
        .onChange(of: text) {
            model.setDraft(text, for: AppModel.newThreadDraft)
            // Во время отправки проект подбирает сама отправка.
            if !model.isCreating { model.newThreadProject.textChanged(text) }
        }
        .onChange(of: model.drafts.revision) { text = model.draft(for: AppModel.newThreadDraft) }
        .onChange(of: isDictating) { if isDictating { model.newThreadProject.prepare() } }
        .sheet(isPresented: $isPicking, onDismiss: { isFocused = true }) { ProjectPickerSheet {} }
        .modifier(FreshQuestions())
    }

    private var isDictating: Bool { model.dictation.states[AppModel.newThreadDraft] != nil }

    /// Диктовка и список проектов прячут клавиатуру, но сообщение всё ещё пишется.
    private var isWriting: Bool {
        isFocused || isPicking || isDictating || model.isCreating || model.drafts.hasFiles(in: AppModel.newThreadDraft)
    }

    private var waiting: [ThreadSummary] { model.waitingThreads }
    private var workingCount: Int { model.threads.count { $0.activity == .working && !$0.isHidden } }

    private var summary: some View {
        VStack(spacing: 0) {
            Text(greeting).font(.bb(.title2, .semibold)).foregroundStyle(BBColor.text)
            Text(state).font(.bb(.body)).foregroundStyle(BBColor.secondary).padding(.top, 4)
            if let first = waiting.first {
                Button { open(first) } label: { card(first) }
                    .buttonStyle(.plain)
                    .background(alignment: .bottom) {
                        if waiting.count > 1 {
                            surface.frame(height: 72).padding(.horizontal, 16).offset(y: 10)
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.top, 26)
            }
        }
        .multilineTextAlignment(.center)
    }

    private func card(_ thread: ThreadSummary) -> some View {
        HStack(spacing: 14) {
            WaitingMark()
            VStack(alignment: .leading, spacing: 2) {
                Text(thread.title).font(.bb(.body, .medium)).foregroundStyle(BBColor.text).lineLimit(1)
                Text(model.homeQuestions.questions[thread.id]?.summary ?? "Ждёт вашего ответа").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).lineLimit(2)
            }
            .multilineTextAlignment(.leading)
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(18)
        .frame(minHeight: 96)
        .background(surface)
        .contentShape(.rect)
    }

    private var surface: some View {
        RoundedRectangle(cornerRadius: 24, style: .continuous)
            .fill(Color.solo(light: 0xFFFFFF, dark: 0x2C2C2F))
            .shadow(color: .black.opacity(0.07), radius: 12, y: 6)
            .shadow(color: .black.opacity(0.04), radius: 1)
    }

    private var greeting: String {
        let hello = switch Calendar.current.component(.hour, from: .now) {
        case 5..<12: "Доброе утро"
        case 12..<18: "Добрый день"
        case 18..<23: "Добрый вечер"
        default: "Доброй ночи"
        }
        let name = name.trimmingCharacters(in: .whitespaces)
        return name.isEmpty ? hello : "\(hello), \(name)"
    }

    private var state: String {
        let parts = [Self.people(waiting.count, "ждёт ответа", "ждут ответа"), Self.people(workingCount, "работает", "работают")].compactMap(\.self)
        guard !parts.isEmpty else { return "Все свободны" }
        let line = parts.joined(separator: ", ")
        return line.prefix(1).uppercased() + line.dropFirst()
    }

    static func people(_ count: Int, _ one: String, _ many: String) -> String? {
        let words = ["один", "двое", "трое", "четверо", "пятеро", "шестеро", "семеро"]
        return switch count {
        case 0: nil
        case 1: "один \(one)"
        case 2...7: "\(words[count - 1]) \(many)"
        default: "\(count) \(count % 10 == 1 && count % 100 != 11 ? one : many)"
        }
    }

    private func focusIfAsked() {
        guard wantsKeyboard else { return }
        wantsKeyboard = false
        isFocused = true
    }

    private func send() {
        let message = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !message.isEmpty || model.drafts.hasFiles(in: AppModel.newThreadDraft), !model.drafts.isPreparing(AppModel.newThreadDraft) else { return }
        let place = model.place
        Task {
            guard let thread = await model.createThread(message) else { return }
            text = model.draft(for: AppModel.newThreadDraft)
            // Пока тред создавался, могли уйти отсюда: тогда он просто появится в списке.
            if model.place == place, !isPicking { open(thread) }
        }
    }
}
