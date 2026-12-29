@testable import AppBundle
import Common
import Foundation
import Testing

/// The test monitor is 1920x1080, so four readable tiles fit: two columns and two rows
@MainActor
@Suite(.serializedGlobally)
struct CrowdedWorkspacesTest {
    init() {
        setUpWorkspacesForTests()
        check(Workspace.get(byName: "1").focusWorkspace())
    }

    @Test func newWindowsShareTilesInsteadOfBecomingNarrowColumns() async {
        let windows = await open(1 ... 4)
        assertEquals(windows.map { $0.nodeWorkspace?.name }, ["1", "1", "1", "1"])
        await assertReadable("1")
    }

    @Test func aWindowThatDoesntFitOpensOnAnotherWorkspace() async {
        await open(1 ... 4)
        let fifth = await open(5 ... 5)[0]
        assertEquals(fifth.nodeWorkspace?.name, "2")
        assertEquals(placementLearner.lastNotice, "Workspace 1 is full · dev.rendo.flower.test-app opened on 2")
        assertEquals(Workspace.get(byName: "1").visibleTileCount, 4)
    }

    @Test func manyWindowsNeverCrowdAnyWorkspace() async {
        await open(1 ... 40)
        for workspace in Workspace.all { await assertReadable(workspace.name) }
        assertEquals(Workspace.all.lazy.map { $0.allLeafWindowsRecursive.count }.reduce(0, +), 40)
    }

    @Test func rulesDontCrowdAWorkspaceEither() async {
        config.onWindowDetected = [
            WindowDetectedCallback(matcher: .command(.empty), rawRun: parseCommand("move-node-to-workspace T").cmdOrDie),
        ]
        let windows = await open(1 ... 5)
        assertEquals(windows.map { $0.nodeWorkspace?.name }, ["T", "T", "T", "T", "1"])
        await assertReadable("T")
    }

    @Test func workspacesThatRulesGiveToAppsAreNotUsedForOthers() async {
        let rules = """
            [[on-window-detected]]
                if.app-id = 'some.other.app'
                run = 'move-node-to-workspace 2'
            """
        config.onWindowDetected = parseConfig(rules).config.onWindowDetected
        _ = Workspace.get(byName: "2") // Empty, but it belongs to the other app
        assertEquals(await open(1 ... 5).last?.nodeWorkspace?.name, "3")
    }

    @Test func aFullLearnedWorkspaceOverflowsWithoutTeachingANewHome() async {
        let clock = TestClock()
        for window in tiles(100 ... 103, in: "1") { await move(window, to: "8") }
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["8"])
        let extra = await open(1 ... 1)[0]
        assertNotEquals(extra.nodeWorkspace?.name, "8")
        placementLearner.windowUsed(extra)
        for _ in 1 ... 6 {
            clock.advance(minutes: 13 * 60)
            placementLearner.windowUsed(extra)
        }
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["8"])
        assertEquals(placementLearner.statusLines().first?.contains("\(extra.nodeWorkspace.orDie().name):"), false)
    }

    @Test func manualMovesAreObeyedAndUseTheBestSpot() async {
        tiles(1 ... 2, in: "5")
        let moved = tiles(3 ... 4, in: "1")
        for window in moved { await move(window, to: "5") }
        await assertReadable("5")
        let extra = tiles(5 ... 5, in: "1")[0]
        await move(extra, to: "5")
        assertEquals(extra.nodeWorkspace?.name, "5")
    }

    @Test func windowsAlreadyNarrowedByTheUserDontCountAsCrowded() async {
        let root = Workspace.get(byName: "1").rootTilingContainer
        TestWindow.new(id: 1, parent: root, adaptiveWeight: 1500)
        let chat = TestWindow.new(id: 2, parent: root, adaptiveWeight: 420)
        let new = await open(3 ... 3)[0]
        assertEquals(new.nodeWorkspace?.name, "1")
        // The wide window shares its tile, the chat keeps its size
        assertEquals(root.layoutDescription, .h_tiles([.v_tiles([.window(1), .window(3)]), .window(2)]))
        assertEquals(chat.hWeight, 420)
    }

    @Test func anAccordionTakesMoreWindowsBecauseItShowsOneAtATime() async {
        Workspace.get(byName: "1").rootTilingContainer.layout = .accordion
        assertEquals(await open(1 ... 8).map { $0.nodeWorkspace?.name }.uniqued(), ["1"])
    }

    @Test func aWindowThatTurnsOutTooBigMovesAway() async throws {
        let first = await open(1 ... 1)[0]
        first.minTileSize = CGSize(width: 900, height: 500)
        let second = await open(2 ... 2, minSize: CGSize(width: 1200, height: 1000))[0]
        assertEquals(second.nodeWorkspace?.name, "1")
        // First it's too wide for half the display. Then it shares a column and turns out too tall for that too.
        for _ in 1 ... 2 {
            assertEquals(second.nodeWorkspace?.name, "1")
            try await Workspace.get(byName: "1").layoutWorkspace()
            await second.checkTileFit(second.lastRequestedTileSize.orDie())
        }
        assertEquals(second.nodeWorkspace?.name, "2")
        assertEquals(Workspace.get(byName: "1").hasOverflowingTiles, false)
    }

    @Test func learnsHowManyWindowsTheUserWants() async {
        // Three times, the user takes the third window out to an empty workspace
        for (i, target) in ["A", "B", "C"].enumerated() {
            let base = UInt64(10 * (i + 1))
            let windows = tiles(base ... base + 2, in: "home\(i)")
            await move(windows[2], to: target)
        }
        assertEquals(placementLearner.statusLines().last, "display 1920x1080 | up to 2 windows per workspace")
        let opened = await open(1 ... 3).map { $0.nodeWorkspace?.name }
        assertEquals(Array(opened.prefix(2)), ["1", "1"])
        assertNotEquals(opened[2], "1")
    }

    @Test func turnedOff() async {
        config.avoidCrowdedWorkspaces = false
        assertEquals(await open(1 ... 9).map { $0.nodeWorkspace?.name }.uniqued(), ["1"])
        assertEquals(Workspace.get(byName: "1").rootTilingContainer.children.count, 9)
    }

    @Test func configOption() {
        assertEquals(parseConfig("").config.avoidCrowdedWorkspaces, true)
        assertEquals(parseConfig("avoid-crowded-workspaces = false").config.avoidCrowdedWorkspaces, false)
    }

    /// A single readable column, like a portrait display
    @Test(arguments: [2, 5] as [UInt64])
    func startupKeepsWindowsReadableInAVerticalLayout(count: UInt64) async {
        config.defaultRootContainerOrientation = .vertical
        config.gaps = parseConfig("""
            [gaps]
                outer.left = 420
                outer.right = 420
            """).config.gaps
        tiles(1 ... count, in: "1")
        arrangeStartupLayout(Workspace.get(byName: "1"))
        for workspace in Workspace.all { await assertReadable(workspace.name) }
        assertEquals(Workspace.get(byName: "1").allLeafWindowsRecursive.map(\.windowId), [1, 2])
    }

    @Test func startupSpreadsWindowsThatDontFit() async {
        tiles(1 ... 6, in: "1")
        arrangeStartupLayout(Workspace.get(byName: "1"))
        await assertReadable("1")
        assertEquals(Workspace.get(byName: "1").allLeafWindowsRecursive.map(\.windowId), [1, 2, 3, 4])
        assertEquals(Workspace.get(byName: "2").allLeafWindowsRecursive.map(\.windowId), [5])
        assertEquals(Workspace.get(byName: "3").allLeafWindowsRecursive.map(\.windowId), [6])
    }
}

/// Opens windows the way macOS does: next to the most recent window of the focused workspace
@discardableResult
@MainActor private func open(_ ids: ClosedRange<UInt64>, minSize: CGSize = .zero) async -> [TestWindow] {
    var result: [TestWindow] = []
    for id in ids {
        let workspace = globalFocus.workspace
        let window = TestWindow.new(id: OpaqueWindowId(id), parent: workspace.rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, rect: Rect(topLeftX: 0, topLeftY: 0, width: 100, height: 100))
        window.minSizeForTest = minSize
        await runOnWindowDetected(ifConventional: window)
        try? await workspace.layoutWorkspace()
        result.append(window)
    }
    return result
}

@discardableResult
@MainActor private func tiles(_ ids: ClosedRange<UInt64>, in workspace: String) -> [TestWindow] {
    ids.map { TestWindow.new(id: OpaqueWindowId($0), parent: Workspace.get(byName: workspace).rootTilingContainer, rect: Rect(topLeftX: 0, topLeftY: 0, width: 100, height: 100)) }
}

@MainActor private func move(_ window: Window, to workspace: String) async {
    _ = await parseCommand("move-node-to-workspace --window-id \(window.windowId) \(workspace)").cmdOrDie.run(.defaultEnv, .emptyStdin)
}

/// Lays the workspace out for real and checks the frames the windows got
@MainActor private func assertReadable(_ name: String, sourceLocation: SourceLocation = #_sourceLocation) async {
    let workspace = Workspace.get(byName: name)
    try? await workspace.layoutWorkspace()
    for window in workspace.allLeafWindowsRecursive {
        let rect = window.lastAppliedLayoutPhysicalRect.orDie()
        #expect(rect.width >= readableTileSize.width && rect.height >= readableTileSize.height, "\(window.windowId): \(rect)", sourceLocation: sourceLocation)
    }
}

extension [String?] {
    fileprivate func uniqued() -> [String?] { reduce(into: []) { if !$0.contains($1) { $0.append($1) } } }
}
