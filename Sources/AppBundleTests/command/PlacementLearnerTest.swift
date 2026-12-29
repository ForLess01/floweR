@testable import AppBundle
import Common
import Foundation
import Testing

private let testApp = "dev.rendo.flower.test-app"

@MainActor
@Suite(.serializedGlobally)
struct PlacementLearnerTest {
    init() {
        setUpWorkspacesForTests()
        placementLearner = PlacementLearner()
    }

    @Test func learnsAfterTwoMovesToTheSameWorkspace() async {
        let windows = openWindows(1 ... 2, in: "1")
        await move(windows[0], to: "8")
        assertEquals(placementLearner.learnedPlacements, [])
        await move(windows[1], to: "8")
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

    @Test func learnsFromOneMoveAndWorkingThere() async {
        let clock = TestClock()
        let window = openWindows(1 ... 1, in: "1")[0]
        await move(window, to: "8")
        placementLearner.windowUsed(window)
        clock.advance(minutes: 11)
        placementLearner.windowUsed(window)
        placementLearner.windowUsed(window) // The same stay counts once
        assertEquals(placementLearner.learnedPlacements, [])
        clock.advance(minutes: 13 * 60)
        placementLearner.windowUsed(window)
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["8"])
    }

    @Test func passingByAWindowIsNotWorkingWithIt() async {
        let clock = TestClock()
        let window = openWindows(1 ... 1, in: "8")[0]
        placementLearner.windowUsed(window)
        clock.advance(minutes: 5)
        placementLearner.windowUsed(window)
        assertEquals(placementLearner.statusLines(), [])
    }

    @Test func oneExceptionDoesntEraseAHabit() async {
        await learn("8")
        await move(openWindows(1 ... 1, in: "1")[0], to: "5")
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["8"])
    }

    @Test func aNewHabitReplacesTheOldOne() async {
        await learn("8")
        for window in openWindows(1 ... 3, in: "8") { await move(window, to: "5") }
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["5"])
    }

    @Test func appsSpreadOverManyWorkspacesAreNotLearned() async {
        let windows = openWindows(1 ... 6, in: "1")
        for (window, workspace) in zip(windows, ["2", "3", "4", "2", "3", "4"]) { await move(window, to: workspace) }
        assertEquals(placementLearner.learnedPlacements, [])
    }

    @Test func oldEvidenceFades() async {
        let clock = TestClock()
        let windows = openWindows(1 ... 2, in: "1")
        await move(windows[0], to: "8")
        clock.advance(minutes: 60 * 24 * 60)
        await move(windows[1], to: "8")
        assertEquals(placementLearner.learnedPlacements, [])
    }

    @Test func undoneMovesDontTeachAnything() async {
        let windows = openWindows(1 ... 2, in: "1")
        await move(windows[0], to: "8")
        await run("undo-layout")
        assertEquals(windows[0].nodeWorkspace?.name, "1")
        assertEquals(placementLearner.statusLines(), [])
        await move(windows[1], to: "8")
        assertEquals(placementLearner.learnedPlacements, [])
    }

    @Test func undoingTheMoveThatTaughtAPlacementForgetsIt() async {
        await learn("8")
        await run("undo-layout")
        assertEquals(placementLearner.learnedPlacements, [])
    }

    @Test func undoingSomethingElseKeepsWhatWasLearned() async {
        let windows = await learn("8")
        // Something else, like a scene, brings the windows back
        for window in windows {
            window.bind(to: Workspace.get(byName: "1").rootTilingContainer, adaptiveWeight: WEIGHT_AUTO, index: INDEX_BIND_LAST)
        }
        await run("layout --window-id 100 v_accordion")
        await run("undo-layout")
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["8"])
        assertEquals(placementLearner.statusLines(), ["\(testApp) | opens on 8 | 8: 2.0"])
    }

    @Test func rejectingAPlacementThroughAnotherWorkspaceStillCounts() async {
        await learn("8")
        for id in [10, 11] as [UInt64] {
            let window = TestWindow.new(id: OpaqueWindowId(id), parent: Workspace.get(byName: "1").rootTilingContainer)
            await runOnWindowDetected(ifConventional: window)
            await move(window, to: "7")
            await move(window, to: "2")
        }
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["2"])
    }

    @Test func goingBackAndForthIsOneDecision() async {
        let window = openWindows(1 ... 1, in: "1")[0]
        for workspace in ["8", "1", "8", "1", "8"] { await move(window, to: workspace) }
        assertEquals(placementLearner.learnedPlacements, [])
        await move(window, to: "1")
        assertEquals(placementLearner.statusLines(), [])
        // Only where the window ends up counts
        await move(window, to: "8")
        await move(window, to: "5")
        assertEquals(placementLearner.statusLines(), ["\(testApp) | learning | 5: 1.0"])
    }

    @Test func dialogsStayWithTheirWindow() async {
        await learn("8")
        let dialog = TestWindow.new(id: 10, parent: Workspace.get(byName: "1").floatingWindowsContainer)
        await runOnWindowDetected(ifConventional: dialog)
        assertEquals(dialog.nodeWorkspace?.name, "1")
    }

    @Test func removingTheRuleAllowsLearningAgain() async {
        config.onWindowDetected = [
            WindowDetectedCallback(matcher: .command(.empty), rawRun: parseCommand("move-node-to-workspace 3").cmdOrDie),
        ]
        let window = TestWindow.new(id: 10, parent: Workspace.get(byName: "1").rootTilingContainer)
        await runOnWindowDetected(ifConventional: window)
        await placementLearner.rulesChanged()
        for window in openWindows(20 ... 21, in: "1") { await move(window, to: "5") }
        assertEquals(placementLearner.learnedPlacements, []) // The rule is still there

        config.onWindowDetected = []
        await placementLearner.rulesChanged()
        for window in openWindows(30 ... 31, in: "1") { await move(window, to: "5") }
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["5"])
    }

    @Test func whatTheOldVersionSavedIsKept() async {
        let legacy = """
            {"placements":[{"app":"a","appName":"A","workspace":"4"}],"streaks":{"a":{"workspace":"4","count":3},"\(testApp)":{"workspace":"8","count":1}}}
            """
        placementLearner = PlacementLearner(legacyTestStore: Data(legacy.utf8))
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["4"])
        await move(openWindows(1 ... 1, in: "1")[0], to: "8")
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["4", "8"])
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
            placementLearner.recordManualMove(window, from: Workspace.get(byName: "1"), to: Workspace.get(byName: "8"))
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

    @Test(arguments: [(["2", "3"], []), (["2", "2"], ["2"])] as [([String], [String])])
    func movingAutoPlacedWindowsAwayTwiceForgets(targets: [String], learned: [String]) async {
        await learn("8")
        for (id, target) in zip([10, 11] as [UInt64], targets) {
            assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["8"])
            let window = TestWindow.new(id: OpaqueWindowId(id), parent: Workspace.get(byName: "1").rootTilingContainer)
            await runOnWindowDetected(ifConventional: window)
            assertEquals(window.nodeWorkspace?.name, "8")
            await move(window, to: target)
        }
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), learned)
        if learned.isEmpty { assertEquals(placementLearner.lastNotice, "floweR forgot where \(testApp) opens") }
    }

    @Test func movingAutoPlacedWindowAwayAfterAMinuteIsNotAStrike() async {
        await learn("8")
        let clock = TestClock()
        for id in [10, 11] as [UInt64] {
            let window = TestWindow.new(id: OpaqueWindowId(id), parent: Workspace.get(byName: "1").rootTilingContainer)
            await runOnWindowDetected(ifConventional: window)
            clock.advance(minutes: 2)
            await move(window, to: "2")
        }
        assertEquals(placementLearner.learnedPlacements.map(\.workspace), ["8"])
    }

    @Test func forgetLastUndoesTheMostRecentAndRestartsTheCount() async {
        await learn("8")
        assertEquals(placementLearner.forgetLast()?.workspace, "8")
        assertEquals(placementLearner.learnedPlacements, [])
        assertEquals(placementLearner.lastNotice?.starts(with: "floweR forgot where \(testApp) opens"), true)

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
        assertEquals(await runPlacement("forget unknown.app").stderr, ["floweR hasn't learned where 'unknown.app' opens"])
        assertEquals(await runPlacement("forget \(testApp)").exitCode.rawValue, 0)
        assertEquals(placementLearner.learnedPlacements, [])

        await learn("8", ids: 200 ... 201)
        assertEquals(await runPlacement("status").stdout, ["\(testApp) | opens on 8 | 8: 2.0"])
        assertEquals(await runPlacement("reset").exitCode.rawValue, 0)
        assertEquals(await runPlacement("status").stdout, [])

        await learn("8", ids: 300 ... 301)
        assertEquals(await runPlacement("forget-last").exitCode.rawValue, 0)
        assertEquals(placementLearner.learnedPlacements, [])
    }

    @Test func placementCommandArguments() {
        assertEquals(parseCommand("placement forget").errorOrNil, "'placement forget' requires an app; the other actions take no app")
        assertEquals(parseCommand("placement list foo").errorOrNil, "'placement forget' requires an app; the other actions take no app")
        assertNotNil(parseCommand("placement forget-last").cmdOrNil)
        assertNotNil(parseCommand("placement forget -- 'My App'").cmdOrNil)
    }
}

@MainActor private func runPlacement(_ args: String) async -> CmdResult {
    await parseCommand("placement \(args)").cmdOrDie.run(.defaultEnv, .emptyStdin)
}

@MainActor private func run(_ command: String) async {
    _ = await parseCommand(command).cmdOrDie.run(.defaultEnv, .emptyStdin)
}

@MainActor private func openWindows(_ ids: ClosedRange<UInt64>, in workspace: String) -> [TestWindow] {
    ids.map { TestWindow.new(id: OpaqueWindowId($0), parent: Workspace.get(byName: workspace).rootTilingContainer) }
}

@MainActor private func move(_ window: Window, to workspace: String) async {
    _ = await parseCommand("move-node-to-workspace --window-id \(window.windowId) \(workspace)").cmdOrDie.run(.defaultEnv, .emptyStdin)
}

@discardableResult
@MainActor private func learn(_ workspace: String, ids: ClosedRange<UInt64> = 100 ... 101) async -> [TestWindow] {
    let windows = openWindows(ids, in: "1")
    for window in windows { await move(window, to: workspace) }
    assertEquals(placementLearner.learnedPlacements.map(\.workspace), [workspace])
    return windows
}

/// Replaces the learner's clock
@MainActor final class TestClock {
    private var date = Date()
    init() { placementLearner.now = { self.date } }
    func advance(minutes: Double) { date += minutes * 60 }
}
