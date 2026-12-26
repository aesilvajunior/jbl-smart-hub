import SwiftUI

@main
struct JBLSmartHubApp: App {
    @StateObject private var coordinator = SmartHubCoordinator()

    var body: some Scene {
        WindowGroup {
            ContentView(coordinator: coordinator)
                .preferredColorScheme(.light)
        }
    }
}
