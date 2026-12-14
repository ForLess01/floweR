@testable import AppBundle
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MoveWithMouseTest {
    init() { setUpWorkspacesForTests() }

    @Test func testDraggingFloatingWindowWithinWorkspaceKeepsChildOrder() async throws {
        let workspace = mainMonitorInfo.visibleWorkspace
        let container = workspace.floatingWindowsContainer
        let window = TestWindow.new(id: 1, parent: container, rect: mainMonitorInfo.visibleRect)
        let newerWindow = TestWindow.new(id: 2, parent: container)

        try await moveFloatingWindow(window)

        #expect(container.children == [window, newerWindow])
        #expect(container.mostRecentChild === newerWindow)
    }
}
