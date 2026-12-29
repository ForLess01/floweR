@testable import AppBundle
import Common
import Foundation
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WindowSessionTest {
    init() { setUpWorkspacesForTests() }

    @Test func restoresArrangementOfWindowsThatStayedOpen() async {
        let (a, b) = (Workspace.get(byName: "a"), Workspace.get(byName: "b"))
        var windows: [TestWindow] = []
        a.rootTilingContainer.apply {
            windows.append(TestWindow.new(id: 1, parent: $0))
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                windows.append(TestWindow.new(id: 2, parent: $0))
                windows.append(TestWindow.new(id: 3, parent: $0))
            }
        }
        windows.append(TestWindow.new(id: 4, parent: b.rootTilingContainer))
        let session = await savedSession()

        simulateRestart(windows, into: a)
        let restarted = WindowSession(testStore: session.testStore)
        assertEquals(await restarted.restore(), true)

        assertEquals(a.layoutDescription, .workspace([.h_tiles([.window(1), .v_tiles([.window(2), .window(3)])])]))
        assertEquals(b.layoutDescription, .workspace([.h_tiles([.window(4)])]))
    }

    @Test func skipsClosedWindowsAndKeepsNewOnes() async {
        let (a, b) = (Workspace.get(byName: "a"), Workspace.get(byName: "b"))
        let window1 = TestWindow.new(id: 1, parent: a.rootTilingContainer)
        let window2 = TestWindow.new(id: 2, parent: b.rootTilingContainer)
        let session = await savedSession()

        // Window 1 closed while floweR was off, window 3 is new
        let window3 = TestWindow.new(id: 3, parent: a.rootTilingContainer)
        simulateRestart([window2, window3], into: a)
        _ = window1
        let restarted = WindowSession(testStore: session.testStore)
        assertEquals(await restarted.restore(), true)

        assertEquals(a.layoutDescription, .workspace([.h_tiles([.window(3)])]))
        assertEquals(b.layoutDescription, .workspace([.h_tiles([.window(2)])]))
    }

    @Test func afterRebootMatchesByAppAndTitleNotById() async {
        let (a, b) = (Workspace.get(byName: "a"), Workspace.get(byName: "b"))
        TestWindow.new(id: 1, parent: a.rootTilingContainer).titleForTest = "Editor"
        TestWindow.new(id: 2, parent: b.rootTilingContainer).titleForTest = "Terminal"
        let session = await savedSession()

        // After a reboot macOS hands out window ids again: id 2 now belongs to an unrelated window
        let editor = TestWindow.new(id: 10, parent: a.rootTilingContainer)
        editor.titleForTest = "Editor"
        let terminal = TestWindow.new(id: 11, parent: a.rootTilingContainer)
        terminal.titleForTest = "Terminal"
        let unrelated = TestWindow.new(id: 2, parent: a.rootTilingContainer)
        unrelated.titleForTest = "Notes"
        simulateRestart([editor, terminal, unrelated], into: a)
        let restarted = WindowSession(testStore: session.testStore)
        restarted.bootDateForTests = Date()
        assertEquals(await restarted.restore(), true)

        assertEquals(a.layoutDescription, .workspace([.h_tiles([.window(10), .window(2)])]))
        assertEquals(b.layoutDescription, .workspace([.h_tiles([.window(11)])]))
    }

    @Test func bootDateIsTheRealStartOfTheMac() throws {
        let bootDate = try #require(systemBootDate())
        // Unlike now - systemUptime, the boot date doesn't move after the Mac sleeps
        assertTrue(bootDate <= Date(timeIntervalSinceNow: -ProcessInfo.processInfo.systemUptime + 1))
        assertTrue(bootDate > Date(timeIntervalSince1970: 0))
    }

    @Test func restoreWithoutSavedSessionChangesNothing() async {
        let a = Workspace.get(byName: "a")
        TestWindow.new(id: 1, parent: a.rootTilingContainer)
        assertEquals(await WindowSession().restore(), false)
        assertEquals(a.layoutDescription, .workspace([.h_tiles([.window(1)])]))
    }

    @Test func doesntSaveBeforeRestoring() async {
        // Saving before the restore would overwrite the previous session with the fresh startup layout
        TestWindow.new(id: 1, parent: Workspace.get(byName: "a").rootTilingContainer)
        let session = WindowSession()
        await session.save()
        assertNil(session.testStore)
    }

    @Test func startupGridForMoreThanThreeWindows() {
        let workspace = Workspace.get(byName: name)
        for id in 1 ... 5 {
            TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: workspace.rootTilingContainer)
        }
        config.avoidCrowdedWorkspaces = false
        arrangeStartupLayout(workspace)
        assertEquals(
            workspace.layoutDescription,
            .workspace([.h_tiles([.v_tiles([.window(1), .window(2)]), .v_tiles([.window(3), .window(4)]), .window(5)])]),
        )
    }

    @Test func startupKeepsUpToThreeWindowsInARow() {
        let workspace = Workspace.get(byName: name)
        for id in 1 ... 3 {
            TestWindow.new(id: OpaqueWindowId(UInt64(id)), parent: workspace.rootTilingContainer)
        }
        workspace.rootTilingContainer.layout = .accordion
        config.avoidCrowdedWorkspaces = false
        arrangeStartupLayout(workspace)
        assertEquals(workspace.layoutDescription, .workspace([.h_tiles([.window(1), .window(2), .window(3)])]))
    }
}

@MainActor private func savedSession() async -> WindowSession {
    let session = WindowSession()
    assertEquals(await session.restore(), false)
    await session.save()
    assertNotNil(session.testStore)
    return session
}

/// floweR forgets the tree when it restarts and detects every window in one workspace
@MainActor private func simulateRestart(_ windows: [Window], into workspace: Workspace) {
    for workspace in Workspace.all {
        for child in workspace.children {
            child.unbindFromParent()
        }
    }
    for window in windows {
        window.bind(to: workspace.rootTilingContainer, adaptiveWeight: 1, index: INDEX_BIND_LAST)
    }
}
