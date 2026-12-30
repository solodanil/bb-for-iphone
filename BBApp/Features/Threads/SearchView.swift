import SwiftUI

/// Поиск: названия находятся сразу, совпадения в сообщениях и архив приходят с сервера следом.
struct SearchView: View {
    @Environment(AppModel.self) private var model
    @State private var query = ""
    @State private var search = SearchQuery()
    @FocusState private var isFocused: Bool

    let open: (ThreadSummary) -> Void
    let close: () -> Void

    var body: some View {
        ScrollView {
            // Не LazyVStack: когда тред переходит из названий в сообщения, ленивый список оставляет его старую строку.
            VStack(alignment: .leading, spacing: 0) {
                section("Треды", titles)
                section("В сообщениях", messages)
                section("В архиве", search.found.archived)
                if !needle.isEmpty, titles.isEmpty, messages.isEmpty, search.found.archived.isEmpty { SearchPlaceholder(search: search) }
            }
            .padding(.horizontal, 20)
        }
        .scrollDismissesKeyboard(.interactively)
        .scrollEdgeEffectHidden(true, for: .all)
        .dissolvesAtEdges()
        .safeAreaInset(edge: .top, spacing: 0) { field }
        .onAppear { isFocused = true }
        .task(id: needle) { await search.run(needle, in: model) }
    }

    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    private var titles: [SearchHit] { Array(SearchQuery.titles(needle, in: model.threads).prefix(20)) }

    private var messages: [SearchHit] {
        let shown = Set(titles.map(\.id))
        return search.found.active.filter { $0.snippet != nil && !shown.contains($0.id) }
    }

    private var field: some View {
        HStack(spacing: 0) {
            HStack(spacing: 8) {
                Icon("ui-search", size: 22)
                TextField("Поиск", text: $query)
                    .font(.bb(.body)).focused($isFocused).submitLabel(.search).autocorrectionDisabled()
            }
            .foregroundStyle(BBColor.text)
            .padding(.horizontal, 12)
            .frame(height: 44)
            .bbGlass(in: .capsule)
            Button("Отмена", action: close).font(.bb(.body)).foregroundStyle(BBColor.text).buttonStyle(.plain)
                .padding(.horizontal, 19).frame(height: 44)
        }
        .padding(.leading, 20)
        .padding(.top, 4)
        .padding(.bottom, 8)
    }

    @ViewBuilder private func section(_ title: String, _ hits: [SearchHit]) -> some View {
        if !hits.isEmpty {
            Text(title).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).padding(.top, 14).padding(.bottom, 6)
            ForEach(hits) { hit in
                Button { open(hit.thread) } label: { SearchHitRow(hit: hit, needle: needle) }.buttonStyle(.plain)
            }
        }
    }
}

/// Запрос к серверу с паузой на набор, общий для поиска и архива.
@Observable
final class SearchQuery {
    private(set) var found = SearchResults()
    private(set) var isLoading = false
    private(set) var error: String?

    func run(_ needle: String, in model: AppModel) async {
        error = nil
        guard needle.count >= 2 else {
            found = SearchResults()
            isLoading = false
            return
        }
        isLoading = true
        do {
            try await Task.sleep(for: .milliseconds(250))
            found = try await model.search(needle)
        } catch {
            // Набрали следующую букву: ответ ждёт уже новый запрос.
            if Task.isCancelled { return }
            found = SearchResults()
            self.error = (error as? APIError)?.message
        }
        isLoading = false
    }

    /// Тред вернули из архива, а результаты поиска ещё старые.
    func remove(_ id: String) { found.archived.removeAll { $0.id == id } }

    /// Названия находятся на телефоне сразу, но только среди загруженных тредов.
    static func titles(_ needle: String, in threads: [ThreadSummary]) -> [SearchHit] {
        guard !needle.isEmpty else { return [] }
        return threads.filter { $0.title.localizedStandardContains(needle) }.sorted { $0.updatedAt > $1.updatedAt }.map { SearchHit(thread: $0) }
    }
}

/// Пусто в результатах: ещё ищем, не нашли или не смогли спросить сервер.
private struct SearchPlaceholder: View {
    let search: SearchQuery

    var body: some View {
        Group {
            if search.isLoading { WorkingMark() } else {
                Text(search.error ?? "Ничего не нашлось").font(.bb(.body)).foregroundStyle(BBColor.secondary).multilineTextAlignment(.center)
            }
        }
        .frame(maxWidth: .infinity).padding(.top, 60).padding(.horizontal, 20)
    }
}

private struct SearchHitRow: View {
    @Environment(AppModel.self) private var model
    let hit: SearchHit
    let needle: String

    var body: some View {
        let project = model.project(of: hit.thread)
        let icon = "project:" + (hit.thread.projectId ?? "")
        return HStack(alignment: .top, spacing: 12) {
            ArtView(art: model.logos[icon] == nil ? .glyph("message", color: nil) : .logo(key: icon))
            VStack(alignment: .leading, spacing: 2) {
                Text(marked(hit.thread.title)).font(.bb(.body)).foregroundStyle(BBColor.text).lineLimit(1)
                Text(hit.snippet.map(excerpt) ?? AttributedString(state(hit.thread, project)))
                    .font(.bb(.subheadline)).foregroundStyle(BBColor.secondary).lineLimit(2)
            }
        }
        .padding(.vertical, 10)
        .frame(maxWidth: .infinity, alignment: .leading)
        .contentShape(.rect)
    }

    private func state(_ thread: ThreadSummary, _ project: Project?) -> String {
        let state = switch thread.activity {
        case .waiting: "ждёт ответа"
        case .working: "работает"
        case .failed: "остановился с ошибкой"
        case .idle: shortAge(since: thread.updatedAt)
        }
        return "\(project?.name ?? "Без проекта"), \(state)"
    }

    /// Кусок сообщения вокруг совпадения, чтобы оно было видно в двух строках.
    private func excerpt(_ text: String) -> AttributedString {
        let line = text.split(whereSeparator: \.isWhitespace).joined(separator: " ")
        guard let range = line.localizedStandardRange(of: needle) else { return AttributedString(line) }
        let start = line.index(range.lowerBound, offsetBy: -24, limitedBy: line.startIndex) ?? line.startIndex
        return marked((start > line.startIndex ? "…" : "") + line[start...].prefix(220))
    }

    private func marked(_ text: String) -> AttributedString {
        var result = AttributedString(text)
        if let range = text.localizedStandardRange(of: needle), let marked = Range(range, in: result) {
            result[marked].inlinePresentationIntent = .stronglyEmphasized
            result[marked].foregroundColor = BBColor.text
        }
        return result
    }
}

struct ArchiveView: View {
    @Environment(AppModel.self) private var model
    @State private var threads: [ThreadSummary]?
    @State private var error: APIError?
    @State private var query = ""
    @State private var search = SearchQuery()
    /// Свой: сообщение экрана под листом не видно.
    @State private var problem: String?
    let open: (ThreadSummary) -> Void

    var body: some View {
        NavigationStack {
            List {
                if needle.isEmpty {
                    ForEach(threads ?? []) { thread in
                        row(thread) {
                            ThreadRow(title: thread.title, project: model.project(of: thread)?.name, art: .provider(thread.providerId ?? ""), mark: .age(thread.updatedAt))
                        }
                    }
                } else {
                    ForEach(hits) { hit in row(hit.thread) { SearchHitRow(hit: hit, needle: needle).padding(.horizontal, 20) } }
                    if hits.isEmpty { SearchPlaceholder(search: search).listRowSeparator(.hidden) }
                }
            }
            .listStyle(.plain)
            .environment(\.defaultMinListRowHeight, 0)
            .overlay {
                if needle.isEmpty {
                    if let error { Text(error.message).foregroundStyle(BBColor.secondary) }
                    else if threads == nil { WorkingMark() }
                    else if threads?.isEmpty == true { Text("В архиве пусто").foregroundStyle(BBColor.secondary) }
                }
            }
            .searchable(text: $query, prompt: "Поиск в архиве")
            .autocorrectionDisabled()
            .scrollDismissesKeyboard(.interactively)
            .navigationTitle("Архив")
            .navigationBarTitleDisplayMode(.inline)
        }
        .alert(problem ?? "", isPresented: Binding { problem != nil } set: { if !$0 { problem = nil } }) { Button("Понятно") {} }
        .task {
            do { threads = try await model.archivedThreads() } catch { self.error = error as? APIError }
        }
        .task(id: needle) { await search.run(needle, in: model) }
    }

    private var needle: String { query.trimmingCharacters(in: .whitespacesAndNewlines) }

    /// Сначала совпадения в названиях, за ними в сообщениях.
    private var hits: [SearchHit] {
        let titles = SearchQuery.titles(needle, in: threads ?? [])
        let shown = Set(titles.map(\.id))
        return titles + search.found.archived.filter { !shown.contains($0.id) }
    }

    private func row(_ thread: ThreadSummary, @ViewBuilder label: () -> some View) -> some View {
        Button { open(thread) } label: { label() }
            .buttonStyle(RowButtonStyle())
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .swipeActions {
                Button("Вернуть") { restore(thread) }.tint(BBColor.text)
            }
    }

    private func restore(_ thread: ThreadSummary) {
        Task {
            do {
                try await model.unarchive(thread)
                threads?.removeAll { $0.id == thread.id }
                search.remove(thread.id)
            } catch { problem = (error as? APIError)?.message }
        }
    }
}
