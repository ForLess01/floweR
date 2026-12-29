@testable import AppBundle
import AppKit
import Common
import SwiftUI
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FloatingPillPlacementTest {
    private let screen = CGRect(x: 100, y: 50, width: 1000, height: 600)

    init() { setUpWorkspacesForTests() }

    @Test func orientationOptionParses() {
        assertEquals(parseConfig("").config.floatingWindowsIndicatorOrientation, .horizontal)
        for orientation in FloatingIndicatorOrientation.allCases {
            let parsed = parseConfig("floating-windows-indicator-orientation = '\(orientation.rawValue)'")
            assertEquals(parsed.errors, [])
            assertEquals(parsed.config.floatingWindowsIndicatorOrientation, orientation)
            assertEquals(PopupSettings(parsed.config).floatingWindowsIndicatorOrientation, orientation)
        }
        let wrong = parseConfig("floating-windows-indicator-orientation = 'diagonal'")
        assertEquals(wrong.errors.count, 1)
        assertEquals(wrong.config.floatingWindowsIndicatorOrientation, .horizontal)
    }

    /// The fixed place must stay exactly where it was before the pill could be dragged
    @Test func fixedPlaceMatchesTheNoticePositions() {
        let size = CGSize(width: 640, height: 84)
        for position in NoticePosition.allCases {
            assertEquals(
                PillSpace(area: screen.insetBy(dx: 6, dy: 6), size: size).origin(position.anchor),
                position.frame(size, in: screen, margin: 6).origin,
            )
        }
    }

    @Test func spotSurvivesOtherSizesAndScreensWithoutLeavingThem() {
        let spot = PillSpace(area: screen, size: CGSize(width: 200, height: 40)).spot(CGPoint(x: 900, y: 610))
        assertEquals(spot, .topTrailing)
        // A wider pill grows away from the edge
        assertEquals(PillSpace(area: screen, size: CGSize(width: 500, height: 40)).origin(spot), CGPoint(x: 600, y: 610))
        // The same corner on another screen
        let other = CGRect(x: -2000, y: 0, width: 2000, height: 1000)
        assertEquals(PillSpace(area: other, size: CGSize(width: 200, height: 40)).origin(spot), CGPoint(x: -200, y: 960))
    }

    @Test func spotIsClampedToTheScreen() {
        let space = PillSpace(area: screen, size: CGSize(width: 200, height: 40))
        assertEquals(space.spot(CGPoint(x: -500, y: 5000)), .topLeading)
        assertEquals(space.spot(CGPoint(x: 5000, y: -500)), .bottomTrailing)
        // No free space to share
        assertEquals(PillSpace(area: screen, size: screen.size).spot(screen.origin), .center)
    }

    @Test func magnetPullsHarderTheCloserThePillGets() {
        let home = CGPoint(x: 500, y: 100)
        assertEquals(PillMagnet.pull(home, to: home).origin, home)
        assertEquals(PillMagnet.pull(home, to: home).isCaught, true)

        let half = PillMagnet.pull(CGPoint(x: 500, y: 100 + PillMagnet.radius / 2), to: home)
        assertEquals(half.isCaught, true)
        assertEquals(half.origin, CGPoint(x: 500, y: 100 + PillMagnet.radius / 8))

        // At the border there is no pull, so that the pill doesn't jump when it gets in or out
        let border = CGPoint(x: 500 + PillMagnet.radius, y: 100)
        assertEquals(PillMagnet.pull(border, to: home).origin, border)
        assertEquals(PillMagnet.pull(border, to: home).isCaught, false)
    }

    @Test func horizontalPillIsOnlyAttractedByItsFixedPlace() {
        let space = PillSpace(area: screen, size: CGSize(width: 200, height: 40))
        let magnets = PillMagnets(orientation: .horizontal, noticePosition: .topCenter)
        assertEquals(magnets.home, .bottom)
        assertEquals(PillMagnets(orientation: .horizontal, noticePosition: .bottomCenter).home, .bottomTrailing)

        let nearHome = magnets.attract(CGPoint(x: 510, y: 60), in: space)
        assertEquals(nearHome.spot, .bottom)
        assertEquals(nearHome.snap, .place(.bottom))
        let nearEdge = magnets.attract(CGPoint(x: 110, y: 400), in: space)
        assertEquals(nearEdge.snap, nil)
        assertEquals(nearEdge.origin, CGPoint(x: 110, y: 400))
    }

    @Test func verticalPillSticksToTheSidesAndToTheBottom() {
        let space = PillSpace(area: screen, size: CGSize(width: 40, height: 100))
        let magnets = PillMagnets(orientation: .vertical, noticePosition: .topCenter)
        assertEquals(magnets.home, .trailing)
        // Notices are already there
        assertEquals(PillMagnets(orientation: .vertical, noticePosition: .centerRight).home, .leading)

        for place in [UnitPoint.leading, .trailing, .bottom] {
            let origin = space.origin(place)
            let near = magnets.attract(CGPoint(x: origin.x + (place.x > 0.5 ? -10 : 10), y: origin.y + 15), in: space)
            assertEquals(near.spot, place)
            assertEquals(near.snap, .place(place))
        }

        // Any height is fine at the sides
        let side = magnets.attract(CGPoint(x: 1050, y: 500), in: space)
        assertEquals(side.snap, .edge)
        assertEquals(side.spot.x, 1)
        assertEquals(side.origin.y, 500)
        #expect(side.origin.x > 1050 && side.origin.x < 1060)

        let free = magnets.attract(CGPoint(x: 400, y: 400), in: space)
        assertEquals(free.snap, nil)
        assertEquals(free.origin, CGPoint(x: 400, y: 400))
    }

    @Test func settlingOvershootsAndEndsInPlace() {
        #expect(abs(PillMagnet.settle(0)) < 0.0001)
        assertEquals(PillMagnet.settle(1), 1)
        let highest = stride(from: 0, through: 1, by: 0.01).map(PillMagnet.settle).max() ?? 0
        #expect(highest > 1.05 && highest < 1.15)
    }

    @Test func draggedSpotIsRemembered() throws {
        let suite = "flower-pill-\(UUID().uuidString)"
        let defaults = try #require(UserDefaults(suiteName: suite))
        defer { defaults.removePersistentDomain(forName: suite) }
        let settings = PillSettings(defaults: defaults)
        #expect(settings[.horizontal] == nil)
        settings[.horizontal] = UnitPoint(x: 0.25, y: 0.75)
        assertEquals(PillSettings(defaults: defaults)[.horizontal], UnitPoint(x: 0.25, y: 0.75))
        // A good place for one layout is a bad one for the other
        #expect(settings[.vertical] == nil)
        settings[.vertical] = .leading
        settings[.horizontal] = nil
        #expect(PillSettings(defaults: defaults)[.horizontal] == nil)
        assertEquals(PillSettings(defaults: defaults)[.vertical], .leading)
        // Broken or out of range values fall back to the fixed place
        for broken in [[0.5], [0.5, 7], [Double.nan, 0]] {
            defaults.set(broken, forKey: "floatingWindowsIndicatorSpot")
            #expect(PillSettings(defaults: defaults)[.horizontal] == nil)
        }
    }
}
