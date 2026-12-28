import SwiftUI

/// «Новый проект»: пишешь название, папка с ним появляется сама. Место можно сменить.
struct NewProjectView: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var phase
    @State var form: NewProject
    @State private var path: [String] = []
    @FocusState private var isFocused: Bool
    /// Отдаёт проект, который пора выбрать для нового треда.
    let done: (String) -> Void

    var body: some View {
        NavigationStack(path: $path) {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    TextField("Название", text: $form.title)
                        .font(.bb(.title, .semibold))
                        .focused($isFocused)
                        .submitLabel(.done)
                        // Название станет именем папки, поправлять его незаметно нельзя.
                        .autocorrectionDisabled()
                        // Чужой проект открывает только кнопка, на которой так и написано.
                        .onSubmit { if !isTaken { submit() } }
                        .accessibilityIdentifier("project-name")
                    VStack(alignment: .leading, spacing: 8) {
                        PageGroup {
                            machineRow
                            BBColor.line.frame(height: 1)
                            folderRow
                        }
                        note.font(.bb(.footnote)).foregroundStyle(BBColor.secondary).padding(.horizontal, 18)
                    }
                }
                .padding(20)
            }
            .background(BBColor.background)
            .navigationTitle("Новый проект")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("Отмена") { dismiss() }.disabled(form.isSending) }
                ToolbarItem(placement: .confirmationAction) {
                    Button(action: submit) {
                        Text(isTaken ? "Открыть" : "Создать").foregroundStyle(canSubmit ? BBColor.background : BBColor.tertiary)
                    }
                    .buttonStyle(.glassProminent)
                    .disabled(!canSubmit)
                }
            }
            .navigationDestination(for: String.self) { folder in
                FolderPicker(form: form, path: folder, open: { path.append($0) }) {
                    form.choose($0)
                    path = []
                }
            }
            .alert(form.error ?? "", isPresented: Binding { form.error != nil } set: { if !$0 { form.error = nil } }) { Button("Понятно") {} }
        }
        .tint(BBColor.text)
        .presentationBackground(BBColor.background)
        .interactiveDismissDisabled(form.isSending)
        .onAppear { isFocused = true }
        .task { await form.load() }
        // Ноутбук могли открыть, пока приложение было свёрнуто.
        .onChange(of: phase) { old, next in if next == .active, old != .active { Task { await form.load() } } }
    }

    private var machineRow: some View {
        Menu {
            ForEach(form.machines) { machine in
                Toggle(isOn: Binding { machine.id == form.machine?.id } set: { _ in Task { await form.select(machine) } }) {
                    Text(machine.name)
                    if !machine.isOnline { Text("Не на связи") }
                }
                .disabled(!machine.isOnline)
            }
        } label: { ValueRow(title: "Машина", value: form.machine?.name ?? "", opens: true) }
            .buttonStyle(.plain)
            .disabled(form.machines.isEmpty || form.isSending)
    }

    private var folderRow: some View {
        Button {
            guard let place = form.place else { return }
            path = form.trail(to: place.folder.path)
        } label: { ValueRow(title: "Папка", value: folderValue, opens: true) }
            .buttonStyle(.plain)
            .disabled(form.place == nil || form.isSending)
    }

    private var folderValue: String {
        switch form.place {
        case .inside(let folder): folder.path == form.home?.path ? "Новая в домашней" : "Новая в \(folder.name)"
        case .itself(let folder): form.shown(folder.path)
        case nil: ""
        }
    }

    /// Что произойдёт по кнопке или почему она не работает.
    @ViewBuilder private var note: some View {
        if let failure = form.failure {
            retry(failure.folderMessage)
        } else if let machine = form.machine, !machine.isOnline {
            retry("\(machine.name) не на связи")
        } else {
            switch form.outcome {
            case .nothing, .folder: EmptyView()
            case .wrongName(let problem): Text(problem)
            case .newFolder(let path): Text("Появится папка \(form.shown(path))")
            case .foundFolder(let path): Text("Папка \(form.shown(path)) уже есть, проект будет в ней")
            case .taken(let project): Text("В этой папке уже есть проект \(project.name)")
            }
        }
    }

    private func retry(_ text: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(text)
            Button("Повторить") { Task { await form.load() } }.fontWeight(.semibold).foregroundStyle(BBColor.text).disabled(form.isLoading)
        }
    }

    private var isTaken: Bool { if case .taken = form.outcome { true } else { false } }

    private var canSubmit: Bool {
        switch form.outcome {
        case .nothing, .wrongName: false
        default: !form.isSending
        }
    }

    private func submit() {
        Task { if let project = await form.submit() { done(project) } }
    }
}

/// Папки на машине. Внизу два решения: создать папку проекта здесь или взять открытую.
private struct FolderPicker: View {
    let form: NewProject
    let path: String
    let open: (String) -> Void
    let choose: (NewProject.Place) -> Void
    @State private var folder: RemoteFolder?
    @State private var failure: APIError?

    var body: some View {
        List {
            ForEach(folder?.folders ?? [], id: \.path) { item in
                Button { open(item.path) } label: {
                    HStack(spacing: 12) {
                        Icon("glyph-folder", size: 22).foregroundStyle(BBColor.secondary)
                        Text(item.name).font(.bb(.body)).foregroundStyle(BBColor.text).lineLimit(1)
                        Spacer(minLength: 8)
                        RowArrow()
                    }
                    .padding(.horizontal, 20)
                    .frame(minHeight: 46)
                    .contentShape(.rect)
                }
                .buttonStyle(RowButtonStyle())
            }
            .listRowInsets(EdgeInsets())
            .listRowSeparator(.hidden)
            .listRowBackground(Color.clear)
        }
        .listStyle(.plain)
        .environment(\.defaultMinListRowHeight, 0)
        .scrollContentBackground(.hidden)
        .background(BBColor.background)
        .overlay { if folder?.folders.isEmpty != false { state } }
        .safeAreaInset(edge: .bottom, spacing: 0) { if let folder { buttons(folder) } }
        .navigationTitle(form.title(of: path))
        .navigationSubtitle(form.machine?.name ?? "")
        .navigationBarTitleDisplayMode(.inline)
        .task { await load() }
    }

    @ViewBuilder private var state: some View {
        if let failure {
            VStack(spacing: 16) {
                Text(failure.folderMessage).font(.bb(.body)).foregroundStyle(BBColor.secondary)
                Button("Повторить") { Task { await load() } }.font(.bb(.body, .semibold)).foregroundStyle(BBColor.text)
            }
        } else if folder == nil {
            WorkingMark()
        } else {
            Text("Других папок внутри нет").font(.bb(.body)).foregroundStyle(BBColor.secondary)
        }
    }

    private func buttons(_ folder: RemoteFolder) -> some View {
        VStack(spacing: 4) {
            MainButton(title: "Создать папку здесь") { choose(.inside(folder)) }
            Button { choose(.itself(folder)) } label: {
                Text("Взять эту папку").font(.bb(.body, .medium)).foregroundStyle(BBColor.text).frame(maxWidth: .infinity, minHeight: 48).contentShape(.rect)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, 20)
        .padding(.top, 8)
        .background(BBColor.background)
    }

    private func load() async {
        failure = nil
        do { folder = try await form.folder(path) } catch {
            guard !(error is CancellationError) else { return }
            failure = error as? APIError ?? .invalidResponse
        }
    }
}
