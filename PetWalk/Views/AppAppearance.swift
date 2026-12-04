import SwiftUI
import UIKit

enum AppAppearance: String, CaseIterable, Identifiable {
    static let storageKey = "appAppearance"

    case system
    case light
    case dark

    var id: Self { self }

    var title: LocalizedStringKey {
        switch self {
        case .system: "跟隨系統"
        case .light: "淺色"
        case .dark: "深色"
        }
    }

    var interfaceStyle: UIUserInterfaceStyle {
        switch self {
        case .system: .unspecified
        case .light: .light
        case .dark: .dark
        }
    }
}

struct AppWindowAppearance: UIViewRepresentable {
    let appearance: AppAppearance

    func makeUIView(context: Context) -> AppearanceView {
        let view = AppearanceView()
        view.style = appearance.interfaceStyle
        return view
    }

    func updateUIView(_ view: AppearanceView, context: Context) {
        view.style = appearance.interfaceStyle
    }

    final class AppearanceView: UIView {
        var style: UIUserInterfaceStyle = .unspecified {
            didSet { applyStyle() }
        }

        override func didMoveToWindow() {
            super.didMoveToWindow()
            applyStyle()
        }

        private func applyStyle() {
            guard let window, window.overrideUserInterfaceStyle != style else { return }
            window.overrideUserInterfaceStyle = style
        }
    }
}

struct AppPalette {
    let canvas: Color
    let surface: Color
    let text: Color
    let secondaryText: Color
    let accent: Color
    let onAccent: Color
    let progressTrack: Color
    let border: Color
    let error: Color
    let errorSurface: Color

    static func forScheme(_ scheme: ColorScheme) -> Self {
        scheme == .dark ? dark : light
    }

    private static let light = Self(
        canvas: color(0xE9EFE0),
        surface: color(0xF7F8EF),
        text: color(0x25372B),
        secondaryText: color(0x415744),
        accent: color(0x3C6348),
        onAccent: color(0xF4F7EC),
        progressTrack: color(0xC6D3BB),
        border: color(0x658167),
        error: color(0x8D3D35),
        errorSurface: color(0xF3E4DD)
    )

    private static let dark = Self(
        canvas: color(0x131E19),
        surface: color(0x213129),
        text: color(0xE9F1E2),
        secondaryText: color(0xB1C5B3),
        accent: color(0xA1CCAA),
        onAccent: color(0x19291F),
        progressTrack: color(0x43594A),
        border: color(0x86A28A),
        error: color(0xF5B6A8),
        errorSurface: color(0x432E29)
    )

    private static func color(_ hex: UInt32) -> Color {
        Color(
            .sRGB,
            red: Double((hex >> 16) & 255) / 255,
            green: Double((hex >> 8) & 255) / 255,
            blue: Double(hex & 255) / 255
        )
    }
}
