import Foundation

/// Stored in the preferences of the app, not in the config
struct MenuBarSettings {
    var displayStyle: MenuBarStyle {
        get {
            switch UserDefaults.standard.string(forKey: MenuBarSettingsItems.displayStyle.rawValue) {
                case let value?: MenuBarStyle(rawValue: value) ?? .monospacedText
                case nil: .monospacedText
            }
        }
        set {
            UserDefaults.standard.setValue(newValue.rawValue, forKey: MenuBarSettingsItems.displayStyle.rawValue)
            UserDefaults.standard.synchronize()
        }
    }
}

enum MenuBarStyle: String, CaseIterable, Identifiable, Equatable, Hashable {
    case monospacedText
    case systemText
    case squares
    case appIcons
    case i3
    case i3Ordered
    var id: String { rawValue }
    var title: String {
        switch self {
            case .monospacedText: "Monospaced text"
            case .systemText: "System text"
            case .squares: "Squares"
            case .appIcons: "Squares with app icons"
            case .i3: "i3, grouped"
            case .i3Ordered: "i3, ordered"
        }
    }
}

enum MenuBarSettingsItems: String {
    case displayStyle
}
