import SwiftUI

enum Appearance: String, CaseIterable, Identifiable {
    case system, light, dark, black, artwork

    static let storageKey = "appearance.v1"
    var id: Self { self }

    var title: String {
        switch self {
        case .system: "跟随系统"
        case .light: "浅色"
        case .dark: "深色"
        case .black: "纯黑"
        case .artwork: "封面自适应"
        }
    }

    var colorScheme: ColorScheme? {
        switch self {
        case .system, .artwork: nil
        case .light: .light
        case .dark, .black: .dark
        }
    }
}
