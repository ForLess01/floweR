@testable import AppBundle
import AppKit
import Common
import SwiftUI
import Testing

@MainActor
@Suite(.serializedGlobally)
struct FloatingOcclusionTest {
    init() { setUpWorkspacesForTests() }

    @Test func coveredFractionHandlesSinglePartialAndSplitTiles() {
        let dialog = Rect(topLeftX: 400, topLeftY: 200, width: 400, height: 300)
        // Disjoint
        assertEquals(coveredFraction(of: dialog, by: [Rect(topLeftX: 0, topLeftY: 0, width: 200, height: 200)]), 0)
        // Exact half
        assertEquals(coveredFraction(of: dialog, by: [Rect(topLeftX: 400, topLeftY: 200, width: 200, height: 300)]), 0.5)
        // Straddling two adjacent tiles covers 100% combined
        let leftTile = Rect(topLeftX: 0, topLeftY: 0, width: 600, height: 1080)
        let rightTile = Rect(topLeftX: 600, topLeftY: 0, width: 600, height: 1080)
        assertEquals(coveredFraction(of: dialog, by: [leftTile, rightTile]), 1)
    }

    @Test func occlusionRespectsZOrderLayersAndUnmanagedOverlays() {
        let tile = OnScreenWindowInfo(windowId: 10, layer: 0, bounds: Rect(topLeftX: 0, topLeftY: 0, width: 1800, height: 1120))
        let bordersOverlay = OnScreenWindowInfo(windowId: 99, layer: 0, bounds: Rect(topLeftX: 490, topLeftY: 290, width: 620, height: 420))
        let floating = OnScreenWindowInfo(windowId: 20, layer: 0, bounds: Rect(topLeftX: 500, topLeftY: 300, width: 600, height: 400))
        let alwaysOnTop = OnScreenWindowInfo(windowId: 30, layer: 3, bounds: Rect(topLeftX: 500, topLeftY: 300, width: 300, height: 200))
        let smallAlert = OnScreenWindowInfo(windowId: 40, layer: 0, bounds: Rect(topLeftX: 600, topLeftY: 400, width: 250, height: 140))

        // Floating window in front of tile (even with unmanaged borders overlay in front) -> NOT occluded
        assertEquals(
            occludedFloatingWindowIds(
                floatingIds: [20],
                occluderIds: [10, 20],
                onScreenFrontToBack: [bordersOverlay, floating, tile],
            ),
            [],
        )

        // Tiled window in front of floating window -> occluded
        assertEquals(
            occludedFloatingWindowIds(
                floatingIds: [20],
                occluderIds: [10, 20],
                onScreenFrontToBack: [tile, floating],
            ),
            [20],
        )

        // Always-on-top panel (layer 3) is NOT occluded by a layer-0 tile
        assertEquals(
            occludedFloatingWindowIds(
                floatingIds: [30],
                occluderIds: [10, 30],
                onScreenFrontToBack: [tile, alwaysOnTop],
            ),
            [],
        )

        // Small alert covered by a larger floating window -> occluded
        assertEquals(
            occludedFloatingWindowIds(
                floatingIds: [20, 40],
                occluderIds: [10, 20, 40],
                onScreenFrontToBack: [floating, smallAlert, tile],
            ),
            [40],
        )
    }

    @Test func hiddenFloatingNoticeFormatsTitlesCleanly() {
        let app = AppBadge(bundleId: "com.nuvi.app", name: "Nuvi")
        let sameWs = hiddenFloatingNotice(title: "Nuvi Settings", app: app, workspaceName: "T", isSameWorkspace: true)
        assertEquals(sameWs.text, "Nuvi Settings · Nuvi · behind current window")

        let genericTitle = hiddenFloatingNotice(title: "Nuvi", app: app, workspaceName: "T", isSameWorkspace: true)
        assertEquals(genericTitle.text, "Nuvi window · Behind current window")

        let otherWs = hiddenFloatingNotice(title: "Update Available", app: app, workspaceName: "3", isSameWorkspace: false)
        assertEquals(otherWs.text, "Update Available · Nuvi · opened on workspace 3")
    }

    @Test func floatingIndicatorAvoidsNoticePositionCollision() {
        assertEquals(floatingIndicatorPosition(noticePosition: .topCenter), .bottomCenter)
        assertEquals(floatingIndicatorPosition(noticePosition: .bottomRight), .bottomCenter)
        assertEquals(floatingIndicatorPosition(noticePosition: .bottomCenter), .bottomRight)
    }

    @Test func floatingPanelUsesFixedContainerView() throws {
        let content = try #require(FloatingWindowsPanel.shared.contentView)
        #expect(!(content is NSHostingView<FloatingWindowsPillView>))
        #expect(content.subviews.first is NSHostingView<FloatingWindowsPillView>)
        assertEquals(FloatingWindowsPanel.shared.isOpaque, false)
    }

    @Test func floatingIndicatorConfigOptionParses() {
        assertEquals(parseConfig("").config.showFloatingWindowsIndicator, true)
        let disabled = parseConfig("show-floating-windows-indicator = false")
        assertEquals(disabled.errors, [])
        assertEquals(disabled.config.showFloatingWindowsIndicator, false)
        assertEquals(PopupSettings(disabled.config).showFloatingWindowsIndicator, false)
    }
}
