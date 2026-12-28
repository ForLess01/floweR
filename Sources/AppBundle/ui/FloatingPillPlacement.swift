import AppKit
import SwiftUI

/// A pill with titles for the top or bottom of the screen, or a slim bar of app icons for its sides
enum FloatingIndicatorOrientation: String, CaseIterable, Sendable {
    case horizontal
    case vertical

    var title: String { rawValue.capitalized(with: nil) }

    /// Around the pill, inside of the panel
    static let shadowRoom = CGSize(width: 18, height: 16)

    /// Room for the biggest pill and its shadow. Clicks go through the part that the pill doesn't use.
    var panelSize: CGSize {
        switch self {
            case .horizontal: CGSize(width: 640, height: 84)
            // The bar opens to one side to show the titles, so there's room for them on both
            case .vertical: CGSize(width: 440, height: 230)
        }
    }

    /// From the edge of the screen to the panel, which has room for the shadow around the pill
    var panelMargin: CGSize {
        switch self {
            case .horizontal: CGSize(width: 6, height: 6)
            // The bar itself is close to the edge, so the room for the shadow sticks out of the screen
            case .vertical: CGSize(width: 6 - Self.shadowRoom.width, height: 6 - Self.shadowRoom.height)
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

/// The places that attract the dragged pill
struct PillMagnets {
    enum Snap: Equatable {
        case place(UnitPoint)
        case edge
    }

    /// The fixed place
    let home: UnitPoint
    private let places: [UnitPoint]
    private let hasStickySides: Bool

    init(orientation: FloatingIndicatorOrientation, noticePosition: NoticePosition) {
        switch orientation {
            case .horizontal:
                home = floatingIndicatorPosition(noticePosition: noticePosition).anchor
                places = [home]
                hasStickySides = false
            case .vertical:
                home = noticePosition == .centerRight ? .leading : .trailing
                places = [.leading, .trailing, .bottom]
                hasStickySides = true
        }
    }

    /// Where the pill goes when the mouse wants it at `wanted`, and the spot it takes when you drop it there
    func attract(_ wanted: CGPoint, in space: PillSpace) -> (origin: CGPoint, spot: UnitPoint, snap: Snap?) {
        var spot = space.spot(wanted)
        var origin = space.origin(spot)
        var snap: Snap?
        if hasStickySides {
            let side = UnitPoint(x: spot.x < 0.5 ? 0 : 1, y: spot.y)
            let pull = PillMagnet.pull(origin, to: space.origin(side))
            if pull.isCaught { (origin, spot, snap) = (pull.origin, side, .edge) }
        }
        for place in places {
            let pull = PillMagnet.pull(origin, to: space.origin(place))
            if pull.isCaught { return (pull.origin, place, .place(place)) }
        }
        return (origin, spot, snap)
    }
}

/// Pulls the pill to a place when it gets close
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

/// Where the user left the pill, for each orientation. nil means its fixed place.
/// Stored in the preferences of the app, not in the config
struct PillSettings {
    var defaults: UserDefaults = .standard

    subscript(orientation: FloatingIndicatorOrientation) -> UnitPoint? {
        get {
            guard let raw = defaults.array(forKey: key(orientation)) as? [Double], raw.count == 2,
                  raw.allSatisfy({ (0 ... 1).contains($0) }) else { return nil }
            return UnitPoint(x: raw[0], y: raw[1])
        }
        nonmutating set {
            if let newValue {
                defaults.set([Double(newValue.x), Double(newValue.y)], forKey: key(orientation))
            } else {
                defaults.removeObject(forKey: key(orientation))
            }
        }
    }

    private func key(_ orientation: FloatingIndicatorOrientation) -> String {
        switch orientation {
            case .horizontal: "floatingWindowsIndicatorSpot"
            case .vertical: "floatingWindowsIndicatorVerticalSpot"
        }
    }
}
