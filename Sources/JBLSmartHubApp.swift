import SwiftUI

@main
struct JBLSmartHubApp: App {
    @StateObject private var coordinator = SmartHubCoordinator()

    private var resolvedColorScheme: ColorScheme? {
        switch coordinator.settings.themePreference {
        case "dark": return .dark
        case "light": return .light
        default:
            let hour = Calendar.current.component(.hour, from: Date())
            return (hour >= 20 || hour < 6) ? .dark : nil
        }
    }

    var body: some Scene {
        WindowGroup {
            ContentView(coordinator: coordinator)
                .preferredColorScheme(resolvedColorScheme)
        }
    }
}
