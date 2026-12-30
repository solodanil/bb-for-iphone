import SwiftUI

/// Плашка над полем ввода, пока сабтреды работают или ждут ответа. Один открывается сразу, несколько списком.
struct SubthreadsPill: View {
    @Environment(AppModel.self) private var model
    @Environment(\.chatRoutes) private var routes
    let threadId: String
    @Binding var showsAll: Bool

    var body: some View {
        let family = Subthreads(of: threadId, in: model.threads)
        let active = family.active
        ZStack {
            if !active.isEmpty {
                Button {
                    if active.count == 1 { routes.thread(active[0].id, nil) } else { showsAll = true }
                } label: {
                    HStack(spacing: 8) {
                        MarkView(mark: family.mark)
                        Text(family.title).font(.bb(.subheadline, .medium)).foregroundStyle(BBColor.text).lineLimit(1)
                        Icon("ui-right", size: 16).foregroundStyle(BBColor.tertiary)
                    }
                    .padding(.leading, 12)
                    .padding(.trailing, 10)
                    .frame(minHeight: 44)
                    .contentShape(.capsule)
                    .bbGlass(in: .capsule)
                    .accessibilityElement(children: .combine)
                }
                .buttonStyle(.plain)
                .accessibilityHint(active.count == 1 ? "Открывает сабтред" : "Показывает сабтреды")
                .accessibilityIdentifier("subthreads")
                .padding(.horizontal, 20)
                .padding(.bottom, 10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .transition(.opacity)
            }
        }
        .animation(.smooth(duration: 0.2), value: active.map(\.id))
    }
}

/// Пункт меню треда: здесь сабтреды видно и тогда, когда все закончили.
struct SubthreadsMenuItem: View {
    @Environment(AppModel.self) private var model
    let threadId: String
    @Binding var showsAll: Bool

    var body: some View {
        let count = Subthreads(of: threadId, in: model.threads).rows.count
        if count > 0 { Button { showsAll = true } label: { Label("Сабтреды, \(count)", image: "ui-agent") } }
    }
}

struct SubthreadsSheet: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    let threadId: String
    let open: (String) -> Void
    /// Открываем, когда лист уже уехал: вместе с тредом меняется и экран, который его показал.
    @State private var chosen: String?

    var body: some View {
        let rows = Subthreads(of: threadId, in: model.threads).rows
        NavigationStack {
            List(rows) { row in
                Button { chosen = row.id; dismiss() } label: {
                    ThreadRow(title: row.thread.title, project: nil, art: .provider(row.thread.providerId ?? ""),
                              mark: row.mark == .none ? .age(row.thread.updatedAt) : row.mark, depth: row.depth)
                }
                .buttonStyle(RowButtonStyle())
                .swipeActions(edge: .leading) {
                    Button { model.archive(row.thread) } label: { Label("В архив", image: "ui-archive") }.tint(BBColor.secondary)
                }
                .contextMenu { ThreadActions(thread: row.thread) }
                .listRowInsets(EdgeInsets())
                .listRowSeparator(.hidden)
                .listRowBackground(Color.clear)
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .navigationTitle("Сабтреды")
            .navigationBarTitleDisplayMode(.inline)
        }
        .asksAboutThreads()
        .presentationDetents([.medium, .large])
        .onDisappear { if let chosen { open(chosen) } }
        // Последний убрали в архив: показывать больше нечего.
        .onChange(of: rows.isEmpty) { _, isEmpty in if isEmpty { dismiss() } }
    }
}

/// Строка ленты о сабтреде: «Ревью: закончил». Нажатие открывает его.
struct SubthreadEventView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.chatRoutes) private var routes
    let event: SubthreadEvent

    var body: some View {
        Button { routes.thread(event.thread, nil) } label: {
            HStack(spacing: 8) {
                Icon("ui-agent", size: 20).foregroundStyle(BBColor.secondary)
                Text(model.chatNames.thread(event.thread) ?? event.name ?? "Сабтред").foregroundStyle(BBColor.text).lineLimit(1)
                Text(event.outcome.title).foregroundStyle(event.outcome == .failed ? BBColor.failed : BBColor.secondary).fixedSize()
                Icon("ui-right", size: 16).foregroundStyle(BBColor.tertiary)
            }
            .font(.bb(.subheadline))
            .padding(.vertical, 9)
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(.rect)
            .accessibilityElement(children: .combine)
        }
        .buttonStyle(.plain)
        .padding(.vertical, -9)
        .accessibilityHint("Открывает сабтред")
    }
}

/// Сообщение от агента другого треда. Стоит слева, чтобы его не приняли за своё.
struct AgentMessageView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.chatRoutes) private var routes
    @Environment(FeedHold.self) private var hold: FeedHold?
    let text: String
    let files: [RemoteFile]
    let sender: String?
    @State private var isExpanded = false

    var body: some View {
        VStack(alignment: .leading, spacing: 8) {
            Button { if let sender { routes.thread(sender, nil) } } label: {
                HStack(spacing: 8) {
                    Icon("ui-agent", size: 20).foregroundStyle(BBColor.secondary)
                    Text(sender.flatMap(model.chatNames.thread) ?? "Другой агент").font(.bb(.subheadline, .medium)).foregroundStyle(BBColor.text).lineLimit(1)
                    if sender != nil { Icon("ui-right", size: 16).foregroundStyle(BBColor.tertiary) }
                }
                .frame(maxWidth: .infinity, minHeight: 28, alignment: .leading)
                .contentShape(.rect)
            }
            .buttonStyle(.plain)
            .disabled(sender == nil)
            .accessibilityLabel("Сообщение от треда \(sender.flatMap(model.chatNames.thread) ?? "")")
            if !text.isEmpty {
                Text(text).font(.bb(.subheadline)).lineSpacing(BBLeading.label).foregroundStyle(BBColor.secondary)
                    .lineLimit(isExpanded ? nil : 4)
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .contentShape(.rect)
                    .onTapGesture {
                        // Раскрытое растёт вниз, строка остаётся под пальцем.
                        hold?.mode = .free
                        withAnimation(.smooth(duration: 0.25)) { isExpanded.toggle() }
                    }
                    .accessibilityAddTraits(.isButton)
                    .accessibilityHint(isExpanded ? "Свернуть" : "Показать целиком")
                    .contextMenu { Button { UIPasteboard.general.string = text } label: { Label("Скопировать", image: "ui-copy") } }
            }
            if !files.isEmpty { MessageFiles(files: files) }
        }
        .padding(.horizontal, 16)
        .padding(.vertical, 12)
        .background(BBColor.block, in: .rect(cornerRadius: 22, style: .continuous))
        .task(id: sender) { if let sender { model.loadMentions([.thread(sender, message: nil)]) } }
    }
}
