@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FocusFloatingCommandTest {
    init() {
        setUpWorkspacesForTests()
        resetFloatingCycleStateForTests()
    }

    @Test func failsWhenWorkspaceHasNoFloatingWindows() async {
        let workspace = Workspace.get(byName: name)
        check(TestWindow.new(id: 1, parent: workspace.rootTilingContainer).focusWindow())
        let result = await FocusFloatingCommand(args: FocusFloatingCmdArgs(rawArgs: [])).run(.defaultEnv, .emptyStdin)
        assertEquals(result.exitCode.rawValue, EXIT_CODE_TWO)
    }

    @Test func togglesBetweenTiledAndSingleFloatingWindow() async {
        let workspace = Workspace.get(byName: name)
        let tiled = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let floating = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        check(tiled.focusWindow())

        // Tiled -> floating
        let first = await FocusFloatingCommand(args: FocusFloatingCmdArgs(rawArgs: [])).run(.defaultEnv, .emptyStdin)
        assertEquals(first.exitCode.rawValue, EXIT_CODE_ZERO)
        assertEquals(globalFocus.windowOrNil, floating)

        // Floating -> back to tiled
        let second = await FocusFloatingCommand(args: FocusFloatingCmdArgs(rawArgs: [])).run(.defaultEnv, .emptyStdin)
        assertEquals(second.exitCode.rawValue, EXIT_CODE_ZERO)
        assertEquals(globalFocus.windowOrNil, tiled)
    }

    @Test func cyclesThroughMultipleFloatingWindowsThenReturnsToTiled() async {
        let workspace = Workspace.get(byName: name)
        let tiled = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        let f1 = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        let f2 = TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        check(f1.focusWindow())
        check(tiled.focusWindow())

        _ = await FocusFloatingCommand(args: FocusFloatingCmdArgs(rawArgs: [])).run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.windowOrNil, f1)

        _ = await FocusFloatingCommand(args: FocusFloatingCmdArgs(rawArgs: [])).run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.windowOrNil, f2)

        _ = await FocusFloatingCommand(args: FocusFloatingCmdArgs(rawArgs: [])).run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.windowOrNil, tiled)
    }

    @Test func wrapsWhenWorkspaceHasOnlyFloatingWindows() async {
        let workspace = Workspace.get(byName: name)
        let f1 = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        let f2 = TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        check(f1.focusWindow())

        _ = await FocusFloatingCommand(args: FocusFloatingCmdArgs(rawArgs: [])).run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.windowOrNil, f2)

        _ = await FocusFloatingCommand(args: FocusFloatingCmdArgs(rawArgs: [])).run(.defaultEnv, .emptyStdin)
        assertEquals(globalFocus.windowOrNil, f1)
    }

    @Test func trayModelTracksFloatingWindowCount() {
        let workspace = Workspace.get(byName: name)
        check(workspace.focusWorkspace())
        TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.floatingWindowsContainer)
        TestWindow.new(id: 3, parent: workspace.floatingWindowsContainer)
        updateTrayText()
        assertEquals(TrayMenuModel.shared.workspaces.first { $0.name == name }?.floatingCount, 2)
    }
}
