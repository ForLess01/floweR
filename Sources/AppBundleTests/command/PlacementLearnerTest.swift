@testable import AppBundle
import Common
import Foundation
import Testing

private let testApp = "bobko.AeroSpace.test-app"

@MainActor
@Suite(.serializedGlobally)
struct PlacementLearnerTest {
    init() {
        setUpWorkspacesForTests()
        placementLearner = PlacementLearner()
    }

    @Test func learnsAfterThreeMovesToTheSameWorkspace() async {
        let windows = openWindows(1 ... 3, in: "1")
        await move(windows[0], to: "8")
        await move(windows[1], to: "8")
        assertEquals(placementLearner.learnedPlacements, [])
        await move(windows[2], to: "8")
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["8"])
        assertEquals(placementLearner.lastNotice?.starts(with: "\(testApp) now opens on workspace 8"), true)
    }

    @Test func noticeShowsTheUndoKeyWhenItIsBound() async {
        let parsed = parseConfig(
            """
            [mode.main.binding]
                alt-shift-z = 'placement forget-last'
            """,
        )
        assertEquals(parsed.errors, [])
        config.modes = parsed.config.modes
        await learn("8")
        assertEquals(placementLearner.lastNotice, "\(testApp) now opens on workspace 8 · alt-shift-z to undo")
    }

    @Test func movingToAnotherWorkspaceInBetweenRestartsTheCount() async {
        let windows = openWindows(1 ... 4, in: "1")
        await move(windows[0], to: "8")
        await move(windows[1], to: "8")
        await move(windows[2], to: "5")
        await move(windows[3], to: "8")
        assertEquals(placementLearner.learnedPlacements, [])
    }

    @Test func automaticMovesDontTeachAnything() async {
        let windows = openWindows(1 ... 3, in: "1")
        for window in windows {
            await PlacementLearner.$learnsFromMoves.withValue(false) { await move(window, to: "8") }
        }
        assertEquals(placementLearner.learnedPlacements, [])
    }

    @Test func mouseMoveToAnotherMonitorCounts() async {
        let windows = openWindows(1 ... 3, in: "1")
        for window in windows {
            window.bind(to: Workspace.get(byName: "8").rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
            placementLearner.recordManualMove(window, to: Workspace.get(byName: "8"))
        }
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["8"])
    }

    @Test func newWindowsOpenOnTheLearnedWorkspace() async {
        let existing = await learn("8")
        let newWindow = TestWindow.new(id: 10, parent: Workspace.get(byName: "1").rootTilingContainer)
        await runOnWindowDetected(ifConventional: newWindow)
        assertEquals(newWindow.nodeWorkspace?.name, "8")
        // Windows that were already open stay where they are
        assertEquals(existing.first?.nodeWorkspace?.name, "8")
    }

    @Test func windowsAlreadyOpenAreNeverPlaced() async {
        await learn("8")
        let open = TestWindow.new(id: 10, parent: Workspace.get(byName: "1").rootTilingContainer)
        _ = await parseCommand("run-callback --for-every-window on-window-detected").cmdOrDie.run(.defaultEnv, .emptyStdin)
        assertEquals(open.nodeWorkspace?.name, "1")

        let atStartup = TestWindow.new(id: 11, parent: Workspace.get(byName: "1").rootTilingContainer)
        await $refreshSessionEvent.withValue(.startup) { await runOnWindowDetected(ifConventional: atStartup) }
        assertEquals(atStartup.nodeWorkspace?.name, "1")
    }

    @Test func ruleThatKeepsTheWindowWhereItOpenedStillWins() async {
        await learn("8")
        config.onWindowDetected = [
            WindowDetectedCallback(matcher: .command(.empty), rawRun: parseCommand("move-node-to-workspace 1").cmdOrDie),
        ]
        let newWindow = TestWindow.new(id: 10, parent: Workspace.get(byName: "1").rootTilingContainer)
        await runOnWindowDetected(ifConventional: newWindow)
        assertEquals(newWindow.nodeWorkspace?.name, "1")
        assertEquals(placementLearner.learnedPlacements, [])
    }

    @Test func rulesThatDontPlaceWindowsDontStopLearning() async {
        config.onWindowDetected = [
            WindowDetectedCallback(matcher: .command(.empty), checkFurtherCallbacks: true, rawRun: parseCommand("layout tiling").cmdOrDie),
        ]
        let detected = TestWindow.new(id: 10, parent: Workspace.get(byName: "1").rootTilingContainer)
        await runOnWindowDetected(ifConventional: detected)
        await learn("8")
    }

    @Test func configRulesWinAndAppsWithRulesAreNotLearned() async {
        await learn("8")
        config.onWindowDetected = [
            WindowDetectedCallback(matcher: .command(.empty), rawRun: parseCommand("move-node-to-workspace 3").cmdOrDie),
        ]
        let newWindow = TestWindow.new(id: 10, parent: Workspace.get(byName: "1").rootTilingContainer)
        await runOnWindowDetected(ifConventional: newWindow)
        assertEquals(newWindow.nodeWorkspace?.name, "3")
        assertEquals(placementLearner.learnedPlacements, [])

        config.onWindowDetected = []
        let windows = openWindows(20 ... 22, in: "1")
        for window in windows { await move(window, to: "5") }
        assertEquals(placementLearner.learnedPlacements, [])
    }

    @Test func movingAutoPlacedWindowsAwayTwiceForgets() async {
        await learn("8")
        for id in [10, 11] as [UInt64] {
            let window = TestWindow.new(id: OpaqueWindowId(id), parent: Workspace.get(byName: "1").rootTilingContainer)
            await runOnWindowDetected(ifConventional: window)
            assertEquals(window.nodeWorkspace?.name, "8")
            await move(window, to: "2")
        }
        assertEquals(placementLearner.learnedPlacements, [])
        assertEquals(placementLearner.lastNotice?.starts(with: "RSpace forgot where \(testApp) opens"), true)
    }

    @Test func movingAutoPlacedWindowAwayAfterAMinuteIsNotAStrike() async {
        await learn("8")
        var clock = Date()
        placementLearner.now = { clock }
        for id in [10, 11] as [UInt64] {
            let window = TestWindow.new(id: OpaqueWindowId(id), parent: Workspace.get(byName: "1").rootTilingContainer)
            await runOnWindowDetected(ifConventional: window)
            clock += 61
            await move(window, to: "2")
        }
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["8"])
    }

    @Test func forgetLastUndoesTheMostRecentAndRestartsTheCount() async {
        await learn("8")
        assertEquals(placementLearner.forgetLast()?.workspace, "8")
        assertEquals(placementLearner.learnedPlacements, [])
        assertEquals(placementLearner.lastNotice?.starts(with: "RSpace forgot where \(testApp) opens"), true)

        // The moves that taught it don't count anymore
        await move(TestWindow.new(id: 30, parent: Workspace.get(byName: "1").rootTilingContainer), to: "8")
        assertEquals(placementLearner.learnedPlacements, [])
        assertNil(placementLearner.forgetLast())
    }

    @Test func learnedPlacementsSurviveARestart() async {
        await learn("8")
        let restarted = PlacementLearner(testStore: placementLearner.testStore)
        assertEquals(restarted.learnedPlacements.map(\.app), [testApp])
        assertEquals(restarted.learnedPlacements.map(\.workspace), ["8"])
    }

    @Test func exportPrintsConfigRules() async {
        await learn("8")
        assertEquals(
            placementLearner.exportToml(),
            """
            [[on-window-detected]]
                if.app-id = '\(testApp)'
                run = 'move-node-to-workspace 8'
            """,
        )
    }

    @Test func placementCommand() async {
        let empty = await runPlacement("list")
        assertEquals(empty.stdout + empty.stderr, [])
        assertEquals(empty.exitCode.rawValue, 0)
        assertEquals(await runPlacement("forget-last").exitCode.rawValue, 2)
        await learn("8")
        assertEquals(await runPlacement("list").stdout, ["\(testApp) | \(testApp) | 8"])
        assertEquals(await runPlacement("export").stdout, [placementLearner.exportToml()])
        assertEquals(await runPlacement("forget unknown.app").stderr, ["RSpace hasn't learned where 'unknown.app' opens"])
        assertEquals(await runPlacement("forget \(testApp)").exitCode.rawValue, 0)
        assertEquals(placementLearner.learnedPlacements, [])

        await learn("8", ids: 200 ... 202)
        assertEquals(await runPlacement("forget-last").exitCode.rawValue, 0)
        assertEquals(placementLearner.learnedPlacements, [])
    }

    @Test func placementCommandArguments() {
        assertEquals(parseCommand("placement forget").errorOrNil, "'placement forget' requires an app; list, forget-last and export take no app")
        assertEquals(parseCommand("placement list foo").errorOrNil, "'placement forget' requires an app; list, forget-last and export take no app")
        assertNotNil(parseCommand("placement forget-last").cmdOrNil)
        assertNotNil(parseCommand("placement forget -- 'My App'").cmdOrNil)
    }
}

@MainActor private func runPlacement(_ args: String) async -> CmdResult {
    await parseCommand("placement \(args)").cmdOrDie.run(.defaultEnv, .emptyStdin)
}

@MainActor private func openWindows(_ ids: ClosedRange<UInt64>, in workspace: String) -> [TestWindow] {
    ids.map { TestWindow.new(id: OpaqueWindowId($0), parent: Workspace.get(byName: workspace).rootTilingContainer) }
}

@MainActor private func move(_ window: Window, to workspace: String) async {
    _ = await parseCommand("move-node-to-workspace --window-id \(window.windowId) \(workspace)").cmdOrDie.run(.defaultEnv, .emptyStdin)
}

@discardableResult
@MainActor private func learn(_ workspace: String, ids: ClosedRange<UInt64> = 100 ... 102) async -> [TestWindow] {
    let windows = openWindows(ids, in: "1")
    for window in windows { await move(window, to: workspace) }
    assertEquals(placementLearner.learnedPlacements.map(\.workspace), [workspace])
    return windows
}
