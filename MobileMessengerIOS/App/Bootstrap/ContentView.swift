import SwiftUI

struct ContentView: View {
    @Environment(\.scenePhase) private var scenePhase
    @StateObject private var container: AppContainer
    @StateObject private var sessionStore: SessionStore

    init() {
        let container = AppContainer.shared
        _container = StateObject(wrappedValue: container)
        _sessionStore = StateObject(wrappedValue: container.sessionStore)
    }

    var body: some View {
        Group {
            if sessionStore.isLogoutPending {
                ScrollView {
                    VStack(alignment: .leading, spacing: 16) {
                        Image(systemName: "rectangle.portrait.and.arrow.right")
                            .font(.title.weight(.semibold))
                            .foregroundStyle(AppTheme.warningInk)
                            .accessibilityHidden(true)
                        Text("Выход не завершён")
                            .font(.title2.weight(.bold))
                            .accessibilityAddTraits(.isHeader)
                        Text(container.logoutError ?? "Завершаем выход из приложения. Переписка заблокирована.")
                            .font(.body)
                            .foregroundStyle(AppTheme.muted)
                        Button(container.isLoggingOut ? "Проверяем…" : "Повторить выход") {
                            Task { await container.logout() }
                        }
                        .buttonStyle(LiquidGlassProminentButtonStyle())
                        .disabled(container.isLoggingOut)
                    }
                    .padding(24)
                    .frame(maxWidth: 420, alignment: .leading)
                    .liquidGlassCard(cornerRadius: 16)
                    .padding(20)
                    .frame(maxWidth: .infinity)
                }
            } else {
            switch sessionStore.state {
            case .authenticated:
                MainTabView(container: container)
            case .unauthenticated:
                AuthView(container: container) {
                    // SessionStore обновит состояние самостоятельно после успешной авторизации
                }
            }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(AppTheme.background.ignoresSafeArea())
        .foregroundStyle(AppTheme.text)
        .id(container.configurationRevision)
        .environmentObject(sessionStore)
        .environmentObject(container)
        .preferredColorScheme(container.appearanceMode.colorScheme)
        .tint(AppTheme.primary)
        .task {
            container.handleScenePhase(scenePhase)
        }
        .onChange(of: scenePhase) { _, newValue in
            container.handleScenePhase(newValue)
        }
    }
}
