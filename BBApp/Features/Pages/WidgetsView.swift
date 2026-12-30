import SwiftUI

/// Виджеты для экрана «Домой»: как они выглядят сейчас и поле, в котором просят новый.
struct WidgetsView: View {
    static let draft = "widgets"

    @Environment(AppModel.self) private var model
    @State private var text = ""
    /// Виджет, который просят изменить. Пусто, если просят новый.
    @State private var changing: WidgetInfo?
    @State private var removing: WidgetInfo?
    @FocusState private var isFocused: Bool
    let open: (String) -> Void

    var body: some View {
        let widgets = model.pages.widgets
        PageScroll(isReady: widgets != nil, error: model.pages.errors[.widgets], reload: { await model.pages.loadWidgets(isFresh: $0) }) {
            if let widgets {
                if widgets.isEmpty { Text("Здесь появятся ваши виджеты. Напишите, что хотите видеть на экране «Домой».").font(.bb(.body)).foregroundStyle(BBColor.secondary) }
                TimelineView(.everyMinute) { moment in
                    VStack(alignment: .leading, spacing: 28) { ForEach(widgets) { item($0, now: moment.date) } }
                }
                if !widgets.isEmpty {
                    Text("Чтобы поставить виджет, задержите палец на пустом месте экрана «Домой», нажмите «Изменить», «Добавить виджет» и найдите bb. Какой показать, выбирается в настройках самого виджета.")
                        .font(.bb(.footnote)).foregroundStyle(BBColor.secondary).padding(.horizontal, 4).padding(.top, 6)
                }
            }
        }
        .scrollDismissesKeyboard(.interactively)
        .pageHeader { PageTitle(text: "Виджеты") }
        .safeAreaInset(edge: .bottom, spacing: 0) {
            VStack(alignment: .leading, spacing: 8) {
                if let changing { target(changing) }
                Composer(key: Self.draft, placeholder: changing == nil ? "Какой виджет сделать?" : "Что изменить?", text: $text, isFocused: $isFocused,
                         isSending: model.pages.sending.contains("make-widget"), allowsFiles: false, send: send)
            }
            .fade(.bottom)
        }
        .onAppear { text = model.draft(for: Self.draft) }
        .onChange(of: text) { model.setDraft(text, for: Self.draft) }
        .onChange(of: model.drafts.revision) { text = model.draft(for: Self.draft) }
        .confirmationDialog("Удалить виджет «\(removing?.name ?? "")»?", isPresented: Binding { removing != nil } set: { if !$0 { removing = nil } }, titleVisibility: .visible, presenting: removing) { widget in
            Button("Удалить", role: .destructive) { Task { await model.pages.removeWidget(widget) } }
        } message: { _ in
            Text("На экране «Домой» он тоже перестанет работать.")
        }
    }

    private func item(_ widget: WidgetInfo, now: Date) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            card(widget, now: now)
                .frame(height: 170)
                .background(BBColor.block, in: .rect(cornerRadius: 28, style: .continuous))
            Menu {
                Button { change(widget) } label: { Label("Изменить", image: "glyph-pencil") }
                Button(role: .destructive) { removing = widget } label: { Label("Удалить", systemImage: "trash") }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text(widget.name).font(.bb(.body, .semibold)).foregroundStyle(BBColor.text)
                        if !widget.description.isEmpty { Text(widget.description).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary) }
                    }
                    .multilineTextAlignment(.leading)
                    .frame(maxWidth: .infinity, alignment: .leading)
                    Icon("ui-dots", size: 22).foregroundStyle(BBColor.secondary)
                }
                .padding(.horizontal, 4)
                .contentShape(.rect)
            }
            .menuOrder(.fixed)
            .accessibilityLabel("Действия с виджетом \(widget.name)")
        }
    }

    @ViewBuilder private func card(_ widget: WidgetInfo, now: Date) -> some View {
        if let payload = model.pages.widgetPayloads[widget.id], let face = payload.face(at: now) {
            WidgetCard(face: face, size: .medium, clock: WidgetClock(now: now, timeZone: payload.timeZone)) { mark in
                Button { Task { await model.pages.check(mark, in: widget) } } label: { WidgetMark(isDone: mark.isDone) }
                    .buttonStyle(.plain)
                    .accessibilityLabel(mark.isDone ? "Снять отметку" : "Отметить")
            }
        } else {
            Group {
                if model.pages.brokenWidgets.contains(widget.id) {
                    Text("Не удалось получить данные").font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
                } else {
                    WorkingMark()
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// Над полем видно, какой виджет правят.
    private func target(_ widget: WidgetInfo) -> some View {
        Button { changing = nil } label: {
            HStack(spacing: 6) {
                Text("Меняем «\(widget.name)»").font(.bb(.subheadline, .medium)).lineLimit(1)
                Icon("ui-plus", size: 16).rotationEffect(.degrees(45))
            }
            .foregroundStyle(BBColor.text)
            .padding(.horizontal, 14)
            .frame(height: 36)
            .contentShape(.capsule)
            .bbGlass(in: .capsule)
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 20)
        .accessibilityLabel("Не менять «\(widget.name)»")
    }

    private func change(_ widget: WidgetInfo) {
        changing = widget
        isFocused = true
    }

    private func send() {
        let request = text.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !request.isEmpty else { return }
        let target = changing
        Task {
            guard let thread = await model.pages.makeWidget(request, changing: target) else { return }
            model.drafts.sent(request, [], from: Self.draft)
            if changing == target { changing = nil }
            open(thread)
        }
    }
}
