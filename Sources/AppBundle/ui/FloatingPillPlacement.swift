import AppKit
import SwiftUI

/// Whether the pill lists the hidden floating windows side by side or one below the other
enum FloatingIndicatorOrientation: String, CaseIterable, Sendable {
    case horizontal
    case vertical

    var title: String { rawValue.capitalized(with: nil) }

    /// Room for the biggest pill and its shadow. Clicks go through the part that the pill doesn't use.
    var panelSize: CGSize {
        switch self {
            case .horizontal: CGSize(width: 640, height: 84)
            case .vertical: CGSize(width: 260, height: 200)
        }
    }
}

/// The free space around something of `size` that must stay inside of `area`, which is in AppKit coordinates.
///
/// A spot is a share of that space: (0, 0) is the top left corner and (1, 1) the bottom right one.
/// It means the same place on every screen, and things grow away from the closest edge, so they never leave the area.
struct PillSpace: Equatable {
    let area: CGRect
    let size: CGSize

    func origin(_ spot: UnitPoint) -> CGPoint {
        CGPoint(
            x: area.minX + spot.x * (area.width - size.width),
            y: area.minY + (1 - spot.y) * (area.height - size.height),
        )
    }

    /// The closest spot inside of the area
    func spot(_ origin: CGPoint) -> UnitPoint {
        func share(_ distance: CGFloat, of free: CGFloat) -> CGFloat { free > 0 ? min(max(distance / free, 0), 1) : 0.5 }
        return UnitPoint(
            x: share(origin.x - area.minX, of: area.width - size.width),
            y: 1 - share(origin.y - area.minY, of: area.height - size.height),
        )
    }
}

/// Pulls the dragged pill to its fixed place when it gets close
enum PillMagnet {
    /// Slightly more than the height of the pill, so that you can still place it right next to its fixed place
    static let radius: CGFloat = 48

    /// The pull grows with closeness and starts from zero, so the pill never jumps when it gets in or out of reach
    static func pull(_ origin: CGPoint, to home: CGPoint) -> (origin: CGPoint, isCaught: Bool) {
        let (dx, dy) = (origin.x - home.x, origin.y - home.y)
        let share = hypot(dx, dy) / radius
        if share >= 1 { return (origin, false) }
        return (CGPoint(x: home.x + dx * share * share, y: home.y + dy * share * share), true)
    }

    /// How much of the way is done at `progress` of the time. Goes slightly too far and comes back, like something that a magnet catches.
    static func settle(_ progress: Double) -> Double {
        let (overshoot, rest) = (1.7, progress - 1)
        return 1 + (overshoot + 1) * rest * rest * rest + overshoot * rest * rest
    }
}

/// Stored in the preferences of the app, not in the config
struct PillSettings {
    static let draggedSpotKey = "floatingWindowsIndicatorSpot"
    var defaults: UserDefaults = .standard

    /// Where the user left the pill. nil means its fixed place
    var draggedSpot: UnitPoint? {
        get {
            guard let raw = defaults.array(forKey: Self.draggedSpotKey) as? [Double], raw.count == 2,
                  raw.allSatisfy({ (0 ... 1).contains($0) }) else { return nil }
            return UnitPoint(x: raw[0], y: raw[1])
        }
        set {
            if let newValue {
                defaults.set([Double(newValue.x), Double(newValue.y)], forKey: Self.draggedSpotKey)
            } else {
                defaults.removeObject(forKey: Self.draggedSpotKey)
            }
        }
    }
}
