import SwiftUI
import UserNotifications

private enum AppLaunchContext {
    static var isUnitTestHost: Bool {
        #if DEBUG
        // Hosted unit tests instantiate their own dependencies. Starting the
        // application container here would contact the configured live backend.
        return NSClassFromString("XCTestCase") != nil
        #else
        return false
        #endif
    }
}

@main
struct MobileMessengerIOSApp: App {
    @UIApplicationDelegateAdaptor(AppDelegate.self) var appDelegate

    init() {
        configureAppearance()
        if !AppLaunchContext.isUnitTestHost {
            Task { @MainActor in
                PushNotificationManager.shared.installNotificationDelegate()
            }
        }
    }

    var body: some Scene {
        WindowGroup {
            if AppLaunchContext.isUnitTestHost {
                EmptyView()
            } else {
                ContentView()
            }
        }
    }

    private func configureAppearance() {
        UIView.appearance().tintColor = AppTheme.primaryUIColor

        let navigationAppearance = UINavigationBarAppearance()
        navigationAppearance.configureWithOpaqueBackground()
        navigationAppearance.backgroundColor = AppTheme.backgroundUIColor
        navigationAppearance.shadowColor = AppTheme.borderUIColor
        navigationAppearance.largeTitleTextAttributes = [.foregroundColor: AppTheme.textUIColor]
        navigationAppearance.titleTextAttributes = [.foregroundColor: AppTheme.textUIColor]

        let navigationScrollEdgeAppearance = UINavigationBarAppearance()
        navigationScrollEdgeAppearance.configureWithOpaqueBackground()
        navigationScrollEdgeAppearance.backgroundColor = AppTheme.backgroundUIColor
        navigationScrollEdgeAppearance.shadowColor = .clear
        navigationScrollEdgeAppearance.largeTitleTextAttributes = [.foregroundColor: AppTheme.textUIColor]
        navigationScrollEdgeAppearance.titleTextAttributes = [.foregroundColor: AppTheme.textUIColor]

        UINavigationBar.appearance().standardAppearance = navigationAppearance
        UINavigationBar.appearance().compactAppearance = navigationAppearance
        UINavigationBar.appearance().scrollEdgeAppearance = navigationScrollEdgeAppearance
        UINavigationBar.appearance().tintColor = AppTheme.primaryUIColor

        let tabBarAppearance = UITabBarAppearance()
        tabBarAppearance.configureWithOpaqueBackground()
        tabBarAppearance.backgroundColor = AppTheme.sidebarUIColor
        tabBarAppearance.shadowColor = AppTheme.borderUIColor

        for layout in [tabBarAppearance.stackedLayoutAppearance,
                       tabBarAppearance.inlineLayoutAppearance,
                       tabBarAppearance.compactInlineLayoutAppearance] {
            layout.selected.iconColor = AppTheme.primaryUIColor
            layout.selected.titleTextAttributes = [
                .foregroundColor: AppTheme.primaryUIColor,
                .font: UIFont.systemFont(ofSize: 11, weight: .semibold)
            ]
            layout.normal.iconColor = AppTheme.mutedUIColor
            layout.normal.titleTextAttributes = [.foregroundColor: AppTheme.mutedUIColor]
        }

        UITabBar.appearance().standardAppearance = tabBarAppearance
        UITabBar.appearance().scrollEdgeAppearance = tabBarAppearance
        UITabBar.appearance().tintColor = AppTheme.primaryUIColor
    }
}

final class AppDelegate: NSObject, UIApplicationDelegate {
    func application(
        _ application: UIApplication,
        didFinishLaunchingWithOptions launchOptions: [UIApplication.LaunchOptionsKey: Any]? = nil
    ) -> Bool {
        if !AppLaunchContext.isUnitTestHost {
            Task { @MainActor in
                PushNotificationManager.shared.installNotificationDelegate()
            }
        }
        return true
    }

    func application(_ application: UIApplication, didRegisterForRemoteNotificationsWithDeviceToken deviceToken: Data) {
        Task { @MainActor in
            PushNotificationManager.shared.didRegister(deviceToken: deviceToken)
        }
    }

    func application(_ application: UIApplication, didFailToRegisterForRemoteNotificationsWithError error: Error) {
        Task { @MainActor in
            PushNotificationManager.shared.didFailToRegister(error: error)
        }
    }

    func application(_ application: UIApplication, didReceiveRemoteNotification userInfo: [AnyHashable : Any], fetchCompletionHandler completionHandler: @escaping (UIBackgroundFetchResult) -> Void) {
        _ = application
        PushNotificationManager.shared.handleRemoteNotification(userInfo: userInfo) {
            completionHandler(.noData)
        }
    }
}
