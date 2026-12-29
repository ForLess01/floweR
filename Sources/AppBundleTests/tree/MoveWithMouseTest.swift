@testable import AppBundle
import AppKit
import Common
import Testing

private struct DragTestMonitor: MonitorInfo {
    let monitorAppKitNsScreenScreensId: Int
    let persistentId: String
    let name: String
    let rect: Rect
    let isMain: Bool
    var visibleRect: Rect { rect }
    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
}

@MainActor
@Suite(.serializedGlobally)
final class MoveWithMouseTest {
    private let left = DragTestMonitor(monitorAppKitNsScreenScreensId: 2, persistentId: "uuid:left", name: "Left", rect: Rect(topLeftX: -2560, topLeftY: -227, width: 2560, height: 1440), isMain: false)
    private let right = DragTestMonitor(monitorAppKitNsScreenScreensId: 1, persistentId: "uuid:right", name: "Right", rect: Rect(topLeftX: 0, topLeftY: 0, width: 1800, height: 1169), isMain: true)

    init() { setUpWorkspacesForTests() }

    isolated deinit {
        currentlyManipulatedWithMouseWindowId = nil
        testMonitorInfos = nil
        monitorTopology.reset()
    }

    /// Workspace 1 is on the left monitor and workspace 2 on the right one. Both have a tile
    private func connectTwoMonitors() -> (Workspace, Workspace) {
        testMonitorInfos = [left, right]
        gcMonitors([left, right])
        let (one, two) = (Workspace.get(byName: "1"), Workspace.get(byName: "2"))
        check(left.setVisibleWorkspace(one))
        check(right.setVisibleWorkspace(two))
        TestWindow.new(id: 10, parent: one.rootTilingContainer, rect: left.rect)
        TestWindow.new(id: 20, parent: two.rootTilingContainer, rect: right.rect)
        return (one, two)
    }

    /// The center is on the right monitor, but the left edge is still on the left one
    private let crossed = Rect(topLeftX: -400, topLeftY: 200, width: 900, height: 600)
    private let notCrossed = Rect(topLeftX: -500, topLeftY: 200, width: 900, height: 600)

    @Test func testDraggingFloatingWindowWithinWorkspaceKeepsChildOrder() async throws {
        let workspace = mainMonitorInfo.visibleWorkspace
        let container = workspace.floatingWindowsContainer
        let window = TestWindow.new(id: 1, parent: container, rect: mainMonitorInfo.visibleRect)
        let newerWindow = TestWindow.new(id: 2, parent: container)

        try await moveFloatingWindow(window)

        #expect(container.children == [window, newerWindow])
        #expect(container.mostRecentChild === newerWindow)
    }

    @Test func draggingAFloatingWindowToAnotherMonitorKeepsItFocused() async throws {
        let (one, two) = connectTwoMonitors()
        let window = TestWindow.new(id: 1, parent: one.floatingWindowsContainer, rect: crossed)
        _ = window.focusWindow()

        try await moveFloatingWindow(window)

        #expect(window.nodeWorkspace === two)
        assertEquals(globalFocus.windowOrNil, window)
        #expect(globalFocus.workspace === two)
        #expect(one.isVisible)
    }

    @Test func draggingATileToAnotherMonitorKeepsItFocused() {
        let (one, two) = connectTwoMonitors()
        let window = TestWindow.new(id: 1, parent: one.rootTilingContainer, rect: crossed)
        _ = window.focusWindow()

        moveTilingWindow(window, mouse: Point(x: 100, y: 210))

        #expect(window.nodeWorkspace === two)
        assertEquals(globalFocus.windowOrNil, window)
        #expect(globalFocus.workspace === two)
        #expect(one.isVisible)
    }

    @Test func layoutDoesntPullBackTheWindowThatIsBeingDragged() async throws {
        let (one, _) = connectTwoMonitors()
        // The hand is faster than floweR: the window crossed, but it still belongs to workspace 1
        let window = TestWindow.new(id: 1, parent: one.floatingWindowsContainer, rect: crossed)
        currentlyManipulatedWithMouseWindowId = window.windowId
        try await one.layoutWorkspace()
        assertEquals(try await window.getAxRect(.cancellable)?.topLeftX, crossed.topLeftX)

        // Nobody holds it, so it goes back to the monitor of its workspace
        currentlyManipulatedWithMouseWindowId = nil
        try await one.layoutWorkspace()
        #expect(try #require(try await window.getAxRect(.cancellable)).maxX <= left.rect.maxX)
    }

    @Test func droppingAWindowLeavesItWhereItIs() async throws {
        let (one, two) = connectTwoMonitors()
        let window = TestWindow.new(id: 1, parent: one.floatingWindowsContainer, rect: crossed)
        _ = window.focusWindow()
        currentlyManipulatedWithMouseWindowId = window.windowId

        assertEquals(try await finishMouseManipulation(), true)

        assertEquals(currentlyManipulatedWithMouseWindowId, nil)
        #expect(window.nodeWorkspace === two)
        assertEquals(globalFocus.windowOrNil, window)
        try await two.layoutWorkspace()
        assertEquals(try await window.getAxRect(.cancellable)?.topLeftX, crossed.topLeftX)
        assertEquals(try await finishMouseManipulation(), false)
    }

    @Test func droppingAWindowOnItsMonitorKeepsItsWorkspace() async throws {
        let (one, _) = connectTwoMonitors()
        let window = TestWindow.new(id: 1, parent: one.floatingWindowsContainer, rect: notCrossed)
        _ = window.focusWindow()
        currentlyManipulatedWithMouseWindowId = window.windowId
        assertEquals(try await finishMouseManipulation(), true)
        #expect(window.nodeWorkspace === one)
        assertEquals(globalFocus.windowOrNil, window)
    }

    @Test func moveMouseCommandDoesNothingDuringADrag() async {
        let (one, _) = connectTwoMonitors()
        let window = TestWindow.new(id: 1, parent: one.floatingWindowsContainer, rect: crossed)
        _ = window.focusWindow()
        currentlyManipulatedWithMouseWindowId = window.windowId
        for target in ["window-lazy-center", "monitor-lazy-center"] {
            let io = CmdIoImpl(stdin: .emptyStdin)
            assertEquals(await parseCommand("move-mouse \(target)").cmdOrDie.run(.defaultEnv, io).rawValue, 0)
            assertEquals(io.stderr, ["Can't move the mouse while it moves or resizes a window"])
            assertEquals(await parseCommand("move-mouse --fail-if-noop \(target)").cmdOrDie.run(.defaultEnv, .emptyStdin).exitCode.rawValue, 2)
        }
    }

    @Test func undoReturnsADraggedWindow() async throws {
        let (one, two) = connectTwoMonitors()
        let window = TestWindow.new(id: 1, parent: one.floatingWindowsContainer, rect: crossed)
        _ = window.focusWindow()
        currentlyManipulatedWithMouseWindowId = window.windowId
        _ = try await finishMouseManipulation()
        #expect(window.nodeWorkspace === two)
        assertEquals(workflow.undo(CmdIoImpl.emptyStdinIgnoringOut), .succ)
        #expect(window.nodeWorkspace === one)
    }
}
