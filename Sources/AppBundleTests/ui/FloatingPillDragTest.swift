@testable import AppBundle
import AppKit
import Common
import SwiftUI
import Testing

/// Sends mouse events to the real panel. It's on the screen but invisible, because SwiftUI ignores clicks in hidden windows.
@MainActor
@Suite(.serializedGlobally)
final class FloatingPillDragTest {
    private let panel = FloatingWindowsPanel.shared
    private let suite = "rspace-pill-drag-\(UUID().uuidString)"
    private let items = [1, 2].map { (id: UInt64) in
        FloatingWindowItem(windowId: OpaqueWindowId(id), app: AppBadge(bundleId: "com.test.\(id)", name: "Test"), title: "Window \(id)")
    }
    private let pointer = Pointer()
    private var mouse: CGPoint {
        get { pointer.location }
        set { pointer.location = newValue }
    }

    @MainActor private final class Pointer { var location: CGPoint = .zero }

    /// Resets the shared panel here and not in deinit, which may run when the next test has already started
    init() async throws {
        setUpWorkspacesForTests()
        try #require(!NSScreen.screens.isEmpty)
        panel.alphaValue = 0
        panel.settings = PillSettings(defaults: try #require(UserDefaults(suiteName: suite)))
        panel.mouseLocation = { [pointer] in pointer.location }
        try await hide()
        show()
    }

    deinit { UserDefaults.standard.removePersistentDomain(forName: suite) }

    @Test func clickOnAChipBringsItsWindow() {
        press()
        send(.leftMouseUp)
        assertEquals(panel.model.items.count, 1)
        #expect(panel.settings.draggedSpot == nil)
    }

    @Test func tinyMoveIsStillAClick() {
        let frame = panel.frame
        press()
        move(by: 2, 1)
        send(.leftMouseUp)
        assertEquals(panel.frame, frame)
        assertEquals(panel.model.items.count, 1)
    }

    @Test(arguments: FloatingIndicatorOrientation.allCases)
    func dragMovesThePillWithoutClickingAndItStaysThere(_ orientation: FloatingIndicatorOrientation) async throws {
        config.floatingWindowsIndicatorOrientation = orientation
        show()
        assertEquals(panel.frame.size, orientation.panelSize)
        let start = card
        press()
        move(by: -30, 60)
        move(by: -90, 140)
        assertClose(card, start.offsetBy(dx: -120, dy: 200))
        send(.leftMouseUp)
        assertClose(card, start.offsetBy(dx: -120, dy: 200))
        #expect(panel.settings.draggedSpot != nil)
        assertEquals(panel.model.items, items)

        // It comes back at the same place
        try await hide()
        show()
        assertClose(card, start.offsetBy(dx: -120, dy: 200))
    }

    @Test func refreshDoesNotTakeThePillFromTheMouse() {
        press()
        move(by: 0, 200)
        let frame = panel.frame
        panel.update(items: items, shortcutHint: "alt-f")
        panel.update(items: items, shortcutHint: "alt-f")
        assertEquals(panel.frame, frame)
        send(.leftMouseUp)
    }

    @Test func fixedPlaceCatchesThePill() {
        let home = card
        press()
        move(by: 0, 300)
        send(.leftMouseUp)
        #expect(panel.settings.draggedSpot != nil)

        press()
        move(by: 10, -280)
        // 20 away from the fixed place, but the magnet already has it closer
        #expect(hypot(card.minX - home.minX, card.minY - home.minY) < 10)
        send(.leftMouseUp)
        #expect(panel.settings.draggedSpot == nil)
        assertEquals(panel.model.spot, .bottom)
    }

    /// The pill is still moving to its fixed place when it gets grabbed, hidden or shown
    @Test func settlingPillCanBeInterrupted() async throws {
        let home = panel.frame
        for isGrabbed in [true, false] {
            press()
            move(by: 0, 300)
            move(by: 20, -270)
            send(.leftMouseUp)
            #expect(panel.settings.draggedSpot == nil)
            try await Task.sleep(for: .milliseconds(60))
            if isGrabbed {
                press()
                move(by: 0, 300)
                let frame = panel.frame
                try await Task.sleep(for: .milliseconds(400))
                assertEquals(panel.frame, frame)
                move(by: 0, -320)
                send(.leftMouseUp)
                try await Task.sleep(for: .milliseconds(400))
                assertEquals(panel.frame, home)
            } else {
                try await hide()
                show()
                assertEquals(panel.frame, home)
            }
        }
    }

    @Test func pillCannotLeaveTheScreen() throws {
        press()
        move(by: 100_000, 100_000)
        send(.leftMouseUp)
        assertEquals(panel.settings.draggedSpot, .topTrailing)
        #expect(NSScreen.screens.contains { $0.visibleFrame.contains(card) })
    }

    // MARK: Helpers

    private func hide() async throws {
        panel.update(items: [], shortcutHint: nil)
        while panel.isVisible { try await Task.sleep(for: .milliseconds(10)) }
    }

    private func show() {
        panel.update(items: items, shortcutHint: nil)
        panel.contentView?.layoutSubtreeIfNeeded()
    }

    /// Where the card is on the screen
    private var card: CGRect {
        let area = panel.frame.insetBy(dx: FloatingWindowsPillView.padding.width, dy: FloatingWindowsPillView.padding.height)
        let size = panel.model.cardSize
        return CGRect(origin: PillSpace(area: area, size: size).origin(panel.model.spot), size: size)
    }

    private func assertClose(_ a: CGRect, _ b: CGRect, sourceLocation: SourceLocation = #_sourceLocation) {
        #expect(abs(a.minX - b.minX) <= 1 && abs(a.minY - b.minY) <= 1 && a.size == b.size, "\(a) \(b)", sourceLocation: sourceLocation)
    }

    /// Presses the last chip, which is close to the bottom right corner of the card
    private func press() {
        mouse = CGPoint(x: card.maxX - 30, y: card.minY + 18)
        send(.leftMouseDown)
    }

    private func move(by dx: CGFloat, _ dy: CGFloat) {
        mouse = CGPoint(x: mouse.x + dx, y: mouse.y + dy)
        send(.leftMouseDragged)
    }

    private func send(_ type: NSEvent.EventType) {
        let event = NSEvent.mouseEvent(
            with: type, location: panel.convertPoint(fromScreen: mouse), modifierFlags: [], timestamp: ProcessInfo.processInfo.systemUptime,
            windowNumber: panel.windowNumber, context: nil, eventNumber: 0, clickCount: 1, pressure: type == .leftMouseUp ? 0 : 1,
        )
        panel.sendEvent(event.orDie())
    }
}
