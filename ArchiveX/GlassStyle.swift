import SwiftUI

struct AdaptiveGlass: ViewModifier {
    @EnvironmentObject private var preferences: AppPreferences

    func body(content: Content) -> some View {
        if preferences.glassEnabled {
            if #available(iOS 26.0, *) {
                content.glassEffect(.regular, in: .rect(cornerRadius: 22))
            } else {
                content.background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 22))
            }
        } else {
            content.background(Color(uiColor: .secondarySystemBackground), in: RoundedRectangle(cornerRadius: 22))
        }
    }
}

extension View {
    func archiveGlass() -> some View { modifier(AdaptiveGlass()) }
}
