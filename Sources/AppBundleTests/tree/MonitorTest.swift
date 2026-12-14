@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct MonitorTest {
    init() { setUpWorkspacesForTests() }

    @Test func testGeometryChangePreservesVisibleWorkspace() {
        let original = mainMonitorInfo
        let monitor = original.toMonitorOrRearrangeMonitors()
        let workspace = original.visibleWorkspace
        defer { gcMonitors() }

        let resized = ResizedMonitor(
            monitorAppKitNsScreenScreensId: original.monitorAppKitNsScreenScreensId,
            name: original.name,
            rect: original.rect.with(\.width, original.width / 2),
            visibleRect: original.visibleRect.with(\.width, original.visibleRect.width / 2),
            isMain: original.isMain,
        )
        gcMonitors([resized])

        #expect(resized.toMonitorOrRearrangeMonitors() === monitor)
        #expect(resized.visibleWorkspace === workspace)
        #expect(workspace.workspaceMonitorInfo.visibleRect.width == resized.visibleRect.width)
    }
}

private struct ResizedMonitor: MonitorInfo {
    let monitorAppKitNsScreenScreensId: Int
    let name: String
    let rect: Rect
    let visibleRect: Rect
    let isMain: Bool

    var width: CGFloat { rect.width }
    var height: CGFloat { rect.height }
}
