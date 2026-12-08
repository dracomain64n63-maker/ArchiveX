import SwiftUI

@main
struct ArchiveXApp: App {
    @StateObject private var preferences = AppPreferences()
    @StateObject private var library = FileLibrary()

    var body: some Scene {
        WindowGroup {
            MainTabView()
                .environmentObject(preferences)
                .environmentObject(library)
                .preferredColorScheme(preferences.colorScheme)
                .tint(preferences.accentColor)
        }
    }
}
