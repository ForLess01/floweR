@testable import AppBundle
import AppKit
import Common
import Testing

@MainActor
@Suite(.serializedGlobally)
struct TileMinimumSizeTest {
    init() { setUpWorkspacesForTests() }

    @Test func fitKeepsWeightsWithoutMinimums() {
        assertEquals(fitTileSizes(weights: [960, 960], minimums: [0, 0], total: 1920), [960, 960])
    }

    @Test func fitGivesMinimumAndTakesFromOthers() {
        assertEquals(fitTileSizes(weights: [960, 960], minimums: [1100, 0], total: 1920), [1100, 820])
    }

    @Test func fitTakesProportionallyFromFlexibleTiles() {
        assertEquals(fitTileSizes(weights: [960, 640, 320], minimums: [1200, 0, 0], total: 1920), [1200, 480, 240])
    }

    @Test func fitCascadesWhenTakingSpaceBreaksAnotherMinimum() {
        assertEquals(fitTileSizes(weights: [640, 640, 640], minimums: [900, 700, 0], total: 1920), [900, 700, 320])
    }

    @Test func fitKeepsWeightsWhenMinimumsCantFit() {
        assertEquals(fitTileSizes(weights: [960, 960], minimums: [1200, 1000], total: 1920), [960, 960])
    }

    @Test func learnsMinimumWhenWindowRefusesToShrink() {
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: name).rootTilingContainer)
        assertEquals(window.learnMinTileSize(requested: CGSize(width: 500, height: 800), actual: CGSize(width: 700, height: 800)), true)
        assertEquals(window.minTileSize, CGSize(width: 700, height: 0))

        // A bigger tile that fits teaches nothing new
        assertEquals(window.learnMinTileSize(requested: CGSize(width: 900, height: 800), actual: CGSize(width: 900, height: 800)), false)
        assertEquals(window.minTileSize, CGSize(width: 700, height: 0))

        // The window accepted a smaller size than the learned minimum, so the minimum goes down
        assertEquals(window.learnMinTileSize(requested: CGSize(width: 600, height: 800), actual: CGSize(width: 600, height: 800)), true)
        assertEquals(window.minTileSize, CGSize(width: 600, height: 0))
    }

    @Test func ignoresSubpixelDifferences() {
        let window = TestWindow.new(id: 1, parent: Workspace.get(byName: name).rootTilingContainer)
        assertEquals(window.learnMinTileSize(requested: CGSize(width: 500, height: 800), actual: CGSize(width: 501, height: 801)), false)
        assertEquals(window.minTileSize, .zero)
    }

    @Test func tilesDontOverlapWhenWindowHasMinimumWidth() async throws {
        let workspace = Workspace.get(byName: name)
        var window1: TestWindow!
        var window2: TestWindow!
        workspace.rootTilingContainer.apply {
            window1 = TestWindow.new(id: 1, parent: $0)
            window1.minSizeForTest = CGSize(width: 1200, height: 0)
            window2 = TestWindow.new(id: 2, parent: $0)
        }

        try await workspace.layoutWorkspace()
        // Before learning, the window overflows its 960pt tile and overlaps window 2
        assertEquals(try await window1.getAxRect(.cancellable)?.width, 1200)

        await window1.checkTileFit(CGSize(width: 960, height: 1079))
        assertEquals(window1.minTileSize.width, 1200)

        try await workspace.layoutWorkspace()
        let rect1 = try await window1.getAxRect(.cancellable).orDie()
        let rect2 = try await window2.getAxRect(.cancellable).orDie()
        assertEquals(rect1.width, 1200)
        assertEquals(rect2.topLeftX, 1200)
        assertEquals(rect2.width, 720)
        // The stored weights are untouched, so the layout returns to 50/50 once the window is gone
        assertEquals(window1.hWeight, 960)
        assertEquals(window2.hWeight, 960)
    }

    @Test func slowAppThatShrinksLaterTeachesNoMinimum() async throws {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.rootTilingContainer)
        TestWindow.new(id: 2, parent: workspace.rootTilingContainer)
        try await workspace.layoutWorkspace()

        // First read still shows the old size, the confirmation read shows the tile size
        window.axSizeReadsForTest = [CGSize(width: 1400, height: 1079), CGSize(width: 960, height: 1079)]
        await window.checkTileFit(CGSize(width: 960, height: 1079))
        assertEquals(window.minTileSize, .zero)
        assertEquals(window.axSizeReadsForTest, [])
    }

    @Test func nestedContainerReservesMinimumOfItsWindows() async throws {
        let workspace = Workspace.get(byName: name)
        var window1: TestWindow!
        var window2: TestWindow!
        workspace.rootTilingContainer.apply {
            window1 = TestWindow.new(id: 1, parent: $0)
            TilingContainer.newVTiles(parent: $0, adaptiveWeight: 1).apply {
                window2 = TestWindow.new(id: 2, parent: $0)
                TestWindow.new(id: 3, parent: $0)
            }
        }
        window2.minTileSize = CGSize(width: 1500, height: 0)

        try await workspace.layoutWorkspace()
        let rect1 = try await window1.getAxRect(.cancellable).orDie()
        let rect2 = try await window2.getAxRect(.cancellable).orDie()
        assertEquals(rect1.width, 420)
        assertEquals(rect2.topLeftX, 420)
        assertEquals(rect2.width, 1500)
    }

    @Test func ignoresWindowsOutsideTiles() async {
        let workspace = Workspace.get(byName: name)
        let window = TestWindow.new(id: 1, parent: workspace.floatingWindowsContainer, rect: Rect(topLeftX: 0, topLeftY: 0, width: 300, height: 300))
        window.minSizeForTest = CGSize(width: 900, height: 0)
        await window.checkTileFit(CGSize(width: 300, height: 300))
        assertEquals(window.minTileSize, .zero)
    }
}
