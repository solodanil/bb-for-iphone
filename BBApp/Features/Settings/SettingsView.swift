import SwiftUI

struct SettingsView: View {
    @Environment(AppModel.self) private var model
    @Environment(\.dismiss) private var dismiss
    @AppStorage(HomeStyle.key) private var home = HomeStyle.new
    @State private var isConfirming = false

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    group("Сервер") {
                        row(server) {
                            Text(model.listError == nil ? "Подключён" : "Не на связи").foregroundStyle(BBColor.secondary)
                        }
                    }
                    group("Вид") {
                        Menu {
                            Picker("Главный экран", selection: $home) { ForEach(HomeStyle.allCases, id: \.self) { Text($0.title).tag($0) } }
                        } label: {
                            row("Главный экран") {
                                Text(home.title).foregroundStyle(BBColor.secondary)
                                Icon("ui-down", size: 16).foregroundStyle(BBColor.tertiary)
                            }
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("Главный экран, \(home.title)")
                    }
                    group("Уведомления") {
                        if model.push.isEnabled, model.push.access == .denied {
                            Button(action: openSystemSettings) {
                                row("О тредах") { Text("Включить в iOS").foregroundStyle(BBColor.secondary) }
                            }
                            .buttonStyle(.plain)
                        } else {
                            row("О тредах") {
                                Toggle("О тредах", isOn: Binding { model.push.isEnabled } set: { model.push.setEnabled($0) }).labelsHidden()
                                    // Общий цвет в тёмной теме белый, как и кружок.
                                    .tint(Color(uiColor: .systemGreen))
                            }
                        }
                    }
                    group("Телефон") {
                        row("Версия") { Text(version).foregroundStyle(BBColor.secondary) }
                        BBColor.line.frame(height: 1).padding(.horizontal, 18)
                        Button { isConfirming = true } label: { row("Отключить телефон", color: BBColor.failed) { EmptyView() } }
                            .buttonStyle(.plain)
                    }
                }
                .padding(20)
            }
            .font(.bb(.body))
            .background(BBColor.background)
            .navigationTitle("Настройки")
            .navigationBarTitleDisplayMode(.inline)
            .confirmationDialog("Отключить телефон от bb?", isPresented: $isConfirming, titleVisibility: .visible) {
                Button("Отключить", role: .destructive) {
                    dismiss()
                    model.signOut()
                }
            } message: { Text("Сохранённые треды сотрутся с телефона, для входа понадобится новый код.") }
        }
    }

    private func openSystemSettings() {
        if let url = URL(string: UIApplication.openNotificationSettingsURLString) { UIApplication.shared.open(url) }
    }

    private var server: String {
        if case .signedIn(let device) = model.sessions.state { device.server.host() ?? "bb" } else { "bb" }
    }

    private var version: String {
        let info = Bundle.main.infoDictionary
        return "\(info?["CFBundleShortVersionString"] as? String ?? "") (\(info?["CFBundleVersion"] as? String ?? ""))"
    }

    private func group(_ title: String, @ViewBuilder _ rows: () -> some View) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(.bb(.subheadline)).foregroundStyle(BBColor.secondary)
            VStack(spacing: 0, content: rows).background(BBColor.block, in: .rect(cornerRadius: 24, style: .continuous))
        }
    }

    private func row(_ title: String, color: Color = BBColor.text, @ViewBuilder _ value: () -> some View) -> some View {
        HStack(spacing: 8) {
            Text(title).foregroundStyle(color).lineLimit(1)
            Spacer(minLength: 8)
            value()
        }
        .padding(.horizontal, 18)
        .frame(minHeight: 50)
        .contentShape(.rect)
    }
}
