import SwiftUI

@main
struct BBApp: App {
    @UIApplicationDelegateAdaptor private var delegate: AppDelegate
    @State private var model = AppModel()
    @Environment(\.scenePhase) private var scenePhase

    var body: some Scene {
        WindowGroup {
            RootView()
                .environment(model)
                .onChange(of: scenePhase, initial: true) { _, phase in
                    if phase == .active { SiriMenus.hide() }
                    model.scenePhaseChanged(phase)
                }
        }
    }
}

struct RootView: View {
    @Environment(AppModel.self) private var model

    var body: some View {
        Group {
            switch model.sessions.state {
            case .signedOut: LoginView()
            case .revoked(let server): RevokedView(server: server)
            case .signedIn: MainView()
            }
        }
        .lineSpacing(BBLeading.label)
        .tint(SoloColor.foreground)
        .onChange(of: model.sessions.state) { model.accessChanged() }
        // Приложение могли открыть раньше, чем выяснилось, что ответ из уведомления не ушёл.
        .onChange(of: model.push.unsent) { model.takeUnsentReplies() }
    }
}
