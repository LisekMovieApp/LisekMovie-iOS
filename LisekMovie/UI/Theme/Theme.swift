import SwiftUI
import UIKit

/// Colours and sizes of the web panel (LisekMovie-Desktop docs/DESIGN_TOKENS.md).
enum Theme {
    static let base = Color(hex: 0x000000)
    static let surface = Color(hex: 0x1A1A1A)
    static let surfaceRaised = Color(hex: 0x171717)
    static let surfaceSunken = Color(hex: 0x0A0A0A)
    static let gold = Color(hex: 0xBDA24D)
    static let goldDim = Color(hex: 0x8A7638)
    static let textPrimary = Color(hex: 0xF5F5F5)
    static let textBody = Color(hex: 0xD4D4D4)
    static let textMuted = Color(hex: 0xA1A1A1)
    static let textSubtle = Color(hex: 0x737373)
    static let border = Color(hex: 0x404040)
    static let white10 = Color.white.opacity(0.10)
    static let error = Color(hex: 0xFF6467)
    static let warning = Color(hex: 0xFF8904)
    static let success = Color(hex: 0x00D492)

    static let radius: CGFloat = 8
    static let posterWidth: CGFloat = 118

    /// UIKit bars in the panel's colours.
    static func applyAppearance() {
        let bar = UINavigationBarAppearance()
        bar.configureWithOpaqueBackground()
        bar.backgroundColor = .black
        bar.shadowColor = .clear
        bar.titleTextAttributes = [.foregroundColor: UIColor(white: 0.96, alpha: 1)]
        bar.largeTitleTextAttributes = [.foregroundColor: UIColor(white: 0.96, alpha: 1)]
        UINavigationBar.appearance().standardAppearance = bar
        UINavigationBar.appearance().scrollEdgeAppearance = bar
        UINavigationBar.appearance().compactAppearance = bar

        let tab = UITabBarAppearance()
        tab.configureWithOpaqueBackground()
        tab.backgroundColor = UIColor(white: 0.04, alpha: 1)
        UITabBar.appearance().standardAppearance = tab
        UITabBar.appearance().scrollEdgeAppearance = tab
    }
}

extension Color {
    init(hex: UInt32) {
        self.init(
            .sRGB,
            red: Double((hex >> 16) & 0xFF) / 255,
            green: Double((hex >> 8) & 0xFF) / 255,
            blue: Double(hex & 0xFF) / 255,
            opacity: 1
        )
    }
}

/// The gold "Odtwórz" button of the web panel.
struct GoldButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.headline)
            .foregroundColor(.black)
            .padding(.horizontal, 18)
            .padding(.vertical, 11)
            .frame(maxWidth: .infinity)
            .background(Theme.gold.opacity(configuration.isPressed ? 0.75 : 1))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
    }
}

/// Grey secondary button.
struct SoftButtonStyle: ButtonStyle {
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .font(.subheadline.weight(.semibold))
            .foregroundColor(Theme.textPrimary)
            .padding(.horizontal, 14)
            .padding(.vertical, 11)
            .background(Color.white.opacity(configuration.isPressed ? 0.25 : 0.14))
            .clipShape(RoundedRectangle(cornerRadius: Theme.radius))
    }
}
