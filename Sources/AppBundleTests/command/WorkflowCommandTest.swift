@testable import AppBundle
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct WorkflowCommandTest {
    init() {
        setUpWorkspacesForTests()
        workflow = WindowWorkflow()
    }

    @Test func undoRestoresResizeAndMoveWithoutRemovingNewWindows() async {
        let original = globalFocus.workspace
        let window = TestWindow.new(id: 1, parent: original.rootTilingContainer, adaptiveWeight: 50)
        let sibling = TestWindow.new(id: 2, parent: original.rootTilingContainer, adaptiveWeight: 50)
        _ = window.focusWindow()

        await run("resize width +20")
        await run("move-node-to-workspace other")
        let extra = TestWindow.new(id: 3, parent: original.rootTilingContainer)

        await run("undo-layout")
        #expect(window.nodeWorkspace === original)
        #expect(window.hWeight == 70)
        await run("undo-layout")
        #expect(window.hWeight == 50)
        #expect(sibling.hWeight == 50)
        #expect(extra.nodeWorkspace === original)
    }

    @Test func undoSkipsClosedWindowsAndDoesNotReuseTheirIDs() async {
        let original = globalFocus.workspace
        let window = TestWindow.new(id: 1, parent: original.rootTilingContainer)
        let moved = TestWindow.new(id: 2, parent: original.rootTilingContainer)
        _ = moved.focusWindow()
        await run("move-node-to-workspace other")
        window.unbindFromParent()
        let replacement = TestWindow.new(id: 1, parent: Workspace.get(byName: "extra").floatingWindowsContainer)

        await run("undo-layout")
        #expect(moved.nodeWorkspace === original)
        #expect(replacement.nodeWorkspace?.name == "extra")
        #expect(replacement.isFloating)
    }

    @Test func sceneRestoresOpenWindowsByAppAndTitle() async {
        let original = globalFocus.workspace
        let terminal = TestWindow.new(id: 1, parent: original.rootTilingContainer)
        terminal.titleForTest = "Terminal"
        let browser = TestWindow.new(id: 2, parent: Workspace.get(byName: "web").floatingWindowsContainer)
        browser.titleForTest = "Browser"
        await run("scene save Development")
        terminal.unbindFromParent()
        let reopened = TestWindow.new(id: 3, parent: Workspace.get(byName: "elsewhere").floatingWindowsContainer)
        reopened.titleForTest = "Terminal"
        browser.bind(to: original.rootTilingContainer, adaptiveWeight: 2, index: INDEX_BIND_LAST)

        await run("scene apply Development")
        #expect(reopened.nodeWorkspace === original)
        #expect(!reopened.isFloating)
        #expect(browser.nodeWorkspace?.name == "web")
        #expect(browser.isFloating)
        await run("undo-layout")
        #expect(reopened.nodeWorkspace?.name == "elsewhere")
        #expect(reopened.isFloating)
    }

    @Test func drawerReturnsFocusAndCanSummonToAnotherWorkspace() async {
        let original = globalFocus.workspace
        let terminal = TestWindow.new(id: 1, parent: original.floatingWindowsContainer)
        let editor = TestWindow.new(id: 2, parent: original.rootTilingContainer)
        _ = terminal.focusWindow()
        await run("drawer set")
        await run("drawer toggle")
        #expect(terminal.isMinimizedForTest)
        #expect(globalFocus.windowOrNil === editor)

        let other = Workspace.get(byName: "other")
        let browser = TestWindow.new(id: 3, parent: other.rootTilingContainer)
        _ = browser.focusWindow()
        await run("drawer toggle")
        #expect(!terminal.isMinimizedForTest)
        #expect(terminal.nodeWorkspace === other)
        #expect(globalFocus.windowOrNil === terminal)
        await run("drawer toggle")
        #expect(terminal.isMinimizedForTest)
        #expect(globalFocus.windowOrNil === browser)
    }

    @Test func sceneLeavesAmbiguousMatchesAlone() async {
        let original = globalFocus.workspace
        let window = TestWindow.new(id: 1, parent: original.rootTilingContainer)
        window.titleForTest = "Editor"
        await run("scene save Development")
        let other = Workspace.get(byName: "other")
        window.bindAsFloatingWindow(to: other)
        let duplicate = TestWindow.new(id: 2, parent: other.rootTilingContainer)
        duplicate.titleForTest = "Editor"

        let result = await parseCommand("scene apply Development").cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(result.exitCode.rawValue != 0)
        #expect(window.nodeWorkspace === other)
        #expect(duplicate.nodeWorkspace === other)
    }

    @Test func rejectedDrawerHideLeavesWindowAndFocusUnchanged() async {
        let workspace = globalFocus.workspace
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer)
        _ = window.focusWindow()
        await run("drawer set")
        window.acceptsMinimizeRequest = false

        let result = await parseCommand("drawer toggle").cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(result.exitCode.rawValue != 0)
        #expect(window.parent === workspace.floatingWindowsContainer)
        #expect(globalFocus.windowOrNil === window)
    }

    private func run(_ command: String, sourceLocation: SourceLocation = #_sourceLocation) async {
        let result = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
        #expect(result.exitCode.rawValue == 0, "\(result.stderr)", sourceLocation: sourceLocation)
    }
}
