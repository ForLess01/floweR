import AppKit
import SwiftUI

/// Where notices appear on the focused monitor
enum NoticePosition: String, CaseIterable, Sendable {
    case topLeft = "top-left"
    case topCenter = "top-center"
    case topRight = "top-right"
    case centerLeft = "center-left"
    case center
    case centerRight = "center-right"
    case bottomLeft = "bottom-left"
    case bottomCenter = "bottom-center"
    case bottomRight = "bottom-right"

    var title: String { rawValue.replacing("-", with: " ").capitalized(with: nil) }

    /// -1 is the left edge, 0 the middle and 1 the right edge
    var horizontal: CGFloat {
        switch self {
            case .topLeft, .centerLeft, .bottomLeft: -1
            case .topCenter, .center, .bottomCenter: 0
            case .topRight, .centerRight, .bottomRight: 1
        }
    }

    /// -1 is the top edge, 0 the middle and 1 the bottom edge
    var vertical: CGFloat {
        switch self {
            case .topLeft, .topCenter, .topRight: -1
            case .centerLeft, .center, .centerRight: 0
            case .bottomLeft, .bottomCenter, .bottomRight: 1
        }
    }

    /// Same place as an anchor, so the notice grows out of its own edge or corner
    var anchor: UnitPoint { UnitPoint(x: (horizontal + 1) / 2, y: (vertical + 1) / 2) }

    var alignment: Alignment {
        Alignment(
            horizontal: horizontal < 0 ? .leading : horizontal > 0 ? .trailing : .center,
            vertical: vertical < 0 ? .top : vertical > 0 ? .bottom : .center,
        )
    }

    /// Notices come in from the closest edge: vertically, or sideways when they are halfway up
    var enterOffset: CGSize {
        vertical == 0 ? CGSize(width: horizontal * 10, height: 0) : CGSize(width: 0, height: vertical * 10)
    }

    /// `area` is in AppKit coordinates, where y grows upwards
    func frame(_ size: CGSize, in area: CGRect, margin: CGFloat) -> CGRect {
        CGRect(
            x: area.midX - size.width / 2 + horizontal * ((area.width - size.width) / 2 - margin),
            y: area.midY - size.height / 2 - vertical * ((area.height - size.height) / 2 - margin),
            width: size.width,
            height: size.height,
        )
    }
}
