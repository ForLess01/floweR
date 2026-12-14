@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct CloseCommandTest {
    init() { setUpWorkspacesForTests() }

    @Test func testRejectedCloseLeavesWindowInItsContainer() async {
        let workspace = Workspace.get(byName: name)
        let container = workspace.rootTilingContainer
        let window = TestWindow.new(id: 1, parent: container)
        window.acceptsCloseRequest = false

        let result = await parseCommand("close --window-id 1").cmdOrDie.run(.defaultEnv, .emptyStdin)

        #expect(result.exitCode.rawValue != 0)
        #expect(window.parent === container)
    }

    @Test func testSimple() async {
        Workspace.get(byName: name).rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
            TestWindow.new(id: 2, parent: $0)
        }

        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        assertEquals(globalFocus.workspace.rootTilingContainer.children.count, 2)

        await parseCommand("close").cmdOrDie.run(.defaultEnv, .emptyStdin)

        assertEquals(globalFocus.windowOrNil?.windowId, 2)
        assertEquals(globalFocus.workspace.rootTilingContainer.children.count, 1)
    }

    @Test func testCloseViaWindowIdFlag() async {
        Workspace.get(byName: name).rootTilingContainer.apply {
            _ = TestWindow.new(id: 1, parent: $0).focusWindow()
            TestWindow.new(id: 2, parent: $0)
        }

        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        assertEquals(globalFocus.workspace.rootTilingContainer.children.count, 2)

        await parseCommand("close --window-id 2").cmdOrDie.run(.defaultEnv, .emptyStdin)

        assertEquals(globalFocus.windowOrNil?.windowId, 1)
        assertEquals(globalFocus.workspace.rootTilingContainer.children.count, 1)
    }
}
